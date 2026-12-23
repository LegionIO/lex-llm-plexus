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
    report, turn_id = PlexusTaskPipeline.open do |pipeline|
      runner = Legion::Data::Model::Runner.first(namespace: Legion::Extensions::Llm::Plexus::Runners::Turn.name)
      function = Legion::Data::Model::Function.first(runner_id: runner.id, name: 'advance')
      [pipeline.run(runner: :converse, function: :converse, args: args), function.id]
    end

    rows = report.fetch(:tasks)
    expect(rows.size).to eq(12)
    expect(rows.first).to include(id: report.dig(:root, :task_id), status: 'task.completed')
    expect(rows.last).to include(function_id: turn_id, status: 'task.skipped', results: include(valid: false))
    rows.each_cons(2) do |parent, child|
      expect(child).to include(parent_id: parent[:id], master_id: rows.first[:id], function_id: turn_id)
    end
    tasks = rows[1...-1]
    expect(tasks).to all(include(status: 'task.completed', function_args: include(plexus: be_a(Hash))))
    completed = report.fetch(:events).select do |event|
      event[:event] == 'task.completed' && event[:runner_class].to_s == Legion::Extensions::Llm::Plexus::Runners::Turn.name
    end
    expect(completed.map { |event| event[:task_id] }).to match_array(tasks.map { |task| task[:id] })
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
