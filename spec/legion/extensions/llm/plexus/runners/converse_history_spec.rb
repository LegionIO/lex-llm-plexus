# frozen_string_literal: true

require 'spec_helper'
require 'support/offline_inventory'
require 'support/task_pipeline'

RSpec.describe Legion::Extensions::Llm::Plexus::Runners::Converse, '.history' do
  let(:inventory) { PlexusOfflineInventory.new }
  let(:seats) { %w[timer sensor].map { |name| { id: name, provider: :offline, instance: name, model: 'fixture' } } }
  let(:args) { { seed: 'How long should the sprinkler run?', participants: seats, max_turns: 4 } }
  let(:unavailable) { { success: false, error: { code: :history_unavailable } } }

  around do |example|
    inventory.with_inventory { example.run }
  end

  def terminal(report)
    report[:tasks].find { |task| task[:results].is_a?(Hash) && task[:results][:continue] == false }
  end

  context 'with a direct invocation' do
    let(:history) { Legion::Extensions::Llm::Plexus::Helpers::History }
    let(:context) { Legion::Context::SessionContext.new(user_id: 'gardener') }
    let(:store) { {} }

    around do |example|
      Legion::Settings.with_overlay(extensions: { llm: { plexus: { task_chains: false } } }) do
        Legion::Context.with_session(context) { example.run }
      end
    end

    before do
      seats.each { |seat| inventory.publish(**seat) }
      allow(history).to receive_messages(local_cache_connected?: false, cache_connected?: true)
      allow(history).to receive(:cache_set) { |key, value, phi:| store[key] = value if phi }
      allow(history).to receive(:cache_get) { |key| store[key] }
    end

    it 'requires an exact run, the owning session and valid pagination, without another inference' do
      run = described_class.converse(**args)
      expect(run).to include(success: true, history_available: true)
      id = run.fetch(:run_id)
      page = described_class.history(run_id: id, offset: 1, limit: 2)
      expect(page.dig(:branch, :transcript).map { |turn| turn[:index] }).to eq([1, 2])
      expect(page.dig(:branch, :dispatches).map { |row| row[:turn] }).to eq([2, 3])
      expect(described_class.history(run_id: id[0, 8])).to eq(unavailable)
      expect(described_class.history(run_id: id, offset: -1)).to eq(unavailable)
      expect(described_class.history(run_id: id, limit: 0)).to eq(unavailable)
      expect(described_class.history(run_id: id, offset: 4).dig(:branch, :transcript)).to be_empty
      other = Legion::Context::SessionContext.new(session_id: context.session_id, user_id: 'neighbor')
      Legion::Context.with_session(other) { expect(described_class.history(run_id: id)).to eq(unavailable) }
      store.clear
      expect(described_class.history(run_id: id)).to eq(unavailable)
      expect(inventory.calls.size).to eq(4)
    end

    it 'returns the full synchronous answer if the cache refuses a write' do
      allow(history).to receive(:cache_set).and_return(false)
      run = described_class.converse(**args)
      expect(run).to include(success: true, history_available: false, turns: 4)
      expect(run[:transcript].length).to eq(4)
      expect(described_class.history(run_id: run[:run_id])).to eq(unavailable)
    end

    it 'fails closed on malformed or incomplete history and preserves a completed answer on runtime write failure' do
      run = described_class.converse(**args)
      allow(history).to receive(:cache_get).and_return('not JSON', Legion::JSON.dump({ run_id: run[:run_id], control: {} }))
      2.times { expect(described_class.history(run_id: run[:run_id])).to eq(unavailable) }
      allow(history).to receive(:cache_set).and_raise(IOError, 'cache unavailable')
      expect(described_class.converse(**args)).to include(success: true, history_available: false, turns: 4)
      allow(history).to receive(:cache_set).and_raise(NoMethodError, 'cache implementation error')
      expect { described_class.converse(**args) }.to raise_error(NoMethodError, /cache implementation/)
    end

    it 'keeps synchronous deathmatch history available under its parent scope only' do
      review = Legion::Extensions::Llm::Plexus::Runners::Deathmatch.deathmatch(question: 'Is it dry?', participants: seats, max_turns: 2)
      expect(review).to include(success: true, history_available: true)
      page = described_class.history(run_id: review.fetch(:run_id), limit: 1)
      expect(page[:branch]).to include(turns: 2, outcome: 'unresolved')
      expect(page[:branch][:dispatches].size).to eq(1)
      expect(inventory.calls.length).to eq(2)
    end

    it 'does not accept a caller-supplied scope or save unscoped transcripts' do
      Legion::Context.with_session(nil) do
        result = described_class.converse(**args, server_context: { conversation_id: 'claimed' }, user_id: 'gardener')
        expect(result).to include(success: true, history_available: false)
      end
      expect(store).to be_empty
    end
  end

  it 'keeps branch messages small under an ingress limit that cannot carry a duplicated transcript' do
    bytes = 16_384
    seats.each do |seat|
      inventory.publish(**seat) do |model:, **|
        Legion::Extensions::Llm::Canonical::Response.build(model: model, text: 'a' * 1024, stop_reason: :end_turn)
      end
    end
    Legion::Settings.with_overlay(ingress: { max_payload_bytes: bytes }) do
      PlexusTaskPipeline.open do |pipeline|
        report = pipeline.run(runner: :converse, function: :compare, args: args.merge(max_turns: 10, scramble_after: 6))
        expect(report[:tasks].map { |row| row[:status] }.tally).to eq('task.completed' => 15, 'task.multiplied' => 1, 'task.skipped' => 2)
        expect(report[:tasks].map { |row| row[:payload].to_s.bytesize }.max).to be < bytes
        expect(report[:branches].map { |row| row[:turns] }).to eq([10, 10])
        expect(inventory.calls.size).to eq(14)
        expect(report[:branches].map { |row| row[:turn_task_ids].first(6) }.uniq.size).to eq(1)
        state = terminal(report).dig(:function_args, :plexus)
        expect(state.keys).not_to include(:transcript, :dispatches)
        expect(state[:turn_task_ids].length).to eq(9)
        expect(Legion::JSON.dump(state)).not_to include('a' * 1024)
      end
    end
  end

  it 'pages through accepted turns in order without rerunning the models' do
    seats.each { |seat| inventory.publish(**seat) }
    PlexusTaskPipeline.open do |pipeline|
      report = pipeline.run(runner: :converse, function: :converse, args: args)
      task = terminal(report)
      query = { run_id: task[:results][:run_id], terminal_id: task[:id] }
      page = described_class.history(**query, offset: 1, limit: 2)

      expect(page).to include(success: true, offset: 1)
      expect(page[:branch][:turns]).to eq(4)
      expect(page[:branch][:transcript].map { |turn| turn[:index] }).to eq([1, 2])
      expect(page[:branch][:dispatches].map { |row| row[:task_id] }).to eq(task[:results][:turn_task_ids][1, 2])
      expect(described_class.history(**query, offset: 4)[:branch][:transcript]).to be_empty
      expect(described_class.history(**query, offset: -1)).to eq(unavailable)
      expect(described_class.history(**query, limit: 0)).to eq(unavailable)
      expect(inventory.calls.size).to eq(4)
    end
  end

  it 'pages reviews and rejects a different run, an unfinished task and a missing record' do
    seats.each { |seat| inventory.publish(**seat) }
    PlexusTaskPipeline.open do |pipeline|
      first = pipeline.run(runner: :converse, function: :converse, args: args)
      second = pipeline.run(runner: :converse, function: :converse, args: args)
      review = pipeline.run(runner: :deathmatch, function: :deathmatch, args: { question: 'Is the soil wet?', participants: seats })

      task = terminal(first)
      run = task[:results][:run_id]
      first_id = task[:results][:turn_task_ids].first
      expect(described_class.history(run_id: run, terminal_id: terminal(second)[:id])).to eq(unavailable)
      expect(described_class.history(run_id: run, terminal_id: first_id)).to eq(unavailable)
      page = described_class.history(run_id: review[:root][:result][:run_id], terminal_id: terminal(review)[:id], offset: 1, limit: 2)
      expect(page).to include(success: true, branch: include(branch: 'review', question: 'Is the soil wet?'))
      expect(page[:branch][:transcript].map { |turn| turn[:index] }).to eq([1, 2])

      # Simulate an expired predecessor using only the rollback-only SQLite fixture.
      Legion::Data::Model::Task[first_id].update(results: nil)
      expect(described_class.history(run_id: run, terminal_id: task[:id])).to eq(unavailable)
      expect(inventory.calls.size).to eq(12)
    end
  end
end
