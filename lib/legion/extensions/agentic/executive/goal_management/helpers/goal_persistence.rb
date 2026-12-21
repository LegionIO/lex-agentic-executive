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
            class GoalPersistence
              include Legion::Cache::Helper
              include Legion::JSON::Helper

              def initialize(namespace: 'legion_goals', **)
                @namespace = namespace
              end

              def cache_default_ttl
                ttl = Legion::Extensions::Agentic::Executive.settings[:goal_cache_ttl]
                raise ArgumentError, 'goal_cache_ttl must be a positive integer' unless ttl.is_a?(Integer) && ttl.positive?

                ttl
              end

              def save_goal(goal_hash)
                return false unless cache_connected?
                return false unless cache_set(goal_key(goal_hash[:id]), json_dump(goal_hash))

                update_index(goal_hash[:id], :add)
              end

              def load_goal(id)
                return unless cache_connected?

                raw = cache_get(goal_key(id))
                decode(raw, operation: :load_goal) if raw
              end

              def delete_goal(id)
                return false unless cache_connected?

                cache_delete(goal_key(id))
                update_index(id, :remove)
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

              def save_bridge_state(bridge_hash)
                return false unless cache_connected?

                cache_set(bridge_key, json_dump(bridge_hash))
              end

              def load_bridge_state
                return {} unless cache_connected?

                raw = cache_get(bridge_key)
                state = decode(raw, operation: :load_bridge_state) if raw
                state.is_a?(Hash) ? state : {}
              end

              private

              def goal_key(id) = "#{@namespace}:goal:#{id}"
              def index_key = "#{@namespace}:index"
              def bridge_key = "#{@namespace}:bridge"

              def update_index(id, operation)
                ids = load_index
                case operation
                when :add    then ids << id unless ids.include?(id)
                when :remove then ids.delete(id)
                end
                cache_set(index_key, json_dump(ids))
              end

              def load_index
                raw = cache_get(index_key)
                ids = decode(raw, operation: :load_index) if raw
                ids.is_a?(Array) ? ids : []
              end

              def decode(raw, operation:)
                json_load(raw)
              rescue Legion::JSON::ParseError => e
                # ParseError retains raw input, including private goal text.
                error = IOError.new('Invalid cached goal data')
                error.set_backtrace(caller(0, 1))
                handle_exception(error, level: :warn, operation: operation, error_class: e.class.name)
                nil
              end
            end
          end
        end
      end
    end
  end
end
