# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Legion::Extensions::Llm::Plexus::Runners::Converse do
  let(:seed) { 'Measure the soil before watering.' }
  let(:participants) do
    [{ id: :a, model: 'timer', provider: :fixture }, { id: :b, model: 'sensor', provider: :fixture }]
  end

  def start(**)
    described_class.converse(seed: seed, participants: participants, **)
  end

  it 'prepares serializable arguments for the first child without executing any model' do
    allow(Legion::LLM::Inference::Executor).to receive(:new).and_call_original
    result = start
    expect(Legion::LLM::Inference::Executor).not_to have_received(:new)
    expect(result).to include(success: true, continue: true, turns: 0)
    state = Legion::JSON.load(Legion::JSON.dump(result)).fetch(:next_turn).fetch(:plexus)
    expect(state[:session]).to include(seed: seed, mode: 'find_a_solution', max_turns: 10, id: result[:run_id])
    expect(state).to include(branch: 'single', turn_task_ids: [])
    expect(state[:session][:participants].map { |seat| seat[:id] }).to eq(%w[a b])
  end

  it 'captures the turn controls without carrying a legacy output limit' do
    Legion::Settings.with_overlay(extensions: { llm: { plexus: { max_turns: 3, turn_limit: 4, temperature: 0.2, max_tokens: 178 } } }) do
      session = start.fetch(:next_turn).fetch(:plexus).fetch(:session)
      expect(session).to include(max_turns: 3)
      expect(session[:metadata]).to include(temperature: 0.2)
      expect(session[:metadata]).not_to have_key(:max_tokens)
      expect { start(max_turns: 5) }.to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError)
    end
  end

  it 'reports invalid input to the active runner and preserves exceptions outside its task' do
    context = { runner_class: described_class.name, function: 'compare' }
    Legion::Context.with_task_context(context) do
      result = described_class.compare(seed: seed, participants: participants, max_turns: 1, scramble_after: 1)
      expect(result).to include(success: false, continue: false, error: include(code: :invalid_session, message: /scramble_after/))
      expect(described_class.compare(seed: seed, participants: participants)).to include(error: include(code: :invalid_session))
      expect { start(max_turns: -1) }.to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError)
    end
  end

  it 'does not claim invalid native tool calls as successful task results' do
    previous = Thread.current[:legion_current_tool_name]
    Thread.current[:legion_current_tool_name] = 'legion-llm_plexus-converse-converse'
    Legion::Context.with_task_context(runner_class: described_class.name, function: :converse) do
      expect { start(max_turns: -1) }.to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /max_turns/)
    end
  ensure
    Thread.current[:legion_current_tool_name] = previous
  end

  it 'never forwards task metadata or arbitrary tool and executor arguments as conversation state' do
    result = start(task_id: 100, tools: ['shell'], executor_runner: 'foreign', caller: { roles: [:admin] })
    expect(Legion::JSON.dump(result)).not_to match(/"task_id"|shell|foreign|admin|caller/)
  end

  it 'shares supplied evidence across participants and nested reviewers' do
    note = +'Dispatch note from the operator.'
    state = start(reviewers: participants, review_context: note).fetch(:next_turn).fetch(:plexus)
    note.clear
    expect(state.dig(:review, :review_context)).to eq('Dispatch note from the operator.')
    expect(state.dig(:review, :review_context)).to be_frozen
    expect(state.dig(:session, :metadata, :baseline)).to include('Dispatch note')
    expect(described_class.definition_for(:compare).dig(:inputs, :properties, :review_context, :type)).to eq('string')
    tool = Legion::Extensions::Llm::Plexus::Runners::Deathmatch.definition_for(:request)
    expect(tool.dig(:inputs, :properties)).not_to have_key(:review_context)
  end

  it 'rejects invalid seats and interventions before publishing any state' do
    [{ participants: [] }, { participants: [participants.first, participants.first] },
     { review_context: false }, { reviewers: participants, review_context: ' ' },
     { max_turns: -1 }, { max_turns: 'until_done' }, { scramble_after: 0 }, { scramble_after: 10 },
     { mode: 'made_up' }, { substitutions: [{ turn: 1, provider: 'missing' }] }].each do |entry|
      expect { start(**entry) }.to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError)
    end
  end
end
