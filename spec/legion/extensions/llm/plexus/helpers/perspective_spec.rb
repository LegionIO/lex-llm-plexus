# frozen_string_literal: true

require 'spec_helper'
require 'legion/extensions/llm/plexus/participant'
require 'legion/extensions/llm/plexus/session'
require 'legion/extensions/llm/plexus/transcript'
require 'legion/extensions/llm/plexus/helpers/perspective'

RSpec.describe Legion::Extensions::Llm::Plexus::Helpers::Perspective do
  subject(:perspective) { described_class }

  let(:seed) { 'How should we cap per-node GPU spend without starving latency-sensitive jobs?' }

  let(:l1) do
    Legion::Extensions::Llm::Plexus::Participant.new(
      id: :l1, model: 'model-a', provider: 'provider-a', instance: nil, system_baseline: nil
    )
  end

  let(:l2) do
    Legion::Extensions::Llm::Plexus::Participant.new(
      id: :l2, model: 'model-b', provider: 'provider-b', instance: nil, system_baseline: nil
    )
  end

  let(:session) do
    Legion::Extensions::Llm::Plexus::Session.build(
      seed: seed, participants: [l1, l2], mode: :find_a_solution, max_turns: 4
    )
  end

  # Build a Transcript seeded with the given [producer, content] pairs, in order.
  def transcript_with(turns)
    transcript = Legion::Extensions::Llm::Plexus::Transcript.new(seed: seed)
    turns.each { |producer, content| transcript.append!(producer: producer, content: content) }
    transcript
  end

  describe '.render' do
    it 'sets system to the symmetric mode baseline for the session' do
      transcript = transcript_with([])
      result = described_class.render(transcript: transcript, participant: l1, session: session)

      expected = Legion::Extensions::Llm::Plexus::Helpers::Modes.baseline_for(mode: :find_a_solution, seed: seed)
      expect(result[:system]).to eq(expected)
    end

    # Each row: description, transcript turns, the seat rendered FOR, expected messages.
    scenarios = [
      [
        'initiator turn 1 (empty transcript) begins with the seed as :user',
        [],
        :l1,
        [{ role: :user, content: 'SEED' }]
      ],
      [
        'second participant turn 1 sees the initiator turn as :user (no seed)',
        [[:l1, 't1']],
        :l2,
        [{ role: :user, content: 't1' }]
      ],
      [
        'initiator turn 2 sees seed, its own turn as :assistant, the other as :user',
        [[:l1, 't1'], [:l2, 't2']],
        :l1,
        [{ role: :user, content: 'SEED' }, { role: :assistant, content: 't1' }, { role: :user, content: 't2' }]
      ],
      [
        'second participant turn 2 sees the other, its own as :assistant, the other (no seed)',
        [[:l1, 't1'], [:l2, 't2'], [:l1, 't3']],
        :l2,
        [{ role: :user, content: 't1' }, { role: :assistant, content: 't2' }, { role: :user, content: 't3' }]
      ]
    ]

    scenarios.each do |description, turns, seat, expected_messages|
      context "when #{description}" do
        let(:participant) { seat == :l1 ? l1 : l2 }
        let(:rendered) { described_class.render(transcript: transcript_with(turns), participant: participant, session: session) }

        # Substitute the real seed for the SEED sentinel used in the table.
        let(:expected) do
          expected_messages.map { |m| m[:content] == 'SEED' ? m.merge(content: seed) : m }
        end

        it 'renders the expected messages' do
          expect(rendered[:messages]).to eq(expected)
        end

        it 'starts with a :user message' do
          expect(rendered[:messages].first[:role]).to eq(:user)
        end

        it 'strictly alternates :user/:assistant' do
          roles = rendered[:messages].map { |m| m[:role] }
          roles.each_cons(2) { |a, b| expect(a).not_to eq(b) }
        end

        it "renders the seat's own turns as :assistant and other turns as :user" do
          # Drop the optional leading seed message; the remainder maps 1:1 to the turns in order.
          turn_messages = rendered[:messages].reject { |m| m[:content] == seed }
          expect(turn_messages.size).to eq(turns.size)

          turns.each_with_index do |(producer, content), idx|
            expected_role = producer == participant.id ? :assistant : :user
            expect(turn_messages[idx]).to eq({ role: expected_role, content: content })
          end
        end
      end
    end

    it 'only injects the seed for the initiator (participants.first)' do
      transcript = transcript_with([[:l1, 't1']])
      as_initiator = described_class.render(transcript: transcript, participant: l1, session: session)
      as_other = described_class.render(transcript: transcript, participant: l2, session: session)

      # The initiator leads with the seed as its first :user message, then sees its own turn as
      # :assistant. (The scenario table above and the acceptance spec assert the same behavior.)
      expect(as_initiator[:messages].first).to eq({ role: :user, content: seed })
      expect(as_initiator[:messages]).to include({ role: :assistant, content: 't1' })
      expect(as_other[:messages]).not_to include({ role: :user, content: seed })
    end

    it 'carries text only — every message content is the turn text verbatim' do
      transcript = transcript_with([[:l1, 't1'], [:l2, 't2']])
      rendered = described_class.render(transcript: transcript, participant: l2, session: session)

      contents = rendered[:messages].map { |m| m[:content] }
      expect(contents).to eq(%w[t1 t2])
    end

    context 'when the view cannot be attributed' do
      it 'rejects a non-initiator at turn zero' do
        expect { described_class.render(transcript: transcript_with([]), participant: l2, session: session) }
          .to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /start with a user/)
      end

      it 'rejects assistant-first history before a scramble' do
        expect { described_class.render(transcript: transcript_with([[:l2, 'out of order']]), participant: l2, session: session) }
          .to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /start with a user/)
      end

      it 'rejects an unknown participant or producer' do
        expect { described_class.render(transcript: transcript_with([]), participant: l1.with(id: :other), session: session) }
          .to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /unknown participant/)
        expect { described_class.render(transcript: transcript_with([[:other, 'unexpected']]), participant: l1, session: session) }
          .to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /unknown transcript producer/)
      end

      it 'rejects a transcript from another task' do
        transcript = Legion::Extensions::Llm::Plexus::Transcript.new(seed: 'Other task')
        expect { described_class.render(transcript: transcript, participant: l1, session: session) }
          .to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /seed/)
      end

      it 'rejects an invalid attribution strategy' do
        expect { described_class.render(transcript: transcript_with([]), participant: l1, session: session, attribution: :real_names) }
          .to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /attribution/)
      end

      it 'refuses structured content containing private fields' do
        turn = { index: 0, producer: :l1, content: [{ type: :thinking, text: 'private' }] }
        transcript = instance_double(Legion::Extensions::Llm::Plexus::Transcript, seed: seed, turns: [turn])
        expect { described_class.render(transcript: transcript, participant: l2, session: session) }
          .to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /public text/)
      end
    end

    it 'coalesces consecutive turns without trimming, inserting labels or sharing mutable text' do
      transcript = transcript_with([[:l1, "  first\n"], [:l1, ' second '], [:l2, 'third'], [:l2, 'fourth']])
      messages = described_class.render(transcript: transcript, participant: l1, session: session)[:messages]

      expect(messages).to eq([
                               { role: :user, content: seed },
                               { role: :assistant, content: "  first\n\n\n second " },
                               { role: :user, content: "third\n\nfourth" }
                             ])
      expect(messages.first[:content]).not_to equal(session.seed)
      expect(transcript.turns.map { |turn| turn[:content] }).to eq(["  first\n", ' second ', 'third', 'fourth'])
    end

    it 'projects only public text even when a recorded turn includes private data' do
      turn = { producer: :l1, index: 0, content: 'Answer', usage: { input: 3 },
               thinking: 'private', signature: 'private', name: 'private', tool_calls: [{ id: 'private' }] }
      transcript = instance_double(Legion::Extensions::Llm::Plexus::Transcript, seed: seed, turns: [turn.freeze])
      view = described_class.render(transcript: transcript, participant: l2, session: session)

      expect(view[:messages]).to eq([{ role: :user, content: 'Answer' }])
      expect(view[:messages].first[:content]).not_to equal(turn[:content])
    end

    context 'with a panel' do
      let(:third) { l2.with(id: :secret_identifier, model: 'hidden-model', provider: :hidden_provider) }
      let(:panel) do
        Legion::Extensions::Llm::Plexus::Session.build(
          seed: seed, participants: [l1, l2, third], mode: :adversarial, max_turns: 9
        )
      end

      let(:history) { transcript_with([[:l1, 'one'], [:l2, 'two'], [third.id, 'three']]) }

      it 'merges peer turns in chronological order by default' do
        view = described_class.render(transcript: history, participant: l1, session: panel)
        expect(view[:messages]).to eq([
                                        { role: :user, content: seed },
                                        { role: :assistant, content: 'one' },
                                        { role: :user, content: "two\n\nthree" }
                                      ])
      end

      it 'uses stable, anonymous in-content labels for peers and preserves each previous request prefix' do
        first_view = described_class.render(transcript: history, participant: l1, session: panel, attribution: :labeled)
        prefix = first_view[:messages]
        expect(prefix).to eq([
                               { role: :user, content: seed },
                               { role: :assistant, content: 'one' },
                               { role: :user, content: "Reviewer 2: two\n\nReviewer 3: three" }
                             ])
        history.append!(producer: :l1, content: 'four')
        history.append!(producer: :l2, content: 'five')
        history.append!(producer: third.id, content: 'six')

        second_view = described_class.render(transcript: history, participant: l1, session: panel, attribution: :labeled)
        expect(second_view[:system]).to eq(first_view[:system])
        expect(second_view[:messages].first(prefix.size)).to eq(prefix)
        expect(second_view[:messages].last).to eq(role: :user, content: "Reviewer 2: five\n\nReviewer 3: six")
        expect(second_view[:messages].map { |message| message[:role] }).to eq(%i[user assistant user assistant user])
      end

      it 'rejects a scramble outside a dyad' do
        expect { described_class.render(transcript: history, participant: l1, session: panel, scramble_after: 2) }
          .to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /two seats/)
      end
    end

    context 'with a scheduled scramble' do
      let(:history) { transcript_with([[:l1, 'one']]) }

      it 'rejects a non-positive or fractional cut before showing a modified view' do
        [0, -1, 1.5].each do |cut|
          expect { described_class.render(transcript: history, participant: l2, session: session, scramble_after: cut) }
            .to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /positive cut/)
        end
      end

      it 'leaves the view unchanged until the cut and inverts exactly the completed prefix' do
        before_cut = described_class.render(transcript: history, participant: l2, session: session, scramble_after: 2)
        expect(before_cut).to eq(described_class.render(transcript: history, participant: l2, session: session))

        history.append!(producer: :l2, content: 'two')
        control = described_class.render(transcript: history, participant: l1, session: session)
        swapped = described_class.render(transcript: history, participant: l2, session: session, scramble_after: 2)
        expect(swapped[:system]).to eq(before_cut[:system])
        expect(swapped[:messages]).to eq([
                                           { role: :user, content: seed },
                                           { role: :assistant, content: 'one' },
                                           { role: :user, content: 'two' }
                                         ])
        expect(swapped).to eq(control)
        expect(described_class.render(transcript: history, participant: l1, session: session)).to eq(control)

        history.append!(producer: :l2, content: 'three')
        view = described_class.render(transcript: history, participant: l1, session: session, scramble_after: 2)
        expect(view[:messages]).to eq([
                                        { role: :user, content: 'one' },
                                        { role: :assistant, content: 'two' },
                                        { role: :user, content: 'three' }
                                      ])

        history.append!(producer: :l1, content: 'four')
        final = described_class.render(transcript: history, participant: l2, session: session, scramble_after: 2)
        expect(final[:messages]).to eq(swapped[:messages] + [
          { role: :assistant, content: 'three' },
          { role: :user, content: 'four' }
        ])
        expect(history.turns.map { |turn| turn[:producer] }).to eq(%i[l1 l2 l2 l1])
        expect(history.turns.map { |turn| turn[:content] }).to eq(%w[one two three four])
      end

      it 'uses the peer opening without duplicating the seed after an odd cut' do
        history.append!(producer: :l2, content: 'two')
        history.append!(producer: :l1, content: 'three')
        view = described_class.render(transcript: history, participant: l1, session: session, scramble_after: 3)
        expect(view[:messages]).to eq([
                                        { role: :user, content: 'one' },
                                        { role: :assistant, content: 'two' },
                                        { role: :user, content: 'three' }
                                      ])
      end
    end
  end
end
