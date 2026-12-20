# frozen_string_literal: true

require 'spec_helper'
require 'legion/json'
require 'legion/extensions/llm/plexus/participant'
require 'legion/extensions/llm/plexus/session'

RSpec.describe Legion::Extensions::Llm::Plexus::Session do
  let(:participants) do
    [
      Legion::Extensions::Llm::Plexus::Participant.new(
        id: :l1, model: 'model-a', provider: 'anthropic', instance: nil, system_baseline: nil
      ),
      Legion::Extensions::Llm::Plexus::Participant.new(
        id: :l2, model: 'model-b', provider: 'vllm', instance: nil, system_baseline: nil
      )
    ]
  end

  describe '.from_h' do
    let(:session) do
      described_class.for_run(
        seed: "  inspect\n", participants: participants, max_turns: 3,
        mode: :agreement, config: Legion::Extensions::Llm::Plexus.default_settings
      )
    end

    it 'restores a run with its original id, route pins and frozen controls' do
      payload = session.to_h
      expect(payload[:participants].first).to eq(id: :l1, model: 'model-a', provider: 'anthropic', instance: nil)
      expect(payload[:metadata].keys).to contain_exactly(:baseline, :temperature, :observation_chars)

      wire = Legion::JSON.load(Legion::JSON.dump(payload))
      wire[:extra] = 'ignore'
      restored = described_class.from_h(value: wire)
      wire[:participants].first[:model].clear
      wire[:metadata][:baseline].clear
      expect(restored).to eq(session)
      expect(restored.participants.first.id).to eq(:l1)
      expect(restored.metadata[:baseline]).to be_frozen
    end

    it 'round trips named and unnamed raw models and exact lanes as plain Tasker arguments' do
      lane = 'local:fixture:one:inference:model:tag'
      session = described_class.build(seed: 'task', mode: :agreement, participants: [lane, { 'model' => 'other:tag' }, 'last'])
      wire = Legion::JSON.load(Legion::JSON.dump(session.to_h))
      expect(wire[:participants].first).to eq(id: 'l1', lane_id: lane)
      restored = described_class.from_h(value: wire)
      expect(restored).to eq(session)
      expect(restored.participants.map(&:id)).to eq(%i[l1 l2 l3])
      expect(restored.participants.first).to have_attributes(provider: 'fixture', instance: 'one', tier: :local, model: 'model:tag')
      expect(restored.participants[1]).to have_attributes(provider: nil, instance: nil, tier: nil, model: 'other:tag')
    end

    it 'keeps ordinary metadata without filling it from local settings' do
      payload = session.with(metadata: { tags: ['sample'] }).to_h
      restored = described_class.from_h(value: Legion::JSON.load(Legion::JSON.dump(payload)))
      expect(restored.metadata).to eq(tags: ['sample'])
    end

    it 'rejects missing fields and invalid values without generating another session id' do
      payload = session.to_h
      [nil, payload.except(:id), payload.merge(id: nil), payload.merge(max_turns: -1),
       payload.merge(participants: [participants.first, participants.first])].each do |bad|
        expect { described_class.from_h(value: bad) }.to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError)
      end
    end
  end

  describe '.build' do
    let(:options) { { participants: participants, seed: 'task', mode: :adversarial, max_turns: 4 } }

    it 'builds a valid session and assigns an id' do
      session = described_class.build(
        seed: 'design a rate limiter', participants: participants,
        mode: :find_a_solution, max_turns: 10
      )

      expect(session.id).to be_a(String)
      expect(session.participants.size).to eq(2)
      expect(session.mode).to eq(:find_a_solution)
      expect(session.seed).to eq('design a rate limiter')
      expect(session.max_turns).to eq(10)
    end

    it 'honours a supplied id' do
      session = described_class.build(
        seed: 'seed', participants: participants,
        mode: :adversarial, max_turns: 4, id: 'fixed-id'
      )
      expect(session.id).to eq('fixed-id')
    end

    it 'coerces a string mode to a symbol' do
      session = described_class.build(
        seed: 'seed', participants: participants, mode: 'agreement', max_turns: 2
      )
      expect(session.mode).to eq(:agreement)
    end

    it 'rejects fewer than two participants' do
      expect do
        described_class.build(
          seed: 'seed', participants: [participants.first],
          mode: :find_a_solution, max_turns: 10
        )
      end.to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /two participants/)
    end

    it 'rejects a blank seed' do
      expect do
        described_class.build(
          seed: '   ', participants: participants, mode: :find_a_solution, max_turns: 10
        )
      end.to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /non-blank seed/)
    end

    it 'rejects an unknown mode' do
      expect do
        described_class.build(
          seed: 'seed', participants: participants, mode: :nonsense, max_turns: 10
        )
      end.to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /unknown mode/)
    end

    it 'accepts hashes and seats together in order, including the same model twice' do
      panel = [participants.first, { 'id' => 'l2', 'model' => 'model-a', 'provider' => 'anthropic' },
               { id: :l3, model: 'model-c', provider: :local, instance: :default }]
      session = described_class.build(**options, participants: panel)

      expect(session.participants.map(&:id)).to eq(%i[l1 l2 l3])
      expect(session.participants.map(&:model)).to eq(%w[model-a model-a model-c])
      expect(session.participants.last.instance).to eq(:default)
    end

    it 'rejects normalized ID collisions and ambiguous participant keys' do
      [{ id: ' l1 ', model: 'm', provider: :local },
       { id: :l2, 'id' => 'other', model: 'm', provider: :local }].each do |invalid|
        expect { described_class.build(**options, participants: [participants.first, invalid]) }
          .to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /unique|duplicate/)
      end
    end

    it 'rejects an unsupported per-seat system baseline on either input shape' do
      private_seat = participants.last.with(system_baseline: 'isolated')
      [private_seat, private_seat.to_h.transform_keys(&:to_s)].each do |seat|
        expect { described_class.build(**options, participants: [participants.first, seat]) }
          .to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /system_baseline/)
      end
    end

    it 'rejects malformed seats rather than constructing unpinned routes' do
      [nil, '', [], {}, { provider: 'local' }, { id: :l2, provider: :local },
       { id: :l2, model: nil }].each do |invalid|
        expect { described_class.build(**options, participants: [participants.first, invalid]) }
          .to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError)
      end
    end

    it 'stores an omitted, nil or zero budget as zero and restores it without a cap' do
      [{}, { max_turns: nil }, { max_turns: 0 }].each do |input|
        session = described_class.build(**options.except(:max_turns), **input)
        expect(session.max_turns).to eq(0)
        expect(described_class.from_h(value: session.to_h)).to be_open_ended
      end
    end

    it 'rejects negative counts and non-integer budgets' do
      [false, -1, 0.0, 2.0, '4', 'until_done', :until_done].each do |value|
        expect { described_class.build(**options, max_turns: value) }
          .to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /max_turns/)
      end
    end

    it 'rejects an invalid session id, malformed mode, or non-hash metadata' do
      [{ id: ' ' }, { id: false }, { mode: nil }, { mode: [] }, { metadata: [] }].each do |change|
        expect { described_class.build(**options, **change) }
          .to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError)
      end
    end

    it 'preserves the seed verbatim and snapshots the entire session without freezing input' do
      seed = +"  task\n"
      session_id = +'example'
      tags = [+'a']
      metadata = { experiment: { tags: tags } }
      session = described_class.build(**options, id: session_id, seed: seed, metadata: metadata)
      participants.clear
      session_id.replace('other')
      seed.clear
      tags.first.replace('changed')
      tags << 'b'

      expect(session.seed).to eq("  task\n")
      expect(session.id).to eq('example')
      expect(session.participants.size).to eq(2)
      expect(session.metadata).to eq(experiment: { tags: ['a'] })
      expect(session.participants).to be_frozen
      expect(session.metadata[:experiment][:tags]).to be_frozen
      expect(session.metadata[:experiment][:tags].first).to be_frozen
    end

    it 'rejects cyclic metadata' do
      metadata = {}
      metadata[:self] = metadata
      expect { described_class.build(**options, metadata: metadata) }
        .to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /circular/)
    end
  end
end
