# frozen_string_literal: true

require 'legion/logging'

require 'legion/extensions/agentic/executive/disengagement/helpers/constants'
require 'legion/extensions/agentic/executive/disengagement/helpers/goal'
require 'legion/extensions/agentic/executive/disengagement/helpers/disengagement_engine'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Disengagement
          module Runners
            # Local callable operations for goal investment, progress and disengagement.
            module CognitiveDisengagement
              include Legion::Logging::Helper
              include Legion::Extensions::Agentic::Executive::Disengagement::Helpers
              include Legion::Extensions::Helpers::Lex if Legion::Extensions.const_defined?(:Helpers) &&
                                                          Legion::Extensions::Helpers.const_defined?(:Lex)

              def create_disengagement_goal(label:, domain:, **)
                goal = engine.create_goal(label: label, domain: domain)
                unless goal
                  log.debug { '[disengagement] action=create_disengagement_goal status=refused reason=limit_reached' }
                  return { success: false, reason: :limit_reached }
                end

                log.debug { '[disengagement] action=create_disengagement_goal status=accepted' }
                { success: true, goal: goal.to_h }
              end

              def check_goal_progress(goal_id:, new_progress:, effort: 0.1, **)
                delta = engine.check_progress(goal_id: goal_id, new_progress: new_progress, effort: effort)
                log.debug { '[disengagement] action=check_goal_progress status=accepted' }
                { success: true, goal_id: goal_id, delta: delta }
              rescue ArgumentError => e
                handle_exception(e, level: :warn, operation: :check_goal_progress)
                { success: false, error: e.message }
              end

              def assess_goal_disengagement(goal_id:, **)
                assessment = engine.assess_goal(goal_id: goal_id)
                log.debug { '[disengagement] action=assess_goal_disengagement status=accepted' }
                { success: true, assessment: assessment }
              rescue ArgumentError => e
                handle_exception(e, level: :warn, operation: :assess_goal_disengagement)
                { success: false, error: e.message }
              end

              def disengage_from_goal(goal_id:, reason:, **)
                goal = engine.disengage_goal(goal_id: goal_id, reason: reason)
                log.debug { '[disengagement] action=disengage_from_goal status=accepted' }
                { success: true, goal: goal.to_h }
              rescue ArgumentError => e
                handle_exception(e, level: :warn, operation: :disengage_from_goal)
                { success: false, error: e.message }
              end

              def stalled_goals_report(**)
                goals = engine.stalled_goals
                log.debug { "[disengagement] action=stalled_goals_report count=#{goals.size}" }
                { success: true, goals: goals.map(&:to_h), count: goals.size }
              end

              def active_goals_report(**)
                goals = engine.active_goals
                log.debug { "[disengagement] action=active_goals_report count=#{goals.size}" }
                { success: true, goals: goals.map(&:to_h), count: goals.size }
              end

              def most_invested_goals(limit: 5, **)
                goals = engine.most_invested(limit: limit)
                log.debug { "[disengagement] action=most_invested_goals count=#{goals.size}" }
                { success: true, goals: goals.map(&:to_h), count: goals.size }
              end

              def highest_disengage_candidates(limit: 5, **)
                goals = engine.highest_disengage_score(limit: limit)
                log.debug { "[disengagement] action=highest_disengage_candidates count=#{goals.size}" }
                { success: true, goals: goals.map(&:to_h), count: goals.size }
              end

              def update_cognitive_disengagement(**)
                engine.decay_all
                stats = engine.to_h
                log.debug { "[disengagement] action=decay active=#{stats[:active_goals]}" } if stats[:active_goals].positive?
                { success: true, stats: stats }
              end

              def cognitive_disengagement_stats(**)
                stats = engine.to_h
                log.debug { "[disengagement] action=cognitive_disengagement_stats goals=#{stats[:total_goals]} stalled=#{stats[:stalled_goals]}" }
                { success: true, stats: stats }
              end
            end
          end
        end
      end
    end
  end
end
