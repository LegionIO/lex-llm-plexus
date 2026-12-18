# frozen_string_literal: true

require 'legion/extensions/actors/subscription'

module Legion
  module Extensions
    module Llm
      module Plexus
        module Actor
          # Dynamic deliveries may already have a task id. Runner creates one
          # only when absent, so CheckSubtask always has a persisted parent.
          class Deathmatch < Legion::Extensions::Actors::Subscription
            generate_task true
            check_subtask true
          end
        end
      end
    end
  end
end
