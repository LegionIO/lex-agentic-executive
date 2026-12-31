# frozen_string_literal: true

require 'legion/extensions/agentic/executive/decision_fatigue/helpers/constants'
require 'legion/extensions/agentic/executive/decision_fatigue/helpers/decision_record'
require 'legion/extensions/agentic/executive/decision_fatigue/helpers/fatigue_engine'
require 'legion/extensions/agentic/executive/decision_fatigue/runners/decision_fatigue'

module Legion
  module Extensions
    module Agentic
      module Executive
        module DecisionFatigue
          # Local receiver for decision costs and fatigue recovery.
          class Client
            include Legion::Extensions::Agentic::Executive::DecisionFatigue::Runners::DecisionFatigue

            def initialize(**)
              @fatigue_engine = Legion::Extensions::Agentic::Executive::DecisionFatigue::Helpers::FatigueEngine.new
            end

            attr_reader :fatigue_engine
          end
        end
      end
    end
  end
end
