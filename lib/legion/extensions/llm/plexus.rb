# frozen_string_literal: true

require 'legion/logging'
require 'legion/extensions/llm'
require 'legion/extensions/core'
require 'legion/extensions/llm/plexus/version'
require 'legion/extensions/llm/plexus/errors'
require 'legion/extensions/llm/plexus/participant'
require 'legion/extensions/llm/plexus/session'
require 'legion/extensions/llm/plexus/result'
require 'legion/extensions/llm/plexus/transcript'
require 'legion/extensions/llm/plexus/helpers/modes'
require 'legion/extensions/llm/plexus/helpers/perspective'
require 'legion/extensions/llm/plexus/helpers/dispatcher'
require 'legion/extensions/llm/plexus/runners/converse'
require 'legion/extensions/llm/plexus/runners/deathmatch'
require 'legion/extensions/llm/plexus/runners/turn'

module Legion
  module Extensions
    module Llm
      # Complete a conversation in the calling runner unless the host opts into Tasker.
      module Plexus
        # The host preloads the LLM namespace before discovery. Let
        # Extensions.load_extension attach Core in Plexus's own phase.
        extend Legion::Extensions::Helpers::Core

        def self.llm_required?
          true
        end

        def self.data_required?
          settings[:task_chains] == true
        end

        def self.transport_required?
          settings[:task_chains] == true
        end

        # The private review tool is offered only to a participant with a reviewer pair.
        def self.mcp_tools?
          false
        end

        def self.default_settings
          {
            enabled:                   false,
            task_chains:               false,
            default_mode:              :find_a_solution,
            max_turns:                 10,
            turn_limit:                80,
            attribution:               :merged,
            temperature:               0,
            max_tokens:                1024,
            deathmatch_turns:          4,
            deathmatch_turn_limit:     12,
            deathmatch_evidence_chars: 240,
            private_review_limit:      2,
            private_review_depth:      2,
            private_question_chars:    1024,
            observation_tools:         [],
            observation_chars:         2048,
            modes:                     {
              adversarial:     'Engage adversarially. Attack the weakest part of the other position, ' \
                               'expose hidden assumptions, and refuse to concede a point unless the ' \
                               'argument for it is airtight.',
              find_a_solution: 'Work toward the best solution. Do not just agree — pressure-test ' \
                               'and disagree when warranted; surface flaws, edge cases, and better ' \
                               'alternatives before converging.',
              agreement:       'Seek genuine common ground. Build on what is shared, reconcile ' \
                               'differences, and drive toward an agreement both positions can accept.'
            }
          }
        end
      end
    end
  end
end
