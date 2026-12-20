# frozen_string_literal: true

require 'spec_helper'
require 'support/offline_inventory'
require 'support/task_pipeline'

RSpec.describe Legion::Extensions::Llm::Plexus::Runners::Deathmatch do
  let(:inventory) { PlexusOfflineInventory.new }
  let(:question) { 'Can the timer stop the sprinklers when a sensor fails?' }
  let(:seats) do
    [{ id: :first, provider: :offline, model: 'fixture', instance: 'timer' },
     { id: :second, provider: :offline, model: 'fixture', instance: 'sensor' }]
  end
  let(:support) { "Decision: yes\nEvidence: Timer cut power." }
  let(:objection) { "Decision: no\nEvidence: Valve stayed open." }

  around do |example|
    inventory.with_inventory { example.run }
  end

  def publish(replies:, routes: seats)
    routes.each do |route|
      inventory.publish(**route) do |model:, **|
        Legion::Extensions::Llm::Canonical::Response.build(
          model: model, text: replies.fetch(inventory.calls.size - 1), stop_reason: :end_turn,
          thinking: Legion::Extensions::Llm::Canonical::Thinking.build(content: 'private reasoning', signature: 'private-signature'),
          usage: Legion::Extensions::Llm::Canonical::Usage.build(input_tokens: 5, output_tokens: 3)
        )
      end
    end
  end

  def review(**options)
    payload = { question: question, participants: seats }.merge(options)
    PlexusTaskPipeline.open do |pipeline|
      pipeline.run(runner: :deathmatch, function: :deathmatch, args: payload)
    end
  end

  def terminal_task(report)
    report.fetch(:tasks).find { |task| task[:results].is_a?(Hash) && task[:results][:continue] == false }
  end

  it 'returns the full review alongside final positions and accounting' do
    publish(replies: ['first draft', objection, "prior discussion\n#{support}", "Decision: yes\r\nEvidence: Timed out.\r\n"])
    report = review
    expect(report[:root][:result]).to include(continue: true, turns: 0)
    expect(inventory.calls.map { |call| call[:instance] }).to eq(%w[timer sensor timer sensor])
    task = terminal_task(report)
    expect(task).to include(status: 'task.completed', master_id: report[:root][:task_id])
    result = task.fetch(:results)
    expect(result).to include(question: question, participants: %w[first second])
    expect(result[:transcript].map { |turn| turn[:content] }).to include('first draft', objection, "prior discussion\n#{support}")
    expect(result[:dispatches].map { |row| row[:request_id] }).to eq(result[:request_ids])
    expect(result[:request_ids].uniq.size).to eq(4)
    expect(result).to include(success: true, status: 'completed', turns: 4, outcome: 'agreement',
                              branch: 'review', run_id: report[:root][:result][:run_id])
    expect(result[:positions]).to eq([
                                       { decision: 'yes', evidence: 'Timer cut power.' }, { decision: 'yes', evidence: 'Timed out.' }
                                     ])
    expect(result[:usage]).to include(input_tokens: 20, output_tokens: 12)
    expect(Legion::JSON.dump(result)).not_to match(/private reasoning|private-signature/)
  end

  it 'retains input order on odd turn counts and preserves disagreement' do
    publish(replies: [objection, objection, support])
    result = terminal_task(review(max_turns: 3)).fetch(:results)
    expect(result).to include(outcome: 'disagreement', turns: 3, success: true)
    expect(result[:positions].map { |position| position[:decision] }).to eq(%w[yes no])
  end

  it 'isolates the review from parent history, tools and orchestration overrides' do
    publish(replies: [support, objection])
    report = review(max_turns: 2, seed: 'outer', mode: :agreement, conversation_id: 'outer', history: ['outer'],
                    tools: ['outer'], scramble_after: 1, substitutions: [{ turn: 2, model: 'outer' }])
    expect(terminal_task(report)[:results]).to include(success: true, turns: 2, branch: 'review')
    expect(inventory.calls.map { |call| call[:instance] }).to eq(%w[timer sensor])
    inventory.calls.each do |call|
      messages = call[:messages]
      expect(messages.map(&:role)).to eq(%i[system user])
      expect(messages.first.content).to include(question, described_class.settings[:modes][:adversarial])
      expect(messages.map(&:content).join).not_to match(/outer|private/)
      expect(call[:tools].to_h.keys.map(&:to_s)).not_to include('outer')
    end
    expect(inventory.calls.first[:messages].last.content).to start_with(question)
    expect(inventory.calls.last[:messages].last.content).to eq(support)
  end

  it 'preserves an explicit unresolved answer with its missing fact' do
    publish(replies: [support, "Decision: unresolved\nEvidence: No timing record."])
    result = terminal_task(review(max_turns: 2)).fetch(:results)
    expect(result).to include(success: true, outcome: 'unresolved')
    expect(result[:positions].last).to eq(decision: 'unresolved', evidence: 'No timing record.')
  end

  it 'refuses to infer agreement from prose, ambiguous answers or empty evidence' do
    malformed = ['yes', 'Decision: yes', "Decision: yes or no\nEvidence: uncertain", "Decision: yes\nEvidence:   ", "#{support}\nextra text"]
    publish(replies: malformed.flat_map { |answer| [support, answer] })
    malformed.size.times do
      result = terminal_task(review(max_turns: 2)).fetch(:results)
      expect(result[:outcome]).to eq('unresolved')
      expect(result[:positions].last).to eq(decision: 'unresolved', evidence: nil)
    end
  end

  it 'withholds evidence over the configured limit and enforces the turn cap' do
    publish(replies: ["Decision: no\nEvidence: Test", objection])
    overrides = { deathmatch_turns: 2, deathmatch_turn_limit: 3, deathmatch_evidence_chars: 4 }
    Legion::Settings.with_overlay(extensions: { llm: { plexus: overrides } }) do
      result = terminal_task(review).fetch(:results)
      expect(result).to include(turns: 2, outcome: 'unresolved')
      expect(result[:positions].first).to eq(decision: 'no', evidence: 'Test')
      expect(result[:positions].last).to eq(decision: 'unresolved', evidence: nil)
      expect(review(max_turns: 4).dig(:root, :result)).to include(success: false, continue: false, error: include(code: :invalid_session))
    end
  end

  it 'fails the child on an unavailable route and withholds partial conclusions' do
    publish(replies: [support], routes: seats.take(1))
    report = review
    task = terminal_task(report)
    expect(task).to include(status: 'task.failed', master_id: report[:root][:task_id])
    expect(task[:id]).to eq(report[:tasks].last[:id])
    result = task.fetch(:results)
    expect(result).to include(success: false, status: 'error', outcome: 'unresolved', positions: [], turns: 1)
    expect(result[:error]).to eq(code: 'dispatch_failed', turn: 2)
    expect(result[:usage]).to include(input_tokens: 5, output_tokens: 3)
    expect(result[:transcript]).to contain_exactly(include(content: support))
    expect(result[:dispatches].size).to eq(1)
    expect(Legion::JSON.dump(result)).not_to match(/private reasoning|private-signature/)
    expect(inventory.calls.length).to eq(1)
  end

  it 'prevents a standalone deathmatch from asking its own question again in a child review' do
    inventory.publish(**seats.first, tools: true) do |messages:, model:, **|
      if messages.last.role == :tool
        Legion::Extensions::Llm::Canonical::Response.build(model: model, text: 'Waiting.', stop_reason: :end_turn)
      else
        call = Legion::Extensions::Llm::Canonical::ToolCall.build(
          name: Legion::Extensions::Llm::Plexus::Helpers::Review::TOOL_NAME, id: 'ask-again', arguments: { question: "  #{question}  " }
        )
        Legion::Extensions::Llm::Canonical::Response.build(model: model, tool_calls: [call], stop_reason: :tool_use)
      end
    end

    report = review(max_turns: 2, reviewers: seats)
    expect(report[:tasks].map { |row| row[:status] }).to eq(%w[task.completed task.failed])
    expect(terminal_task(report)[:results]).to include(status: 'error', turns: 0, outcome: 'unresolved')
    expect(inventory.calls.size).to eq(2)
  end

  it 'rejects an invalid review before acknowledging a Tasker handoff' do
    context = Legion::Context::SessionContext.new(session_id: 'outer', metadata: { plexus_review: :tasker })
    Legion::Context.with_session(context) do
      expect do
        described_class.deathmatch(question: question, participants: seats, max_turns: 1)
      end.to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /turn budget/)
    end
    expect(inventory.calls).to be_empty
  end

  it 'rejects malformed inputs and non-integer turn counts before the first provider call' do
    [{ question: ' ' }, { question: nil }, { participants: seats.take(1) }, { participants: seats + [seats.first.merge(id: :third)] },
     { max_turns: 1 }, { max_turns: '2' }, { max_turns: 'until_done' }].each do |invalid|
      report = review(**invalid)
      expect(report[:root]).to include(success: false, status: 'task.failed')
      expect(report.dig(:root, :result)).to include(continue: false, error: include(code: :invalid_session))
      expect(report[:tasks].size).to eq(1)
    end
    expect(inventory.calls).to be_empty
  end
end
