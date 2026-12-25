# frozen_string_literal: true

require 'legion/ingress'

module Legion
  module Extensions
    module Llm
      module Plexus
        module Transport
          # A broker message carries no authenticated API principal. Use the
          # selected subscription target and the host's ordinary ingress policy.
          module Entry
            private

            def dispatch_runner(message, runner, function, check_subtask, generate_task, &)
              # The host loads legion-rbac only on installations that use it.
              return super unless defined?(Legion::Rbac)

              payload = message.except(:runner_class, :function, :principal, :principal_id, :principal_type, :roles,
                                       :use_runner, :check_subtask, :generate_task, :catch_exceptions)
              begin
                Legion::Ingress.run(payload: payload, runner_class: runner, function: function, source: 'amqp',
                                    principal: Legion::Rbac::Principal.anonymous, check_subtask: check_subtask, generate_task: generate_task, &)
              rescue Legion::Rbac::AccessDenied => e
                # A permanent denial must not enter the transport retry loop.
                handle_exception(e, level: :warn, operation: :plexus_entry, function: function)
                { success: false, status: 'task.blocked', error: { code: 'access_denied', message: e.message } }
              end
            end
          end
        end
      end
    end
  end
end
