# frozen_string_literal: true

require 'legion/extensions/llm/plexus/helpers/snapshot'

module Legion
  module Extensions
    module Llm
      module Plexus
        # A seat has a stable identity even when two seats use the same model.
        Participant = ::Data.define(:id, :model, :provider, :instance, :system_baseline) do
          def self.build(id:, provider:, model:, instance: nil, system_baseline: nil, **)
            new(id: id, model: model, provider: provider, instance: instance, system_baseline: system_baseline)
          end

          def initialize(id:, model:, provider:, instance: nil, system_baseline: nil, **)
            raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'model must be a string' unless model.is_a?(String)

            snapshot = Legion::Extensions::Llm::Plexus::Helpers::Snapshot
            baseline = snapshot.text(value: system_baseline, field: :system_baseline) unless system_baseline.nil?
            super(
              id:              snapshot.identifier(value: id, field: :id).to_sym,
              model:           snapshot.identifier(value: model, field: :model),
              provider:        snapshot.identifier(value: provider, field: :provider),
              instance:        instance.nil? ? nil : snapshot.identifier(value: instance, field: :instance),
              system_baseline: baseline
            )
          end

          # A wire payload may use strings, Ruby callers may use symbols. Conflicting
          # spellings must not silently choose one route over the other.
          def self.from_input(value:, **)
            return value if value.is_a?(self)
            raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'expected a participant or a hash' unless value.is_a?(Hash)

            attributes = {}
            members.each do |field|
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, "duplicate participant field: #{field}" if value.key?(field) && value.key?(field.to_s)

              attributes[field] = value.fetch(field) { value.fetch(field.to_s, nil) }
            end
            build(**attributes)
          end
        end
      end
    end
  end
end
