# frozen_string_literal: true

require 'legion/extensions/helpers/lex'
require 'legion/transport/task/protocol'
require 'legion/extensions/llm/plexus/errors'

module Legion
  module Extensions
    module Llm
      module Plexus
        module Helpers
          # Completed Turn tasks are the transcript. One query per projection,
          # scoped to a master task and run, with the order from the branch.
          module History
            include Legion::Extensions::Helpers::Lex
            include Legion::Transport::Task::Protocol::Helper

            PUBLIC_BRANCHES = %w[single prefix control scrambled].freeze

            def turn_tasks
              runners = Legion::Data::Model::Runner.where(namespace: Legion::Extensions::Llm::Plexus::Runners::Turn.name)
              functions = Legion::Data::Model::Function.where(runner_id: runners.select(:id), name: 'advance')
              Legion::Data::Model::Task.where(function_id: functions.select(:id))
            end

            def records(master_id:, run_id:, session_id:, task_ids:, offset: 0, **)
              return [] if task_ids.empty?
              unless master_id.is_a?(Integer) && task_ids.all? { |id| id.is_a?(Integer) && id.positive? }
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'invalid turn identifiers'
              end

              rows = turn_tasks.where(
                master_id: master_id, id: task_ids, status: task_status(name: :completed)
              ).select_hash(:id, :results)
              task_ids.each_with_index.map do |id, index|
                record = rows[id] && json_load(rows[id])
                unless record.is_a?(Hash) && record[:run_id] == run_id && [run_id, session_id].include?(record[:session_id]) &&
                       record.dig(:dispatch, :task_id) == id && record.dig(:turn, :index) == offset + index &&
                       record.dig(:dispatch, :seat) == record.dig(:turn, :producer)
                  raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'missing or mismatched turn record'
                end

                record.slice(:turn, :dispatch)
              end
            end

            def page(run_id:, terminal_id:, offset:, limit:, **)
              unless run_id.is_a?(String) && terminal_id.is_a?(Integer) && terminal_id.positive? &&
                     offset.is_a?(Integer) && offset >= 0 && valid_page_size?(limit: limit)
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'invalid history query'
              end

              master_id, result = public_branch(terminal_id: terminal_id, run_id: run_id)
              ids = limit.nil? ? result[:turn_task_ids][offset..] : result[:turn_task_ids].slice(offset, limit)
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'invalid history offset' unless ids

              items = records(master_id: master_id, run_id: run_id, session_id: result[:session_id], task_ids: ids, offset: offset)
              result.except(:turn, :dispatch).merge(
                transcript: items.map { |item| item[:turn] }, dispatches: items.map { |item| item[:dispatch] }
              )
            end

            private

            def valid_page_size?(limit:)
              ceiling = settings[:turn_limit]
              return ceiling.nil? if limit.nil?

              limit.is_a?(Integer) && limit.positive? && (ceiling.nil? || limit <= ceiling)
            end

            def public_branch(terminal_id:, run_id:)
              task = turn_tasks.where(id: terminal_id, status: [task_status(name: :completed), task_status(name: :failed)])
                               .select(:master_id, :results).first
              result = json_load(task[:results]) if task && task[:master_id] && task[:results]
              unless result.is_a?(Hash) && result[:continue] == false && result[:run_id] == run_id &&
                     PUBLIC_BRANCHES.include?(result[:branch]) && result[:turn_task_ids].is_a?(Array)
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'no public branch for that run and task'
              end

              [task[:master_id], result]
            end
          end
        end
      end
    end
  end
end
