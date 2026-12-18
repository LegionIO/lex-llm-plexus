# frozen_string_literal: true

require 'securerandom'
require 'legion/extensions/llm/plexus/errors'
require 'legion/extensions/llm/plexus/helpers/completion'
require 'legion/extensions/llm/plexus/helpers/modes'
require 'legion/extensions/llm/plexus/helpers/snapshot'
require 'legion/extensions/llm/plexus/participant'

module Legion
  module Extensions
    module Llm
      module Plexus
        # A validated snapshot of the task, participants in speaking order, and turn budget.
        Session = ::Data.define(:id, :participants, :mode, :seed, :max_turns, :metadata) do
          # Capture the same settings for every turn and for both arms of a fork.
          def self.for_run(seed:, participants:, mode:, max_turns:, config:, **)
            validate_controls!(config: config)
            limit = config[:turn_limit]
            turns = max_turns.nil? ? config[:max_turns] : max_turns
            if Legion::Extensions::Llm::Plexus::Helpers::Completion.open?(turns: turns)
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'until_done requires synchronous execution' if config[:task_chains] == true

              turns = Legion::Extensions::Llm::Plexus::Helpers::Completion::UNTIL_DONE
            elsif !turns.is_a?(Integer) || !turns.positive? || !(limit.nil? || (limit.is_a?(Integer) && turns <= limit))
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'max_turns must be within the turn limit'
            end

            mode = config[:default_mode] if mode.nil?
            session = build(seed: seed, participants: participants, mode: mode, max_turns: turns)
            baseline = Legion::Extensions::Llm::Plexus::Helpers::Modes.baseline_for(
              mode: session.mode, seed: session.seed, instructions: config[:modes]
            )
            baseline = "#{baseline}\n\n#{Legion::Extensions::Llm::Plexus::Helpers::Completion::INSTRUCTIONS}" if session.open_ended?
            controls = config.slice(:temperature, :observation_chars)
            session.with(metadata: controls.merge(baseline: baseline))
          end

          def self.validate_controls!(config:, **)
            unless config[:observation_chars].nil? || (config[:observation_chars].is_a?(Integer) && config[:observation_chars].positive?)
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'expected positive observation_chars'
            end

            temperature = config[:temperature]
            return if [Integer, Float].include?(temperature.class) && temperature.finite? && temperature >= 0

            raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'expected a finite nonnegative temperature'
          end

          def self.build(seed:, participants:, mode:, max_turns:, id: nil, metadata: {}, **)
            new(id: id.nil? ? SecureRandom.uuid : id, participants: participants, mode: mode,
                seed: seed, max_turns: max_turns, metadata: metadata)
          end

          # Tasker transports plain values. A resumed run must retain the original
          # session id and configuration, even when the worker's defaults differ.
          def to_h
            super.merge(participants: participants.map { |seat| seat.to_h.except(:system_baseline) })
          end

          def open_ended?
            max_turns == Legion::Extensions::Llm::Plexus::Helpers::Completion::UNTIL_DONE
          end

          def self.from_h(value:, **)
            unless value.is_a?(Hash) && members.all? { |field| value.key?(field) }
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'incomplete session'
            end

            new(**value.slice(*members))
          end

          def initialize(id:, participants:, mode:, seed:, max_turns:, metadata:, **)
            unless (max_turns.is_a?(Integer) && max_turns.positive?) || max_turns == Legion::Extensions::Llm::Plexus::Helpers::Completion::UNTIL_DONE
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'max_turns must be a positive integer or until_done'
            end

            selected_mode = Legion::Extensions::Llm::Plexus::Helpers::Modes::MODES.find do |name|
              name == mode || name.to_s == mode
            end
            raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'unknown mode' unless selected_mode

            super(
              id:           Legion::Extensions::Llm::Plexus::Helpers::Snapshot.text(value: id, field: :session_id),
              participants: self.class.seats(values: participants),
              mode:         selected_mode,
              seed:         Legion::Extensions::Llm::Plexus::Helpers::Snapshot.text(value: seed, field: :seed),
              max_turns:    max_turns,
              metadata:     Legion::Extensions::Llm::Plexus::Helpers::Snapshot.mapping(value: metadata, field: :metadata)
            )
          end

          def self.seats(values:, **)
            unless values.is_a?(Array) && values.size >= 2
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'a session requires at least two participants'
            end

            seats = values.map { |seat| Legion::Extensions::Llm::Plexus::Participant.from_input(value: seat) }
            raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'per-seat system_baseline is unsupported' if seats.any?(&:system_baseline)
            raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'participant IDs must be unique' unless seats.map(&:id).uniq.size == seats.size

            seats.freeze
          end
        end
      end
    end
  end
end
