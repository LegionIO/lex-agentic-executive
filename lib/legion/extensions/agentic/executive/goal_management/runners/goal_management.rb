# frozen_string_literal: true

require 'legion/logging'
require 'legion/extensions/agentic/executive/settings'

require 'legion/extensions/agentic/executive/goal_management/helpers/constants'
require 'legion/extensions/agentic/executive/goal_management/helpers/goal'
require 'legion/extensions/agentic/executive/goal_management/helpers/goal_persistence'
require 'legion/extensions/agentic/executive/goal_management/helpers/goal_engine'
require 'legion/extensions/agentic/executive/goal_management/helpers/task_dispatcher'
require 'legion/extensions/agentic/executive/goal_management/helpers/feedback_listener'
require 'legion/extensions/agentic/executive/goal_management/helpers/decomposer'

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          module Runners
            # Local callable operations for goal hierarchies and scoped work.
            module GoalManagement
              include Legion::Logging::Helper
              include Legion::Extensions::Agentic::Executive::GoalManagement::Helpers
              extend self

              def add_goal(content:, parent_id: nil, domain: :general,
                           priority: Legion::Extensions::Agentic::Executive.settings[:goal_management][:default_priority], deadline: nil, **)
                engine.add_goal(content: content, parent_id: parent_id, domain: domain,
                                priority: priority, deadline: deadline)
              end

              def decompose_goal(goal_id:, sub_goals:, **)
                engine.decompose(goal_id: goal_id, sub_goals: sub_goals)
              end

              def auto_decompose_goal(goal_id:, strategy: :heuristic, **)
                goal_data = engine.goals[goal_id]
                return { success: false, error: :not_found } unless goal_data

                decomp = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Decomposer.decompose(goal: goal_data.to_h, strategy: strategy)
                return decomp unless decomp[:success]

                result = engine.decompose(goal_id: goal_id, sub_goals: decomp[:sub_goals])
                result.merge(strategy_used: decomp[:strategy_used])
              end

              def activate_goal(goal_id:, **)
                engine.activate_goal(goal_id: goal_id)
              end

              def complete_goal(goal_id:, **)
                engine.complete_goal(goal_id: goal_id)
              end

              def abandon_goal(goal_id:, **)
                engine.abandon_goal(goal_id: goal_id)
              end

              def block_goal(goal_id:, **)
                engine.block_goal(goal_id: goal_id)
              end

              def unblock_goal(goal_id:, **)
                engine.unblock_goal(goal_id: goal_id)
              end

              def advance_goal_progress(goal_id:, amount:, **)
                engine.advance_progress(goal_id: goal_id, amount: amount)
              end

              def detect_goal_conflicts(goal_id:, **)
                engine.detect_conflicts(goal_id: goal_id)
              end

              def list_active_goals(**)
                goals = engine.active_goals
                log.debug { "[goal_management] action=list_active_goals count=#{goals.size}" }
                { success: true, goals: goals.map(&:to_h), count: goals.size }
              end

              def list_blocked_goals(**)
                goals = engine.blocked_goals
                log.debug { "[goal_management] action=list_blocked_goals count=#{goals.size}" }
                { success: true, goals: goals.map(&:to_h), count: goals.size }
              end

              def list_overdue_goals(**)
                goals = engine.overdue_goals
                log.debug { "[goal_management] action=list_overdue_goals count=#{goals.size}" }
                { success: true, goals: goals.map(&:to_h), count: goals.size }
              end

              def list_completed_goals(**)
                goals = engine.completed_goals
                log.debug { "[goal_management] action=list_completed_goals count=#{goals.size}" }
                { success: true, goals: goals.map(&:to_h), count: goals.size }
              end

              def get_goal_tree(goal_id:, **)
                log.debug { '[goal_management] action=get_goal_tree' }
                engine.goal_tree(goal_id: goal_id)
              end

              def highest_priority_goals(limit: Legion::Extensions::Agentic::Executive.settings[:goal_management][:highest_priority_limit], **)
                goals = engine.highest_priority(limit: limit)
                log.debug { "[goal_management] action=highest_priority_goals count=#{goals.size}" }
                { success: true, goals: goals.map(&:to_h), count: goals.size }
              end

              def decay_priorities(**)
                result = engine.decay_all_priorities!
                result.merge(success: true)
              end

              def goal_status(**)
                report = engine.goal_report
                log.debug { "[goal_management] action=goal_status total=#{report[:total]}" }
                { success: true }.merge(report)
              end

              def dispatch_leaf_goals(prior_results: nil, **)
                dispatcher = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::TaskDispatcher.new
                engine.goals.each_value do |g|
                  engine.activate_goal(goal_id: g.id) if g.leaf? && g.status == :proposed
                end
                leaves  = engine.active_goals.select(&:leaf?)
                results = leaves.filter_map do |goal|
                  dispatch = engine.dispatch_leaf(goal_id: goal.id, dispatcher: dispatcher, prior_results: prior_results)
                  { goal_id: goal.id, dispatch: dispatch } if dispatch
                end
                dispatched_count = results.count { |r| r[:dispatch][:dispatched] }
                log.debug { "[goal_management] action=dispatch_leaf_goals dispatched=#{dispatched_count} total=#{results.size}" } if results.any?
                { success: true, dispatched: dispatched_count, total: results.size, results: results }
              end

              def update_goal_from_task(task_id:, status:, result: nil, runner_class: nil, **)
                update = engine.update_from_task_event(task_id: task_id, status: status, result: result, runner_class: runner_class)
                log.debug do
                  outcome = if !update[:found]
                              :unmatched
                            elsif update[:ignored]
                              :terminal_goal
                            elsif update.key?(:unhandled_status)
                              :unhandled
                            else
                              update[:new_status]
                            end
                  "[goal_management] action=update_goal_from_task status=#{outcome}"
                end
                update
              end

              def start_feedback_listener(**)
                started = feedback_listener.listening?
                feedback_listener.start_listening
                listening = feedback_listener.listening?
                log.debug { "[goal_management] action=start_feedback_listener listening=#{listening}" } unless started
                { success: true, listening: listening }
              end
            end
          end
        end
      end
    end
  end
end
