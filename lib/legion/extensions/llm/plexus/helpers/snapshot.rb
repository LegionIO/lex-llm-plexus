# frozen_string_literal: true

require 'legion/extensions/llm/plexus/errors'

module Legion
  module Extensions
    module Llm
      module Plexus
        module Helpers
          # Data freezes the record itself, not the caller-owned strings and collections in it.
          # Preserve bytes in prompts and evidence. Only identifiers are trimmed.
          module Snapshot
            module_function

            def text(value:, field:, **)
              unless value.is_a?(String) && value.valid_encoding? &&
                     (value.encoding == Encoding::UTF_8 || value.ascii_only?) && value.match?(/[^[:space:]]/)
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, "expected a non-blank #{field} string"
              end

              value.dup.freeze
            end

            def identifier(value:, field:, **)
              name = text(value: value.is_a?(Symbol) ? value.to_s : value, field: field)
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, "invalid #{field} identifier" if name.match?(/[,[:cntrl:]]/)

              name = name.strip
              value.is_a?(Symbol) ? name.to_sym : name.freeze
            end

            def mapping(value:, field:, **)
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, "#{field} must be a hash" unless value.is_a?(Hash)

              copy(value, {}.compare_by_identity)
            end

            # Accept plain data only. Copying arbitrary objects could freeze live caller state.
            def copy(value, visiting)
              case value
              when Hash, Array
                copy_collection(value, visiting)
              when String
                value.dup.freeze
              when Symbol, Integer, Float, true, false, nil
                value
              else
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'expected plain data'
              end
            end
            private_class_method :copy

            def copy_collection(value, visiting)
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'circular data is invalid' if visiting.key?(value)

              visiting[value] = true
              if value.is_a?(Array)
                value.map { |item| copy(item, visiting) }.freeze
              else
                value.to_h { |key, item| [copy(key, visiting), copy(item, visiting)] }.freeze
              end
            ensure
              visiting.delete(value)
            end
            private_class_method :copy_collection
          end
        end
      end
    end
  end
end
