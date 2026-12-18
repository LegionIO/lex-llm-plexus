# frozen_string_literal: true

require 'digest'
require 'legion/extensions/helpers/lex'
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

            def initialize(grant:, **)
              @grant = grant
              @receipts = grant.fetch(:receipts)
            end

            def available?
              @grant[:available].positive? && @grant[:pairs].any?
            end

            def review!(question:, fleet:, **)
              digest = Digest::SHA256.hexdigest(question.strip)
              if !available? || @grant[:origin] == digest || @grant[:trail].include?(digest)
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'review unavailable or repeated question'
              end

              @grant[:available] -= 1
              child = @grant.merge(
                pairs: @grant[:pairs].drop(1), trail: [*@grant[:trail], digest], receipts: []
              )
              report = Legion::Extensions::Llm::Plexus::Helpers::Review.start(
                question: question, participants: @grant[:pairs].first, max_turns: nil, config: settings,
                fleet: fleet, grant: child
              )
              @grant[:available] = child[:available]
              @receipts << report.slice(:session_id, :turns, :status, :outcome, :usage, :fleet).merge(depth: child[:trail].size).freeze
              report.slice(:success, :outcome, :positions, :error)
            end
          end
        end
      end
    end
  end
end
