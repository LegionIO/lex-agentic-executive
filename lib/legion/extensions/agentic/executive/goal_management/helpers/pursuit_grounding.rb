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

              private

              def grounded?(goal, verdict)
                fact = @facts.fetch(goal[:need_id])
                plan = goal.fetch(:plan)
                artifact = goal.fetch(:draft)
                # Extra stop words apply to new assessments. Sealed reviews
                # still have to meet the original grounding contract.
                words = Legion::Extensions::Agentic::Executive::GROUNDING_WORDS
                words |= normalized_words(words: @goal_settings[:stop_words]) unless goal[:seal]
                source = terms([fact[:topic], fact[:value]], words)
                proposed = terms([plan[:objective], plan[:benefit], *plan[:steps], *plan[:criteria]], words)
                body = terms([artifact[:body]], words)
                quotes = terms(verdict[:quotes], words)
                return false unless source.intersect?(proposed)
                return false unless linked_draft?(source, proposed, body, terms([artifact[:title]], words))
                return false unless quotes.intersect?(source) || quotes.intersect?(proposed)

                criteria_supported?(plan[:criteria], verdict, words)
              end

              def normalized_words(words:)
                words.map do |word|
                  canonical(word).unicode_normalize(:nfd).gsub(/\p{Mn}/, '').unicode_normalize(:nfc)
                end
              end

              def linked_draft?(source, proposed, body, title)
                return true if source.intersect?(body)

                # An abbreviated title can anchor a paraphrase, but cannot
                # rescue unrelated prose by simply repeating the need.
                title.intersect?(source) && body.intersect?(proposed)
              end

              def criteria_supported?(criteria, verdict, words)
                explanation = terms([verdict[:reason]], words)
                pairs = criteria.zip(verdict[:quotes]).map { |criterion, excerpt| [terms([criterion], words), terms([excerpt], words)] }
                direct = pairs.count { |expected, cited| expected.intersect?(cited) }
                pairs.all? do |expected, cited|
                  next false if expected.empty? || cited.empty?
                  next true if expected.intersect?(cited)

                  # A paraphrase needs both an explicit explanation of the
                  # criterion and a bridge from that review into the draft.
                  expected.intersect?(explanation) && (explanation.intersect?(cited) || direct * 2 >= pairs.size)
                end
              end

              def terms(lines, words)
                text = canonical(lines.join(' ')).unicode_normalize(:nfd).gsub(/\p{Mn}/, '').unicode_normalize(:nfc)
                text.scan(/[\p{L}\p{N}]+/).flat_map do |word|
                  if word.match?(COMPACT)
                    word.size == 1 ? [word] : word.chars.each_cons(2).map(&:join)
                  elsif word.size >= 3 && !words.include?(word)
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
