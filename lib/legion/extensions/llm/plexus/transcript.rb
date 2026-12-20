# frozen_string_literal: true

require 'legion/extensions/helpers/lex'
require 'legion/extensions/llm/plexus/helpers/snapshot'

module Legion
  module Extensions
    module Llm
      module Plexus
        # Append-only record of public turns. Roles and apparent authorship are
        # assigned by Perspective, never written back to the underlying history.
        class Transcript
          include Legion::Extensions::Helpers::Lex

          attr_reader :seed

          def self.from_turns(seed:, turns:, **)
            raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'turns must be an array' unless turns.is_a?(Array)

            transcript = new(seed: seed)
            turns.each_with_index do |turn, index|
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, "expected turn at index #{index}" unless turn.is_a?(Hash) && index.eql?(turn[:index])

              transcript.append!(producer: turn[:producer], content: turn[:content], usage: turn[:usage],
                                 observations: turn.fetch(:observations, []))
            end
            transcript
          end

          def initialize(seed:, **)
            @seed = Legion::Extensions::Llm::Plexus::Helpers::Snapshot.text(value: seed, field: :seed)
            @turns = []
          end

          def append!(producer:, content:, usage: {}, observations: [], **)
            snapshot = Legion::Extensions::Llm::Plexus::Helpers::Snapshot
            turn = {
              producer: snapshot.identifier(value: producer, field: :producer).to_sym,
              content:  snapshot.text(value: content, field: :content),
              index:    @turns.size,
              usage:    snapshot.mapping(value: usage, field: :usage)
            }
            raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'observations must be an array' unless observations.is_a?(Array)

            turn[:observations] = observations.map { |entry| observation(entry) }.freeze unless observations.empty?
            turn.freeze
            @turns << turn
            log.debug do
              "[llm][plexus][transcript] action=append producer=#{turn[:producer]} index=#{turn[:index]} size=#{size}"
            end
            turn
          end

          def turns
            @turns.dup.freeze
          end

          def size
            @turns.size
          end

          def last_turns(count:, **)
            @turns.last(count).freeze
          end

          def last_producer
            @turns.last&.fetch(:producer)
          end

          # A caller may rearrange its copy, but each historical record remains immutable.
          def to_a
            @turns.dup
          end

          private

          def observation(entry)
            unless entry.is_a?(Hash) && entry[:text].is_a?(String) && [true, false].include?(entry[:truncated])
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'invalid observation'
            end

            name = Legion::Extensions::Llm::Plexus::Helpers::Snapshot.text(value: entry[:name], field: :name)
            { name: name, text: entry[:text].dup.freeze, truncated: entry[:truncated] }.freeze
          end
        end
      end
    end
  end
end
