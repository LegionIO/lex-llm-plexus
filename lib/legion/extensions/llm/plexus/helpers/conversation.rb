# frozen_string_literal: true

require 'securerandom'
require 'legion/context'
require 'legion/extensions/helpers/lex'
require 'legion/extensions/llm/plexus/helpers/completion'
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
              @scope = Legion::Extensions::Llm::Plexus::Helpers::ReviewScope.new(grant: grant, open_ended: session.open_ended?) if grant
              @votes = {}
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
                while pending?(limit: limit)
                  @scope&.turn = @transcript.size + 1
                  reply = Legion::Extensions::Llm::Plexus::Helpers::Exchange.play!(
                    session: @session, plan: @plan, transcript: @transcript, receipts: @receipts,
                    fleet: @fleet, review: @scope&.available? == true
                  )
                  record_vote!(text: reply.fetch(:content)) if @session.open_ended?
                end
              end
              result(status: :completed)
            rescue Legion::Extensions::Llm::Plexus::DispatchError => e
              handle_exception(e, level: :warn, operation: :plexus_turn, session: @session.id, turn: @transcript.size + 1)
              partial = result(status: :error, exception: e)
              partial.merge(error: partial.fetch(:error).merge(message: e.message))
            end

            def compare!(after:, **)
              prefix = run!(limit: after)
              return prefix.merge(branch: 'prefix', shared_turns: prefix[:turns]) unless prefix[:success]

              control = branch(prefix: prefix, name: 'control', cut: nil)
              scrambled = branch(prefix: prefix, name: 'scrambled', cut: after)
              complete = control[:success] && scrambled[:success]
              entries = control[:transcript] + scrambled[:transcript].drop(after)
              # Each branch includes the same opening reviews. Their usage already
              # includes nested work, so count each root receipt exactly once.
              if @scope
                entries.concat(control.fetch(:reviews))
                entries.concat(scrambled.fetch(:reviews).drop(prefix.fetch(:reviews).length))
              end
              {
                success: complete, status: complete ? :completed : :error, run_id: @session.id,
                fleet: @fleet, shared_turns: after, control: control, scrambled: scrambled,
                usage: Legion::Extensions::Llm::Plexus::Result.total_usage(entries: entries)
              }
            end

            private

            def pending?(limit:)
              return @transcript.size < limit if limit.is_a?(Integer)

              @votes.size < @session.participants.size
            end

            def record_vote!(text:)
              return if @plan.scramble_after && @transcript.size <= @plan.scramble_after

              vote = Legion::Extensions::Llm::Plexus::Helpers::Completion.vote?(text: text)
              if vote
                @votes[@transcript.last_producer] = true
              else
                @votes.clear
              end
              log.debug { "[llm][plexus] action=vote session=#{@session.id} turn=#{@transcript.size} done=#{vote} votes=#{@votes.size}" }
            end

            def branch(prefix:, name:, cut:)
              session = @session.with(id: SecureRandom.uuid)
              plan = Legion::Extensions::Llm::Plexus::Helpers::TurnPlan.new(
                session: session, scramble_after: cut, attribution: @plan.attribution, substitutions: @plan.substitutions
              )
              branch = self.class.new(session: session, plan: plan, fleet: @fleet, prefix: prefix, grant: @scope&.branch_grant)
              branch.run!.merge(branch: name, run_id: @session.id)
            end

            def result(status:, exception: nil, **)
              result = Legion::Extensions::Llm::Plexus::Result.branch(
                session: @session, transcript: @transcript, status: status, receipts: @receipts, plan: @plan, exception: exception
              ).merge(run_id: @session.id, fleet: @fleet)
              result[:answer] = result[:transcript].last.fetch(:content) if result[:success]
              result[:completion] = :all_done if result[:success] && @votes.size == @session.participants.size
              if result[:completion]
                final = Legion::Extensions::Llm::Plexus::Helpers::Completion.without_vote(text: result[:answer])
                result[:answer] = final unless final.empty?
              end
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
