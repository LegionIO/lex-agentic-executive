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

              module_function

              def supported?(need:, artifact:, sources: [], **)
                return true unless need.dig(:deliverable_requirement, :format) == 'checklist'

                inputs = [need[:topic], need[:value], *need.dig(:deliverable_requirement, :criteria)]
                scope = need.dig(:evidence_requirement, :scope)
                sources = [] unless scope
                return false if scope && (!sources.is_a?(Array) || sources.empty?)

                passages = sources.map { |source| source.fetch(:excerpt) }
                return false unless covered?(artifact.fetch(:title), inputs + passages)

                body = artifact.fetch(:body)
                # SourceEvidence appends the host's own citation markers after
                # rendering. An item can use only its own authenticated excerpt.
                body = body.rpartition("\n\n").first if scope == 'work'
                items = body.lines(chomp: true)
                return false if items.empty? || (scope == 'item' && items.size != sources.size)

                items.each_with_index.all? do |line, index|
                  next row_supported?(line, inputs + passages) unless scope == 'item'

                  source = sources.fetch(index)
                  item, marker, = line.rpartition(" [#{source[:source_label]}")
                  !marker.empty? && row_supported?(item, inputs + [source.fetch(:excerpt)])
                end
              end

              def row_supported?(line, inputs)
                action, separator, condition = line.partition(' — ')
                !separator.empty? && covered?(action, inputs) && covered?(condition, inputs, CONDITION)
              end
              private_class_method :row_supported?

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
