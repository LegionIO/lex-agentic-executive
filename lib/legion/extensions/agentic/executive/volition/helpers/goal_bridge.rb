# frozen_string_literal: true

require 'legion/logging'
require 'legion/extensions/agentic/executive/goal_management/helpers/goal_persistence'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Volition
          module Helpers
            class GoalBridge
              include Legion::Logging::Helper

              def initialize(goal_client:, persistence: nil, **)
                @goal_client = goal_client
                @persistence = persistence || Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::GoalPersistence.new
                @bridged_intentions = @persistence.load_bridge_state.transform_keys(&:to_s)
                @mutex = Mutex.new
              end

              def bridge_intentions(intentions)
                result = { bridged: 0, skipped: 0, duplicates: 0, goal_ids: [], errors: [] }
                return result if intentions.nil? || intentions.empty?

                intentions.each do |intention|
                  outcome = bridge_one(intention)
                  case outcome[:status]
                  when :bridged
                    result[:bridged] += 1
                    result[:goal_ids] << outcome[:goal_id]
                  when :skipped   then result[:skipped] += 1
                  when :duplicate then result[:duplicates] += 1
                  when :error     then result[:errors] << outcome[:error]
                  end
                end

                @mutex.synchronize { @persistence.save_bridge_state(@bridged_intentions) }
                if result[:errors].any?
                  log.warn "[goal_bridge] action=bridge bridged=#{result[:bridged]} rejected=#{result[:errors].size}"
                elsif result[:bridged].positive?
                  log.info "[goal_bridge] action=bridge bridged=#{result[:bridged]}"
                else
                  log.debug { "[goal_bridge] action=bridge skipped=#{result[:skipped]} duplicates=#{result[:duplicates]}" }
                end
                result
              end

              private

              def bridge_one(intention)
                return { status: :skipped } unless intention[:state] == :active

                intent_key = "#{intention[:drive]}:#{intention[:domain]}:#{intention[:goal]}"
                @mutex.synchronize do
                  return { status: :duplicate } if @bridged_intentions.key?(intent_key)

                  goal_result = @goal_client.add_goal(
                    content:   intention[:goal],
                    parent_id: nil,
                    domain:    intention[:domain],
                    priority:  intention[:salience],
                    deadline:  nil
                  )

                  if goal_result[:success]
                    @bridged_intentions[intent_key] = goal_result[:goal][:id]
                    { status: :bridged, goal_id: goal_result[:goal][:id] }
                  else
                    { status: :error, error: goal_result[:error] }
                  end
                end
              end
            end
          end
        end
      end
    end
  end
end
