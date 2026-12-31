# frozen_string_literal: true

require 'legion/logging'

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          # Creates state for goal hierarchies and scoped work when a receiving client or runner first needs it.
          module Helpers
            # Constructs receiver-owned faculty state lazily and preserves client injection.
            def feedback_listener
              @feedback_listener ||= Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::FeedbackListener.new(engine: engine)
            end

            # Connects local task outcome events to their matching goals.
            class FeedbackListener
              include Legion::Logging::Helper

              def initialize(engine:, **)
                @engine    = engine
                @listening = false
                @handlers  = []
              end

              def handle_task_event(task_id:, status:, result: nil, runner_class: nil, **)
                update = @engine.update_from_task_event(task_id: task_id, status: status, result: result, runner_class: runner_class)
                return update unless update.is_a?(Hash) && update[:found]

                if update[:ignored] || update.key?(:unhandled_status)
                  log.debug { '[feedback_listener] action=task_feedback status=ignored' }
                elsif update[:new_status] == :blocked
                  log.warn '[feedback_listener] action=task_feedback status=blocked'
                elsif update[:new_status] == :completed
                  log.info '[feedback_listener] action=task_feedback status=completed'
                end
                update
              end

              def start_listening
                return if @listening
                # The optional LegionIO host owns the event bus.
                return unless defined?(Legion::Events)

                handler_completed = Legion::Events.on('task.completed') do |event|
                  handle_task_event(
                    task_id:      event[:task_id],
                    status:       event[:status] || 'task.completed',
                    runner_class: event[:runner_class],
                    result:       event[:result]
                  )
                end

                handler_failed = Legion::Events.on('task.failed') do |event|
                  handle_task_event(
                    task_id:      event[:task_id],
                    status:       event[:status] || 'task.failed',
                    runner_class: event[:runner_class],
                    result:       event[:result]
                  )
                end

                @handlers << { event: 'task.completed', block: handler_completed }
                @handlers << { event: 'task.failed', block: handler_failed }
                @listening = true
              end

              def stop_listening
                return unless @listening

                @handlers.each do |entry|
                  Legion::Events.off(entry[:event], entry[:block])
                rescue IOError, SystemCallError => e
                  handle_exception(e, level: :warn, operation: :stop_listening)
                end
                @handlers.clear
                @listening = false
              end

              def restart_listening
                stop_listening
                start_listening
              end

              def listening?
                @listening
              end
            end
          end
        end
      end
    end
  end
end
