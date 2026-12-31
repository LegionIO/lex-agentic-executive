# frozen_string_literal: true

require 'legion/extensions/agentic/executive/settings'
require 'legion/extensions/agentic/executive/flexibility/helpers/constants'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Flexibility
          module Helpers
            # Groups rules and activation state for a cognitive task set.
            class TaskSet
              attr_reader :id, :name, :domain, :rules, :created_at, :use_count
              attr_accessor :activation

              def initialize(id:, name:, domain: :general, activation: Legion::Extensions::Agentic::Executive.settings[:flexibility][:default_activation], **)
                @id         = id
                @name       = name
                @domain     = domain
                @rules      = []
                @activation = activation.to_f.clamp(0.0, 1.0)
                @created_at = Time.now.utc
                @use_count  = 0
              end

              def add_rule(type:, condition:, action:, **)
                return nil unless Legion::Extensions::Agentic::Executive::Flexibility::Helpers::Constants::RULE_TYPES.include?(type)
                return nil if @rules.size >= Legion::Extensions::Agentic::Executive.settings[:flexibility][:max_rules_per_set]

                rule = { type: type, condition: condition, action: action }
                @rules << rule
                rule
              end

              def activate(amount = Legion::Extensions::Agentic::Executive.settings[:flexibility][:activation_step])
                @activation = [@activation + amount, 1.0].min
                @use_count += 1
              end

              def deactivate(amount = Legion::Extensions::Agentic::Executive.settings[:flexibility][:activation_step])
                @activation = [@activation - amount, 0.0].max
              end

              def active?
                @activation >= Legion::Extensions::Agentic::Executive.settings[:flexibility][:active_threshold]
              end

              def dominant?
                @activation >= Legion::Extensions::Agentic::Executive.settings[:flexibility][:perseveration_threshold]
              end

              def to_h
                {
                  id:         @id,
                  name:       @name,
                  domain:     @domain,
                  activation: @activation.round(4),
                  active:     active?,
                  dominant:   dominant?,
                  rule_count: @rules.size,
                  use_count:  @use_count
                }
              end
            end
          end
        end
      end
    end
  end
end
