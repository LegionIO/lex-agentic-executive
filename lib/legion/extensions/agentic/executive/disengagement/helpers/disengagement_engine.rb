# frozen_string_literal: true

require 'legion/extensions/agentic/executive/settings'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Disengagement
          # Creates state for goal investment, progress and disengagement when a receiving client or runner first needs it.
          module Helpers
            # Constructs receiver-owned faculty state lazily and preserves client injection.
            def engine
              @engine ||= Legion::Extensions::Agentic::Executive::Disengagement::Helpers::DisengagementEngine.new
            end

            # Assesses goal investment and manages deliberate disengagement.
            class DisengagementEngine
              include Legion::Extensions::Agentic::Executive::Disengagement::Helpers::Constants

              def initialize
                @goals = {}
              end

              def create_goal(label:, domain:, **)
                limit = Legion::Extensions::Agentic::Executive.settings[:disengagement][:max_goals]
                raise ArgumentError, 'disengagement.max_goals must be a nonnegative integer' unless limit.is_a?(Integer) && !limit.negative?

                needed = @goals.size - limit + 1
                disengaged_goals.first(needed).each { |goal| @goals.delete(goal.id) } if needed.positive?
                return nil if @goals.size >= limit

                goal = Legion::Extensions::Agentic::Executive::Disengagement::Helpers::Goal.new(label: label, domain: domain)
                @goals[goal.id] = goal
                goal
              end

              def check_progress(goal_id:, new_progress:, effort:, **)
                goal = fetch_goal!(goal_id)
                goal.check_progress!(new_progress: new_progress, effort: effort)
              end

              def assess_goal(goal_id:, **)
                goal = fetch_goal!(goal_id)
                {
                  id:                   goal.id,
                  label:                goal.label,
                  domain:               goal.domain,
                  state:                goal.state,
                  progress:             goal.progress.round(4),
                  investment:           goal.investment.round(4),
                  stalled:              goal.stalled?,
                  recommend_disengage:  goal.recommend_disengage?,
                  disengagement_score:  goal.disengagement_score.round(4),
                  sunk_cost_resistance: goal.sunk_cost_resistance.round(4),
                  opportunity_cost:     goal.opportunity_cost_estimate.round(4)
                }
              end

              def disengage_goal(goal_id:, reason:, **)
                unless Legion::Extensions::Agentic::Executive::Disengagement::Helpers::Constants::DISENGAGE_REASONS.include?(reason.to_sym)
                  raise ArgumentError,
                        "invalid reason: #{reason.inspect}, must be one of #{Legion::Extensions::Agentic::Executive::Disengagement::Helpers::Constants::DISENGAGE_REASONS}"
                end

                goal = fetch_goal!(goal_id)
                goal.disengage!(reason: reason)
                goal
              end

              def stalled_goals
                @goals.values.select(&:stalled?)
              end

              def active_goals
                @goals.values.select { |g| g.state == :active }
              end

              def disengaged_goals
                @goals.values.select { |g| g.state == :disengaged }
              end

              def goals_by_domain(domain:, **)
                @goals.values.select { |g| g.domain == domain }
              end

              def most_invested(limit: 5, **)
                @goals.values.sort_by { |g| -g.investment }.first(limit)
              end

              def highest_disengage_score(limit: 5, **)
                @goals.values.sort_by { |g| -g.disengagement_score }.first(limit)
              end

              def decay_all
                active_goals.each do |goal|
                  new_progress = (goal.progress - Legion::Extensions::Agentic::Executive::Disengagement::Helpers::Constants::DECAY_RATE).clamp(0.0, 1.0)
                  goal.check_progress!(new_progress: new_progress, effort: 0.0)
                end
              end

              def to_h
                {
                  total_goals:      @goals.size,
                  active_goals:     active_goals.size,
                  stalled_goals:    stalled_goals.size,
                  disengaged_goals: disengaged_goals.size
                }
              end

              def fetch_goal!(goal_id)
                @goals.fetch(goal_id) { raise ArgumentError, "Unknown goal_id: #{goal_id}" }
              end
            end
          end
        end
      end
    end
  end
end
