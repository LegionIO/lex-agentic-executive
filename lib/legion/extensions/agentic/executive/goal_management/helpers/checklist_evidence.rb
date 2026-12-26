# frozen_string_literal: true

require 'legion/extensions/agentic/executive/goal_management/helpers/pursuit_grounding'

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          module Helpers
            # A successful format check cannot establish that a command, identifier,
            # address or bound exists. Check literal details separately from the
            # verifier's judgment of meaning. Never use its plan or verdict as proof.
            module ChecklistEvidence
              REVISION = 'Omit unsupported details. Use observable conditions and refer to the configured value when the actual setting is unknown.'
              PRIOR_BOUND_REVISION = 'Omit unsupported details. Use limits from the need or its cited passage. ' \
                                     'Otherwise name the specification and leave the value open.'
              BOUND_REVISION = 'Omit unsupported details. If the rule or its applicability is unknown, leave the value open and ask what applies.'
              INSTRUCTIONS = <<~TEXT
                Evaluate each action and pass condition separately. Only the reviewed need and its
                explicit conditions or an applicable confirmed passage can support a deployment detail.
                The plan, opinions, questions and prior model text are not evidence. Check the exact
                meaning, units and direction of each bound. Put exact commands, identifiers and
                output in inline code, copied verbatim from the applicable input. Reject unmarked
                commands and unsupported facts even if the format is correct. When a name, address
                or limit is unknown, describe which existing record or configured value to inspect
                and what observable relationship would pass.
              TEXT

              # A proposed action can suggest a quantity. An asserted pass
              # threshold must retain its value and unit from the evidence.
              LITERAL = %r{
                `[^`\n]+` | "[^"\n]+" | “[^”\n]+”
                | \p{L}[\p{L}\d.+-]*://[^\s`<>]+
                | [\p{L}\p{N}-]+(?:[._:=][\p{L}\p{N}-]+)+(?:/[^\s`]*)?
                | (?<![\p{L}\p{N}])(?:[.~]?/|\\)[\p{L}\p{N}_./\\-]+
              }x
              CONDITION = %r{
                (?:(?<![\p{L}\p{N}_])|(?<=#{Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitGrounding::COMPACT}))
                (?:[<>=≤≥]+[ ]*)?\p{Nd}+(?:[.,–-]\p{Nd}+)*(?:[ -]?[\p{L}%]+)?(?![\p{L}\p{N}_]|[.:/][\p{L}\p{N}])
                | #{LITERAL}
              }x

              # An explicit limit can occur in any product. An ordinary list
              # number or a proposed sample count cannot establish a bound.
              NUMBER = /[+−-]?(?:\p{Nd}+(?:[.,٫，．]\p{Nd}+)?|[.,٫，．]\p{Nd}+)/
              UNIT = %r{(?:[[:blank:]]*(?:[%％‰٪]|[°℃℉]?[\p{L}\p{M}]+(?:[/·]\p{L}+)*[²³]?|[°℃℉]))?}
              BOUND = %r{
                (?:\+/[-−]|[<>＜＞≤≥±∓=≠≦≧]+)[[:blank:]]*#{NUMBER}#{UNIT}
                | [\[(][[:blank:]]*#{NUMBER}[[:blank:]]*[,;][[:blank:]]*#{NUMBER}[[:blank:]]*[\])]#{UNIT}
                | (?:(?<![\p{L}\p{N}_.-])|(?<=#{Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitGrounding::COMPACT}))
                  #{NUMBER}#{UNIT}[[:blank:]]*(?:[-−–—…]|\.\.)[[:blank:]]*#{NUMBER}(?!\p{Nd}|-\p{Nd})#{UNIT}
                | (?<![\p{N}_.])#{NUMBER}[[:blank:]]*[%％‰٪]
              }x

              module_function

              # A draft-only limit does not justify changing an otherwise
              # supported plan. Leave primary evidence and mandatory reviews
              # on their existing authenticated verification paths.
              def draft_limit?(need:, plan:, artifact:, **)
                return false if need[:evidence_requirement] || need[:review_requirement] || !symbolic_bound?(artifact)
                return false unless plan.is_a?(Hash) && plan[:criteria].is_a?(Array) && plan[:criteria].any?

                inputs = [need[:topic], need[:value], *need.dig(:deliverable_requirement, :criteria)]
                original = [plan[:objective], plan[:benefit], *plan[:steps], *plan[:criteria]]
                return false unless original.all? { |text| text.is_a?(String) && !text.strip.empty? && bounds_supported?(text, inputs) }

                artifact.values_at(:title, :body).any? { |text| !bounds_supported?(text, inputs) }
              end

              def revision(artifact:, **)
                symbolic_bound?(artifact) ? BOUND_REVISION : REVISION
              end

              def applies_to_goal?(goal:, **)
                goal[:deliverable] == 'checklist' || symbolic_bound?(goal[:artifact])
              end

              def applies?(need:, artifact:, **)
                need.dig(:deliverable_requirement, :format) == 'checklist' || symbolic_bound?(artifact)
              end

              def symbolic_bound?(artifact)
                artifact.is_a?(Hash) && (BOUND.match?(artifact[:body]) || BOUND.match?(artifact[:title]))
              end
              private_class_method :symbolic_bound?

              def supported?(need:, artifact:, sources: [], **)
                return true unless applies?(need: need, artifact: artifact)

                typed = need.dig(:deliverable_requirement, :format) == 'checklist'

                inputs = [need[:topic], need[:value], *need.dig(:deliverable_requirement, :criteria)]
                scope = need.dig(:evidence_requirement, :scope)
                sources = [] unless scope
                return false if scope && (!sources.is_a?(Array) || sources.empty?)

                passages = sources.map { |source| source.fetch(:excerpt) }
                return false unless title_supported?(artifact.fetch(:title), inputs + passages, typed)

                body = artifact.fetch(:body)
                # SourceEvidence appends the host's own citation markers after
                # rendering. An item can use only its own authenticated excerpt.
                body = body.rpartition("\n\n").first if scope == 'work'
                items = body.lines(chomp: true)
                return false if items.empty? || (scope == 'item' && items.size != sources.size)

                items.each_with_index.all? do |line, index|
                  next row_supported?(line, inputs + passages, typed) unless scope == 'item'

                  source = sources.fetch(index)
                  item, marker, = line.rpartition(" [#{source[:source_label]}")
                  !marker.empty? && row_supported?(item, inputs + [source.fetch(:excerpt)], typed)
                end
              end

              def title_supported?(text, inputs, typed)
                bounds_supported?(text, inputs) && (!typed || covered?(text, inputs))
              end
              private_class_method :title_supported?

              def row_supported?(line, inputs, typed)
                return false unless bounds_supported?(line, inputs)
                return true unless typed

                action, separator, condition = line.partition(' — ')
                !separator.empty? && covered?(action, inputs) && covered?(condition, inputs, CONDITION)
              end
              private_class_method :row_supported?

              def bounds_supported?(text, inputs)
                limits = text.scan(BOUND)
                return true if limits.empty?

                cited = inputs.flat_map { |source| source.scan(BOUND) }.map { |value| value.gsub(/[[:blank:]]+/, '') }
                limits.all? { |value| cited.include?(value.gsub(/[[:blank:]]+/, '')) }
              end
              private_class_method :bounds_supported?

              def covered?(text, inputs, pattern = LITERAL)
                return false if text.count('`').odd?

                text.scan(pattern).all? do |literal|
                  token = literal.start_with?('`', '"', '“') ? literal[1...-1] : literal.sub(/[.,!?;:]+\z/, '')
                  prefix = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitGrounding::COMPACT
                  exact = %r{(?:(?<![\p{L}\p{N}_.-])|(?<=#{prefix}))#{Regexp.escape(token)}(?![\p{L}\p{N}_-]|[.:/][\p{L}\p{N}])}
                  !token.strip.empty? && inputs.any? { |source| exact.match?(source) }
                end
              end
              private_class_method :covered?
            end
          end
        end
      end
    end
  end
end
