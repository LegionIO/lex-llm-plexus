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
                                               'Use direct replies by default or fleet=true to wait for shared workers.',
                                  inputs:      Legion::Extensions::Llm::Plexus::Helpers::Inputs.schema(
                                    properties: Legion::Extensions::Llm::Plexus::Helpers::Inputs::CONVERSATION, required: %w[seed participants]
                                  )
            definition :compare, mcp_exposed: true,
                                 desc:        'Run a Chicken Scramble. Share the opening, then compare the control and swapped authorship. ' \
                                              'Use direct calls or fleet=true for both branches.',
                                 inputs:      Legion::Extensions::Llm::Plexus::Helpers::Inputs.schema(
                                   properties: Legion::Extensions::Llm::Plexus::Helpers::Inputs::OPENING.merge(
                                     participants: Legion::Extensions::Llm::Plexus::Helpers::Inputs::PAIR,
                                     reviewers:    Legion::Extensions::Llm::Plexus::Helpers::Inputs::REVIEWERS
                                   ), required: %w[seed participants scramble_after]
                                 )
            definition :history, mcp_exposed: true, idempotent: true,
                                 desc: 'Read a page of a completed Tasker conversation or review using its run and terminal task IDs.',
                                 inputs: Legion::Extensions::Llm::Plexus::Helpers::Inputs.schema(
                                   properties: Legion::Extensions::Llm::Plexus::Helpers::Inputs::HISTORY, required: %w[run_id terminal_id]
                                 )

            def converse(seed: nil, participants: nil, mode: nil, max_turns: settings[:max_turns], scramble_after: nil,
                         attribution: nil, substitutions: [], reviewers: nil, review_context: nil, fleet: false, server_context: nil, **)
              Legion::Extensions::Llm::Plexus::Helpers::TurnInput.start(
                config: Legion::Extensions::Llm::Plexus::Helpers::Dispatcher.entry_config(config: settings, server_context: server_context),
                seed: seed, participants: participants, mode: mode, max_turns: max_turns,
                scramble_after: scramble_after, attribution: attribution, substitutions: substitutions,
                reviewers: reviewers, review_context: review_context, fleet: fleet
              )
            rescue Legion::Extensions::Llm::Plexus::InvalidSessionError => e
              Legion::Extensions::Llm::Plexus::Helpers::Dispatcher.invalid_session(error: e, runner: self, function: __method__, server_context: server_context)
            end

            # Reading a terminal branch is an ordinary runner with no outgoing relationship.
            def history(run_id: nil, terminal_id: nil, offset: 0, limit: nil, **)
              return { success: false, error: { code: :plexus_disabled } } unless settings[:enabled] == true
              return { success: false, error: { code: :task_chains_disabled } } unless settings[:task_chains] == true

              count = limit.nil? ? settings[:turn_limit] : limit
              branch = Legion::Extensions::Llm::Plexus::Helpers::History.page(
                run_id: run_id, terminal_id: terminal_id, offset: offset, limit: count
              )
              { success: true, offset: offset, branch: branch }
            rescue Legion::Extensions::Llm::Plexus::InvalidSessionError => e
              handle_exception(e, level: :warn, operation: :plexus_history)
              { success: false, error: { code: :history_unavailable } }
            end

            def compare(seed: nil, participants: nil, scramble_after: nil, mode: nil, max_turns: settings[:max_turns],
                        reviewers: nil, review_context: nil, fleet: false, server_context: nil, **)
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'comparison needs a scramble boundary' unless scramble_after.is_a?(Integer)

              Legion::Extensions::Llm::Plexus::Helpers::TurnInput.start(
                config: Legion::Extensions::Llm::Plexus::Helpers::Dispatcher.entry_config(config: settings, server_context: server_context),
                seed: seed, participants: participants, mode: mode, max_turns: max_turns,
                fork_after: scramble_after, reviewers: reviewers, review_context: review_context, fleet: fleet
              )
            rescue Legion::Extensions::Llm::Plexus::InvalidSessionError => e
              Legion::Extensions::Llm::Plexus::Helpers::Dispatcher.invalid_session(error: e, runner: self, function: __method__, server_context: server_context)
            end
          end
        end
      end
    end
  end
end
