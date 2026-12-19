# frozen_string_literal: true

require 'spec_helper'
require 'support/offline_inventory'
require 'support/task_pipeline'
require 'support/fleet_fixture'
require 'support/review_scenario'

RSpec.describe Legion::Extensions::Llm::Plexus::Runners::Deathmatch do
  let(:inventory) { PlexusOfflineInventory.new }
  let(:seats) { %w[timer sensor].map { |model| { id: model, provider: :offline, model: model } } }
  let(:question) { 'The timer is at twelve minutes. Has it exceeded the ten-minute limit?' }
  let(:args) { { question: question, participants: seats, max_turns: 2 } }
  let(:converse) { Legion::Extensions::Llm::Plexus::Runners::Converse }

  around do |example|
    inventory.with_inventory { example.run }
  end

  def publish(*tiers)
    seats.each do |seat|
      tiers.each do |tier|
        inventory.publish(**seat, instance: "#{tier}-#{seat[:model]}", tier: tier) do |model:, **|
          Legion::Extensions::Llm::Canonical::Response.build(model: model, text: "Decision: yes\nEvidence: Twelve exceeds ten.", stop_reason: :end_turn)
        end
      end
    end
  end

  def review(pipeline:, **options)
    pipeline.run(runner: :deathmatch, function: :deathmatch, args: args.merge(options))
  end

  it 'defines the default and gives agents a reason to choose each route at every public entry' do
    [[described_class, :request], [described_class, :deathmatch], [converse, :converse], [converse, :compare]].each do |runner, method|
      definition = runner.definition_for(method)
      expect(runner.method(method).parameters).to include(%i[key fleet])
      expect(definition[:desc]).to match(/direct/i)
      expect(definition[:desc]).to include('fleet=true')
      expect(definition.dig(:inputs, :required)).not_to include('fleet')
      flag = definition.dig(:inputs, :properties, :fleet)
      expect(flag).to include(type: 'boolean', default: false)
      expect(flag[:description]).to include('waiting', 'directly', 'queue', 'shared Fleet workers', 'unavailable')
    end
    publish(:local)
    result = described_class.request(question: question)
    expect(result).to include(success: true, outcome: :agreement, question: question, fleet: false)
    expect(result[:dispatches].map { |turn| turn[:route][:model] }.uniq).to contain_exactly('timer', 'sensor')
  end

  it 'rejects non-booleans instead of treating a string such as "false" as a Fleet request' do
    [nil, 'false', 'true', 1, {}].each do |value|
      expect { described_class.request(question: question, fleet: value) }.to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /fleet/)
      expect { described_class.deathmatch(**args, fleet: value) }.to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /fleet/)
      expect { converse.converse(seed: question, participants: seats, fleet: value) }.to raise_error(Legion::Extensions::Llm::Plexus::InvalidSessionError, /fleet/)
    end
    expect(inventory.calls).to be_empty
  end

  it 'honors both choices when the same seats have direct and Fleet offerings' do
    publish(:local, :fleet)
    PlexusTaskPipeline.open do |pipeline|
      PlexusFleetFixture.open(provider: :offline) do |wire|
        direct = review(pipeline: pipeline)
        expect(direct[:branches]).to contain_exactly(include(fleet: false, outcome: 'agreement'))
        expect(inventory.calls.map { |row| row[:instance] }).to eq(%w[local-timer local-sensor])
        expect(wire.requests).to be_empty

        queued = review(pipeline: pipeline, fleet: true)
        expect(queued[:root][:result]).to include(fleet: true)
        expect(queued[:branches]).to contain_exactly(include(fleet: true, outcome: 'agreement'))
        expect(inventory.calls.last(2).map { |row| row[:instance] }).to eq(%w[fleet-timer fleet-sensor])
        expect(wire.requests.map { |row| row[:provider_instance] }).to eq(%w[fleet-timer fleet-sensor])
        expect(wire.requests).to all(include(signed: true, protocol_version: 3, operation: 'chat', execution_contract: 'exact_offering_v1'))
        expect(wire.replies.map { |reply| reply[:correlation_id] }).to eq(wire.requests.map { |request| request[:correlation_id] })
        expect(Legion::LLM::Fleet::ReplyDispatcher.pending_count).to be_zero
      end
    end
  end

  it 'never treats an unavailable Fleet as permission to dispatch directly' do
    publish(:fleet, :direct)
    PlexusTaskPipeline.open do |pipeline|
      report = Legion::Settings.with_overlay(llm: { fleet: { dispatch: { enabled: false } } }) { review(pipeline: pipeline, fleet: true) }
      expect(report[:branches]).to contain_exactly(include(success: false, fleet: true, turns: 0))
      expect(inventory.calls).to be_empty
    end
  end

  it 'honors the host router switch independently of transport availability' do
    publish(:fleet)
    PlexusTaskPipeline.open do |pipeline|
      PlexusFleetFixture.open(provider: :offline) do |wire|
        report = Legion::Settings.with_overlay(llm: { router: { fleet_dispatch_enabled: false } }) do
          review(pipeline: pipeline, fleet: true)
        end
        expect(report[:branches]).to contain_exactly(include(success: false, fleet: true, turns: 0))
        expect(wire.requests).to be_empty
        expect(inventory.calls).to be_empty
      end
    end
  end

  it 'leaves a failed worker response failed without trying a direct endpoint' do
    publish(:direct, :fleet)
    PlexusTaskPipeline.open do |pipeline|
      PlexusFleetFixture.open(provider: :different) do |wire|
        report = review(pipeline: pipeline, fleet: true)
        expect(report[:branches]).to contain_exactly(include(success: false, fleet: true, turns: 0))
        expect(wire.requests).to contain_exactly(include(signed: true))
        expect(wire.replies).to contain_exactly(include(type: 'llm.fleet.error'))
        expect(inventory.calls).to be_empty
        expect(Legion::LLM::Fleet::ReplyDispatcher.pending_count).to be_zero
      end
    end
  end

  it 'fails closed for an unavailable route or an incompatible instance pin' do
    publish(:fleet)
    PlexusTaskPipeline.open do |pipeline|
      PlexusFleetFixture.open(provider: :offline) do |wire|
        direct = review(pipeline: pipeline, fleet: false)
        expect(direct[:branches]).to contain_exactly(include(success: false, fleet: false, turns: 0))
        unavailable = seats.map { |seat| seat.merge(instance: 'other') }
        pinned = review(pipeline: pipeline, participants: unavailable, fleet: true)
        expect(pinned[:branches]).to contain_exactly(include(success: false, fleet: true, turns: 0))
        expect(wire.requests).to be_empty
        expect(inventory.calls).to be_empty
      end
    end
  end

  it 'keeps the route on the prefix and both native comparison branches' do
    publish(:direct, :fleet)
    PlexusTaskPipeline.open do |pipeline|
      PlexusFleetFixture.open(provider: :offline) do |wire|
        params = { seed: question, participants: seats, max_turns: 4, scramble_after: 2, fleet: true }
        report = pipeline.run(runner: :converse, function: :compare, args: params)
        expect(report[:branches].map { |row| row[:branch] }).to contain_exactly('control', 'scrambled')
        report[:branches].each do |branch|
          expect(branch).to include(fleet: true, success: true, turns: 4)
          routes = branch[:dispatches].map { |item| item[:route] }
          expect(routes).to all(include(tier: 'fleet', dispatch_path: 'fleet'))
          expect(Legion::JSON.dump(branch)).not_to match(/signed_token|idempotency_key|route_attempts/)
        end
        expect(wire.requests.size).to eq(6)
      end
    end
  end

  it 'explains the route in each provider-visible tool and resumes every caller on its own route' do
    payload = PlexusReviewScenario.publish!(inventory: inventory, fleet: true)
    Legion::Settings.with_overlay(extensions: { llm: { plexus: { deathmatch_turns: 2 } } }) do
      PlexusTaskPipeline.open do |pipeline|
        PlexusFleetFixture.open(provider: :offline) do |wire|
          report = pipeline.run(runner: :converse, function: :converse, args: payload)
          expect(report[:branches]).to contain_exactly(include(success: true, fleet: false, reviews: [include(fleet: true, outcome: 'agreement')]))
          expect(wire.requests.map { |row| row[:model] }).to eq(%w[timer-a timer-a timer-a timer-b])
          expect(inventory.calls.size).to eq(10)
          definition = described_class.definition_for(:request)
          inventory.calls.values_at(0, 2).each do |entry|
            tool = entry[:tools].fetch(Legion::Extensions::Llm::Plexus::Helpers::Review::TOOL_NAME.to_sym)
            expect(tool.description).to eq(definition[:desc])
            expect(tool.description).to include('End your turn', 'evidence')
            expect(tool.parameters).to eq(definition[:inputs])
            expect(tool.parameters).to include(required: ['question'], additionalProperties: false)
            expect(tool.parameters[:properties].keys).to contain_exactly(:question, :fleet)
            expect(tool.parameters.dig(:properties, :question, :description)).to include('cannot see the parent conversation')
          end
          acknowledgments = inventory.calls.values_at(1, 3).map { |call| Legion::JSON.load(call[:messages].last.content) }
          expect(acknowledgments).to match([include(status: 'requested', fleet: true), include(status: 'requested', fleet: false)])
          turns = report[:tasks].select { |task| task[:status] == 'task.completed' }.drop(1)
          expect(turns.map { |task| task.dig(:function_args, :plexus, :fleet) }).to eq([false, true, false, false, true, true, false, false])
          expect(inventory.calls.last[:messages].last.content).to include('Stop the sprinkler.', 'The cutoff applies.', 'Twelve exceeds ten.')
        end
      end
    end
  end
end
