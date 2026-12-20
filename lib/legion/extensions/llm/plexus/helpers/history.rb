# frozen_string_literal: true

require 'digest'
require 'mcp'
require 'timeout'
require 'legion/llm/caller_identity'
require 'legion/llm/publisher_identity'
require 'legion/context'
require 'legion/extensions/helpers/lex'
require 'legion/transport/task/protocol'
require 'legion/extensions/llm/plexus/errors'

module Legion
  module Extensions
    module Llm
      module Plexus
        module Helpers
          # Read synchronous replies in their chat or reconstruct Tasker branches
          # from completed Turn tasks under the same master task and run.
          module History
            include Legion::Extensions::Helpers::Lex
            include Legion::Transport::Task::Protocol::Helper

            BRANCHES = %w[single prefix control scrambled review].freeze

            # Direct turns never create terminal tasks. Keep a short-lived copy
            # of the public transcript and receipts only when the host can scope it.
            def remember(result:, server_context: nil, **)
              return result if result[:continue] || result[:duplicate_of] || !result[:run_id] || !result[:success]

              key = recent_key(run_id: result[:run_id], server_context: server_context)
              available = key && store_recent(key: key, result: result)
              { history_available: !!available }.merge(result)
            end

            def recent_page(run_id:, offset:, limit:, server_context: nil, **)
              unless offset.is_a?(Integer) && offset >= 0 && valid_page_size?(limit: limit)
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'invalid history query'
              end

              key = recent_key(run_id: run_id, server_context: server_context)
              record = key && load_recent(key: key)
              unless record.is_a?(Hash) && record[:run_id] == run_id
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'no recent run in this conversation'
              end

              page = record.slice(:run_id, :shared_turns, :usage).merge(success: true, offset: offset)
              if record[:control]
                %i[control scrambled].each do |name|
                  page[name] = slice_branch(branch: record[name], offset: offset, limit: limit)
                end
              else
                page[:branch] = slice_branch(branch: record, offset: offset, limit: limit)
              end
              page
            end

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

              master_id, result = terminal_branch(terminal_id: terminal_id, run_id: run_id)
              ids = limit.nil? ? result[:turn_task_ids][offset..] : result[:turn_task_ids].slice(offset, limit)
              raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'invalid history offset' unless ids

              items = records(master_id: master_id, run_id: run_id, session_id: result[:session_id], task_ids: ids, offset: offset)
              result.except(:turn, :dispatch).merge(
                transcript: items.map { |item| item[:turn] }, dispatches: items.map { |item| item[:dispatch] }
              )
            end

            private

            def recent_key(run_id:, server_context:)
              return unless run_id.is_a?(String) && run_id.match?(/\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/)

              scope = if ::Thread.current[:legion_current_tool_name]
                        ::Thread.current[:legion_current_tool_scope]
                      elsif server_context.is_a?(::MCP::ServerContext)
                        mcp_scope(server_context: server_context)
                      else
                        session = Legion::Context.current_session
                        [:session, session.user_id, session.session_id] if session && !session.user_id.to_s.empty? && !session.session_id.to_s.empty?
                      end
              return if scope.nil? || scope.to_s.empty?

              "history:#{Digest::SHA256.hexdigest(json_dump([scope, run_id]))}"
            end

            def mcp_scope(server_context:)
              return unless server_context.respond_to?(:[]) && !server_context[:conversation_id].to_s.empty?

              source = server_context[:identity]
              identity = Legion::LLM::CallerIdentity.normalize(caller: source)
              auth = server_context.auth_info
              if auth
                return if auth.subject.to_s.empty? && auth.client_id.to_s.empty?
              elsif identity[:identity].to_s.empty? || Legion::LLM::PublisherIdentity.generic_requested_by?(identity)
                return
              end

              tenant = source[:tenant_id] if source.is_a?(Hash)
              [:mcp, server_context[:conversation_id], tenant, identity[:type], identity[:identity], auth&.issuer, auth&.subject, auth&.client_id]
            end

            def store_recent(key:, result:)
              return false unless local_cache_connected? || cache_connected?

              record = if result[:control]
                         result.slice(:run_id, :shared_turns, :usage).merge(
                           control: public_branch(branch: result[:control]), scrambled: public_branch(branch: result[:scrambled])
                         )
                       else
                         public_branch(branch: result)
                       end
              value = json_dump(record)
              return local_cache_set(key, value, phi: true) if local_cache_connected?

              cache_set(key, value, phi: true)
            rescue IOError, SystemCallError, RuntimeError => e
              handle_exception(e, level: :warn, operation: :plexus_history_write)
              false
            end

            def load_recent(key:)
              value = if local_cache_connected?
                        local_cache_get(key)
                      elsif cache_connected?
                        cache_get(key)
                      end
              json_load(value) if value.is_a?(String)
            rescue Legion::JSON::ParseError, IOError, SystemCallError, Timeout::Error => e
              handle_exception(e, level: :warn, operation: :plexus_history_read)
              nil
            end

            def public_branch(branch:)
              branch.slice(:session_id, :run_id, :branch, :participants, :turns, :transcript, :dispatches, :usage, :status, :outcome)
            end

            def slice_branch(branch:, offset:, limit:)
              unless branch.is_a?(Hash) && branch[:transcript].is_a?(Array) && branch[:dispatches].is_a?(Array) &&
                     branch[:turns] == branch[:transcript].length && branch[:turns] == branch[:dispatches].length
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'incomplete history record'
              end

              page = branch.except(:transcript, :dispatches)
              %i[transcript dispatches].each do |key|
                rows = branch.fetch(key)
                page[key] = rows.slice(offset, limit || rows.size) || []
              end
              page
            end

            def valid_page_size?(limit:)
              ceiling = settings[:turn_limit]
              return ceiling.nil? if limit.nil?

              limit.is_a?(Integer) && limit.positive? && (ceiling.nil? || limit <= ceiling)
            end

            def terminal_branch(terminal_id:, run_id:)
              task = turn_tasks.where(id: terminal_id, status: [task_status(name: :completed), task_status(name: :failed)])
                               .select(:master_id, :results).first
              result = json_load(task[:results]) if task && task[:master_id] && task[:results]
              unless result.is_a?(Hash) && result[:continue] == false && result[:run_id] == run_id &&
                     BRANCHES.include?(result[:branch]) && result[:turn_task_ids].is_a?(Array)
                raise Legion::Extensions::Llm::Plexus::InvalidSessionError, 'no completed branch for that run and task'
              end

              [task[:master_id], result]
            end
          end
        end
      end
    end
  end
end
