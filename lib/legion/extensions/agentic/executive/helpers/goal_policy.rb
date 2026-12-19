# frozen_string_literal: true

require 'legion/settings'
require 'legion/settings/helper'
require 'legion/settings/deep_merge'
require 'legion/extensions/agentic/executive/settings'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Helpers
          module GoalPolicy
            extend Legion::Settings::Helper

            class << self
              # A standalone client can run before the host merges extension defaults.
              def current(**)
                options = Legion::Extensions::Agentic::Executive.default_settings
                configured = settings
                raise ArgumentError, 'executive settings must be a hash' unless configured.is_a?(Hash)

                defaults = options[:goal_management]
                policy = Legion::Settings::DeepMerge.merge_defaults(defaults: options, settings: configured)[:goal_management]
                raise ArgumentError, 'goal_management must be a hash' unless policy.is_a?(Hash)

                validate_priorities(policy: policy, defaults: defaults)
                validate_limits(policy: policy, defaults: defaults)
                validate_prompt(prompt: policy[:prompt])
                policy[:base_priority].freeze
                defaults[:stop_words].freeze
                policy[:stop_words] = stop_words(words: policy[:stop_words], baseline: defaults[:stop_words])
                # A stricter admission policy cannot erase a verified record or
                # release its withdrawal marker when replaying the same evidence.
                policy[:baseline] = defaults.slice(:min_explicit_confidence, :min_inferred_confidence, :min_inferred_evidence, :stop_words).freeze
                policy.freeze
              end

              private

              def validate_priorities(policy:, defaults:)
                weights = policy[:base_priority]
                unless weights.is_a?(Hash) && (weights.keys - defaults[:base_priority].keys).empty?
                  raise ArgumentError, 'goal_management.base_priority must name supported goal kinds'
                end

                weights.each { |kind, value| score!(key: kind, value: value) }
                %i[explicit_priority support_boost].each { |key| score!(key: key, value: policy[key]) }
                %i[min_explicit_confidence min_inferred_confidence].each do |key|
                  score!(key: key, value: policy[key], minimum: defaults[key])
                end
              end

              def score!(key:, value:, minimum: 0)
                return if (value.is_a?(Float) || value.is_a?(Integer)) && value.finite? && value.between?(minimum, 1)

                raise ArgumentError, "goal_management.#{key} must be a finite number in #{minimum}..1"
              end

              def validate_limits(policy:, defaults:)
                # The persisted formats allow eight supporting votes, 64 source IDs
                # and sixteen goals. Only the operating limits can be changed.
                limits = {
                  min_support: 2..8, min_inferred_evidence: 2..64, max_waiting: 1..16,
                  max_open: 1..16, max_closed: 1..16, max_evidence: 2..8,
                  candidate_limit: 1..defaults[:candidate_limit], attempt_limit: 3..defaults[:attempt_limit], retry_seconds: 1..
                }
                limits.each do |key, range|
                  next if policy[key].is_a?(Integer) && range.cover?(policy[key])

                  raise ArgumentError, "goal_management.#{key} must be an integer in #{range}"
                end
                return if policy[:min_support] <= policy[:max_evidence]

                raise ArgumentError, 'goal_management.min_support exceeds max_evidence'
              end

              def validate_prompt(prompt:)
                ceilings = Legion::Extensions::Agentic::Executive::PROMPT_CEILINGS
                raise ArgumentError, 'goal_management.prompt must be a hash of supported limits' unless prompt.is_a?(Hash) && (prompt.keys - ceilings.keys).empty?

                minimums = { max_preferences: 0, title_characters: 3, body_bytes: 24, item_bytes: 28, list_items: 1,
                             detail_characters: 8, list_item_characters: 8 }
                minimums.each do |key, minimum|
                  next if prompt[key].is_a?(Integer) && prompt[key].between?(minimum, ceilings.fetch(key))

                  raise ArgumentError, "goal_management.prompt.#{key} must be an integer in #{minimum}..#{ceilings.fetch(key)}"
                end

                # Each side must leave space for the other field and the newline.
                prompt[:title_characters] = [prompt[:title_characters], prompt[:item_bytes] - minimums[:body_bytes] - 1].min
                prompt[:body_bytes] = [prompt[:body_bytes], prompt[:item_bytes] - minimums[:title_characters] - 1].min
                prompt.freeze
              end

              def stop_words(words:, baseline:)
                raise ArgumentError, 'goal_management.stop_words must be an array' unless words.is_a?(Array)

                additions = (words - baseline).map do |word|
                  unless word.is_a?(String) && word.valid_encoding? && (word.encoding == Encoding::UTF_8 || word.ascii_only?) &&
                         word.bytesize <= 64 && word.match?(/\A[\p{L}\p{M}\p{N}]+\z/)
                    raise ArgumentError, 'goal_management.stop_words must contain UTF-8 words of 1 to 64 bytes'
                  end

                  word.encode(Encoding::UTF_8).unicode_normalize(:nfkc).downcase(:fold).unicode_normalize(:nfd).gsub(/\p{Mn}/, '').unicode_normalize(:nfc)
                end
                (baseline | additions).to_set.freeze
              end
            end
          end
        end
      end
    end
  end
end
