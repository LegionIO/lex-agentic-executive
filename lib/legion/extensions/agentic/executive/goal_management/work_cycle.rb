# frozen_string_literal: true

require 'legion/logging'
require 'legion/extensions/agentic/defense/epistemic_vigilance'
require 'legion/extensions/agentic/executive/goal_management/helpers/deliverable'
require 'legion/extensions/agentic/executive/goal_management/release_check'
require 'legion/extensions/agentic/executive/goal_management/research'

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          # All model input is built after admission and discarded on return.
          # The caller supplies local capabilities, never serialized task data.
          class WorkCycle
            def self.goal_receipt(outcome:, task_id:, **)
              if outcome.nil? || outcome.empty?
                return { success: false, status: 'task.skipped', reason: :stale } if tracked?(task_id: task_id)

                return { success: false, status: :stale }
              end

              stage = outcome.dig(:check, :status) || outcome.dig(:initiative, :status) || outcome.dig(:preparation, :status)
              advanced = %i[checked prepared planned drafted ready].include?(stage)
              status = skipped?(stage: stage, outcome: outcome) && tracked?(task_id: task_id) ? 'task.skipped' : stage
              { success: advanced, status: status }.merge(receipt(outcome))
            end

            # Only the executing host can supply a tracked task context. Passing
            # a task ID to a standalone client does not change its public result.
            def self.tracked?(task_id:, **)
              return false unless task_id && defined?(Legion::Context.current_task_context)

              task = Legion::Context.current_task_context
              task && task[:task_id] == task_id && task[:runner_class] == Legion::Extensions::Agentic::Executive::Runners::Goals.name &&
                task[:function].to_s == 'advance'
            end

            def self.skipped?(stage:, outcome:, **)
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
            def self.receipt(outcome)
              outcome.slice(:preparation, :initiative, :check).transform_values do |entry|
                entry.slice(:status, :reason, :stage)
              end
            end

            include Legion::Logging::Helper
            extend Legion::Logging::Helper

            RESULTS = {
              'preparation' => %w[prepared].freeze,
              'check'       => %w[checked].freeze,
              'initiative'  => %w[planned drafted ready replan retry blocked].freeze
            }.freeze
            STATUSES = %w[queued running deferred stale rejected failed].freeze

            def initialize(mind:, ready:, revision:, owner:, ask:, lock: nil, release_check: nil, **context)
              @operation = context[:operation]
              raise ArgumentError, 'expected a scheduled operation or a host lock' unless @operation || lock

              @mind = mind
              @legacy_lock = lock
              @ready = ready
              @revision = revision
              @owner = owner
              @ask = ask
              @research = context[:research]
              @current_source = context[:current_source]
              @inventory = context[:inventory]
              @release_check = release_check
            end

            def inspect(**)
              "#<#{self.class.name}>"
            end

            def call(prepare_only: false, **)
              # Older hosts supply their own reservation boundary. Scheduled
              # operations use the store's transaction and exact operation ID.
              step = @legacy_lock ? @legacy_lock.synchronize { prepare_step(prepare_only) } : prepare_step(prepare_only)
              return verify_release(step[:release_check]) if step[:release_check]
              return step unless step[:claim]

              claim = step.fetch(:claim)
              # The final lease lookup can outlast a policy change, including a stop and release.
              return {} unless permitted?(claim)

              research = research_for(claim: claim)
              response = self.class.perform(claim: claim, ask: @ask, research: research)
              return {} if research && (!research.current? || !research.current_inventory?)

              # Keep the audit trail on the live lease, never in the runner
              # response or the model's application data.
              claim = claim.merge(research_turns: research.turns) if research&.turns&.any?
              result = @legacy_lock ? @legacy_lock.synchronize { finish(claim, response) } : finish(claim, response)
              result ? { initiative: result } : {}
            end

            # Only the accepted request crosses the model boundary. Stage-specific
            # rules (including correction hints and text grounding) run on commit.
            def self.perform(claim:, ask:, research: nil, **)
              request = claim[:request] if claim.is_a?(Hash)
              unless valid_request?(request)
                log.warn '[executive] action=inference status=rejected reason=invalid_request'
                return { success: false, reason: :invalid_request }
              end

              request = request.slice(:system, :input, :schema)
              input = request.fetch(:input)
              need = input[:need].is_a?(Hash) ? input[:need] : {}
              requirement = need[:evidence_requirement]
              challenged = need[:review_requirement] && %w[work verify].include?(input[:stage])
              sourced = requirement && %w[work verify].include?(input[:stage])

              return { success: false, reason: :missing_evidence } if sourced && !research

              failure = research_failure(input: input, claim: claim, research: research, requirement: requirement) if research
              return failure if failure
              return { success: false, reason: :missing_review } if challenged && !research&.confirmed_review

              request = research.draft(request: request) if research
              request = review_request(request: request, claim: claim, research: research, sourced: sourced, challenged: challenged)
              return { success: false, reason: :stale } unless research_sources_current?(research: research)

              infer(request: request, research: research, requirement: requirement, ask: ask)
            end

            def self.research_sources_current?(research:, **)
              !research || (research.current_inventory? && research.current_publications?)
            end

            def self.review_request(request:, claim:, research:, sourced:, challenged:, **)
              prompt = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitRequest
              request = prompt.with_sources(request: request, sources: research.verified_sources) if sourced
              request = prompt.with_challenge(request: request, assessment: research.confirmed_review) if challenged
              prompt.independent_check?(claim: claim) ? prompt.with_independent_check(request: request) : request
            end

            def self.research_failure(input:, claim:, research:, requirement:, **)
              research.gather(input: input, claim: claim, technical_question: claim[:technical_question], technical_target: claim[:technical_target])
              return { success: false, reason: :stale } unless research.current?
              return research.failure if research.failure

              { success: false, reason: :missing_evidence } if requirement && !research.current_sources?(read: true)
            end

            def self.infer(request:, research:, requirement:, ask:, **)
              log.debug { '[executive] action=inference status=starting' }
              started = ::Process.clock_gettime(::Process::CLOCK_MONOTONIC)
              stage = request.dig(:input, :stage)
              result, supported = item_response(request: request, ask: ask, stage: stage)
              elapsed_ms = ((::Process.clock_gettime(::Process::CLOCK_MONOTONIC) - started) * 1000).round(1)
              receipts = research if stage == 'work'
              response = checked_response(result: result, schema: request[:schema], research: receipts, elapsed_ms: elapsed_ms)
              response = render_product(request: request, response: response) if response[:success] && stage == 'work'
              return response unless requirement && research

              check_sources(request: request, response: response, requirement: requirement, research: research, receipts: receipts, supported: supported)
            end

            # Keep row proofs local to the same authorized exchange. Only the
            # existing response shape and confirmation cross the commit boundary.
            def self.item_response(request:, ask:, stage:, **)
              grounding = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitGrounding
              linked = grounding.criterion_request(request: request) if stage == 'verify'
              return linked_response(request: linked, ask: ask) if linked

              product = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Deliverable
              return [ask.call(request: request), true] unless %w[work verify].include?(stage) && product.item_work?(need: request.dig(:input, :need))

              schema = stage == 'work' ? product.item_schema(schema: request[:schema]) : product.item_review_schema(schema: request[:schema])
              return [{ success: false, reason: :invalid_request }, false] unless schema

              item_request = request.merge(schema: schema)
              indexed = grounding.criterion_request(request: item_request, item_review: true) if stage == 'verify'
              result = indexed ? linked_response(request: indexed, ask: ask).first : ask.call(request: item_request)
              return [result, false] unless result.is_a?(Hash) && result[:success] == true
              return [result.merge(data: product.unpack_items(data: result[:data], schema: schema)), true] if stage == 'work'

              support = product.item_support(data: result[:data], sources: request.dig(:input, :confirmed_sources), schema: schema)
              data = result[:data].except(:item_reviews) unless support.nil?
              [result.merge(data: data), support]
            end

            def self.linked_response(request:, ask:, **)
              result = ask.call(request: request)
              return [result, false] unless result.is_a?(Hash) && result[:success] == true

              grounding = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitGrounding
              [result.merge(data: grounding.review_links(request: request, data: result[:data])), true]
            end

            def self.check_sources(request:, response:, requirement:, research:, receipts:, supported:, **)
              return { success: false, reason: :missing_evidence } unless research.current_sources?

              input = request.fetch(:input)
              proof = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ChecklistEvidence
              if response[:success] && input[:stage] == 'verify' && proof.applies?(need: input[:need], artifact: input[:artifact])
                # Evaluate the authorized passages while they are still in memory.
                # Only the decision crosses the transaction boundary.
                return response.merge(confirmed_details: supported && proof.supported?(need: input[:need], artifact: input[:artifact],
                                                                                       sources: input[:confirmed_sources]))
              end
              return response unless receipts && response[:success]

              cited = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::SourceEvidence.cite(
                data: response[:data], documents: research.documents, requirement: requirement,
                limits: Legion::Extensions::Agentic::Executive.settings[:goal_management][:prompt]
              )
              return { success: false, reason: :invalid_citation } unless cited
              return response.merge(cited) unless requirement[:display]

              # Measure the complete owner presentation now. Keep the sealed body
              # citation-only, and obtain the approved spans anew on every requested read.
              evidence = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::SourceEvidence
              passages = evidence.passages(texts: response[:data][:source_quotes], spans: cited[:source_spans], sources: cited[:primary_sources],
                                           maximum: Legion::Extensions::Agentic::Executive.settings[:goal_management][:prompt][:list_item_characters])
              prompt = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitRequest
              display = prompt.quoted_artifact(artifact: cited[:data], passages: passages, review: input[:confirmed_review])
              display ? response.merge(cited) : { success: false, reason: :invalid_output }
            end

            def self.render_product(request:, response:, **)
              input = request.fetch(:input)
              need = input[:need]
              product = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Deliverable
              data = response[:data]
              if need.is_a?(Hash) && need[:deliverable_requirement]
                data = product.render(item: need[:deliverable_requirement], data: data, fields: request[:schema][:properties])
              end

              return response.merge(data: data) if data && !product.repeats_plan?(input: input, data: data)

              reason = data ? :repeated_plan : :invalid_format
              log.warn "[executive] action=prepare_deliverable status=rejected reason=#{reason}"
              { success: false, reason: :invalid_output }
            end

            def self.checked_response(result:, schema:, research:, elapsed_ms:, **)
              if result.is_a?(Hash) && result[:success] == false
                reason = %i[busy timeout unavailable disabled invalid_output invalid_request].include?(result[:reason]) ? result[:reason] : :provider_error
                log.warn "[executive] action=inference status=failed reason=#{reason} elapsed_ms=#{elapsed_ms}"
                return result.slice(:success, :reason)
              end
              unless result.is_a?(Hash) && result[:success] == true && safe_output?(result[:data], schema)
                log.warn "[executive] action=inference status=rejected reason=invalid_output elapsed_ms=#{elapsed_ms}"
                return { success: false, reason: :invalid_output }
              end

              log.debug { "[executive] action=inference status=validated elapsed_ms=#{elapsed_ms}" }
              response = result.slice(:success, :data)
              response[:research] = research.references if research&.references&.any?
              response
            end

            def self.valid_operation?(context:, **)
              return false unless Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ResearchEvidence.valid?(context: context)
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
                refusal = :scope_unavailable
                receipt = store.finish_work(**operation.slice(:owner, :generation)) do |state|
                  context = state[:contexts].find { |row| row[:key] == operation[:key] }
                  refusal = preparation_refusal(state, context, operation)
                  next if refusal

                  result = prepare_context(store: store, state: state, context: context, agenda: agenda, render: render)
                  if result[:release_check]
                    result[:release_check][:operation_id] = operation[:id]
                  else
                    context[:goal_operation].merge!(status: result[:status].to_s, at: Time.now.to_i)
                  end
                  result
                end
                log.debug { "[executive] action=prepare status=refused reason=#{refusal}" } if refusal
                return receipt
              end

              store.prepare_next do |state|
                context = state[:contexts].find { |row| row[:pending] }
                next unless context

                prepare_context(store: store, state: state, context: context, agenda: agenda, render: render)
              end
            end

            def self.prepare_context(store:, state:, context:, agenda:, render:, **)
              if context[:pending_release_check]
                claim = state.slice(:owner, :generation).merge(context_key: context.fetch(:key), proposal: context[:pending_release_check])
                return { release_check: claim }
              end

              scope = agenda.call(agent_id: store.agent_id, state: state, context: context, store: store)
              item = prepare(agenda: scope, context: context, render: render)
              { status: item ? :prepared : :deferred }
            end

            def self.prepare(agenda:, context:, render:, **)
              goals = agenda.review.fetch(:goals).select { |goal| goal[:status] == 'active' }
              prepared = context.fetch(:prepared)
              remaining = goals.reject { |goal| prepared.any? { |item| item[:goal_id] == goal[:id] } }
              context[:pending] = remaining.size > 1
              goal = remaining.max_by { |entry| entry[:priority] }
              unless goal
                log.debug { '[executive] action=prepare status=deferred reason=no_pending_goal' }
                return
              end

              decision = agenda.decide(task: goal[:domain])
              unless decision[:focus] == goal[:focus]
                log.debug { '[executive] action=prepare status=deferred reason=focus_changed' }
                return
              end

              item = render.call(goal: goal, decision: decision)
              log.debug { '[executive] action=prepare status=deferred reason=no_rendered_item' } unless item
              prepared << item if item
              item
            end

            class << self
              def preparation_refusal(state, context, operation)
                return :no_pending_work unless context && context[:pending]
                return :operation_replaced unless context.dig(:goal_operation, :id) == operation[:id] && context.dig(:goal_operation, :status) == 'running'
                return :work_changed unless (operation[:kind] == 'check') == context.key?(:pending_release_check)

                :eligibility_changed if operation[:eligible] && !operation[:eligible].call(state: state, context: context)
              end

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

            def research_for(claim:, **)
              return unless @research && @operation && @operation[:kind] == 'initiative'
              return unless claim[:operation_id] && claim[:operation_id] == @operation[:id]

              verify_sources = claim.dig(:step, :stage) == 'verify' && (claim.key?(:primary_sources) || claim.key?(:confirmed_review))
              return unless verify_sources || Legion::Extensions::Agentic::Executive::GoalManagement::Research.eligible?(claim: claim)

              # Check again after every read, including the authorization lookup
              # immediately preceding a model decision or an MCP invocation.
              current = -> { current?(claim) && permitted?(claim) }
              Legion::Extensions::Agentic::Executive::GoalManagement::Research.new(
                grant: @research, ask: @ask, current: current, operation_id: claim.fetch(:operation_id), current_source: @current_source, inventory: @inventory
              )
            end

            def prepare_step(prepare_only)
              unless @ready.call
                log.debug { '[executive] action=reserve status=deferred reason=host_not_ready' }
                return {}
              end

              if @operation&.fetch(:kind) == 'initiative'
                log.debug { '[executive] action=reserve status=deferred reason=prepare_only' } if prepare_only
                claim = reserve unless prepare_only
                return claim ? { claim: claim } : { initiative: { status: :deferred } }
              end

              preparation = @operation ? @mind.prepare_next(operation: @operation) : @mind.prepare_next
              return preparation if preparation && preparation[:release_check]
              return { preparation: preparation } if preparation
              return {} if prepare_only || @operation

              claim = reserve
              claim ? { claim: claim } : {}
            end

            def finish(claim, response)
              return unless current?(claim)

              @mind.finish_work(claim: claim, response: response) { permitted?(claim) }
            end

            def verify_release(claim)
              unless @release_check
                log.warn '[executive] action=release_check status=deferred reason=missing_capability'
                return { check: { status: :deferred } }
              end

              authorized = @legacy_lock ? @legacy_lock.synchronize { authorized?(claim) } : authorized?(claim)
              unless authorized
                log.debug { '[executive] action=release_check status=stale reason=authorization_lost' }
                return { check: { status: :stale } }
              end

              result = @release_check.call(claim: claim)
              log.debug { '[executive] action=release_check status=stale reason=no_new_receipt' } unless result == :checked
              { check: { status: result == :checked ? :checked : :stale } }
            end

            def reserve
              revision = @revision.call
              if revision.nil?
                log.debug { '[executive] action=reserve status=deferred reason=no_policy' }
                return
              end

              work = @mind.reserve_work(operation: @operation) { |owner| @owner.call(owner: owner) }
              return unless work

              claim = work.merge(policy: revision)
              claim if current?(claim)
            end

            def permitted?(claim)
              reason = if !@revision.call.eql?(claim.fetch(:policy))
                         :policy_changed
                       elsif @operation && !@ready.call
                         :host_not_ready
                       elsif !@owner.call(owner: claim.fetch(:owner))
                         :owner_revoked
                       end
              log.debug { "[executive] action=claim status=stale reason=#{reason}" } if reason
              reason.nil?
            end

            def authorized?(claim)
              @ready.call && @owner.call(owner: claim.fetch(:owner))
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
