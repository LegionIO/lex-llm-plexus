# frozen_string_literal: true

require 'securerandom'
require 'legion/context'
require 'legion/extensions/helpers/lex'
require 'legion/extensions/llm/plexus/helpers/exchange'
require 'legion/extensions/llm/plexus/helpers/review_scope'
require 'legion/extensions/llm/plexus/result'
require 'legion/extensions/llm/plexus/transcript'

module Legion
  module Extensions
    module Llm
      module Plexus
        module Helpers
          # In-memory state for a single invocation. The runner waits for each
          # model reply, including any tools, before projecting the next view.
          class Conversation
            include Legion::Extensions::Helpers::Lex

            def initialize(session:, plan:, fleet:, grant: nil, prefix: nil, **)
              @session = session
              @plan = plan
              @fleet = fleet
              @scope = Legion::Extensions::Llm::Plexus::Helpers::ReviewScope.new(grant: grant) if grant
              @transcript = Legion::Extensions::Llm::Plexus::Transcript.from_turns(
                seed: session.seed, turns: prefix ? prefix.fetch(:transcript) : []
              )
              @receipts = prefix ? prefix.fetch(:dispatches).dup : []
            end

            def run!(limit: @session.max_turns, **)
              current = Legion::Context.current_session
              context = Legion::Context::SessionContext.new(
                session_id: @session.id, user_id: current&.user_id,
                metadata: current&.metadata.to_h.merge(plexus_review: @scope)
              )
              Legion::Context.with_session(context) do
                (@transcript.size...limit).each do
                  Legion::Extensions::Llm::Plexus::Helpers::Exchange.play!(
                    session: @session, plan: @plan, transcript: @transcript, receipts: @receipts,
                    fleet: @fleet, review: @scope&.available? == true
                  )
                end
              end
              result(status: :completed)
            rescue Legion::Extensions::Llm::Plexus::DispatchError => e
              handle_exception(e, level: :warn, operation: :plexus_turn, session: @session.id, turn: @transcript.size + 1)
              partial = result(status: :error)
              partial.merge(error: partial.fetch(:error).merge(message: e.message))
            end

            def compare!(after:, **)
              prefix = run!(limit: after)
              return prefix.merge(branch: 'prefix', shared_turns: prefix[:turns]) unless prefix[:success]

              control = branch(prefix: prefix, name: 'control', cut: nil)
              scrambled = branch(prefix: prefix, name: 'scrambled', cut: after)
              complete = control[:success] && scrambled[:success]
              entries = control[:transcript] + scrambled[:transcript].drop(after)
              {
                success: complete, status: complete ? :completed : :error, run_id: @session.id,
                fleet: @fleet, shared_turns: after, control: control, scrambled: scrambled,
                usage: Legion::Extensions::Llm::Plexus::Result.total_usage(entries: entries)
              }
            end

            private

            def branch(prefix:, name:, cut:)
              session = @session.with(id: SecureRandom.uuid)
              plan = Legion::Extensions::Llm::Plexus::Helpers::TurnPlan.new(
                session: session, scramble_after: cut, attribution: @plan.attribution, substitutions: @plan.substitutions
              )
              self.class.new(session: session, plan: plan, fleet: @fleet, prefix: prefix).run!.merge(branch: name, run_id: @session.id)
            end

            def result(status:)
              result = Legion::Extensions::Llm::Plexus::Result.branch(
                session: @session, transcript: @transcript, status: status, receipts: @receipts, plan: @plan
              ).merge(run_id: @session.id, fleet: @fleet)
              result[:answer] = result[:transcript].last.fetch(:content) if result[:success]
              if @scope
                result[:reviews] = @scope.receipts.freeze
                result[:usage] = Legion::Extensions::Llm::Plexus::Result.total_usage(entries: [result, *@scope.receipts])
              end
              result
            end
          end
        end
      end
    end
  end
end
