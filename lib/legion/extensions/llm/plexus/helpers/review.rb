# frozen_string_literal: true

require 'legion/extensions/llm/plexus/helpers/completion'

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
                seed: prompt(question: checked, limit: limit, turns: turns), participants: participants, mode: :adversarial,
                max_turns: turns, review: true, reviewers: reviewers, review_question: checked, config: config, fleet: fleet, grant: grant
              )
              return result if config[:task_chains] == true

              report(result: result, limit: limit).merge(fleet: fleet, run_id: result[:run_id])
            end

            def self.validate!(participants:, turns:, limit:, config:, **)
              unless participants.is_a?(Array) && participants.size == 2
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'deathmatch requires exactly two seats'
              end

              open_ended = Legion::Extensions::Llm::Plexus::Helpers::Completion.open?(turns: turns)
              ceiling = config[:deathmatch_turn_limit]
              unless open_ended || (turns.is_a?(Integer) && turns >= 2 && (ceiling.nil? || turns <= ceiling))
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'invalid deathmatch turn budget'
              end

              maximum = config[:deathmatch_evidence_chars]
              return if limit.nil? && maximum.nil?
              return if limit.is_a?(Integer) && limit.positive? && (maximum.nil? || limit <= maximum)

              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'invalid review evidence limit'
            end

            def self.prompt(question:, limit:, turns: nil, **)
              size = " in at most #{limit} characters" unless limit.nil?
              text = <<~PROMPT.chomp
                #{question}

                Test the claim against the available evidence. Use unresolved if evidence is insufficient.
                Give your position in two plain lines. Choose one lower-case decision.
                Decision: yes|no|unresolved
                Evidence: the supporting evidence or missing facts#{size}
              PROMPT
              return text unless Legion::Extensions::Llm::Plexus::Helpers::Completion.open?(turns: turns)

              "#{text}\nWhen your decision is final, append [[DONE]] on its own line after Evidence. " \
                'Resolve the claim directly from primary sources when possible. Delegate only a distinct, narrower, ' \
                'still-disputed premise. Never delegate the same question or pass on an instruction to delegate.'
            end

            def self.report(result:, limit:, **)
              positions = result[:success] ? final_positions(result: result, limit: limit) : []
              labels = positions.map { |position| position[:decision] }
              outcome = :unresolved
              unless labels.empty? || labels.include?(:unresolved)
                outcome = labels.first == labels.last ? :agreement : :disagreement
              end
              result.slice(:success, :status, :session_id, :turns, :usage, :reviews, :completion).merge(
                outcome: outcome, positions: positions, error: result[:error]&.slice(:code, :turn)
              ).compact
            end

            def self.final_positions(result:, limit:)
              final = result[:transcript].to_h { |turn| [turn[:producer], turn[:content]] }
              result[:participants].map do |seat|
                match = POSITION.match(Legion::Extensions::Llm::Plexus::Helpers::Completion.without_vote(text: final.fetch(seat)))
                next UNRESOLVED unless match

                evidence = match[2]
                next UNRESOLVED if (limit && evidence.length > limit) || evidence.match?(/\A[[:space:]]*\z/)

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
