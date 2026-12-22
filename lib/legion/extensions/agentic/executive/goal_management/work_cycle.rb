# frozen_string_literal: true

require 'legion/extensions/agentic/defense/epistemic_vigilance'
require 'legion/extensions/agentic/executive/goal_management/release_check'

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          # All model input is built after admission and discarded on return.
          # The caller supplies local capabilities, never serialized task data.
          class WorkCycle
            RESULTS = {
              'preparation' => %w[prepared].freeze,
              'check'       => %w[checked].freeze,
              'initiative'  => %w[planned drafted ready replan retry blocked].freeze
            }.freeze
            STATUSES = %w[queued running deferred stale rejected failed].freeze

            def initialize(mind:, lock:, ready:, revision:, owner:, ask:, release_check: nil, **context)
              @mind = mind
              @lock = lock
              @ready = ready
              @revision = revision
              @owner = owner
              @ask = ask
              @release_check = release_check
              @operation = context[:operation]
            end

            def inspect(**)
              "#<#{self.class.name}>"
            end

            def call(prepare_only: false, **)
              outcome = {}
              check = nil
              claim = @lock.synchronize do
                next unless @ready.call

                next reserve_initiative(outcome, prepare_only) if @operation&.fetch(:kind) == 'initiative'

                preparation = @operation ? @mind.prepare_next(operation: @operation) : @mind.prepare_next
                # A journaled local check occupies its own wake. Never attach
                # a second owner's inference result to its completion.
                if preparation && preparation[:release_check]
                  check = preparation[:release_check]
                  next
                end

                outcome[:preparation] = preparation if preparation
                reserve unless prepare_only || preparation || @operation
              end
              return verify_release(check) if check
              return outcome unless claim

              # Both provider latency and user cancellation live outside the
              # critical section. Never hold the database or tracker lock here.
              response = self.class.perform(claim: claim, ask: @ask)
              @lock.synchronize do
                next unless current?(claim)

                result = @mind.finish_work(claim: claim, response: response) { permitted?(claim) }
                outcome[:initiative] = result if result
              end
              outcome
            end

            # Only the accepted request crosses the model boundary. Stage-specific
            # rules (including correction hints and text grounding) run on commit.
            def self.perform(claim:, ask:, **)
              request = claim[:request] if claim.is_a?(Hash)
              return { success: false, reason: :invalid_request } unless valid_request?(request)

              result = ask.call(request: request.slice(:system, :input, :schema))
              return { success: false, reason: :invalid_output } unless result.is_a?(Hash)
              return result.slice(:success, :reason) if result[:success] == false
              return { success: false, reason: :invalid_output } unless result[:success] == true && safe_output?(result[:data], request[:schema])

              result.slice(:success, :data)
            end

            def self.valid_operation?(context:, **)
              return true unless context.key?(:goal_operation)

              row = context[:goal_operation]
              return false unless row.is_a?(Hash) && (row.keys - %i[id kind status at sequence task_id stage]).empty?
              return false unless row[:id].is_a?(String) && row[:id].ascii_only? && row[:id].match?(/\A[0-9a-f]{64}\z/)
              return false unless valid_disposition?(row)
              return false unless row.values_at(:at, :sequence).all? { |value| value.is_a?(Integer) && value.between?(0, (2**63) - 1) }

              !row.key?(:task_id) || (row[:task_id].is_a?(Integer) && row[:task_id].positive?)
            end

            def self.prepare_next(store:, agenda:, render:, operation: nil, **)
              if operation
                return store.finish_work(**operation.slice(:owner, :generation)) do |state|
                  context = state[:contexts].find { |row| row[:key] == operation[:key] }
                  next unless context && context[:pending] && context.dig(:goal_operation, :id) == operation[:id]
                  next unless context.dig(:goal_operation, :status) == 'running'
                  next unless (operation[:kind] == 'check') == context.key?(:pending_release_check)

                  result = prepare_context(store: store, state: state, context: context, agenda: agenda, render: render)
                  if result[:release_check]
                    result[:release_check][:operation_id] = operation[:id]
                  else
                    context[:goal_operation].merge!(status: result[:status].to_s, at: Time.now.to_i)
                  end
                  result
                end
              end

              store.prepare_next do |state|
                context = state[:contexts].find { |row| row[:pending] }
                next unless context

                prepare_context(store: store, state: state, context: context, agenda: agenda, render: render)
              end
            end

            def self.prepare_context(store:, state:, context:, agenda:, render:)
              if context[:pending_release_check]
                claim = state.slice(:owner, :generation).merge(context_key: context.fetch(:key), proposal: context[:pending_release_check])
                return { release_check: claim }
              end

              scope = agenda.call(agent_id: store.agent_id, state: state, context: context, store: store)
              item = prepare(agenda: scope, context: context, render: render)
              { status: item ? :prepared : :deferred }
            end
            private_class_method :prepare_context

            def self.prepare(agenda:, context:, render:, **)
              goals = agenda.review.fetch(:goals).select { |goal| goal[:status] == 'active' }
              prepared = context.fetch(:prepared)
              remaining = goals.reject { |goal| prepared.any? { |item| item[:goal_id] == goal[:id] } }
              context[:pending] = remaining.size > 1
              goal = remaining.max_by { |entry| entry[:priority] }
              return unless goal

              decision = agenda.decide(task: goal[:domain])
              return unless decision[:focus] == goal[:focus]

              item = render.call(goal: goal, decision: decision)
              prepared << item if item
              item
            end

            class << self
              private

              def valid_disposition?(row)
                return false if row.key?(:stage) && (row[:kind] != 'initiative' || !%w[plan work verify].include?(row[:stage]))

                RESULTS.key?(row[:kind]) && (STATUSES.include?(row[:status]) || RESULTS.fetch(row[:kind]).include?(row[:status]))
              end

              def valid_request?(request)
                return false unless request.is_a?(Hash) && request[:input].is_a?(Hash)

                system = request[:system]
                schema = request[:schema]
                system.is_a?(String) && system.valid_encoding? && !system.strip.empty? &&
                  valid_schema?(schema)
              end

              def valid_schema?(schema)
                return false unless schema.is_a?(Hash) && schema[:type] == 'object' && schema[:additionalProperties] == false

                fields = schema[:properties]
                fields.is_a?(Hash) && !fields.empty? && schema[:required] == fields.keys.map(&:to_s) &&
                  fields.values.all? { |field| field.is_a?(Hash) && %w[string array boolean].include?(field[:type]) }
              end

              # The three supported response schemas contain text, lists of
              # text and a review verdict. Reject nested objects and tool calls.
              def safe_output?(data, schema)
                return false unless data.is_a?(Hash) && !data.empty?

                fields = schema[:properties]
                return false if data.size != fields.size || (data.keys - fields.keys).any?

                data.all? do |key, value|
                  case fields.fetch(key)[:type]
                  when 'string' then value.is_a?(String) && safe_text?(value)
                  when 'array' then value.is_a?(Array) && value.all? { |item| item.is_a?(String) && safe_text?(item) }
                  when 'boolean' then key == :passed && [true, false].include?(value)
                  else false
                  end
                end
              end

              def safe_text?(text)
                Legion::Extensions::Agentic::Defense::EpistemicVigilance.eligible_result?(text: text)
              end
            end

            private

            def reserve_initiative(outcome, prepare_only)
              claim = reserve unless prepare_only
              outcome[:initiative] = { status: :deferred } unless claim
              claim
            end

            def verify_release(claim)
              return { check: { status: :deferred } } unless @release_check
              return { check: { status: :stale } } unless @lock.synchronize { @ready.call && @owner.call(owner: claim.fetch(:owner)) }

              result = @release_check.call(claim: claim)
              { check: { status: result == :checked ? :checked : :stale } }
            end

            def reserve
              revision = @revision.call
              return if revision.nil?

              work = @mind.reserve_work(operation: @operation) { |owner| @owner.call(owner: owner) }
              return unless work

              claim = work.merge(policy: revision)
              claim if current?(claim)
            end

            def permitted?(claim)
              @revision.call.eql?(claim.fetch(:policy)) && @owner.call(owner: claim.fetch(:owner))
            end

            def current?(claim)
              permitted?(claim) && @mind.current_work?(claim: claim)
            end
          end
        end
      end
    end
  end
end
