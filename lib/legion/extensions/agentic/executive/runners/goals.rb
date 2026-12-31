# frozen_string_literal: true

require 'legion/logging'
require 'legion/extensions/agentic/executive/goal_management/release_check'
require 'legion/extensions/agentic/executive/goal_management/work_cycle'
require 'legion/extensions/agentic/executive/helpers/goal_routes'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Runners
          module Goals
            # The host builder adds Lex. The offline demo can invoke this same receiver.
            include Legion::Logging::Helper
            extend self
            extend Legion::Extensions::Agentic::Executive::Helpers::GoalRoutes

            if Legion::Extensions.const_defined?(:Definitions, false)
              extend Legion::Extensions::Definitions

              definition :advance,
                         descriptor_source: Legion::Extensions::Agentic::Executive::GoalManagement::ReleaseCheck,
                         desc:              'Advance one due goal for the running agent after an idle tick.',
                         remote_invocable:  false,
                         mcp_exposed:       false,
                         inputs:            {
                           tick:         { type: :integer, required: true, desc: 'Idle heartbeat number.' },
                           started_at:   { type: :string, required: true, desc: 'Agent startup time in ISO 8601.' },
                           operation_id: { type: :string, required: false, desc: 'Opaque reference to one local operation.' },
                           prepare_only: { type: :boolean, required: false, desc: 'Skip inference on memory audit ticks.' }
                         },
                         outputs:           {
                           success: { type: :boolean, persist: true }, status: { type: :symbol, persist: true },
                           preparation: { type: :hash }, initiative: { type: :hash }, check: { type: :hash }
                         }
            end

            def advance(tick:, started_at:, prepare_only: false, operation_id: nil, **metadata)
              unless tick.is_a?(Integer) && tick.positive? && [true, false].include?(prepare_only) &&
                     started_at.is_a?(String) && started_at.ascii_only? && !started_at.strip.empty?
                log.warn '[executive] action=advance status=invalid reason=invalid_wake'
                return { success: false, status: :invalid }
              end

              host = Legion::Extensions::Agentic::Executive::Helpers::GoalRoutes.context
              unless host
                log.debug { '[executive] action=advance status=inactive reason=unbound_host' }
                return { success: false, status: :inactive }
              end

              # Resolve current state locally. Task arguments never supply a mind, identity, prompt or operation.
              log.debug { "[executive] action=advance status=starting tick=#{tick} prepare_only=#{prepare_only}" }
              started = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
              outcome = host.call(tick: tick, started_at: started_at, operation_id: operation_id,
                                  prepare_only: prepare_only, task_id: metadata[:task_id]) do |**context|
                Legion::Extensions::Agentic::Executive::GoalManagement::WorkCycle.new(**context).call(prepare_only: prepare_only)
              end
              elapsed_ms = ((::Process.clock_gettime(::Process::CLOCK_MONOTONIC) - started) * 1000).round(1)
              goal_receipt(outcome: outcome, task_id: metadata[:task_id], tick: tick, elapsed_ms: elapsed_ms)
            end

            private

            def goal_receipt(outcome:, task_id:, tick:, elapsed_ms:)
              if outcome.nil? || outcome.empty?
                log.debug { "[executive] action=advance status=stale reason=no_current_work tick=#{tick} elapsed_ms=#{elapsed_ms}" }
                return { success: false, status: 'task.skipped', reason: :stale } if tracked?(task_id: task_id)

                return { success: false, status: :stale }
              end

              stage = outcome.dig(:check, :status) || outcome.dig(:initiative, :status) || outcome.dig(:preparation, :status)
              advanced = %i[checked prepared planned drafted ready].include?(stage)
              if advanced
                log.info "[executive] action=advance status=#{stage} tick=#{tick} elapsed_ms=#{elapsed_ms}"
              elsif %i[stale deferred retry replan].include?(stage)
                log.debug { "[executive] action=advance status=#{stage} tick=#{tick} elapsed_ms=#{elapsed_ms}" }
              else
                status = %i[blocked failed rejected].include?(stage) ? stage : :unexpected
                log.warn "[executive] action=advance status=#{status} tick=#{tick} elapsed_ms=#{elapsed_ms}"
              end
              status = skipped?(stage: stage, outcome: outcome) && tracked?(task_id: task_id) ? 'task.skipped' : stage
              { success: advanced, status: status }.merge(receipt(outcome))
            end

            # Only the executing host can supply a tracked task context. Passing
            # a task ID to a standalone client does not change its public result.
            def tracked?(task_id:)
              return false unless task_id && defined?(Legion::Context.current_task_context)

              task = Legion::Context.current_task_context
              task && task[:task_id] == task_id && task[:runner_class] == Legion::Extensions::Agentic::Executive::Runners::Goals.name &&
                task[:function].to_s == 'advance'
            end

            def skipped?(stage:, outcome:)
              return true if stage == :stale
              return true if stage == :blocked && %i[missing_evidence conflicting_evidence missing_review].include?(outcome.dig(:initiative, :reason))
              return false unless stage == :deferred

              # A refused reservation has no provider result. Once inference
              # starts, its failure reason must survive as a real failed attempt.
              entry = outcome[:initiative] || outcome[:preparation]
              entry && !entry[:reason]
            end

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
