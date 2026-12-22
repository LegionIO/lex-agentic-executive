# frozen_string_literal: true

require 'legion/logging'
require 'legion/extensions/agentic/executive/settings'

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          module Runners
            module GoalManagement
              include Legion::Logging::Helper
              extend self

              def add_goal(content:, parent_id: nil, domain: :general,
                           priority: Legion::Extensions::Agentic::Executive.settings[:goal_management][:default_priority], deadline: nil, **)
                log.debug "[goal_management] runner add_goal domain=#{domain}"
                engine.add_goal(content: content, parent_id: parent_id, domain: domain,
                                priority: priority, deadline: deadline)
              end

              def decompose_goal(goal_id:, sub_goals:, **)
                log.debug "[goal_management] runner decompose_goal parent=#{goal_id}"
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
                log.debug "[goal_management] runner activate_goal id=#{goal_id}"
                engine.activate_goal(goal_id: goal_id)
              end

              def complete_goal(goal_id:, **)
                log.debug "[goal_management] runner complete_goal id=#{goal_id}"
                engine.complete_goal(goal_id: goal_id)
              end

              def abandon_goal(goal_id:, **)
                log.debug "[goal_management] runner abandon_goal id=#{goal_id}"
                engine.abandon_goal(goal_id: goal_id)
              end

              def block_goal(goal_id:, **)
                log.debug "[goal_management] runner block_goal id=#{goal_id}"
                engine.block_goal(goal_id: goal_id)
              end

              def unblock_goal(goal_id:, **)
                log.debug "[goal_management] runner unblock_goal id=#{goal_id}"
                engine.unblock_goal(goal_id: goal_id)
              end

              def advance_goal_progress(goal_id:, amount:, **)
                log.debug "[goal_management] runner advance_goal_progress id=#{goal_id} amount=#{amount}"
                engine.advance_progress(goal_id: goal_id, amount: amount)
              end

              def detect_goal_conflicts(goal_id:, **)
                log.debug "[goal_management] runner detect_goal_conflicts id=#{goal_id}"
                engine.detect_conflicts(goal_id: goal_id)
              end

              def list_active_goals(**)
                goals = engine.active_goals
                log.debug "[goal_management] list_active_goals count=#{goals.size}"
                { success: true, goals: goals.map(&:to_h), count: goals.size }
              end

              def list_blocked_goals(**)
                goals = engine.blocked_goals
                log.debug "[goal_management] list_blocked_goals count=#{goals.size}"
                { success: true, goals: goals.map(&:to_h), count: goals.size }
              end

              def list_overdue_goals(**)
                goals = engine.overdue_goals
                log.debug "[goal_management] list_overdue_goals count=#{goals.size}"
                { success: true, goals: goals.map(&:to_h), count: goals.size }
              end

              def list_completed_goals(**)
                goals = engine.completed_goals
                log.debug "[goal_management] list_completed_goals count=#{goals.size}"
                { success: true, goals: goals.map(&:to_h), count: goals.size }
              end

              def get_goal_tree(goal_id:, **)
                log.debug "[goal_management] runner get_goal_tree id=#{goal_id}"
                engine.goal_tree(goal_id: goal_id)
              end

              def highest_priority_goals(limit: Legion::Extensions::Agentic::Executive.settings[:goal_management][:highest_priority_limit], **)
                goals = engine.highest_priority(limit: limit)
                log.debug "[goal_management] highest_priority_goals limit=#{limit} count=#{goals.size}"
                { success: true, goals: goals.map(&:to_h), count: goals.size }
              end

              def decay_priorities(**)
                result = engine.decay_all_priorities!
                log.debug "[goal_management] decay_priorities decayed=#{result[:decayed]}"
                result.merge(success: true)
              end

              def goal_status(**)
                report = engine.goal_report
                log.debug "[goal_management] goal_status total=#{report[:total]}"
                { success: true }.merge(report)
              end

              def dispatch_leaf_goals(**)
                dispatcher = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::TaskDispatcher.new
                engine.goals.each_value do |g|
                  engine.activate_goal(goal_id: g.id) if g.leaf? && g.status == :proposed
                end
                leaves  = engine.active_goals.select(&:leaf?)
                results = leaves.filter_map do |goal|
                  dispatch = engine.dispatch_leaf(goal_id: goal.id, dispatcher: dispatcher)
                  { goal_id: goal.id, dispatch: dispatch } if dispatch
                end
                dispatched_count = results.count { |r| r[:dispatch][:dispatched] }
                log.debug "[goal_management] dispatch_leaf_goals dispatched=#{dispatched_count} total=#{results.size}"
                { success: true, dispatched: dispatched_count, total: results.size, results: results }
              end

              def update_goal_from_task(task_id:, status:, result: nil, runner_class: nil, **)
                engine.update_from_task_event(task_id: task_id, status: status, result: result, runner_class: runner_class)
              end

              def start_feedback_listener(**)
                feedback_listener.start_listening
                { success: true, listening: feedback_listener.listening? }
              end

              private

              def engine
                @engine ||= Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::GoalEngine.new
              end

              def feedback_listener
                @feedback_listener ||= Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::FeedbackListener.new(engine: engine)
              end
            end
          end
        end
      end
    end
  end
end
