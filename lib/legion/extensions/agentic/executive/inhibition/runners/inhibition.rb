# frozen_string_literal: true

require 'legion/logging'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Inhibition
          module Runners
            module Inhibition
              include Legion::Logging::Helper
              include Legion::Extensions::Helpers::Lex if Legion::Extensions.const_defined?(:Helpers) &&
                                                          Legion::Extensions::Helpers.const_defined?(:Lex)

              def update_inhibition(tick_results: {}, **)
                detect_impulse_triggers(tick_results)
                inhibition_store.recover

                summary = inhibition_store.stats
                if tick_results.any?
                  log.debug do
                    "[inhibition] action=update_inhibition status=#{summary[:willpower_status]} success_rate=#{summary[:success_rate]}"
                  end
                end

                summary
              end

              def evaluate_impulse(action:, type: :reactive, strength: :moderate, source: nil, context: {}, **)
                type = type.to_sym
                unless Legion::Extensions::Agentic::Executive::Inhibition::Helpers::Constants::IMPULSE_TYPES.include?(type)
                  log.warn '[inhibition] action=evaluate_impulse status=rejected reason=unknown_type'
                  return { success: false, error: "unknown impulse type: #{type}" }
                end

                impulse = inhibition_store.create_impulse(
                  type:     type,
                  action:   action,
                  strength: strength,
                  source:   source,
                  context:  context
                )

                unless impulse
                  log.debug { '[inhibition] action=evaluate_impulse status=refused reason=limit_reached' }
                  return { success: false, reason: :limit_reached }
                end

                result = inhibition_store.evaluate_and_apply(impulse)

                log.info "[inhibition] action=evaluate_impulse type=#{type} strategy=#{result[:strategy]}"

                {
                  success:    true,
                  impulse_id: impulse.id,
                  action:     action,
                  type:       type,
                  strength:   impulse.strength,
                  strategy:   result[:strategy],
                  allowed:    result[:strategy] == :failed,
                  log_entry:  result[:log_entry]
                }
              end

              def delay_gratification(reward:, delay:, **)
                present_value = inhibition_store.model.delay_discount(reward.to_f, delay.to_i)
                worth_waiting = present_value >= (reward.to_f * 0.7)

                log.debug { "[inhibition] action=delay_gratification worth_waiting=#{worth_waiting}" }

                {
                  reward:        reward,
                  delay:         delay,
                  present_value: present_value.round(4),
                  discount_rate: Legion::Extensions::Agentic::Executive::Inhibition::Helpers::Constants::DELAY_DISCOUNT_RATE,
                  worth_waiting: worth_waiting
                }
              end

              def check_stroop(automatic:, controlled:, **)
                conflict = inhibition_store.model.stroop_conflict?(automatic, controlled)

                log.debug { "[inhibition] action=check_stroop conflict=#{conflict}" }

                {
                  automatic:  automatic,
                  controlled: controlled,
                  conflict:   conflict,
                  threshold:  Legion::Extensions::Agentic::Executive::Inhibition::Helpers::Constants::STROOP_CONFLICT_THRESHOLD
                }
              end

              def willpower_status(**)
                model = inhibition_store.model
                log.debug { "[inhibition] action=willpower_status status=#{model.willpower_status}" }

                {
                  willpower:    model.willpower.round(4),
                  status:       model.willpower_status,
                  threshold:    Legion::Extensions::Agentic::Executive::Inhibition::Helpers::Constants::WILLPOWER_THRESHOLD,
                  success_rate: model.success_rate.round(4)
                }
              end

              def inhibition_history(**)
                history = inhibition_store.recent_log
                log.debug { "[inhibition] action=inhibition_history count=#{history.size}" }
                { log: history, total: inhibition_store.model.inhibition_log.size }
              end

              def inhibition_stats(**)
                stats = inhibition_store.stats
                log.debug { "[inhibition] action=inhibition_stats impulses=#{stats[:total_impulses]} suppressed=#{stats[:suppressed]}" }
                stats
              end

              private

              def inhibition_store
                @inhibition_store ||= Legion::Extensions::Agentic::Executive::Inhibition::Helpers::InhibitionStore.new
              end

              def detect_impulse_triggers(tick_results)
                detect_emotional_impulse(tick_results)
                detect_competitive_impulse(tick_results)
                detect_reactive_impulse(tick_results)
              end

              def detect_emotional_impulse(tick_results)
                arousal = tick_results.dig(:emotional_evaluation, :arousal)
                return unless arousal && arousal > 0.8

                strength = arousal > 0.95 ? :strong : :moderate
                impulse = inhibition_store.create_impulse(type: :emotional, action: :emotional_reaction, strength: strength)
                return unless impulse

                result = inhibition_store.evaluate_and_apply(impulse)
                log.debug { "[inhibition] action=detect_emotional_impulse strategy=#{result[:strategy]}" }
              end

              def detect_competitive_impulse(tick_results)
                conflict_severity = tick_results.dig(:conflict, :severity)
                return unless conflict_severity && conflict_severity >= 3

                strength = conflict_severity >= 4 ? :strong : :moderate
                impulse = inhibition_store.create_impulse(type: :competitive, action: :conflict_escalation, strength: strength)
                return unless impulse

                result = inhibition_store.evaluate_and_apply(impulse)
                log.debug { "[inhibition] action=detect_competitive_impulse strategy=#{result[:strategy]}" }
              end

              def detect_reactive_impulse(tick_results)
                error_rate = tick_results.dig(:prediction_engine, :error_rate)
                return unless error_rate && error_rate > 0.75

                impulse = inhibition_store.create_impulse(type: :reactive, action: :reactive_correction, strength: :mild)
                return unless impulse

                result = inhibition_store.evaluate_and_apply(impulse)
                log.debug { "[inhibition] action=detect_reactive_impulse strategy=#{result[:strategy]}" }
              end
            end
          end
        end
      end
    end
  end
end
