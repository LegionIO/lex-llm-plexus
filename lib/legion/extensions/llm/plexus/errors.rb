# frozen_string_literal: true

module Legion
  module Extensions
    module Llm
      module Plexus
        # Error taxonomy for Plexus.
        #
        # All Plexus-raised failures descend from Plexus::Error so callers can rescue
        # the whole family with one clause. Specific subclasses mark where the failure
        # originated: session construction/validation vs. in-process dispatch.
        class Error < StandardError; end

        # Raised when an in-process dispatch to the LLM pipeline fails or returns
        # unusable (e.g. blank) text. See Helpers::Dispatcher.
        class DispatchError < Error; end

        # Raised by Session.build when the session inputs are invalid
        # (fewer than two participants, blank seed, or an unknown mode).
        class InvalidSessionError < Error; end
      end
    end
  end
end
