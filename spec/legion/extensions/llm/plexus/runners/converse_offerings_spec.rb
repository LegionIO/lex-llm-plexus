# frozen_string_literal: true

require 'spec_helper'
require 'support/offline_inventory'
require 'support/task_pipeline'
require 'support/fleet_fixture'

RSpec.describe Legion::Extensions::Llm::Plexus::Runners::Converse do
  let(:inventory) { PlexusOfflineInventory.new }
  let(:seed) { 'Choose the safest timer.' }
  let(:lane) { 'local:fixture:secondary:inference:timer:1' }
  let(:seats) { ['sensor:2', lane] }
  let(:args) { { seed: seed, participants: seats, max_turns: 2 } }
  let(:review) { Legion::Extensions::Llm::Plexus::Runners::Deathmatch }
  let(:error) { Legion::Extensions::Llm::Plexus::InvalidSessionError }

  around do |example|
    inventory.with_inventory { example.run }
  end

  def publish_pair
    inventory.publish(provider: :fixture, instance: 'primary', model: 'sensor:2')
    inventory.publish(provider: :fixture, instance: 'secondary', model: 'timer:1')
    inventory.publish(provider: :other, instance: 'backup', model: 'timer:1', tier: :direct)
  end

  def direct(&)
    Legion::Settings.with_overlay(extensions: { llm: { plexus: { task_chains: false } } }, &)
  end

  it 'uses exact names for either seat and preserves a copied lane across the swap' do
    publish_pair
    result = direct { described_class.compare(**args, max_turns: 4, scramble_after: 2) }
    expect(result).to include(success: true, shared_turns: 2)
    expect(result[:control][:participants]).to eq(%i[l1 l2])
    expect(inventory.calls.map { |call| call[:instance] }).to eq(%w[primary secondary primary secondary secondary primary])
    expect(result[:scrambled][:dispatches].map { |d| d[:seat] }).to eq(%i[l1 l2 l2 l1])
    expect(result[:scrambled][:dispatches][2][:route][:offering_id]).to eq(lane)
  end

  it 'allows repeated model names and uses the highest eligible tier for an unpinned instance' do
    publish_pair
    allow(Legion::LLM::Router).to receive(:tier_priority).and_return(%i[direct local])
    result = direct { described_class.converse(**args, participants: ['timer:1', { id: 'other', model: 'timer:1' }]) }
    expect(result[:participants]).to eq(%i[l1 other])
    expect(inventory.calls.map { |call| call[:instance] }).to eq(%w[backup backup])
  end

  it 'persists exact routes and model-only pins across Tasker turns' do
    publish_pair
    report = PlexusTaskPipeline.open do |host|
      host.run(runner: :converse, function: :converse, args: args.merge(max_turns: 4))
    end
    expect(report[:branches]).to contain_exactly(include(success: true, turns: 4))
    expect(inventory.calls.map { |call| call[:instance] }).to eq(%w[primary secondary primary secondary])
    expect(report[:branches].first[:dispatches][3]).to include(seat: 'l2', route: include(offering_id: lane))
  end

  it 'accepts exact lane objects and model names in a deathmatch' do
    publish_pair
    result = direct do
      review.deathmatch(question: seed, participants: [{ id: 'reader', lane_id: lane }, 'sensor:2'], max_turns: 2)
    end
    expect(result).to include(success: true, participants: %i[reader l2])
    expect(inventory.calls.map { |call| call[:instance] }).to eq(%w[secondary primary])
  end

  it 'does not substitute a different model or instance when an exact pin is unavailable' do
    publish_pair
    ['absent', 'local:fixture:missing:inference:timer:1', 'direct:fixture:secondary:inference:timer:1'].each do |target|
      result = direct { described_class.converse(**args, participants: [target, 'sensor:2']) }
      expect(result).to include(success: false, turns: 0, error: include(code: :dispatch_failed, message: /legion_list_llm_offerings/))
    end
    expect(inventory.calls).to be_empty
  end

  it 'rejects malformed, non-chat and conflicting lanes before dispatch' do
    [{ lane_id: 'bogus' }, 'local:fixture:secondary:embedding:timer:1', { lane_id: lane, model: 'timer:1' },
     { lane_id: lane, instance: 'primary' }, { lane_id: lane, provider: 'other' }, { lane_id: lane, 'lane_id' => lane },
     { id: 'l1', model: 'timer:1' }, 'local::secondary:inference:timer', { lane_id: nil }, { model: ' ' }].each do |seat|
      expect { described_class.converse(**args, participants: ['sensor:2', seat]) }.to raise_error(error)
    end
    expect(inventory.calls).to be_empty
  end

  it 'keeps Fleet and direct pins isolated' do
    publish_pair
    fleet_lane = 'fleet:fixture:remote:inference:timer:1'
    inventory.publish(provider: :fixture, instance: 'remote', model: 'timer:1', tier: :fleet)
    [true, false].each do |fleet|
      wrong = fleet ? lane : fleet_lane
      result = direct { described_class.converse(**args, participants: [wrong, 'timer:1'], fleet: fleet) }
      expect(result).to include(success: false, turns: 0, error: include(message: /fleet/i))
    end
    expect(inventory.calls).to be_empty
    PlexusTaskPipeline.open do |host|
      PlexusFleetFixture.open(provider: :fixture) do |wire|
        result = host.run(runner: :converse, function: :converse, args: args.merge(participants: [fleet_lane, 'timer:1'], fleet: true))
        expect(result[:branches]).to contain_exactly(include(success: true, turns: 2))
        expect(wire.requests.map { |payload| payload[:offering_id] }).to eq([fleet_lane, fleet_lane])
      end
    end
  end
end
