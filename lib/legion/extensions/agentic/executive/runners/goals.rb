# frozen_string_literal: true

require 'legion/extensions/agentic/executive/goal_management/work_cycle'
require 'legion/extensions/agentic/executive/helpers/goal_routes'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Runners
          module Goals
            # The host builder adds Lex. The offline demo can invoke this same receiver.
            extend self
            extend Legion::Extensions::Agentic::Executive::Helpers::GoalRoutes

            if Legion::Extensions.const_defined?(:Definitions, false)
              extend Legion::Extensions::Definitions

              definition :advance,
                         desc:             'Advance one due goal for the running agent after an idle tick.',
                         remote_invocable: false,
                         mcp_exposed:      false,
                         inputs:           {
                           tick:         { type: :integer, required: true, desc: 'Idle heartbeat number.' },
                           started_at:   { type: :string, required: true, desc: 'Agent startup time in ISO 8601.' },
                           prepare_only: { type: :boolean, required: false, desc: 'Skip inference on memory audit ticks.' }
                         },
                         outputs:          {
                           success: { type: :boolean }, status: { type: :symbol },
                           preparation: { type: :hash }, initiative: { type: :hash }, check: { type: :hash }
                         }
            end

            def advance(tick:, started_at:, prepare_only: false, **)
              return { success: false, status: :invalid } unless tick.is_a?(Integer) && tick.positive? && [true, false].include?(prepare_only)
              return { success: false, status: :invalid } unless started_at.is_a?(String) && started_at.ascii_only? && !started_at.strip.empty?

              # GAIA is an optional host. A standalone runner has no active mind.
              return { success: false, status: :inactive } unless defined?(Legion::Gaia) && Legion::Gaia.respond_to?(:with_goal_context)

              # Resolve current state locally. Task arguments never supply a mind, identity, prompt or operation.
              outcome = Legion::Gaia.with_goal_context(tick: tick, started_at: started_at) do |**context|
                Legion::Extensions::Agentic::Executive::GoalManagement::WorkCycle.new(**context).call(prepare_only: prepare_only)
              end
              return { success: false, status: :stale } if outcome.nil? || outcome.empty?

              stage = outcome.dig(:check, :status) || outcome.dig(:initiative, :status) || outcome.dig(:preparation, :status)
              advanced = %i[checked prepared planned drafted ready replan].include?(stage)
              { success: advanced, status: stage }.merge(receipt(outcome))
            end

            private

            # A host can attach private material to an in-process result.
            # Only the work disposition belongs in a tracked task or relationship.
            def receipt(outcome)
              outcome.slice(:preparation, :initiative, :check).transform_values do |entry|
                entry.slice(:status, :reason, :stage)
              end
            end
          end
        end
      end
    end
  end
end
