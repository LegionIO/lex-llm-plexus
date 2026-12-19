# frozen_string_literal: true

require 'spec_helper'
require 'support/offline_inventory'
require 'support/task_pipeline'

RSpec.describe Legion::Extensions::Llm::Plexus::Runners::Converse do
  let(:inventory) { PlexusOfflineInventory.new }
  let(:seats) { %w[outer-a outer-b].map { |name| seat(name: name) } }
  let(:reviewers) { %w[child-a child-b].map { |name| seat(name: name) } }
  let(:interim) { 'Provisional answer while waiting' }
  let(:question) { 'Did the sensor indicate rain?' }
  let(:tool_name) { Legion::Extensions::Llm::Plexus::Helpers::Review::TOOL_NAME }

  def seat(name:)
    { id: name, instance: name, model: name, provider: 'fixture' }
  end

  def reply(model:, text:, calls: [])
    Legion::Extensions::Llm::Canonical::Response.build(
      text: text, model: model, tool_calls: calls, stop_reason: calls.empty? ? :end_turn : :tool_use,
      usage: Legion::Extensions::Llm::Canonical::Usage.build(input_tokens: 4, output_tokens: 2)
    )
  end

  def request_review(model:)
    call = Legion::Extensions::Llm::Canonical::ToolCall.build(
      name: tool_name, id: "review-#{model}", arguments: { question: question }
    )
    reply(model: model, text: '', calls: [call])
  end

  def run_pair
    args = { seed: 'Outer task', participants: seats, reviewers: reviewers, max_turns: 2 }
    PlexusTaskPipeline.open do |pipeline|
      report = pipeline.run(runner: :converse, function: :converse, args: args)
      yield report if block_given?
      report
    end
  end

  around do |example|
    inventory.with_inventory { example.run }
  end

  before do
    inventory.publish(**seats.first, tools: true) do |model:, messages:, **|
      if messages.last.role == :tool
        reply(model: model, text: interim)
      elsif messages.last.content.include?('Shared review result')
        reply(model: model, text: 'Skip watering.')
      else
        request_review(model: model)
      end
    end
    inventory.publish(**seats.last, tools: true) { |model:, **| reply(model: model, text: 'Check again tomorrow.') }
    reviewers.each do |reviewer|
      inventory.publish(**reviewer) do |model:, **|
        reply(model: model, text: "review notes\nDecision: yes\nEvidence: rain detected")
      end
    end
  end

  it 'resumes the speaker and shares the complete review with the peer and caller' do
    report = run_pair
    completed = report[:tasks].select { |row| row[:status] == 'task.completed' }
    result = report.fetch(:branches).first
    expect(result).to include(success: true, turns: 2)
    expect(result[:reviews]).to contain_exactly(include(outcome: 'agreement', turns: 4))
    expect(result[:usage]).to include(input_tokens: 28, output_tokens: 14)
    expect(inventory.calls.map { |entry| entry[:instance] }).to eq(%w[outer-a outer-a child-a child-b child-a child-b outer-a outer-b])
    children = inventory.calls.slice(2, 4)
    expect(children.first[:messages].last.content).to include(question)
    expect(children.flat_map { |call| call[:messages].map(&:content) }.join).not_to include('Outer task')
    expect(children).to all(satisfy { |call| !call[:tools].key?(tool_name.to_sym) })
    expect(completed[2][:function_args].to_s).not_to include('Outer task')
    expect(completed[6][:function_args].to_s).to include('rain detected')
    expect(completed[7][:function_args].to_s).to include('rain detected')
    observation = inventory.calls[-2][:messages].last
    expect(observation.role).to eq(:user)
    expect(observation.content).to include('agreement', 'rain detected')
    expect(observation.content).to include(question, 'review notes', 'child-a', 'child-b')
    expect(observation.content).not_to include('session_id')
    expect(inventory.calls.last[:messages].map(&:role)).to eq(%i[system user])
    expect(inventory.calls.last[:messages].last.content).to include('Skip watering.', 'rain detected', question)
    expect(result[:reviews].first[:transcript].length).to eq(4)
    expect(result[:reviews].first[:positions]).to all(include(evidence: 'rain detected'))
    expect(Legion::JSON.dump(result)).not_to match(/review-outer|Provisional/)
  end

  context 'when the provider waits without a provisional reply' do
    let(:interim) { '' }

    it 'uses the verified review intent and resumes the caller' do
      report = run_pair
      expect(report[:branches]).to contain_exactly(include(success: true, turns: 2))
      expect(inventory.calls.last[:messages].last.content).to include('Skip watering.', 'rain detected', question)
    end
  end

  it 'refuses a child from another master or a larger grant than its issuer recorded' do
    Legion::Settings.with_overlay(extensions: { llm: { plexus: { review_limit: 2 } } }) do
      run_pair do |report|
        delegation = Legion::Extensions::Llm::Plexus::Helpers::Delegation
        invalid = Legion::Extensions::Llm::Plexus::InvalidSessionError
        source = report[:tasks].fetch(1)
        issued = source.dig(:results, :next_turn, :plexus)
        grant = issued[:review]
        result = { session_id: issued[:session][:id], fleet: issued[:fleet] }
        expect do
          delegation.resume(state: issued, result: result, master_id: source[:master_id] + 1)
        end.to raise_error(invalid, /requesting task/)
        changed = issued.merge(review: grant.merge(available: grant[:available] + 1))
        expect do
          delegation.resume(state: changed, result: result, master_id: source[:master_id])
        end.to raise_error(invalid, /requesting task/)
      end
    end
  end

  it 'removes review availability across the entire run after exhausting the budget' do
    Legion::Settings.with_overlay(extensions: { llm: { plexus: { review_limit: 1 } } }) do
      run_pair
      expect(inventory.calls.first[:tools]).to have_key(tool_name.to_sym)
      expect(inventory.calls.last[:tools]).not_to have_key(tool_name.to_sym)
      expect(inventory.calls.count { |entry| entry[:instance].start_with?('child') }).to eq(4)
    end
  end

  it 'rejects invalid review panels before calling a provider' do
    [seats.take(1), seats + reviewers].each do |invalid|
      expect { described_class.converse(seed: 'Question', participants: seats, reviewers: invalid) }
        .to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError)
    end
    expect(inventory.calls).to be_empty
  end
end
