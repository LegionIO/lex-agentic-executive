# frozen_string_literal: true

module Legion
  module Extensions
    module Agentic
      module Executive
        module Control
          # Local receiver for prioritized control goals and control demand.
          class Client
            include Legion::Extensions::Agentic::Executive::Control::Runners::CognitiveControl

            def initialize(controller: nil, **)
              @controller = controller || Legion::Extensions::Agentic::Executive::Control::Helpers::Controller.new
            end
          end
        end
      end
    end
  end
end
