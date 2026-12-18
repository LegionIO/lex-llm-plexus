# frozen_string_literal: true

require 'spec_helper'
require 'support/offline_inventory'
require 'support/task_pipeline'

RSpec.describe Legion::Extensions::Llm::Plexus::Runners::Converse do
  let(:inventory) { PlexusOfflineInventory.new }
  let(:first_seat) { { id: :a, provider: 'offline', instance: 'first', model: 'fixture' } }
  let(:second_seat) { { id: :b, provider: 'offline', instance: 'second', model: 'fixture' } }

  around do |example|
    inventory.with_inventory { example.run }
  end

  def execute(other: second_seat)
    args = { seed: 'Question', participants: [first_seat, other], max_turns: 4 }
    report = PlexusTaskPipeline.open { |pipeline| pipeline.run(runner: :converse, function: :converse, args: args) }
    report[:tasks].find { |task| task[:results]&.[](:continue) == false }.fetch(:results)
  end

  it 'reaches the exact local inventory lanes and includes each public turn exactly once' do
    inventory.publish(**first_seat)
    inventory.publish(**second_seat)
    result = execute
    expect(result).to include(status: 'completed', turns: 4)
    expect(result[:usage]).to include(input_tokens: 12, output_tokens: 8)
    expect(inventory.calls.map { |call| call[:instance] }).to eq(%w[first second first second])
    baseline = Legion::Extensions::Llm::Plexus::Helpers::Modes.baseline_for(mode: :find_a_solution, seed: 'Question')
    dialogue = inventory.calls.map do |call|
      messages = call[:messages]
      expect(messages.first.role).to eq(:system)
      expect(messages.first.content).to eq(baseline)
      expect(messages).to all(be_a(Legion::Extensions::Llm::Canonical::Message))
      messages.drop(1).map { |message| [message.role, message.content] }
    end
    expect(dialogue).to eq([
                             [[:user, 'Question']],
                             [[:user, 'response 1']],
                             [[:user, 'Question'], [:assistant, 'response 1'], [:user, 'response 2']],
                             [[:user, 'response 1'], [:assistant, 'response 2'], [:user, 'response 3']]
                           ])
    expect(Legion::JSON.dump(result)).not_to match(/private reasoning|private-signature/)
  end

  %i[provider instance model].each do |pin|
    it "keeps only the completed prefix when the #{pin} pin cannot be satisfied" do
      inventory.publish(**first_seat)
      unavailable = first_seat.merge(id: :b, pin => 'missing')
      expect(execute(other: unavailable)).to include(status: 'error', success: false, turns: 1)
      expect(inventory.calls.size).to eq(1)
    end
  end

  it 'honors a host policy that disables tool rounds' do
    tool = Legion::Extensions::Llm::Canonical::ToolCall.build(name: 'legion_list_all_tools', arguments: {})
    inventory.publish(**first_seat, tool_call: tool)
    inventory.publish(**second_seat)
    allow(Legion::LLM::Tools::MCPExecution).to receive(:dispatch).and_raise('unexpected tool execution')

    result = Legion::Settings.with_overlay(llm: { tools: { max_rounds: 0 } }) { execute }
    expect(result).to include(status: 'error', turns: 0)
    expect(inventory.calls.size).to eq(1)
    expect(Legion::LLM::Tools::MCPExecution).not_to have_received(:dispatch)
  end
end
