# frozen_string_literal: true

require 'digest'
require 'legion/extensions/helpers/lex'
require 'legion/extensions/llm/plexus/helpers/completion'
require 'legion/extensions/llm/plexus/helpers/dispatcher'
require 'legion/extensions/llm/plexus/helpers/snapshot'
require 'legion/extensions/llm/plexus/session'
require 'legion/extensions/llm/plexus/helpers/review'

module Legion
  module Extensions
    module Llm
      module Plexus
        module Helpers
          # Each branch has its own reviewer order, receipts and cycle checks.
          class ReviewScope
            include Legion::Extensions::Helpers::Lex

            attr_reader :receipts
            attr_writer :turn

            def self.plan(reviewers:, config:, question: nil, review_context: nil, **)
              levels = reviewers.is_a?(Array) && reviewers.first.is_a?(Array) ? reviewers : [reviewers]
              levels = [] if reviewers.nil?
              bounds = [config[:review_limit], config[:review_depth]].compact
              if (levels.empty? && !reviewers.nil?) || bounds.any? { |bound| !bound.is_a?(Integer) || levels.length > bound }
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'invalid review depth or budget'
              end

              pairs = levels.map do |pair|
                seats = Legion::Extensions::Llm::Plexus::Session.seats(values: pair)
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'a review needs two seats' unless seats.size == 2

                seats.map { |seat| seat.to_h.except(:system_baseline) }
              end
              origin = Digest::SHA256.hexdigest(question.strip) if question
              evidence = Legion::Extensions::Llm::Plexus::Helpers::Snapshot.text(value: review_context, field: :review_context) unless review_context.nil?
              {
                pairs: pairs, automatic: reviewers.nil?, available: config[:review_limit],
                trail: [], receipts: [], origin: origin, review_context: evidence
              }.compact
            end

            def initialize(grant:, open_ended: false, **)
              @grant = grant
              # A review can close by vote even when its caller
              # supplied a fixed sequence of reviewer pairs.
              @rotate_pairs = grant.fetch(:rotate_pairs, open_ended)
              @open_ended = open_ended
              @receipts = grant.fetch(:receipts)
            end

            def branch_grant
              @grant.merge(receipts: @receipts.dup)
            end

            def available?
              return false if @grant[:available] && @grant[:available] <= 0
              return false if settings[:review_depth] && @grant[:trail].length >= settings[:review_depth]

              @grant[:automatic] || @grant[:pairs].any?
            end

            def requested_pair?
              !@grant[:automatic] && available?
            end

            def default_turns
              @open_ended ? 0 : settings[:deathmatch_turns]
            end

            def review!(question:, fleet:, participants: nil, max_turns: default_turns, reviewers: nil, review_context: nil, **)
              digest = Digest::SHA256.hexdigest(question.strip)
              if !available? || @grant[:origin] == digest || @grant[:trail].include?(digest)
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'review unavailable or repeated question'
              end

              seats = pair(question: question, fleet: fleet, participants: participants)
              child = child_plan(digest: digest, reviewers: reviewers, review_context: review_context)
              report = Legion::Extensions::Llm::Plexus::Helpers::Review.start(
                question: question, participants: seats, max_turns: max_turns, config: settings.merge(task_chains: false),
                fleet: fleet, grant: child, review_context: child[:review_context]
              )
              @grant[:available] = child[:available]
              @receipts << report.merge(depth: child[:trail].size, turn: @turn, question_sha256: digest).freeze
              log.info do
                "[llm][plexus] action=review session=#{report[:session_id]} depth=#{child[:trail].size} " \
                  "turn=#{@turn} replies=#{report[:turns]} status=#{report[:status]} outcome=#{report[:outcome]}"
              end
              Legion::Extensions::Llm::Plexus::Helpers::Review.evidence(report: report)
            end

            def pair(question:, fleet:, participants: nil, **)
              participants || @grant[:pairs].first ||
                Legion::Extensions::Llm::Plexus::Helpers::Dispatcher.review_pair(question: question, fleet: fleet)
            end

            def child_plan(digest:, reviewers:, review_context:, **)
              child = @grant.except(:tool, :request_task_id).merge(
                pairs: next_pairs, rotate_pairs: @rotate_pairs, trail: [*@grant[:trail], digest],
                available: @grant[:available]&.pred, receipts: []
              )
              unless reviewers.nil?
                plan = self.class.plan(reviewers: reviewers, config: settings)
                child.merge!(plan.slice(:pairs, :automatic))
              end
              unless review_context.nil?
                evidence = Legion::Extensions::Llm::Plexus::Helpers::Snapshot.text(value: review_context, field: :review_context)
                child[:review_context] = [child[:review_context], evidence].compact.join("\n\n")
              end
              child
            end

            private

            def next_pairs
              return @grant[:pairs].drop(1) unless @rotate_pairs

              depth = settings[:review_depth]
              pairs = @grant[:pairs].rotate
              return pairs unless depth

              # Only carry pairs that can still be reached from this child.
              pairs.take([depth - @grant[:trail].size - 1, 0].max)
            end
          end
        end
      end
    end
  end
end
