# frozen_string_literal: true

require 'legion/extensions/agentic/executive/settings'
require 'legion/extensions/agentic/executive/flexibility/helpers/constants'
require 'legion/extensions/agentic/executive/flexibility/helpers/task_set'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Flexibility
          # Creates state for task sets and switching costs when a receiving client or runner first needs it.
          module Helpers
            # Constructs receiver-owned faculty state lazily and preserves client injection.
            def engine
              @engine ||= Legion::Extensions::Agentic::Executive::Flexibility::Helpers::FlexibilityEngine.new
            end

            # Maintains task sets, switching costs and flexibility.
            class FlexibilityEngine
              attr_reader :task_sets, :current_set_id, :switch_history, :switch_cost, :flexibility

              def initialize(**)
                @task_sets      = {}
                @current_set_id = nil
                @switch_cost    = 0.0
                @flexibility    = Legion::Extensions::Agentic::Executive.settings[:flexibility][:default_flexibility]
                @switch_history = []
                @counter        = 0
              end

              def create_task_set(name:, domain: :general, **)
                return nil if @task_sets.size >= Legion::Extensions::Agentic::Executive.settings[:flexibility][:max_task_sets]

                @counter += 1
                set_id = :"set_#{@counter}"
                ts = Legion::Extensions::Agentic::Executive::Flexibility::Helpers::TaskSet.new(id: set_id, name: name, domain: domain)
                @task_sets[set_id] = ts
                @current_set_id ||= set_id
                ts
              end

              def add_rule(set_id:, type:, condition:, action:, **)
                ts = @task_sets[set_id]
                return nil unless ts

                ts.add_rule(type: type, condition: condition, action: action)
              end

              def switch_to(set_id:, **)
                return nil unless @task_sets.key?(set_id)
                return @task_sets[set_id] if set_id == @current_set_id

                old_id = @current_set_id
                @task_sets[old_id]&.deactivate
                @task_sets[set_id].activate
                @current_set_id = set_id
                @switch_cost = Legion::Extensions::Agentic::Executive.settings[:flexibility][:switch_cost_base]
                update_flexibility(:success)
                record_switch(from: old_id, to: set_id)
                @task_sets[set_id]
              end

              def current_set
                @current_set_id ? @task_sets[@current_set_id] : nil
              end

              def flexibility_label
                thresholds = Legion::Extensions::Agentic::Executive.settings[:flexibility][:thresholds]
                Legion::Extensions::Agentic::Executive::Flexibility::Helpers::Constants::FLEXIBILITY_LABELS.find do |label|
                  @flexibility >= thresholds[label]
                end || :perseverative
              end

              def perseverating?
                cs = current_set
                return false unless cs

                cs.dominant? && @flexibility < Legion::Extensions::Agentic::Executive.settings[:flexibility][:thresholds][:moderate]
              end

              def available_sets
                @task_sets.values.reject { |ts| ts.id == @current_set_id }.map(&:to_h)
              end

              def tick
                @switch_cost = [@switch_cost - Legion::Extensions::Agentic::Executive.settings[:flexibility][:switch_cost_decay], 0.0].max
              end

              def to_h
                {
                  current_set:   @current_set_id,
                  set_count:     @task_sets.size,
                  switch_cost:   @switch_cost.round(4),
                  flexibility:   @flexibility.round(4),
                  label:         flexibility_label,
                  perseverating: perseverating?,
                  switch_count:  @switch_history.size
                }
              end

              def update_flexibility(outcome)
                target = outcome == :success ? 1.0 : 0.0
                values = Legion::Extensions::Agentic::Executive.settings[:flexibility]
                @flexibility += values[:adaptation_alpha] * (target - @flexibility)
                @flexibility = @flexibility.clamp(values[:flexibility_floor], 1.0)
              end

              def record_switch(from:, to:, **)
                limit = Legion::Extensions::Agentic::Executive.settings[:flexibility][:max_switch_history]
                raise ArgumentError, 'flexibility.max_switch_history must be a nonnegative integer' unless limit.is_a?(Integer) && !limit.negative?

                @switch_history << { from: from, to: to, cost: @switch_cost, at: Time.now.utc }
                @switch_history.shift(@switch_history.size - limit) if @switch_history.size > limit
              end
            end
          end
        end
      end
    end
  end
end
