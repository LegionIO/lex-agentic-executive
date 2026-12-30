# frozen_string_literal: true

require 'legion/extensions/agentic/executive/goal_management/helpers/pursuit_snapshot'

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          module Helpers
            # The working list owns plans and drafts. A tried approach can
            # outlive the work only while its exact scoped need remains.
            module PursuitHistory
              private

              def graded
                @state.fetch(:graded, [])
              end

              def held?(goal)
                @held_ids.intersect?([goal[:id], goal[:need_id], *goal[:constraint_ids]])
              end

              def retire_work(goal)
                # A blocked draft is a real attempt with no grade. Keeping
                # it prevents a later revision from calling it untried.
                if goal[:history].any? && !withheld_details?(goal)
                  entry = goal.slice(*Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitSnapshot::GRADED_KEYS, :subject)
                  (@state[:graded] ||= []) << entry if reconcile_grade(entry)
                end
                remove(goal)
              end

              # A fresh explicit observation can move the first observation
              # out of Memory's evidence window. Only a direct rating survives
              # on the same durable need ID and fingerprint, never its draft.
              def renewed_judgment?(goal, fact)
                return false if goal.key?(:subject)

                # Older snapshots lack explicit_need. A single observation
                # could never support an inferred goal.
                explicit = goal[:explicit_need] || goal[:evidence_ids].one?
                explicit && fact[:source] == 'explicit' && %w[helpful unhelpful].include?(goal[:outcome])
              end

              def reconcile_grade(group)
                fact = record_for(goal: group)
                return false unless fact && group[:source] == fingerprint(fact)

                if (group[:evidence_ids] - fact[:evidence_ids]).any?
                  return false unless renewed_judgment?(group, fact)

                  group[:explicit_need] = true
                  group[:evidence_ids] = fact[:evidence_ids]
                end
                return true if (group.fetch(:constraint_marks, []) - constraint_marks(fact)).empty?
                return false unless %w[helpful unhelpful].include?(group[:outcome])

                group.delete(:constraint_marks)
                group.delete(:constraint_ids)
                true
              end

              # Bound storage on every stage, including checks and feedback
              # that arrive after the most recent adoption. Keep groups whole.
              def trim_grades
                return unless @state.key?(:graded)

                limits = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitSnapshot
                remaining = limits::MAX_HISTORY - @state[:goals].sum { |goal| goal[:history].size }
                graded.sort_by! { |group| group[:history].last[:order] }
                graded.shift while graded.size > limits::MAX_GOALS || graded.sum { |group| group[:history].size } > remaining
                @state.delete(:graded) if graded.empty?
              end

              def remove_grade(event)
                group = graded.find { |row| row[:id] == event[:goal_id] }
                return :stale_event unless group && event[:stage].to_s == 'feedback'
                return :invalid_event unless human?(event)
                return :stale_event unless %w[forgotten cancelled].include?(event[:outcome].to_s)
                return :stale_event if event[:revision] && group[:receipts].size + 1 != event[:revision]

                graded.delete(group)
                @changed = true
                event[:outcome].to_sym
              end

              def reconcile_references
                known = (graded + @state[:goals]).flat_map { |goal| goal[:history] }.to_h { |event| [event[:id], event] }
                @state[:goals].each do |goal|
                  next unless goal[:outcome_ids]

                  refs = goal[:outcome_ids].select! { |id| known.key?(id) }
                  next unless refs

                  goal[:basis] = supported_reason(goal, refs.map { |id| known[id] })
                  goal.delete(:outcome_ids) if refs.empty?
                end
              end

              def visible_history?(goal)
                fact = record_for(goal: goal)
                !held?(goal) && !withheld_details?(goal) && admitted_record?(fact) && (goal[:evidence_ids] - supporting_ids(fact: fact)).empty?
              end

              def history
                rows = graded.last(@goal_settings[:max_prior_grades]) + @state[:goals]
                events = rows.select { |goal| visible_history?(goal) }.flat_map do |goal|
                  goal[:history].map do |event|
                    if event[:kind] == 'attempt'
                      event.merge(scope: @scope, domain: goal.key?(:subject) ? goal[:subject][:domain] : @state[:domain], focus: goal[:focus],
                                  need_id: goal[:need_id], approach: goal[:approach])
                    else
                      event.merge(scope: @scope, source: event[:kind] == 'benefit' ? 'human' : 'verified')
                    end
                  end
                end
                events.sort_by { |item| item[:order] }.map { |item| item.except(:order) }
              end
            end
          end
        end
      end
    end
  end
end
