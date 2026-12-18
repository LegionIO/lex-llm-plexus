# frozen_string_literal: true

require 'spec_helper'
require 'support/offline_inventory'

RSpec.describe Legion::Extensions::Llm::Plexus::Helpers::Dispatcher do
  let(:inventory) { PlexusOfflineInventory.new }
  let(:tool_name) { 'plexus_fixture_reading' }
  let(:seat) { Legion::Extensions::Llm::Plexus::Participant.build(id: :a, provider: :fixture, instance: :primary, model: 'sensor') }
  let(:session) do
    Legion::Extensions::Llm::Plexus::Session.build(
      seed: 'Check the soil', participants: [seat, seat.with(id: :b)], mode: :find_a_solution,
      max_turns: 2, metadata: { max_tokens: 128, temperature: 0, observation_chars: 8 }
    )
  end
  let(:reading) do
    Class.new do
      def self.call(zone:, **)
        zone == 'north' ? 'rainfall: heavy' : 'dry'
      end
    end
  end

  around do |example|
    registry = Legion::Settings::Extensions
    raise 'offline test tool already registered' if registry.find_tool(tool_name)

    schema = { type: 'object', properties: { zone: { type: 'string' } }, required: ['zone'], additionalProperties: false }
    registry.register_tool(tool_name, description: 'Simulate one sensor', input_schema: schema, tool_class: reading, deferred: false)
    inventory.with_inventory { example.run }
  ensure
    registry.unregister_tool(tool_name) if registry.find_tool(tool_name)&.fetch(:tool_class) == reading
  end

  before do
    inventory.publish(**seat.to_h, tools: true) do |messages:, model:, **|
      if messages.last.role == :tool
        Legion::Extensions::Llm::Canonical::Response.build(model: model, text: 'Skip this run.', stop_reason: :end_turn)
      else
        call = Legion::Extensions::Llm::Canonical::ToolCall.build(
          name: tool_name, id: 'private-id', arguments: { zone: 'north' }
        )
        Legion::Extensions::Llm::Canonical::Response.build(model: model, tool_calls: [call], stop_reason: :tool_use)
      end
    end
  end

  def dispatch
    request = { system: 'Examine evidence.', messages: [{ role: :user, content: session.seed }] }
    described_class.dispatch(participant: seat, request: request, session: session)
  end

  it 'uses the actual host tool registry, MCP execution and continuation, only sharing the approved observation' do
    result = Legion::Settings.with_overlay(extensions: { llm: { plexus: { observation_tools: [tool_name] } } }) { dispatch }

    expect(inventory.calls.length).to eq(2)
    expect(inventory.calls.first[:tools]).to have_key(tool_name.to_sym)
    continuation = inventory.calls.last[:messages]
    expect(continuation.map(&:role)).to eq(%i[system user assistant tool])
    expect(continuation.last.tool_call_id).to eq(continuation[-2].tool_calls.first.id)
    expect(continuation.last.content).to eq('rainfall: heavy')
    expect(result).to include(content: 'Skip this run.', stop_reason: :end_turn)
    expect(result[:route]).to include(provider: :fixture, instance: :primary, model: 'sensor')
    expect(result[:observations]).to eq([{ name: tool_name, text: 'rainfall', truncated: true }])
    expect(Legion::JSON.dump(result)).not_to match(/private-id|north|heavy|arguments|tool_call_id/)
  end

  it 'leaves the native result with the acting provider by default' do
    result = dispatch

    expect(inventory.calls.last[:messages].last.content).to eq('rainfall: heavy')
    expect(result[:observations]).to be_empty
    expect(Legion::JSON.dump(result)).not_to match(/private-id|rainfall|north/)
  end
end
