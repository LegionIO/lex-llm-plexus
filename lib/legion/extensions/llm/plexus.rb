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

        def self.mcp_tools?
          true
        end

        def self.mcp_tools_deferred?
          false
        end

        def self.trigger_words
          %w[plexus a2a chicken scramble converse deathmatch consensus]
        end

        def self.default_settings
          {
            enabled:                   true,
            task_chains:               false,
            default_mode:              :find_a_solution,
            max_turns:                 0,
            turn_limit:                nil,
            tool_choice:               :auto,
            attribution:               :merged,
            temperature:               0,
            deathmatch_turns:          0,
            deathmatch_turn_limit:     nil,
            deathmatch_evidence_chars: nil,
            review_limit:              nil,
            review_depth:              nil,
            observation_tools:         [],
            observation_chars:         nil,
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

    # LegionIO enumerates constants directly under Extensions for tool discovery.
    # Both names refer to the same LEX, runners and lex-llm-plexus lifecycle handle.
    LlmPlexus = Legion::Extensions::Llm::Plexus
  end
end
