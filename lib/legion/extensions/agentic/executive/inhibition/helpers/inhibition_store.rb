# frozen_string_literal: true

require 'legion/logging'

require 'legion/extensions/agentic/executive/settings'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Inhibition
          # Creates state for impulses and inhibitory control when a receiving client or runner first needs it.
          module Helpers
            # Constructs receiver-owned faculty state lazily and preserves client injection.
            def inhibition_store
              @inhibition_store ||= Legion::Extensions::Agentic::Executive::Inhibition::Helpers::InhibitionStore.new
            end

            # Retains pending impulses and applies the inhibition model to admitted inputs.
            class InhibitionStore
              include Legion::Logging::Helper

              def detect_impulse_triggers(tick_results)
                detect_emotional_impulse(tick_results)
                detect_competitive_impulse(tick_results)
                detect_reactive_impulse(tick_results)
              end

              def detect_emotional_impulse(tick_results)
                arousal = tick_results.dig(:emotional_evaluation, :arousal)
                return unless arousal && arousal > 0.8

                strength = arousal > 0.95 ? :strong : :moderate
                impulse = create_impulse(type: :emotional, action: :emotional_reaction, strength: strength)
                return unless impulse

                result = evaluate_and_apply(impulse)
                log.debug { "[inhibition] action=detect_emotional_impulse strategy=#{result[:strategy]}" }
              end

              def detect_competitive_impulse(tick_results)
                conflict_severity = tick_results.dig(:conflict, :severity)
                return unless conflict_severity && conflict_severity >= 3

                strength = conflict_severity >= 4 ? :strong : :moderate
                impulse = create_impulse(type: :competitive, action: :conflict_escalation, strength: strength)
                return unless impulse

                result = evaluate_and_apply(impulse)
                log.debug { "[inhibition] action=detect_competitive_impulse strategy=#{result[:strategy]}" }
              end

              def detect_reactive_impulse(tick_results)
                error_rate = tick_results.dig(:prediction_engine, :error_rate)
                return unless error_rate && error_rate > 0.75

                impulse = create_impulse(type: :reactive, action: :reactive_correction, strength: :mild)
                return unless impulse

                result = evaluate_and_apply(impulse)
                log.debug { "[inhibition] action=detect_reactive_impulse strategy=#{result[:strategy]}" }
              end

              attr_reader :model, :impulses

              def initialize
                @model = Legion::Extensions::Agentic::Executive::Inhibition::Helpers::InhibitionModel.new
                @impulses = []
                @evaluated_impulses = {}
                @total_impulses = 0
              end

              def create_impulse(type:, action:, strength:, source: nil, context: {}, **)
                return nil unless Legion::Extensions::Agentic::Executive::Inhibition::Helpers::Constants::IMPULSE_TYPES.include?(type.to_sym)

                limit = Legion::Extensions::Agentic::Executive.settings[:inhibition][:max_retained_impulses]
                raise ArgumentError, 'inhibition.max_retained_impulses must be a nonnegative integer' unless limit.is_a?(Integer) && !limit.negative?

                @evaluated_impulses.select! { |id, _| @impulses.any? { |impulse| impulse.id == id } }
                needed = @impulses.size - limit + 1
                if needed.positive?
                  @impulses.select { |impulse| @evaluated_impulses.key?(impulse.id) }.first(needed).each do |impulse|
                    @impulses.delete(impulse)
                    @evaluated_impulses.delete(impulse.id)
                  end
                end
                return nil if @impulses.size >= limit

                resolved_strength = resolve_strength(strength)

                impulse = Legion::Extensions::Agentic::Executive::Inhibition::Helpers::Impulse.new(
                  type:     type,
                  action:   action,
                  strength: resolved_strength,
                  source:   source,
                  context:  context
                )

                @impulses << impulse
                @total_impulses += 1
                impulse
              end

              def evaluate_and_apply(impulse)
                strategy = @model.evaluate_impulse(impulse)
                entry    = @model.apply_strategy(impulse, strategy)
                @evaluated_impulses[impulse.id] = true if @impulses.include?(impulse)
                { strategy: strategy, log_entry: entry }
              end

              def recover
                @model.recover_willpower
              end

              def stats
                {
                  willpower:        @model.willpower.round(4),
                  willpower_status: @model.willpower_status,
                  suppressed:       @model.suppressed_count,
                  failed:           @model.failed_count,
                  redirected:       @model.redirected_count,
                  success_rate:     @model.success_rate.round(4),
                  log_size:         @model.inhibition_log.size,
                  total_impulses:   @total_impulses
                }
              end

              def recent_log(limit = 20)
                @model.inhibition_log.last(limit)
              end

              def resolve_strength(strength)
                return strength if strength.is_a?(Float) || strength.is_a?(Integer)

                Legion::Extensions::Agentic::Executive::Inhibition::Helpers::Constants::IMPULSE_STRENGTHS.fetch(strength.to_sym, Legion::Extensions::Agentic::Executive::Inhibition::Helpers::Constants::IMPULSE_STRENGTHS[:moderate])
              end
            end
          end
        end
      end
    end
  end
end
