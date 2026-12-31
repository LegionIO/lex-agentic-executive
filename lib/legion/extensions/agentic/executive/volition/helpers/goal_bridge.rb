# frozen_string_literal: true

require 'legion/logging'
require 'concurrent/mvar'
require 'legion/extensions/agentic/executive/goal_management/helpers/goal_persistence'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Volition
          module Helpers
            # Converts active intentions into goals while retaining legacy duplicate keys.
            class GoalBridge
              include Legion::Logging::Helper

              # A temporary per-intention claim; only completed goal IDs enter the cache.
              Creation = Struct.new(:token, :owner, :users, keyword_init: true)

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

                persist_bridge_state
                if result[:errors].any?
                  log.warn "[goal_bridge] action=bridge bridged=#{result[:bridged]} rejected=#{result[:errors].size}"
                elsif result[:bridged].positive?
                  log.info "[goal_bridge] action=bridge bridged=#{result[:bridged]}"
                else
                  log.debug { "[goal_bridge] action=bridge skipped=#{result[:skipped]} duplicates=#{result[:duplicates]}" }
                end
                result
              end

              def bridge_one(intention)
                return { status: :skipped } unless intention[:state] == :active

                intent_key = "#{intention[:drive]}:#{intention[:domain]}:#{intention[:goal]}"
                Thread.handle_interrupt(::Exception => :never) do
                  creation = capture_creation(intent_key)
                  return { status: :duplicate } unless creation

                  taken = false
                  begin
                    Thread.handle_interrupt(::Exception => :on_blocking) { creation.token.take }
                    taken = true
                    Thread.handle_interrupt(::Exception => :immediate) { finish_creation(intent_key, creation, intention) }
                  ensure
                    release_creation(intent_key, creation)
                    creation.token.put(true) if taken
                  end
                end
              end

              def capture_creation(intent_key)
                @mutex.synchronize do
                  current = @bridged_intentions[intent_key]
                  if current.is_a?(Legion::Extensions::Agentic::Executive::Volition::Helpers::GoalBridge::Creation)
                    raise ThreadError, 'recursive intention creation' if current.owner.equal?(Thread.current)

                    current.users += 1
                    current
                  elsif @bridged_intentions.key?(intent_key)
                    nil
                  else
                    @bridged_intentions[intent_key] = Legion::Extensions::Agentic::Executive::Volition::Helpers::GoalBridge::Creation.new(
                      token: Concurrent::MVar.new(true), owner: nil, users: 1
                    )
                  end
                end
              end

              def finish_creation(intent_key, creation, intention)
                @mutex.synchronize do
                  return { status: :duplicate } unless @bridged_intentions[intent_key].equal?(creation)

                  creation.owner = Thread.current
                end
                goal_result = @goal_client.add_goal(content: intention[:goal], parent_id: nil, domain: intention[:domain],
                                                    priority: intention[:salience], deadline: nil)
                return { status: :error, error: goal_result[:error] } unless goal_result[:success]

                goal_id = goal_result[:goal][:id]
                @mutex.synchronize { @bridged_intentions[intent_key] = goal_id }
                { status: :bridged, goal_id: goal_id }
              end

              def release_creation(intent_key, creation)
                @mutex.synchronize do
                  creation.owner = nil if creation.owner.equal?(Thread.current)
                  creation.users -= 1
                  @bridged_intentions.delete(intent_key) if creation.users.zero? && @bridged_intentions[intent_key].equal?(creation)
                end
              end

              def completed_snapshot
                @mutex.synchronize do
                  completed = @bridged_intentions.reject do |_key, value|
                    value.is_a?(Legion::Extensions::Agentic::Executive::Volition::Helpers::GoalBridge::Creation)
                  end
                  completed.transform_values { |id| id.is_a?(String) ? id.dup : id }
                end
              end

              def persist_bridge_state
                snapshot = completed_snapshot
                saved = @persistence.save_bridge_state(snapshot) { completed_snapshot == snapshot }
                log.warn '[goal_bridge] action=persist status=failed' unless saved
                saved
              end
            end
          end
        end
      end
    end
  end
end
