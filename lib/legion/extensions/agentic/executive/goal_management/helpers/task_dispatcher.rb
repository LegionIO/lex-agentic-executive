# frozen_string_literal: true

require 'legion/logging'
require 'legion/extensions/agentic/executive/goal_management/helpers/constants'
require 'legion/extensions/agentic/executive/volition/client'

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          module Helpers
            class TaskDispatcher
              include Legion::Logging::Helper

              DOMAIN_RUNNERS = {
                safety:        { runner_class: 'Legion::Extensions::MindGrowth::Runners::Monitor',
                                 function:     :health_check,
                                 args_builder: ->(goal) { { extension: { name: goal[:domain].to_s } } } }.freeze,
                cognition:     { runner_class: 'Legion::Extensions::MindGrowth::Runners::Analyzer',
                                 function:     :recommend_priorities,
                                 args_builder: ->(_goal) { { existing_extensions: [] } } }.freeze,
                perception:    { client_class: 'Legion::Extensions::Agentic::Learning::Curiosity::Client',
                                 function:     :detect_gaps,
                                 args_builder: ->(_goal) { { prior_results: {} } } }.freeze,
                introspection: { client_class: 'Legion::Extensions::Agentic::Executive::Volition::Client',
                                 function:     :volition_status,
                                 args_builder: ->(_goal) { {} } }.freeze
              }.freeze

              def dispatch_goal(goal:, **)
                domain = goal[:domain]&.to_sym
                mapping = DOMAIN_RUNNERS[domain]
                unless mapping
                  log.debug { '[task_dispatcher] action=dispatch status=skipped reason=no_runner' }
                  return { dispatched: false, reason: :no_runner, domain: domain, goal_id: goal[:id] }
                end

                # Learning and MindGrowth are optional plugins. The Runner is
                # supplied by the host only for the MindGrowth destinations.
                target = mapping[:runner_class] || mapping[:client_class]
                if (domain != :introspection && !Object.const_defined?(target)) || (mapping[:runner_class] && !defined?(Legion::Runner))
                  log.warn "[task_dispatcher] action=dispatch status=unavailable reason=runner_not_loaded target=#{target}"
                  return { dispatched: false, reason: :runner_not_loaded, domain: domain, goal_id: goal[:id] }
                end

                function = mapping[:function]
                args = mapping[:args_builder].call(goal)
                started = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
                if mapping[:runner_class]
                  result = Legion::Runner.run(runner_class: target, function: function, args: args, generate_task: true, check_subtask: true)
                  task_id = result[:task_id]
                  success = result[:status] == 'task.completed' && result[:success] == true && !rejected?(result[:result])
                else
                  result = Object.const_get(target).new.public_send(function, **args)
                  success = result.is_a?(Hash) && !rejected?(result)
                end

                elapsed_ms = ((::Process.clock_gettime(::Process::CLOCK_MONOTONIC) - started) * 1000).round(1)
                if success
                  log.info "[task_dispatcher] action=dispatch function=#{function} status=completed elapsed_ms=#{elapsed_ms}"
                elsif pending_task?(result)
                  log.debug { "[task_dispatcher] action=dispatch function=#{function} status=pending elapsed_ms=#{elapsed_ms}" }
                else
                  log.warn "[task_dispatcher] action=dispatch function=#{function} status=failed elapsed_ms=#{elapsed_ms}"
                end
                { dispatched: true, success: success, task_id: task_id, runner_mapping: target, result: result, goal_id: goal[:id] }
              end

              private

              def pending_task?(result)
                result.is_a?(Hash) && result[:status] &&
                  !Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Constants::TERMINAL_TASK_STATUSES.include?(result[:status])
              end

              def rejected?(result)
                result.is_a?(Hash) && (result[:success] == false || result.key?(:error))
              end
            end
          end
        end
      end
    end
  end
end
