# frozen_string_literal: true

require 'legion/extensions/agentic/executive/goal_management/helpers/goal_validation'

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          # Match a stored lease to its owner, generation and project on every read and write.
          class InitiativeClaims
            def initialize(store:, partnership:, **)
              @store = store
              @partnership = partnership
            end

            def inspect(**)
              "#<#{self.class.name}>"
            end

            def reserve_work(now: Time.now.to_i, operation: nil, **, &authorized)
              return reserve_operation(operation, now, authorized) if operation

              @store.reserve_work(now: now) do |state|
                context = state[:contexts].select { |row| row[:work_due] && row[:work_due] <= now }
                                          .min_by { |row| row[:work_due] }
                next unless context

                if authorized && !authorized.call(state[:owner])
                  values = Legion::Extensions::Agentic::Executive.settings[:goal_management]
                  Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::GoalValidation.validate!(values: values)
                  context[:work_due] = now + values[:retry_seconds]
                  next
                end

                @partnership.call(store: @store, state: state, context: context).reserve(now: now)
              end
            end

            def current_work?(claim:, now: Time.now.to_i, **)
              return false unless scoped?(claim)

              @store.current_work?(owner: claim[:owner], generation: claim[:generation]) do |state|
                partner = partnership(state, claim)
                next false unless partner

                partner.current?(claim: claim, now: now)
              end
            end

            def finish_work(claim:, response:, now: Time.now.to_i, **)
              return unless scoped?(claim)

              @store.finish_work(owner: claim[:owner], generation: claim[:generation]) do |state|
                next if block_given? && !yield

                result = partnership(state, claim)&.finish(claim: claim, response: response, now: now)
                if result && claim[:operation_id]
                  context = state[:contexts].find { |row| row[:key] == claim[:key] }
                  context.fetch(:goal_operation).merge!(status: result.fetch(:status).to_s, at: now)
                end
                result
              end
            end

            private

            # Scheduled work already has a selected scope. Do not search a
            # second queue or debit a different owner's budget on admission.
            def reserve_operation(operation, now, authorized)
              claim = nil
              @store.finish_work(**operation.slice(:owner, :generation)) do |state|
                context = state[:contexts].find { |row| row[:key] == operation[:key] }
                next unless context && context[:work_due] && context[:work_due] <= now
                next unless current_operation?(context, operation[:id]) && authorized&.call(state[:owner])
                next if operation[:eligible] && !operation[:eligible].call(state: state, context: context)

                partner = @partnership.call(store: @store, state: state, context: context)
                work = partner.reserve(now: now)
                if work
                  claim = work.merge(operation_id: operation[:id])
                  context[:goal_operation].merge!(stage: claim.fetch(:step).fetch(:stage), at: now)
                else
                  context[:goal_operation].merge!(status: 'deferred', at: now)
                end
                true
              end
              claim
            end

            def current_operation?(context, id)
              record = context&.dig(:goal_operation)
              record && record[:id] == id && record[:kind] == 'initiative' && record[:status] == 'running'
            end

            def scoped?(claim)
              claim.is_a?(Hash) && claim.values_at(:owner, :generation, :key, :lease).all?(String)
            end

            def partnership(state, claim)
              context = state[:contexts].find { |row| row[:key] == claim[:key] }
              return if claim[:operation_id] && !current_operation?(context, claim[:operation_id])

              @partnership.call(store: @store, state: state, context: context) if context
            end
          end
        end
      end
    end
  end
end
