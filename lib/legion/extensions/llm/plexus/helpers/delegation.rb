# frozen_string_literal: true

require 'digest'
require 'legion/extensions/helpers/lex'
require 'legion/transport/task/protocol'
require 'legion/extensions/llm/plexus/helpers/completion'
require 'legion/extensions/llm/plexus/helpers/review'
require 'legion/extensions/llm/plexus/helpers/review_scope'
require 'legion/extensions/llm/plexus/helpers/history'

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

            def validate!(state:, config:, **)
              return unless state.key?(:review)

              review = state[:review]
              unless review.is_a?(Hash) &&
                     review[:pairs].is_a?(Array) && review[:trail].is_a?(Array) && review[:receipts].is_a?(Array)
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'invalid review grant'
              end

              depth = review[:trail].size
              maximum = config[:review_depth]
              unless (maximum.nil? || depth + review[:pairs].size <= maximum) &&
                     within_budget?(review: review, limit: config[:review_limit], depth: depth)
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'review budget exceeded'
              end
              return if depth.zero? && !review.key?(:request_task_id)
              return if depth.positive? && state[:branch] == 'review' && review[:request_task_id].is_a?(Integer)

              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'invalid review lineage'
            end

            def offered?(state:, **)
              return false if state.dig(:session, :metadata, :tool_choice).to_s == 'none'
              return false unless state[:review] && !state.key?(:advice)

              Legion::Extensions::Llm::Plexus::Helpers::ReviewScope.new(grant: state[:review]).available?
            end

            def request(state:, turn:, task_id:, **)
              if state.dig(:session, :metadata, :tool_choice).to_s == 'none'
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'tools are disabled for this run'
              end

              review = state.fetch(:review)
              question = turn.fetch(:question)
              digest = Digest::SHA256.hexdigest(question.strip)
              if !task_id || !offered?(state: state) || review[:origin] == digest || review[:trail].include?(digest)
                raise Legion::Extensions::Llm::Plexus::DispatchError, 'invalid review handoff'
              end

              open_ended = Legion::Extensions::Llm::Plexus::Helpers::Completion.open?(turns: state.fetch(:session).fetch(:max_turns))
              scope = Legion::Extensions::Llm::Plexus::Helpers::ReviewScope.new(grant: review, open_ended: open_ended)
              pair = scope.pair(question: question, fleet: turn.fetch(:fleet), participants: turn[:participants])
              grant = scope.child_plan(digest: digest, reviewers: turn[:reviewers], review_context: turn[:review_context])
              grant[:request_task_id] = task_id
              grant[:tool] = turn.fetch(:review_tool, Legion::Extensions::Llm::Plexus::Helpers::Review::TOOL_NAME)
              job = Legion::Extensions::Llm::Plexus::Helpers::Review.start(
                question: question, participants: pair, max_turns: turn.fetch(:max_turns) { scope.default_turns }, config: settings,
                review_context: grant[:review_context], fleet: turn.fetch(:fleet), grant: grant
              )
              job.merge(request_usage: turn.fetch(:usage))
            end

            def resume(state:, result:, master_id:, **)
              review = state.fetch(:review)
              request_id = review.fetch(:request_task_id)
              parent, request_usage = requesting_turn(review: review, master_id: master_id, child: result)
              receipt = result.except(:turn, :dispatch).merge(
                depth: review[:trail].length, request_task_id: request_id
              )
              inherited = parent.fetch(:review)
              inherited[:available] = review[:available]
              inherited[:receipts] << receipt
              parent[:advice] = Legion::Extensions::Llm::Plexus::Helpers::Review.evidence(report: result)
              parent[:review_tool] = review[:tool]
              parent[:request_usage] = Legion::Extensions::Llm::Plexus::Result.total_usage(
                entries: [{ usage: parent.fetch(:request_usage, {}) }, { usage: request_usage }]
              )
              { success: true, continue: true, run_id: parent[:run_id], turns: parent[:turn_task_ids].size,
                next_turn: { plexus: parent }, review: receipt }
            end

            def account(state:, result:, **)
              return result unless state[:review]

              receipts = state.fetch(:review).fetch(:receipts)
              return result if receipts.empty? && !state.key?(:request_usage)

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
