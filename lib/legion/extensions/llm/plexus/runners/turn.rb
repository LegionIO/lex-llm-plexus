# frozen_string_literal: true

require 'digest'
require 'legion/context'
require 'legion/extensions/helpers/lex'
require 'legion/extensions/definitions'
require 'legion/extensions/llm/plexus/helpers/turn_input'
require 'legion/extensions/llm/plexus/helpers/dispatcher'
require 'legion/extensions/llm/plexus/helpers/perspective'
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

            definition :advance, mcp_exposed: false, desc: 'Process one turn from a recorded Tasker child.'

            def advance(plexus:, **)
              return { success: false, continue: false, error: { code: :plexus_disabled } } unless settings[:enabled] == true

              context = Legion::Context.current_task_context.to_h
              session, plan, transcript, receipts = Legion::Extensions::Llm::Plexus::Helpers::TurnInput.restore(
                state: plexus, context: context, config: settings
              )
              index = transcript.size
              speaker = plan.speaker(index: index)
              request = Legion::Extensions::Llm::Plexus::Helpers::Perspective.render(
                transcript: transcript, participant: speaker, session: session,
                scramble_after: plan.scramble_after, attribution: plan.attribution
              )
              request[:messages].last[:content] << "\n\nPrivate review evidence\n" << json_dump(plexus[:advice]) if plexus.key?(:advice)
              digest = Digest::SHA256.hexdigest(json_dump(request))
              turn = Legion::Extensions::Llm::Plexus::Helpers::Dispatcher.dispatch(
                participant: speaker, request: request, session: session, fleet: plexus.fetch(:fleet),
                review: Legion::Extensions::Llm::Plexus::Helpers::Delegation.offered?(state: plexus)
              )
              if turn[:question]
                Legion::Extensions::Llm::Plexus::Helpers::Delegation.request(
                  state: plexus, turn: turn, task_id: context[:task_id]
                )
              else
                transcript.append!(producer: speaker.id, **turn.slice(:content, :usage, :observations))
                receipts << plan.receipt(index: index, turn: turn, digest: digest).merge(task_id: context[:task_id])
                finish(state: plexus, session: session, plan: plan, transcript: transcript, receipts: receipts,
                       status: :completed, master_id: context[:master_id])
              end
            rescue Legion::Extensions::Llm::Plexus::DispatchError => e
              handle_exception(e, level: :warn, operation: :plexus_turn, session: session.id, task_id: context[:task_id])
              finish(state: plexus, session: session, plan: plan, transcript: transcript, receipts: receipts,
                     status: :error, master_id: context[:master_id])
            rescue Legion::Extensions::Llm::Plexus::InvalidSessionError => e
              handle_exception(e, level: :warn, operation: :plexus_input, task_id: context[:task_id])
              { success: false, continue: false, status: :error, error: { code: :invalid_turn } }
            end

            private

            def finish(state:, session:, plan:, transcript:, receipts:, status:, master_id:)
              if status == :completed && transcript.size < session.max_turns
                Legion::Extensions::Llm::Plexus::Helpers::TurnInput.continuation(
                  state: state, transcript: transcript, receipts: receipts
                )
              else
                result = Legion::Extensions::Llm::Plexus::Result.branch(
                  session: session, transcript: transcript, status: status, receipts: receipts, plan: plan
                )
                result = Legion::Extensions::Llm::Plexus::Helpers::Delegation.account(state: state, result: result)
                if state[:branch] == 'review'
                  result = Legion::Extensions::Llm::Plexus::Helpers::Review.report(
                    result: result, limit: state.fetch(:evidence_chars)
                  )
                else
                  result = result.except(:transcript, :dispatches).merge(turn_task_ids: receipts.map { |receipt| receipt[:task_id] })
                  result = result.merge(turn: transcript.turns.last, dispatch: receipts.last) if result[:success]
                end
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
