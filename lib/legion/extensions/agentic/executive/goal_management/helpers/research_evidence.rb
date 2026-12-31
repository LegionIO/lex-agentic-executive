# frozen_string_literal: true

require 'digest/sha2'
require 'legion/extensions/agentic/defense/epistemic_vigilance'
require 'legion/extensions/agentic/executive/goal_management/helpers/pursuit_snapshot'
require 'legion/extensions/agentic/executive/goal_management/helpers/research_review'
require 'legion/extensions/agentic/executive/goal_management/helpers/source_evidence'
require 'legion/extensions/agentic/executive/settings'
require 'legion/json/helper'

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          module Helpers
            # One trusted tool receipt can contain several untrusted observations.
            # Preserve complete admitted excerpts for the current operation. Only
            # source references and content digests survive the operation.
            module ResearchEvidence
              class << self
                include Legion::JSON::Helper

                def collect(tool:, result:, limits:, remaining:, target: nil, requirement: nil, **)
                  return [] unless result.is_a?(Hash) && result[:success] == true && !result[:error]

                  rows = observations(tool: tool, result: result, limits: limits, target: target)
                  return [] unless rows.is_a?(Array)

                  accepted = rows.first(limits[:max_items]).filter_map do |row|
                    next unless row.is_a?(Hash) && reference?(id: row[:id]) && text?(text: row[:content], bytes: remaining)

                    evidence = attributes(row: row, remaining: remaining)
                    next unless evidence
                    next if requirement && !bind_document(tool: tool, row: row, evidence: evidence, requirement: requirement)

                    size = json_dump(evidence).bytesize
                    next if size > remaining

                    remaining -= size
                    evidence
                  end
                  # A partial transcript could omit the only dissenting reviewer.
                  return [] if tool == Legion::Extensions::Agentic::Executive::PLEXUS_REVIEW && accepted.size != rows.size

                  accepted
                end

                def text?(text:, bytes:, **)
                  text.is_a?(String) && text.valid_encoding? && text.bytesize.between?(1, bytes) && !text.strip.empty? &&
                    Legion::Extensions::Agentic::Defense::EpistemicVigilance.eligible_result?(text: text, max_bytes: bytes)
                end

                def valid?(context:, **)
                  return true unless context.key?(:goal_research)

                  rows = context[:goal_research]
                  rows.is_a?(Array) && rows.length <= Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitSnapshot::MAX_GOALS &&
                    rows.all? do |row|
                      row.is_a?(Hash) && row.except(:primary_sources, :source_spans).size == 3 && hex?(value: row[:goal_id]) && hex?(value: row[:attempt_id]) &&
                        valid_references?(calls: row[:calls]) && valid_source_binding?(row) &&
                        current_draft?(context: context, receipt: row)
                    end && rows.uniq { |row| row[:goal_id] }.length == rows.length
                end

                def cited?(sources:, calls:, **)
                  return false unless Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::SourceEvidence.valid_batch?(sources: sources)
                  return false unless valid_references?(calls: calls)

                  receipts = calls.select { |row| row[:tool] == Legion::Extensions::Agentic::Executive::KNOWLEDGE_RETRIEVE }.flat_map { |row| row[:sources] }
                  sources.all? { |source| receipts.any? { |row| row.slice(:id, :digest) == source.slice(:id, :digest) } }
                end

                def retain(context:, step:, calls:, primary_sources: nil, source_spans: nil, **)
                  return unless valid_references?(calls: calls)

                  receipt = step.slice(:goal_id, :attempt_id).merge(calls: json_load(json_dump(calls)))
                  receipt[:primary_sources] = json_load(json_dump(primary_sources)) if primary_sources
                  receipt[:source_spans] = json_load(json_dump(source_spans)) if source_spans
                  return unless valid_source_binding?(receipt)
                  return unless current_draft?(context: context, receipt: receipt)

                  context[:goal_research] = Array(context[:goal_research]).reject { |row| row[:goal_id] == step[:goal_id] } << receipt
                end

                def reconcile(context:, **)
                  return unless context.key?(:goal_research)

                  context[:goal_research].select! { |row| current_draft?(context: context, receipt: row) }
                  context.delete(:goal_research) if context[:goal_research].empty?
                end

                # Optional native identity fields remain absent when their owner
                # supplied none. Legacy two-field receipts retain their meaning.
                def reference_valid?(source:, **)
                  return false unless source.is_a?(Hash) && (source.keys - %i[id digest source_agent revision family]).empty?
                  return false unless reference?(id: source[:id]) && hex?(value: source[:digest])

                  %i[source_agent revision family].all? { |key| !source.key?(key) || reference?(id: source[key]) }
                end

                def same_source?(left:, right:, **)
                  return false unless left[:digest] == right[:digest]
                  return true if left[:id] == right[:id]

                  left[:source_agent] && left[:source_agent] == right[:source_agent] && left[:family] == right[:family]
                end

                def valid_source_binding?(row)
                  return true unless row.key?(:primary_sources) || row.key?(:source_spans)

                  proof = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::SourceEvidence
                  proof.valid_spans?(sources: row[:primary_sources], spans: row[:source_spans]) && cited?(sources: row[:primary_sources], calls: row[:calls])
                end

                def attributes(row:, remaining:, **)
                  return unless row[:content].encoding == Encoding::UTF_8 || row[:content].ascii_only?

                  digest = Digest::SHA256.hexdigest(row[:content])
                  return if row.key?(:digest) && row[:digest] != digest
                  return unless %i[source_agent revision family].all? { |key| !row.key?(key) || row[key].nil? || reference?(id: row[key]) }

                  evidence = row.slice(:id, :content, :source_agent, :revision, :family).compact
                  %i[heading source_file producer outcome].each do |field|
                    value = row[field]
                    evidence[field] = value if text?(text: value, bytes: remaining)
                  end
                  evidence[:chunk_index] = row[:chunk_index] if row[:chunk_index].is_a?(Integer)
                  evidence[:digest] = digest
                  evidence
                end

                def bind_document(tool:, row:, evidence:, requirement:, **)
                  evidence.delete(:source_file)
                  return true unless tool == Legion::Extensions::Agentic::Executive::KNOWLEDGE_RETRIEVE

                  evidence.merge!(row.slice(:document_id, :revision, :source_label))
                  proof = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::SourceEvidence
                  return false unless proof.valid_receipt?(source: evidence.slice(*proof::FIELDS))

                  requirement[:references].empty? || requirement[:references].include?(evidence[:source_label])
                end

                def observations(tool:, result:, limits:, target:, **)
                  case tool
                  when Legion::Extensions::Agentic::Executive::KNOWLEDGE_RETRIEVE
                    metadata = result[:metadata]
                    return unless metadata.nil? || metadata.is_a?(Hash)
                    # Legacy Knowledge results omitted retrieval_status.
                    return if metadata&.key?(:retrieval_status) && metadata[:retrieval_status] != 'completed'

                    result[:sources]
                  when Legion::Extensions::Agentic::Executive::APOLLO_QUERY then result[:entries]
                  when Legion::Extensions::Agentic::Executive::PLEXUS_REVIEW then review_rows(result: result, limits: limits)
                  when Legion::Extensions::Agentic::Executive::SYNAPSE_REFLECTION then route_observations(result: result, target: target)
                  end
                end

                def route_observations(result:, target:, **)
                  rows = result[:workflow_outcomes_1h]
                  return [] unless rows.is_a?(Array) && target.is_a?(Hash)

                  rows.filter_map do |row|
                    next unless row.is_a?(Hash) && row[:runner] == target[:runner_class] && row[:function] == target[:function]

                    counts = row[:outcomes]
                    next unless counts.is_a?(Hash) && counts.values.all? { |n| n.is_a?(Integer) && !n.negative? }
                    next unless counts.values.sum == row[:signals] && (counts.fetch(:success, 0) + counts.fetch(:failed, 0)).positive?

                    summary = row.slice(:runner, :function).merge(confirmed_successes: counts.fetch(:success, 0), confirmed_failures: counts.fetch(:failed, 0))
                    { id: row[:synapse_id], content: json_dump({ workflow_outcomes_1h: summary }) }
                  end
                end

                def current_draft?(context:, receipt:, **)
                  return false unless context[:pursuit].is_a?(Hash)

                  goals = context[:pursuit][:goals]
                  return false unless goals.is_a?(Array)

                  goal = goals.find { |row| row.is_a?(Hash) && row[:id] == receipt[:goal_id] }
                  return false unless goal && goal[:draft] && goal[:history].is_a?(Array)

                  attempt = goal[:history].reverse.find { |row| row.is_a?(Hash) && row[:kind] == 'attempt' }
                  attempt && attempt[:id] == receipt[:attempt_id]
                end

                def valid_references?(calls:, **)
                  return false unless calls.is_a?(Array) && calls.any?

                  calls.all? do |call|
                    call.is_a?(Hash) && call.size == 3 && hex?(value: call[:id]) &&
                      Legion::Extensions::Agentic::Executive::RESEARCH_OPERATIONS.value?(call[:tool]) &&
                      call[:sources].is_a?(Array) && call[:sources].any? && call[:sources].all? do |row|
                        reference_valid?(source: row)
                      end
                  end
                end

                def review_rows(result:, limits:, **)
                  transcript = result[:transcript]
                  assessments = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ResearchReview::ASSESSMENTS
                  return [] unless result[:status] == 'completed' && reference?(id: result[:session_id]) &&
                                   transcript.is_a?(Array) && transcript.size.between?(2, limits[:plexus_turns]) && result[:turns] == transcript.size &&
                                   transcript.all?(Hash) &&
                                   assessments.include?(result[:outcome])

                  transcript.each_with_index.map do |turn, index|
                    turn.slice(:content, :producer).merge(id: "#{result[:session_id]}:#{index}", outcome: result[:outcome])
                  end
                end

                def hex?(value:, **)
                  value.is_a?(String) && value.ascii_only? && value.match?(/\A[0-9a-f]{64}\z/)
                end

                def reference?(id:, **)
                  return id.positive? if id.is_a?(Integer)
                  return false unless id.is_a?(String) && (id.encoding == Encoding::UTF_8 || id.ascii_only?) && id.valid_encoding?

                  id.bytesize.between?(1, 128) && !id.strip.empty? && !id.match?(/\p{Cc}/)
                end
              end
            end
          end
        end
      end
    end
  end
end
