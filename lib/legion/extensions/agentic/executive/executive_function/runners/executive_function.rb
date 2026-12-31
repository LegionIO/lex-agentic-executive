# frozen_string_literal: true

require 'legion/logging'

require 'legion/extensions/agentic/executive/executive_function/helpers/ef_component'
require 'legion/extensions/agentic/executive/executive_function/helpers/executive_controller'

module Legion
  module Extensions
    module Agentic
      module Executive
        module ExecutiveFunction
          module Runners
            # Local callable operations for executive resources and control operations.
            module ExecutiveFunction
              include Legion::Logging::Helper
              include Legion::Extensions::Agentic::Executive::ExecutiveFunction::Helpers
              include Legion::Extensions::Helpers::Lex if Legion::Extensions.const_defined?(:Helpers) &&
                                                          Legion::Extensions::Helpers.const_defined?(:Lex)

              def inhibit(target:, reason: :prepotent_response, **)
                result = controller.inhibit(target: target, reason: reason)
                log.debug { "[executive_function] action=inhibit success=#{result[:success]}" }
                result
              end

              def shift_task(from:, to:, **)
                result = controller.shift_task(from: from, to: to)
                log.debug { "[executive_function] action=shift cost=#{result[:switch_cost]&.round(3)} success=#{result[:success]}" }
                result
              end

              def update_wm(slot:, new_value:, old_value: nil, **)
                result = controller.update_wm(slot: slot, old_value: old_value, new_value: new_value)
                log.debug { "[executive_function] action=update_wm success=#{result[:success]}" }
                result
              end

              def common_ef_status(**)
                level = controller.common_ef_level
                log.debug { "[executive_function] common_ef_level=#{level.round(3)}" }
                { success: true, common_ef_level: level, components: controller.to_h[:components] }
              end

              def component_status(component:, **)
                comp = controller.component(component)
                return { success: false, reason: :unknown_component } unless comp

                log.debug { "[executive_function] action=component_status effective=#{comp.effective_capacity.round(3)}" }
                { success: true, component: comp.to_h }
              end

              def can_perform(operation:, **)
                result = case operation.to_sym
                         when :inhibit  then { can_perform: controller.can_inhibit? }
                         when :shift    then { can_perform: controller.can_shift? }
                         when :update   then { can_perform: controller.can_update? }
                         else           { can_perform: false, reason: :unknown_operation }
                         end
                log.debug { "[executive_function] can_perform=#{result[:can_perform]}" }
                result.merge(success: true, operation: operation)
              end

              def task_switch_cost(from:, to:, **)
                cost = from.to_s == to.to_s ? 0.0 : Legion::Extensions::Agentic::Executive::ExecutiveFunction::Helpers::ExecutiveController::SWITCH_COST
                cap  = controller.component(:shifting)&.effective_capacity || 0.0
                log.debug { "[executive_function] task_switch_cost=#{cost}" }
                { success: true, from: from, to: to, switch_cost: cost, shifting_capacity: cap }
              end

              def executive_load(**)
                stats = controller.to_h
                comps = stats[:components]
                load  = comps.values.sum { |c| c[:fatigue] } / comps.size.to_f
                log.debug { "[executive_function] executive_load=#{load.round(3)}" }
                { success: true, executive_load: load.round(4), common_ef_level: stats[:common_ef_level],
                  components: comps }
              end

              def update_executive_function(component:, capacity:, **)
                comp = controller.component(component)
                return { success: false, reason: :unknown_component } unless comp

                clamped = capacity.to_f.clamp(
                  Legion::Extensions::Agentic::Executive::ExecutiveFunction::Helpers::EfComponent::CAPACITY_FLOOR,
                  Legion::Extensions::Agentic::Executive::ExecutiveFunction::Helpers::EfComponent::CAPACITY_CEILING
                )
                comp.instance_variable_set(:@capacity, clamped)
                log.debug { "[executive_function] action=update capacity=#{clamped}" }
                { success: true, component: component, new_capacity: clamped }
              end

              def executive_function_stats(**)
                stats = controller.to_h
                log.debug { "[executive_function] action=executive_function_stats updates=#{stats[:update_count]} inhibitions=#{stats[:inhibition_count]}" }
                { success: true }.merge(stats)
              end
            end
          end
        end
      end
    end
  end
end
