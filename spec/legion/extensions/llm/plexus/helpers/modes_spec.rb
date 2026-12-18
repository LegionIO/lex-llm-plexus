# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Legion::Extensions::Llm::Plexus::Helpers::Modes do
  let(:seed) { 'How can work be distributed without starving latency-sensitive jobs?' }

  it 'defines instructions for exactly the supported modes' do
    expect(described_class::MODES).to eq(%i[adversarial find_a_solution agreement])
    expect(described_class::MODES).to be_frozen
    expect(Legion::Extensions::Llm::Plexus.default_settings[:modes].keys).to match_array(described_class::MODES)
  end

  %i[adversarial find_a_solution agreement].each do |mode|
    it "renders the configured stance and exact seed for #{mode}" do
      instruction = Legion::Extensions::Llm::Plexus.default_settings[:modes].fetch(mode)
      expect(described_class.baseline_for(mode: mode, seed: seed)).to eq("#{instruction}\n\nShared task:\n#{seed}")
    end
  end

  it 'accepts a string mode and encourages independent assessment' do
    expect(described_class.baseline_for(mode: 'find_a_solution', seed: seed)).to match(/do not just agree|pressure-test/i)
  end

  it 'rejects unknown modes' do
    expect { described_class.baseline_for(mode: :debate, seed: seed) }
      .to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError)
  end

  it 'uses the configured instruction from the extension settings' do
    Legion::Settings.with_overlay(extensions: { llm: { plexus: { modes: { agreement: 'Custom.' } } } }) do
      expect(described_class.baseline_for(mode: :agreement, seed: seed)).to eq("Custom.\n\nShared task:\n#{seed}")
    end
  end

  it 'rejects blank overrides' do
    Legion::Settings.with_overlay(extensions: { llm: { plexus: { modes: { agreement: '  ' } } } }) do
      expect { described_class.baseline_for(mode: :agreement, seed: seed) }
        .to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /instruction/)
    end
  end
end
