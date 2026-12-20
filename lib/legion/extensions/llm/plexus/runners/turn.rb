# frozen_string_literal: true

require 'legion/context'
require 'legion/extensions/helpers/lex'
require 'legion/extensions/definitions'
require 'legion/extensions/llm/plexus/helpers/completion'
require 'legion/extensions/llm/plexus/helpers/inputs'
require 'legion/extensions/llm/plexus/helpers/turn_input'
require 'legion/extensions/llm/plexus/helpers/exchange'
require 'legion/extensions/llm/plexus/helpers/review'
require 'legion/extensions/llm/plexus/result'

module Legion
  module Extensions
    module Llm
      module Plexus
        module Runners
          # Each Turn is the child of a registered relationship. It performs
          # one inference and returns the data for Tasker's next decision.
          module Turn
            include Legion::Extensions::Helpers::Lex
            extend Legion::Extensions::Definitions

            definition :advance, mcp_exposed: true,
                                 desc:        'Advance one recorded Tasker child. Requires its original task context. Start a new discussion with converse.',
                                 inputs:      Legion::Extensions::Llm::Plexus::Helpers::Inputs.schema(
                                   properties: { plexus: { type: 'object', description: 'The recorded Plexus state for this Tasker child.' } },
                                   required:   %w[plexus]
                                 )

            def advance(plexus: nil, **)
              return { success: false, continue: false, error: { code: :plexus_disabled } } unless settings[:enabled] == true

              return { success: false, continue: false, error: { code: :task_chains_disabled } } unless settings[:task_chains] == true

              context = Legion::Context.current_task_context.to_h
              session, plan, transcript, receipts = Legion::Extensions::Llm::Plexus::Helpers::TurnInput.restore(
                state: plexus, context: context, config: settings
              )
              offered = Legion::Extensions::Llm::Plexus::Helpers::Delegation.offered?(state: plexus)
              current = Legion::Context.current_session
              session_context = Legion::Context::SessionContext.new(
                session_id: session.id, user_id: current&.user_id,
                metadata: current&.metadata.to_h.merge(plexus_review: offered ? :tasker : :exhausted)
              )
              turn = Legion::Context.with_session(session_context) do
                Legion::Extensions::Llm::Plexus::Helpers::Exchange.play!(
                  session: session, plan: plan, transcript: transcript, receipts: receipts,
                  fleet: plexus.fetch(:fleet), advice: plexus[:advice], review_tool: plexus[:review_tool], task_id: context[:task_id],
                  review: offered && !plexus.dig(:review, :automatic)
                )
              end
              if turn[:question]
                Legion::Extensions::Llm::Plexus::Helpers::Delegation.request(
                  state: plexus, turn: turn, task_id: context[:task_id]
                )
              else
                finish(state: plexus, session: session, plan: plan, transcript: transcript, receipts: receipts,
                       status: :completed, master_id: context[:master_id])
              end
            rescue Legion::Extensions::Llm::Plexus::DispatchError => e
              handle_exception(e, level: :warn, operation: :plexus_turn, session: session.id, task_id: context[:task_id])
              finish(state: plexus, session: session, plan: plan, transcript: transcript, receipts: receipts,
                     status: :error, master_id: context[:master_id], exception: e)
            rescue Legion::Extensions::Llm::Plexus::InvalidSessionError => e
              handle_exception(e, level: :warn, operation: :plexus_input, task_id: context[:task_id])
              { success: false, continue: false, status: :error, error: { code: :invalid_turn } }
            end

            private

            def finish(state:, session:, plan:, transcript:, receipts:, status:, master_id:, exception: nil, **)
              done = Legion::Extensions::Llm::Plexus::Helpers::Completion.all_done?(
                session: session, transcript: transcript, after: state[:fork_after] || plan.scramble_after
              )
              if status == :completed && !done && (session.open_ended? || transcript.size < session.max_turns)
                Legion::Extensions::Llm::Plexus::Helpers::TurnInput.continuation(
                  state: state, transcript: transcript, receipts: receipts
                )
              else
                result = Legion::Extensions::Llm::Plexus::Result.branch(
                  session: session, transcript: transcript, status: status, receipts: receipts, plan: plan, exception: exception
                )
                result[:completion] = :all_done if done && result[:success]
                result = Legion::Extensions::Llm::Plexus::Helpers::Delegation.account(state: state, result: result)
                result = if state[:branch] == 'review'
                           Legion::Extensions::Llm::Plexus::Helpers::Review.report(
                             result: result, limit: state.fetch(:evidence_chars)
                           ).merge(question: state[:review_question])
                         else
                           result.except(:transcript, :dispatches)
                         end
                result[:turn_task_ids] = receipts.map { |entry| entry[:task_id] }
                result = result.merge(turn: transcript.turns.last, dispatch: receipts.last) if result[:success]
                result[:fleet] = state.fetch(:fleet)
                if result[:success] && state.dig(:review, :request_task_id)
                  Legion::Extensions::Llm::Plexus::Helpers::Delegation.resume(
                    state: state, result: result, master_id: master_id
                  )
                else
                  result.merge(continue: false, run_id: state.fetch(:run_id), branch: state.fetch(:branch))
                end
              end
            end
          end
        end
      end
    end
  end
end
