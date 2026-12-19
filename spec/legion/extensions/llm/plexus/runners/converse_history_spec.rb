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
