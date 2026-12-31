# frozen_string_literal: true

require 'legion/cache'
require 'legion/json'
require 'legion/extensions/agentic/executive/settings'

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          module Helpers
            # Saves and restores goal and bridge records through native Cache.
            class GoalPersistence
              include Legion::Cache::Helper
              include Legion::JSON::Helper

              class WriteConflict < StandardError; end

              def initialize(namespace: 'legion_goals', **)
                @namespace = namespace
              end

              def cache_default_ttl
                ttl = Legion::Extensions::Agentic::Executive.settings[:goal_cache_ttl]
                raise ArgumentError, 'goal_cache_ttl must be a positive integer' unless ttl.is_a?(Integer) && ttl.positive?

                ttl
              end

              def save_goal(goal_hash, &accepted)
                return false unless cache_connected?

                index = read_writable_index
                return false unless index

                encoded = json_dump(goal_hash)
                committed = cache_cas(goal_key(goal_hash[:id])) do
                  verify_accepted(accepted)
                  encoded
                end
                return false unless committed == encoded

                update_index(goal_hash[:id], :add, index, &accepted)
              rescue Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::GoalPersistence::WriteConflict => e
                handle_exception(e, level: :warn, operation: :save_goal)
                false
              end

              def load_goal(id)
                return unless cache_connected?

                raw = cache_get(goal_key(id))
                decode(raw, operation: :load_goal) if raw
              end

              def delete_goal(id)
                return false unless cache_connected?

                index = read_writable_index
                return false unless index

                cache_delete(goal_key(id))
                update_index(id, :remove, index)
              end

              def save_all(goals_hash)
                return false unless cache_connected?

                goals_hash.each_value.map { |goal| save_goal(goal.to_h) }.all?
              end

              def load_all
                return {} unless cache_connected?

                goals = load_index.each_with_object({}) do |id, result|
                  goal = load_goal(id)
                  result[id] = goal if goal.is_a?(Hash) && goal[:id] == id
                end
                log.info "[goal_persistence] rehydrated #{goals.size} goals from cache"
                goals
              end

              def save_bridge_state(bridge_hash, &accepted)
                return false unless cache_connected?

                encoded = json_dump(bridge_hash)
                committed = cache_cas(bridge_key) do
                  verify_accepted(accepted)
                  encoded
                end
                committed == encoded && (!accepted || accepted.call)
              rescue Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::GoalPersistence::WriteConflict => e
                handle_exception(e, level: :warn, operation: :save_bridge_state)
                false
              end

              def load_bridge_state
                return {} unless cache_connected?

                raw = cache_get(bridge_key)
                state = decode(raw, operation: :load_bridge_state) if raw
                state.is_a?(Hash) ? state : {}
              end

              def goal_key(id) = "#{@namespace}:goal:#{id}"
              def index_key = "#{@namespace}:index"
              def bridge_key = "#{@namespace}:bridge"

              def update_index(id, operation, index, &accepted)
                2.times do |attempt|
                  raw, ids = index
                  case operation
                  when :add    then ids << id unless ids.include?(id)
                  when :remove then ids.delete(id)
                  end
                  encoded = json_dump(ids)
                  begin
                    committed = cache_cas(index_key) do |current|
                      verify_accepted(accepted)
                      unless current == raw
                        raise Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::GoalPersistence::WriteConflict,
                              'Goal index changed before persistence', cause: nil
                      end

                      encoded
                    end
                    return committed == encoded && (!accepted || accepted.call)
                  rescue Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::GoalPersistence::WriteConflict => e
                    if attempt.positive? || (accepted && !accepted.call)
                      handle_exception(e, level: :warn, operation: :update_index)
                      return false
                    end

                    index = read_writable_index
                    return false unless index
                  end
                end
              end

              def read_writable_index
                raw = cache_get(index_key)
                ids = raw ? decode(raw, operation: :load_index) : []
                [raw, ids] if ids.is_a?(Array)
              end

              def verify_accepted(accepted)
                return if !accepted || accepted.call

                raise Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::GoalPersistence::WriteConflict,
                      'Goal changed before persistence', cause: nil
              end

              def load_index
                raw = cache_get(index_key)
                ids = decode(raw, operation: :load_index) if raw
                ids.is_a?(Array) ? ids : []
              end

              def decode(raw, operation:, **)
                json_load(raw)
              rescue Legion::JSON::ParseError => e
                handle_exception(e, level: :warn, operation: operation)
                nil
              end
            end
          end
        end
      end
    end
  end
end
