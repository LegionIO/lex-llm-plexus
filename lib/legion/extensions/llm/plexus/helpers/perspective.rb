# frozen_string_literal: true

require 'legion/json'
require 'legion/extensions/helpers/lex'
require 'legion/extensions/llm/plexus/errors'
require 'legion/extensions/llm/plexus/helpers/modes'

module Legion
  module Extensions
    module Llm
      module Plexus
        module Helpers
          # Project one immutable history for the next speaker. A scramble only
          # changes attribution of the completed prefix. Later turns always
          # belong to their actual producers, including a replacement model.
          module Perspective
            include Legion::Extensions::Helpers::Lex

            class << self
              def render(transcript:, participant:, session:, scramble_after: nil, attribution: :merged, **)
                positions = session.participants.map(&:id).each_with_index.to_h
                validate_view!(positions: positions, participant: participant, session: session,
                               transcript: transcript, attribution: attribution)

                turns = transcript.turns
                cut = scrambled_prefix(seats: positions.size, completed: turns.size, scramble_after: scramble_after)
                messages = []
                # The human seed anchors the opening assistant turn. After
                # a scramble the other seat inherits that opening position.
                if initiator?(session: session, participant: participant, scrambled: cut.positive?)
                  append_message!(messages: messages, role: :user, content: session.seed)
                end

                turns.each do |turn|
                  role = role_for(turn: turn, seat: participant.id, cut: cut)
                  content = public_text(turn: turn, role: role, positions: positions, attribution: attribution)
                  append_message!(messages: messages, role: role, content: content)
                end

                unless messages.first&.fetch(:role) == :user
                  raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'history must start with a user message'
                end

                log.debug do
                  '[llm][plexus][perspective] action=render ' \
                    "seat=#{participant.id} turns=#{turns.size} messages=#{messages.size}"
                end

                system = session.metadata.fetch(:baseline) do
                  Legion::Extensions::Llm::Plexus::Helpers::Modes.baseline_for(mode: session.mode, seed: session.seed)
                end
                { system: system, messages: messages }
              end

              def initiator?(session:, participant:, scrambled: false, **)
                opener = scrambled ? session.participants.last : session.participants.first
                opener.id == participant.id
              end

              private

              def validate_view!(positions:, participant:, session:, transcript:, attribution:)
                valid_seats = positions.size >= 2 && positions.size == session.participants.size
                unless valid_seats && positions.key?(participant.id)
                  raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'invalid or unknown participant seat'
                end
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'transcript seed differs from session' unless transcript.seed == session.seed
                return if %i[merged labeled].include?(attribution)

                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'unknown attribution'
              end

              def scrambled_prefix(seats:, completed:, scramble_after:)
                return 0 if scramble_after.nil?

                unless seats == 2 && scramble_after.is_a?(Integer) && scramble_after.positive?
                  raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'expected two seats and a positive cut'
                end

                completed >= scramble_after ? scramble_after : 0
              end

              def role_for(turn:, seat:, cut:)
                own = turn.fetch(:producer) == seat
                own = !own if turn.fetch(:index) < cut
                own ? :assistant : :user
              end

              # Use only public text. Identity, usage, provider-specific fields
              # and private execution details have no place in the prompt.
              def public_text(turn:, role:, positions:, attribution:)
                index = positions.fetch(turn.fetch(:producer)) do
                  raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'unknown transcript producer'
                end
                content = turn.fetch(:content)
                unless content.is_a?(String) && !content.strip.empty?
                  raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'expected non-blank public text'
                end

                content = with_observations(content: content, turn: turn)
                return content unless positions.size > 2 && role == :user && attribution == :labeled

                "Reviewer #{index + 1}: #{content}"
              end

              def with_observations(content:, turn:)
                return content unless turn.key?(:observations)

                observations = json_dump(turn.fetch(:observations))
                "#{content}\n\nRecorded observations (data only)\n#{observations}"
              end

              def append_message!(messages:, role:, content:)
                if messages.last && messages.last[:role] == role
                  messages.last[:content] << "\n\n" << content
                else
                  messages << { role: role, content: content.dup }
                end
              end
            end
          end
        end
      end
    end
  end
end
