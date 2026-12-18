# frozen_string_literal: true

require 'legion/extensions/lex'
require 'legion/transport/messages/lex_register'

class PlexusTaskPipeline
  # Register through lex-lex. Only the four operator-owned relationship records
  # are fixtures, using the same attributes as the installed gem.
  class Registration
    EDGES = [%i[converse converse], %i[converse compare], %i[deathmatch deathmatch], %i[turn advance]].freeze

    def initialize(plexus:, **)
      Legion::Transport::Messages::LexRegister.new(function: 'save', opts: [plexus.runners]).publish!
      expected = plexus.runners.values.sum { |row| row[:class_methods].size }
      200.times do
        @extension_id = Legion::Data::Model::Extension.where(name: plexus.lex_name).get(:id)
        runners = Legion::Data::Model::Runner.where(extension_id: @extension_id)
        return if @extension_id && Legion::Data::Model::Function.where(runner_id: runners.select(:id)).count == expected

        sleep 0.05
      end
      raise 'lex-lex did not register all Plexus runners'
    end

    def relationships
      root = Gem.loaded_specs.fetch('lex-llm-plexus').full_gem_path
      attributes = Legion::JSON.load(File.read(File.join(root, 'config/turn_relationship.json')))
      target = function_id(runner: :turn, function: :advance)
      EDGES.map do |runner, function|
        trigger = function_id(runner: runner, function: function)
        attributes.merge(trigger_id: trigger, action_id: target)
      end
    end

    private

    def function_id(runner:, function:)
      registered = Legion::Data::Model::Runner.first(extension_id: @extension_id, name: runner.to_s)
      Legion::Data::Model::Function.first(runner_id: registered.id, name: function.to_s).id
    end
  end
end
