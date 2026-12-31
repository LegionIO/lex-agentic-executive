# frozen_string_literal: true

require 'legion/extensions/agentic/executive/volition/helpers/constants'
require 'legion/extensions/agentic/executive/volition/helpers/intention'
require 'legion/extensions/agentic/executive/volition/helpers/intention_stack'
require 'legion/extensions/agentic/executive/volition/helpers/drive_synthesizer'
require 'legion/extensions/agentic/executive/volition/helpers/goal_bridge'
require 'legion/extensions/agentic/executive/volition/runners/volition'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Volition
          # Local receiver for accepted intentions and their source context.
          class Client
            include Legion::Extensions::Agentic::Executive::Volition::Runners::Volition

            attr_reader :intention_stack

            def initialize(stack: nil, goal_bridge: nil, **)
              @intention_stack = stack || Legion::Extensions::Agentic::Executive::Volition::Helpers::IntentionStack.new
              @goal_bridge = goal_bridge
            end
          end
        end
      end
    end
  end
end
