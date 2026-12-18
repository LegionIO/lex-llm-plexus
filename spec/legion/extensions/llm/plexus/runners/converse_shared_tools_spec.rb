# frozen_string_literal: true

require 'spec_helper'
require 'support/offline_inventory'
require 'support/task_pipeline'

RSpec.describe Legion::Extensions::Llm::Plexus::Runners::Converse do
  let(:inventory) { PlexusOfflineInventory.new }
  let(:seats) do
    [{ id: :timer, provider: :first, model: 'a', instance: 'here' },
     { id: :gauge, provider: :second, model: 'b', instance: 'there' }]
  end
  let(:sensor) do
    Class.new do
      def self.call(zone:, **)
        { moisture: zone == 'north' ? 'high' : 'low' }
      end
    end
  end
  let(:sensor_schema) do
    { type: 'object', properties: { zone: { type: 'string' } }, required: ['zone'], additionalProperties: false }
  end

  around do |example|
    registry = Legion::Settings::Extensions
    raise 'sensor fixture already registered' if registry.find_tool('check_soil')

    registry.register_tool('check_soil', description: 'Check soil moisture', tool_class: sensor, input_schema: sensor_schema)
    inventory.with_inventory { example.run }
  ensure
    registry.unregister_tool('check_soil') if registry.find_tool('check_soil')&.fetch(:tool_class) == sensor
  end

  before do
    seats.each do |seat|
      inventory.publish(**seat, tools: true) do |messages:, model:, **|
        if messages.last.role == :tool
          Legion::Extensions::Llm::Canonical::Response.build(model: model, text: 'Final answer', stop_reason: :end_turn)
        else
          tool = Legion::Extensions::Llm::Canonical::ToolCall.build(
            name: 'check_soil', id: "private-#{model}", arguments: { zone: model == 'a' ? 'north' : 'south' }
          )
          Legion::Extensions::Llm::Canonical::Response.build(model: model, tool_calls: [tool], stop_reason: :tool_use)
        end
      end
    end
  end

  def run_pipeline(function: :converse, observation_tools: ['check_soil'], observation_chars: 200, **overrides)
    controls = { observation_tools: observation_tools, observation_chars: observation_chars }
    args = { seed: 'Should the sprinkler start?', participants: seats, max_turns: 2 }.merge(overrides)
    report = Legion::Settings.with_overlay(extensions: { llm: { plexus: controls } }) do
      PlexusTaskPipeline.open do |pipeline|
        pipeline.run(runner: :converse, function: function, args: args)
      end
    end

    report.fetch(:branches)
  end

  it 'lets both model seats independently execute a shared sensor through the native catalog' do
    results = run_pipeline
    expect(results).to contain_exactly(include(status: 'completed', turns: 2, success: true))
    result = results.first
    expect(result[:dispatches].map { |dispatch| dispatch[:task_id] }.uniq.size).to eq(2)
    expect(inventory.calls.map { |call| call[:tools].keys }).to all(include(:check_soil))
    expect(inventory.calls.map { |call| call[:instance] }).to eq(%w[here here there there])

    inventory.calls.values_at(1, 3).each do |round|
      own = round[:messages].last(2)
      expect(own.map(&:role)).to eq(%i[assistant tool])
      expect(own.last.tool_call_id).to eq(own.first.tool_calls.first.id)
    end

    peer = inventory.calls[2][:messages]
    expect(peer.map(&:role)).to eq(%i[system user])
    expect(peer.last.content).to include('Final answer', 'high', 'check_soil')
    expect(peer.last.content).not_to match(/private-|north|tool_use/)
    observations = result[:transcript].map { |turn| Legion::JSON.load(turn[:observations].first[:text]) }
    expect(observations).to eq([{ moisture: 'high' }, { moisture: 'low' }])
    expect(Legion::JSON.dump(result)).not_to match(/private-|north|south|tool_call_id/)
  end

  it 'withholds tool results when the operator has not allowed the observation' do
    result = run_pipeline(observation_tools: []).first
    expect(result[:success]).to be(true)
    expect(inventory.calls.size).to eq(4)
    expect(inventory.calls[1][:messages].last.content).to include('high')
    expect(inventory.calls[2][:messages].last.content).to eq('Final answer')
    expect(Legion::JSON.dump(result)).not_to match(/high|low|check_soil|private-/)
  end

  it 'keeps approved role-inverted observations after a scramble and marks truncation' do
    result = run_pipeline(max_turns: 4, scramble_after: 2, observation_chars: 9).first
    expect(result[:transcript].map { |turn| turn[:producer] }).to eq(%w[timer gauge gauge timer])
    expect(result[:transcript].first[:observations]).to eq([{ name: 'check_soil', text: '{"moistur', truncated: true }])
    expect(inventory.calls[4][:messages].last.content).to include('"truncated":true')
  end

  it 'reuses the recorded observations when Transformer fans out the shared prefix' do
    finals = run_pipeline(function: :compare, max_turns: 4, scramble_after: 2)
    expect(finals.map { |arm| arm[:branch] }).to contain_exactly('control', 'scrambled')
    control, scrambled = finals.sort_by { |arm| arm[:branch] }
    expect(control[:transcript].take(2)).to eq(scrambled[:transcript].take(2))
    expect(control[:transcript].first[:observations].first[:text]).to include('high')
    expect(control[:dispatches][2][:projection_sha256]).to eq(scrambled[:dispatches][2][:projection_sha256])
    expect(inventory.calls.length).to eq(12)
  end
end
