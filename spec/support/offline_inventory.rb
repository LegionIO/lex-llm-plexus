# frozen_string_literal: true

require 'legion/extensions/llm/inventory/registry'
require 'legion/extensions/llm/inventory/probe_coordinator'
require 'legion/rbac'

# Replaces only provider I/O. Every turn still crosses the real request,
# router, inventory lease, native dispatch and canonical response boundaries.
class PlexusOfflineInventory
  attr_reader :calls

  def self.submitter
    Legion::Rbac::Principal.new(id: 'offline-submitter', type: :worker, roles: ['worker'])
  end

  # Confined to a disposable broker or the in-memory transport. The host
  # presents ordinary broker deliveries without an authenticated API user.
  def self.assignments(inference: true, broker_entries: false, **)
    entries = [{ principal_type: 'human', principal_id: 'anonymous', role: 'fixture_turn' }]
    entries << { principal_type: 'human', principal_id: 'anonymous', role: 'fixture_entry' } if broker_entries
    entries << { principal_type: 'service', principal_id: 'legion:plexus', role: 'fixture_inference' } if inference
    entries
  end

  def initialize
    @calls = []
    @claims = {}
  end

  def with_inventory(transport_connected: false, inference: true, broker_entries: false, **)
    raise 'offline inference requires empty inventory' if Legion::Extensions::Llm::Inventory::Registry.snapshot.each_publication_status.any?
    raise 'requires a standalone RBAC fixture' unless Legion::Rbac.role_index.empty?

    Legion::Settings.with_overlay(
      rbac:      {
        enabled: true, enforce: true,
        static_assignments: self.class.assignments(inference: inference, broker_entries: broker_entries),
        roles: {
          fixture_inference: { permissions: [{ resource: 'llm/pipeline', actions: %w[use] }] },
          fixture_turn:      { permissions: [{ resource: 'runners/llm/plexus/runners/turn/advance', actions: %w[execute] }] },
          fixture_entry:     { permissions: %w[converse/converse converse/compare deathmatch/deathmatch].map do |entry|
            { resource: "runners/llm/plexus/runners/#{entry}", actions: %w[execute] }
          end }
        }
      },
      llm:       {
        system_baseline:           nil,
        pipeline_async_post_steps: false,
        knowledge_capture:         { enabled: false },
        metering:                  { spool: { path: File::NULL } }
      },
      transport: { connected: transport_connected }
    ) do
      Legion::Rbac.setup
      yield
    ensure
      Legion::Rbac.shutdown
    end
  ensure
    @claims.each do |key, token|
      Legion::Extensions::Llm::Inventory::Registry.remove_instance(instance_key: key, publisher_token: token)
    end
  end

  def publish(provider:, instance:, model:, tool_call: nil, tools: false, streaming: false, tier: :local, **, &script)
    key = Legion::Extensions::Llm::Inventory::Identity::InstanceKey.new(provider_family: provider, instance_id: instance)
    coordinator = Legion::Extensions::Llm::Inventory::ProbeCoordinator.new(instance_key: key, enqueue: ->(**) { true })
    callable = Provider.new(instance: instance, calls: @calls, tool_call: tool_call, script: script)
    token = Legion::Extensions::Llm::Inventory::Registry.claim_instance(
      instance_key: key, callable: callable, probe_request_handle: coordinator
    )
    @claims[key] = token
    probe = Legion::Extensions::Llm::Inventory::Registry.readiness_probe_started(instance_key: key, publisher_token: token)
    draft = offering(model: model, tools: tools, tier: tier, streaming: streaming)
    Legion::Extensions::Llm::Inventory::Registry.activate_instance_snapshot(
      instance_key: key, publisher_token: token, offerings: [draft], sequence: 0, probe_token: probe
    )
  end

  private

  def offering(model:, tools:, tier:, streaming:)
    supported = streaming ? %i[chat stream_chat] : [:chat]
    operations = Legion::Extensions::Llm::Taxonomies::OPERATIONS.to_h do |operation|
      status = supported.include?(operation) ? :supported : :unsupported
      [operation, Legion::Extensions::Llm::Inventory::OperationEvidence.new(operation: operation, status: status, source: :provider_implementation)]
    end
    unknown = Legion::Extensions::Llm::Inventory::ValueEvidence.new(status: :unknown, source: :absent)
    window = Legion::Extensions::Llm::Inventory::ValueEvidence.new(status: :known, value: 131_072, source: :provider_catalog)
    capabilities = {}
    if streaming
      capabilities[:streaming] = Legion::Extensions::Llm::Inventory::CapabilityEvidence.new(
        capability: :streaming, status: :supported, source: :provider_implementation
      )
    end
    if tools
      capabilities[:tools] = Legion::Extensions::Llm::Inventory::CapabilityEvidence.new(
        capability: :tools, status: :supported, source: :provider_implementation
      )
    end
    metadata = tier == :fleet ? { fleet_execution_contract: Legion::Extensions::Llm::Fleet::Protocol::EXACT_EXECUTION_CONTRACT } : {}
    Legion::Extensions::Llm::Inventory::OfferingDraft.new(
      model: model, provider_native_key: model, tier: tier, metadata: metadata, operation_evidence: operations,
      capability_evidence: capabilities,
      publication_source: :provider_catalog, context_evidence: window, max_output_evidence: window,
      embedding_dimensions_evidence: unknown, model_revision_evidence: unknown, tokenizer_evidence: unknown
    )
  end

  # The lex-llm provider callable contract takes positional canonical messages.
  class Provider
    def initialize(instance:, calls:, tool_call:, script:, **)
      @instance = instance
      @calls = calls
      @tool_call = tool_call
      @script = script
    end

    def chat(messages, model:, tools: nil, **)
      @calls << { instance: @instance, messages: messages.dup, model: model, tools: tools }
      return @script.call(**@calls.last) if @script

      Legion::Extensions::Llm::Canonical::Response.build(
        text: "response #{@calls.size}", model: model, stop_reason: @tool_call ? :tool_use : :end_turn,
        tool_calls: [@tool_call].compact,
        thinking: Legion::Extensions::Llm::Canonical::Thinking.build(content: 'private reasoning', signature: 'private-signature'),
        usage: Legion::Extensions::Llm::Canonical::Usage.build(input_tokens: 3, output_tokens: 2)
      )
    end

    def stream_chat(messages, model:, **)
      response = chat(messages, model: model, **)
      chunk = Legion::Extensions::Llm::Canonical::Chunk
      response.tool_calls.each do |call|
        yield chunk.tool_call_delta(tool_call: call, item_id: call.id, request_id: 'fixture-stream')
      end
      yield chunk.text_delta(delta: response.text, request_id: 'fixture-stream') unless response.text.empty?
      yield chunk.done(request_id: 'fixture-stream', stop_reason: response.stop_reason, usage: response.usage)
      response
    end

    def disconnect
      @calls = nil
    end
  end
end
