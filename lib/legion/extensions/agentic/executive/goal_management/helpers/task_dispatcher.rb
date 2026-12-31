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
            # Calls eligible existing goal destinations and reports their actual outcomes.
            class TaskDispatcher
              include Legion::Logging::Helper

              DOMAIN_RUNNERS = {
                safety:        { runner_class: 'Legion::Extensions::MindGrowth::Runners::Monitor',
                                 function:     :review_outcomes,
                                 args_builder: ->(_goal) { {} } }.freeze,
                cognition:     { runner_class: 'Legion::Extensions::MindGrowth::Runners::Analyzer',
                                 function:     :recommend_priorities,
                                 args_builder: ->(_goal) { {} } }.freeze,
                perception:    { client_class: 'Legion::Extensions::Agentic::Learning::Curiosity::Client',
                                 function:     :detect_gaps,
                                 args_builder: ->(goal) { goal.slice(:prior_results) } }.freeze,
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

                target = mapping[:runner_class] || mapping[:client_class]
                function = mapping[:function]
                args = mapping[:args_builder].call(goal)
                reason = unavailable_reason(domain: domain, target: target, args: args)
                if reason
                  log.debug { "[task_dispatcher] action=dispatch status=deferred reason=#{reason} target=#{target}" }
                  return { dispatched: false, reason: reason, domain: domain, goal_id: goal[:id] }
                end

                started = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
                if mapping[:runner_class]
                  result = Legion::Runner.run(runner_class: target, function: function, args: args, generate_task: true, check_subtask: true)
                  reason = missing_measurement(result: result) if domain == :safety
                  if reason
                    log.debug { '[task_dispatcher] action=dispatch status=deferred reason=unmeasured' }
                    return { dispatched: false, reason: reason, domain: domain, goal_id: goal[:id] }
                  end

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

              def missing_measurement(result:, **)
                review = result[:result]
                return review.fetch(:reason, :insufficient_evidence) if review.is_a?(Hash) && review[:measured] == false
                return unless result[:status] == 'task.completed'

                :insufficient_evidence unless review.is_a?(Hash) && (review[:success] == false || review[:measured] == true)
              end

              def unavailable_reason(domain:, target:, args:, **)
                # Learning and Mind Growth are optional. The host provides Runner
                # for the two Mind Growth operations.
                return if domain == :introspection
                return :runner_not_loaded unless Object.const_defined?(target)

                if domain == :perception
                  return :insufficient_evidence unless args[:prior_results].is_a?(Hash) && !args[:prior_results].empty?

                  return
                end
                return :runner_not_loaded unless defined?(Legion::Runner)

                # Optional Monitor versions before 0.3.7 cannot review real receipts.
                :review_unavailable if domain == :safety && !Object.const_get(target).respond_to?(:review_outcomes)
              end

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
