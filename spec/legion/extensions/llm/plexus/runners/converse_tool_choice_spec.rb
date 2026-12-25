# frozen_string_literal: true

require 'spec_helper'
require 'support/offline_inventory'
require 'support/task_pipeline'

RSpec.describe Legion::Extensions::Llm::Plexus::Runners::Converse do
  let(:inventory) { PlexusOfflineInventory.new }
  let(:args) { { seed: 'Review this timer.', participants: %w[sensor timer], max_turns: 2 } }
  let(:tool_call) { nil }
  let(:requests) { [] }
  let(:invalid) { Legion::Extensions::Llm::Plexus::InvalidSessionError }

  around do |example|
    inventory.with_inventory do
      inventory.publish(provider: :fixture, instance: 'primary', model: 'sensor', tools: true, tool_call: tool_call)
      inventory.publish(provider: :fixture, instance: 'secondary', model: 'timer', tools: true)
      Legion::Settings.with_overlay(extensions: { llm: { plexus: { task_chains: false, tool_choice: :auto } } }) { example.run }
    end
  end

  before do
    allow(Legion::LLM::Inference::Executor).to receive(:new).and_wrap_original do |original, request|
      requests << request
      original.call(request)
    end
  end

  it 'disables one JSON run without affecting the immediately following normal run' do
    payload = Legion::JSON.load(Legion::JSON.dump(args.merge(tool_choice: 'none')))
    expect(described_class.converse(**payload)).to include(success: true, turns: 2)
    expect(requests.map(&:tools_disabled?)).to eq([true, true])
    expect(described_class.converse(**args)).to include(success: true, turns: 2)
    expect(requests.map(&:tools_disabled?)).to eq([true, true, false, false])
    expect(described_class.settings[:tool_choice]).to eq(:auto)
  end

  it 'cannot enable tools forbidden by the host' do
    Legion::Settings.with_overlay(extensions: { llm: { plexus: { tool_choice: :none } } }) do
      expect(described_class.converse(**args, tool_choice: :auto)).to include(success: true)
    end
    expect(requests.map(&:tools_disabled?)).to eq([true, true])
  end

  it 'rejects malformed controls before inference' do
    [false, true, {}, [], 'required', 'other'].each do |choice|
      expect { described_class.converse(**args, tool_choice: choice) }.to raise_error(invalid, /tool_choice/)
    end
    expect(requests).to be_empty
    expect(inventory.calls).to be_empty
  end

  it 'keeps the restriction through Tasker turns' do
    report = Legion::Settings.with_overlay(extensions: { llm: { plexus: { task_chains: true } } }) do
      PlexusTaskPipeline.open do |host|
        host.run(runner: :converse, function: :converse, args: args.merge(tool_choice: :none))
      end
    end
    expect(report[:root][:result]).to include(continue: true)
    expect(report[:branches]).to contain_exactly(include(success: true, turns: 2))
    expect(requests.map(&:tools_disabled?)).to eq([true, true])
  end

  it 'validates restored controls and rejects a disabled handoff before choosing reviewers' do
    config = Legion::Extensions::Llm::Plexus.default_settings
    session = Legion::Extensions::Llm::Plexus::Session.for_run(**args, mode: nil, config: config, tool_choice: :none)
    state = { session: session.to_h }
    expect(Legion::Extensions::Llm::Plexus::Helpers::Delegation.offered?(state: state)).to be(false)
    allow(Legion::Extensions::Llm::Plexus::Helpers::Dispatcher).to receive(:review_pair).and_call_original
    expect do
      Legion::Extensions::Llm::Plexus::Helpers::Delegation.request(state: state, turn: {}, task_id: 1)
    end.to raise_error(invalid, /disabled/)
    expect(Legion::Extensions::Llm::Plexus::Helpers::Dispatcher).not_to have_received(:review_pair)
    restored = Legion::Extensions::Llm::Plexus::Session.from_h(value: session.to_h)
    expect(restored.metadata[:tool_choice]).to eq(:none)
    malformed = restored.with(metadata: restored.metadata.merge(tool_choice: 'required'))
    expect do
      Legion::Extensions::Llm::Plexus::Helpers::TurnInput.send(:validate_controls!, session: malformed, config: config)
    end.to raise_error(invalid, /tool_choice/)
  end

  context 'when a provider returns a tool call despite the opt-out' do
    let(:tool_call) do
      Legion::Extensions::Llm::Canonical::ToolCall.build(name: 'legion_list_all_tools', arguments: {})
    end

    it 'rejects the call before executing a tool or choosing nested reviewers' do
      allow(Legion::LLM::Tools::MCPExecution).to receive(:dispatch).and_call_original
      allow(Legion::Extensions::Llm::Plexus::Helpers::Dispatcher).to receive(:review_pair).and_call_original
      result = described_class.converse(**args, tool_choice: :none)
      expect(Legion::LLM::Tools::MCPExecution).not_to have_received(:dispatch)
      expect(Legion::Extensions::Llm::Plexus::Helpers::Dispatcher).not_to have_received(:review_pair)
      expect(result).to include(success: false, turns: 0)
      expect(inventory.calls.size).to eq(1)
      expect(requests.map(&:tools_disabled?)).to eq([true])
    end
  end
end
