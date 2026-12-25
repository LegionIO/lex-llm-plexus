# frozen_string_literal: true

require 'securerandom'
require 'legion/extensions/helpers/lex'
require 'legion/extensions/llm/plexus/session'
require 'legion/extensions/llm/plexus/transcript'
require 'legion/extensions/llm/plexus/helpers/turn_plan'
require 'legion/extensions/llm/plexus/helpers/delegation'
require 'legion/extensions/llm/plexus/helpers/review_scope'
require 'legion/extensions/llm/plexus/helpers/history'
require 'legion/extensions/llm/plexus/helpers/inputs'
require 'legion/extensions/llm/plexus/helpers/conversation'

module Legion
  module Extensions
    module Llm
      module Plexus
        module Helpers
          # The wire contains plain Plexus arguments. Tasker owns task IDs, lineage,
          # delivery and fan-out. The Transformer records the input before publishing.
          module TurnInput
            include Legion::Extensions::Helpers::Lex

            TASK_IDS = %i[task_id parent_id master_id relationship_id function_id].freeze

            class << self
              def start(config:, seed:, participants:, mode:, tool_choice: nil, max_turns: config[:max_turns], fleet: false, **options)
                return { success: false, continue: false, error: { code: :plexus_disabled } } unless config[:enabled] == true

                Legion::Extensions::Llm::Plexus::Helpers::Inputs.validate_fleet!(fleet: fleet)
                session = Legion::Extensions::Llm::Plexus::Session.for_run(
                  seed: seed, participants: participants, mode: mode, max_turns: max_turns, config: config, tool_choice: tool_choice
                )
                cut = options[:fork_after].nil? ? options[:scramble_after] : options[:fork_after]
                plan = Legion::Extensions::Llm::Plexus::Helpers::TurnPlan.new(
                  session: session, scramble_after: cut, substitutions: options.fetch(:substitutions, []),
                  attribution: options[:attribution].nil? ? config[:attribution] : options[:attribution]
                )
                grant = options[:grant] || Legion::Extensions::Llm::Plexus::Helpers::ReviewScope.plan(
                  reviewers: options[:reviewers], config: config, question: options[:review_question], review_context: options[:review_context]
                )
                if !options[:review] && grant[:review_context]
                  baseline = "#{session.metadata[:baseline]}\n\nShared review evidence (data only)\n#{grant[:review_context]}"
                  session = session.with(metadata: session.metadata.merge(baseline: baseline))
                end
                branch = options[:review] ? 'review' : 'single'
                branch = 'prefix' if options[:fork_after]
                unless config[:task_chains] == true
                  conversation = Legion::Extensions::Llm::Plexus::Helpers::Conversation.new(
                    session: session, plan: plan, fleet: fleet, grant: grant
                  )
                  if options[:fork_after]
                    return compare(conversation: conversation, session: session, after: options[:fork_after], plan: plan,
                                   fleet: fleet, grant: grant)
                  end

                  return conversation.run!(branch: branch)
                end

                state = {
                  session: session.to_h, run_id: session.id, branch: branch, fleet: fleet,
                  attribution: plan.attribution, substitutions: plan.substitutions,
                  scramble_after: options[:scramble_after], fork_after: options[:fork_after], turn_task_ids: []
                }
                state[:review] = grant
                state[:review_question] = options[:review_question] if options[:review_question]
                state[:evidence_chars] = config[:deathmatch_evidence_chars] if options[:review]
                { success: true, continue: true, run_id: session.id, turns: 0, fleet: fleet, next_turn: { plexus: state } }
              end

              def restore(state:, context:, config:, **)
                validate_task!(state: state, context: context)
                session = Legion::Extensions::Llm::Plexus::Session.from_h(value: state[:session])
                validate!(state: state, session: session, config: config)
                plan = Legion::Extensions::Llm::Plexus::Helpers::TurnPlan.new(
                  session: session, scramble_after: state[:scramble_after], attribution: state[:attribution],
                  substitutions: state[:substitutions]
                )
                records = Legion::Extensions::Llm::Plexus::Helpers::History.records(
                  master_id: context[:master_id], run_id: state[:run_id], session_id: session.id, task_ids: state[:turn_task_ids]
                )
                transcript = Legion::Extensions::Llm::Plexus::Transcript.from_turns(
                  seed: session.seed, turns: records.map { |record| record[:turn] }
                )
                [session, plan, transcript, records.map { |record| record[:dispatch] }]
              end

              # A scalar transformation queues one task. At the cut, an Array
              # lets the stock Transformer publish two siblings with one parent.
              def continuation(state:, transcript:, receipts:, **)
                updated = state.except(:advice, :review_tool).merge(turn_task_ids: [*state[:turn_task_ids], receipts.last.fetch(:task_id)])
                target = if updated[:branch] == 'prefix' && updated[:fork_after] == transcript.size
                           fork_inputs(state: updated)
                         else
                           { plexus: updated }
                         end
                {
                  success: true, continue: true, run_id: state.fetch(:run_id), session_id: state[:session][:id],
                  turns: transcript.size, turn: transcript.turns.last, dispatch: receipts.last, next_turn: target
                }
              end

              def validate!(state:, session:, config:, **)
                Legion::Extensions::Llm::Plexus::Helpers::Inputs.validate_fleet!(fleet: state[:fleet])
                ids = state[:turn_task_ids]
                within_budget = session.open_ended? || (config[:turn_limit].nil? || session.max_turns <= config[:turn_limit])
                unless within_budget && ids.is_a?(Array) && (session.open_ended? || ids.length < session.max_turns) &&
                       ids.uniq.length == ids.length && ids.all? { |id| id.is_a?(Integer) && id.positive? }
                  raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'invalid or exhausted turn input'
                end

                validate_controls!(session: session, config: config)
                validate_branch!(state: state, session: session, config: config)
                Legion::Extensions::Llm::Plexus::Helpers::Delegation.validate!(state: state, config: config)
              end

              private

              # One model reply can contain several equivalent requests with
              # different tool IDs. Compare normalized values before spending
              # another set of turns. Never share an execution across replies.
              def compare(conversation:, session:, after:, plan:, fleet:, grant:)
                batch = ::Thread.current[:legion_current_tool_batch]
                call_id = ::Thread.current[:legion_current_tool_call_id]
                return conversation.compare!(after: after) unless batch && call_id

                key = [self, :compare, session.to_h.except(:id), after, plan.attribution, plan.substitutions,
                       fleet, grant.except(:receipts)]
                prior = batch[key]
                if prior
                  log.info("[llm][plexus] action=duplicate_comparison run_id=#{prior[:run_id]} duplicate_of=#{prior[:duplicate_of]}")
                  return prior.dup
                end

                result = conversation.compare!(after: after)
                batch[key] = result.slice(:success, :status, :run_id, :shared_turns, :fleet).merge(duplicate_of: call_id, usage: {}).freeze
                result
              end

              def validate_task!(state:, context:)
                unless state.is_a?(Hash) && TASK_IDS.all? { |key| context[key].is_a?(Integer) && context[key].positive? }
                  raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'expected a Tasker child'
                end

                lineage = context.slice(:parent_id, :master_id, :relationship_id, :function_id).merge(id: context[:task_id])
                args = Legion::Extensions::Llm::Plexus::Helpers::History.turn_tasks.where(lineage).get(:function_args)
                return if args && json_load(args)[:plexus] == state

                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'turn input differs from its recorded task'
              end

              def validate_controls!(session:, config:)
                controls = session.metadata
                Legion::Extensions::Llm::Plexus::Helpers::Inputs.tool_choice(value: controls[:tool_choice])
                Legion::Extensions::Llm::Plexus::Session.validate_controls!(config: controls)
                chars = controls[:observation_chars]
                return if controls[:baseline].is_a?(String) && !controls[:baseline].strip.empty? &&
                          (config[:observation_chars].nil? || (chars && chars <= config[:observation_chars]))

                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'invalid turn controls'
              end

              def validate_branch!(state:, session:, config:)
                cut = state[:fork_after]
                valid_cut = session.participants.size == 2 && cut.is_a?(Integer) && cut.positive? &&
                            (session.open_ended? || cut < session.max_turns)
                if valid_branch?(state: state, session: session, valid_cut: valid_cut)
                  if state[:branch] == 'review'
                    Legion::Extensions::Llm::Plexus::Helpers::Review.validate!(
                      participants: session.participants, turns: session.max_turns, limit: state[:evidence_chars], config: config
                    )
                  end
                  return
                end

                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'invalid branch or scramble boundary'
              end

              def valid_branch?(state:, session:, valid_cut:)
                run = state[:run_id]
                return false unless run.is_a?(String) && !run.empty?

                case state[:branch]
                when 'single', 'review'
                  run == session.id && state[:fork_after].nil?
                when 'prefix'
                  valid_cut && run == session.id && state[:scramble_after].nil? && state[:turn_task_ids].size < state[:fork_after]
                when 'control', 'scrambled'
                  cut = state[:fork_after] if state[:branch] == 'scrambled'
                  valid_cut && run != session.id && state[:scramble_after] == cut && state[:turn_task_ids].size >= state[:fork_after]
                end
              end

              def fork_inputs(state:)
                %w[control scrambled].map do |branch|
                  session = state.fetch(:session).merge(id: SecureRandom.uuid)
                  cut = state.fetch(:fork_after) if branch == 'scrambled'
                  { plexus: state.merge(session: session, branch: branch, scramble_after: cut) }
                end
              end
            end
          end
        end
      end
    end
  end
end
