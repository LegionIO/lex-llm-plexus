# frozen_string_literal: true

module Legion
  module Extensions
    module Llm
      module Plexus
        module Helpers
          # A close is a vote by the current speaker. Any substantive continuation
          # without the marker reopens the discussion, including after a role swap.
          module Completion
            UNTIL_DONE = 'until_done'
            MARKER = '[[DONE]]'
            INSTRUCTIONS = <<~TEXT.strip.freeze
              Pursue the strongest remaining objection. Check supplied evidence before looking elsewhere.
              Use the relevant source directly. For Ruby or Python send source in code, script arguments
              in command and timeouts in milliseconds. Prefer local reads over network calls for supplied files.
              Start searches with the query alone. Omit optional limits unless the question needs one.
              After a failure, correct the input or choose a different source. Repeating identical calls stops
              the turn. If the evidence is still missing, say what is unknown and finish on the available facts.
              There is no fixed number of turns. When you have no substantive challenge left, give your
              final position, then put [[DONE]] alone on the last line. You may finish in disagreement.
              If the other side closes and you have a new objection, raise it without the marker.
              Otherwise give your verdict and close too. Do not prolong the exchange with acknowledgments.
              For a Decision and Evidence response, put the marker after the Evidence line when finished.
            TEXT

            def self.open?(turns:, **)
              [UNTIL_DONE, :until_done].include?(turns)
            end

            def self.vote?(text:, **)
              text.rstrip.lines.last&.strip == MARKER
            end

            def self.without_vote(text:, **)
              vote?(text: text) ? text.rstrip.delete_suffix(MARKER).rstrip : text
            end
          end
        end
      end
    end
  end
end
