# frozen_string_literal: true

require 'spec_helper'
require 'support/offline_inventory'
require 'support/task_pipeline'

RSpec.describe Legion::Extensions::Llm::Plexus::Helpers::TurnInput do
  let(:config) do
    Legion::Extensions::Llm::Plexus.default_settings.merge(
      task_chains: true, deathmatch_evidence_chars: 48, private_review_limit: 3, observation_chars: 64
    )
  end
  let(:seats) do
    %w[timer sensor].map { |name| { id: name, provider: :offline, model: 'fixture', instance: name } }
  end
  let(:args) { { seed: 'Should we water the garden?', participants: seats, max_turns: 4 } }
  let(:invalid) { Legion::Extensions::Llm::Plexus::InvalidSessionError }

  def start(**)
    described_class.start(config: config, mode: nil, **args, **).fetch(:next_turn).fetch(:plexus)
  end

  def validate(state:, **overrides)
    session = Legion::Extensions::Llm::Plexus::Session.from_h(value: state.fetch(:session))
    described_class.validate!(state: state, session: session, config: config.merge(overrides))
  end

  describe '.validate!' do
    it 'requires an explicit Boolean in serialized work so resumption cannot change routes' do
      state = start(fleet: true)
      expect { validate(state: state) }.not_to raise_error
      expect { validate(state: state.except(:fleet)) }.to raise_error(invalid, /fleet/)
      expect { validate(state: state.merge(fleet: 'false')) }.to raise_error(invalid, /fleet/)
    end

    it 'rejects invalid temperatures and checks captured controls against the current worker limits' do
      state = start
      session = state.fetch(:session)
      expect { validate(state: state) }.not_to raise_error
      [nil, '0', -1, Float::NAN, Float::INFINITY].each do |value|
        controls = session.fetch(:metadata).merge(temperature: value)
        changed = state.merge(session: session.merge(metadata: controls))
        expect { validate(state: changed) }.to raise_error(invalid, /temperature/)
      end
      %i[turn_limit observation_chars].each do |key|
        expect { validate(state: state, key => 1) }.to raise_error(invalid)
      end
    end

    it 'rejects conflicting branches and invalid fork boundaries' do
      prefix = start(fork_after: 2)
      expect { validate(state: prefix) }.not_to raise_error
      [{ branch: 'unrecognized' }, { branch: 'single' }, { run_id: 'other' },
       { fork_after: 0 }, { fork_after: 4 }, { scramble_after: 2 }].each do |change|
        expect { validate(state: prefix.merge(change)) }.to raise_error(invalid, /branch|boundary/)
      end
    end

    it 'enforces the review horizon and evidence limit again on receipt' do
      state = start(review: true)
      expect { validate(state: state, deathmatch_turn_limit: 2) }.to raise_error(invalid, /budget/)
      [0, nil, config[:deathmatch_evidence_chars] + 1].each do |limit|
        expect { validate(state: state.merge(evidence_chars: limit)) }.to raise_error(invalid, /evidence/)
      end
    end

    it 'rejects malformed, overdrawn and misattributed review grants' do
      state = start(reviewers: seats)
      grant = state.fetch(:review)
      expect { validate(state: state) }.not_to raise_error
      [nil, grant.except(:trail), grant.merge(available: -1), grant.merge(available: grant[:available] + 1),
       grant.merge(request_task_id: 1)].each do |review|
        expect { validate(state: state.merge(review: review)) }.to raise_error(invalid, /review/)
      end
    end
  end

  describe 'native Turn advancement' do
    let(:inventory) { PlexusOfflineInventory.new }
    let(:runner) { Legion::Extensions::Llm::Plexus::Runners::Turn }
    let(:rejection) { { success: false, continue: false, error: { code: :invalid_turn } } }

    around do |example|
      inventory.with_inventory do
        seats.each { |seat| inventory.publish(**seat) }
        example.run
      end
    end

    it 'requires a Tasker child even when the caller supplies task IDs as arguments' do
      result = runner.advance(plexus: start, task_id: 1, parent_id: 2, master_id: 3, relationship_id: 4, function_id: 5)
      expect(result).to include(rejection)
      expect(inventory.calls).to be_empty
    end

    it 'checks both lineage and submitted arguments against a real Lite child before dispatching' do
      PlexusTaskPipeline.open do |pipeline|
        report = pipeline.run(runner: :converse, function: :converse, args: args.merge(max_turns: 1))
        child = report.fetch(:tasks).find { |row| row[:parent_id] == report[:root][:task_id] }
        state = child.fetch(:function_args).fetch(:plexus)
        context = child.slice(:parent_id, :master_id, :relationship_id, :function_id).merge(task_id: child.fetch(:id))
        changed = state.merge(session: state.fetch(:session).merge(seed: 'Different question'))

        Legion::Context.with_task_context(context) do
          expect(runner.advance(plexus: changed)).to include(rejection)
        end
        [nil, context.fetch(:relationship_id) + 1].each do |wrong_id|
          Legion::Context.with_task_context(context.merge(relationship_id: wrong_id)) do
            expect(runner.advance(plexus: state)).to include(rejection)
          end
        end
        expect(inventory.calls.length).to eq(1)
      end
    end
  end
end
