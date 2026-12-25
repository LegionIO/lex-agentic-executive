# frozen_string_literal: true

require 'digest/sha2'
require 'legion/extensions/agentic/defense/epistemic_vigilance'
require 'legion/extensions/agentic/executive/settings'

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          module Helpers
            # A request for sources conveys no authority. Only the caller's
            # scoped Knowledge result can supply a primary document receipt.
            module SourceEvidence
              # Existing Language wire bounds and Knowledge's batch contract.
              PHRASE_BYTES = 120
              LABEL_BYTES = 64
              LABEL_COUNT = 6
              BASENAME_BYTES = 255
              MAX_SOURCES = 8
              FIELDS = %i[id digest document_id revision source_label].freeze
              DIGEST = /\A[0-9a-f]{64}\z/
              UUID = /\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i
              STOPS = {
                missing_review:       'The requested Plexus challenge did not produce a usable review. Check access and the research limits before retrying.',
                invalid_review:       'The draft could not carry an authoritative Plexus result. No verified answer was released.',
                missing_evidence:     'No current primary source supported this request. Check the available documents before retrying.',
                conflicting_evidence: 'A label matches multiple documents or conflicting revisions. Resolve the conflict before retrying.',
                invalid_citation:     'The draft did not cite the required evidence. No verified answer was released.'
              }.freeze

              class << self
                def valid_requirement?(requirement:, **)
                  return false unless requirement.is_a?(Hash) && %w[item work].include?(requirement[:scope])
                  return false if requirement.key?(:display) && requirement.values_at(:scope, :display) != %w[item verbatim]
                  return false unless requirement.except(:display).size == 3
                  return false unless basename?(value: requirement[:source], max: PHRASE_BYTES)

                  names = requirement[:references]
                  names.is_a?(Array) && names.length <= LABEL_COUNT && names.all? { |name| basename?(value: name, max: LABEL_BYTES) } &&
                    names.uniq { |label| label.unicode_normalize(:nfkc).downcase(:fold) }.size == names.size
                end

                def valid_receipt?(source:, **)
                  return false unless source.is_a?(Hash) && source.size == FIELDS.size && basename?(value: source[:source_label])

                  id = source[:id]
                  return false unless (id.is_a?(Integer) && id.positive?) || (id.is_a?(String) && id.ascii_only? && UUID.match?(id))

                  source.values_at(:digest, :document_id, :revision).all? do |value|
                    value.is_a?(String) && value.ascii_only? && DIGEST.match?(value)
                  end
                end

                def valid_batch?(sources:, **)
                  sources.is_a?(Array) && sources.size.between?(1, MAX_SOURCES) &&
                    sources.all? { |source| valid_receipt?(source: source) } && sources.uniq { |row| row[:id] }.size == sources.size &&
                    !conflicting?(sources: sources)
                end

                def conflicting?(sources:, result: nil, **)
                  return true if result.is_a?(Hash) && ambiguous_lookup?(result: result, sources: sources)

                  sources.group_by { |source| source[:id] }.any? { |_, matches| matches.map { |row| row.values_at(*FIELDS) }.uniq.size > 1 } ||
                    sources.group_by { |source| source[:source_label] }.any? do |_, matches|
                      matches.map { |row| row.values_at(:document_id, :revision) }.uniq.size > 1
                    end
                end

                def covered?(requirement:, sources:, **)
                  labels = sources.map { |row| row[:source_label] }
                  sources.any? && (requirement.fetch(:references) - labels).empty?
                end

                def valid_spans?(spans:, sources:, **)
                  return false unless valid_batch?(sources: sources) && spans.is_a?(Array) && spans.size.between?(1, MAX_SOURCES)
                  return false unless spans.all? { |row| valid_span?(row) }

                  spans.map { |row| row[:id] }.uniq == sources.map { |source| source[:id] }
                end

                # Recheck the order and byte identity of every excerpt after
                # the host returns the currently authorized material.
                def passages(texts:, spans:, sources:, maximum:, **)
                  return unless valid_spans?(spans: spans, sources: sources) && texts.is_a?(Array) && texts.size == spans.size

                  labels = sources.to_h { |row| [row[:id], row[:source_label]] }
                  entries = spans.zip(texts).filter_map do |span, text|
                    next unless exact?(text, span, maximum)

                    { id: span[:id], source_label: labels.fetch(span[:id]), excerpt: text.dup }
                  end
                  entries if entries.size == spans.size
                end

                # No raw source text travels with the accepted draft. A quote
                # must be present in exactly one admitted passage, and only the
                # host formats its reference, using the actual returned label.
                def cite(data:, documents:, requirement:, limits:, **)
                  quotes = data[:source_quotes]
                  return unless quotes.is_a?(Array) && quotes.length.between?(1, MAX_SOURCES)
                  return unless data[:body].is_a?(String) && data[:body].valid_encoding?

                  selected = quotes.filter_map { |quote| match_quote(quote: quote, documents: documents, maximum: limits[:list_item_characters]) }
                  return unless selected.size == quotes.size

                  sources = selected.map { |row| row.slice(*FIELDS) }.uniq
                  return unless valid_batch?(sources: sources) && covered?(requirement: requirement, sources: sources)

                  body = cited_body(text: data[:body], documents: selected, scope: requirement[:scope])
                  return unless body && body.bytesize <= limits[:body_bytes]

                  spans = selected.zip(quotes).map do |document, quote|
                    { id: document[:id], offset: document[:content].b.index(quote.b), length: quote.bytesize, digest: Digest::SHA256.hexdigest(quote) }
                  end
                  { data: { title: data[:title], body: body }, primary_sources: sources, source_spans: spans }
                end

                # A reference identifies a passage, but cannot answer a review
                # question. Keep offsets aligned so an exact quote may include
                # a citation alongside the author's words, even across lines.
                def authored_quotes?(body:, scope:, sources:, spans:, quotes:, ordered: [], **)
                  return false unless body.is_a?(String) && body.valid_encoding? && quotes.is_a?(Array) && ordered.is_a?(Array)
                  return false unless valid_spans?(spans: spans, sources: sources)

                  authored = case scope
                             when 'work' then body.rpartition("\n\n").first
                             when 'item' then authored_items(body, sources, spans)
                             end
                  return false unless authored && quotes.all? { |quote| authored_position(body, authored, quote, 0) }

                  # An earlier occurrence cannot rescue a product condition
                  # whose only remaining match is inside a later reference.
                  offset = 0
                  ordered.all? do |quote|
                    start = authored_position(body, authored, quote, offset)
                    next false unless start

                    offset = start + quote.length
                  end
                end

                private

                def authored_items(body, sources, spans)
                  lines = body.lines(chomp: true)
                  return unless lines.size == spans.size

                  labels = sources.to_h { |source| source.values_at(:id, :source_label) }
                  items = lines.zip(spans).filter_map do |line, span|
                    id = span[:id]
                    text, separator, = line.rpartition(" [#{labels.fetch(id)} · ")
                    next if separator.empty? || !line.end_with?(" · #{id}]")

                    text.ljust(line.length)
                  end
                  items.join("\n") if items.size == lines.size
                end

                def authored_position(body, authored, quote, offset)
                  return unless quote.is_a?(String) && quote.valid_encoding? && !quote.empty?

                  body.length.times do
                    start = body.index(quote, offset)
                    return unless start
                    return start if authored[start, quote.length]&.match?(/[[:alnum:]]/)

                    offset = start + 1
                  end
                  nil
                end

                # Earlier Knowledge versions can place another document behind
                # the prompt limit or in a shared passage's secondary citations.
                # Inspect identity fields only. Never expand the evidence budget.
                def ambiguous_lookup?(result:, sources:)
                  metadata = result[:metadata]
                  return true if metadata.is_a?(Hash) && metadata[:retrieval_error] == 'ambiguous_source_label'
                  return false if sources.empty? || !result[:sources].is_a?(Array)

                  labels = sources.to_h { |row| [row[:source_label], row.values_at(:document_id, :revision)] }
                  result[:sources].any? do |row|
                    next unless row.is_a?(Hash) && labels.key?(row[:source_label])

                    expected = labels.fetch(row[:source_label])
                    citations = row.fetch(:citations, [])
                    row.values_at(:document_id, :revision) != expected || !citations.is_a?(Array) ||
                      citations.any? { |ref| !ref.is_a?(Hash) || ref.values_at(:document_id, :revision) != expected }
                  end
                end

                def valid_span?(row)
                  return false unless row.is_a?(Hash) && row.size == 4 && row.key?(:id) && row[:offset].is_a?(Integer) && row[:offset] >= 0
                  return false unless row[:digest].is_a?(String) && row[:digest].ascii_only? && DIGEST.match?(row[:digest])

                  characters = Legion::Extensions::Agentic::Executive::PROMPT_CEILINGS[:list_item_characters]
                  row[:length].is_a?(Integer) && row[:length].between?(8, characters * 4) && row[:offset] <= ((2**63) - 1) - row[:length]
                end

                def exact?(text, span, maximum)
                  text.is_a?(String) && text.valid_encoding? && text.length.between?(8, maximum) &&
                    text.bytesize == span[:length] && Digest::SHA256.hexdigest(text) == span[:digest] &&
                    Legion::Extensions::Agentic::Defense::EpistemicVigilance.eligible_result?(text: text)
                end

                def match_quote(quote:, documents:, maximum:)
                  return unless quote.is_a?(String) && quote.valid_encoding? && quote.strip == quote && quote.length.between?(8, maximum)

                  matches = documents.select { |source| source.fetch(:content).include?(quote) }
                  matches.first if matches.one?
                end

                def label?(value:, max:)
                  value.is_a?(String) && value.valid_encoding? && value.bytesize.between?(1, max) && value.strip == value &&
                    Legion::Extensions::Agentic::Defense::EpistemicVigilance.safe_label?(text: value, max_bytes: max)
                end

                def basename?(value:, max: BASENAME_BYTES)
                  label?(value: value, max: max) && !%w[. ..].include?(value) && !value.match?(%r{[/\\[:cntrl:]]})
                end

                def cited_body(text:, documents:, scope:)
                  markers = documents.map do |row|
                    heading = row[:heading]
                    section = " · #{heading}" if heading && label?(value: heading, max: PHRASE_BYTES)
                    "[#{row[:source_label]}#{section} · #{row[:id]}]"
                  end
                  return "#{text}\n\n#{markers.uniq.join(' ')}" if scope == 'work'

                  items = text.lines(chomp: true).map(&:strip).reject(&:empty?)
                  return unless items.length == markers.length

                  items.zip(markers).map { |item, marker| "#{item} #{marker}" }.join("\n")
                end
              end
            end
          end
        end
      end
    end
  end
end
