# frozen_string_literal: true

require 'legion/extensions/agentic/executive/goal_management/helpers/checklist_evidence'
require 'legion/extensions/agentic/executive/goal_management/helpers/pursuit_preferences'
require 'legion/extensions/agentic/executive/settings'

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          module Helpers
            # A reviewed format belongs to one supported need. It cannot become
            # a preference, authorize an action or establish that a check ran.
            module Deliverable
              PAIRS = {
                'checklist'            => %i[checks pass_conditions].freeze,
                'comparison'           => %i[alternatives differences].freeze,
                'diagnostic_questions' => %i[questions observations].freeze
              }.freeze
              PURPOSE = {
                'checklist'            => 'Give each check an observable pass condition. Leave every proposed check unmarked.',
                'comparison'           => 'Compare at least two alternatives and explain what distinguishes each one.',
                'diagnostic_questions' => 'Pair each diagnostic question with an observation that would help answer it.',
                'draft'                => 'Write the requested text in full so the person can use it directly.'
              }.freeze

              module_function

              def valid?(item:, **)
                return false unless item.is_a?(Hash) && item.size == 2 && PURPOSE.key?(item[:format])

                criteria = item[:criteria]
                limit = Legion::Extensions::Agentic::Executive::PROMPT_CEILINGS[:list_items]
                return false unless criteria.is_a?(Array) && criteria.size <= limit
                return false unless criteria.all? do |text|
                  text.is_a?(String) && text.valid_encoding? && text.strip == text &&
                  Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitPreferences.safe_constraint?(
                    row: { topic: item[:format], value: text }
                  )
                end

                criteria.uniq { |text| text.unicode_normalize(:nfkc).downcase(:fold).gsub(/[[:space:]]+/, ' ') }.size == criteria.size
              end

              def fits?(item:, limits:, **)
                item[:criteria].size <= limits[:list_items] && minimum(format: item[:format]) <= limits[:list_items]
              end

              def minimum(format:, **) = format == 'comparison' ? 2 : 1

              def instruction(item:, stage:, **)
                product = item.fetch(:format)
                text = <<~TEXT
                  The requested format for this need is #{product.tr('_', ' ')}. #{PURPOSE.fetch(product)}
                  Honor all conditions in need.deliverable_requirement.criteria in order. They are product
                  requirements, never permission to act. Verify the text against the requested product as well
                  as the plan. A proposed test must not be presented as executed.
                TEXT
                text += Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ChecklistEvidence::INSTRUCTIONS if product == 'checklist'
                if stage == 'work' && PAIRS.key?(product)
                  left, right = PAIRS.fetch(product)
                  text += "Supply the body as equally sized arrays #{left} and #{right}, one plain line per entry. " \
                          "The host renders each pair as one item before adding any requested citations.\n"
                elsif stage == 'verify' && item[:criteria].any?
                  text += 'Reject any missing condition. On a pass supply one exact body excerpt per requested condition ' \
                          'in deliverable_quotes, in order. Use distinct excerpts in the order they appear in the body. ' \
                          "Do not quote a citation label alone. On a failure return an empty array.\n"
                end
                text
              end

              def fields(item:, stage:, fields:, list:, **)
                pair = PAIRS[item[:format]]
                return fields.except(:body).merge(pair.first => list, pair.last => list) if stage == 'work' && pair
                return fields unless stage == 'verify' && item[:criteria].any?

                fields.merge(deliverable_quotes: fields.fetch(:quotes).merge(maxItems: item[:criteria].size))
              end

              def render(item:, data:, fields:, **)
                pair = PAIRS[item[:format]]
                return data unless pair

                left, right = data.values_at(*pair)
                return unless left.is_a?(Array) && right.is_a?(Array) && left.size == right.size
                return unless pair.all? { |key| items?(values: data.fetch(key), rule: fields.fetch(key)) }
                return unless left.map(&:strip).uniq.size == left.size

                rows = left.zip(right)
                return if rows.any? { |subject, test| subject.strip == test.strip }

                prefix = item[:format] == 'checklist' ? '- [ ] ' : '- '
                lines = rows.map { |subject, test| "#{prefix}#{subject.strip} — #{test.strip}" }
                data.except(*pair).merge(body: lines.join("\n"))
              end

              def items?(values:, rule:, **)
                return false unless values.size.between?(rule[:minItems], rule[:maxItems])

                item = rule.fetch(:items)
                values.all? do |text|
                  text.is_a?(String) && text.valid_encoding? && !text.match?(/\R/) &&
                    text.size <= item[:maxLength] && text.strip.size >= item[:minLength]
                end
              end
            end
          end
        end
      end
    end
  end
end
