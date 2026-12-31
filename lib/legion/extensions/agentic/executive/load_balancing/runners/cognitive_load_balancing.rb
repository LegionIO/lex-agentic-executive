# frozen_string_literal: true

require 'legion/logging'

module Legion
  module Extensions
    module Agentic
      module Executive
        module LoadBalancing
          module Runners
            # Local callable operations for subsystem load and rebalancing.
            module CognitiveLoadBalancing
              include Legion::Logging::Helper
              include Legion::Extensions::Helpers::Lex if defined?(Legion::Extensions::Helpers::Lex)

              def register_cognitive_subsystem(name:, subsystem_type: :general,
                                               capacity: nil, **)
                cap = capacity || Legion::Extensions::Agentic::Executive::LoadBalancing::Helpers::Constants::DEFAULT_CAPACITY
                sub = engine.register_subsystem(name: name, subsystem_type: subsystem_type,
                                                capacity: cap)
                log.debug { '[load_balancing] action=register_cognitive_subsystem status=registered' }
                { success: true }.merge(sub.to_h)
              end

              def assign_cognitive_load(subsystem_id:, amount:, **)
                result = engine.assign_load(subsystem_id: subsystem_id, amount: amount)
                log.debug { "[load_balancing] action=assign_cognitive_load found=#{!result.nil?}" }
                return { success: false, error: 'subsystem not found' } unless result

                { success: true }.merge(result.to_h)
              end

              def shed_cognitive_load(subsystem_id:, amount:, **)
                result = engine.shed_load(subsystem_id: subsystem_id, amount: amount)
                log.debug { "[load_balancing] action=shed_cognitive_load found=#{!result.nil?}" }
                return { success: false, error: 'subsystem not found' } unless result

                { success: true, shed: result }
              end

              def auto_assign_load(amount:, subsystem_type: nil, **)
                result = engine.auto_assign(amount: amount, subsystem_type: subsystem_type)
                log.warn '[load_balancing] action=auto_assign_load status=deferred reason=no_available_subsystem' unless result
                return { success: false, error: 'no available subsystem' } unless result

                { success: true, assigned_to: result.name }.merge(result.to_h)
              end

              def rebalance_cognitive_load(**)
                transfers = engine.rebalance
                log.info "[load_balancing] action=rebalance_cognitive_load transfers=#{transfers}" if transfers.positive?
                { success: true, transfers: transfers, stats: engine.to_h }
              end

              def overloaded_subsystems_report(**)
                subs = engine.overloaded_subsystems
                log.debug { "[load_balancing] action=overloaded_subsystems_report count=#{subs.size}" }
                { success: true, count: subs.size, subsystems: subs.map(&:to_h) }
              end

              def most_loaded_report(limit: 5, **)
                subs = engine.most_loaded(limit: limit)
                log.debug { "[load_balancing] action=most_loaded_report count=#{subs.size}" }
                { success: true, limit: limit, subsystems: subs.map(&:to_h) }
              end

              def cognitive_load_balance_report(**)
                report = engine.balance_report
                log.debug { "[load_balancing] action=cognitive_load_balance_report subsystems=#{report[:total_subsystems]} overloaded=#{report[:overloaded_count]}" }
                report
              end

              def cognitive_load_balancing_stats(**)
                stats = engine.to_h
                log.debug { "[load_balancing] action=cognitive_load_balancing_stats subsystems=#{stats[:total_subsystems]}" }
                stats
              end
            end
          end
        end
      end
    end
  end
end
