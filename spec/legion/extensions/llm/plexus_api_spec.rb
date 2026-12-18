# frozen_string_literal: true

require 'spec_helper'
require 'support/offline_inventory'
require 'support/task_pipeline'
require 'legion/api'
require 'rack/mock'

RSpec.describe Legion::Extensions::Llm::Plexus do
  let(:inventory) { PlexusOfflineInventory.new }
  let(:api) { Rack::MockRequest.new(Legion::API) }
  let(:seats) do
    %w[timer sensor].map { |name| { id: name, provider: 'offline', model: 'fixture', instance: name } }
  end

  def submit(path:, body:)
    response = api.post(path, 'CONTENT_TYPE' => 'application/json',
                              'legion.rbac_principal' => PlexusOfflineInventory.submitter,
                              input: Legion::JSON.dump(body))
    expect(response.status).to eq(201)
    Legion::JSON.load(response.body).fetch(:data)
  end

  it 'registers four real relationships and submits one root task using standard JSON payloads' do
    inventory.with_inventory do
      seats.each { |seat| inventory.publish(**seat) }
      PlexusTaskPipeline.open(install: false) do |host|
        rows = host.catalog.relationships
        expect(rows.size).to eq(4)
        rows.each do |row|
          created = submit(path: '/api/relationships', body: row)
          expect(created).to include(row)
        end
        task = submit(path: '/api/tasks', body: {
                        runner_class: 'Legion::Extensions::Llm::Plexus::Runners::Converse',
                        function: 'compare', args: { seed: 'Timer or sensor?', participants: seats, max_turns: 4, scramble_after: 2 }
                      })
        expect(task).to include(success: true, status: 'task.completed', result: include(continue: true, turns: 0))
        tasks = Legion::Data::Model::Task.where(master_id: task.fetch(:task_id))
        expect(tasks.where(status: 'task.multiplied').count).to eq(1)
        final = tasks.where(status: 'task.completed').select_map(:results).map { |json| Legion::JSON.load(json) }.reject { |result| result[:continue] }
        expect(final.map { |result| result[:branch] }).to contain_exactly('control', 'scrambled')
        expect(final.map { |result| result[:run_id] }.uniq).to eq([task[:result][:run_id]])
        expect(inventory.calls.size).to eq(6)
      end
    end
  end
end
