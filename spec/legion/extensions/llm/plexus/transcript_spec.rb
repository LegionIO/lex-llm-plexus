# frozen_string_literal: true

require 'spec_helper'
require 'legion/json'
require 'legion/extensions/llm/plexus/transcript'

RSpec.describe Legion::Extensions::Llm::Plexus::Transcript do
  subject(:transcript) { described_class.new(seed: 'design a rate limiter') }

  describe '#seed' do
    it 'exposes the opening task' do
      expect(transcript.seed).to eq('design a rate limiter')
    end
  end

  describe '.from_turns' do
    let(:turn) { { producer: 'l1', content: 'first', index: 0, usage: { input_tokens: 3 } } }
    let(:observation) { { name: 'check', text: 'verified', truncated: false } }

    it 'restores immutable public turns and continues at the next index' do
      first = turn.merge(observations: [observation.merge(call_id: 'discard')], thinking: 'discard')
      wire = Legion::JSON.load(Legion::JSON.dump([first]))
      restored = described_class.from_turns(seed: 'seed', turns: wire)
      wire.first[:usage].clear
      wire.first[:observations].first[:text].clear
      expect(restored.turns).to eq([turn.merge(producer: :l1, observations: [observation])])
      expect(restored.turns.first[:observations].first[:text]).to be_frozen
      expect(restored.append!(producer: :l2, content: 'second')[:index]).to eq(1)
    end

    it 'preserves an empty prefix and the shape of a text-only turn' do
      expect(described_class.from_turns(seed: 'seed', turns: []).size).to eq(0)
      expect(described_class.from_turns(seed: 'seed', turns: [turn]).turns).to eq([turn.merge(producer: :l1)])
    end

    it 'rejects missing, duplicated, fractional, reordered and gapped indices' do
      [nil, [nil], [turn.except(:index)], [turn, turn], [turn.merge(index: 0.0)],
       [turn.merge(index: 1), turn], [turn, turn.merge(index: 2)]].each do |turns|
        expect { described_class.from_turns(seed: 'seed', turns: turns) }
          .to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError)
      end
    end

    it 'rejects malformed public fields or tool outcomes' do
      [turn.except(:usage), turn.except(:content), turn.except(:producer), turn.merge(observations: nil),
       turn.merge(observations: [nil]), turn.merge(observations: [observation.merge(truncated: 'false')]),
       turn.merge(observations: [observation.except(:name)])].each do |entry|
        expect { described_class.from_turns(seed: 'seed', turns: [entry]) }
          .to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError)
      end
    end
  end

  describe '#append!' do
    it 'returns the appended Turn with the expected shape' do
      turn = transcript.append!(producer: :l1, content: 'use a token bucket', usage: { input: 5 })

      expect(turn).to eq(producer: :l1, content: 'use a token bucket', index: 0, usage: { input: 5 })
    end

    it 'defaults usage to an empty hash' do
      turn = transcript.append!(producer: :l1, content: 'hi')

      expect(turn[:usage]).to eq({})
    end

    it 'assigns 0-based indexes in append order' do
      first  = transcript.append!(producer: :l1, content: 'a')
      second = transcript.append!(producer: :l2, content: 'b')
      third  = transcript.append!(producer: :l1, content: 'c')

      expect([first[:index], second[:index], third[:index]]).to eq([0, 1, 2])
    end

    it 'records only immutable public text and usage and leaves caller data mutable' do
      content = +"  answer\n"
      usage = { input: 5, details: { tags: [+'a'] } }
      turn = transcript.append!(producer: 'l1', content: content, usage: usage, thinking: 'private', tool_calls: [])
      content.clear
      usage[:details][:tags].first.clear
      usage.clear

      expect(turn).to eq(producer: :l1, content: "  answer\n", index: 0, usage: { input: 5, details: { tags: ['a'] } })
      expect(turn).to be_frozen
      expect(turn[:content]).to be_frozen
      expect(turn[:usage][:details][:tags]).to be_frozen
      expect(turn[:usage][:details][:tags].first).to be_frozen
    end

    it 'does not consume an index on an invalid append' do
      [{ producer: nil }, { content: "\t" }, { content: [] }, { usage: 'invalid' }, { usage: { raw: Object.new } }].each do |change|
        expect { transcript.append!(producer: :l1, content: 'answer', **change) }
          .to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError)
      end
      expect(transcript.append!(producer: :l1, content: 'answer')[:index]).to eq(0)
    end
  end

  describe '#turns' do
    it 'returns the turns in append order' do
      transcript.append!(producer: :l1, content: 'a')
      transcript.append!(producer: :l2, content: 'b')

      expect(transcript.turns.map { |t| t[:content] }).to eq(%w[a b])
    end

    it 'exposes a frozen historical snapshot unaffected by later appends' do
      transcript.append!(producer: :l1, content: 'a')
      snapshot = transcript.turns
      transcript.append!(producer: :l2, content: 'b')

      expect(snapshot.size).to eq(1)
      expect(snapshot).to be_frozen
      expect { snapshot.first[:content].replace('changed') }.to raise_error(FrozenError)
      expect(transcript.turns.map { |turn| turn[:content] }).to eq(%w[a b])
    end
  end

  describe '#size' do
    it 'counts appended turns' do
      expect { transcript.append!(producer: :l1, content: 'a') }
        .to change(transcript, :size).from(0).to(1)
    end
  end

  describe '#last_producer' do
    it 'is nil before any turn' do
      expect(transcript.last_producer).to be_nil
    end

    it 'reports the producer of the most recent turn' do
      transcript.append!(producer: :l1, content: 'a')
      transcript.append!(producer: :l2, content: 'b')

      expect(transcript.last_producer).to eq(:l2)
    end
  end

  describe '#to_a' do
    it 'returns a copy that does not mutate internal state' do
      transcript.append!(producer: :l1, content: 'a')
      copy = transcript.to_a
      copy << { producer: :l2, content: 'b', index: 1, usage: {} }

      expect(transcript.size).to eq(1)
    end

    it 'reflects the recorded turns' do
      turn = transcript.append!(producer: :l1, content: 'a')

      expect(transcript.to_a).to eq([turn])
    end
  end
end
