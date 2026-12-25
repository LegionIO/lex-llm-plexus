# frozen_string_literal: true

require 'mcp'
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
                  inference: inference, response: response, lane_id: participant.lane_id,
                  observation_tools: settings[:observation_tools], review: task_review?(review: review),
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
                tier = participant.tier
                raise Legion::Extensions::Llm::Plexus::DispatchError, "lane_id requires fleet=#{tier == :fleet}" if tier && (tier == :fleet) != fleet

                context = Legion::Context.current_task_context.to_h.slice(*TASK_FIELDS)
                choice = settings.fetch(:tool_choice)
                unless [:auto, :none, 'auto', 'none'].include?(choice)
                  raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'Plexus tool_choice must be auto or none'
                end

                restriction = Legion::Extensions::Llm::Plexus::Helpers::Inputs.tool_choice(value: session.metadata[:tool_choice])
                choice = :none if restriction == :none

                inference = Legion::LLM::Inference::Request.build(
                  messages:        request.fetch(:messages),
                  system:          request.fetch(:system),
                  routing:         {
                    provider: participant.provider,
                    model:    participant.model,
                    instance: participant.instance,
                    tier:     fleet ? :fleet : tier
                  }.compact,
                  generation:      { temperature: session.metadata.fetch(:temperature) },
                  tools:           review && choice.to_sym == :auto ? [review_definition] : nil,
                  tool_choice:     { mode: choice.to_sym },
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

              # Tools return their answer to the requesting chat. Only an entry
              # delivered through Tasker has a relationship to drive a continuation.
              def entry_config(config:, server_context: nil, **)
                return config unless config[:task_chains] == true && tool_call?(server_context: server_context)

                config.merge(task_chains: false)
              end

              # Only the active runner owns the task outcome. A nested tool can
              # invoke the same function and must still report its own MCP error.
              def invalid_session(error:, runner:, function:, server_context: nil, **)
                raise error if tool_call?(server_context: server_context)

                context = Legion::Context.current_task_context.to_h
                raise error unless context[:runner_class].to_s == runner.to_s && context[:function].to_s == function.to_s

                handle_exception(error, level: :warn, operation: :plexus_input, function: function)
                { success: false, continue: false, status: :error, error: { code: :invalid_session, message: error.message } }
              end

              # An ordinary chat has no preassigned reviewers. Let the same router
              # that runs each turn choose and pin the seats before the first call.
              def review_pair(question:, fleet:, **)
                request = Legion::LLM::Inference::Request.build(
                  messages: [{ role: :user, content: question }], metadata: { incognito: false }
                )
                tiers = fleet ? [:fleet] : Legion::LLM::Router.tier_priority.reject { |tier| tier == :fleet }
                routers = tiers.filter_map do |tier|
                  next unless Legion::LLM::Router.tier_available?(tier)

                  candidate = on_tier(inference: request, tier: tier)
                  router = Legion::LLM::Router.new(request: candidate, operation: :chat, body_model: nil)
                  router if router.lane_available?
                end
                first = routers.first&.next_lane
                unless first.is_a?(Legion::Extensions::Llm::Routing::Selection)
                  raise Legion::Extensions::Llm::Plexus::DispatchError, 'no eligible reviewer route'
                end

                exclusion = Legion::Extensions::Llm::Routing::Exclusion.new(
                  target_kind: :attempt_target, target: first.attempt_target_key, reason: 'first_reviewer', evidence: {}, lifetime: :request
                )
                routers.each { |router| router.add_exclusion(exclusion: exclusion) }
                alternative = routers.find(&:lane_available?)
                second = alternative ? alternative.next_lane : first
                unless second.is_a?(Legion::Extensions::Llm::Routing::Selection)
                  raise Legion::Extensions::Llm::Plexus::DispatchError, 'reviewer route changed during selection'
                end

                [first, second].each_with_index.map do |lane, index|
                  { id: "reviewer-#{index + 1}", provider: lane.provider_family, model: lane.model, instance: lane.instance_id }
                end
              end

              private

              def tool_call?(server_context:)
                server_context.is_a?(::MCP::ServerContext) || ::Thread.current[:legion_current_tool_name].to_s.start_with?('legion-llm_plexus-')
              end

              def task_review?(review:)
                scope = Legion::Context.current_session&.metadata&.[](:plexus_review)
                scope == :tasker || (scope.nil? && review && settings[:task_chains] == true)
              end

              def on_tier(inference:, tier:)
                routing = inference.routing.merge(tier: tier)
                constraints = Legion::LLM::Inference::Request.trusted_from_routing(routing, inference.routing_settings_snapshot)
                inference.with(routing: routing, trusted_constraints: constraints)
              end

              def execute(inference:, session:, participant:, **)
                thread = ::Thread.current
                previous = EXECUTOR_CONTEXT.to_h { |key| [key, thread[key]] }
                log.debug do
                  "[llm][plexus] action=inference session=#{session.id} seat=#{participant.id} " \
                    "service_request_id=#{inference.id} service_conversation_id=#{inference.conversation_id}"
                end
                executor = Legion::LLM::Inference::Executor.new(inference)
                log.unknown do
                  "action=gaia_llm_call source=lex-llm-plexus operation=participant api=chat mode=#{session.mode} " \
                    "service_request_id=#{inference.id} service_conversation_id=#{inference.conversation_id} messages=#{inference.messages.size}"
                end
                executor.call
              ensure
                previous&.each { |key, value| thread[key] = value }
              end

              # Direct dispatch includes local, cloud and frontier providers.
              # Ask the host about eligibility in its own priority order. Pin one
              # eligible tier so retries cannot turn a direct call into Fleet work.
              def direct_request(inference:)
                Legion::LLM::Router.tier_priority.each do |tier|
                  next if tier == :fleet || !Legion::LLM::Router.tier_available?(tier)
                  next if inference.trusted_constraints.tier && tier != inference.trusted_constraints.tier

                  candidate = on_tier(inference: inference, tier: tier)
                  router = Legion::LLM::Router.new(request: candidate, operation: :chat, body_model: nil)
                  return candidate if router.lane_available?
                end
                raise Legion::Extensions::Llm::Plexus::DispatchError,
                      'no matching direct provider. Call legion_list_llm_offerings with chat_eligible=true and copy an exact non-Fleet lane_id or model name.'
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
                return if pins.provider == participant.provider&.to_s && pins.model == participant.model &&
                          (!participant.tier || participant.tier == pins.tier) &&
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
