# frozen_string_literal: true

require 'spec_helper'
require 'legion/extensions/llm/plexus/participant'

RSpec.describe Legion::Extensions::Llm::Plexus::Participant do
  subject(:participant) do
    described_class.new(
      id:              :l1,
      model:           'model-a',
      provider:        'anthropic',
      instance:        nil,
      system_baseline: nil
    )
  end

  it 'exposes its routing identity' do
    expect(participant.id).to eq(:l1)
    expect(participant.model).to eq('model-a')
    expect(participant.provider).to eq('anthropic')
  end

  it 'allows an optional instance and system_baseline' do
    seated = described_class.new(
      id: :l2, model: 'model-b', provider: 'vllm',
      instance: 'apollo-001', system_baseline: 'be terse'
    )
    expect(seated.instance).to eq('apollo-001')
    expect(seated.system_baseline).to eq('be terse')
  end

  it 'is immutable' do
    expect(participant).to be_frozen
  end

  describe '.build' do
    let(:fields) { { id: ' reader ', provider: :local, model: 'model:tag', instance: 'Node-A' } }

    it 'normalizes the seat ID and preserves the type and case of route names' do
      seat = described_class.build(**fields)

      expect(seat.id).to eq(:reader)
      expect(seat.provider).to eq(:local)
      expect(seat.model).to eq('model:tag')
      expect(seat.instance).to eq('Node-A')
      expect(seat.system_baseline).to be_nil
    end

    it 'takes ownership of its strings without freezing the caller values' do
      mutable = { model: +'model-a', provider: +'local', instance: +'Node-A', system_baseline: +'  precise  ' }
      seat = described_class.build(id: :reader, **mutable)
      mutable.each_value { |field| field.replace('changed') }

      expect(seat.to_h).to include(model: 'model-a', provider: 'local', instance: 'Node-A', system_baseline: '  precise  ')
      expect(seat.to_h.values).to all(be_frozen)
    end

    it 'rejects empty, ambiguous and invalid identities before dispatch' do
      [{ id: '' }, { id: 1 }, { model: :alias }, { model: '  ' }, { provider: false }, { provider: 'a,b' }, { model: "\0" },
       { provider: "wrong\nroute" }, { instance: '' }, { system_baseline: [] }, { model: "\xff" }].each do |change|
        expect { described_class.build(**fields, **change) }
          .to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError)
      end
    end

    it 'also validates a replacement made with Data#with' do
      expect { participant.with(model: '') }.to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /model/)
    end
  end
end
