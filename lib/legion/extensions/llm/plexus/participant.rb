# frozen_string_literal: true

require 'legion/extensions/llm/inventory/identity'
require 'legion/extensions/llm/plexus/helpers/snapshot'

module Legion
  module Extensions
    module Llm
      module Plexus
        # Seat identity survives a role swap. A model name leaves the serving
        # route to SSoT. A lane ID also fixes the tier, provider and instance.
        Participant = ::Data.define(:id, :model, :provider, :instance, :system_baseline, :lane_id) do
          def self.build(id:, model: nil, provider: nil, instance: nil, system_baseline: nil, lane_id: nil, **)
            new(id: id, model: model, provider: provider, instance: instance, system_baseline: system_baseline, lane_id: lane_id)
          end

          def initialize(id:, model: nil, provider: nil, instance: nil, system_baseline: nil, lane_id: nil, **)
            snapshot = Legion::Extensions::Llm::Plexus::Helpers::Snapshot
            unless lane_id.nil?
              lane_id = snapshot.text(value: lane_id, field: :lane_id).strip.freeze
              _, family, name, _, target = lane_parts(lane_id: lane_id)
              if (model && model != target) || (provider && provider.to_s != family) || (instance && instance.to_s != name)
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'route pins disagree with lane_id'
              end

              provider = family
              instance = name
              model = target
            end
            raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'model must be a string' unless model.is_a?(String)

            baseline = snapshot.text(value: system_baseline, field: :system_baseline) unless system_baseline.nil?
            super(
              id:              snapshot.identifier(value: id, field: :id).to_sym,
              model:           snapshot.identifier(value: model, field: :model),
              provider:        provider.nil? ? nil : snapshot.identifier(value: provider, field: :provider),
              instance:        instance.nil? ? nil : snapshot.identifier(value: instance, field: :instance),
              system_baseline: baseline,
              lane_id:         lane_id
            )
          end

          def tier(**)
            Legion::Extensions::Llm::Inventory::Identity.parse_lane_id(lane_id).first.to_sym if lane_id
          end

          # Tasker and nested reviewers carry the original pin, never a
          # reconstructed lane or a transient router selection.
          def to_h(**)
            lane_id ? super().slice(:id, :lane_id, :system_baseline) : super().except(:lane_id)
          end

          def lane_parts(lane_id:, **)
            identity = Legion::Extensions::Llm::Inventory::Identity
            identity.validate_lane_id!(value: lane_id)
            parts = identity.parse_lane_id(lane_id)
            unless parts[3] == 'inference' && parts.all? { |part| part == part.strip }
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'expected an exact inference lane_id from legion_list_llm_offerings'
            end

            parts
          rescue Legion::Extensions::Llm::Inventory::Errors::ValidationError => e
            raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'invalid lane_id, use legion_list_llm_offerings', cause: e
          end

          private :lane_parts

          def self.from_input(value:, default_id: nil, **)
            return value if value.is_a?(self)
            return from_string(value: value, id: default_id) if value.is_a?(String)
            raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'expected a model name, lane_id or seat object' unless value.is_a?(Hash)

            attributes = {}
            value.each do |key, field_value|
              field = members.find { |member| member == key || member.to_s == key }
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'unknown participant field' unless field
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, "duplicate participant field: #{field}" if attributes.key?(field)

              attributes[field] = field_value
            end
            if attributes.key?(:lane_id) && attributes.keys.intersect?(%i[provider instance model])
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'use either lane_id or model pins for a seat'
            end

            build(id: default_id, **attributes)
          end

          def self.from_string(value:, id:, **)
            text = Legion::Extensions::Llm::Plexus::Helpers::Snapshot.text(value: value, field: :participant).strip
            # Colons are valid in raw model names, including model:tag.
            if text.count(':') >= 4 && Legion::Extensions::Llm::Taxonomies::TIERS.any? { |tier| text.start_with?("#{tier}:") }
              build(id: id, lane_id: text)
            else
              build(id: id, model: text)
            end
          end
          private_class_method :from_string
        end
      end
    end
  end
end
