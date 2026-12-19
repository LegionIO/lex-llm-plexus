# frozen_string_literal: true

require 'legion/logging'
Legion::Logging.setup(level: 'fatal', log_stdout: false, log_file: File::NULL, async: false, color: false)
require 'legion/settings'
require 'legion/extensions'
require 'legion/tools'
require 'legion/llm'
require 'legion/events'
require 'legion/ingress'
require 'legion/transport/connection'
require 'support/task_database'
require 'support/offline_inventory'
require 'support/fleet_fixture'
require 'support/task_pipeline/registration'
require 'legion/api'
require 'rack/mock'

# bin/verify_amqp owns the process, its HOME, the broker and the database.
# Exercise the host's real extension loader and pooled Bunny subscriptions.
class PlexusAmqpHost
  EXTENSIONS = %w[lex-llm lex-llm-plexus lex-lex lex-tasker lex-conditioner lex-transformer].freeze

  def initialize(directory:, broker:, enabled:, **)
    raise 'requires a standalone Bunny process' if Legion::Transport::Connection.lite_mode? || Legion::Transport::Connection.session_open?
    raise 'unexpected database connection' if Legion::Data::Connection.sequel

    @enabled = enabled
    @broker = broker
    configure_host!(broker: broker)
    @database = PlexusTaskDatabase.build(directory: directory)
    @api = Rack::MockRequest.new(Legion::API)
    @inventory = PlexusOfflineInventory.new
  end

  def verify!
    Legion::Data::Connection.sequel = @database
    Legion::Transport::Connection.setup
    @inventory.with_inventory(transport_connected: true, broker_entries: true) do
      load_extensions!
      if @enabled
        install_relationships!
        exercise_comparison!
        PlexusFleetFixture.open(provider: :offline, broker: @broker) do |wire|
          exercise_review!
          raise 'unexpected Fleet routes' unless wire.requests.map { |row| row[:model] } == %w[timer-a timer-a timer-a timer-b]
          raise 'missing Fleet signatures' unless wire.requests.all? { |row| row[:signed] }
          raise 'unmatched Fleet replies' unless wire.replies.map { |row| row[:correlation_id] } == wire.requests.map { |row| row[:correlation_id] }
        end
        exercise_submissions!
      end
    end
  ensure
    Legion::Transport::Connection.shutdown
    Legion::Data::Connection.sequel = nil
    @database.disconnect
  end

  private

  def configure_host!(broker:)
    # Consumer threads use process-level test settings, outside the calling
    # thread's overlay. No machine connection options or cluster peers are used.
    cfg = Legion::Settings.loader.settings
    Legion::Settings::DeepMerge.deep_merge!(cfg, PlexusFleetFixture.settings)
    cfg[:role] = { profile: :custom, extensions: EXTENSIONS }
    cfg[:extensions][:llm] ||= {}
    cfg[:extensions][:llm][:plexus] = { enabled: @enabled, workers: 1, deathmatch_turns: 2, task_chains: true }
    cfg[:rbac][:static_assignments] = PlexusOfflineInventory.assignments(broker_entries: true)
    cfg[:llm][:connected] = true
    cfg[:llm][:metering][:spool][:path] = File::NULL
    cfg[:llm][:knowledge_capture][:enabled] = false
    cfg[:llm][:pipeline_async_post_steps] = false
    cfg[:data][:connected] = true
    transport = cfg[:transport]
    transport[:connection].merge!(host: PlexusDisposableBroker::HOST, port: broker.port, user: broker.user, password: broker.password,
                                  vhost: '/', automatically_recover: false, resolved_hosts: [])
    transport[:connection_pool_size] = 1
    transport[:cluster_nodes] = []
    transport[:quorum_queue_policy][:enabled] = false
    transport[:messages][:encrypt] = false
    transport[:task_publication][:spool] = false
    %w[lex llm tasker conditioner transformer].each { |tag| Legion::Runner.runner_logger(tag).log_level('fatal') }
  end

  def load_extensions!
    # Service preloads lex-llm-* before extensions are discovered.
    require 'legion/extensions/llm/plexus'
    raise 'Plexus attached to the parent LLM phase' if Legion::Extensions::Llm::Plexus.respond_to?(:autobuild)

    names = Legion::Extensions.find_extensions.map { |entry| entry[:gem_name] }
    raise 'unexpected extensions in the test profile' unless names.sort == EXTENSIONS.sort

    Legion::Extensions.hook_extensions
    loaded = Legion::Extensions.loaded_extensions
    expected = @enabled ? EXTENSIONS : EXTENSIONS - ['lex-llm-plexus']
    raise 'wrong set of active extensions' unless loaded.sort == expected.sort

    instances = Legion::Extensions.instance_variable_get(:@running_instances)
    consumers = instances.map { |actor| actor.class.name }.grep(/::Plexus::Actor::/).map { |name| name.split('::').last }
    raise 'unexpected subscription count' unless consumers.sort == (@enabled ? %w[Converse Deathmatch Turn] : [])

    verify_catalog!
  end

  def verify_catalog!
    Legion::Tools::Discovery.discover_and_register
    response = @api.get('/api/extensions/tools', 'legion.rbac_principal' => PlexusOfflineInventory.submitter)
    raise 'could not read tool inventory' unless response.status == 200

    tools = Legion::JSON.load(response.body).fetch(:data).fetch(:tools).select { |tool| tool[:extension] == 'lex-llm_plexus' }
    expected_names = @enabled ? %w[converse-compare converse-converse converse-history deathmatch-deathmatch deathmatch-request turn-advance] : []
    names = tools.map { |tool| tool[:name].delete_prefix('legion-llm_plexus-') }
    raise 'unexpected Plexus tool catalog' unless names.sort == expected_names && tools.none? { |tool| tool[:deferred] }
  end

  def post(path:, body:)
    response = @api.post(path, 'CONTENT_TYPE' => 'application/json',
                               'legion.rbac_principal' => PlexusOfflineInventory.submitter,
                               input: Legion::JSON.dump(body))
    raise "#{path} failed with status #{response.status}" unless response.status == 201

    Legion::JSON.load(response.body).fetch(:data)
  end

  def install_relationships!
    # Registration through a single stock message isolates this test from
    # the host's pending-registration batch and uses the real lex-lex actor.
    catalog = PlexusTaskPipeline::Registration.new(plexus: Legion::Extensions::Llm::Plexus)
    catalog.relationships.each { |row| post(path: '/api/relationships', body: row) }
  end

  def exercise_comparison!
    seats = %w[timer sensor].map { |name| { id: name, provider: 'offline', model: 'fixture', instance: name } }
    seats.each { |seat| @inventory.publish(**seat) }
    root = post(path: '/api/tasks', body: {
                  runner_class: 'Legion::Extensions::Llm::Plexus::Runners::Converse', function: 'compare',
                  args: { seed: 'Timer or sensor?', participants: seats, max_turns: 4, scramble_after: 2 }
                })
    raise 'unexpected entry result' unless root[:success] && root.dig(:result, :continue)

    tasks = finished_tasks(root: root, count: 2)
    branches = read_branches(root: root, tasks: tasks)
    raise 'missing fork' unless tasks.where(status: 'task.multiplied').one?
    raise 'unexpected comparison result' unless branches.map { |row| row[:branch] } == %w[control scrambled]
    raise 'misrouted results' unless branches.all? { |row| row[:turns] == 4 && row[:run_id] == root[:result][:run_id] }
    raise 'different shared prefixes' unless branches.first[:transcript].take(2) == branches.last[:transcript].take(2)
    raise 'prefix was rerun' unless @inventory.calls.size == 6 && branches.first[:turn_task_ids].first(2) == branches.last[:turn_task_ids].first(2)
  end

  def exercise_review!
    require 'support/review_scenario'
    start = @inventory.calls.size
    args = PlexusReviewScenario.publish!(inventory: @inventory, fleet: true)
    root = post(path: '/api/tasks', body: {
                  runner_class: 'Legion::Extensions::Llm::Plexus::Runners::Converse', function: 'converse', args: args
                })
    tasks = finished_tasks(root: root, count: 1)
    calls = @inventory.calls.drop(start)
    results = tasks.where(status: 'task.completed').order(:id).select_map(:results).map { |json| Legion::JSON.load(json) }
    branches = read_branches(root: root, tasks: tasks)
    raise 'missing nested review tasks' unless results.length == 8 && calls.size == 10
    raise 'missing reviewer handoffs' unless results.filter_map { |row| row.dig(:review, :depth) } == [2, 1]
    raise 'review changed its route' unless results.filter_map { |row| row[:review] }.map { |review| review[:fleet] } == [false, true]

    peer = calls.last[:messages].last.content
    raise 'missing answer or shared review' unless peer.start_with?('Stop the sprinkler.') && peer.include?('Twelve exceeds ten.')
    raise 'missing nested review in history' unless branches.one? && branches.first[:turns] == 2 &&
                                                    branches.first.dig(:reviews, 0, :reviews, 0, :transcript)&.length == 2
  end

  def exercise_submissions!
    # Exercise the entry subscriptions independently of the API. Publish both
    # roots before waiting so their tasks may interleave.
    messages = Legion::Extensions::Llm::Plexus::Transport::Messages
    first_id = @database[:tasks].max(:id)
    start = @inventory.calls.size
    seats = %w[timer sensor].map { |name| { id: name, provider: 'offline', model: 'fixture', instance: name } }
    dialogue = { seed: 'When should we water?', participants: seats, max_turns: 2 }
    review = { question: 'Is twelve greater than ten?', participants: PlexusReviewScenario.pair(prefix: 'math'), max_turns: 2 }
    messages::ConverseConverse.new(function: 'converse', args: dialogue).publish!
    messages::DeathmatchDeathmatch.new(function: 'deathmatch', args: review).publish!

    roots = @database[:tasks].where(parent_id: nil, status: 'task.completed').where { id > first_id }
    200.times do
      break if roots.count >= 2

      sleep 0.05
    end
    raise 'expected two independently created roots' unless roots.count == 2

    finals = roots.select_map(%i[id results]).map do |id, json|
      children = finished_tasks(root: { task_id: id }, count: 1)
      results = children.where(status: 'task.completed').order(:id).select_map(:results)
      final = Legion::JSON.load(results.last)
      raise 'crossed task histories' unless results.size == 2 && final[:run_id] == Legion::JSON.load(json)[:run_id]

      final
    end
    raise 'incorrect subscription targets' unless finals.map { |row| row[:branch] }.sort == %w[review single]
    raise 'unexpected tool or model work' unless @inventory.calls.size == start + 4
    raise 'missing standalone review' unless finals.any? { |row| row[:outcome] == 'agreement' }
  end

  def finished_tasks(root:, count:)
    tasks = @database[:tasks].where(master_id: root.fetch(:task_id))
    300.times do
      return tasks if tasks.where(status: 'task.skipped').count == count
      raise 'a task failed' if tasks.where(status: %w[task.failed task.exception]).any?

      sleep 0.05
    end
    raise 'timed out waiting for terminal tasks'
  end

  def read_branches(root:, tasks:)
    branches = tasks.where(status: 'task.completed').select_map(%i[id results]).filter_map do |id, json|
      next if Legion::JSON.load(json)[:continue]

      query = post(path: '/api/tasks', body: {
                     runner_class: 'Legion::Extensions::Llm::Plexus::Runners::Converse', function: 'history',
                     args: { run_id: root[:result][:run_id], terminal_id: id }
                   })
      query.fetch(:result).fetch(:branch)
    end
    branches.sort_by { |row| row[:branch] }
  end
end
