# frozen_string_literal: true

require 'spec_helper'
require 'legion/extensions/llm/plexus/errors'

RSpec.describe Legion::Extensions::Llm::Plexus::Error do
  it 'is a StandardError' do
    expect(described_class.new).to be_a(StandardError)
  end

  describe Legion::Extensions::Llm::Plexus::DispatchError do
    it 'descends from Plexus::Error' do
      expect(described_class.new).to be_a(Legion::Extensions::Llm::Plexus::Error)
    end
  end

  describe Legion::Extensions::Llm::Plexus::InvalidSessionError do
    it 'descends from Plexus::Error' do
      expect(described_class.new).to be_a(Legion::Extensions::Llm::Plexus::Error)
    end
  end
end
