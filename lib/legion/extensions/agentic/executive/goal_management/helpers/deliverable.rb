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

              MARKED_BOX = /\[[[:blank:]]*[xX✓✔][[:blank:]]*\]|[☑☒✅✓✔]/
              CHECKBOX_PREFIX = /^[[:blank:]]*(?:(?:[-*+][[:blank:]]+)?(?:\[[[:blank:]]+\]|☐|#{MARKED_BOX})[\uFE0E\uFE0F]?[[:blank:]]*)+/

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

              def item_work?(need:, **)
                need.is_a?(Hash) && need[:deliverable_requirement].is_a?(Hash) && need[:deliverable_requirement][:format] == 'checklist' &&
                  need[:evidence_requirement].is_a?(Hash) && need[:evidence_requirement][:scope] == 'item'
              end

              # Keep the public claim, renderer and receipt contract intact.
              # Only the private work request pairs each item with its evidence.
              def item_schema(schema:, **)
                fields = schema.fetch(:properties)
                return unless fields.keys.sort == %i[checks pass_conditions source_quotes title]
                return unless fields.values_at(:checks, :pass_conditions, :source_quotes).all? { |field| text_list?(field) }

                checks = fields.fetch(:checks)
                quotes = fields.fetch(:source_quotes)
                shape = { source_quote: quotes.fetch(:items), check: checks.fetch(:items),
                          pass_condition: fields.fetch(:pass_conditions).fetch(:items) }
                row = { type: 'object', properties: shape, required: shape.keys.map(&:to_s), additionalProperties: false }
                items = checks.merge(items: row, maxItems: [checks.fetch(:maxItems), quotes.fetch(:maxItems)].min)
                schema.merge(properties: { title: fields.fetch(:title), items: items }, required: %w[title items])
              end

              def text_list?(field)
                field.is_a?(Hash) && field[:type] == 'array' && field[:minItems].is_a?(Integer) && field[:maxItems].is_a?(Integer) &&
                  field[:items].is_a?(Hash) && field.dig(:items, :type) == 'string' &&
                  field.dig(:items, :minLength).is_a?(Integer) && field.dig(:items, :maxLength).is_a?(Integer)
              end
              private_class_method :text_list?

              def unpack_items(data:, schema:, **)
                return unless data.is_a?(Hash) && data.size == 2 && data.key?(:title) && data.key?(:items)

                rule = schema.fetch(:properties).fetch(:items)
                rows = data[:items]
                return unless rows.is_a?(Array) && rows.size.between?(rule[:minItems], rule[:maxItems])

                shape = rule.fetch(:items).fetch(:properties)
                return unless rows.all? { |row| complete_row?(row, shape) }

                checks = rows.map { |row| unmarked_check(row.fetch(:check)) }
                return if checks.include?(nil)

                { title: data[:title], checks: checks,
                  pass_conditions: rows.map { |row| row.fetch(:pass_condition) },
                  source_quotes: rows.map { |row| row.fetch(:source_quote) } }
              end

              # The renderer owns the box. Never turn a claimed completion
              # into an unchecked proposal by stripping a checked marker.
              def unmarked_check(value)
                return if value.match?(/\R/)

                text = value.strip
                prefix = text[CHECKBOX_PREFIX]
                return text unless prefix
                return if prefix == text || prefix.match?(MARKED_BOX)

                text.delete_prefix(prefix)
              end
              private_class_method :unmarked_check

              def complete_row?(row, shape)
                row.is_a?(Hash) && row.size == shape.size && shape.all? do |key, field|
                  value = row.fetch(key, nil)
                  value.is_a?(String) && value.valid_encoding? && value.size.between?(field[:minLength], field[:maxLength])
                end
              end
              private_class_method :complete_row?

              # These assessments belong to one live verification. They never
              # change the stored verdict or become additional source material.
              def item_review_schema(schema:, **)
                fields = schema.fetch(:properties)
                list = fields[:quotes]
                return if fields.key?(:item_reviews) || !text_list?(list)

                supported = { type: 'string', enum: %w[supported unsupported] }
                implication = { type: 'string', enum: %w[none supported unsupported] }
                proof = { source_quote: list.fetch(:items), check: supported, pass_condition: supported, implications: implication }
                row = { type: 'object', properties: proof, required: proof.keys.map(&:to_s), additionalProperties: false }
                reviewed = { item_reviews: list.merge(items: row) }.merge(fields)
                schema.merge(properties: reviewed, required: reviewed.keys.map(&:to_s))
              end

              # A conflicting overall pass must never override a failed row.
              # A malformed answer stays on the regular invalid-output path.
              def item_support(data:, sources:, schema:, **)
                return unless data.is_a?(Hash)

                rows = data.fetch(:item_reviews, [])
                return false if data[:passed] == false && rows == []

                rule = schema.dig(:properties, :item_reviews)
                return unless sources.is_a?(Array) && sources.size.between?(1, rule.fetch(:maxItems))
                return unless rows.is_a?(Array) && rows.size == sources.size

                shape = rule.dig(:items, :properties)
                judgments = shape.keys - [:source_quote]
                return unless rows.zip(sources).all? do |row, source|
                  matches_source?(row, source, shape) && judgments.all? { |field| shape.dig(field, :enum).include?(row[field]) }
                end

                rows.none? { |row| row.values_at(*judgments).include?('unsupported') }
              end

              def matches_source?(row, source, shape)
                row.is_a?(Hash) && row.size == shape.size && source.is_a?(Hash) &&
                  row[:source_quote].is_a?(String) && row[:source_quote] == source[:excerpt]
              end
              private_class_method :matches_source?

              def instruction(item:, stage:, item_scope: false, **)
                product = item.fetch(:format)
                text = <<~TEXT
                  The requested format for this need is #{product.tr('_', ' ')}. #{PURPOSE.fetch(product)}
                  Honor all conditions in need.deliverable_requirement.criteria in order. They are product
                  requirements, never permission to act. Verify the text against the requested product as well
                  as the plan. A proposed test must not be presented as executed.
                TEXT
                text += Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ChecklistEvidence::INSTRUCTIONS if product == 'checklist'
                if item_scope
                  text += <<~TEXT
                    Preserve each explicit product criterion and its scope throughout this task.
                    Keep each criterion brief, testable by a distinct excerpt in this product. Until the
                    documents have been read, plan what to establish from them and leave the answers open.
                    Optional techniques and formatting choices cannot become new acceptance requirements.
                    Plan only checks supported by the authorized material. Each item pairs an action
                    with an observable pass condition and one verbatim supporting passage.
                    The host supplies the document label. Do not invent fields, page or line numbers,
                    or a separate row for a peer opinion. A reusable task must stay reusable. Include
                    a run-specific identifier only if requested and explicitly supported by the source.
                  TEXT
                end
                if stage == 'work' && PAIRS.key?(product) && !item_scope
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

                prefix = '- '
                if item[:format] == 'checklist'
                  prefix = '- [ ] '
                  left = left.map { |check| unmarked_check(check) }
                  return unless items?(values: left, rule: fields.fetch(:checks))
                end
                return unless left.map(&:strip).uniq.size == left.size

                rows = left.zip(right)
                return if rows.any? { |subject, test| subject.strip == test.strip }

                lines = rows.map { |subject, test| "#{prefix}#{subject.strip} — #{test.strip}" }
                data.except(*pair).merge(body: lines.join("\n"))
              end

              # Compare the author's rows before the host adds source labels.
              # Reusing an action is fine when the result adds a pass condition.
              def repeats_plan?(input:, data:, **)
                return false unless input[:plan].is_a?(Hash) && data.is_a?(Hash) && data[:body].is_a?(String)

                # A proposed approach does not constrain an untyped body. A
                # checkbox or host-added reference can still mask a copied plan.
                sourced = input[:need].is_a?(Hash) && input[:need][:evidence_requirement]
                return false unless sourced || input[:approach] == 'checklist' || data[:body].match?(CHECKBOX_PREFIX)

                steps = input.dig(:plan, :steps)
                return false unless steps.is_a?(Array) && steps.any? && steps.all?(String)

                checklist_content(data[:body]) == checklist_content(steps.join("\n"))
              end

              def checklist_content(text)
                text.unicode_normalize(:nfkc).downcase(:fold)
                    .gsub(CHECKBOX_PREFIX, '')
                    .gsub(/[[:blank:]]+—[[:blank:]]+/, ' ').gsub(/[[:space:]]+/, ' ').strip
              end
              private_class_method :checklist_content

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
