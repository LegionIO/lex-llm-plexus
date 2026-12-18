# frozen_string_literal: true

require 'legion/extensions/helpers/lex'
require 'legion/extensions/llm/plexus/errors'

module Legion
  module Extensions
    module Llm
      module Plexus
        module Helpers
          # The stance and the human's task are identical for every seat.
          module Modes
            include Legion::Extensions::Helpers::Lex

            MODES = %i[adversarial find_a_solution agreement].freeze

            def self.baseline_for(mode:, seed:, instructions: settings[:modes], **)
              key = MODES.find { |name| name == mode || name.to_s == mode }
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'unknown mode' unless key

              instruction = instructions[key]
              unless instruction.is_a?(String) && instruction.match?(/[^[:space:]]/)
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, "missing instruction for #{key}"
              end

              "#{instruction}\n\nShared task:\n#{seed}"
            end
          end
        end
      end
    end
  end
end
