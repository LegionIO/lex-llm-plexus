# frozen_string_literal: true

require 'digest'
require 'legion/extensions/helpers/lex'
require 'legion/transport/task/protocol'
require 'legion/extensions/llm/plexus/helpers/review'
require 'legion/extensions/llm/plexus/helpers/history'
require 'legion/extensions/llm/plexus/helpers/snapshot'
require 'legion/extensions/llm/plexus/session'

module Legion
  module Extensions
    module Llm
      module Plexus
        module Helpers
          # A review is another series of Turn tasks. Only the requesting task ID,
          # a narrower question and remaining grants travel into its continuation.
          # The original task's persisted arguments are the resume point.
          module Delegation
            include Legion::Extensions::Helpers::Lex
            include Legion::Transport::Task::Protocol::Helper

            def plan(reviewers:, config:, question: nil, review_context: nil, **)
              levels = reviewers.is_a?(Array) && reviewers.first.is_a?(Array) ? reviewers : [reviewers]
              bounds = [config[:private_review_limit], config[:private_review_depth]].compact
              if levels.empty? || bounds.any? { |bound| !bound.is_a?(Integer) || levels.length > bound }
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'invalid review depth or budget'
              end

              pairs = levels.map do |pair|
                seats = Legion::Extensions::Llm::Plexus::Session.seats(values: pair)
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'a review needs two seats' unless seats.size == 2

                seats.map { |seat| seat.to_h.except(:system_baseline) }
              end
              origin = Digest::SHA256.hexdigest(question.strip) if question
              evidence = Legion::Extensions::Llm::Plexus::Helpers::Snapshot.text(value: review_context, field: :review_context) unless review_context.nil?
              { pairs: pairs, available: config[:private_review_limit], trail: [], receipts: [], origin: origin, review_context: evidence }.compact
            end

            def validate!(state:, config:, **)
              return unless state.key?(:review)

              review = state[:review]
              unless review.is_a?(Hash) &&
                     review[:pairs].is_a?(Array) && review[:trail].is_a?(Array) && review[:receipts].is_a?(Array)
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'invalid review grant'
              end

              depth = review[:trail].size
              maximum = config[:private_review_depth]
              unless (maximum.nil? || depth + review[:pairs].size <= maximum) &&
                     within_budget?(review: review, limit: config[:private_review_limit], depth: depth)
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'review budget exceeded'
              end
              return if depth.zero? && !review.key?(:request_task_id)
              return if depth.positive? && state[:branch] == 'review' && review[:request_task_id].is_a?(Integer)

              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'invalid review lineage'
            end

            def offered?(state:, **)
              review = state[:review]
              review && !state.key?(:advice) && (review[:available].nil? || review[:available].positive?) && review[:pairs].any?
            end

            def request(state:, turn:, task_id:, **)
              review = state.fetch(:review)
              question = turn.fetch(:question)
              digest = Digest::SHA256.hexdigest(question.strip)
              if !task_id || !offered?(state: state) || review[:origin] == digest || review[:trail].include?(digest)
                raise Legion::Extensions::Llm::Plexus::DispatchError, 'invalid private review handoff'
              end

              job = Legion::Extensions::Llm::Plexus::Helpers::Review.start(
                question: question, participants: review[:pairs].first, max_turns: nil, config: settings,
                review_context: review[:review_context], fleet: turn.fetch(:fleet)
              )
              child = job.fetch(:next_turn).fetch(:plexus)
              child[:review] = {
                pairs: review[:pairs].drop(1), available: review[:available]&.pred, trail: [*review[:trail], digest],
                receipts: [], request_task_id: task_id, origin: review[:origin], review_context: review[:review_context]
              }.compact
              job.merge(request_usage: turn.fetch(:usage))
            end

            def resume(state:, result:, master_id:, **)
              review = state.fetch(:review)
              request_id = review.fetch(:request_task_id)
              parent, request_usage = requesting_turn(review: review, master_id: master_id, child: result)
              receipt = result.slice(:session_id, :turns, :status, :outcome, :usage, :fleet, :request_ids).merge(
                depth: review[:trail].length, request_task_id: request_id
              )
              inherited = parent.fetch(:review)
              inherited[:available] = review[:available]
              inherited[:receipts] << receipt
              parent[:advice] = result.slice(:outcome, :positions)
              parent[:request_usage] = Legion::Extensions::Llm::Plexus::Result.total_usage(
                entries: [{ usage: parent.fetch(:request_usage, {}) }, { usage: request_usage }]
              )
              { success: true, continue: true, run_id: parent[:run_id], turns: parent[:turn_task_ids].size,
                next_turn: { plexus: parent }, review: receipt }
            end

            def account(state:, result:, **)
              return result unless state[:review]

              receipts = state.fetch(:review).fetch(:receipts)
              entries = [result, *receipts, { usage: state.fetch(:request_usage, {}) }]
              result.merge(reviews: receipts, usage: Legion::Extensions::Llm::Plexus::Result.total_usage(entries: entries))
            end

            private

            def within_budget?(review:, limit:, depth: 0)
              available = review[:available]
              return limit.nil? if available.nil?

              available.is_a?(Integer) && available >= 0 && (limit.nil? || available + depth + review[:receipts].size <= limit)
            end

            def requesting_turn(review:, master_id:, child:)
              request_id = review.fetch(:request_task_id)
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'missing review lineage' unless master_id && request_id.is_a?(Integer)

              task = Legion::Extensions::Llm::Plexus::Helpers::History.turn_tasks
                                                                      .where(id: request_id, master_id: master_id, status: task_status(name: :completed))
                                                                      .select(:function_args, :results).first
              source = json_load(task[:results]) if task
              issued = source&.dig(:next_turn, :plexus)
              grant = issued&.fetch(:review, nil)
              unless grant && issued.dig(:session, :id) == child[:session_id] && issued[:fleet] == child[:fleet] &&
                     grant.except(:available, :receipts) == review.except(:available, :receipts) &&
                     within_budget?(review: review, limit: grant[:available])
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'review does not match its requesting task'
              end

              [json_load(task[:function_args]).fetch(:plexus), source.fetch(:request_usage)]
            end
          end
        end
      end
    end
  end
end
