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
              extend self

              COMPACT = /[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}\p{Thai}]/

              def keywords(text:, **)
                terms([text], Legion::Extensions::Agentic::Executive::GROUNDING_WORDS)
              end

              # A plan and its product can use different languages. Ask the
              # reviewer to identify each check explicitly when a direct
              # word match cannot carry the entire verification.
              def criterion_request(request:, item_review: false, **)
                input = request.fetch(:input)
                # Both citation displays verify the same authorized item passages.
                item_review &&= input[:stage] == 'verify' && request.dig(:schema, :properties, :item_reviews) &&
                                input.dig(:need, :evidence_requirement, :scope) == 'item'
                return unless ordinary_checklist?(input) || item_review

                fields = request.dig(:schema, :properties)
                return unless ordinary_review?(item_review ? fields.slice(:passed, :reason, :quotes) : fields)

                checks = input.dig(:plan, :criteria)
                return unless checks.is_a?(Array) && checks.size.between?(1, fields.dig(:quotes, :maxItems)) && checks.all?(String)

                words = Legion::Extensions::Agentic::Executive::GROUNDING_WORDS
                body = terms([input.dig(:artifact, :body)], words)
                return if checks.all? { |text| terms([text], words).intersect?(body) }

                indexed_review(request, fields, checks)
              end

              def review_links(request:, data:, **)
                return unless data.is_a?(Hash)
                return data if data[:passed] == false

                rows = data[:quotes]
                refs = request.dig(:input, :criterion_ids)
                return unless rows.is_a?(Array) && rows.size == refs.size

                body = request.dig(:input, :artifact, :body)
                # Existing clients can still submit ordinary excerpts. Their
                # original reason must stand on its own through every old gate.
                # A legacy layout quotation can cover the full document with
                # later details inside it. Check their start order, then let
                # the original verifier validate the unchanged response.
                return data if rows.all?(String) && in_order?(rows, body, nested: true)
                return unless data[:reason] == ''

                criteria = request.dig(:input, :plan, :criteria)
                rules = request.dig(:schema, :properties, :quotes, :items, :properties)
                return unless rows.each_with_index.all? { |row, index| valid_link?(row, refs[index], criteria[index], rules) }

                excerpts = rows.map { |row| row[:quote] }
                return unless in_order?(excerpts, body)

                report = rows.map { |row| "[#{row[:id]}] #{row[:criterion]} #{row[:reason]}" }
                data.merge(quotes: excerpts, reason: report.join("\n"))
              end

              private

              def ordinary_checklist?(input)
                return false unless input[:stage] == 'verify' && input[:approach] == 'checklist'
                return false unless input[:plan].is_a?(Hash) && input[:artifact].is_a?(Hash) && input[:artifact][:body].is_a?(String)

                input[:need].is_a?(Hash) && !input[:need].keys.intersect?(%i[deliverable_requirement evidence_requirement review_requirement])
              end

              def ordinary_review?(fields)
                fields.is_a?(Hash) && fields.size == 3 && fields.key?(:passed) && fields[:reason].is_a?(Hash) &&
                  fields[:quotes].is_a?(Hash) && fields.dig(:quotes, :items).is_a?(Hash) &&
                  fields.dig(:quotes, :maxItems).is_a?(Integer) && fields.dig(:reason, :minLength).is_a?(Integer) &&
                  fields.dig(:reason, :maxLength).is_a?(Integer)
              end

              def in_order?(quotes, body, nested: false)
                offset = 0
                quotes.all? do |quote|
                  next false unless quote.valid_encoding?

                  start = body.index(quote, offset)
                  next false unless start

                  offset = nested ? start : start + quote.length
                end
              end

              def canonical(text)
                text.encode(Encoding::UTF_8).unicode_normalize(:nfkc).downcase(:fold).gsub(/[[:space:]]+/, ' ').strip
              end

              def indexed_review(request, fields, criteria)
                ids = criteria.each_index.map { |index| "c#{index + 1}" }
                labels = ids.zip(criteria).sum { |id, text| "[#{id}] #{text} ".length } + ids.length - 1
                limit = (fields.dig(:reason, :maxLength) - labels) / ids.length
                return if limit < fields.dig(:reason, :minLength)

                label = { type: 'string', enum: ids }
                text = fields.dig(:quotes, :items)
                shape = { id: label, criterion: text, quote: text, reason: fields[:reason].merge(maxLength: limit) }
                row = { type: 'object', properties: shape, required: shape.keys.map(&:to_s), additionalProperties: false }
                checks = fields[:quotes].merge(items: row, maxItems: ids.size)
                schema = request[:schema].merge(properties: fields.merge(quotes: checks, reason: fields[:reason].merge(minLength: 0)))
                guidance = <<~TEXT
                  Pair criterion_ids with plan.criteria in order, even across languages.
                  On a pass, return one quotes row per criterion. Copy its id and full criterion exactly.
                  Copy a distinct literal quote from the body, in body order. The host keeps the original
                  criterion beside your explanation. In this row's reason, use a concrete detail from the
                  quote to explain how it satisfies that particular criterion. Write in the language of
                  the need using at most #{limit} characters. Leave the top-level reason empty on a pass.
                  If any criterion fails, return an empty quotes list and a top-level reason for revision.
                TEXT
                request.merge(input: request[:input].merge(criterion_ids: ids), schema: schema, system: request[:system] + guidance)
              end

              def valid_link?(row, id, criterion, rules)
                return false unless row.is_a?(Hash) && row.size == 4 && row[:id] == id && row[:criterion] == criterion
                return false unless %i[quote reason].all? do |field|
                  text = row[field]
                  text.is_a?(String) && text.valid_encoding? && text.length.between?(*rules.fetch(field).values_at(:minLength, :maxLength))
                end
                return false if [criterion, row[:quote]].include?(row[:reason])

                words = Legion::Extensions::Agentic::Executive::GROUNDING_WORDS
                explanation = terms([row[:reason]], words)
                terms([row[:quote]], words).intersect?(explanation)
              end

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
