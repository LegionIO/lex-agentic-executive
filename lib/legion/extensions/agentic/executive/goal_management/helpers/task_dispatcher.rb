# frozen_string_literal: true

require 'legion/logging'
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
                return { dispatched: false, reason: :no_runner, domain: domain, goal_id: goal[:id] } unless mapping

                # Learning and MindGrowth are optional plugins. The Runner is
                # supplied by the host only for the MindGrowth destinations.
                target = mapping[:runner_class] || mapping[:client_class]
                if (domain != :introspection && !Object.const_defined?(target)) || (mapping[:runner_class] && !defined?(Legion::Runner))
                  return { dispatched: false, reason: :runner_not_loaded, domain: domain, goal_id: goal[:id] }
                end

                function = mapping[:function]
                args = mapping[:args_builder].call(goal)
                if mapping[:runner_class]
                  result = Legion::Runner.run(runner_class: target, function: function, args: args, generate_task: true, check_subtask: true)
                  task_id = result[:task_id]
                  success = result[:status] == 'task.completed' && result[:success] == true && !rejected?(result[:result])
                else
                  result = Object.const_get(target).new.public_send(function, **args)
                  success = result.is_a?(Hash) && !rejected?(result)
                end

                log.info "[task_dispatcher] dispatched runner=#{target} function=#{function}"
                { dispatched: true, success: success, task_id: task_id, runner_mapping: target, result: result, goal_id: goal[:id] }
              end

              private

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
