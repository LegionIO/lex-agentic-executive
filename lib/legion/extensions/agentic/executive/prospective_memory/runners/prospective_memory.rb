# frozen_string_literal: true

require 'legion/logging'

require 'legion/extensions/agentic/executive/prospective_memory/helpers/constants'
require 'legion/extensions/agentic/executive/prospective_memory/helpers/intention'
require 'legion/extensions/agentic/executive/prospective_memory/helpers/prospective_engine'

module Legion
  module Extensions
    module Agentic
      module Executive
        module ProspectiveMemory
          module Runners
            # Local callable operations for future intentions and their triggers.
            module ProspectiveMemory
              include Legion::Logging::Helper
              include Legion::Extensions::Agentic::Executive::ProspectiveMemory::Helpers
              include Legion::Extensions::Helpers::Lex if Legion::Extensions.const_defined?(:Helpers) &&
                                                          Legion::Extensions::Helpers.const_defined?(:Lex)

              def create_intention(description:, trigger_type:, trigger_condition:,
                                   urgency: Legion::Extensions::Agentic::Executive::ProspectiveMemory::Helpers::Constants::DEFAULT_URGENCY,
                                   domain: nil, expires_at: nil, **)
                unless Legion::Extensions::Agentic::Executive::ProspectiveMemory::Helpers::Constants::TRIGGER_TYPES.include?(trigger_type)
                  log.warn '[prospective_memory] action=create_intention status=rejected reason=invalid_trigger_type'
                  return { success: false, error: :invalid_trigger_type, valid_types: Legion::Extensions::Agentic::Executive::ProspectiveMemory::Helpers::Constants::TRIGGER_TYPES }
                end

                intention = prospective_engine.create_intention(
                  description:       description,
                  trigger_type:      trigger_type,
                  trigger_condition: trigger_condition,
                  urgency:           urgency,
                  domain:            domain,
                  expires_at:        expires_at
                )

                log.debug { "[prospective_memory] action=create_intention status=created type=#{trigger_type}" }

                { success: true, created: true, intention: intention.to_h }
              end

              def monitor_intention(intention_id:, **)
                intention = prospective_engine.monitor_intention(intention_id: intention_id)
                if intention
                  log.debug { '[prospective_memory] action=monitor_intention status=monitoring' }
                  { success: true, updated: true, intention: intention.to_h }
                else
                  { success: false, updated: false, reason: :not_found }
                end
              end

              def trigger_intention(intention_id:, **)
                intention = prospective_engine.trigger_intention(intention_id: intention_id)
                if intention
                  log.info '[prospective_memory] action=trigger_intention status=triggered'
                  { success: true, updated: true, intention: intention.to_h }
                else
                  { success: false, updated: false, reason: :not_found }
                end
              end

              def execute_intention(intention_id:, **)
                intention = prospective_engine.execute_intention(intention_id: intention_id)
                if intention
                  log.info '[prospective_memory] action=execute_intention status=executed'
                  { success: true, updated: true, intention: intention.to_h }
                else
                  { success: false, updated: false, reason: :not_found }
                end
              end

              def cancel_intention(intention_id:, **)
                intention = prospective_engine.cancel_intention(intention_id: intention_id)
                if intention
                  log.debug { '[prospective_memory] action=cancel_intention status=cancelled' }
                  { success: true, updated: true, intention: intention.to_h }
                else
                  { success: false, updated: false, reason: :not_found }
                end
              end

              def check_expirations(**)
                expired_count = prospective_engine.check_expirations
                log.debug { "[prospective_memory] action=check_expirations expired=#{expired_count}" } if expired_count.positive?
                { success: true, expired_count: expired_count }
              end

              def pending_intentions(**)
                intentions = prospective_engine.pending_intentions
                log.debug { "[prospective_memory] action=pending_intentions count=#{intentions.size}" }
                { success: true, intentions: intentions.map(&:to_h), count: intentions.size }
              end

              def monitoring_intentions(**)
                intentions = prospective_engine.monitoring_intentions
                log.debug { "[prospective_memory] action=monitoring_intentions count=#{intentions.size}" }
                { success: true, intentions: intentions.map(&:to_h), count: intentions.size }
              end

              def triggered_intentions(**)
                intentions = prospective_engine.triggered_intentions
                log.debug { "[prospective_memory] action=triggered_intentions count=#{intentions.size}" }
                { success: true, intentions: intentions.map(&:to_h), count: intentions.size }
              end

              def intentions_by_domain(domain:, **)
                intentions = prospective_engine.by_domain(domain: domain)
                log.debug { "[prospective_memory] action=intentions_by_domain count=#{intentions.size}" }
                { success: true, intentions: intentions.map(&:to_h), count: intentions.size, domain: domain }
              end

              def intentions_by_urgency(min_urgency: 0.5, **)
                intentions = prospective_engine.by_urgency(min_urgency: min_urgency)
                log.debug { "[prospective_memory] action=intentions_by_urgency count=#{intentions.size}" }
                { success: true, intentions: intentions.map(&:to_h), count: intentions.size }
              end

              def most_urgent_intentions(limit: 5, **)
                intentions = prospective_engine.most_urgent(limit: limit)
                log.debug { "[prospective_memory] action=most_urgent_intentions count=#{intentions.size}" }
                { success: true, intentions: intentions.map(&:to_h), count: intentions.size }
              end

              def decay_urgency(**)
                prospective_engine.decay_all_urgency do |changed|
                  log.debug { "[prospective_memory] action=decay_urgency changed=#{changed}" } if changed.positive?
                end

                { success: true, decayed: true }
              end

              def execution_rate(**)
                rate = prospective_engine.execution_rate
                log.debug { "[prospective_memory] action=execution_rate rate=#{rate.round(4)}" }
                { success: true, execution_rate: rate }
              end

              def intention_report(**)
                report = prospective_engine.intention_report
                log.debug { "[prospective_memory] action=intention_report total=#{report[:total]}" }
                { success: true }.merge(report)
              end
            end
          end
        end
      end
    end
  end
end
