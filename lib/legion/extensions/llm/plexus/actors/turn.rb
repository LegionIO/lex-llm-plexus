# frozen_string_literal: true

require 'legion/extensions/actors/subscription'

module Legion
  module Extensions
    module Llm
      module Plexus
        module Actor
          # Tasker has already created this child's task. Hand it to Ingress,
          # preserving the task identity and letting Runner publish CheckSubtask.
          class Turn < Legion::Extensions::Actors::Subscription
            generate_task false
            check_subtask true

            def runner_function
              'advance'
            end
          end
        end
      end
    end
  end
end
