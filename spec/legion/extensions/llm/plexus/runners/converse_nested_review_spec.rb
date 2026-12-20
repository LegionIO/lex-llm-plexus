# frozen_string_literal: true

require 'spec_helper'
require 'support/offline_inventory'
require 'support/task_pipeline'

RSpec.describe Legion::Extensions::Llm::Plexus::Runners::Converse do
  let(:inventory) { PlexusOfflineInventory.new }
  let(:seats) { pair(prefix: 'outer') }
  let(:reviewers) { [pair(prefix: 'middle'), pair(prefix: 'leaf')] }
  let(:question) { 'Given the timer reading, should we stop watering?' }
  let(:narrower) { 'Did the timeout expire after ten minutes?' }
  let(:task) { 'Outer premise' }
  let(:review_tool) { Legion::Extensions::Llm::Plexus::Helpers::Review::TOOL_NAME }

  around do |example|
    inventory.with_inventory do
      Legion::Settings.with_overlay(extensions: { llm: { plexus: { deathmatch_turns: 2 } } }) { example.run }
    end
  end

  def pair(prefix:)
    %w[a b].map do |letter|
      id = "#{prefix}-#{letter}"
      { id: id, provider: :local, model: id, instance: id }
    end
  end

  def response(model:, text: '', ask: nil)
    if ask
      call = Legion::Extensions::Llm::Canonical::ToolCall.build(
        id: "call-#{model}", name: review_tool, arguments: { question: ask }
      )
    end
    Legion::Extensions::Llm::Canonical::Response.build(
      text: text, model: model, stop_reason: call ? :tool_use : :end_turn, tool_calls: [call].compact,
      usage: Legion::Extensions::Llm::Canonical::Usage.build(input_tokens: 3, output_tokens: 2)
    )
  end

  def next_response(model:, messages:, depth:, index:, close:)
    if index.zero? && depth < 2 && messages.last.role != :tool && !messages.last.content.include?('Shared review result')
      return response(model: model, ask: depth.zero? ? question : narrower)
    end

    text = depth.zero? ? 'Stop now.' : "Decision: yes\nEvidence: #{model} check."
    text += "\n[[DONE]]" if close
    response(model: model, text: text)
  end

  def publish_tree(close: false)
    [seats, *reviewers].each_with_index do |level, depth|
      level.each_with_index do |seat, index|
        inventory.publish(**seat, tools: close || depth < 2) do |model:, messages:, **|
          next_response(model: model, messages: messages, depth: depth, index: index, close: close)
        end
      end
    end
  end

  def run_tree(**options)
    publish_tree
    args = { seed: task, participants: seats, max_turns: 2, reviewers: reviewers }.merge(options)
    PlexusTaskPipeline.open { |pipeline| pipeline.run(runner: :converse, function: :converse, args: args) }
  end

  it 'carries the same evidence in the parent and Tasker review tree' do
    context = 'The calibrated clock read 11 minutes.'
    report = run_tree(review_context: context)
    expect(report.fetch(:branches).first[:success]).to be(true)
    inventory.calls.each do |call|
      baseline = call[:messages].first.content
      expect(baseline).to include(context)
      expect(baseline).not_to include(task) unless call[:model].start_with?('outer')
    end
  end

  it 'preserves synchronous tool timing and links nested replies without sending IDs or the parent history to reviewers' do
    audits = []
    allow(Legion::LLM::Audit).to receive(:emit_prompt) { |event|
      audits << event
      :published
    }
    publish_tree
    context = 'The calibrated clock read 11 minutes.'
    result = Legion::Settings.with_overlay(extensions: { llm: { plexus: { task_chains: false } } }) do
      described_class.converse(seed: task, participants: seats, max_turns: 2, reviewers: reviewers, review_context: context)
    end
    expect(result[:success]).to be(true)
    expect(audits.size).to eq(6)
    expect(inventory.calls.last[:messages].last.content).to include('middle-a check', 'leaf-a check', question, narrower)
    expect(result[:reviews].first).to include(question: question, transcript: an_instance_of(Array), positions: an_instance_of(Array))
    expect(result[:reviews].first[:reviews].first).to include(question: narrower, turns: 2)
    calls = audits.flat_map { |event| event.fetch(:tools_used) }
    expect(calls.size).to eq(2)
    expect(calls).to all(include(name: review_tool, duration_ms: a_kind_of(Integer)))
    outer = result[:reviews].first
    child = outer[:reviews].first
    ids = outer.fetch(:request_ids) + child.fetch(:request_ids)
    expect(ids.uniq.size).to eq(4)
    expect(ids + result[:dispatches].map { |entry| entry[:request_id] }).to match_array(audits.map { |entry| entry[:request_id] })
    inventory.calls.each do |entry|
      texts = entry[:messages].map(&:content).join
      expect(texts).not_to match(/req_[a-f0-9]{24}/)
      expect(texts).to include(context)
      expect(texts).not_to include(task) unless entry[:model].start_with?('outer')
    end
  end

  [2, 0].each do |turns|
    it "uses the outer review policy for max_turns=#{turns} even when each review ends by vote" do
      publish_tree(close: true)
      settings = { task_chains: false, deathmatch_turns: 0 }
      result = Legion::Settings.with_overlay(extensions: { llm: { plexus: settings } }) do
        described_class.compare(seed: task, participants: seats, max_turns: turns, scramble_after: 1, reviewers: reviewers)
      end
      expect(result[:success]).to be(true)
      opening = result[:control][:reviews].first
      expect(result[:scrambled][:reviews].first).to eq(opening)
      expect(opening[:reviews]).to contain_exactly(include(depth: 2, completion: :all_done))
      leaves = inventory.calls.select { |call| call[:model].start_with?('leaf-') }
      expect(leaves).not_to be_empty
      expect(leaves.map { |call| call[:tools].key?(review_tool.to_sym) }.uniq).to eq([turns.zero?])
    end
  end

  it 'preserves an open-ended parent across nested Tasker reviews with a finite host default' do
    publish_tree(close: true)
    args = { seed: task, participants: seats, max_turns: 0, reviewers: reviewers }
    settings = { task_chains: true, deathmatch_turns: 4, review_depth: 3 }
    report = Legion::Settings.with_overlay(extensions: { llm: { plexus: settings } }) do
      PlexusTaskPipeline.open { |host| host.run(runner: :converse, function: :converse, args: args) }
    end

    outer = report[:branches].fetch(0)
    expect(outer).to include(success: true, completion: 'all_done', turns: 2)
    middle = outer[:reviews].fetch(0)
    expect(middle).to include(depth: 1, completion: 'all_done', turns: 2)
    expect(middle[:reviews]).to contain_exactly(include(depth: 2, completion: 'all_done', turns: 2))
    leaves = inventory.calls.select { |call| call[:model].start_with?('leaf-') }
    expect(leaves.length).to eq(2)
    expect(leaves).to all(satisfy { |call| call[:tools].key?(review_tool.to_sym) })
  end

  it 'shares an incomplete review status without publishing unaccepted text' do
    seats.each_with_index do |seat, index|
      inventory.publish(**seat, tools: true) do |model:, messages:, **|
        if index.zero? && messages.last.role != :tool
          response(model: model, ask: question)
        else
          response(model: model, text: 'There is insufficient evidence.')
        end
      end
    end
    inventory.publish(**reviewers.first.first, tools: true) do |model:, **|
      Legion::Extensions::Llm::Canonical::Response.build(model: model, text: 'partial draft', stop_reason: :max_tokens)
    end
    result = Legion::Settings.with_overlay(extensions: { llm: { plexus: { task_chains: false } } }) do
      described_class.converse(seed: task, participants: seats, max_turns: 2, reviewers: reviewers)
    end
    expect(result).to include(success: true, turns: 2)
    receipt = result[:reviews].first
    expect(receipt).to include(status: :error, turns: 0, outcome: :unresolved, request_ids: [])
    expect(receipt[:error]).to include(stop_reason: :max_tokens, request_id: a_string_starting_with('req_'))
    returned = inventory.calls.find { |call| call[:messages].last.role == :tool }[:messages].last.content
    expect(returned).to include('unresolved', 'max_tokens')
    expect(returned).not_to match(/req_|partial draft/)
    expect(Legion::JSON.dump(result[:transcript])).not_to include('partial draft')
  end

  it 'shares both levels with the peer and charges each review once' do
    report = run_tree
    completed = report[:tasks].select { |row| row[:status] == 'task.completed' }
    result = report.fetch(:branches).first
    expect(result).to include(success: true, turns: 2)
    expect(result[:usage]).to include(input_tokens: 24, output_tokens: 16)
    # Two requests, four reviewer answers, and two public answers are distinct jobs.
    expect(completed.drop(1).size).to eq(8)
    expect(completed.drop(1).map { |row| row[:master_id] }.uniq).to eq([report[:root][:task_id]])
    reviews = completed.filter_map { |row| row.dig(:results, :review) }
    expect(reviews.map { |item| item[:depth] }).to eq([2, 1])
    expect(reviews.map { |item| item[:session_id] }.uniq.size).to eq(2)
    expect(reviews.map { |item| item[:request_task_id] }).to eq([completed[2][:id], completed[1][:id]])
    expect(reviews).to all(include(status: 'completed', turns: 2, outcome: 'agreement'))
    expect(result[:reviews]).to eq([reviews.last])
    expect(inventory.calls.map { |call| call[:model] }).to eq(%w[outer-a outer-a middle-a middle-a leaf-a leaf-b middle-a middle-b outer-a outer-b])
    expect(inventory.calls[2][:messages].last.content).to include(question)
    expect(inventory.calls[2][:messages].last.content).not_to include(task)
    expect(inventory.calls[4][:messages].last.content).to include(narrower)
    expect(inventory.calls[4][:messages].last.content).not_to match(/Outer premise|timer reading/)
    expect(inventory.calls[4][:tools]).not_to have_key(review_tool.to_sym)
    expect(inventory.calls[6][:messages].last.content).to include('leaf-a check')
    expect(inventory.calls[7][:messages].last.content).to include('leaf-a check')
    expect(inventory.calls[8][:messages].last.content).to include('middle-a check')
    expect(inventory.calls[8][:messages].last.content).to include('leaf-a check')
    expect(inventory.calls.last[:messages].last.content).to include('Stop now.', 'middle-a check', 'leaf-a check', question, narrower)
    expect(result[:reviews].first[:reviews]).to contain_exactly(include(question: narrower, outcome: 'agreement'))
    expect(result[:reviews].first[:transcript].length).to eq(2)
  end

  context 'when a reviewer repeats its ancestor question' do
    let(:narrower) { "  #{question}  " }

    it 'stops before invoking the next level' do
      report = run_tree
      expect(report[:tasks].last).to include(status: 'task.failed')
      expect(report[:tasks].last[:results]).to include(success: false, turns: 0, outcome: 'unresolved')
      expect(inventory.calls.map { |call| call[:model] }).to eq(%w[outer-a outer-a middle-a middle-a])
    end
  end

  it 'refuses a tree deeper than the host limits before any dispatch' do
    %i[review_depth review_limit].each do |limit|
      Legion::Settings.with_overlay(extensions: { llm: { plexus: { limit => 1 } } }) do
        expect do
          described_class.converse(seed: task, participants: seats, reviewers: reviewers)
        end.to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /depth or budget/)
      end
    end
    expect(inventory.calls).to be_empty
  end
end
