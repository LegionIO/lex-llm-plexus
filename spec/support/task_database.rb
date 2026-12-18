# frozen_string_literal: true

require 'legion/data'
require 'sequel/extensions/migration'

# Only use SQLite databases created for the current test process.
module PlexusTaskDatabase
  def self.build(directory: nil, **)
    path = directory ? File.join(directory, 'tasks.sqlite3') : ':memory:'
    database = Sequel.sqlite(path, max_connections: 1)
    Sequel::Model.db = database
    migrations = File.join(Gem.loaded_specs.fetch('legion-data').full_gem_path, 'lib/legion/data/migrations')
    Sequel::Migrator.run(database, migrations)
    %w[extension runner function relationship task task_log node rbac/role_assignments].each { |name| require "legion/data/models/#{name}" }
    database
  end
end
