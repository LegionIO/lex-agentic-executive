# frozen_string_literal: true

require 'legion/logging'

require 'legion/extensions/agentic/executive/decision_fatigue/helpers/constants'
require 'legion/extensions/agentic/executive/decision_fatigue/helpers/decision_record'
require 'legion/extensions/agentic/executive/decision_fatigue/helpers/fatigue_engine'

module Legion
  module Extensions
    module Agentic
      module Executive
        module DecisionFatigue
          module Runners
            # Local callable operations for decision costs and fatigue recovery.
            module DecisionFatigue
              include Legion::Logging::Helper
              include Legion::Extensions::Agentic::Executive::DecisionFatigue::Helpers
              include Legion::Extensions::Helpers::Lex if Legion::Extensions.const_defined?(:Helpers) &&
                                                          Legion::Extensions::Helpers.const_defined?(:Lex)

              def make_decision(label:, decision_type: :routine, complexity: 0.5, **)
                record = fatigue_engine.make_decision(
                  label:         label,
                  decision_type: decision_type,
                  complexity:    complexity
                )
                log.info "[decision_fatigue] action=make_decision status=recorded quality=#{record.quality_at_time.round(2)}"
                record.to_h
              end

              def fatigue_status(**)
                report = fatigue_engine.fatigue_report
                log.debug { "[decision_fatigue] action=fatigue_status total=#{report[:total_decisions]} quality=#{report[:quality_label]}" }
                report
              end

              def rest(amount: nil, **)
                amt = amount || Legion::Extensions::Agentic::Executive::DecisionFatigue::Helpers::Constants::RECOVERY_RATE
                before = fatigue_engine.willpower
                fatigue_engine.rest!(amount: amt)
                after = fatigue_engine.willpower
                log.debug { "[decision_fatigue] action=rest recovered=#{(after - before).round(2)}" }
                {
                  recovered:     (after - before).round(4),
                  willpower:     after.round(4),
                  quality:       fatigue_engine.current_quality.round(4),
                  quality_label: fatigue_engine.quality_label
                }
              end

              def full_rest(**)
                before = fatigue_engine.willpower
                fatigue_engine.full_rest!
                log.info "[decision_fatigue] action=full_rest recovered=#{(1.0 - before).round(2)}"
                {
                  recovered:     (1.0 - before).round(4),
                  willpower:     1.0,
                  quality:       1.0,
                  quality_label: :optimal
                }
              end

              def recent_decisions(limit: 10, **)
                decisions = fatigue_engine.recent_decisions(limit: limit)
                log.debug { "[decision_fatigue] action=recent_decisions count=#{decisions.size}" }
                { decisions: decisions.map(&:to_h), count: decisions.size }
              end

              def decisions_by_type(decision_type:, **)
                decisions = fatigue_engine.decisions_by_type(decision_type: decision_type)
                log.debug { "[decision_fatigue] action=decisions_by_type count=#{decisions.size}" }
                { decisions: decisions.map(&:to_h), count: decisions.size, decision_type: decision_type }
              end

              def quality_trend(window: 10, **)
                trend = fatigue_engine.quality_trend(window: window)
                label = Legion::Extensions::Agentic::Executive::DecisionFatigue::Helpers::Constants.quality_label_for(trend)
                log.debug { "[decision_fatigue] action=quality_trend trend=#{trend.round(2)} label=#{label}" }
                { trend: trend.round(4), label: label, window: window }
              end

              def should_rest(**)
                result = fatigue_engine.should_rest?
                log.debug { "[decision_fatigue] action=should_rest recommended=#{result}" }
                { should_rest: result, willpower: fatigue_engine.willpower.round(4) }
              end
            end
          end
        end
      end
    end
  end
end
