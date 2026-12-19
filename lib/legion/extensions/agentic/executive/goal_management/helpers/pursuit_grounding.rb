# frozen_string_literal: true

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          module Helpers
            # Exact excerpts establish provenance. Lexical checks catch some off-topic
            # drafts. The model still supplies the semantic judgment.
            module PursuitGrounding
              COMPACT = /[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}\p{Thai}]/
              COMMON = %w[
                the and are was for but let can its you with before after that this then each every your from into when what how their some they them should
                have need needs there make work prepare plan report check checks verify test guide example include includes
                una uno dos del los las con por que hay para como cuando cada esta este entre antes despues desde mismo misma tiene incluye hacer debe
                les des une pour chaque avec dans autre cette avant apres vous elles
                der die das und mit eine dieser diese einen wird sich oder
              ].freeze

              private

              def grounded?(goal, verdict)
                fact = @facts.fetch(goal[:need_id])
                plan = goal.fetch(:plan)
                artifact = goal.fetch(:draft)
                source = terms([fact[:topic], fact[:value]])
                proposed = terms([plan[:objective], plan[:benefit], *plan[:steps], *plan[:criteria]])
                body = terms([artifact[:body]])
                quotes = terms(verdict[:quotes])
                return false unless source.intersect?(proposed)
                return false unless linked_draft?(source, proposed, body, terms([artifact[:title]]))
                return false unless quotes.intersect?(source) || quotes.intersect?(proposed)

                criteria_supported?(plan[:criteria], verdict)
              end

              def linked_draft?(source, proposed, body, title)
                return true if source.intersect?(body)

                # An abbreviated title can anchor a paraphrase, but cannot
                # rescue unrelated prose by simply repeating the need.
                title.intersect?(source) && body.intersect?(proposed)
              end

              def criteria_supported?(criteria, verdict)
                explanation = terms([verdict[:reason]])
                pairs = criteria.zip(verdict[:quotes]).map { |criterion, excerpt| [terms([criterion]), terms([excerpt])] }
                direct = pairs.count { |expected, cited| expected.intersect?(cited) }
                pairs.all? do |expected, cited|
                  next false if expected.empty? || cited.empty?
                  next true if expected.intersect?(cited)

                  # A paraphrase needs both an explicit explanation of the
                  # criterion and a bridge from that review into the draft.
                  expected.intersect?(explanation) && (explanation.intersect?(cited) || direct * 2 >= pairs.size)
                end
              end

              def terms(lines)
                text = canonical(lines.join(' ')).unicode_normalize(:nfd).gsub(/\p{Mn}/, '').unicode_normalize(:nfc)
                text.scan(/[\p{L}\p{N}]+/).flat_map do |word|
                  if word.match?(COMPACT)
                    word.size == 1 ? [word] : word.chars.each_cons(2).map(&:join)
                  elsif word.size >= 3 && !COMMON.include?(word)
                    # Compare short lexical roots so common inflection and
                    # plural changes do not break an otherwise supported check.
                    [word[0, 5]]
                  else
                    []
                  end
                end.uniq
              end
            end
          end
        end
      end
    end
  end
end
