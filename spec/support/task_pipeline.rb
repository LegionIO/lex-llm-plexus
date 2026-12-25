# frozen_string_literal: true

require 'legion/events'
require 'legion/extensions'
require 'legion/ingress'
require 'legion/rbac'
require 'legion/data'
require 'legion/transport/connection'
require 'legion/extensions/llm/plexus'
require 'legion/extensions/tasker'
require 'legion/extensions/conditioner'
require 'legion/extensions/transformer'
require 'support/task_database'
require 'support/task_pipeline/registration'

# Exercise real ingress, relationships, actor subscriptions and result persistence
# inside a standalone Lite process. Only the database and its fixtures are local.
class PlexusTaskPipeline
  STAGES = {
    Legion::Extensions::Lex         => :register,
    Legion::Extensions::Tasker      => :check_subtask,
    Legion::Extensions::Conditioner => :conditioner,
    Legion::Extensions::Transformer => :transform
  }.freeze
  EVENTS = %w[ingress.received task.completed task.failed].freeze
  TASK_JSON = %i[function_args results].freeze

  attr_reader :catalog

  def self.open(install: true, **)
    raise 'requires LEGION_MODE=lite before loading Legion' unless Legion::Transport::Connection.lite_mode?
    raise 'use a standalone process' if Legion::Transport::Connection.session_open? || Legion::Data::Connection.sequel

    @database ||= PlexusTaskDatabase.build
    Legion::Data::Connection.sequel = @database
    logs = %w[llm conditioner lex].map { |tag| Legion::Runner.runner_logger(tag) }
    levels = logs.to_h { |logger| [logger, logger.log.level] }
    logs.each { |logger| logger.log_level('fatal') }
    Legion::Settings.with_overlay(
      data:      { connected: true },
      transport: { connected: true, messages: { encrypt: false }, task_publication: { spool: false } }
    ) do
      Legion::Transport::Connection.setup
      # Runner sends the next turn only after the previous task commits.
      # Keep the fixture isolated without rolling back its entire lifetime.
      clear_fixture(database: @database)
      yield new(database: @database, install: install)
    ensure
      levels.each { |logger, level| logger.log_level(level) }
      Legion::Transport::Connection.shutdown
      Legion::Data::Connection.sequel = nil
    end
  end

  def self.clear_fixture(database:, **)
    raise 'requires the in-memory pipeline fixture' unless database.database_type == :sqlite && database.opts[:database] == ':memory:'

    database.transaction do
      [Legion::Data::Model::TaskLog, Legion::Data::Model::Task, Legion::Data::Model::Relationship].each do |model|
        raise 'unexpected database for pipeline fixture' unless model.db.equal?(database)

        model.dataset.delete
      end
      # Direct-only mode has a smaller Plexus catalogue. Keep the extension
      # records because the host uses them to remember applied migrations.
      extension = Legion::Data::Model::Extension.first(name: Legion::Extensions::Llm::Plexus.lex_name)
      next unless extension

      runners = Legion::Data::Model::Runner.where(extension_id: extension.id)
      Legion::Data::Model::Function.where(runner_id: runners.select(:id)).delete
      runners.delete
    end
  end
  private_class_method :clear_fixture

  def initialize(database:, install:, **)
    @database = database
    @plexus = Legion::Extensions::Llm::Plexus
    STAGES.each_key(&:autobuild)
    @plexus.autobuild
    activate_subscriptions
    @catalog = Registration.new(plexus: @plexus)
    catalog.relationships.each { |row| Legion::Data::Model::Relationship.create(row) } if install
  end

  def run(runner:, function:, args:, principal: PlexusOfflineInventory.submitter, **)
    klass = runner.is_a?(Module) ? runner : @plexus.runners.fetch(runner.to_sym).fetch(:runner_module)
    events = []
    listener = ->(event) { events << event }
    EVENTS.each { |name| Legion::Events.on(name, &listener) }
    root = Legion::Ingress.run(payload: { args: args }, runner_class: klass, function: function.to_s, source: 'plexus', principal: principal)
    tasks = task_rows(root: root)
    { root: root, tasks: tasks, events: events.dup, branches: read_branches(tasks: tasks, principal: principal) }
  ensure
    EVENTS.each { |name| Legion::Events.off(name, listener) } if listener
  end

  private

  def read_branches(tasks:, principal:)
    tasks.filter_map do |task|
      result = task[:results]
      next unless result.is_a?(Hash) && result[:continue] == false
      next result unless result.key?(:turn_task_ids)

      query = Legion::Ingress.run(
        payload: { args: { run_id: result[:run_id], terminal_id: task[:id] } },
        runner_class: Legion::Extensions::Llm::Plexus::Runners::Converse, function: 'history',
        source: 'plexus', principal: principal, generate_task: false, check_subtask: false
      )
      query.fetch(:result).fetch(:branch)
    end
  end

  def activate_subscriptions
    actors = STAGES.map do |extension, name|
      extension.actors.fetch(name).fetch(:actor_class).new
    end
    @plexus.actors.each_value { |spec| actors << spec.fetch(:actor_class).new }
    actors.each(&:prepare)
    actors.each(&:activate)
  end

  # Lite delivers the entire graph synchronously. Read the resulting records
  # without triggering, retrying or emulating any stage of the graph.
  def task_rows(root:)
    return [] unless root[:task_id]

    id = root.fetch(:task_id)
    Legion::Data::Model::Task.where(Sequel.or(id: id, master_id: id)).order(:id).naked.all.each do |row|
      TASK_JSON.each do |key|
        row[key] = Legion::JSON.load(row[key]) if row[key].is_a?(String)
      end
    end
  end
end
