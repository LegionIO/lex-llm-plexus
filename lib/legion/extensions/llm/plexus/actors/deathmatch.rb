# frozen_string_literal: true

require 'legion/extensions/actors/subscription'
require 'legion/extensions/llm/plexus/transport/entry'

module Legion
  module Extensions
    module Llm
      module Plexus
        module Actor
          # Each delivery finishes in this actor unless the operator selects
          # the persisted task pipeline.
          class Deathmatch < Legion::Extensions::Actors::Subscription
            include Legion::Extensions::Llm::Plexus::Transport::Entry

            def generate_task?
              settings[:task_chains] == true
            end

            alias check_subtask? generate_task?
          end
        end
      end
    end
  end
end
