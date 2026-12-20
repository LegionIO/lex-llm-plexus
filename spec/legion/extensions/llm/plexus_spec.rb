# frozen_string_literal: true

require 'spec_helper'
require 'open3'

RSpec.describe Legion::Extensions::Llm::Plexus do
  it 'loads in a fresh Ruby process without pre-attaching to the parent LLM load phase' do
    code = <<~RUBY
      require 'legion/extensions/llm/plexus'
      abort 'already attached' if Legion::Extensions::Llm::Plexus.respond_to?(:autobuild)
      puts Legion::Extensions::Llm::Plexus::VERSION
    RUBY
    output, error, status = Open3.capture3(RbConfig.ruby, '-e', code)
    expect(status).to be_success, error
    expect(output.lines.last.strip).to eq(described_class::VERSION)
  end

  it 'has a version string' do
    expect(described_class::VERSION).to be_a(String)
  end

  it 'requires the LLM subsystem' do
    expect(described_class.llm_required?).to be(true)
  end

  it 'uses the framework lifecycle, Data and transport with native MCP discovery' do
    expect(described_class.singleton_class.ancestors).to include(Legion::Extensions::Core)
    expect(described_class.data_required?).to be(true)
    expect(described_class.transport_required?).to be(true)
    expect(described_class.remote_invocable?).to be(true)
    expect(described_class.mcp_tools?).to be(true)
    expect(described_class.mcp_tools_deferred?).to be(false)
  end

  it 'enables synchronous runs by default' do
    expect(described_class.default_settings).to include(enabled: true, task_chains: false, max_turns: 0, deathmatch_turns: 0)
  end
end
