# frozen_string_literal: true

require 'legion/context'
require 'legion/extensions/helpers/lex'
require 'legion/extensions/llm/plexus/helpers/dispatcher'
require 'legion/extensions/definitions'
require 'legion/extensions/llm/plexus/helpers/inputs'
require 'legion/extensions/llm/plexus/helpers/review'
require 'legion/extensions/llm/plexus/helpers/review_scope'
require 'legion/extensions/llm/plexus/helpers/turn_input'

module Legion
  module Extensions
    module Llm
      module Plexus
        module Runners
          module Deathmatch
            include Legion::Extensions::Helpers::Lex
            extend Legion::Extensions::Definitions

            definition :deathmatch, mcp_exposed: true,
                                    desc:        'Run an A2A deathmatch on a yes/no question. Return both decisions, evidence and the transcript. ' \
                                                 'Use legion_list_llm_offerings for model names or lane IDs. Choose direct calls or fleet=true. ' \
                                                 'When Tasker returns status "requested", end the turn and wait for the review.',
                                    inputs:      Legion::Extensions::Llm::Plexus::Helpers::Inputs.schema(
                                      properties: Legion::Extensions::Llm::Plexus::Helpers::Inputs::DEATHMATCH,
                                      required:   %w[question participants]
                                    )
            definition :request, mcp_exposed: true,
                                 desc:        'Ask two models to check a claim. Legion selects the pair unless the conversation supplies reviewers. ' \
                                              'Omit fleet for direct review. Results are shared with the conversation. ' \
                                              'Set fleet=true for shared workers. Use the returned positions and evidence in your answer. ' \
                                              'The reviewers may disagree or be inconclusive. End your turn only if the tool returns status "requested".',
                                 inputs:      Legion::Extensions::Llm::Plexus::Helpers::Inputs.schema(
                                   properties: Legion::Extensions::Llm::Plexus::Helpers::Inputs::DEATHMATCH.slice(:question, :fleet),
                                   required:   %w[question]
                                 )

            def request(question: nil, fleet: false, server_context: nil, **)
              return { success: false, error: { code: :plexus_disabled } } unless settings[:enabled] == true

              Legion::Extensions::Llm::Plexus::Helpers::Inputs.validate_fleet!(fleet: fleet)
              text = Legion::Extensions::Llm::Plexus::Helpers::Snapshot.text(value: question, field: :question)
              scope = Legion::Context.current_session&.metadata&.[](:plexus_review)
              case scope
              when Legion::Extensions::Llm::Plexus::Helpers::ReviewScope
                scope.review!(question: text, fleet: fleet)
              when :tasker
                { success: true, status: :requested, question: text, fleet: fleet }
              when :exhausted
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'review unavailable for this turn'
              else
                pair = Legion::Extensions::Llm::Plexus::Helpers::Dispatcher.review_pair(question: text, fleet: fleet)
                result = Legion::Extensions::Llm::Plexus::Helpers::Review.start(
                  question: text, participants: pair, config: settings.merge(task_chains: false), fleet: fleet
                )
                Legion::Extensions::Llm::Plexus::Helpers::History.remember(result: result, server_context: server_context)
              end
            rescue Legion::Extensions::Llm::Plexus::InvalidSessionError => e
              Legion::Extensions::Llm::Plexus::Helpers::Dispatcher.invalid_session(error: e, runner: self, function: __method__, server_context: server_context)
            end

            def deathmatch(question: nil, participants: nil, max_turns: settings[:deathmatch_turns], reviewers: nil, review_context: nil, fleet: false,
                           server_context: nil, **)
              return { success: false, error: { code: :plexus_disabled } } unless settings[:enabled] == true

              scope = Legion::Context.current_session&.metadata&.[](:plexus_review)
              case scope
              when Legion::Extensions::Llm::Plexus::Helpers::ReviewScope
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'deathmatch requires explicit participants' if participants.nil?

                text = Legion::Extensions::Llm::Plexus::Helpers::Snapshot.text(value: question, field: :question)
                scope.review!(question: text, participants: participants, max_turns: max_turns,
                              reviewers: reviewers, review_context: review_context, fleet: fleet)
              when :tasker, :exhausted
                Legion::Extensions::Llm::Plexus::Helpers::Review.validate!(
                  participants: participants, turns: max_turns, limit: settings[:deathmatch_evidence_chars], config: settings
                )
                # Tasker resumes from the provider's original arguments and the
                # tool receipt. Carry the count MCP actually passed to the runner.
                request(question: question, fleet: fleet).merge(max_turns: max_turns.nil? ? 0 : max_turns)
              else
                result = Legion::Extensions::Llm::Plexus::Helpers::Review.start(
                  config: Legion::Extensions::Llm::Plexus::Helpers::Dispatcher.entry_config(config: settings, server_context: server_context),
                  question: question, participants: participants, max_turns: max_turns,
                  reviewers: reviewers, review_context: review_context, fleet: fleet
                )
                Legion::Extensions::Llm::Plexus::Helpers::History.remember(result: result, server_context: server_context)
              end
            rescue Legion::Extensions::Llm::Plexus::InvalidSessionError => e
              Legion::Extensions::Llm::Plexus::Helpers::Dispatcher.invalid_session(error: e, runner: self, function: __method__, server_context: server_context)
            end
          end
        end
      end
    end
  end
end
