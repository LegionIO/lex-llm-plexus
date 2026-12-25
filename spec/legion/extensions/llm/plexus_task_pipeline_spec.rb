# frozen_string_literal: true

require 'spec_helper'
require 'support/offline_inventory'
require 'support/task_pipeline'

RSpec.describe Legion::Extensions::Llm::Plexus do
  include Legion::Logging::Helper

  let(:inventory) { PlexusOfflineInventory.new }
  let(:seats) do
    [{ id: :a, provider: :offline, model: 'fixture', instance: 'timer' },
     { id: :b, provider: :offline, model: 'fixture', instance: 'sensor' }]
  end
  let(:args) { { seed: 'Should we start the sprinkler?', participants: seats, max_turns: 4 } }

  around do |example|
    inventory.with_inventory(broker_entries: example.metadata[:broker_entries], inference: !example.metadata[:deny_inference]) { example.run }
  end

  def dispatch(function: :converse, runner: :converse, payload: args, install: true, **)
    PlexusTaskPipeline.open(install: install) do |pipeline|
      watch_deliveries
      pipeline.run(runner: runner, function: function, args: payload)
    end
  end

  def completed_results(report)
    report.fetch(:branches).select { |result| result[:success] }
  end

  # Older hosts report every subscription at Ingress. Other hosts enter
  # Runner directly. Verify what actually ran after registration completed.
  def watch_deliveries(**)
    allow(Legion::Extensions::Tasker::Runners::CheckSubtask).to receive(:check_subtasks).and_call_original
    allow(Legion::Extensions::Conditioner::Runners::Conditioner).to receive(:check).and_call_original
    allow(Legion::Extensions::Transformer::Runners::Transform).to receive(:transform).and_call_original
    allow(Legion::Extensions::Llm::Plexus::Runners::Turn).to receive(:advance).and_call_original
  end

  def expect_deliveries(checks:, conditions:, transforms:, turns:, **)
    expect(Legion::Extensions::Tasker::Runners::CheckSubtask).to have_received(:check_subtasks).exactly(checks).times
    expect(Legion::Extensions::Conditioner::Runners::Conditioner).to have_received(:check).exactly(conditions).times
    expect(Legion::Extensions::Transformer::Runners::Transform).to have_received(:transform).exactly(transforms).times
    expect(Legion::Extensions::Llm::Plexus::Runners::Turn).to have_received(:advance).exactly(turns).times
  end

  def entry_function(name:)
    namespace = Legion::Extensions::Llm::Plexus.runners.fetch(name).fetch(:runner_class)
    runner = Legion::Data::Model::Runner.first(namespace: namespace)
    Legion::Data::Model::Function.first(runner_id: runner.id, name: name.to_s)
  end

  it 'persists one connected task per turn and stops when Conditioner rejects the final edge' do
    seats.each { |seat| inventory.publish(**seat) }
    report = dispatch
    expect_deliveries(checks: 5, conditions: 5, transforms: 4, turns: 4)
    expect(report[:root]).to include(success: true, status: 'task.completed', task_id: be_a(Integer))
    expect(report[:root][:result]).to include(continue: true)

    tasks = report[:tasks]
    id = report[:root][:task_id]
    expect(tasks.map { |task| task[:status] }).to eq((['task.completed'] * 5) + ['task.skipped'])
    expect(tasks.map { |task| task[:depth] }).to eq((0..5).to_a)
    tasks.each_cons(2) do |previous, child|
      expect(child).to include(parent_id: previous[:id], master_id: id)
    end
    expect(tasks.last[:results]).to include(valid: false, status: 'task.skipped')
    expect(tasks.first).to include(id: id, status: 'task.completed')
    expect(tasks[1..-2].map { |task| task.dig(:results, :turns) }).to eq([1, 2, 3, 4])
    expect(tasks[1..-2].map { |task| task.dig(:results, :continue) }).to eq([true, true, true, false])
    expect(report[:events]).to include(include(event: 'task.completed', task_id: id))
    expect(inventory.calls.map { |call| call[:instance] }).to eq(%w[timer sensor timer sensor])
    expect(completed_results(report)).to contain_exactly(include(success: true, status: 'completed', turns: 4))
    final = completed_results(report).first
    expect(final[:transcript].map { |turn| turn[:producer] }).to eq(%w[a b a b])
    expect(final[:dispatches].map { |record| record.fetch(:task_id) }).to eq(tasks[1..-2].map { |task| task[:id] })
    expect(final[:dispatches].map { |record| record[:conversation_id] }.uniq.length).to eq(4)
    expect(Legion::JSON.dump(final)).not_to match(/private reasoning|private-signature/)
  end

  it 'registers literal subscriptions and generates tasks only at the entry points' do
    PlexusTaskPipeline.open do
      actors = described_class.actors
      expect(actors.keys).to contain_exactly(:converse, :deathmatch, :turn)
      actors.each do |name, actor|
        klass = actor.fetch(:actor_class)
        expect(actor.fetch(:type)).to eq('literal')
        expect(klass).to be < Legion::Extensions::Actors::Subscription
        subscription = klass.new
        expect(subscription.check_subtask?).to be(true)
        expect(subscription.generate_task?).to be(name != :turn)
      end
    end
  end

  %i[converse deathmatch].each do |name|
    it "creates one root and completes the turn chain when #{name} arrives without a task ID", :broker_entries do
      seats.each { |seat| inventory.publish(**seat) }
      PlexusTaskPipeline.open do
        watch_deliveries
        function = entry_function(name: name)
        payload = name == :converse ? args : args.except(:seed).merge(question: args.fetch(:seed))
        publication = Legion::Transport::Messages::Dynamic.new(function_id: function.id, args: payload).publish!
        expect(publication).to include(status: :accepted, exchange: 'llm_plexus', routing_key: "llm_plexus.#{name}.#{name}")
        roots = Legion::Data::Model::Task.where(function_id: function.id)
        expect_deliveries(checks: 5, conditions: 5, transforms: 4, turns: 4)
        expect(roots.count).to eq(1)
        expect(Legion::Data::Model::Task.count).to eq(6)
        root = roots.first
        expect(root.values).to include(status: 'task.completed', parent_id: nil)
        children = Legion::Data::Model::Task.where(master_id: root.id).order(:id)
        expect(children.select_map(:status)).to eq(Array.new(4, 'task.completed') << 'task.skipped')
        expect(inventory.calls.length).to eq(4)
      end
    end
  end

  it 'delivers the auto-generated comparison message over the standard extension exchange', :broker_entries do
    seats.each { |seat| inventory.publish(**seat) }
    PlexusTaskPipeline.open do
      messages = Legion::Extensions::Llm::Plexus::Transport::Messages
      expect(messages.constants(false)).to include(:ConverseConverse, :ConverseCompare, :ConverseHistory, :TurnAdvance, :DeathmatchDeathmatch)
      publication = messages::ConverseCompare.new(function: 'compare', args: args.merge(scramble_after: 2)).publish!
      expect(publication).to include(status: :accepted, exchange: 'lex.llm.plexus', routing_key: 'lex.llm.plexus.runners.converse.compare')
      expect(Legion::Data::Model::Task.where(status: 'task.multiplied').count).to eq(1)
      expect(inventory.calls.size).to eq(6)
    end
  end

  it 'reuses a task ID assigned before broker delivery without creating another root', :broker_entries do
    seats.each { |seat| inventory.publish(**seat) }
    PlexusTaskPipeline.open do
      function = entry_function(name: :converse)
      root = Legion::Data::Model::Task.create(function_id: function.id, status: 'task.queued', function_args: Legion::JSON.dump(args))
      publication = Legion::Transport::Messages::Dynamic.new(task_id: root.id, function_id: function.id, args: args).publish!
      expect(publication).to include(status: :accepted, exchange: 'llm_plexus', routing_key: 'llm_plexus.converse.converse')
      expect(Legion::Data::Model::Task.where(function_id: function.id).select_map(:id)).to eq([root.id])
      expect(root.refresh[:status]).to eq('task.completed')
      expect(Legion::Data::Model::Task.where(master_id: root.id).count).to eq(5)
      expect(inventory.calls.length).to eq(4)
    end
  end

  it 'cannot advance without the registered relationship even when providers are available' do
    seats.each { |seat| inventory.publish(**seat) }
    report = dispatch(install: false)
    expect_deliveries(checks: 1, conditions: 0, transforms: 0, turns: 0)
    expect(report[:root][:result]).to include(continue: true)
    expect(report[:tasks].size).to eq(1)
    expect(report[:events]).to include(include(event: 'task.completed', task_id: report[:root][:task_id]))
    expect(inventory.calls).to be_empty
  end

  it 'lets the subscription settle a retried entry before the host marks it terminal', :broker_entries do
    PlexusTaskPipeline.open(install: false) do
      receiver = described_class.runners.fetch(:converse).fetch(:runner_module)
      actor = described_class.actors.fetch(:converse).fetch(:actor_class).allocate
      allow(receiver).to receive(:converse).and_raise(IOError, 'retry the entry')
      attempts = []
      expect do
        actor.send(:dispatch_runner, { args: args }, receiver, 'converse', false, true) do |error:, task_id:|
          attempts << [error.class, task_id]
          :retried
        end
      end.to raise_error(IOError, 'retry the entry')

      job = Legion::Data::Model::Task.first
      expect(job.status).to eq('task.queued')
      expect(attempts).to eq([[IOError, job.id]])
    end
  end

  it 'leaves an unauthorized submission at Ingress without generating any tasks' do
    seats.each { |seat| inventory.publish(**seat) }
    PlexusTaskPipeline.open do |pipeline|
      begin
        report = pipeline.run(runner: :converse, function: :converse, args: args, principal: Legion::Rbac::Principal.anonymous)
      rescue Legion::Rbac::AccessDenied => e
        handle_exception(e, level: :warn, operation: :expected_ingress_denial)
        expect(e.result).to include(allowed: false, resource: 'runners/llm/plexus/runners/converse/converse', action: 'execute')
      else
        expect(report[:root]).to include(success: false, status: 'task.blocked', error: include(code: 'access_denied'))
        expect(report[:tasks]).to be_empty
      end
      expect(Legion::Data::Model::Task.count).to eq(0)
      expect(inventory.calls).to be_empty
    end
  end

  %i[converse deathmatch].each do |name|
    it "denies an ordinary #{name} broker delivery when no entry permission was granted" do
      seats.each { |seat| inventory.publish(**seat) }
      PlexusTaskPipeline.open do
        messages = Legion::Extensions::Llm::Plexus::Transport::Messages
        klass = name == :converse ? messages::ConverseConverse : messages::DeathmatchDeathmatch
        payload = name == :converse ? args : args.except(:seed).merge(question: args.fetch(:seed))
        message = klass.new(function: name.to_s, args: payload, principal_id: 'offline-submitter', roles: ['worker'])
        expect(message.publish!).to include(status: :accepted)
        expect(Legion::Data::Model::Task.count).to eq(0)
        expect(inventory.calls).to be_empty
      end
    end
  end

  it 'stops disabled requests even if discovery happened before extension defaults were merged' do
    seats.each { |seat| inventory.publish(**seat) }
    report = Legion::Settings.with_overlay(extensions: { llm: { plexus: { enabled: false } } }) { dispatch }
    expect(report[:root]).to include(success: false, status: 'task.failed', result: include(error: { code: :plexus_disabled }))
    expect(report[:tasks].size).to eq(1)
    expect(inventory.calls).to be_empty
  end

  it 'fails the turn before provider I/O when the service lacks permission to use inference', :deny_inference do
    seats.each { |seat| inventory.publish(**seat) }
    report = dispatch(payload: args.merge(requested_by: { type: :system }, roles: ['admin']))

    expect(report[:tasks].map { |row| row[:status] }).to eq(%w[task.completed task.failed])
    expect(report[:tasks].last[:results]).to include(success: false, continue: false, turns: 0)
    expect(inventory.calls).to be_empty
  end

  it 'fans out the shared prefix with native Transformer and keeps branch siblings distinct' do
    seats.each { |seat| inventory.publish(**seat) }
    report = dispatch(function: :compare, payload: args.merge(scramble_after: 2))
    finals = completed_results(report)
    expect(finals.map { |result| result[:branch] }).to contain_exactly('control', 'scrambled')
    expect(finals.map { |result| result.fetch(:run_id) }.uniq.size).to eq(1)
    expect(inventory.calls.size).to eq(6)
    fork = report[:tasks].select { |task| task[:status] == 'task.multiplied' }
    expect(fork.length).to eq(1)
    children = report[:tasks].select { |task| task[:parent_id] == fork.first[:id] }
    expect(children.length).to eq(2)
    expect(children.map { |task| task[:master_id] }.uniq).to eq([report[:root][:task_id]])
    control, scrambled = finals.sort_by { |result| result[:branch] }
    expect(control[:transcript].take(2)).to eq(scrambled[:transcript].take(2))
    expect(control[:transcript].map { |turn| turn[:producer] }).to eq(%w[a b a b])
    expect(scrambled[:transcript].map { |turn| turn[:producer] }).to eq(%w[a b b a])
  end

  it 'routes a narrow two-seat review through the same task graph' do
    seats.each do |seat|
      inventory.publish(**seat) do |model:, **|
        Legion::Extensions::Llm::Canonical::Response.build(
          model: model, text: "Decision: no\nEvidence: The sensor recorded rain.", stop_reason: :end_turn
        )
      end
    end
    payload = { question: 'Should we water wet soil?', participants: seats, max_turns: 2 }
    report = dispatch(runner: :deathmatch, function: :deathmatch, payload: payload)
    expect_deliveries(checks: 3, conditions: 3, transforms: 2, turns: 2)
    expect(report[:root][:success]).to be(true)
    expect(inventory.calls.size).to eq(2)
    expect(completed_results(report)).to contain_exactly(include(outcome: 'agreement', success: true))
  end

  it 'does not publish a continuation following an unavailable route' do
    inventory.publish(**seats.first)
    report = dispatch
    expect_deliveries(checks: 2, conditions: 2, transforms: 2, turns: 2)
    expect(inventory.calls.size).to eq(1)
    expect(report[:tasks].map { |task| task[:status] }).to eq(%w[task.completed task.completed task.failed])
    expect(report[:tasks].last[:results]).to include(success: false, turns: 1)
  end
end
