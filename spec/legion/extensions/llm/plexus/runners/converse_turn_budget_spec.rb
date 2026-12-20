# frozen_string_literal: true

require 'spec_helper'
require 'support/offline_inventory'
require 'support/task_pipeline'

RSpec.describe Legion::Extensions::Llm::Plexus::Runners::Converse do
  let(:inventory) { PlexusOfflineInventory.new }
  let(:converse) { described_class }
  let(:review) { Legion::Extensions::Llm::Plexus::Runners::Deathmatch }
  let(:seats) { %w[timer sensor].map { |id| { id: id, instance: id, provider: :offline, model: 'fixture' } } }
  let(:seed) { 'Should the timer stop now?' }
  let(:closed) { "Decision: yes\nEvidence: The timer expired.\n[[DONE]]" }

  around do |example|
    inventory.with_inventory { example.run }
  end

  def publish(*replies)
    seats.each do |seat|
      inventory.publish(**seat) do |model:, **|
        text = replies.fetch(inventory.calls.length - 1)
        Legion::Extensions::Llm::Canonical::Response.build(model: model, text: text, stop_reason: :end_turn)
      end
    end
  end

  def direct(**settings, &)
    Legion::Settings.with_overlay(extensions: { llm: { plexus: settings.merge(task_chains: false) } }, &)
  end

  it 'advertises an optional nonnegative integer on all three tools' do
    [[converse, :converse], [converse, :compare], [review, :deathmatch]].each do |runner, function|
      inputs = runner.definition_for(function).fetch(:inputs)
      expect(inputs[:required]).not_to include('max_turns')
      field = inputs.dig(:properties, :max_turns)
      expect(field).to include(type: %w[integer null], minimum: 0)
      expect(field).not_to have_key(:oneOf)
      expect(field[:description]).to include('0', 'no turn limit')
    end
  end

  [nil, 0].each do |unlimited|
    it "overrides finite conversation settings with #{unlimited.inspect} and clears votes on an objection" do
      publish(closed, 'There is another reading.', closed, closed)
      result = direct(max_turns: 2) { converse.converse(seed: seed, participants: seats, max_turns: unlimited) }
      expect(result).to include(success: true, completion: :all_done, turns: 4)
      expect(result[:answer]).not_to include('[[DONE]]')
      expect(inventory.calls.length).to eq(4)
    end

    it "overrides a finite review setting with #{unlimited.inspect} and scores the final votes" do
      publish('First check the sensor.', closed, closed)
      result = direct(deathmatch_turns: 2) { review.deathmatch(question: seed, participants: seats, max_turns: unlimited) }
      expect(result).to include(success: true, completion: :all_done, turns: 3, outcome: :agreement)
      expect(result[:positions].map { |p| p[:decision] }).to eq(%i[yes yes])
    end
  end

  it 'lets an omitted count close by vote with the shipped defaults' do
    publish(closed, closed)
    result = direct(**Legion::Extensions::Llm::Plexus.default_settings) { converse.converse(seed: seed, participants: seats) }
    expect(result).to include(success: true, turns: 2, completion: :all_done)
  end

  it 'keeps a positive count even when both participants close early' do
    publish(closed, closed, 'Final response')
    result = direct { converse.converse(seed: seed, participants: seats, max_turns: 3) }
    expect(result).to include(success: true, turns: 3, answer: 'Final response')
    expect(result).not_to have_key(:completion)
  end

  it 'starts fresh closing votes in each synchronous branch after the shared opening' do
    publish(*Array.new(6, closed))
    result = direct { converse.compare(seed: seed, participants: seats, scramble_after: 2, max_turns: 0) }
    expect(result).to include(success: true, shared_turns: 2)
    expect(result.values_at(:control, :scrambled)).to all(include(completion: :all_done, turns: 4))
    expect(inventory.calls.size).to eq(6)
  end

  it 'restores votes from the correct Tasker branch without counting the shared prefix' do
    publish(*Array.new(6, closed))
    report = PlexusTaskPipeline.open do |pipeline|
      pipeline.run(runner: :converse, function: :compare,
                   args: { seed: seed, participants: seats, max_turns: 0, scramble_after: 2 })
    end
    expect(report[:branches].map { |branch| branch[:branch] }).to contain_exactly('control', 'scrambled')
    expect(report[:branches]).to all(include(completion: 'all_done', turns: 4, success: true))
    expect(inventory.calls.size).to eq(6)
  end

  it 'lets a persisted review end by vote when nil overrides a finite default' do
    publish(closed, closed)
    report = PlexusTaskPipeline.open do |pipeline|
      pipeline.run(runner: :deathmatch, function: :deathmatch,
                   args: { question: seed, participants: seats, max_turns: nil })
    end
    expect(report[:branches]).to contain_exactly(include(turns: 2, completion: 'all_done', outcome: 'agreement'))
    expect(inventory.calls.size).to eq(2)
  end
end
