# frozen_string_literal: true

module Legion
  module Extensions
    module Llm
      module Plexus
        module Helpers
          # Extract only the last declared position for each participant.
          module Review
            TOOL_NAME = 'internal_adversarial_consensus'
            POSITION = /(?:\A|\n)Decision: (yes|no|unresolved)\r?\nEvidence: ([^\r\n]+)(?:\r?\n)?\z/
            UNRESOLVED = { decision: :unresolved, evidence: nil }.freeze

            def self.start(question:, participants:, max_turns:, config:, reviewers: nil, fleet: false, grant: nil, **)
              return { success: false, continue: false, error: { code: :plexus_disabled } } unless config[:enabled] == true

              turns = max_turns.nil? ? config[:deathmatch_turns] : max_turns
              limit = config[:deathmatch_evidence_chars]
              validate!(participants: participants, turns: turns, limit: limit, config: config)
              checked = Legion::Extensions::Llm::Plexus::Helpers::Snapshot.text(value: question, field: :question)
              result = Legion::Extensions::Llm::Plexus::Helpers::TurnInput.start(
                seed: prompt(question: checked, limit: limit), participants: participants, mode: :adversarial,
                max_turns: turns, review: true, reviewers: reviewers, review_question: checked, config: config, fleet: fleet, grant: grant
              )
              return result if config[:task_chains] == true

              report(result: result, limit: limit).merge(fleet: fleet, run_id: result[:run_id])
            end

            def self.validate!(participants:, turns:, limit:, config:, **)
              unless participants.is_a?(Array) && participants.size == 2
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'deathmatch requires exactly two seats'
              end
              unless turns.is_a?(Integer) && turns.between?(2, config[:deathmatch_turn_limit])
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'invalid deathmatch turn budget'
              end

              return if limit.is_a?(Integer) && limit.between?(1, config[:deathmatch_evidence_chars])

              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'invalid review evidence limit'
            end

            def self.prompt(question:, limit:, **)
              <<~PROMPT.chomp
                #{question}

                Test the claim against the available evidence. Use unresolved if evidence is insufficient.
                End every reply with exactly two public lines. Choose one lower-case decision.
                Decision: yes|no|unresolved
                Evidence: one observation or missing fact in at most #{limit} characters
              PROMPT
            end

            def self.report(result:, limit:, **)
              positions = result[:success] ? final_positions(result: result, limit: limit) : []
              labels = positions.map { |position| position[:decision] }
              outcome = :unresolved
              unless labels.empty? || labels.include?(:unresolved)
                outcome = labels.first == labels.last ? :agreement : :disagreement
              end
              result.slice(:success, :status, :session_id, :turns, :usage).merge(
                outcome: outcome, positions: positions, error: result[:error]&.slice(:code, :turn)
              ).compact
            end

            def self.final_positions(result:, limit:)
              final = result[:transcript].to_h { |turn| [turn[:producer], turn[:content]] }
              result[:participants].map do |seat|
                match = POSITION.match(final.fetch(seat))
                next UNRESOLVED unless match

                evidence = match[2]
                next UNRESOLVED if evidence.length > limit || evidence.match?(/\A[[:space:]]*\z/)

                { decision: match[1].to_sym, evidence: evidence.freeze }.freeze
              end
            end
            private_class_method :final_positions
          end
        end
      end
    end
  end
end
