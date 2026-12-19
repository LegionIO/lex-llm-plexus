# frozen_string_literal: true

require 'legion/extensions/llm/plexus/errors'
require 'legion/extensions/llm/plexus/helpers/completion'

module Legion
  module Extensions
    module Llm
      module Plexus
        module Helpers
          # The runner descriptions and the tools sent to providers share these
          # JSON Schema properties.
          module Inputs
            FLEET = {
              type: 'boolean', default: false,
              description: 'Omit or use false when someone is waiting for an answer. Legion calls the selected models directly. ' \
                           'Use true for work that can wait in a queue for shared Fleet workers. ' \
                           'If matching workers are unavailable, the request fails without a direct fallback.'
            }.freeze
            QUESTION = {
              type: 'string', minLength: 1,
              description: 'Ask one narrower yes/no question. Include decisive facts, excerpts and source locations. ' \
                           'The reviewers cannot see the parent conversation.'
            }.freeze
            REVIEW_CONTEXT = {
              type: 'string', minLength: 1,
              description: 'Evidence and source locations shared with the participants and every reviewer, including nested pairs.'
            }.freeze
            SEAT = {
              type: 'object', required: %w[id provider model], additionalProperties: false,
              properties: {
                id:       { type: 'string', description: 'Unique seat name within this conversation.' },
                provider: { type: 'string', description: 'Registered provider family.' },
                model:    { type: 'string', description: 'Exact model name.' },
                instance: { type: 'string', description: 'Optional provider instance pin.' }
              }
            }.freeze
            SEATS = { type: 'array', minItems: 2, items: SEAT, description: 'Participants in speaking order.' }.freeze
            PAIR = SEATS.merge(maxItems: 2).freeze
            REVIEWERS = {
              description: 'Optional reviewer pair or ordered list of pairs. Open-ended runs reuse the pairs in order for narrower questions.',
              oneOf:       [PAIR, { type: 'array', minItems: 1, items: PAIR }]
            }.freeze
            UNTIL_DONE = { type: 'string', enum: [Legion::Extensions::Llm::Plexus::Helpers::Completion::UNTIL_DONE] }.freeze
            OPENING = {
              review_context: REVIEW_CONTEXT,
              seed:           { type: 'string', minLength: 1, description: 'The task that every participant receives.' },
              mode:           { type: 'string', enum: %w[find_a_solution adversarial agreement], description: 'Shared discussion stance.' },
              max_turns:      { oneOf:       [{ type: 'integer', minimum: 1 }, UNTIL_DONE],
                                description: 'Set an integer for a fixed number of replies including the opening. Synchronous runs default ' \
                                             'to until_done, which lets each seat decide when to close.' },
              scramble_after: { type: 'integer', minimum: 1, description: 'Swap the opening authors after this many replies. Requires two seats.' },
              fleet:          FLEET
            }.freeze
            SUBSTITUTION = {
              type: 'object', required: %w[turn provider model], additionalProperties: false,
              properties: SEAT[:properties].except(:id).merge(
                turn:    { type: 'integer', minimum: 1, description: 'One-based turn to change the model serving a seat.' },
                persist: { type: 'boolean', default: false, description: 'Keep the new route for later turns of the same seat.' }
              )
            }.freeze
            CONVERSATION = OPENING.merge(
              participants: SEATS, reviewers: REVIEWERS,
              attribution: { type: 'string', enum: %w[merged labeled], description: 'Show peer messages together or with numbered labels.' },
              substitutions: { type: 'array', items: SUBSTITUTION, description: 'Optional per-turn model changes.' }
            ).freeze
            HISTORY = {
              run_id:      { type: 'string', minLength: 1, description: 'Run ID returned by the entry task.' },
              terminal_id: { type: 'integer', minimum: 1, description: 'Task ID that finished the branch.' },
              offset:      { type: 'integer', minimum: 0, default: 0, description: 'Skip this many recorded replies.' },
              limit:       { type: 'integer', minimum: 1, description: 'Maximum number of replies to read.' }
            }.freeze
            DEATHMATCH = {
              question: QUESTION, participants: PAIR, reviewers: REVIEWERS, review_context: REVIEW_CONTEXT, fleet: FLEET,
              max_turns: { oneOf:       [{ type: 'integer', minimum: 2 }, UNTIL_DONE],
                           description: 'Total reviewer replies across both seats, or until_done to let both reviewers close.' }
            }.freeze

            def self.schema(properties:, required:, **)
              { type: 'object', properties: properties, required: required, additionalProperties: false }
            end

            def self.validate_fleet!(fleet:, **)
              return if [true, false].include?(fleet)

              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'fleet must be true or false'
            end
          end
        end
      end
    end
  end
end
