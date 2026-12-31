# frozen_string_literal: true

require 'legion/extensions/agentic/executive/executive_function/helpers/ef_component'
require 'legion/extensions/agentic/executive/executive_function/helpers/executive_controller'
require 'legion/extensions/agentic/executive/executive_function/runners/executive_function'

module Legion
  module Extensions
    module Agentic
      module Executive
        module ExecutiveFunction
          # Local receiver for executive resources and control operations.
          class Client
            include Legion::Extensions::Agentic::Executive::ExecutiveFunction::Runners::ExecutiveFunction

            def initialize(**)
              @controller = Legion::Extensions::Agentic::Executive::ExecutiveFunction::Helpers::ExecutiveController.new
            end

            attr_reader :controller
          end
        end
      end
    end
  end
end
