# frozen_string_literal: true

require 'spec_helper'
require 'support/offline_inventory'
require 'legion/extensions/llm/plexus/helpers/dispatcher'

RSpec.describe Legion::Extensions::Llm::Plexus::Helpers::Dispatcher do
  let(:participant) do
    Legion::Extensions::Llm::Plexus::Participant.new(
      id: :alpha, model: 'model-a', provider: :example, instance: nil, system_baseline: nil
    )
  end
  let(:session) do
    Legion::Extensions::Llm::Plexus::Session.build(
      id: 'session-123', seed: 'open the discussion', mode: :find_a_solution, max_turns: 2,
      metadata: { temperature: 0.25, observation_chars: 3 },
      participants: [participant, participant.with(id: :beta, model: 'model-b')]
    )
  end
  let(:request) do
    { system: 'be terse', messages: [{ role: :user, content: 'open the discussion' }] }
  end

  # Exercise the actual Request, Response and DebugFormats contracts. Only the
  # executor call is replaced and that replacement is scoped to a single turn.
  def reply(inference:, content: 'answer', routing: inference.routing, **attributes)
    receipt = { dispatch_path: :direct, status: :success }
    routing = { route_attempts: [receipt] }.merge(routing)
    Legion::LLM::Inference::Response.build(
      request_id: inference.id, conversation_id: inference.conversation_id,
      routing: routing, message: { role: :assistant, content: content },
      tokens: { input_tokens: 12, output_tokens: 8 }, stop: { reason: :end_turn },
      **attributes
    )
  end

  def dispatch(seat: participant, review: false, **)
    allow(Legion::LLM::Inference::Executor).to receive(:new) do |inference|
      instance_double(Legion::LLM::Inference::Executor).tap do |executor|
        allow(executor).to receive(:call) { yield(inference) }
      end
    end
    described_class.dispatch(participant: seat, request: request, session: session, review: review)
  end

  it 'keeps every reviewer tool-free for the duration of a scoped review' do
    inventory = PlexusOfflineInventory.new
    inventory.with_inventory do
      %i[primary secondary].each do |key|
        inventory.publish(provider: :example, instance: key, model: key.to_s, tools: true)
      end
      Legion::Settings.with_overlay(extensions: { llm: { plexus: { tool_choice: :none, deathmatch_turns: 2 } } }) do
        result = Legion::Extensions::Llm::Plexus::Runners::Deathmatch.request(question: 'Is the review complete?')
        expect(result).to include(success: true, turns: 2)
        expect(inventory.calls.map { |call| call[:model] }).to contain_exactly('primary', 'secondary')
        expect(inventory.calls).to all(include(tools: be_nil.or(be_empty)))
      end
      expect(described_class.settings[:tool_choice]).to eq(:auto)
    end
  end

  describe '.dispatch' do
    around do |example|
      inventory = PlexusOfflineInventory.new
      inventory.with_inventory do
        %i[primary secondary].each { |key| inventory.publish(provider: :example, instance: key, model: 'model-a', tools: true) }
        example.run
      end
    end

    it 'emits one call marker for the nested participant with separate service identifiers' do
      logger = described_class.send(:log)
      allow(described_class).to receive(:log).and_return(logger)
      entries = []
      allow(logger).to receive(:unknown) { |&message| entries << message.call }

      dispatch do |inference|
        expect(entries.length).to eq(1)
        expect(entries.first).to include('action=gaia_llm_call source=lex-llm-plexus operation=participant',
                                         "service_request_id=#{inference.id}", "service_conversation_id=#{inference.conversation_id}")
        expect(entries.first).not_to match(/\s(?:request|conversation)_id=/)
        reply(inference: inference)
      end
      expect(entries.length).to eq(1)
    end

    it 'accepts the JSON setting for ordinary participants and suppresses the nested review tool' do
      Legion::Settings.with_overlay(extensions: { llm: { plexus: { tool_choice: 'none' } } }) do
        [false, true].each do |review|
          inference = described_class.build_request(participant: participant, request: request, session: session, review: review)
          expect(inference.tool_choice).to eq(mode: :none)
          expect(inference.tools).to be_nil
        end
      end
      expect(described_class.build_request(participant: participant, request: request, session: session, review: true).tools).not_to be_empty
    end

    it 'rejects invalid host tool policy before execution' do
      Legion::Settings.with_overlay(extensions: { llm: { plexus: { tool_choice: 'all' } } }) do
        expect { described_class.build_request(participant: participant, request: request, session: session) }
          .to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /tool_choice/)
      end
    end

    it 'pins provider, model and optional instance through trusted routing constraints' do
      dispatch(seat: participant.with(instance: :secondary)) do |inference|
        expect(inference).to be_a(Legion::LLM::Inference::Request)
        expect(inference.routing).to include(provider: :example, model: 'model-a', instance: :secondary)
        expect(inference.trusted_constraints).to have_attributes(provider: 'example', model: 'model-a', instance_id: 'secondary')
        reply(inference: inference, routing: { provider: 'example', model: 'model-a', instance: 'secondary' })
      end
    end

    it 'builds a service request with a canonical transcript and leaves tools to the host' do
      dispatch do |inference|
        expect(inference.routing).not_to have_key(:instance)
        expect(inference.tokens).to eq(max: Legion::Settings[:llm][:max_output_tokens])
        expect(inference.generation).to eq(temperature: 0.25)
        expect(inference.tools).to be_nil
        expect(inference.tool_choice).to eq(mode: :auto)
        expect(inference.extra).to include(debate: false)
        expect(inference.metadata).to include(incognito: false)
        expect(inference.caller).to include(requested_by: { type: :service, identity: 'legion:plexus' })
        expect(inference.metadata[:plexus_session_id]).to eq('session-123')
        expect(inference.system).to eq(request[:system])
        expect(inference.messages.size).to eq(1)
        expect(inference.messages.first).to be_a(Legion::Extensions::Llm::Canonical::Message)
        expect(inference.messages.first).to have_attributes(role: :user, content: 'open the discussion')
        reply(inference: inference)
      end
    end

    it 'keeps review requests visible to host accounting even with an incognito task context' do
      Legion::Context.with_task_context(incognito: true) do
        dispatch(review: true) do |inference|
          expect(inference.metadata).to include(incognito: false, plexus_session_id: 'session-123')
          expect(inference.caller).not_to have_key(:incognito)
          reply(inference: inference)
        end
      end
    end

    it 'restores the enclosing request and tool context when the executor fails' do
      keys = %i[legion_current_tool_started_at legion_current_tool_name legion_log_request_id legion_llm_in_pipeline]
      thread = Thread.current
      previous = keys.to_h { |key| [key, thread[key]] }
      frame = [Time.now, 'fixture', 'parent', true]
      keys.zip(frame).each { |key, value| thread[key] = value }
      expect do
        dispatch do
          keys.each { |key| thread[key] = nil }
          raise Legion::LLM::ProviderError, 'fixture error'
        end
      end.to raise_error(Legion::Extensions::Llm::Plexus::DispatchError)
      expect(keys.map { |key| thread[key] }).to eq(frame)
    ensure
      previous.each { |key, value| thread[key] = value }
    end

    it 'does not accept missing, failed or mixed dispatch evidence as a direct reply' do
      direct = { dispatch_path: :direct, status: :success }
      fleet = { dispatch_path: :fleet, status: :success }
      [nil, [], [nil], [fleet], [fleet, direct], [direct.merge(status: :failure)]].each do |attempts|
        expect do
          dispatch { |inference| reply(inference: inference, routing: inference.routing.merge(route_attempts: attempts)) }
        end.to raise_error(Legion::Extensions::Llm::Plexus::DispatchError, /delivery path/)
      end
    end

    it 'requires the executed tool acknowledgment to match the requested route and question' do
      name = Legion::Extensions::Llm::Plexus::Helpers::Review::TOOL_NAME
      asked = { question: 'Did the timer expire?', fleet: true }
      granted = asked.merge(success: true, status: 'requested')
      event = { category: :tool, key: "tool:execute:#{name}", data: { tool_call_id: 'call-1', source_type: :extension, status: :success } }
      [granted.merge(fleet: false), granted.merge(question: 'Unrelated question'), granted.merge(success: false), granted.except(:fleet)].each do |ack|
        tool = Legion::Extensions::Llm::Canonical::ToolCall.build(
          name: name, id: 'call-1', arguments: asked, source: :extension, status: :success, result: Legion::JSON.dump(ack)
        )
        expect do
          dispatch(review: true) { |inference| reply(inference: inference, tools: [tool], timeline: [event]) }
        end.to raise_error(Legion::Extensions::Llm::Plexus::DispatchError, /unconfirmed/)
      end
    end

    it 'resumes a Tasker deathmatch using the confirmed integer without replaying a quoted count' do
      name = 'legion-llm_plexus-deathmatch-deathmatch'
      asked = { question: 'Did the timer expire?', participants: [{ id: 'first' }, { id: 'second' }], max_turns: '2' }
      event = { category: :tool, key: "tool:execute:#{name}", data: { tool_call_id: 'call-1', source_type: :extension, status: :success } }
      resume = lambda do |count|
        granted = { success: true, status: 'requested', question: asked[:question], fleet: false, max_turns: count }
        call = Legion::Extensions::Llm::Canonical::ToolCall.build(
          name: name, id: 'call-1', arguments: asked, source: :extension, status: :success, result: Legion::JSON.dump(granted)
        )
        dispatch(review: true) { |inference| reply(inference: inference, tools: [call], timeline: [event]) }
      end

      expect(resume.call(2)).to include(max_turns: 2, participants: asked[:participants])
      [0, 3, '2', nil].each do |invalid|
        expect { resume.call(invalid) }.to raise_error(Legion::Extensions::Llm::Plexus::DispatchError, /unconfirmed/)
      end
    end

    it 'attributes the turn to its native runner task without importing privileges or old history' do
      context = {
        task_id: 12, parent_id: 8, master_id: 3, chain_id: 'chain', principal_id: 'original',
        principal_type: 'worker', originating_principal_id: 'originator', worker_id: 'worker',
        tenant_id: 'tenant', correlation_id: 'parent-correlation', conversation_id: 'parent-conversation'
      }
      Legion::Context.with_task_context(context) do
        dispatch do |inference|
          expect(inference.caller).to include(context.except(:conversation_id))
          expect(inference.caller[:requested_by]).to eq(type: :service, identity: 'legion:plexus')
          expect(inference.tracing[:correlation_id]).to eq('parent-correlation')
          expect(inference.agent).to eq(id: 'legion:plexus:session-123', task_id: 12)
          expect(inference.conversation_id).not_to eq('parent-conversation')
          reply(inference: inference)
        end
        expect(Legion::Context.current_task_context).to eq(context)
      end
    end

    it 'builds fresh request and conversation IDs, isolating each caller without shared executor state' do
      replies = %w[first second].map do |text|
        dispatch { |inference| reply(inference: inference, content: text) }
      end

      expect(replies.map { |result| result.fetch(:content) }).to eq(%w[first second])
      expect(replies.map { |result| result.fetch(:request_id) }.uniq.size).to eq(2)
      ids = replies.map { |result| result.fetch(:conversation_id) }
      expect(ids.uniq.size).to eq(2)
      expect(ids).to all(start_with('plexus_'))
    end

    it 'projects public text and accounting without the raw provider envelope' do
      text = "  answer with spaces\n and newlines\n"
      thinking = Legion::Extensions::Llm::Canonical::Thinking.build(content: 'unshared reasoning', signature: 'unshared signature')
      result = dispatch { |inference| reply(inference: inference, content: text, thinking: thinking) }

      expect(result).to include(content: text, stop_reason: :end_turn, model: 'model-a')
      expect(result[:usage]).to include(input_tokens: 12, output_tokens: 8)
      expect(result).not_to have_key(:raw)
      expect(Legion::JSON.dump(result)).not_to include('unshared')
    end

    it 'keeps missing usage and stop reason absent' do
      result = dispatch { |inference| reply(inference: inference, tokens: {}, stop: {}) }
      expect(result[:usage]).to eq({})
      expect(result[:stop_reason]).to be_nil
    end

    it 'limits usage to canonical token counts' do
      result = dispatch do |inference|
        tokens = {
          input: 3, output: 4, thinking_tokens: 1, cache_read_tokens: 2, cache_write_tokens: 9,
          metadata: { raw_prompt: 'private' }, units: { data: %w[private] }, custom_counter: 3
        }
        reply(inference: inference, tokens: tokens)
      end

      expect(result[:usage]).to eq(input_tokens: 3, output_tokens: 4, thinking_tokens: 1, cache_read_tokens: 2, cache_write_tokens: 9)
      expect(Legion::JSON.dump(result)).not_to include('private')
    end

    it 'returns actual selected route and turn identity without private routing metadata' do
      result = dispatch do |inference|
        routing = inference.routing.merge(
          instance: :primary, tier: :local, offering_id: 'local:example:primary:inference:model-a',
          offering_metadata: { details: 'private' }, route_attempts: [{ dispatch_path: :direct, status: :failure, failure_reason: 'private' },
                                                                      { dispatch_path: :direct, status: :success }]
        )
        reply(inference: inference, routing: routing)
      end

      expect(result[:route]).to eq(provider: :example, model: 'model-a', instance: :primary, tier: :local, dispatch_path: :direct,
                                   offering_id: 'local:example:primary:inference:model-a')
      expect(result[:request_id]).to start_with('req_')
      expect(result[:conversation_id]).to start_with('plexus_')
      expect(Legion::JSON.dump(result)).not_to include('private')
    end

    it 'snapshots the evidence even if the caller reuses the mutable response buffers' do
      instance = +'primary'
      content = +'answer'
      result = dispatch do |inference|
        routing = inference.routing.merge(instance: instance, tier: { private: true })
        reply(inference: inference, routing: routing, content: content)
      end

      instance.replace('changed')
      content.replace('changed')
      expect(result[:route]).to eq(provider: :example, model: 'model-a', instance: 'primary', dispatch_path: :direct)
      expect(result[:route]).to be_frozen
      expect(result[:route][:instance]).to be_frozen
      expect(result[:request_id]).to be_frozen
      expect(result[:conversation_id]).to be_frozen
      expect(result[:content]).to eq('answer')
    end

    it 'checks the full offering id on exact lanes and rejects a missing or substituted receipt' do
      lane = 'local:example:primary:inference:model-a'
      seat = Legion::Extensions::Llm::Plexus::Participant.build(id: :alpha, lane_id: lane)
      [nil, 'direct:example:primary:inference:model-a'].each do |wrong|
        expect do
          dispatch(seat: seat) do |inference|
            expect(inference.trusted_constraints).to have_attributes(tier: :local, instance_id: 'primary', model: 'model-a', provider: 'example')
            reply(inference: inference, routing: inference.routing.merge(offering_id: wrong))
          end
        end.to raise_error(Legion::Extensions::Llm::Plexus::DispatchError, /offering_id/)
      end
    end

    it 'rejects an auto-routing alias before calling any executor' do
      expect do
        dispatch(seat: participant.with(model: 'legionio')) { raise ArgumentError, 'executor must never be reached' }
      end.to raise_error(Legion::Extensions::Llm::Plexus::DispatchError, /routing pins/)
    end

    [{ model: 'wrong-model' }, { provider: 'wrong-provider' }, { instance: 'wrong-instance' }].each do |change|
      it "rejects a changed #{change.keys.first} in the response" do
        expect do
          dispatch(seat: participant.with(instance: :primary)) do |inference|
            reply(inference: inference, routing: inference.routing.merge(change))
          end
        end.to raise_error(Legion::Extensions::Llm::Plexus::DispatchError, /response routing/)
      end
    end

    %i[request_id conversation_id].each do |field|
      it "rejects an unrelated #{field}" do
        expect do
          dispatch { |inference| reply(inference: inference, field => 'different') }
        end.to raise_error(Legion::Extensions::Llm::Plexus::DispatchError, /dispatched turn/)
      end
    end

    { whitespace: "  \n ", unicode_space: "\u2003", malformed: "\xFF".dup.force_encoding('UTF-8') }.each do |kind, text|
      it "rejects #{kind} text before transcript insertion" do
        expect do
          dispatch { |inference| reply(inference: inference, content: text) }
        end.to raise_error(Legion::Extensions::Llm::Plexus::DispatchError, /blank text|invalid encoding/)
      end
    end

    it 'does not stringify opaque or private content blocks' do
      expect do
        dispatch { |inference| reply(inference: inference, content: [{ type: :thinking, thinking: 'unshared' }]) }
      end.to raise_error(Legion::Extensions::Llm::Plexus::DispatchError, /assistant text/)
    end

    it 'rejects unexpected tool calls even alongside visible text and an ordinary stop' do
      tool = Legion::Extensions::Llm::Canonical::ToolCall.build(name: 'unrequested', source: :extension)
      expect do
        dispatch { |inference| reply(inference: inference, tools: [tool]) }
      end.to raise_error(Legion::Extensions::Llm::Plexus::DispatchError, /tool call/)
    end

    context 'with a completed native tool execution' do
      let(:call) do
        Legion::Extensions::Llm::Canonical::ToolCall.build(
          id: 'private-id', name: 'gauge', arguments: { token: 'private' }, source: :registry,
          status: :success, result: 'raining'
        )
      end

      let(:receipt) do
        { category: :tool, key: 'tool:execute:gauge', data: { tool_call_id: call.id, source_type: :registry, status: :success } }
      end

      it 'publishes no tool payload without an operator grant' do
        result = dispatch { |inference| reply(inference: inference, tools: [call], timeline: [receipt]) }
        expect(result[:observations]).to be_empty
        expect(Legion::JSON.dump(result)).not_to match(/private|raining/)
      end

      it 'preserves only approved bounded observations with matching execution receipts' do
        Legion::Settings.with_overlay(extensions: { llm: { plexus: { observation_tools: ['gauge'] } } }) do
          result = dispatch { |inference| reply(inference: inference, tools: [call], timeline: [receipt]) }
          expect(result[:observations]).to eq([{ name: 'gauge', text: 'rai', truncated: true }])
          expect(Legion::JSON.dump(result)).not_to match(/private|raining/)
        end
      end

      it 'does not echo an unverified result or a mismatched execution' do
        Legion::Settings.with_overlay(extensions: { llm: { plexus: { observation_tools: ['gauge'] } } }) do
          [[], [receipt.merge(data: receipt[:data].merge(tool_call_id: 'other'))]].each do |timeline|
            result = dispatch { |inference| reply(inference: inference, tools: [call], timeline: timeline) }
            expect(result[:observations]).to be_empty
          end
        end
      end

      it 'refuses even a purportedly successful client call' do
        expect do
          dispatch { |inference| reply(inference: inference, tools: [call.with(source: :client)]) }
        end.to raise_error(Legion::Extensions::Llm::Plexus::DispatchError, /tool call/)
      end
    end

    %i[error content_filter max_tokens tool_use].each do |reason|
      it "rejects a #{reason} stop with otherwise valid text" do
        expect do
          dispatch { |inference| reply(inference: inference, stop: { reason: reason }) }
        end.to raise_error(Legion::Extensions::Llm::Plexus::DispatchError)
      end
    end

    it 'wraps an operational failure without exposing provider details' do
      attempt = -> { dispatch { raise Legion::LLM::ProviderError, 'unshared provider payload' } }
      expect(&attempt).to raise_error(Legion::Extensions::Llm::Plexus::DispatchError) do |error|
        expect(error.cause).to be_a(Legion::LLM::ProviderError)
        expect(error.message).to include('seat=alpha')
        expect(error.message).not_to include('unshared')
      end
    end

    [ArgumentError, NoMethodError, TypeError, NotImplementedError].each do |error|
      it "propagates #{error} unchanged" do
        expect { dispatch { raise error, 'programming error' } }.to raise_error(error, 'programming error')
      end
    end
  end
end
