# frozen_string_literal: true

require 'legion/extensions/agentic/executive/load_balancing/version'
require 'legion/extensions/agentic/executive/load_balancing/helpers/constants'
require 'legion/extensions/agentic/executive/load_balancing/helpers/subsystem'
require 'legion/extensions/agentic/executive/load_balancing/helpers/load_balancer'
require 'legion/extensions/agentic/executive/load_balancing/runners/cognitive_load_balancing'
require 'legion/extensions/agentic/executive/load_balancing/client'

module Legion
  module Extensions
    module Agentic
      module Executive
        # Packages the local APIs for subsystem load and rebalancing.
        module LoadBalancing
        end
      end
    end
  end
end
