# frozen_string_literal: true

require 'spec_helper'
require 'support/offline_inventory'
require 'support/task_pipeline'

RSpec.describe Legion::Extensions::Llm::Plexus::Runners::Converse do
  let(:seed) { 'Should we wait for a second measurement?' }
  let(:inventory) { PlexusOfflineInventory.new }
  let(:seats) do
    [{ id: :a, provider: :local, model: 'timer', instance: 'one' },
     { id: :b, provider: :local, model: 'sensor', instance: 'two' }]
  end
  let(:args) { { seed: seed, participants: seats, max_turns: 8 } }

  around do |example|
    inventory.with_inventory { example.run }
  end

  def dispatch(function: :converse, **overrides)
    PlexusTaskPipeline.open do |pipeline|
      pipeline.run(runner: :converse, function: function, args: args.merge(overrides))
    end
  end

  def dialogue(call:)
    call.fetch(:messages).filter_map { |msg| [msg.role, msg.content] unless msg.role == :system }
  end

  it 'registers the two entry functions and the history query' do
    PlexusTaskPipeline.open do
      functions = Legion::Extensions::Llm::Plexus.runners.fetch(:converse).fetch(:class_methods)
      expect(functions.keys).to contain_exactly(:converse, :compare, :history)
    end
  end

  it 'switches actual speakers at the cut and retains real authors and serving routes in history' do
    seats.each { |seat| inventory.publish(**seat) }
    report = dispatch(scramble_after: 4)
    result = report.fetch(:branches).fetch(0)
    expect(result).to include(status: 'completed', success: true, turns: 8, scramble_after: 4)
    expect(result[:transcript].map { |turn| turn[:producer] }).to eq(%w[a b a b b a b a])
    receipts = result.fetch(:dispatches)
    expect(receipts.map { |row| row[:seat] }).to eq(%w[a b a b b a b a])
    expect(receipts.map { |row| row[:scrambled] }).to eq(([false] * 4) + ([true] * 4))
    expect(inventory.calls[4][:model]).to eq('sensor')
    expect(dialogue(call: inventory.calls[4])).to eq([
                                                       [:user, seed], [:assistant, 'response 1'], [:user, 'response 2'],
                                                       [:assistant, 'response 3'], [:user, 'response 4']
                                                     ])
    expect(dialogue(call: inventory.calls[5])).to eq([
                                                       [:user, 'response 1'], [:assistant, 'response 2'], [:user, 'response 3'],
                                                       [:assistant, 'response 4'], [:user, 'response 5']
                                                     ])

    expect(receipts.map { |receipt| receipt.fetch(:conversation_id) }.uniq.length).to eq(8)
    expect(receipts.map { |receipt| receipt.fetch(:request_id) }.uniq.length).to eq(8)
    expect(receipts.map { |receipt| receipt.fetch(:projection_sha256) }).to all(match(/\A[0-9a-f]{64}\z/))
    receipts.zip(inventory.calls).each do |receipt, call|
      expect(receipt[:route]).to include(provider: 'local', instance: call[:instance], model: call[:model])
    end
  end

  it 'keeps each speaker view valid for every possible boundary, including odd cuts' do
    seats.each { |seat| inventory.publish(**seat) }
    (1...8).each do |boundary|
      inventory.calls.clear
      report = dispatch(scramble_after: boundary)
      expect(report.fetch(:branches)).to contain_exactly(include(status: 'completed', turns: 8))
      expect(inventory.calls.size).to eq(8)
      inventory.calls.each do |call|
        roles = dialogue(call: call).map(&:first)
        expect(roles.first).to eq(:user)
        expect(roles.last).to eq(:user)
        expect(roles.each_cons(2).all? { |first, second| first != second }).to be(true)
      end
    end
  end

  it 'coalesces a panel and keeps routing names outside labeled public text' do
    panel = seats + [{ id: :c, provider: :fixture, model: 'third', instance: 'other' }]
    panel.each { |seat| inventory.publish(**seat) }
    result = dispatch(participants: panel, attribution: 'labeled').fetch(:branches).fetch(0)

    expect(result[:attribution]).to eq('labeled')
    expect(result[:transcript].map { |turn| turn[:producer] }).to eq(%w[a b c a b c a b])
    expect(dialogue(call: inventory.calls[3])).to eq([
                                                       [:user, seed], [:assistant, 'response 1'],
                                                       [:user, "Reviewer 2: response 2\n\nReviewer 3: response 3"]
                                                     ])
    expect(inventory.calls.flat_map { |call| call[:messages] }.filter_map(&:name)).to be_empty
  end

  it 'applies a persistent and a one-turn substitution without losing seat ownership' do
    seats.each { |seat| inventory.publish(**seat) }
    inventory.publish(provider: :fixture, model: 'replacement', instance: 'other')
    inventory.publish(provider: :guest, model: 'one-off', instance: 'guest')
    report = dispatch(substitutions: [
                        { 'turn' => 3, 'provider' => 'fixture', 'model' => 'replacement', 'persist' => true },
                        { turn: 5, provider: :guest, model: 'one-off', instance: 'guest' }
                      ])
    result = report.fetch(:branches).fetch(0)
    expect(result[:participants]).to eq(%w[a b])
    expect(inventory.calls.map { |call| call[:model] }).to eq(%w[timer sensor replacement sensor one-off sensor replacement sensor])
    expect(inventory.calls.map { |call| call[:instance] }).to eq(%w[one two other two guest two other two])
    changes = result[:dispatches].select { |turn| turn[:substituted] }
    expect(changes.map { |turn| turn.values_at(:turn, :substitution) }).to eq([[3, 'persistent'], [5, 'once']])
    own = dialogue(call: inventory.calls[6]).filter_map { |role, text| text if role == :assistant }
    expect(own).to eq(['response 1', 'response 3', 'response 5'])
    expect(result[:transcript].map { |turn| turn[:producer] }).to eq(%w[a b a b a b a b])
    expect(seats.first[:model]).to eq('timer')
  end

  it 'respects the configured mode, round budget and operator hard limit' do
    seats.each { |seat| inventory.publish(**seat) }
    Legion::Settings.with_overlay(extensions: { llm: { plexus: { default_mode: 'adversarial', max_turns: 3, turn_limit: 4 } } }) do
      args.delete(:max_turns)
      expect(dispatch.fetch(:branches)).to contain_exactly(include(turns: 3, mode: 'adversarial'))
      expect { described_class.converse(**args, max_turns: 5) }.to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError)
    end
    expect(inventory.calls.size).to eq(3)
  end

  it 'fails invalid submissions through ingress before starting a turn or publishing a continuation' do
    [{ max_turns: -1 }, { max_turns: 'until_done' }, { fleet: 'false' }, { participants: [seats.first, seats.first] }].each do |bad|
      report = dispatch(**bad)
      expect(report[:root]).to include(success: false, status: 'task.failed')
      expect(report[:root][:result]).to include(continue: false, error: include(code: :invalid_session, message: a_kind_of(String)))
      expect(report[:tasks].size).to eq(1)
    end
    expect(inventory.calls).to be_empty
  end

  it 'rejects invalid interventions before producing a continuation' do
    replacement = { turn: 3, model: 'guest', provider: :guest }
    [
      { scramble_after: 0 }, { scramble_after: '3' }, { scramble_after: 8 },
      { scramble_after: 2, participants: seats + [seats.first.merge(id: :c)] },
      { substitutions: [replacement, replacement] }, { substitutions: {} },
      { substitutions: [replacement.merge('turn' => 2)] }, { substitutions: [replacement.merge(persist: 'no')] },
      { substitutions: [replacement.merge(turn: 9)] }, { substitutions: [replacement.except(:provider)] },
      { substitutions: [replacement.merge(seed: 'unexpected')] }, { attribution: 'leak' }
    ].each do |bad|
      expect { described_class.converse(**args, **bad) }.to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError)
    end
    expect(inventory.calls).to be_empty
  end

  describe '.compare' do
    def compare
      dispatch(function: :compare, max_turns: 6, scramble_after: 2)
    end

    it 'reuses one prefix, isolates the branches and counts only distinct tasks toward total spend' do
      seats.each { |seat| inventory.publish(**seat) }
      report = compare
      branches = report.fetch(:branches)
      expect(branches.map { |result| result[:branch] }).to contain_exactly('control', 'scrambled')
      expect(branches.map { |result| result[:run_id] }.uniq).to eq([report.dig(:root, :result, :run_id)])
      control, treatment = branches.sort_by { |result| result[:branch] }
      expect(control[:session_id]).not_to eq(treatment[:session_id])
      expect(control[:dispatches].take(2)).to eq(treatment[:dispatches].take(2))
      expect(control[:transcript].take(2)).to eq(treatment[:transcript].take(2))
      expect(control[:dispatches][2][:projection_sha256]).to eq(treatment[:dispatches][2][:projection_sha256])
      expect(control[:dispatches][2][:seat]).to eq('a')
      expect(treatment[:dispatches][2][:seat]).to eq('b')
      expect(control[:usage]).to include(input_tokens: 18, output_tokens: 12)
      expect(treatment[:usage]).to eq(control[:usage])

      # Sibling task deliveries may interleave. Compare their observed histories
      # by content rather than assuming either branch executes first.
      first = [[:user, seed], [:assistant, 'response 1'], [:user, 'response 2']]
      views = inventory.calls.map { |call| dialogue(call: call) }
      expect(views.count(first)).to eq(2)
      branches.each do |branch|
        third_reply = branch.fetch(:transcript)[2].fetch(:content)
        expect(views).to include([[:user, 'response 1'], [:assistant, 'response 2'], [:user, third_reply]])
      end
      expect(inventory.calls.size).to eq(10)
      units = branches.flat_map { |branch| branch[:dispatches].zip(branch[:transcript]) }
      unique = units.uniq { |receipt, _turn| receipt.fetch(:task_id) }
      expect(unique.size).to eq(10)
      expect(unique.sum { |_receipt, turn| turn.dig(:usage, :input_tokens) }).to eq(30)
      expect(unique.sum { |_receipt, turn| turn.dig(:usage, :output_tokens) }).to eq(20)
    end

    it 'keeps a failed shared prefix without creating either branch' do
      inventory.publish(**seats.first)
      report = compare
      expect(report[:tasks].map { |task| task[:status] }).not_to include('task.multiplied')
      expect(report.fetch(:branches)).to contain_exactly(
        include(branch: 'prefix', status: 'error', success: false, turns: 1,
                error: { code: 'dispatch_failed', turn: 2, seat: 'b' },
                usage: include(input_tokens: 3, output_tokens: 2))
      )
      expect(inventory.calls.size).to eq(1)
    end

    it 'completes the control even if the scrambled arm fails on its fourth turn' do
      inventory.publish(**seats.first) do |model:, messages:, **|
        opening = messages.find { |msg| msg.role == :user }.content
        Legion::Extensions::Llm::Canonical::Response.build(
          model: model, text: 'timer', stop_reason: opening == seed ? :end_turn : :max_tokens,
          usage: Legion::Extensions::Llm::Canonical::Usage.build(input_tokens: 3, output_tokens: 2)
        )
      end
      inventory.publish(**seats.last)
      expect(compare.fetch(:branches)).to contain_exactly(
        include(branch: 'control', status: 'completed', turns: 6, usage: include(input_tokens: 18, output_tokens: 12)),
        include(branch: 'scrambled', status: 'error', turns: 3, error: include(code: 'dispatch_failed', turn: 4, seat: 'a', request_id: a_string_starting_with('req_'), stop_reason: 'max_tokens'),
                usage: include(input_tokens: 9, output_tokens: 6))
      )
      expect(inventory.calls.size).to eq(8)
    end

    it 'requires a real split point' do
      expect { described_class.compare(**args, scramble_after: nil) }.to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError)
      expect(inventory.calls).to be_empty
    end

    it 'preserves the captured controls across settings changes and both sides of the fork' do
      original = described_class.settings.slice(:modes, :temperature)
      inventory.publish(**seats.first) do |model:, **|
        described_class.settings.merge!(modes: { find_a_solution: 'new stance' }, temperature: 0.9)
        Legion::Extensions::Llm::Canonical::Response.build(model: model, text: 'timer', stop_reason: :end_turn)
      end
      inventory.publish(**seats.last)

      report = compare
      expect(report.fetch(:branches)).to contain_exactly(include(status: 'completed', branch: 'control'),
                                                         include(status: 'completed', branch: 'scrambled'))
      controls = report[:tasks].filter_map { |task| task.dig(:function_args, :plexus, :session, :metadata) }
      expect(controls.size).to eq(10)
      expect(controls.uniq).to contain_exactly(include(temperature: original[:temperature]))
      system = inventory.calls.map { |call| call[:messages].find { |msg| msg.role == :system }.content }
      expect(system.uniq).to contain_exactly(a_string_including(original[:modes][:find_a_solution]))
    ensure
      described_class.settings.merge!(original)
    end
  end
end
