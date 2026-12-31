# frozen_string_literal: true

require 'legion/extensions/agentic/executive/flexibility/helpers/constants'
require 'legion/extensions/agentic/executive/flexibility/helpers/task_set'
require 'legion/extensions/agentic/executive/flexibility/helpers/flexibility_engine'
require 'legion/extensions/agentic/executive/flexibility/runners/cognitive_flexibility'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Flexibility
          # Local receiver for task sets and switching costs.
          class Client
            include Legion::Extensions::Agentic::Executive::Flexibility::Runners::CognitiveFlexibility

            def initialize(engine: nil, **)
              @engine = engine || Legion::Extensions::Agentic::Executive::Flexibility::Helpers::FlexibilityEngine.new
            end

            attr_reader :engine
          end
        end
      end
    end
  end
end
