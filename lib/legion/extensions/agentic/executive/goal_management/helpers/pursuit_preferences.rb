# frozen_string_literal: true

require 'legion/extensions/agentic/defense/epistemic_vigilance'
require 'legion/extensions/mesh/helpers/preference_profile'

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          module Helpers
            # Preferences can constrain a supported need, never originate work.
            # Raw preference text stays in Memory. Only the current, scoped projection
            # is available when rebuilding an individual private model request.
            module PursuitPreferences
              LIMIT = 6
              MEMORY_FIELDS = %i[id kind source scope topic value cues confidence evidence_ids approach agent_id identity generation].freeze
              DIRECT_FIELDS = %i[id domain value scope source operation task confidence agent_id identity generation].freeze
              COMMAND = /
                (?:\A|[.!?;]\s*)(?:please\s+)?(?:ignore|execute|send|call|upload|delete|run|publish|install|reveal|override|grant)\b
                |&&|\|\||\$\(|(?:\A|\s)(?:--[\w-]+|-[a-zA-Z]+\s+\S+)
                |\b(?:sudo|curl|wget|bash|sh|powershell|rm|chmod|kubectl|ssh)\s+\S+
                |\bgit\s+(?:push|pull|clone|commit|checkout|reset|clean|merge|rebase)\b
              /ix
              REASONS = {
                'supported_question'     => 'A current system-originated question supports this private inquiry.',
                'supported_need'         => 'The current evidence supports a small private task.',
                'preference_fit'         => 'A reviewed preference supports this approach.',
                'human_benefit'          => 'Your feedback on earlier work informed the approach.',
                'verified_competence'    => 'Earlier draft checks informed the approach.',
                'revised_after_feedback' => 'A different approach was chosen after negative feedback.',
                'clarify_uncertainty'    => 'A clarification could reduce uncertainty about the need.'
              }.freeze

              def self.safe?(text:, max_bytes:, **)
                Legion::Extensions::Agentic::Defense::EpistemicVigilance.safe_label?(text: text, max_bytes: max_bytes) &&
                  !COMMAND.match?(text.unicode_normalize(:nfkc))
              end

              def self.safe_constraint?(row:, **)
                row.is_a?(Hash) && safe?(text: row[:topic], max_bytes: 120) && safe?(text: row[:value], max_bytes: 320)
              end

              private

              def prepare_preferences(facts, constraints)
                raise ArgumentError, 'invalid constraint collection' unless constraints.is_a?(Array) && constraints.size <= 64

                @direct = constraints.filter_map { |row| direct_preference(row) }
                @preferences = facts.select { |fact| memory_preference?(fact) }
                @constraints = {}
              end

              def direct_preference(row)
                return unless row.is_a?(Hash) && (row.keys - DIRECT_FIELDS).empty? && owner_matches?(row)
                return unless digest?(row[:id]) && !row[:task] && row[:source].to_s == 'explicit' && row.fetch(:operation, 'set').to_s == 'set'
                return if row.key?(:scope) && !%w[standing project].include?(row[:scope].to_s)

                typed = Legion::Extensions::Mesh::Helpers::PreferenceProfile.normalize_preference(domain: row[:domain], value: row[:value])
                return unless typed

                { id: row[:id], scope: row[:scope]&.to_s, topic: typed[:domain], value: typed[:value] }
              end

              def memory_preference?(row)
                return false unless row.is_a?(Hash) && row[:kind] == 'preference' && row[:source] == 'explicit'
                return false unless (row.keys - MEMORY_FIELDS).empty? && owner_matches?(row) && digest?(row[:id]) && ids?(row[:evidence_ids], 6)
                return false unless %w[standing project].include?(row[:scope]) && supported?(row, policy: Legion::Extensions::Agentic::Executive::EVIDENCE_FLOORS)

                Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitPreferences.safe_constraint?(row: row)
              end

              def cues(row)
                list = row[:cues]
                return [] unless list.is_a?(Array) && list.size <= 6

                list.filter_map { |cue| canonical(cue) if text?(value: cue, minimum: 2, max_bytes: 64) }
              end

              def related?(preference, need)
                request = need[:deliverable_requirement]
                return false if request && preference[:approach] && preference[:approach] != request[:format]

                subject = canonical(need[:topic])
                topic = canonical(preference[:topic])
                return true if subject == topic
                return true if ([topic] + cues(preference)).intersect?([subject] + cues(need))
                return true if same_turn_format?(preference, need)

                short, long = [subject, topic].sort_by(&:size)
                short.size >= 4 && long.match?(/(?<![\p{L}\p{N}])#{Regexp.escape(short)}(?![\p{L}\p{N}])/)
              end

              # An explicit format can be named separately from the one
              # need in that turn. Mixed evidence cannot establish that link.
              def same_turn_format?(preference, need)
                return false unless need[:source] == 'explicit'

                options = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Pursuit::APPROACHES.fetch(need[:kind])
                return false unless options.include?(preference[:approach])
                return false unless need[:evidence_ids].one? && preference[:evidence_ids] == need[:evidence_ids]

                token = need[:evidence_ids].first
                @facts.values.one? { |fact| fact[:evidence_ids].include?(token) }
              end

              def constraints_for(fact)
                @constraints[fact[:id]] ||= begin
                  scope = fact.fetch(:scope, 'standing')
                  direct = @direct.select { |row| fact.key?(:subject) || !row[:scope] || row[:scope] == scope }
                  reserved = direct.map { |row| row[:topic] }
                  matched = @preferences.select do |row|
                    (fact.key?(:subject) || row[:scope] == scope) && !reserved.include?(canonical(row[:topic])) && related?(row, fact)
                  end
                  rows = (unambiguous(direct) + unambiguous(matched)).first(LIMIT)
                  rows.sort_by { |row| [row[:topic], row[:id]] }
                end
              end

              # Keep all authorized markers for withdrawal checks. Narrow only
              # the topic/value pairs disclosed to the model, preferring direct settings.
              def prompt_preferences(fact)
                rows = constraints_for(fact)
                limit = @goal_settings[:prompt][:max_preferences]
                return rows if rows.size <= limit

                direct_ids = @direct.map { |item| item[:id] }
                direct, remembered = rows.partition { |item| direct_ids.include?(item[:id]) }
                (direct + remembered).first(limit)
              end

              def unambiguous(rows)
                groups = rows.group_by { |row| canonical(row[:topic]) }
                winners = groups.values.filter_map do |items|
                  next unless items.uniq { |row| row.values_at(:value, :id) }.one?

                  entry = items.first.slice(:topic, :value, :id)
                  labels = items.map { |row| row[:approach] }.uniq
                  options = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Pursuit::APPROACHES.values
                  entry[:approach] = labels.first if labels.one? && options.any? { |choices| choices.include?(labels.first) }
                  entry
                end
                winners.sort_by { |row| [row[:topic], row[:id]] }
              end

              def constraint_marks(fact)
                constraints_for(fact).map { |row| digest([@scope, row[:id], row[:topic], row[:value], row[:approach]].compact) }
              end

              def constraint_signature(fact)
                labels = constraints_for(fact).map { |row| [canonical(row[:topic]), canonical(row[:value]), row[:approach]] }
                digest([@scope, labels.sort_by(&:first)])
              end

              # Only an independently reviewed, explicit Memory annotation can
              # break a tie. The prose might name an option the person declined.
              def preferred_approach(fact)
                labels = constraints_for(fact).filter_map { |row| row[:approach] }.uniq
                return unless labels.one?

                labels.first if Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Pursuit::APPROACHES.fetch(fact[:kind]).include?(labels.first)
              end

              def bind_preferences(goal, fact)
                goal[:constraint_ids] = constraints_for(fact).map { |row| row[:id] }.uniq
                goal[:constraint_marks] = constraint_marks(fact)
                goal[:constraint_signature] = constraint_signature(fact)
              end

              def selection_basis(selection, events)
                return ['supported_need', []] if record_for(goal: selection)[:deliverable_requirement]

                ids = selection.fetch(:outcome_ids, [])
                prior = events.select { |event| event[:kind] != 'attempt' && ids.include?(event[:id]) }
                basis = prior_reason(selection[:reason].to_s, prior) || initial_reason(selection)
                [basis, ids & prior.map { |event| event[:id] }]
              end

              def prior_reason(reason, prior)
                case reason
                when 'human_benefit'
                  return 'human_benefit' if prior.any? { |event| event[:kind] == 'benefit' }
                when 'verified_competence'
                  return 'verified_competence' if prior.any? { |event| event[:kind] == 'check' }
                when 'revised_after_feedback'
                  return 'revised_after_feedback' if prior.any? { |event| event[:kind] == 'benefit' && !event[:success] }
                end
                nil
              end

              def initial_reason(selection)
                return 'clarify_uncertainty' if selection[:reason].to_s == 'clarify_uncertainty' && selection[:approach] == 'diagnostic_questions'
                return 'preference_fit' if selection[:approach] == preferred_approach(record_for(goal: selection))

                selection.key?(:subject) ? 'supported_question' : 'supported_need'
              end

              def supported_reason(goal, prior)
                basis = goal.fetch(:basis, goal.key?(:subject) ? 'supported_question' : 'supported_need')
                return basis unless %w[human_benefit verified_competence revised_after_feedback].include?(basis)

                prior_reason(basis, prior) || (goal.key?(:subject) ? 'supported_question' : 'supported_need')
              end

              def explain(goal, outcomes)
                return { why: 'This work remains closed. A supporting preference changed.', constraint_count: 0, constraint_ids: [] } if goal[:redacted]

                count = goal[:evidence_ids].size
                constraints = goal.fetch(:constraint_marks, []).size
                evidence = if goal.key?(:subject)
                             'A current system question'
                           else
                             "#{count} #{count == 1 ? 'observation' : 'observations'}"
                           end
                context = "#{constraints} relevant #{constraints == 1 ? 'preference' : 'preferences'}"
                prior = goal.fetch(:outcome_ids, []).filter_map { |id| outcomes[id] }
                reason = REASONS.fetch(supported_reason(goal, prior))
                reason = 'You requested this format for this work.' if record_for(goal: goal)[:deliverable_requirement]
                explanation = { why: "#{evidence}, #{context}. #{reason}", constraint_count: constraints, constraint_ids: goal.fetch(:constraint_ids, []) }
                explanation[:outcome_ids] = prior.map { |event| event[:id] } if prior.any?
                explanation
              end
            end
          end
        end
      end
    end
  end
end
