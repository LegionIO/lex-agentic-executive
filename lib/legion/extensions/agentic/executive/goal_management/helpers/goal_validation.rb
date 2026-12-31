# frozen_string_literal: true

require 'legion/extensions/agentic/executive/settings'

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          module Helpers
            # Validate a complete set of inputs without modifying the caller's values.
            module GoalValidation
              class << self
                def validate!(values:, **)
                  raise ArgumentError, 'goal_management must be a hash' unless values.is_a?(Hash)

                  validate_priorities(values: values)
                  validate_limits(values: values)
                  validate_research(policy: values[:research])
                  validate_prompt(prompt: values[:prompt])
                  validate_words(words: values[:stop_words])
                  true
                end

                def validate_research(policy:, **)
                  raise ArgumentError, 'goal_management.research.enabled must be boolean' unless policy.is_a?(Hash) && [true, false].include?(policy[:enabled])

                  switches!(field: :tools, values: policy[:tools], names: Legion::Extensions::Agentic::Executive::RESEARCH_OPERATIONS.keys)
                  switches!(field: :stages, values: policy[:stages], names: %i[plan work verify])

                  %i[max_rounds max_turns_per_goal max_items question_characters max_output_tokens max_elapsed_seconds evidence_bytes plexus_turns].each do |key|
                    next if policy[key].is_a?(Integer) && policy[key].positive?

                    raise ArgumentError, "goal_management.research.#{key} must be a positive integer"
                  end
                  raise ArgumentError, 'goal_management.research.plexus_turns needs at least two turns' if policy[:plexus_turns] < 2
                  raise ArgumentError, 'goal_management.research.max_turns_per_goal exceeds the 128-event snapshot' if policy[:max_turns_per_goal] > 128
                end

                def switches!(field:, values:, names:, **)
                  return if values.is_a?(Hash) && values.size == names.size && (values.keys - names).empty? && values.values.all? { |v| [true, false].include?(v) }

                  raise ArgumentError, "goal_management.research.#{field} must specify boolean grants for supported options"
                end

                def validate_priorities(values:, **)
                  weights = values[:base_priority]
                  unless weights.is_a?(Hash) && weights.size == 4 && (weights.keys - %i[inquiry preparation prevention skill_gap]).empty?
                    raise ArgumentError, 'goal_management.base_priority must name supported goal kinds'
                  end

                  weights.each { |kind, value| score!(key: kind, value: value) }
                  %i[explicit_priority support_boost].each { |key| score!(key: key, value: values[key]) }
                  %i[min_explicit_confidence min_inferred_confidence].each do |key|
                    score!(key: key, value: values[key], minimum: Legion::Extensions::Agentic::Executive::EVIDENCE_FLOORS[key])
                  end
                end

                def score!(key:, value:, minimum: 0, **)
                  return if (value.is_a?(Float) || value.is_a?(Integer)) && value.finite? && value.between?(minimum, 1)

                  raise ArgumentError, "goal_management.#{key} must be a finite number in #{minimum}..1"
                end

                def validate_limits(values:, **)
                  # The persisted formats allow eight supporting votes, 64 source IDs
                  # and sixteen goals. Only the operating limits can be changed.
                  limits = {
                    min_support: 2..8, min_inferred_evidence: 2..64, max_waiting: 1..16,
                    max_open: 1..16, max_closed: 1..16, max_prior_grades: 0..16, max_evidence: 2..8,
                    candidate_limit: 1..32, attempt_limit: 3..12, retry_seconds: 1..
                  }
                  limits.each do |key, range|
                    next if values[key].is_a?(Integer) && range.cover?(values[key])

                    raise ArgumentError, "goal_management.#{key} must be an integer in #{range}"
                  end
                  return if values[:min_support] <= values[:max_evidence]

                  raise ArgumentError, 'goal_management.min_support exceeds max_evidence'
                end

                def validate_prompt(prompt:, **)
                  ceilings = Legion::Extensions::Agentic::Executive::PROMPT_CEILINGS
                  raise ArgumentError, 'goal_management.prompt must be a hash of supported limits' unless prompt.is_a?(Hash) && (prompt.keys - ceilings.keys).empty?

                  minimums = { max_preferences: 0, title_characters: 3, body_bytes: 24, item_bytes: 28, list_items: 1,
                               detail_characters: 8, list_item_characters: 8 }
                  minimums.each do |key, minimum|
                    next if prompt[key].is_a?(Integer) && prompt[key].between?(minimum, ceilings.fetch(key))

                    raise ArgumentError, "goal_management.prompt.#{key} must be an integer in #{minimum}..#{ceilings.fetch(key)}"
                  end
                end

                def validate_words(words:, **)
                  raise ArgumentError, 'goal_management.stop_words must be an array' unless words.is_a?(Array)

                  words.each do |word|
                    next if word.is_a?(String) && word.bytesize <= 64 && word.valid_encoding? &&
                            (word.encoding == Encoding::UTF_8 || word.ascii_only?) && word.match?(/\A[\p{L}\p{M}\p{N}]+\z/)

                    raise ArgumentError, 'goal_management.stop_words must contain UTF-8 words of 1 to 64 bytes'
                  end
                end
              end
            end
          end
        end
      end
    end
  end
end
