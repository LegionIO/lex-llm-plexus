# frozen_string_literal: true

require 'legion/extensions/llm/plexus/helpers/snapshot'

module Legion
  module Extensions
    module Llm
      module Plexus
        # Freeze a complete or partial result before crossing the runner boundary.
        # Data#to_h exposes only these six fields, with plain hashes for the turns.
        Result = ::Data.define(:session_id, :mode, :turns, :transcript, :usage, :status) do
          def self.branch(session:, transcript:, status:, receipts:, plan:, exception: nil, **)
            turns = transcript.to_a
            usage = total_usage(entries: turns)
            result = new(
              session_id: session.id, mode: session.mode, turns: turns.length,
              transcript: turns, usage: usage, status: status
            )
            failure = ({ code: :dispatch_failed, turn: turns.length + 1, seat: plan.speaker(index: turns.length).id } if status == :error)
            if failure && exception.is_a?(Legion::Extensions::Llm::Plexus::IncompleteResponse)
              failure[:request_id] = exception.request_id
              failure[:stop_reason] = exception.stop_reason
            end
            result.to_h.merge(
              participants: session.participants.map(&:id), dispatches: receipts.freeze,
              attribution: plan.attribution, scramble_after: plan.scramble_after,
              success: status == :completed, error: failure
            ).compact
          end

          def self.total_usage(entries:, **)
            entries.each_with_object({}) do |entry, totals|
              entry.fetch(:usage).each do |key, value|
                totals[key] = totals.fetch(key, 0) + value if value.is_a?(Numeric)
              end
            end.freeze
          end

          def initialize(session_id:, mode:, turns:, transcript:, usage:, status:, **)
            unless transcript.is_a?(Array) && transcript.size.eql?(turns)
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'turn count must match the transcript'
            end

            state = %i[completed error].find { |name| name == status || name.to_s == status }
            raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'invalid result status' unless state

            snapshot = Legion::Extensions::Llm::Plexus::Helpers::Snapshot
            public_turns = transcript.map do |turn|
              snapshot.mapping(value: turn.to_h.slice(:producer, :content, :index, :usage, :observations), field: :turn)
            end
            super(
              session_id: snapshot.text(value: session_id, field: :session_id),
              mode:       snapshot.identifier(value: mode, field: :mode).to_sym,
              turns:      turns,
              transcript: public_turns.freeze,
              usage:      snapshot.mapping(value: usage, field: :usage),
              status:     state
            )
          end
        end
      end
    end
  end
end
