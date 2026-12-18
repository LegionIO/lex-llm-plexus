# frozen_string_literal: true

require 'spec_helper'
require 'support/offline_inventory'
require 'support/task_pipeline'

RSpec.describe Legion::Extensions::Llm::Plexus::Runners::Converse do
  let(:inventory) { PlexusOfflineInventory.new }
  let(:seed) { 'How do we bound blast radius when a router change ships mid-stream?' }
  let(:participants) do
    [
      { id: :l1, model: 'model-a', provider: :alpha, instance: 'primary' },
      { id: :l2, model: 'model-b', provider: :beta, instance: 'secondary' }
    ]
  end

  around do |example|
    inventory.with_inventory { example.run }
  end

  it 'persists ten alternating native turns and sends the full speaker-relative history to each provider' do
    participants.each { |seat| inventory.publish(**seat) }
    args = { seed: seed, participants: participants, mode: :find_a_solution, max_turns: 10 }
    report = PlexusTaskPipeline.open do |pipeline|
      pipeline.run(runner: :converse, function: :converse, args: args)
    end

    tasks = report.fetch(:tasks).select { |task| task[:status] == 'task.completed' && task[:function_args].key?(:plexus) }
    expect(tasks.size).to eq(10)
    expect(inventory.calls.size).to eq(10)
    expect(inventory.calls.map { |call| call[:model] }).to eq(%w[model-a model-b] * 5)
    expect(inventory.calls.map { |call| call[:instance] }).to eq(%w[primary secondary] * 5)

    final = report.fetch(:branches).first
    expect(tasks.last[:results][:turn_task_ids]).to eq(tasks.map { |task| task[:id] })
    expect(tasks.last[:results]).not_to have_key(:transcript)
    expect(final).to include(status: 'completed', success: true, continue: false, branch: 'single', turns: 10,
                             mode: 'find_a_solution', participants: %w[l1 l2], run_id: report.dig(:root, :result, :run_id))
    expect(final[:dispatches].map { |receipt| receipt[:task_id] }).to eq(tasks.map { |task| task[:id] })
    expect(final[:usage]).to include(input_tokens: 30, output_tokens: 20)
    expect(final[:transcript].size).to eq(10)
    expect(Legion::JSON.dump(tasks)).not_to match(/private reasoning|private-signature/)

    final[:transcript].each_with_index do |turn, index|
      producer = index.even? ? 'l1' : 'l2'
      expect(turn.keys).to contain_exactly(:producer, :content, :index, :usage)
      expect(turn).to include(producer: producer, index: index, content: "response #{index + 1}")
      expect(turn[:usage]).to include(input_tokens: 3, output_tokens: 2)

      # Validate every provider call, including the first, before any later turn can influence it.
      expected = []
      expected << [:user, seed] if producer == 'l1'
      final[:transcript].take(index).each do |prior|
        expected << [prior[:producer] == producer ? :assistant : :user, prior[:content]]
      end
      messages = inventory.calls[index].fetch(:messages).reject { |message| message.role == :system }
      expect(messages.map { |message| [message.role, message.content] }).to eq(expected)
    end
  end
end
