# frozen_string_literal: true

require 'legion/transport/exchange'

module Legion
  module Extensions
    module Llm
      module Plexus
        module Transport
          module Exchanges
            # lex-lex registers the extension name as its catalog exchange.
            class Catalog < Legion::Transport::Exchange
              def exchange_name
                Legion::Extensions::Llm::Plexus.lex_name
              end
            end
          end
        end
      end
    end
  end
end
