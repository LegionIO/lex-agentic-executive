# frozen_string_literal: true

module Legion
  module Extensions
    module Agentic
      module Executive
        module DualProcess
          # Creates state for heuristic and deliberate processing when a receiving client or runner first needs it.
          module Helpers
            # Constructs receiver-owned faculty state lazily and preserves client injection.
            def engine
              @engine ||= Legion::Extensions::Agentic::Executive::DualProcess::Helpers::DualProcessEngine.new
            end

            # Selects heuristic or deliberate processing and records its use.
            class DualProcessEngine
              include Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants

              def initialize
                @effort_budget = Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::MAX_EFFORT_BUDGET
                @heuristics    = {}
                @decisions     = []
              end

              def register_heuristic(pattern:, domain:, response:,
                                     confidence: Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::DEFAULT_CONFIDENCE, **)
                heuristic = Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Heuristic.new(pattern: pattern, domain: domain, response: response,
                                                                                                        confidence: confidence)
                if @heuristics.size >= Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::MAX_HEURISTICS
                  oldest_key = @heuristics.min_by { |_, h| h.last_used_at || h.created_at }.first
                  @heuristics.delete(oldest_key)
                end
                @heuristics[heuristic.id] = heuristic
                heuristic
              end

              def route_decision(query:, domain:, complexity:, **)
                matching = find_matching_heuristic(query, domain)
                use_system_one = complexity < Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::COMPLEXITY_THRESHOLD &&
                                 matching &&
                                 matching.confidence >= Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::SYSTEM_ONE_THRESHOLD

                if use_system_one
                  { system: :system_one, reason: :heuristic_match, heuristic_id: matching.id }
                elsif @effort_budget >= Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::EFFORT_COST
                  { system: :system_two, reason: complexity_reason(complexity, matching) }
                else
                  { system: :system_one, reason: :effort_depleted, fatigue: true }
                end
              end

              def execute_system_one(query:, domain:, **)
                matching = find_matching_heuristic(query, domain)
                start    = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)

                if matching
                  matching.use!(success: true)
                  confidence = matching.confidence
                  response   = matching.response
                else
                  confidence = (Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::DEFAULT_CONFIDENCE - Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::FATIGUE_PENALTY).clamp(
                    Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::CONFIDENCE_FLOOR, Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::CONFIDENCE_CEILING
                  )
                  response = :no_heuristic
                end

                elapsed = ((::Process.clock_gettime(::Process::CLOCK_MONOTONIC) - start) * 1000).round

                decision = Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Decision.new(
                  query:              query,
                  domain:             domain,
                  system_used:        :system_one,
                  confidence:         confidence,
                  complexity:         0.0,
                  heuristic_id:       matching&.id,
                  effort_cost:        0.0,
                  processing_time_ms: elapsed
                )
                store_decision(decision)
                { decision_id: decision.id, system: :system_one, response: response, confidence: confidence }
              end

              def execute_system_two(query:, domain:, deliberation: {}, **)
                start = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
                @effort_budget = (@effort_budget - Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::EFFORT_COST).clamp(0.0, Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::MAX_EFFORT_BUDGET)

                confidence = deliberation.fetch(:confidence, Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::DEFAULT_CONFIDENCE + Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::HEURISTIC_BOOST)
                                         .clamp(Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::CONFIDENCE_FLOOR, Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::CONFIDENCE_CEILING)
                response   = deliberation.fetch(:response, :deliberated)
                elapsed    = ((::Process.clock_gettime(::Process::CLOCK_MONOTONIC) - start) * 1000).round

                decision = Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Decision.new(
                  query:              query,
                  domain:             domain,
                  system_used:        :system_two,
                  confidence:         confidence,
                  complexity:         deliberation.fetch(:complexity, Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::COMPLEXITY_THRESHOLD),
                  effort_cost:        Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::EFFORT_COST,
                  processing_time_ms: elapsed
                )
                store_decision(decision)
                { decision_id: decision.id, system: :system_two, response: response, confidence: confidence }
              end

              def record_outcome(decision_id:, outcome:, **)
                unless Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::DECISION_OUTCOMES.include?(outcome)
                  return { success: false, reason: :invalid_outcome }
                end

                decision = @decisions.find { |d| d.id == decision_id }
                return { success: false, reason: :not_found } unless decision

                decision.outcome = outcome

                if decision.heuristic_id
                  heuristic = @heuristics[decision.heuristic_id]
                  heuristic&.use!(success: outcome == :correct)
                end

                { success: true, decision_id: decision_id, outcome: outcome }
              end

              def effort_level
                @effort_budget / Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::MAX_EFFORT_BUDGET
              end

              def routing_label
                Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::ROUTING_LABELS.find do |range, _|
                  range.cover?(effort_level)
                end&.last || :unknown
              end

              def recover_effort
                @effort_budget = (@effort_budget + Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::EFFORT_RECOVERY_RATE).clamp(0.0, Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::MAX_EFFORT_BUDGET)
              end

              def decay_heuristics
                @heuristics.each_value do |h|
                  next unless h.use_count.positive?

                  delta = -Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::DECAY_RATE
                  h.instance_variable_set(:@confidence,
                                          (h.confidence + delta).clamp(Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::CONFIDENCE_FLOOR, Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::CONFIDENCE_CEILING))
                end
              end

              def system_stats
                s1 = @decisions.count { |d| d.system_used == :system_one }
                s2 = @decisions.count { |d| d.system_used == :system_two }
                total = @decisions.size

                {
                  system_one: s1,
                  system_two: s2,
                  total:      total,
                  s1_ratio:   total.zero? ? 0.0 : (s1.to_f / total).round(3),
                  s2_ratio:   total.zero? ? 0.0 : (s2.to_f / total).round(3)
                }
              end

              def best_heuristics(limit: 5, **)
                @heuristics.values
                           .select(&:reliable?)
                           .sort_by { |h| [-h.success_rate, -h.use_count] }
                           .first(limit)
                           .map(&:to_h)
              end

              def to_h
                {
                  effort_budget:   @effort_budget,
                  effort_level:    effort_level,
                  routing_label:   routing_label,
                  heuristic_count: @heuristics.size,
                  decision_count:  @decisions.size,
                  system_stats:    system_stats
                }
              end

              def find_matching_heuristic(query, domain)
                @heuristics.values
                           .select { |h| h.domain == domain || domain.nil? }
                           .select { |h| query_matches?(h.pattern, query) }
                           .max_by(&:confidence)
              end

              def query_matches?(pattern, query)
                case pattern
                when Symbol then query.is_a?(Hash) && query.key?(pattern)
                when String then query.to_s.include?(pattern)
                when Regexp then pattern.match?(query.to_s)
                else false
                end
              end

              def complexity_reason(complexity, matching)
                if complexity >= Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::COMPLEXITY_THRESHOLD
                  :high_complexity
                elsif matching.nil?
                  :no_heuristic
                else
                  :low_confidence
                end
              end

              def store_decision(decision)
                @decisions.shift if @decisions.size >= Legion::Extensions::Agentic::Executive::DualProcess::Helpers::Constants::MAX_DECISIONS
                @decisions << decision
              end
            end
          end
        end
      end
    end
  end
end
