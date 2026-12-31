# frozen_string_literal: true

require 'legion/logging'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Triage
          module Runners
            module CognitiveTriage
              include Legion::Logging::Helper
              include Legion::Extensions::Helpers::Lex if defined?(Legion::Extensions::Helpers::Lex)

              def add_demand(description:, domain: :general, severity: :moderate, urgency: :soon, engine: nil, **)
                eng = engine || default_engine
                demand = eng.add_demand(
                  description: description, domain: domain, severity: severity, urgency: urgency
                )
                log.debug { '[triage] action=add_demand status=added' }
                { success: true, demand: demand.to_h, capacity: eng.capacity }
              end

              def process_demand(demand_id:, engine: nil, **)
                eng = engine || default_engine
                demand = eng.process_demand(demand_id: demand_id)
                log.debug { "[triage] action=process_demand accepted=#{!demand.nil?}" }
                return { success: false, error: 'demand not found or not active' } unless demand

                { success: true, demand: demand.to_h }
              end

              def complete_demand(demand_id:, engine: nil, **)
                eng = engine || default_engine
                demand = eng.complete_demand(demand_id: demand_id)
                log.info '[triage] action=complete_demand status=completed' if demand
                return { success: false, error: 'demand not found' } unless demand

                { success: true, demand: demand.to_h, capacity: eng.capacity }
              end

              def defer_demand(demand_id:, engine: nil, **)
                eng = engine || default_engine
                demand = eng.defer_demand(demand_id: demand_id)
                log.debug { "[triage] action=defer_demand accepted=#{!demand.nil?}" }
                return { success: false, error: 'demand not found or not active' } unless demand

                { success: true, demand: demand.to_h, capacity: eng.capacity }
              end

              def drop_demand(demand_id:, engine: nil, **)
                eng = engine || default_engine
                demand = eng.drop_demand(demand_id: demand_id)
                log.debug { "[triage] action=drop_demand accepted=#{!demand.nil?}" }
                return { success: false, error: 'demand not found or not active' } unless demand

                { success: true, demand: demand.to_h, capacity: eng.capacity }
              end

              def next_demand(engine: nil, **)
                eng = engine || default_engine
                demand = eng.next_demand
                return { success: true, found: false } unless demand

                log.debug { '[triage] action=next_demand found=true' }
                { success: true, found: true, demand: demand.to_h }
              end

              def active_demands(engine: nil, **)
                eng = engine || default_engine
                demands = eng.active_demands
                log.debug { "[triage] action=active_demands count=#{demands.size}" }
                { success: true, demands: demands.map(&:to_h), count: demands.size }
              end

              def red_demands(engine: nil, **)
                eng = engine || default_engine
                demands = eng.red_demands
                log.debug { "[triage] action=red_demands count=#{demands.size}" }
                { success: true, demands: demands.map(&:to_h), count: demands.size }
              end

              def demands_by_severity(severity:, engine: nil, **)
                eng = engine || default_engine
                demands = eng.demands_by_severity(severity: severity)
                log.debug { "[triage] action=demands_by_severity count=#{demands.size}" }
                { success: true, demands: demands.map(&:to_h), count: demands.size }
              end

              def demands_by_domain(domain:, engine: nil, **)
                eng = engine || default_engine
                demands = eng.demands_by_domain(domain: domain)
                log.debug { "[triage] action=demands_by_domain count=#{demands.size}" }
                { success: true, demands: demands.map(&:to_h), count: demands.size }
              end

              def capacity_status(engine: nil, **)
                eng = engine || default_engine
                result = {
                  success:        true,
                  capacity:       eng.capacity,
                  capacity_label: eng.capacity_label,
                  overloaded:     eng.overloaded?,
                  queue_pressure: eng.queue_pressure,
                  queue_label:    eng.queue_label
                }
                log.debug { "[triage] action=capacity_status overloaded=#{result[:overloaded]} queue_pressure=#{result[:queue_pressure]}" }
                result
              end

              def triage_report(engine: nil, **)
                eng = engine || default_engine
                report = eng.triage_report
                log.debug { "[triage] action=triage_report active=#{report[:active_count]} deferred=#{report[:deferred]}" }
                { success: true, report: report }
              end

              private

              def default_engine
                @default_engine ||= Legion::Extensions::Agentic::Executive::Triage::Helpers::TriageEngine.new
              end
            end
          end
        end
      end
    end
  end
end
