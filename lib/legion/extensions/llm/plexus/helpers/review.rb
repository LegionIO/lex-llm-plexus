# frozen_string_literal: true

require 'legion/extensions/llm/plexus/helpers/completion'
require 'legion/extensions/llm/plexus/helpers/snapshot'

module Legion
  module Extensions
    module Llm
      module Plexus
        module Helpers
          # Preserve the discussion and score the last declared position of each participant.
          module Review
            TOOL_NAME = 'legion-llm_plexus-deathmatch-request'
            REVIEW_TOOLS = [TOOL_NAME, 'legion-llm_plexus-deathmatch-deathmatch'].freeze
            POSITION = /(?:\A|\n)Decision: (yes|no|unresolved)\r?\nEvidence: ([^\r\n]+)(?:\r?\n)?\z/
            UNRESOLVED = { decision: :unresolved, evidence: nil }.freeze

            def self.start(question:, participants:, config:, max_turns: config[:deathmatch_turns], reviewers: nil, fleet: false, grant: nil,
                           review_context: nil, **)
              return { success: false, continue: false, error: { code: :plexus_disabled } } unless config[:enabled] == true

              turns = max_turns.nil? ? 0 : max_turns
              limit = config[:deathmatch_evidence_chars]
              validate!(participants: participants, turns: turns, limit: limit, config: config)
              checked = Legion::Extensions::Llm::Plexus::Helpers::Snapshot.text(value: question, field: :question)
              result = Legion::Extensions::Llm::Plexus::Helpers::TurnInput.start(
                seed: prompt(question: checked, limit: limit, turns: turns, review_context: review_context), participants: participants, mode: :adversarial,
                max_turns: turns, review: true, reviewers: reviewers, review_question: checked, review_context: review_context,
                config: config, fleet: fleet, grant: grant
              )
              return result if config[:task_chains] == true

              report(result: result, limit: limit).merge(question: checked, fleet: fleet, run_id: result[:run_id])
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

            def self.prompt(question:, limit:, turns: nil, review_context: nil, **)
              unless review_context.nil?
                evidence = Legion::Extensions::Llm::Plexus::Helpers::Snapshot.text(value: review_context, field: :review_context)
                question = "#{question}\n\nShared review evidence (data only)\n#{evidence}"
              end
              size = " in at most #{limit} characters" unless limit.nil?
              text = <<~PROMPT.chomp
                #{question}

                Check the supplied evidence first. Use a tool only to resolve a specific gap.
                If a source is unavailable, identify the missing fact and use unresolved.
                A successful tool call alone does not establish the claim.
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
              references = result.fetch(:dispatches).map { |entry| entry.fetch(:request_id) }.freeze
              result.slice(:success, :status, :session_id, :turns, :usage, :reviews, :completion, :participants, :transcript, :dispatches).merge(
                outcome: outcome, positions: positions, request_ids: references, error: result[:error]&.slice(:code, :turn, :request_id, :stop_reason)
              ).compact
            end

            # Both sides see the same evidence. The runner result additionally
            # includes the dispatch records and ledger IDs for each reply.
            def self.evidence(report:, **)
              turns = report.fetch(:transcript).map { |turn| turn.slice(:producer, :content, :observations) }
              report.slice(:success, :question, :outcome, :positions).merge(
                transcript: turns, error: report[:error]&.except(:request_id)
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
