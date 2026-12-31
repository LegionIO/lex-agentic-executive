# frozen_string_literal: true

require 'legion/extensions/agentic/executive/goal_management/version'
require 'legion/extensions/agentic/executive/goal_management/helpers/constants'
require 'legion/extensions/agentic/executive/goal_management/helpers/goal'
require 'legion/extensions/agentic/executive/goal_management/helpers/deliberation'
require 'legion/extensions/agentic/executive/goal_management/helpers/pursuit'
require 'legion/extensions/agentic/executive/goal_management/initiative'
require 'legion/extensions/agentic/executive/goal_management/initiative_claims'
require 'legion/extensions/agentic/executive/goal_management/work_cycle'
require 'legion/extensions/agentic/executive/goal_management/helpers/goal_persistence'
require 'legion/extensions/agentic/executive/goal_management/helpers/goal_engine'
require 'legion/extensions/agentic/executive/goal_management/helpers/task_dispatcher'
require 'legion/extensions/agentic/executive/goal_management/helpers/decomposer'
require 'legion/extensions/agentic/executive/goal_management/runners/goal_management'
require 'legion/extensions/agentic/executive/goal_management/client'

module Legion
  module Extensions
    module Agentic
      module Executive
        # Packages the local APIs for goal hierarchies and scoped work.
        module GoalManagement
          # The caller supplies trusted observations and persists the returned snapshot.
          # This path never starts a cache-backed client, listens for tasks or dispatches work.
          def self.deliberate(agent_id:, identity:, snapshot: nil, signals: [], domain: nil, generation: nil, **options)
            agenda = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Deliberation.new(
              agent_id: agent_id, identity: identity, generation: generation, snapshot: snapshot
            )
            return agenda.review(signals: signals, domain: domain) unless options.key?(:preferred_focus)

            agenda.review(signals: signals, domain: domain, preferred_focus: options[:preferred_focus])
          end

          def self.pursue(agent_id:, identity:, generation:, domain: 'general', snapshot: nil, facts: [], **commands)
            owner = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Pursuit.new(
              agent_id: agent_id, identity: identity, generation: generation
            )
            owner.review(domain: domain, snapshot: snapshot, facts: facts, constraints: commands.fetch(:constraints, []),
                         selection: commands[:selection], event: commands[:event], subjects: commands[:subjects])
          end

          def self.pursuit_request(step:, **)
            prompts = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitRequest
            request = prompts.build(step: step)
            step[:independent_review] == true ? prompts.with_independent_check(request: request) : request
          end

          def self.valid_pursuit?(snapshot:, agent_id:, identity:, generation:, **)
            owner = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Pursuit.new(
              agent_id: agent_id, identity: identity, generation: generation
            )
            owner.valid?(snapshot: snapshot)
          end
        end
      end
    end
  end
end
