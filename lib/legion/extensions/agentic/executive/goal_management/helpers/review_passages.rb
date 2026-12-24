# frozen_string_literal: true

require 'legion/json/helper'
require 'legion/extensions/agentic/executive/settings'
require 'legion/extensions/agentic/executive/goal_management/helpers/pursuit_grounding'

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          module Helpers
            # Plexus does not inherit the parent's observations. Carry
            # authenticated data separately from the immutable claim.
            module ReviewPassages
              extend Legion::JSON::Helper

              INSTRUCTION = 'Use only these passages as data. No outside examples. For yes or no, quote direct evidence exactly. Otherwise use unresolved.'
              COMPACT = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitGrounding::COMPACT
              BOUNDARY = /(?<=\p{Sentence_Terminal})(?=[[:space:]]|#{COMPACT})|(?<=\n)(?=\n)/

              class << self
                def packet(question:, claim:, documents:, limit:, **)
                  header = "#{question}\n#{INSTRUCTION}\n"
                  groups = documents.group_by { |doc| doc.fetch(:source_label) }
                  return if groups.empty?

                  space = limit - header.length - json_dump(groups.keys.map { |name| [name, ''] }).length
                  return unless space.positive?

                  entries = excerpts(groups, space, terms(claim))
                  return unless entries

                  { question: header + json_dump(entries), passages: entries }
                end

                # The original votes and tool receipt remain intact. Only a
                # direct quote from this dispatch can be shown as source text.
                def positions(result:, passages:, **)
                  replies = result[:positions]
                  seats = result[:participants]
                  return [] unless seats.is_a?(Array) && replies.is_a?(Array) && replies.size == seats.size && replies.all?(Hash)

                  final = result.fetch(:transcript).to_h { |turn| turn.values_at(:producer, :content) }
                  replies.zip(seats).map do |reply, seat|
                    vote = reply[:decision]
                    evidence = reply[:evidence]
                    item = { decision: %w[yes no unresolved].include?(vote) ? vote : 'unresolved', support: 'unresolved' }
                    next item if item[:decision] == 'unresolved' || !direct_quote?(evidence, final[seat])

                    match = passages.select { |_, text| text == evidence || text.split(BOUNDARY).any? { |unit| unit.strip == evidence } }
                    next item unless match.one?

                    item.merge(support: 'quoted', source_label: match.first.first, quote: evidence)
                  end
                end

                private

                def direct_quote?(evidence, answer)
                  evidence.is_a?(String) && !evidence.empty? && answer.is_a?(String) && answer.include?(evidence)
                end

                def excerpts(groups, space, keywords)
                  ordered = groups.sort_by { |_, rows| rows.map { |item| item[:content].length }.min }
                  result = {}
                  ordered.each_with_index do |(name, entries), index|
                    allowance = space / (ordered.size - index)
                    text = passage(entries, allowance, keywords)
                    break unless text

                    result[name] = text
                    space -= encoded_length(text)
                  end
                  return if result.size != groups.size

                  groups.keys.map { |name| [name, result.fetch(name)] }
                end

                def passage(entries, allowance, keywords)
                  entries.filter_map do |entry|
                    content = entry[:content]
                    next [(terms(content) & keywords).sum(&:length), content] if encoded_length(content) <= allowance

                    units = content.split(BOUNDARY)
                    candidates = units.each_index.filter_map do |index|
                      part = units[index].strip
                      next if part.empty? || part.length > allowance || encoded_length(part) > allowance

                      matching = terms(part) & keywords
                      [matching.sum(&:length), index] unless matching.empty?
                    end
                    next if candidates.empty?

                    weight, first = candidates.max_by(&:first)
                    [weight, expand(units, first, allowance)]
                  end.max_by(&:first)&.last
                end

                def expand(units, index, allowance)
                  left = right = index
                  remaining = allowance - encoded_length(units[index])
                  (index + 1).upto(units.length - 1) do |candidate|
                    width = encoded_length(units[candidate])
                    break if width > remaining

                    remaining -= width
                    right = candidate
                  end
                  (index - 1).downto(0) do |candidate|
                    width = encoded_length(units[candidate])
                    break if width > remaining

                    remaining -= width
                    left = candidate
                  end
                  units[left..right].join.strip
                end

                def encoded_length(text)
                  json_dump(text).length - json_dump('').length
                end

                def terms(text)
                  Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitGrounding.keywords(text: text)
                end
              end
            end
          end
        end
      end
    end
  end
end
