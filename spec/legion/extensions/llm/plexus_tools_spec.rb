# frozen_string_literal: true

require 'spec_helper'
require 'support/offline_inventory'
require 'support/task_pipeline'
require 'legion/extensions'
require 'legion/tools'
require 'legion/llm/inference/executor'

RSpec.describe Legion::Extensions::Llm::Plexus do
  let(:inventory) { PlexusOfflineInventory.new }
  let(:seats) { %w[timer sensor].map { |id| { id: id, provider: 'fixture', instance: id, model: id } } }
  let(:question) { 'Has the timer expired?' }
  let(:seed) { 'Should we stop watering?' }
  let(:review_tool) { 'legion-llm_plexus-deathmatch-request' }
  let(:tool_names) do
    %w[converse-converse converse-compare converse-history deathmatch-deathmatch deathmatch-request turn-advance]
      .map { |suffix| "legion-llm_plexus-#{suffix}" }
  end

  around do |example|
    inventory.with_inventory do
      Legion::Settings.with_overlay(extensions: { llm: { plexus: { task_chains: false, deathmatch_turns: 2 } } }) do
        described_class.build_runners
        Legion::Extensions.register_extension_handle('lex-llm-plexus', state: :running)
        Legion::Tools::Discovery.discover_and_register
        example.run
      end
    end
  ensure
    Legion::Tools::Registry.unregister_extension('lex-llm-plexus')
    tool_names.each { |name| Legion::Settings::Extensions.unregister_tool(name) }
    Legion::Extensions.extension_handle_registry.delete('lex-llm-plexus')
  end

  def answer(model:, text: '', tool: nil, arguments: {})
    call = Legion::Extensions::Llm::Canonical::ToolCall.build(name: tool, arguments: arguments) if tool
    Legion::Extensions::Llm::Canonical::Response.build(
      model: model, text: text, stop_reason: call ? :tool_use : :end_turn, tool_calls: [call].compact,
      usage: Legion::Extensions::Llm::Canonical::Usage.build(input_tokens: 3, output_tokens: 2)
    )
  end

  def publish_seats(delegate: review_tool)
    seats.each do |seat|
      inventory.publish(**seat, tools: true) do |model:, messages:, **|
        if messages.first.content.include?(question)
          answer(model: model, text: "Decision: yes\nEvidence: #{model} observed rain.")
        elsif messages.last.role == :tool || messages.last.content.include?('Shared review result')
          answer(model: model, text: 'Stop watering.')
        elsif messages.last.content == seed
          arguments = { question: question }
          unless delegate == review_tool
            arguments[:participants] = seats
            arguments[:max_turns] = 2
          end
          answer(model: model, tool: delegate, arguments: arguments)
        else
          answer(model: model, text: 'Agreed.')
        end
      end
    end
  end

  def chat(tool:, arguments:)
    received = []
    inventory.publish(provider: :fixture, instance: 'chat', model: 'chat', tools: true) do |model:, messages:, **|
      if messages.first.content.include?(question)
        answer(model: model, text: "Decision: yes\nEvidence: chat observed rain.")
      elsif messages.last.role == :tool
        received << Legion::JSON.load(messages.last.content)
        answer(model: model, text: 'Read the review.')
      else
        answer(model: model, tool: tool, arguments: arguments)
      end
    end
    request = Legion::LLM::Inference::Request.build(
      messages: [{ role: :user, content: 'Check the weather.' }],
      routing:  { provider: :fixture, model: 'chat', instance: 'chat' },
      caller:   { requested_by: { type: :worker, identity: 'offline-submitter', roles: ['fixture_inference'] } }
    )
    response = Legion::LLM::Inference::Executor.new(request).call
    expect(response.message[:content]).to eq('Read the review.')
    expect(response.tools).to contain_exactly(have_attributes(name: tool, source: :registry, status: :success))
    names = inventory.calls.first[:tools].keys.map(&:to_s)
    expect(names.grep(/plexus/)).to match_array(tool_names)
    expect(received).to contain_exactly(include(success: true))
    received.first
  end

  it 'publishes all six runner definitions once in both inventories' do
    expect(Legion::Extensions.loaded_extension_modules).to include(described_class)
    expect(Legion::Extensions.extension_handle('lex-llm-plexus').tools).to match_array(tool_names)
    entries = Legion::Tools::Registry.for_extension('lex-llm-plexus')
    expect(entries.map(&:tool_name)).to match_array(tool_names)
    entries.each do |entry|
      expect(entry.deferred?).to be(false)
      expect(entry.input_schema[:required]).not_to be_empty
      expect(entry.input_schema[:properties]).to include(*entry.input_schema[:required].map(&:to_sym))
    end
    listed = Legion::LLM::Tools::Special.dispatch('legion_list_all_tools', extension: 'plexus')
    catalog = Legion::JSON.load(listed.fetch(:result))
    expect(catalog[:total]).to eq(6)
    expect(catalog[:extensions].values.flat_map(&:values).flatten.map { |tool| tool[:name] }).to match_array(tool_names)
  end

  %w[converse compare].each do |operation|
    it "allows an ordinary chat to call #{operation} and share a nested review without a reviewer list" do
      publish_seats
      args = { seed: seed, participants: seats, max_turns: 2 }
      args[:scramble_after] = 1 if operation == 'compare'
      result = chat(tool: "legion-llm_plexus-converse-#{operation}", arguments: args)
      branches = operation == 'compare' ? result.values_at(:control, :scrambled) : [result]
      expect(branches.map { |branch| branch.fetch(:reviews).first.fetch(:session_id) }.uniq.size).to eq(1)
      branches.each do |branch|
        expect(branch[:reviews]).to contain_exactly(include(question: question, outcome: 'agreement', turns: 2))
        evidence = Legion::JSON.load(branch[:transcript].first[:observations].first[:text])
        expect(evidence[:transcript].length).to eq(2)
        expect(evidence[:positions]).to all(include(decision: 'yes'))
      end
      peer = inventory.calls[-2][:messages].last
      expect(peer.role).to eq(:user)
      expect(peer.content).to include('Stop watering.', 'observed rain.', question)
      expect(result[:usage]).to include(input_tokens: operation == 'compare' ? 15 : 12)
    end
  end

  it 'returns the completed comparison to a chat even when broker submissions use Tasker' do
    publish_seats
    result = Legion::Settings.with_overlay(extensions: { llm: { plexus: { task_chains: true } } }) do
      chat(tool: 'legion-llm_plexus-converse-compare', arguments: { seed: seed, participants: seats, max_turns: 2, scramble_after: 1 })
    end
    expect(result).not_to have_key(:next_turn)
    expect(result.values_at(:control, :scrambled)).to all(include(turns: 2, reviews: [include(outcome: 'agreement')]))
  end

  it 'shares explicit deathmatches inside a conversation and records each reviewer once' do
    name = 'legion-llm_plexus-deathmatch-deathmatch'
    publish_seats(delegate: name)
    result = chat(tool: 'legion-llm_plexus-converse-converse', arguments: { seed: seed, participants: seats, max_turns: 2 })
    expect(result[:reviews]).to contain_exactly(include(question: question, turns: 2, outcome: 'agreement'))
    expect(result[:transcript].first[:observations]).to contain_exactly(include(name: name))
    expect(inventory.calls[-2][:messages].last.content).to include('timer observed rain', 'sensor observed rain')
    expect(result[:usage]).to include(input_tokens: 12)
  end

  %w[request deathmatch].each do |function|
    it "records the full #{function} review on the Tasker branch" do
      name = "legion-llm_plexus-deathmatch-#{function}"
      publish_seats(delegate: name)
      args = { seed: seed, participants: seats, max_turns: 2 }
      result = Legion::Settings.with_overlay(extensions: { llm: { plexus: { task_chains: true } } }) do
        PlexusTaskPipeline.open { |host| host.run(runner: :converse, function: :converse, args: args) }
      end
      branch = result[:branches].fetch(0)
      expect(branch[:reviews]).to contain_exactly(include(question: question, outcome: 'agreement', turns: 2))
      expect(branch[:transcript].first[:observations]).to contain_exactly(include(name: name))
      expect(branch[:usage]).to include(input_tokens: 15)
      expect(inventory.calls.last[:messages].last.content).to include('observed rain.')
    end
  end

  it 'handles a single eligible route as two separate seats and keeps Fleet requests on Fleet' do
    inventory.publish(**seats.first) { |model:, **| answer(model: model, text: "Decision: yes\nEvidence: the timer sounded.") }
    runner = Legion::Extensions::Llm::Plexus::Runners::Deathmatch
    result = runner.request(question: question)
    expect(result[:participants].uniq.length).to eq(2)
    expect(result[:dispatches].map { |turn| turn[:route][:model] }).to eq(%w[timer timer])
    expect(result[:request_ids].uniq.length).to eq(2)
    expect { runner.request(question: question, fleet: true) }.to raise_error(Legion::Extensions::Llm::Plexus::DispatchError, /no eligible/)
    expect(inventory.calls.length).to eq(2)
  end

  it 'accepts an explicit JSON null as unlimited and rejects the former string sentinel before dispatch' do
    seats.each do |seat|
      inventory.publish(**seat) do |model:, **|
        raise 'unexpected extra turn' if inventory.calls.length > 2

        answer(model: model, text: "Decision: yes\nEvidence: The timer expired.\n[[DONE]]")
      end
    end
    name = 'legion-llm_plexus-converse-converse'
    entry = Legion::Tools::Registry.for_extension('lex-llm-plexus').find { |tool| tool.tool_name == name }
    adapter = Legion::MCP::ToolAdapter.from_legion_tool(entry)
    server = MCP::Server.new(name: 'legion', version: Legion::MCP::VERSION, tools: [adapter])
    invoke = lambda do |count|
      params = { name: name, arguments: { seed: seed, participants: seats, max_turns: count } }
      request = { jsonrpc: '2.0', id: 'turns', method: 'tools/call', params: params }
      Legion::JSON.load(server.handle_json(Legion::JSON.dump(request))).fetch(:result)
    end

    expect(invoke.call('until_done')[:isError]).to be(true)
    expect(inventory.calls).to be_empty
    body = invoke.call(nil)
    expect(body[:isError]).to be(false)
    expect(Legion::JSON.load(body.fetch(:content).first.fetch(:text))).to include(success: true, completion: 'all_done', turns: 2)
  end

  it 'reports a rejected nested comparison as an MCP error even inside another comparison task' do
    name = 'legion-llm_plexus-converse-compare'
    entry = Legion::Tools::Registry.for_extension('lex-llm-plexus').find { |tool| tool.tool_name == name }
    adapter = Legion::MCP::ToolAdapter.from_legion_tool(entry)
    server = MCP::Server.new(name: 'legion', version: Legion::MCP::VERSION, tools: [adapter])
    params = { name: name, arguments: { seed: seed, participants: seats, max_turns: 2, scramble_after: 2 } }
    request = { jsonrpc: '2.0', id: 'nested-compare', method: 'tools/call', params: params }
    context = { runner_class: Legion::Extensions::Llm::Plexus::Runners::Converse.name, function: 'compare' }
    result = Legion::Context.with_task_context(context) do
      Legion::JSON.load(server.handle_json(Legion::JSON.dump(request))).fetch(:result)
    end
    expect(result[:isError]).to be(true)
    expect(result.fetch(:content).first.fetch(:text)).to include('scramble_after')
    expect(inventory.calls).to be_empty
  end

  it 'keeps server tool calls synchronous with Tasker enabled' do
    publish_seats
    tools = Legion::Tools::Registry.for_extension('lex-llm-plexus').map { |tool| Legion::MCP::ToolAdapter.from_legion_tool(tool) }
    server = MCP::Server.new(name: 'legion', version: Legion::MCP::VERSION, tools: tools)
    request = {
      jsonrpc: '2.0', id: 'compare', method: 'tools/call',
      params: { name: 'legion-llm_plexus-converse-compare', arguments: { seed: seed, participants: seats, max_turns: 2, scramble_after: 1 } }
    }
    wire = Legion::Settings.with_overlay(extensions: { llm: { plexus: { task_chains: true } } }) do
      server.handle_json(Legion::JSON.dump(request))
    end
    body = Legion::JSON.load(wire).fetch(:result)
    expect(body[:isError]).to be(false)
    result = Legion::JSON.load(body.fetch(:content).first.fetch(:text))
    expect(result).to include(success: true, shared_turns: 1)
    expect(result.values_at(:control, :scrambled)).to all(include(turns: 2, reviews: [include(outcome: 'agreement')]))
  end

  it 'answers a standalone review request with the router-selected pair' do
    publish_seats
    result = chat(tool: review_tool, arguments: { question: question })
    expect(result).to include(question: question, turns: 2, outcome: 'agreement')
    expect(result[:dispatches].map { |dispatch| dispatch[:route][:instance] }.uniq.size).to eq(2)
    expect(result[:transcript].length).to eq(2)
  end

  it 'keeps the exact routes on a standalone A2A deathmatch' do
    publish_seats
    result = chat(tool: 'legion-llm_plexus-deathmatch-deathmatch', arguments: { question: question, participants: seats, max_turns: 2 })
    expect(result[:dispatches].map { |dispatch| dispatch[:route][:instance] }).to eq(%w[timer sensor])
    expect(result[:positions].map { |position| position[:decision] }).to eq(%w[yes yes])
    expect(result[:transcript].map { |turn| turn[:producer] }).to eq(%w[timer sensor])
  end
end
