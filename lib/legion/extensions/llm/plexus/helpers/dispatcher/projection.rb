# frozen_string_literal: true

require 'legion/llm/api/debug_formats'
require 'legion/extensions/helpers/lex'
require 'legion/extensions/llm/plexus/helpers/snapshot'

module Legion
  module Extensions
    module Llm
      module Plexus
        module Helpers
          module Dispatcher
            # A task may retain route provenance. Only public text and approved
            # observations enter the transcript. No provider envelope is returned.
            module Projection
              include Legion::Extensions::Helpers::Lex

              TOKEN_FIELDS = %i[input_tokens output_tokens cache_read_tokens cache_write_tokens thinking_tokens].freeze
              LOCAL_SOURCES = %i[extension registry].freeze

              class << self
                def project(inference:, response:, observation_tools:, observation_chars:, review: false, **)
                  validate_envelope!(inference: inference, response: response)
                  canonical = Legion::LLM::API::DebugFormats.canonicalize_response(response)
                  validate_route!(pins: inference.trusted_constraints, routing: canonical.routing)
                  path = dispatch_path(inference: inference, response: response)
                  validate_stop!(canonical: canonical, request_id: inference.id)

                  usage = canonical.usage.to_h.slice(*TOKEN_FIELDS).freeze
                  observations = observations(calls: canonical.tool_calls, timeline: response.timeline,
                                              allowed: observation_tools, limit: observation_chars)
                  if review
                    intent = review_request(calls: canonical.tool_calls, timeline: response.timeline)
                    return intent.merge(usage: usage) if intent
                  end

                  {
                    content:         public_text(canonical: canonical),
                    stop_reason:     canonical.stop_reason,
                    usage:           usage,
                    model:           canonical.model.dup.freeze,
                    route:           public_route(canonical: canonical, response: response, path: path),
                    request_id:      inference.id.dup.freeze,
                    conversation_id: inference.conversation_id.dup.freeze,
                    observations:    observations
                  }
                end

                private

                def review_request(calls:, timeline:)
                  name = Legion::Extensions::Llm::Plexus::Helpers::Review::TOOL_NAME
                  requests = calls.select { |call| call.name == name && call.success? }
                  return if requests.empty?

                  call = requests.first
                  unless requests.one? && call.source == :extension && executed?(call: call, timeline: timeline)
                    raise Legion::Extensions::Llm::Plexus::DispatchError, 'expected one executed review request'
                  end

                  keys = call.arguments.keys.map(&:to_s) if call.arguments.is_a?(Hash)
                  unless keys && keys.uniq.size == keys.size && (keys - %w[question fleet]).empty?
                    raise Legion::Extensions::Llm::Plexus::DispatchError, 'invalid private review arguments'
                  end

                  review_acknowledgment(requested: call.arguments.transform_keys(&:to_sym), result: call.result)
                end

                def review_acknowledgment(requested:, result:)
                  accepted = json_load(result)
                  unless accepted.is_a?(Hash) && accepted[:success] == true && accepted[:status] == 'requested' &&
                         accepted[:question].is_a?(String) && accepted[:question] == requested[:question] &&
                         [true, false].include?(accepted[:fleet]) && accepted[:fleet] == requested.fetch(:fleet, false)
                    raise Legion::Extensions::Llm::Plexus::DispatchError, 'unconfirmed private review request'
                  end

                  accepted.slice(:question, :fleet)
                rescue Legion::JSON::ParseError => e
                  raise Legion::Extensions::Llm::Plexus::DispatchError, 'invalid review acknowledgment', cause: e
                end

                def public_text(canonical:)
                  Legion::Extensions::Llm::Plexus::Helpers::Snapshot.text(value: canonical.text, field: :content)
                rescue Legion::Extensions::Llm::Plexus::InvalidSessionError => e
                  raise Legion::Extensions::Llm::Plexus::DispatchError,
                        'dispatch returned blank text or invalid encoding', cause: e
                end

                # Match a successful execution in the native timeline. A
                # provider-supplied result alone is insufficient evidence.
                def observations(calls:, timeline:, allowed:, limit:)
                  names = allowed.is_a?(Array) ? allowed.map(&:to_s) : []
                  calls.filter_map do |call|
                    # The native loop retains earlier failed executions even when
                    # the model recovered. They are terminal, never observations.
                    next if recorded_failure?(call: call, timeline: timeline)

                    validate_call!(call: call)
                    next if call.name == Legion::Extensions::Llm::Plexus::Helpers::Review::TOOL_NAME
                    next unless LOCAL_SOURCES.include?(call.source) && names.include?(call.name)
                    next unless executed?(call: call, timeline: timeline)

                    truncated = !limit.nil? && call.result.length > limit
                    text = truncated ? call.result[0, limit] : call.result.dup
                    { name: call.name.dup.freeze, text: text.freeze, truncated: truncated }.freeze
                  end.freeze
                end

                def validate_call!(call:)
                  return if call.success? && call.result.is_a?(String) && call.source && call.source != :client

                  raise Legion::Extensions::Llm::Plexus::DispatchError, 'unresolved tool call in final reply'
                end

                def recorded_failure?(call:, timeline:)
                  call.error? && call.source && call.source != :client && call.result.is_a?(String) &&
                    !call.id.to_s.empty? && executed?(call: call, timeline: timeline, status: :error)
                end

                def executed?(call:, timeline:, status: :success)
                  timeline.any? do |event|
                    next unless event[:category] == :tool && event[:key] == "tool:execute:#{call.name}"

                    data = event.fetch(:data)
                    data[:tool_call_id] == call.id && data[:source_type] == call.source && data[:status] == status
                  end
                end

                def dispatch_path(inference:, response:)
                  expected = inference.trusted_constraints.tier == :fleet ? :fleet : :direct
                  attempts = response.routing[:route_attempts]
                  if attempts.is_a?(Array) && !attempts.empty? && attempts.all? { |attempt| attempt.is_a?(Hash) && attempt[:dispatch_path] == expected } &&
                     attempts.last[:status] == :success
                    return expected
                  end

                  raise Legion::Extensions::Llm::Plexus::DispatchError, 'unverified inference delivery path'
                end

                def public_route(canonical:, response:, path:)
                  route = canonical.routing.slice(:provider, :instance, :model, :tier).merge(dispatch_path: path)
                  route[:offering_id] = response.routing[:offering_id] if response.routing[:offering_id]
                  route.select! { |_key, value| value.is_a?(String) || value.is_a?(Symbol) }
                  Legion::Extensions::Llm::Plexus::Helpers::Snapshot.mapping(value: route, field: :route)
                end

                def validate_stop!(canonical:, request_id:, **)
                  return unless %i[error content_filter max_tokens tool_use].include?(canonical.stop_reason)

                  raise Legion::Extensions::Llm::Plexus::IncompleteResponse.new(request_id: request_id, stop_reason: canonical.stop_reason)
                end

                def validate_envelope!(inference:, response:)
                  unless response.is_a?(Legion::LLM::Inference::Response) &&
                         response.request_id == inference.id && response.conversation_id == inference.conversation_id
                    raise Legion::Extensions::Llm::Plexus::DispatchError, 'response does not match the dispatched turn'
                  end

                  # DebugFormats stringifies non-String content. Never send a Ruby inspect
                  # string containing opaque blocks, signatures or tool payloads to a peer.
                  message = response.message
                  return if message.is_a?(Hash) && message[:role].to_s == 'assistant' && message[:content].is_a?(String)

                  raise Legion::Extensions::Llm::Plexus::DispatchError, 'expected an assistant text message'
                end

                def validate_route!(pins:, routing:)
                  return if routing[:provider].to_s == pins.provider && routing[:model].to_s == pins.model &&
                            (pins.instance_id.nil? || routing[:instance].to_s == pins.instance_id)

                  raise Legion::Extensions::Llm::Plexus::DispatchError, 'response routing disagrees with the seat pins'
                end
              end
            end
          end
        end
      end
    end
  end
end
