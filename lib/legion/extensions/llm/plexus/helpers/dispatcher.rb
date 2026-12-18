# frozen_string_literal: true

require 'securerandom'
require 'timeout'
require 'legion/context'
require 'legion/llm'
require 'legion/llm/fleet'
require 'legion/llm/router'
require 'legion/extensions/helpers/lex'
require 'legion/extensions/llm/plexus/errors'
require 'legion/extensions/llm/plexus/helpers/inputs'
require 'legion/extensions/llm/plexus/helpers/review'
require 'legion/extensions/llm/plexus/helpers/dispatcher/projection'

module Legion
  module Extensions
    module Llm
      module Plexus
        module Helpers
          # One task, one native inference. The host owns execution, tool selection,
          # routing, metering, and error handling inside the inference pipeline.
          module Dispatcher
            include Legion::Extensions::Helpers::Lex

            TASK_FIELDS = %i[
              task_id parent_id master_id chain_id principal_id principal_type worker_id tenant_id
              originating_principal_id originating_principal_type correlation_id
            ].freeze

            # The executor clears these slots when it exits. A synchronous review
            # runs inside the requesting tool on the same thread.
            EXECUTOR_CONTEXT = %i[
              legion_llm_in_pipeline legion_current_tool_call_id legion_current_tool_name
              legion_current_tool_started_at legion_current_tool_history_index
              legion_log_request_id legion_log_conv_id legion_log_exchange_id legion_log_chain_id
            ].freeze
            private_constant :EXECUTOR_CONTEXT

            class << self
              def dispatch(participant:, request:, session:, review: false, fleet: false, **)
                inference = build_request(participant: participant, request: request, session: session, review: review, fleet: fleet)
                response = execute(inference: inference, session: session, participant: participant)
                Legion::Extensions::Llm::Plexus::Helpers::Dispatcher::Projection.project(
                  inference: inference, response: response,
                  observation_tools: settings[:observation_tools], review: review && settings[:task_chains] == true,
                  observation_chars: session.metadata[:observation_chars]
                )
              rescue Legion::LLM::LLMError, Timeout::Error, IOError, SystemCallError => e
                # Preserve the cause locally. The enclosing runner handles the
                # exception without publishing a provider's raw message.
                raise Legion::Extensions::Llm::Plexus::DispatchError,
                      "inference failed for seat=#{participant.id} (#{e.class})"
              end

              def build_request(participant:, request:, session:, review: false, fleet: false, **)
                Legion::Extensions::Llm::Plexus::Helpers::Inputs.validate_fleet!(fleet: fleet)
                context = Legion::Context.current_task_context.to_h.slice(*TASK_FIELDS)
                inference = Legion::LLM::Inference::Request.build(
                  messages:        request.fetch(:messages),
                  system:          request.fetch(:system),
                  routing:         {
                    provider: participant.provider,
                    model:    participant.model,
                    instance: participant.instance,
                    tier:     (:fleet if fleet)
                  }.compact,
                  generation:      { temperature: session.metadata.fetch(:temperature) },
                  tools:           review ? [review_definition] : nil,
                  extra:           { debate: false },
                  metadata:        { incognito: false, plexus_session_id: session.id },
                  caller:          context.merge(requested_by: { type: :service, identity: 'legion:plexus' }),
                  agent:           { id: "legion:plexus:#{session.id}", task_id: context[:task_id] }.compact,
                  tracing:         {
                    trace_id:       SecureRandom.hex(16),
                    correlation_id: context.fetch(:correlation_id, session.id)
                  },
                  conversation_id: "plexus_#{SecureRandom.hex(12)}"
                )
                validate_pins!(pins: inference.trusted_constraints, participant: participant)
                return direct_request(inference: inference) unless fleet

                router = Legion::LLM::Router.new(request: inference, operation: :chat, body_model: nil)
                unless inference.trusted_constraints.tier == :fleet && router.fleet_enabled? && Legion::LLM::Fleet::Dispatcher.fleet_available?
                  raise Legion::Extensions::Llm::Plexus::DispatchError, 'Fleet dispatch is unavailable'
                end

                inference
              end

              private

              def execute(inference:, session:, participant:, **)
                thread = ::Thread.current
                previous = EXECUTOR_CONTEXT.to_h { |key| [key, thread[key]] }
                log.debug do
                  "[llm][plexus] action=inference session=#{session.id} seat=#{participant.id} " \
                    "request_id=#{inference.id} conversation_id=#{inference.conversation_id}"
                end
                Legion::LLM::Inference::Executor.new(inference).call
              ensure
                previous&.each { |key, value| thread[key] = value }
              end

              # Direct dispatch includes local, cloud and frontier providers.
              # Ask the host about eligibility in its own priority order. Pin one
              # eligible tier so retries cannot turn a direct call into Fleet work.
              def direct_request(inference:)
                Legion::LLM::Router.tier_priority.each do |tier|
                  next if tier == :fleet || !Legion::LLM::Router.tier_available?(tier)

                  routing = inference.routing.merge(tier: tier)
                  constraints = Legion::LLM::Inference::Request.trusted_from_routing(routing, inference.routing_settings_snapshot)
                  candidate = inference.with(routing: routing, trusted_constraints: constraints)
                  router = Legion::LLM::Router.new(request: candidate, operation: :chat, body_model: nil)
                  return candidate if router.lane_available?
                end
                raise Legion::Extensions::Llm::Plexus::DispatchError, 'no matching direct provider'
              end

              def review_definition
                definition = Legion::Extensions::Llm::Plexus::Runners::Deathmatch.definition_for(:request)
                {
                  name:        Legion::Extensions::Llm::Plexus::Helpers::Review::TOOL_NAME,
                  description: definition.fetch(:desc),
                  parameters:  definition.fetch(:inputs),
                  source:      { type: :extension, lex: 'lex-llm-plexus', runner: 'Deathmatch', function: 'request' }
                }
              end

              def validate_pins!(pins:, participant:)
                # The chat convenience helper drops instance constraints. Validate
                # the exact pins after native request normalization, before dispatch.
                return if pins.provider == participant.provider.to_s && pins.model == participant.model &&
                          (participant.instance.nil? || pins.instance_id == participant.instance.to_s)

                raise Legion::Extensions::Llm::Plexus::DispatchError, 'seat requires explicit routing pins'
              end
            end
          end
        end
      end
    end
  end
end
