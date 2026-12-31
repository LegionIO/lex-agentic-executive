# frozen_string_literal: true

require 'legion/extensions/agentic/executive/settings'
require 'legion/extensions/agentic/executive/volition/helpers/intention'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Volition
          module Helpers
            # Derives drives and candidate intentions from current cognitive signals.
            module DriveSynthesizer
              extend self

              def synthesize(tick_results: {}, cognitive_state: {}, **)
                drives = {}
                drives[:curiosity] = compute_curiosity_drive(tick_results, cognitive_state)
                drives[:corrective] = compute_corrective_drive(cognitive_state)
                drives[:urgency] = compute_urgency_drive(tick_results, cognitive_state)
                drives[:epistemic] = compute_epistemic_drive(tick_results, cognitive_state)
                drives[:social] = compute_social_drive(cognitive_state)
                drives
              end

              def weighted_drives(drives)
                weights = Legion::Extensions::Agentic::Executive.settings[:volition][:drive_weights]
                drives.each_with_object({}) do |(drive, strength), result|
                  weight = weights.fetch(drive, 0.0)
                  result[drive] = {
                    raw:      strength,
                    weighted: (strength * weight).round(4),
                    weight:   weight
                  }
                end
              end

              def dominant_drive(drives)
                return nil if drives.empty?

                weighted = weighted_drives(drives)
                weighted.max_by { |_, data| data[:weighted] }&.first
              end

              def generate_intentions(drives, cognitive_state: {}, **)
                intentions = []

                threshold = Legion::Extensions::Agentic::Executive.settings[:volition][:drive_threshold]
                drives.each do |drive, strength|
                  next if strength < threshold

                  intention = build_intention_for_drive(drive, strength, cognitive_state)
                  intentions << intention if intention
                end

                intentions.sort_by { |i| -(i[:salience] || 0) }
              end

              def compute_curiosity_drive(tick_results, cognitive_state)
                curiosity = cognitive_state[:curiosity] || {}
                wonder_data = tick_results[:working_memory_integration] || {}

                intensity = curiosity[:intensity] || wonder_data[:curiosity_intensity] || 0.0
                active_count = curiosity[:active_count] || wonder_data[:active_wonders] || 0

                values = Legion::Extensions::Agentic::Executive.settings[:volition]
                weight = values[:signal_weights][:intensity]
                count_factor = normalized_count(count: active_count, scale: values[:count_scales][:wonders])
                ((intensity * weight) + (count_factor * (1.0 - weight))).clamp(0.0, 1.0)
              end

              def compute_corrective_drive(cognitive_state)
                reflection = cognitive_state[:reflection] || {}
                health = reflection[:health] || 1.0
                pending = reflection[:pending_adaptations] || 0

                health_gap = 1.0 - health
                values = Legion::Extensions::Agentic::Executive.settings[:volition]
                weight = values[:signal_weights][:health_gap]
                pending_factor = normalized_count(count: pending, scale: values[:count_scales][:adaptations])
                ((health_gap * weight) + (pending_factor * (1.0 - weight))).clamp(0.0, 1.0)
              end

              def compute_urgency_drive(tick_results, cognitive_state)
                gut = tick_results[:gut_instinct] || cognitive_state[:gut] || {}
                emotion = tick_results[:emotional_evaluation] || {}

                arousal = gut[:arousal] if gut.fetch(:reliable, true) == true
                arousal ||= emotion[:arousal] || cognitive_state.dig(:emotion, :arousal) || 0.0
                gut_signal = extract_gut_strength(gut)

                weight = Legion::Extensions::Agentic::Executive.settings[:volition][:signal_weights][:arousal]
                ((arousal * weight) + (gut_signal * (1.0 - weight))).clamp(0.0, 1.0)
              end

              def compute_epistemic_drive(tick_results, cognitive_state)
                pred = tick_results[:prediction_engine] || {}
                pred_state = cognitive_state[:prediction] || {}

                return 0.0 if pred.empty? && pred_state.empty?

                confidence = pred[:confidence] || pred_state[:confidence] || 1.0
                pending = pred_state[:pending_count] || 0

                confidence_gap = 1.0 - confidence
                values = Legion::Extensions::Agentic::Executive.settings[:volition]
                weight = values[:signal_weights][:confidence_gap]
                pending_factor = normalized_count(count: pending, scale: values[:count_scales][:predictions])
                ((confidence_gap * weight) + (pending_factor * (1.0 - weight))).clamp(0.0, 1.0)
              end

              def compute_social_drive(cognitive_state)
                mesh = cognitive_state[:mesh] || {}
                trust = cognitive_state[:trust] || {}

                return 0.0 if mesh.empty? && trust.empty?

                peer_count = mesh[:peer_count] || 0
                trust_level = trust[:avg_composite] || 0.0

                values = Legion::Extensions::Agentic::Executive.settings[:volition]
                weight = values[:signal_weights][:peers]
                peer_factor = normalized_count(count: peer_count, scale: values[:count_scales][:peers])
                ((peer_factor * weight) + (trust_level * (1.0 - weight))).clamp(0.0, 1.0)
              end

              def normalized_count(count:, scale:, **)
                raise ArgumentError, 'drive count scale must be positive and finite' unless scale.is_a?(Numeric) && scale.finite? && scale.positive?

                [count.fdiv(scale), 1.0].min
              end

              def extract_gut_strength(gut)
                return 0.0 unless gut.fetch(:reliable, true) == true

                strengths = Legion::Extensions::Agentic::Executive.settings[:volition][:gut_strength]
                strengths.fetch(gut[:signal], 0.0)
              end

              def build_intention_for_drive(drive, strength, cognitive_state)
                case drive
                when :curiosity  then build_curiosity_intention(strength, cognitive_state)
                when :corrective then build_corrective_intention(strength, cognitive_state)
                when :urgency    then build_urgency_intention(strength, cognitive_state)
                when :epistemic  then build_epistemic_intention(strength, cognitive_state)
                when :social     then build_social_intention(strength, cognitive_state)
                end
              end

              def build_curiosity_intention(strength, cognitive_state)
                question = cognitive_state.dig(:curiosity, :top_question) || 'explore knowledge gaps'
                domain = cognitive_state.dig(:curiosity, :top_domain) || :general
                source = Legion::Extensions::Agentic::Executive::Volition::Helpers::Intention.copy_source(source: cognitive_state.dig(:curiosity, :source))
                Legion::Extensions::Agentic::Executive::Volition::Helpers::Intention.new_intention(
                  drive: :curiosity, domain: domain, goal: question, salience: strength, context: source ? { source: source } : {}
                )
              end

              def build_corrective_intention(strength, cognitive_state)
                severity = cognitive_state.dig(:reflection, :recent_severity) || 'cognitive health'
                Legion::Extensions::Agentic::Executive::Volition::Helpers::Intention.new_intention(
                  drive: :corrective, domain: :self, goal: "address #{severity}", salience: strength
                )
              end

              def build_urgency_intention(strength, _cognitive_state)
                Legion::Extensions::Agentic::Executive::Volition::Helpers::Intention.new_intention(
                  drive: :urgency, domain: :general, goal: 'respond to urgent signal', salience: strength
                )
              end

              def build_epistemic_intention(strength, _cognitive_state)
                Legion::Extensions::Agentic::Executive::Volition::Helpers::Intention.new_intention(
                  drive: :epistemic, domain: :general, goal: 'reduce prediction uncertainty', salience: strength
                )
              end

              def build_social_intention(strength, _cognitive_state)
                Legion::Extensions::Agentic::Executive::Volition::Helpers::Intention.new_intention(
                  drive: :social, domain: :general, goal: 'engage with peer agents', salience: strength
                )
              end

              def evaluate_proactive_outreach(tick_results, bond_state)
                return nil unless bond_state.is_a?(Hash) && bond_state[:partner_bond]

                partner = bond_state[:partner_bond]
                return nil if partner[:style] == :avoidant

                triggers = collect_proactive_triggers(tick_results, partner)
                return nil if triggers.empty?

                order = Legion::Extensions::Agentic::Executive.settings[:volition][:priority_order]
                best = triggers.min_by { |trigger| order[trigger[:priority]] }
                { type: Legion::Extensions::Agentic::Executive::Volition::Helpers::Constants::PROACTIVE_INTENT_TYPE, trigger: best, all_triggers: triggers }
              end

              def collect_proactive_triggers(tick_results, partner)
                triggers = []

                threshold = Legion::Extensions::Agentic::Executive.settings[:volition][:insight_threshold]
                insight = tick_results.dig(:dream_reflection, :insight)
                triggers << { reason: :insight, content: insight, priority: :low } if insight.is_a?(String) && insight.length > threshold

                triggers << { reason: :check_in, content: nil, priority: :normal } if partner[:absence_exceeds_pattern]

                (partner[:milestones_today] || []).each do |ms|
                  desc = ms.is_a?(Hash) ? (ms[:description] || ms['description']) : ms.to_s
                  triggers << { reason: :milestone, content: desc, priority: :low }
                end

                agenda = tick_results.dig(:agenda_formation, :agenda) || []
                agenda.select { |a| a[:domain] == :partner }.each do |item|
                  triggers << { reason: :curiosity, content: item[:question], priority: :low }
                end

                triggers
              end
            end
          end
        end
      end
    end
  end
end
