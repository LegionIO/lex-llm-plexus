# frozen_string_literal: true

require 'legion/extensions/helpers/lex'
require 'legion/extensions/definitions'
require 'legion/extensions/llm/plexus/helpers/dispatcher'
require 'legion/extensions/llm/plexus/helpers/inputs'
require 'legion/extensions/llm/plexus/helpers/turn_input'

module Legion
  module Extensions
    module Llm
      module Plexus
        module Runners
          # Return completed results by default. A host may opt into Tasker instead.
          module Converse
            include Legion::Extensions::Helpers::Lex
            extend Legion::Extensions::Definitions

            definition :converse, mcp_exposed: true,
                                  desc:        'Run an A2A discussion and return the final answer, transcript, reviews and usage. ' \
                                               'Find models or lane IDs with legion_list_llm_offerings. Use direct replies or fleet=true for shared workers.',
                                  inputs:      Legion::Extensions::Llm::Plexus::Helpers::Inputs.schema(
                                    properties: Legion::Extensions::Llm::Plexus::Helpers::Inputs::CONVERSATION, required: %w[seed participants]
                                  )
            definition :compare, mcp_exposed: true,
                                 desc:        'Call once per comparison. A duplicate_of result points to the original call in this reply. ' \
                                              'The shared opening runs once. Attribute replies using turn_authors. ' \
                                              'Compare replies after the cut. Report earlier agreement separately. No quality score is computed. ' \
                                              'Get model names or lane IDs from legion_list_llm_offerings. Use direct calls or fleet=true for both branches.',
                                 inputs:      Legion::Extensions::Llm::Plexus::Helpers::Inputs.schema(
                                   properties: Legion::Extensions::Llm::Plexus::Helpers::Inputs::OPENING.merge(
                                     participants: Legion::Extensions::Llm::Plexus::Helpers::Inputs::PAIR,
                                     reviewers:    Legion::Extensions::Llm::Plexus::Helpers::Inputs::REVIEWERS
                                   ), required: %w[seed participants scramble_after]
                                 )
            definition :history, mcp_exposed: true, idempotent: true,
                                 desc: 'Read history when history_available is true. Copy the full run_id in this same chat before cache expiry. ' \
                                       'For a persisted Tasker branch, also provide terminal_id.',
                                 inputs: Legion::Extensions::Llm::Plexus::Helpers::Inputs.schema(
                                   properties: Legion::Extensions::Llm::Plexus::Helpers::Inputs::HISTORY, required: %w[run_id]
                                 )

            def converse(seed: nil, participants: nil, tool_choice: nil, mode: nil, max_turns: settings[:max_turns], scramble_after: nil,
                         attribution: nil, substitutions: [], reviewers: nil, review_context: nil, fleet: false, server_context: nil, **)
              result = Legion::Extensions::Llm::Plexus::Helpers::TurnInput.start(
                config: Legion::Extensions::Llm::Plexus::Helpers::Dispatcher.entry_config(config: settings, server_context: server_context),
                seed: seed, participants: participants, mode: mode, max_turns: max_turns, tool_choice: tool_choice,
                scramble_after: scramble_after, attribution: attribution, substitutions: substitutions,
                reviewers: reviewers, review_context: review_context, fleet: fleet
              )
              Legion::Extensions::Llm::Plexus::Helpers::History.remember(result: result, server_context: server_context)
            rescue Legion::Extensions::Llm::Plexus::InvalidSessionError => e
              Legion::Extensions::Llm::Plexus::Helpers::Dispatcher.invalid_session(error: e, runner: self, function: __method__, server_context: server_context)
            end

            # Both history paths are read-only and have no outgoing relationship.
            def history(run_id: nil, terminal_id: nil, offset: 0, limit: nil, server_context: nil, **)
              return { success: false, error: { code: :plexus_disabled } } unless settings[:enabled] == true

              count = limit.nil? ? settings[:turn_limit] : limit
              if terminal_id.nil?
                Legion::Extensions::Llm::Plexus::Helpers::History.recent_page(
                  run_id: run_id, offset: offset, limit: count, server_context: server_context
                )
              elsif settings[:task_chains] == true
                branch = Legion::Extensions::Llm::Plexus::Helpers::History.page(
                  run_id: run_id, terminal_id: terminal_id, offset: offset, limit: count
                )
                { success: true, offset: offset, branch: branch }
              else
                { success: false, error: { code: :task_chains_disabled } }
              end
            rescue Legion::Extensions::Llm::Plexus::InvalidSessionError => e
              handle_exception(e, level: :warn, operation: :plexus_history)
              { success: false, error: { code: :history_unavailable } }
            end

            def compare(seed: nil, participants: nil, scramble_after: nil, mode: nil, max_turns: settings[:max_turns],
                        reviewers: nil, review_context: nil, fleet: false, server_context: nil, **)
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'comparison needs a scramble boundary' unless scramble_after.is_a?(Integer)

              result = Legion::Extensions::Llm::Plexus::Helpers::TurnInput.start(
                config: Legion::Extensions::Llm::Plexus::Helpers::Dispatcher.entry_config(config: settings, server_context: server_context),
                seed: seed, participants: participants, mode: mode, max_turns: max_turns,
                fork_after: scramble_after, reviewers: reviewers, review_context: review_context, fleet: fleet
              )
              Legion::Extensions::Llm::Plexus::Helpers::History.remember(result: result, server_context: server_context)
            rescue Legion::Extensions::Llm::Plexus::InvalidSessionError => e
              Legion::Extensions::Llm::Plexus::Helpers::Dispatcher.invalid_session(error: e, runner: self, function: __method__, server_context: server_context)
            end
          end
        end
      end
    end
  end
end
