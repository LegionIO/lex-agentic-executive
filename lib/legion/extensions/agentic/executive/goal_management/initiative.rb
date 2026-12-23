# frozen_string_literal: true

require 'digest/sha2'
require 'securerandom'
require 'legion/json'
require 'legion/logging'
require 'legion/extensions/agentic/executive/goal_management/helpers/goal_validation'
require 'legion/extensions/agentic/executive/goal_management/helpers/pursuit'
require 'legion/extensions/agentic/executive/goal_management/helpers/research_evidence'
require 'legion/extensions/agentic/executive/goal_management/research'

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          # One transaction's view of one relationship and project. The caller
          # owns the snapshot and supplies the selection and budget policies.
          class Initiative
            include Legion::JSON::Helper
            include Legion::Logging::Helper

            GOAL_OUTCOMES = %w[helpful unhelpful cancelled resolved forgotten kept retry].freeze
            LEASE_FIELDS = %i[goal_id attempt_id stage independent_review].freeze
            RETRY = { unavailable: :provider_missing, disabled: :provider_missing, invalid_output: :invalid_response,
                      invalid_request: :invalid_response, busy: :busy, timeout: :timeout }.freeze

            def initialize(owner:, context:, scope:, knowledge:, selector:, budget:, imprint:, **)
              @agent_id = owner.fetch(:agent_id)
              @identity = owner.fetch(:identity)
              @generation = owner.fetch(:generation)
              @context = context
              @scope = scope
              @knowledge = knowledge
              @selector = selector
              @budget = budget
              @imprint = imprint
              @planner = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Pursuit.new(
                agent_id: @agent_id, identity: @identity, generation: scope
              )
            end

            def inspect(**)
              "#<#{self.class.name}>"
            end

            def history(**) = review.fetch(:history)

            def goals(**)
              records = review[:goals]
              receipts = @context[:goal_research]
              return records unless receipts

              records.each do |goal|
                next unless goal[:verified] && !paused?(goal: goal)

                receipt = receipts.find { |row| row[:goal_id] == goal[:id] }
                goal[:research] = json_load(json_dump(receipt[:calls])) if receipt
              end
            end

            # Keep research out of the ordinary report and foreground advisory.
            def goal_review(goal_id:, reference_revision: nil, **)
              goal_reviews(goal_ids: [goal_id]) { reference_revision }.first
            end

            # One read per owner and project. Resolve each plan's live approval
            # separately without sharing a snapshot or caching a grant.
            def goal_reviews(goal_ids:, **)
              limit = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitSnapshot::MAX_GOALS
              return [] unless goal_ids.is_a?(Array) && goal_ids.size.between?(1, limit)

              result = review
              goals = result[:goals].to_h { |item| [item[:id], item] }
              records = result[:snapshot][:goals].to_h { |item| [item[:id], item] }
              calls = research_calls
              policy = Legion::Extensions::Agentic::Executive.settings[:goal_management][:research]
              names = Legion::Extensions::Agentic::Executive::GoalManagement::Research.available_tools
              goal_ids.uniq.filter_map do |id|
                goal = goals[id]
                next if !goal || paused?(goal: goal)

                saved = records.fetch(id)
                next if saved[:redacted]

                revision = (yield(goal: goal.slice(:id, :need_id, :approach).transform_values(&:dup)) if block_given? && reference_review?(saved, policy))
                Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ResearchReview.project(
                  goal: goal, saved: saved, calls: (calls[id] if saved[:draft]), tools: names, policy: policy, reference_revision: revision
                )
              end
            end

            # A query never creates a commitment or runs an inference.
            def decision(task:, options:, methods:, **)
              rows = goals.select do |goal|
                %w[active ready].include?(goal[:status]) && !paused?(goal: goal) &&
                  topic_label(goal[:topic]) == topic_label(task)
              end
              return { status: :abstained, reason: :unknown_topic } if rows.empty?
              return { status: :abstained, reason: :ambiguous_topic } unless rows.one?

              goal = rows.first
              return { status: :abstained, reason: :unavailable_option } if options && !options.include?(goal[:topic])
              return { status: :abstained, reason: :unavailable_method } if methods && !methods.map(&:to_s).include?(goal[:approach])

              { status: :chosen, reason: :initiative, task: task, goal_id: goal[:id], focus: goal[:topic],
                method: goal[:approach], stage: goal[:stage], evidence_ids: goal[:evidence_ids],
                reasons: [goal[:why]], research: goal[:research] }.compact
            end

            def paused?(goal:, **)
              return false unless goal

              [goal[:id], goal[:need_id], *goal[:constraint_ids]].any? { |id| held?(id) }
            end

            def invalidate!(token:, **)
              @context[:work_epoch] = Digest::SHA256.hexdigest(json_dump(['work', @scope, token]))
            end

            def reconcile!(**)
              remember(review)
            end

            def select_work(imprint: nil, **)
              plan = reconcile!
              return if plan[:needs].empty?

              needs = plan[:needs].reject { |need| held?(need[:id]) }
              option = @selector.call(
                agent_id: @agent_id, identity: @identity, generation: @scope,
                needs: needs, history: plan[:history], imprint: imprint || @imprint.call
              )
              unless option[:status] == :chosen
                log.debug { "[executive] action=select status=abstained candidates=#{needs.size}" }
                return
              end

              remember(review(selection: option))
            end

            def record_feedback(goal_id:, outcome:, token:, select_next: true, **)
              return { recorded: false, reason: :unknown_goal } unless @context[:pursuit] && GOAL_OUTCOMES.include?(outcome)

              goal = goals.find { |entry| entry[:id] == goal_id }
              goal ||= @context[:pursuit].fetch(:graded, []).find { |entry| entry[:id] == goal_id }
              return { recorded: false, reason: :confirmation_required } if paused?(goal: goal) && outcome != 'forgotten'

              event = { stage: 'feedback', goal_id: goal_id, outcome: outcome, id: token }
              result = review(event: event)
              return { recorded: false, reason: :unknown_goal } unless result[:changed] && result[:reason].to_s == outcome

              @context[:pending_removals]&.delete(goal_id)
              @context[:suspended_removals]&.delete(goal_id)
              remember(result)
              select_work if select_next == true
              revised = result[:goals].find { |entry| entry[:id] == goal_id }
              { recorded: true, reason: result[:reason], goal: revised || { id: goal_id, status: outcome } }
            end

            def reserve(now:, **)
              plan = remember(review, now: now)
              held = paused?(goal: plan[:selected])
              step = plan[:next_step] unless held
              unless step && @context[:work_due] <= now
                reason = if held
                           :held
                         elsif step
                           :not_due
                         else
                           :no_step
                         end
                log.debug { "[executive] action=reserve status=deferred reason=#{reason}" }
                return
              end

              lease = SecureRandom.hex(32)
              limit = @budget.call(scope: @scope, state: @context[:budget], now: now, event: :reserve, attempt_id: lease)
              @context[:work_due] = limit[:retry_at] || (now + Legion::Extensions::Agentic::Executive.settings[:goal_management][:retry_seconds])
              unless limit[:allowed]
                log.debug { "[executive] action=reserve status=deferred reason=budget decision=#{limit[:reason]} retry_at=#{@context[:work_due]}" }
                return
              end

              @context[:budget] = limit[:state]
              log.debug { "[executive] action=reserve status=leased stage=#{step[:stage]} lease_s=#{@context[:work_due] - now}" }
              claim = { owner: @identity, generation: @generation, key: @context[:key], lease: lease, expires_at: @context[:work_due],
                        epoch: @context[:work_epoch], request: request_for(step), step: step.slice(*LEASE_FIELDS) }
              earlier = prior_research(plan)
              claim[:prior_research] = earlier if earlier
              claim
            end

            def current?(claim:, now: Time.now.to_i, **)
              reason = stale_reason(claim, now)
              log.debug { "[executive] action=lease status=stale reason=#{reason}" } if reason
              reason.nil?
            end

            # A completion only advances the exact leased step. Provider
            # availability changes the retry time without grading the goal.
            def finish(claim:, response:, now:, **)
              return unless current?(claim: claim, now: now)

              step = claim.fetch(:step)
              review_goal = step[:goal_id] if Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitRequest.independent_check?(claim: claim)
              response = independent_check(claim: claim, response: response) if review_goal && step[:stage] == 'verify' && response[:success] == true
              outcome = response[:success] == true ? :success : RETRY.fetch(response[:reason], :error)
              limit = @budget.call(scope: @scope, state: @context[:budget], now: now, event: :finish, attempt_id: claim[:lease], outcome: outcome)
              unless limit[:allowed]
                log.warn '[executive] action=finish status=rejected reason=budget_refused'
                return
              end

              @context[:budget] = limit[:state]
              @context[:work_due] = limit[:retry_at] || now
              unless %i[success invalid_response].include?(outcome)
                retain_research(claim: claim, outcome: :deferred)
                return defer(step: step, review_goal: review_goal, outcome: outcome, now: now)
              end

              event = step.merge(id: claim[:lease])
              event.merge!(outcome == :success ? { result: response[:data] } : { error: true })
              result = remember(review(event: event, review_goal: review_goal), now: now)
              retain_research(claim: claim, outcome: result[:reason])
              if result[:reason] == :drafted && response[:research]
                Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ResearchEvidence.retain(
                  context: @context, step: step, calls: response[:research]
                )
              end
              select_work if result[:needs].any?
              { status: result[:reason], stage: step[:stage] }
            end

            private

            def reference_review?(saved, policy)
              return false unless policy[:enabled] && policy[:stages][:plan] && policy[:tools].value?(true)

              saved.fetch(:research_turns, []).any? { |turn| turn[:reference_revision] }
            end

            def research_calls
              return {} unless Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ResearchEvidence.valid?(context: @context)

              Array(@context[:goal_research]).to_h { |receipt| [receipt[:goal_id], receipt[:calls]] }
            end

            def prior_research(plan)
              plan[:snapshot][:goals].find { |goal| goal[:id] == plan[:next_step][:goal_id] }[:research_turns]
            end

            def retain_research(claim:, outcome:)
              turns = claim[:research_turns]
              return unless turns.is_a?(Array) && turns.any?

              operation = @context[:goal_operation]
              return unless operation&.values_at(:kind, :status, :id) == ['initiative', 'running', claim[:operation_id]]

              snapshot = @context.fetch(:pursuit)
              step = claim.fetch(:step)
              goal = snapshot.fetch(:goals).find { |item| item[:id] == step[:goal_id] }
              return unless goal

              previous = goal.fetch(:research_turns, [])
              ordinal = previous.count { |row| row[:stage] == step[:stage] && row[:round] == 1 } + 1
              revision = outcome == :deferred ? goal[:revision] : goal[:revision] - 1
              binding = { attempt: ordinal, revision: revision, attempt_id: step[:attempt_id], outcome: outcome.to_s }
              binding[:reference_revision] = claim[:context_revision] if step[:stage] == 'plan'
              records = previous + turns.map { |row| row.merge(binding) }
              replacement = goal.merge(research_turns: records)
              candidate = snapshot.merge(goals: snapshot[:goals].map { |item| item.equal?(goal) ? replacement : item })
              raise ArgumentError, 'invalid research turn binding' unless @planner.valid?(snapshot: candidate)

              goal[:research_turns] = json_load(json_dump(records))
            end

            def defer(step:, review_goal:, outcome:, now:)
              remember(review(review_goal: review_goal), now: now) if review_goal && step[:stage] == 'verify' && !step[:independent_review]
              log.debug { "[executive] action=finish status=deferred reason=#{outcome}" }
              { status: :deferred, reason: outcome }
            end

            def independent_check(claim:, response:)
              review = response[:data]
              prompt = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitRequest
              limits = Legion::Extensions::Agentic::Executive.settings[:goal_management][:prompt]
              if prompt.valid_independent_review?(artifact: claim.dig(:request, :input, :artifact), data: review, limits: limits)
                log.debug { "[executive] action=verify_alternative status=#{review[:passed] ? 'cited' : 'declined'}" }
                return response
              end

              log.warn '[executive] action=verify_alternative status=rejected reason=invalid_citation'
              { success: false, reason: :invalid_output }
            end

            def stale_reason(claim, now)
              return :invalid_claim unless claim.is_a?(Hash)
              return :epoch_changed unless claim[:epoch] == @context[:work_epoch]
              return :scope_changed unless claim.values_at(:owner, :generation, :key) == [@identity, @generation, @context[:key]]
              return :deadline_changed unless claim[:expires_at] == @context[:work_due] && @context[:work_due]
              return :expired unless now < @context[:work_due]
              return :lease_lost unless @context.dig(:budget, :leased) && @context.dig(:budget, :debits)&.last&.last == claim[:lease]
              return :clock_reversed if now < @context[:budget][:at]

              changed_step_reason(claim)
            end

            def changed_step_reason(claim)
              plan = review
              step = plan[:next_step]
              return :no_step unless step
              return :held if paused?(goal: plan[:selected])
              return :step_changed unless step.slice(*LEASE_FIELDS) == claim[:step]
              return :step_changed unless prior_research(plan) == claim[:prior_research]

              :request_changed unless request_for(step) == claim[:request]
            end

            def request_for(step)
              Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitRequest.build(step: step)
            end

            def held?(id)
              Array(@context[:pending_removals]).include?(id) || Array(@context[:suspended_removals]).include?(id)
            end

            def topic_label(value)
              value.unicode_normalize(:nfkc).downcase(:fold).gsub(/[[:space:]]+/, ' ').strip
            end

            def review(selection: nil, event: nil, review_goal: nil)
              @planner.review(
                domain: 'general', facts: @knowledge.call[:facts], snapshot: @context[:pursuit],
                constraints: constraints, selection: selection, event: event, review_goal: review_goal,
                held_ids: Array(@context[:pending_removals]) | Array(@context[:suspended_removals])
              )
            end

            def constraints
              @context[:preferences].filter_map do |item|
                next if item[:task] || item[:operation] != 'set' || held?(item[:fact_id])

                item.slice(:id, :domain, :value).merge(source: 'explicit', scope: @context[:key] == 'global' ? 'standing' : 'project')
              end
            end

            def remember(result, now: Time.now.to_i)
              @context[:pursuit] = result.fetch(:snapshot) if result[:changed]
              Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ResearchEvidence.reconcile(context: @context)
              prune_withdrawals(result) if @context[:pending_removals]&.any? || @context[:suspended_removals]&.any?
              if !result[:selected] || paused?(goal: result[:selected])
                @context.delete(:work_due)
              elsif result[:next_step]
                @context[:work_due] ||= 0
              elsif !@context[:work_due] || @context[:work_due] <= now
                # The original evidence still supports this active pursuit.
                # A stricter policy can withhold the next step temporarily.
                @context[:work_due] = now + Legion::Extensions::Agentic::Executive.settings[:goal_management][:retry_seconds]
              end
              result
            end

            def prune_withdrawals(result)
              ids = (@knowledge.call.values_at(:facts, :hypotheses).flatten + result[:goals] + result[:snapshot].fetch(:graded, [])).map { |row| row[:id] }
              @context[:pending_removals]&.select! { |id| ids.include?(id) }
              @context[:suspended_removals]&.select! { |id| ids.include?(id) }
            end
          end
        end
      end
    end
  end
end
