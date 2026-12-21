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

            def reserve_work(now: Time.now.to_i, **)
              @store.reserve_work(now: now) do |state|
                context = state[:contexts].select { |row| row[:work_due] && row[:work_due] <= now }
                                          .min_by { |row| row[:work_due] }
                next unless context

                if block_given? && !yield(state[:owner])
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

                partnership(state, claim)&.finish(claim: claim, response: response, now: now)
              end
            end

            private

            def scoped?(claim)
              claim.is_a?(Hash) && claim.values_at(:owner, :generation, :key, :lease).all?(String)
            end

            def partnership(state, claim)
              context = state[:contexts].find { |row| row[:key] == claim[:key] }
              @partnership.call(store: @store, state: state, context: context) if context
            end
          end
        end
      end
    end
  end
end
