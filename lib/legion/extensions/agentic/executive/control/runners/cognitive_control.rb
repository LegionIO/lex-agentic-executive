# frozen_string_literal: true

require 'legion/logging'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Control
          module Runners
            module CognitiveControl
              include Legion::Logging::Helper
              include Legion::Extensions::Agentic::Executive::Control::Helpers::Constants
              include Legion::Extensions::Helpers::Lex if defined?(Legion::Extensions::Helpers::Lex)

              def set_control_goal(description:, domain: :general, priority: 0.5, **)
                goal = controller.set_goal(description: description, domain: domain, priority: priority)
                log.debug { "[control] action=set_control_goal accepted=#{!goal.nil?}" }
                return { success: false, reason: :limit_reached } unless goal

                { success: true, goal_id: goal.id, priority: goal.priority }
              end

              def advance_control_goal(goal_id:, amount: 0.1, **)
                result = controller.advance_goal(goal_id: goal_id, amount: amount)
                log.debug { "[control] action=advance_control_goal found=#{!result.nil?}" }
                return { success: false, reason: :not_found } unless result

                { success: true, goal_id: goal_id, progress: result.round(4) }
              end

              def suspend_control_goal(goal_id:, **)
                controller.suspend_goal(goal_id: goal_id)
                log.debug { '[control] action=suspend_control_goal status=requested' }
                { success: true, goal_id: goal_id }
              end

              def evaluate_control(conflict: false, error: false, novelty: false, **)
                result = controller.evaluate_control_demand(conflict: conflict, error: error, novelty: novelty)
                log.debug { "[control] action=evaluate_control mode=#{result[:mode]}" }
                { success: true }.merge(result)
              end

              def current_control_mode(**)
                result = { success: true, mode: controller.current_mode, should_override: controller.should_override?,
                           should_control: controller.should_control? }
                log.debug { "[control] action=current_control_mode override=#{result[:should_override]} control=#{result[:should_control]}" }
                result
              end

              def active_control_goals(**)
                goals = controller.active_goals
                log.debug { "[control] action=active_control_goals count=#{goals.size}" }
                { success: true, goals: goals, count: goals.size }
              end

              def top_control_goal(**)
                goal = controller.top_goal
                log.debug { "[control] action=top_control_goal found=#{!goal.nil?}" }
                return { success: false, reason: :no_active_goals } unless goal

                { success: true }.merge(goal)
              end

              def update_cognitive_control(**)
                before = controller.current_mode
                result = controller.tick
                log.debug { "[control] action=tick previous=#{before} mode=#{result[:mode]}" } if result[:mode] != before
                { success: true }.merge(result)
              end

              def cognitive_control_stats(**)
                stats = controller.to_h
                log.debug { "[control] action=cognitive_control_stats goals=#{stats[:goal_count]} active=#{stats[:active_goals]}" }
                { success: true }.merge(stats)
              end

              private

              def controller
                @controller ||= Legion::Extensions::Agentic::Executive::Control::Helpers::Controller.new
              end
            end
          end
        end
      end
    end
  end
end
