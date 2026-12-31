# frozen_string_literal: true

require 'legion/logging'

require 'legion/extensions/agentic/executive/dual_process/helpers/constants'
require 'legion/extensions/agentic/executive/dual_process/helpers/heuristic'
require 'legion/extensions/agentic/executive/dual_process/helpers/decision'
require 'legion/extensions/agentic/executive/dual_process/helpers/dual_process_engine'

module Legion
  module Extensions
    module Agentic
      module Executive
        module DualProcess
          module Runners
            # Local callable operations for heuristic and deliberate processing.
            module DualProcess
              include Legion::Logging::Helper
              include Legion::Extensions::Agentic::Executive::DualProcess::Helpers
              include Legion::Extensions::Helpers::Lex if Legion::Extensions.const_defined?(:Helpers) &&
                                                          Legion::Extensions::Helpers.const_defined?(:Lex)

              def register_heuristic(pattern:, domain:, response:, confidence: nil, **)
                opts = { pattern: pattern, domain: domain, response: response }
                opts[:confidence] = confidence unless confidence.nil?
                heuristic = engine.register_heuristic(**opts)
                log.debug { '[dual_process] action=register_heuristic status=registered' }
                { success: true, heuristic: heuristic.to_h }
              end

              def route_decision(query:, domain:, complexity:, **)
                route = engine.route_decision(query: query, domain: domain, complexity: complexity)
                log.debug { "[dual_process] action=route_decision system=#{route[:system]} reason=#{route[:reason]}" }
                { success: true, **route }
              end

              def execute_system_one(query:, domain:, **)
                result = engine.execute_system_one(query: query, domain: domain)
                log.debug { "[dual_process] action=execute system=#{result[:system]}" }
                { success: true, **result }
              end

              def execute_system_two(query:, domain:, deliberation: {}, **)
                result = engine.execute_system_two(query: query, domain: domain, deliberation: deliberation)
                log.debug { "[dual_process] action=execute system=#{result[:system]}" }
                { success: true, **result }
              end

              def record_decision_outcome(decision_id:, outcome:, **)
                result = engine.record_outcome(decision_id: decision_id, outcome: outcome)
                log.debug { "[dual_process] action=record_outcome success=#{result[:success]}" }
                result
              end

              def effort_assessment(**)
                log.debug { "[dual_process] action=effort_assessment level=#{engine.effort_level}" }
                {
                  success:       true,
                  effort_level:  engine.effort_level,
                  effort_budget: engine.instance_variable_get(:@effort_budget),
                  routing_label: engine.routing_label
                }
              end

              def best_heuristics(limit: 5, **)
                log.debug { '[dual_process] action=best_heuristics status=requested' }
                { success: true, heuristics: engine.best_heuristics(limit: limit) }
              end

              def system_usage_stats(**)
                stats = engine.system_stats
                log.debug { "[dual_process] action=system_usage_stats decisions=#{stats[:total]}" }
                { success: true, stats: stats }
              end

              def update_dual_process(**)
                previous = engine.effort_level
                engine.recover_effort
                engine.decay_heuristics
                log.debug { "[dual_process] action=recover effort=#{engine.effort_level}" } if previous != engine.effort_level
                { success: true, effort_level: engine.effort_level, routing_label: engine.routing_label }
              end

              def dual_process_stats(**)
                stats = engine.to_h
                log.debug { "[dual_process] action=dual_process_stats heuristics=#{stats[:heuristic_count]} decisions=#{stats[:decision_count]}" }
                { success: true, **stats }
              end
            end
          end
        end
      end
    end
  end
end
