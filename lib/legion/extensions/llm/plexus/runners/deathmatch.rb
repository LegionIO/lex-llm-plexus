# frozen_string_literal: true

require 'legion/extensions/helpers/lex'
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

            definition :deathmatch, mcp_exposed: false,
                                    desc:        'Ask two models to evaluate a yes/no question and return their decisions and evidence. ' \
                                                 'Omit fleet for direct calls or set fleet=true to wait for shared workers.',
                                    inputs:      Legion::Extensions::Llm::Plexus::Helpers::Inputs.schema(
                                      properties: Legion::Extensions::Llm::Plexus::Helpers::Inputs::DEATHMATCH,
                                      required:   %w[question participants]
                                    )
            definition :request, mcp_exposed: false,
                                 desc:        'Ask two private reviewers to check one distinct, narrower claim. Use direct evidence when available. ' \
                                              'Omit fleet for a live, direct review. Changing routes cannot repair a failed lookup. ' \
                                              'Set fleet=true for shared workers. Use the returned positions and evidence in your answer. ' \
                                              'The reviewers may disagree or be inconclusive. End your turn only if the tool returns status "requested".',
                                 inputs:      Legion::Extensions::Llm::Plexus::Helpers::Inputs.schema(
                                   properties: Legion::Extensions::Llm::Plexus::Helpers::Inputs::DEATHMATCH.slice(:question, :fleet),
                                   required:   %w[question]
                                 )

            # The executor invokes this runner inside the requesting model's tool loop.
            def request(question:, fleet: false, **)
              return { success: false, error: { code: :plexus_disabled } } unless settings[:enabled] == true

              Legion::Extensions::Llm::Plexus::Helpers::Inputs.validate_fleet!(fleet: fleet)
              text = Legion::Extensions::Llm::Plexus::Helpers::Snapshot.text(value: question, field: :question)
              if settings[:task_chains] == true
                { success: true, status: :requested, question: text, fleet: fleet }
              else
                scope = Legion::Context.current_session&.metadata&.[](:plexus_review)
                unless scope.is_a?(Legion::Extensions::Llm::Plexus::Helpers::ReviewScope)
                  raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'this conversation has no reviewers'
                end

                scope.review!(question: text, fleet: fleet)
              end
            end

            def deathmatch(question:, participants:, max_turns: nil, reviewers: nil, review_context: nil, fleet: false, **)
              Legion::Extensions::Llm::Plexus::Helpers::Review.start(
                question: question, participants: participants, max_turns: max_turns, config: settings,
                reviewers: reviewers, review_context: review_context, fleet: fleet
              )
            end
          end
        end
      end
    end
  end
end
