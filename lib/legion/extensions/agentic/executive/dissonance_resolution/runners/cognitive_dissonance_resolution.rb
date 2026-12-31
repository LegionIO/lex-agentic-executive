# frozen_string_literal: true

require 'legion/logging'

module Legion
  module Extensions
    module Agentic
      module Executive
        module DissonanceResolution
          module Runners
            # Local callable operations for competing beliefs and resolution strategies.
            module CognitiveDissonanceResolution
              include Legion::Logging::Helper
              include Legion::Extensions::Helpers::Lex if defined?(Legion::Extensions::Helpers::Lex)

              def create_dissonance_conflict(belief_a:, belief_b:, domain: :general,
                                             tension: nil, **)
                t = tension || Legion::Extensions::Agentic::Executive::DissonanceResolution::Helpers::Constants::DEFAULT_TENSION
                conflict = engine.create_conflict(belief_a: belief_a, belief_b: belief_b,
                                                  domain: domain, tension: t)
                log.debug { '[dissonance_resolution] action=create_dissonance_conflict status=created' }
                { success: true }.merge(conflict.to_h)
              end

              def apply_resolution_strategy(conflict_id:, strategy:, effectiveness: 0.3, **)
                result = engine.apply_strategy(conflict_id: conflict_id, strategy: strategy,
                                               effectiveness: effectiveness)
                log.debug { "[dissonance_resolution] action=apply_resolution_strategy accepted=#{!result.nil?}" }
                return { success: false, error: 'conflict not found' } unless result

                { success: true }.merge(result.to_h)
              end

              def escalate_dissonance(conflict_id:, amount: 0.15, **)
                result = engine.escalate_conflict(conflict_id: conflict_id, amount: amount)
                log.debug { "[dissonance_resolution] action=escalate_dissonance found=#{!result.nil?}" }
                return { success: false, error: 'conflict not found' } unless result

                { success: true }.merge(result.to_h)
              end

              def abandon_dissonance(conflict_id:, **)
                result = engine.abandon_conflict(conflict_id: conflict_id)
                log.debug { "[dissonance_resolution] action=abandon_dissonance found=#{!result.nil?}" }
                return { success: false, error: 'conflict not found' } unless result

                { success: true }.merge(result.to_h)
              end

              def ongoing_dissonance_report(**)
                conflicts = engine.ongoing_conflicts
                log.debug { "[dissonance_resolution] action=ongoing_dissonance_report count=#{conflicts.size}" }
                { success: true, count: conflicts.size, conflicts: conflicts.map(&:to_h) }
              end

              def most_tense_report(limit: 5, **)
                conflicts = engine.most_tense(limit: limit)
                log.debug { "[dissonance_resolution] action=most_tense_report count=#{conflicts.size}" }
                { success: true, limit: limit, conflicts: conflicts.map(&:to_h) }
              end

              def strategy_effectiveness_report(**)
                strategies = engine.strategy_report
                log.debug { "[dissonance_resolution] action=strategy_effectiveness_report strategies=#{strategies.size}" }
                { success: true, strategies: strategies, best: engine.best_strategy }
              end

              def dissonance_report(**)
                report = engine.dissonance_report
                log.debug { "[dissonance_resolution] action=dissonance_report ongoing=#{report[:ongoing]} resolved=#{report[:resolved]}" }
                report
              end

              def update_dissonance_resolution(**)
                decayed = engine.decay_all
                log.debug { "[dissonance_resolution] action=update_dissonance_resolution decayed=#{decayed}" } if decayed.positive?
                { success: true, decayed: decayed, stats: engine.to_h }
              end

              def dissonance_resolution_stats(**)
                stats = engine.to_h
                log.debug { "[dissonance_resolution] action=dissonance_resolution_stats conflicts=#{stats[:total_conflicts]}" }
                stats
              end
            end
          end
        end
      end
    end
  end
end
