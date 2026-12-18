# frozen_string_literal: true

require 'legion/extensions/transport'
require 'legion/extensions/llm/plexus/transport/exchanges/catalog'

module Legion
  module Extensions
    module Llm
      module Plexus
        module Transport
          extend Legion::Extensions::Transport

          # Keep the normal extension routes and the DB-resolved Dynamic routes
          # on the same queues. The framework declares and owns the queues.
          def self.e_to_q
            %w[converse deathmatch turn].flat_map do |runner|
              [
                { to: runner, routing_key: "#{amqp_prefix}.runners.#{runner}.#" },
                { from: Legion::Extensions::Llm::Plexus::Transport::Exchanges::Catalog,
                  to: runner, routing_key: "#{lex_name}.#{runner}.*" }
              ]
            end
          end
        end
      end
    end
  end
end
