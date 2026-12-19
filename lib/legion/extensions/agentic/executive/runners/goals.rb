# frozen_string_literal: true

require 'legion/extensions/agentic/executive/goal_management/work_cycle'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Runners
          module Goals
            # Route policy must not be registered as a callable function.
            module LocalOnly
              def skip_routes(**) = [:advance]
            end

            include Legion::Extensions::Helpers::Lex if defined?(Legion::Extensions::Helpers::Lex)
            extend Legion::Extensions::Agentic::Executive::Runners::Goals::LocalOnly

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
                           preparation: { type: :hash }, initiative: { type: :hash }
                         }
            end

            def advance(tick:, started_at:, prepare_only: false, **)
              valid = tick.is_a?(Integer) && tick.positive? && started_at.is_a?(String) && [true, false].include?(prepare_only)
              return { success: false, status: :invalid } unless valid

              # Executive can also run without an active GAIA host.
              return { success: false, status: :inactive } unless defined?(Legion::Gaia) && Legion::Gaia.respond_to?(:with_goal_context)

              # Resolve current state locally. Task arguments never supply a mind, identity, prompt or operation.
              outcome = Legion::Gaia.with_goal_context(tick: tick, started_at: started_at) do |**context|
                Legion::Extensions::Agentic::Executive::GoalManagement::WorkCycle.new(**context).call(prepare_only: prepare_only)
              end
              return { success: false, status: :stale } if outcome.nil? || outcome.empty?

              stage = outcome.dig(:initiative, :status) || outcome.dig(:preparation, :status)
              advanced = %i[prepared planned drafted ready replan].include?(stage)
              { success: advanced, status: stage }.merge(outcome.slice(:preparation, :initiative))
            end
          end
        end
      end
    end
  end
end
