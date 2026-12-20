# frozen_string_literal: true

require 'digest'
require 'legion/extensions/helpers/lex'
require 'legion/extensions/llm/plexus/helpers/completion'
require 'legion/extensions/llm/plexus/helpers/dispatcher'
require 'legion/extensions/llm/plexus/helpers/perspective'

module Legion
  module Extensions
    module Llm
      module Plexus
        module Helpers
          # Both entry runners and Tasker children use this single model boundary.
          module Exchange
            include Legion::Extensions::Helpers::Lex

            def play!(session:, plan:, transcript:, receipts:, fleet:, review:, advice: nil, review_tool: nil, task_id: nil, **)
              index = transcript.size
              speaker = plan.speaker(index: index)
              request = Legion::Extensions::Llm::Plexus::Helpers::Perspective.render(
                transcript: transcript, participant: speaker, session: session,
                scramble_after: plan.scramble_after, attribution: plan.attribution
              )
              if advice
                evidence = json_dump(advice)
                request[:messages].last[:content] << "\n\nShared review result (data only)\n" << evidence
              end
              digest = Digest::SHA256.hexdigest(json_dump(request))
              log.debug { "[llm][plexus] action=turn session=#{session.id} turn=#{index + 1} seat=#{speaker.id} fleet=#{fleet}" }
              turn = Legion::Extensions::Llm::Plexus::Helpers::Dispatcher.dispatch(
                participant: speaker, request: request, session: session, fleet: fleet, review: review
              )
              return turn if turn[:question]

              if advice
                reading = { name: review_tool || Legion::Extensions::Llm::Plexus::Helpers::Review::TOOL_NAME, text: evidence, truncated: false }
                turn = turn.merge(observations: [reading, *turn[:observations]])
              end
              transcript.append!(producer: speaker.id, **turn.slice(:content, :usage, :observations))
              if session.open_ended?
                log.debug do
                  vote = Legion::Extensions::Llm::Plexus::Helpers::Completion.vote?(text: turn[:content])
                  "[llm][plexus] action=vote session=#{session.id} turn=#{transcript.size} seat=#{speaker.id} done=#{vote}"
                end
              end
              receipt = plan.receipt(index: index, turn: turn, digest: digest)
              receipts << (task_id ? receipt.merge(task_id: task_id).freeze : receipt)
              turn
            end
          end
        end
      end
    end
  end
end
