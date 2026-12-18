# frozen_string_literal: true

require 'digest'
require 'legion/extensions/helpers/lex'
require 'legion/extensions/llm/plexus/helpers/completion'
require 'legion/extensions/llm/plexus/helpers/review'

module Legion
  module Extensions
    module Llm
      module Plexus
        module Helpers
          # Only the current Legion session can supply the reviewer grant. The
          # model supplies a question and route, never a reviewer identity.
          class ReviewScope
            include Legion::Extensions::Helpers::Lex

            attr_reader :receipts
            attr_writer :turn

            def initialize(grant:, open_ended: false, **)
              @grant = grant
              @open_ended = open_ended
              @receipts = grant.fetch(:receipts)
            end

            def branch_grant
              @grant.merge(receipts: @receipts.dup)
            end

            def available?
              @grant[:pairs].any? && (@grant[:available].nil? || @grant[:available].positive?)
            end

            def review!(question:, fleet:, **)
              digest = Digest::SHA256.hexdigest(question.strip)
              if !available? || @grant[:origin] == digest || @grant[:trail].include?(digest)
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'review unavailable or repeated question'
              end

              @grant[:available] -= 1 if @grant[:available]
              child = @grant.merge(
                pairs: next_pairs, trail: [*@grant[:trail], digest], receipts: []
              )
              report = Legion::Extensions::Llm::Plexus::Helpers::Review.start(
                question: question, participants: @grant[:pairs].first,
                max_turns: (@open_ended ? Legion::Extensions::Llm::Plexus::Helpers::Completion::UNTIL_DONE : nil), config: settings,
                fleet: fleet, grant: child, review_context: @grant[:review_context]
              )
              @grant[:available] = child[:available]
              receipt = report.slice(:session_id, :turns, :status, :outcome, :usage, :fleet, :reviews, :completion, :request_ids, :error)
              @receipts << receipt.merge(depth: child[:trail].size, turn: @turn, question_sha256: digest).freeze
              log.info do
                "[llm][plexus] action=review session=#{report[:session_id]} depth=#{child[:trail].size} " \
                  "turn=#{@turn} replies=#{report[:turns]} status=#{report[:status]} outcome=#{report[:outcome]}"
              end
              # Ledger references stay with the operator. A model receives only the decision.
              report.slice(:success, :outcome, :positions).merge(error: report[:error]&.except(:request_id)).compact
            end

            private

            # A fresh reviewer session may reuse only the routes the caller granted.
            def next_pairs
              return @grant[:pairs].drop(1) unless @open_ended

              depth = settings[:private_review_depth]
              return [] if depth && @grant[:trail].length + 1 >= depth

              @grant[:pairs].rotate
            end
          end
        end
      end
    end
  end
end
