# frozen_string_literal: true

require 'legion/logging'

require 'legion/extensions/agentic/executive/flexibility/helpers/constants'
require 'legion/extensions/agentic/executive/flexibility/helpers/task_set'
require 'legion/extensions/agentic/executive/flexibility/helpers/flexibility_engine'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Flexibility
          module Runners
            # Local callable operations for task sets and switching costs.
            module CognitiveFlexibility
              include Legion::Logging::Helper
              include Legion::Extensions::Agentic::Executive::Flexibility::Helpers
              extend self

              def create_task_set(name:, domain: :general, **)
                ts = engine.create_task_set(name: name, domain: domain)
                log.debug { "[cognitive_flexibility] action=create_task_set success=#{!ts.nil?}" }
                ts ? { success: true, task_set: ts.to_h } : { success: false, reason: :limit_reached }
              end

              def add_rule(set_id:, type:, condition:, action:, **)
                rule = engine.add_rule(set_id: set_id.to_sym, type: type.to_sym, condition: condition, action: action)
                log.debug { "[cognitive_flexibility] action=add_rule success=#{!rule.nil?}" }
                rule ? { success: true, rule: rule } : { success: false, reason: :invalid }
              end

              def switch_set(set_id:, **)
                ts = engine.switch_to(set_id: set_id.to_sym)
                log.debug { "[cognitive_flexibility] action=switch_set success=#{!ts.nil?}" }
                if ts
                  { success: true, task_set: ts.to_h, switch_cost: engine.switch_cost.round(4) }
                else
                  { success: false, reason: :not_found }
                end
              end

              def current_task_set(**)
                cs = engine.current_set
                log.debug { "[cognitive_flexibility] action=current_task_set found=#{!cs.nil?}" }
                cs ? { success: true, task_set: cs.to_h } : { success: true, task_set: nil }
              end

              def available_sets(**)
                sets = engine.available_sets
                log.debug { "[cognitive_flexibility] action=available_sets count=#{sets.size}" }
                { success: true, sets: sets, count: sets.size }
              end

              def flexibility_level(**)
                level = {
                  success:       true,
                  flexibility:   engine.flexibility.round(4),
                  label:         engine.flexibility_label,
                  perseverating: engine.perseverating?,
                  switch_cost:   engine.switch_cost.round(4)
                }
                log.debug { "[cognitive_flexibility] action=flexibility_level flexibility=#{level[:flexibility]} switch_cost=#{level[:switch_cost]}" }
                level
              end

              def update_cognitive_flexibility(**)
                prior = engine.switch_cost
                engine.tick
                log.debug { "[cognitive_flexibility] action=tick switch_cost=#{engine.switch_cost.round(4)}" } if prior != engine.switch_cost
                { success: true, switch_cost: engine.switch_cost.round(4) }
              end

              def cognitive_flexibility_stats(**)
                stats = engine.to_h
                log.debug { "[cognitive_flexibility] action=cognitive_flexibility_stats sets=#{stats[:set_count]} switches=#{stats[:switch_count]}" }
                { success: true, stats: stats }
              end
            end
          end
        end
      end
    end
  end
end
