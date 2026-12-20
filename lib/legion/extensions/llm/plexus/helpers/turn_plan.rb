# frozen_string_literal: true

require 'legion/extensions/llm/plexus/participant'
require 'legion/extensions/llm/plexus/errors'

module Legion
  module Extensions
    module Llm
      module Plexus
        module Helpers
          # A seat owns history. Resolve only the current speaking position and
          # validate all requested route changes before submitting the first task.
          class TurnPlan
            SUBSTITUTION_FIELDS = %i[turn provider model instance persist].freeze

            attr_reader :scramble_after, :attribution, :substitutions

            def initialize(session:, scramble_after:, attribution:, substitutions:, **)
              @scramble_after = scramble_after
              validate_cut!(session: session)
              @attribution = %i[merged labeled].find { |name| name == attribution || name.to_s == attribution }
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'unknown attribution' unless @attribution

              @seats = session.participants
              @changes = index_substitutions(entries: substitutions, limit: session.open_ended? ? nil : session.max_turns)
              @substitutions = @changes.map do |turn, route|
                route[:speaker].to_h.slice(:provider, :model, :instance).compact.merge(turn: turn, persist: route[:persist])
              end.freeze
              freeze
            end

            def scrambled?(index:, **)
              !scramble_after.nil? && index >= scramble_after
            end

            def speaker(index:, **)
              turn = index + 1
              return @changes.fetch(turn).fetch(:speaker) if @changes.key?(turn)

              seat = seat_for(index: index)
              route = @changes.find do |at, replacement|
                at < turn && replacement[:persist] && replacement[:speaker].id == seat.id
              end
              route ? route.last.fetch(:speaker) : seat
            end

            # The operator sees the serving route. A participant only sees the text.
            def receipt(index:, turn:, digest:, **)
              replacement = @changes[index + 1]
              change = replacement[:persist] ? :persistent : :once if replacement
              turn.slice(:route, :request_id, :conversation_id, :stop_reason).merge(
                turn: index + 1, seat: speaker(index: index).id, projection_sha256: digest.freeze,
                scrambled: scrambled?(index: index), substituted: !change.nil?, substitution: change
              ).compact.freeze
            end

            private

            def validate_cut!(session:)
              return if scramble_after.nil?

              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'a scramble requires exactly two seats' unless session.participants.length == 2
              return if scramble_after.is_a?(Integer) && scramble_after.positive? && (session.open_ended? || scramble_after < session.max_turns)

              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'scramble_after must fall between turns'
            end

            def index_substitutions(entries:, limit:)
              unless entries.is_a?(Array) && (limit.nil? || entries.size <= limit)
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'expected at most one substitution per turn'
              end

              entries.each_with_object({}) do |entry, by_turn|
                attributes = normalize_substitution(entry: entry)
                turn = attributes[:turn]
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'substitution requires a provider' if attributes[:provider].nil?

                unless turn.is_a?(Integer) && turn.positive? && (limit.nil? || turn <= limit) && !by_turn.key?(turn)
                  raise Legion::Extensions::Llm::Plexus::InvalidSessionError,
                        'substitution needs a unique in-range turn'
                end

                seat = seat_for(index: turn - 1)
                speaker = Legion::Extensions::Llm::Plexus::Participant.from_input(
                  value: attributes.slice(:provider, :model, :instance).merge(id: seat.id)
                )
                by_turn[turn] = { speaker: speaker, persist: attributes.fetch(:persist, false) }.freeze
              end.sort.reverse.to_h.freeze
            end

            def normalize_substitution(entry:)
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'expected a substitution hash' unless entry.is_a?(Hash)

              attributes = entry.transform_keys do |key|
                SUBSTITUTION_FIELDS.find { |field| [field, field.to_s].include?(key) }
              end
              persist = attributes.fetch(:persist, false)
              if attributes.key?(nil) || attributes.size != entry.size || ![true, false].include?(persist)
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'invalid substitution fields'
              end

              attributes
            end

            # At a scramble the next speaker inherits the other seat's history.
            def seat_for(index:)
              position = scrambled?(index: index) ? 1 - (index % 2) : index % @seats.size
              @seats.fetch(position)
            end
          end
        end
      end
    end
  end
end
