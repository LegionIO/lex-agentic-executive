# frozen_string_literal: true

require 'legion/extensions/agentic/executive/flexibility_training/helpers/constants'
require 'legion/extensions/agentic/executive/flexibility_training/helpers/training_task'
require 'legion/extensions/agentic/executive/flexibility_training/helpers/switch_trial'
require 'legion/extensions/agentic/executive/flexibility_training/helpers/flexibility_engine'
require 'legion/extensions/agentic/executive/flexibility_training/runners/cognitive_flexibility_training'

module Legion
  module Extensions
    module Agentic
      module Executive
        module FlexibilityTraining
          # Local receiver for practice tasks and measured switching trials.
          class Client
            include Legion::Extensions::Agentic::Executive::FlexibilityTraining::Runners::CognitiveFlexibilityTraining

            def initialize(engine: nil, **)
              @flexibility_engine = engine || Legion::Extensions::Agentic::Executive::FlexibilityTraining::Helpers::FlexibilityEngine.new
            end

            attr_reader :flexibility_engine
          end
        end
      end
    end
  end
end
