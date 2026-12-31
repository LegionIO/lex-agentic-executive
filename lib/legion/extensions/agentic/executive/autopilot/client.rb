# frozen_string_literal: true

module Legion
  module Extensions
    module Agentic
      module Executive
        module Autopilot
          # Local receiver for automatic routines and deliberate control.
          class Client
            include Legion::Extensions::Agentic::Executive::Autopilot::Runners::CognitiveAutopilot

            def initialize(engine: nil, **)
              @default_engine = engine || Legion::Extensions::Agentic::Executive::Autopilot::Helpers::AutopilotEngine.new
            end
          end
        end
      end
    end
  end
end
