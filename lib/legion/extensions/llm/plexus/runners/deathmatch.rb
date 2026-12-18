# frozen_string_literal: true

require 'legion/extensions/helpers/lex'
require 'legion/extensions/definitions'
require 'legion/extensions/llm/plexus/helpers/inputs'
require 'legion/extensions/llm/plexus/helpers/review'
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
                                    desc:        'Ask two models to argue a yes/no question. Each returns a decision and evidence. ' \
                                                 'Use direct calls for a live decision or fleet=true for queued review by shared workers.',
                                    inputs:      Legion::Extensions::Llm::Plexus::Helpers::Inputs.schema(
                                      properties: Legion::Extensions::Llm::Plexus::Helpers::Inputs::DEATHMATCH,
                                      required:   %w[question participants]
                                    )
            definition :request, mcp_exposed: false,
                                 desc:        'Ask two private reviewers to check one disputed claim. Omit fleet for a live, direct review. ' \
                                              'Set fleet=true if the review can wait for shared workers. The tool acknowledges the request. ' \
                                              'End your turn. When the review finishes, you resume with both positions and their evidence. ' \
                                              'They may disagree or be inconclusive.',
                                 inputs:      Legion::Extensions::Llm::Plexus::Helpers::Inputs.schema(
                                   properties: Legion::Extensions::Llm::Plexus::Helpers::Inputs::DEATHMATCH.slice(:question, :fleet),
                                   required:   %w[question]
                                 )

            # A tool records an intent. Only a Tasker continuation can start
            # the review. The host still selects which reviewers are available.
            def request(question:, fleet: false, **)
              return { success: false, error: { code: :plexus_disabled } } unless settings[:enabled] == true

              Legion::Extensions::Llm::Plexus::Helpers::Inputs.validate_fleet!(fleet: fleet)
              text = Legion::Extensions::Llm::Plexus::Helpers::Snapshot.text(value: question, field: :question)
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'review question too long' if text.length > settings[:private_question_chars]

              { success: true, status: :requested, question: text, fleet: fleet }
            end

            def deathmatch(question:, participants:, max_turns: nil, reviewers: nil, fleet: false, **)
              Legion::Extensions::Llm::Plexus::Helpers::Review.start(
                question: question, participants: participants, max_turns: max_turns, config: settings, reviewers: reviewers, fleet: fleet
              )
            end
          end
        end
      end
    end
  end
end
