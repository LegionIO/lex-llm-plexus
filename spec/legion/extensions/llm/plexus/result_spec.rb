# frozen_string_literal: true

require 'spec_helper'
require 'legion/extensions/llm/plexus/result'

RSpec.describe Legion::Extensions::Llm::Plexus::Result do
  subject(:result) do
    described_class.new(
      session_id: 'abc', mode: :find_a_solution, turns: 2,
      transcript: transcript, usage: { input: 4, output: 6 }, status: :completed
    )
  end

  let(:transcript) do
    [
      { producer: :l1, content: 'hello', index: 0, usage: { input: 1, output: 2 } },
      { producer: :l2, content: 'reply', index: 1, usage: { input: 3, output: 4 } }
    ]
  end

  describe '#to_h' do
    it 'emits symbol keys with the transcript as an Array<Hash>' do
      hash = result.to_h

      expect(hash.keys).to contain_exactly(:session_id, :mode, :turns, :transcript, :usage, :status)
      expect(hash[:status]).to eq(:completed)
      expect(hash[:transcript]).to be_a(Array)
      expect(hash[:transcript].first).to eq(producer: :l1, content: 'hello', index: 0, usage: { input: 1, output: 2 })
    end

    it 'preserves a partial transcript when the source array and accounting are later mutated' do
      totals = { tokens: 42 }
      partial = described_class.new(session_id: 'partial', mode: :adversarial, turns: 2, transcript: transcript, usage: totals, status: :error)
      totals.clear
      transcript.first[:usage].clear
      transcript.clear

      expect(partial.transcript).to be_frozen
      expect(partial.to_h[:transcript].first[:usage]).to eq(input: 1, output: 2)
      expect(partial.to_h[:usage]).to eq(tokens: 42)
    end

    it 'limits returned turns to the public contract' do
      transcript.first.merge!(thinking: 'private', tool_calls: [], model: 'm')
      expect(result.to_h[:transcript].first.keys).to contain_exactly(:producer, :content, :index, :usage)
    end

    it 'preserves immutable status and mode when supplied by a JSON caller' do
      snapshot = result.with(mode: +'agreement', status: +'error')
      expect(snapshot.to_h).to include(mode: :agreement, status: :error)
      expect(snapshot.transcript.first).to be_frozen
      expect(snapshot.transcript.first[:usage]).to be_frozen
    end

    it 'refuses a contradictory count or invalid completion status' do
      expect { result.with(turns: 3) }.to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /turn count/)
      expect { result.with(status: :pending) }.to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /status/)
    end
  end
end
