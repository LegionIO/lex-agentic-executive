# frozen_string_literal: true

require 'legion/extensions/agentic/executive/version'
require 'legion/extensions/agentic/executive/settings'
require 'legion/extensions/agentic/executive/control'
require 'legion/extensions/agentic/executive/flexibility'
require 'legion/extensions/agentic/executive/flexibility_training'
require 'legion/extensions/agentic/executive/load'
require 'legion/extensions/agentic/executive/load_balancing'
require 'legion/extensions/agentic/executive/disengagement'
require 'legion/extensions/agentic/executive/triage'
require 'legion/extensions/agentic/executive/chunking'
require 'legion/extensions/agentic/executive/inertia'
require 'legion/extensions/agentic/executive/dwell'
require 'legion/extensions/agentic/executive/autopilot'
require 'legion/extensions/agentic/executive/dissonance_resolution'
require 'legion/extensions/agentic/executive/compass'
require 'legion/extensions/agentic/executive/executive_function'
require 'legion/extensions/agentic/executive/goal_management'
require 'legion/extensions/agentic/executive/inhibition'
require 'legion/extensions/agentic/executive/planning'
require 'legion/extensions/agentic/executive/volition'
require 'legion/extensions/agentic/executive/working_memory'
require 'legion/extensions/agentic/executive/decision_fatigue'
require 'legion/extensions/agentic/executive/dual_process'
require 'legion/extensions/agentic/executive/prospective_memory'
require 'legion/extensions/agentic/executive/cognitive_debt'

module Legion
  module Extensions
    module Agentic
      # Local executive faculties for goals, memory and cognitive control.
      module Executive
        extend Legion::Extensions::Core if Legion::Extensions.const_defined?(:Core, false)

        def self.transport_required? = false
        def self.skills_required? = false
        def self.remote_invocable? = false
        def self.mcp_tools? = false
        def self.mcp_tools_deferred? = false
        def self.sticky_tools? = false
      end
    end
  end
end
