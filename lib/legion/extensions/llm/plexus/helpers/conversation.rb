# frozen_string_literal: true

require 'securerandom'
require 'legion/context'
require 'legion/llm/tools/progress'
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
              @review_depth = grant ? grant.fetch(:trail).length : 0
              @scope = Legion::Extensions::Llm::Plexus::Helpers::ReviewScope.new(grant: grant, open_ended: session.open_ended?) if grant
              @vote_boundary = prefix ? prefix.fetch(:turns) : plan.scramble_after
              @transcript = Legion::Extensions::Llm::Plexus::Transcript.from_turns(
                seed: session.seed, turns: prefix ? prefix.fetch(:transcript) : []
              )
              @receipts = prefix ? prefix.fetch(:dispatches).dup : []
            end

            def run!(limit: @session.max_turns, branch: 'single', **)
              current = Legion::Context.current_session
              context = Legion::Context::SessionContext.new(
                session_id: @session.id, user_id: current&.user_id,
                metadata: current&.metadata.to_h.merge(plexus_review: @scope)
              )
              Legion::Context.with_session(context) do
                while pending?(limit: limit)
                  number = @transcript.size + 1
                  @scope&.turn = number
                  report_turn(branch: branch, number: number, status: :started)
                  Legion::Extensions::Llm::Plexus::Helpers::Exchange.play!(
                    session: @session, plan: @plan, transcript: @transcript, receipts: @receipts,
                    fleet: @fleet, review: @scope&.requested_pair? == true
                  )
                  report_turn(branch: branch, number: number, status: :completed)
                end
              end
              result(status: :completed)
            rescue Legion::Extensions::Llm::Plexus::DispatchError => e
              report_turn(branch: branch, number: @transcript.size + 1, status: :failed)
              handle_exception(e, level: :warn, operation: :plexus_turn, session: @session.id, turn: @transcript.size + 1)
              partial = result(status: :error, exception: e)
              partial.merge(error: partial.fetch(:error).merge(message: e.message))
            end

            def compare!(after:, **)
              prefix = run!(limit: after, branch: 'prefix')
              return prefix.merge(branch: 'prefix', shared_turns: prefix[:turns]) unless prefix[:success]

              control = branch(prefix: prefix, name: 'control', cut: nil)
              scrambled = branch(prefix: prefix, name: 'scrambled', cut: after)
              complete = control[:success] && scrambled[:success]
              entries = control[:transcript] + scrambled[:transcript].drop(after)
              # Each branch includes the same opening reviews. Their usage already
              # includes nested work, so count each root receipt exactly once.
              entries.concat(control.fetch(:reviews, []))
              entries.concat(scrambled.fetch(:reviews, []).drop(prefix.fetch(:reviews, []).length))
              {
                success: complete, status: complete ? :completed : :error, run_id: @session.id,
                fleet: @fleet, shared_turns: after,
                usage: Legion::Extensions::Llm::Plexus::Result.total_usage(entries: entries),
                turn_authors: {
                  shared:    authors(branch: prefix),
                  control:   authors(branch: control, skip: after),
                  scrambled: authors(branch: scrambled, skip: after)
                },
                control: control, scrambled: scrambled
              }
            end

            private

            # Only report public execution facts. The prompt, positions,
            # tool arguments and errors stay out of the status stream.
            def report_turn(branch:, number:, status:)
              label = case branch
                      when 'prefix' then 'shared'
                      when 'review' then @review_depth.positive? ? "review depth #{@review_depth}" : 'deathmatch'
                      when 'single' then @plan.scrambled?(index: number - 1) ? 'scrambled' : 'conversation'
                      else branch
                      end
              turn = @session.open_ended? ? number : "#{number}/#{@session.max_turns}"
              model = @receipts.last.dig(:route, :model) if status == :completed
              model = nil unless model.to_s.match?(%r{\A[[:alnum:]_.:/-]+\z})
              detail = model ? "#{status} by #{model}" : status
              Legion::LLM::Tools::Progress.report(
                message:  "Plexus · #{label} · turn #{turn} #{detail}\n",
                metadata: { session_id: @session.id, branch: branch, turn: number, max_turns: @session.max_turns,
                            depth: @review_depth, status: status.to_s, model: model }.compact
              )
            end

            # The active model can change even when the seat name stays fixed.
            # Only completed dispatch receipts identify who produced a reply.
            def authors(branch:, skip: 0)
              branch.fetch(:dispatches).drop(skip).map do |receipt|
                turn = receipt.fetch(:turn)
                text = branch.fetch(:transcript).fetch(turn - 1).fetch(:content)
                words = text.scan(/[[:alnum:]]+(?:[’'-][[:alnum:]]+)*/).size
                receipt.slice(:turn, :seat, :request_id).merge(model: receipt.dig(:route, :model), words: words)
              end
            end

            def pending?(limit:)
              return @transcript.size < limit if limit.positive?

              !all_done?
            end

            def all_done?
              Legion::Extensions::Llm::Plexus::Helpers::Completion.all_done?(
                session: @session, transcript: @transcript, after: @vote_boundary
              )
            end

            def branch(prefix:, name:, cut:)
              session = @session.with(id: SecureRandom.uuid)
              plan = Legion::Extensions::Llm::Plexus::Helpers::TurnPlan.new(
                session: session, scramble_after: cut, attribution: @plan.attribution, substitutions: @plan.substitutions
              )
              branch = self.class.new(session: session, plan: plan, fleet: @fleet, prefix: prefix, grant: @scope&.branch_grant)
              branch.run!(branch: name).merge(branch: name, run_id: @session.id)
            end

            def result(status:, exception: nil, **)
              result = Legion::Extensions::Llm::Plexus::Result.branch(
                session: @session, transcript: @transcript, status: status, receipts: @receipts, plan: @plan, exception: exception
              ).merge(run_id: @session.id, fleet: @fleet)
              result[:answer] = result[:transcript].last.fetch(:content) if result[:success]
              result[:completion] = :all_done if result[:success] && all_done?
              if result[:completion]
                final = Legion::Extensions::Llm::Plexus::Helpers::Completion.without_vote(text: result[:answer])
                result[:answer] = final unless final.empty?
              end
              if @scope && !@scope.receipts.empty?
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
