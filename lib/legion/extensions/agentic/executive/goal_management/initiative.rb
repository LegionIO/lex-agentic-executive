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
            LEASE_FIELDS = %i[goal_id attempt_id stage independent_review subject].freeze
            RETRY = { unavailable: :provider_missing, disabled: :provider_missing, invalid_output: :invalid_response,
                      invalid_request: :invalid_response, busy: :busy, timeout: :timeout }.freeze

            def initialize(owner:, context:, scope:, knowledge:, selector:, budget:, imprint:, **options)
              @agent_id = owner.fetch(:agent_id)
              @identity = owner.fetch(:identity)
              @generation = owner.fetch(:generation)
              @context = context
              @scope = scope
              @knowledge = knowledge
              @subjects = options[:subjects]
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

            def subject_projection(**) = @current_subjects

            # The owning host rechecks these private bindings outside the
            # snapshot read. [] means the marked goal has no usable evidence.
            def source_receipts(goal_ids:, **)
              limit = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitSnapshot::MAX_GOALS
              return {} unless goal_ids.is_a?(Array) && goal_ids.size.between?(1, limit)

              bindings = source_bindings
              facts = @knowledge.call.fetch(:facts)
              review(facts: facts)[:goals].each_with_object({}) do |goal, rows|
                id = goal[:id]
                next unless goal_ids.include?(id) && goal[:requires_evidence]

                rows[id] = []
                next if paused?(goal: goal)
                next unless current_passages?(goal: goal, facts: facts, binding: bindings[id])

                binding = source_binding(goal_id: id, bindings: bindings)
                rows[id] = binding.fetch(:primary_sources)
                next unless block_given? && rows[id].any? && goal[:verified] && check_details?(goal)

                spans = binding.fetch(:source_spans, [])
                verify = detail_check(goal: goal, facts: facts, binding: bindings.fetch(id))
                yield(goal_id: id, spans: spans, verify: verify)
              end
            end

            def goals(on_wait: nil, **)
              records = projected_review(&on_wait)[:goals]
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

              result = projected_review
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
                next goal.merge(research_turns: [], research_status: 'withheld', research_withheld: true) if goal[:review_status] == 'withheld'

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

              next_action = :retry if goal[:reason] == 'unsupported_details' && goal[:next_action] == 'retry'
              { status: :chosen, reason: :initiative, task: task, goal_id: goal[:id], focus: goal[:topic], next_action: next_action,
                method: goal[:approach], stage: goal[:stage], evidence_ids: goal[:evidence_ids],
                reasons: [goal[:why]], research: goal[:research], requires_evidence: goal[:requires_evidence],
                requires_review: goal[:requires_review], review_status: goal[:review_status], deliverable: goal[:deliverable] }.compact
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

            def record_feedback(goal_id:, outcome:, token:, select_next: true, stale_sources: nil, current_sources: nil, unsupported_sources: nil, **)
              return { recorded: false, reason: :unknown_goal } unless @context[:pursuit] && GOAL_OUTCOMES.include?(outcome)

              goal = feedback_goal(goal_id)
              return { recorded: false, reason: :confirmation_required } if paused?(goal: goal) && outcome != 'forgotten'

              if %w[helpful unhelpful].include?(outcome)
                refusal = rating_refusal(goal, current_sources, unsupported_sources)
                return { recorded: false, reason: refusal } if refusal

                confirmed_goal_id = goal_id
              end

              event = { stage: 'feedback', goal_id: goal_id, outcome: outcome, id: token }
              if outcome == 'retry'
                basis = retry_basis(goal: goal, stale_sources: stale_sources, current_sources: current_sources, unsupported_sources: unsupported_sources)
              end
              result = review(event: event, stale_goal_id: (goal_id if basis), confirmed_goal_id: confirmed_goal_id)
              return { recorded: false, reason: :unknown_goal } unless result[:changed] && result[:reason].to_s == outcome

              finish_feedback(result: result, event: event, select_next: select_next, basis: basis)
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

              return if step.key?(:subject) && review[:next_step] != step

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
              claim.merge!(source_binding(goal_id: step[:goal_id])) if step[:stage] == 'verify' && step.dig(:need, :evidence_requirement)
              if step[:stage] == 'verify' && step.dig(:need, :review_requirement)
                claim[:confirmed_review] = review_binding(step.dig(:need, :review_requirement), earlier, research_calls[step[:goal_id]])
              end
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
              response = check_verdict(claim: claim, response: response, review_goal: review_goal) if step[:stage] == 'verify'
              stopped = source_stop(claim: claim, response: response) || review_stop(claim: claim, response: response)
              outcome = budget_outcome(response, stopped)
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
              event[:evidence_stop] = stopped if stopped
              confirmed_goal_id = step[:goal_id] if claim[:primary_sources] && response[:confirmed_details] == true
              reviewed_goal_id = review_confirmation_id(claim: claim, step: step, stopped: stopped)
              result = remember(
                review(event: event, review_goal: review_goal, confirmed_goal_id: confirmed_goal_id, reviewed_goal_id: reviewed_goal_id),
                now: now
              )
              retain_research(claim: claim, outcome: result[:reason])
              if result[:reason] == :drafted && response[:research]
                Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ResearchEvidence.retain(
                  context: @context, step: step, calls: response[:research], **response.slice(:primary_sources, :source_spans)
                )
              end
              select_work if result[:needs].any?
              { status: result[:reason], stage: step[:stage], reason: stopped }.compact
            end

            def feedback_goal(id)
              goals.find { |entry| entry[:id] == id } || @context[:pursuit].fetch(:graded, []).find { |entry| entry[:id] == id }
            end

            def rating_refusal(goal, current, unsupported)
              return unless goal
              return goal[:reason] == 'unsupported_details' ? :unsupported_details : :missing_review if goal[:review_status] == 'withheld'
              return unless goal[:requires_evidence] && check_details?(goal)
              return :unsupported_details if same_batch?(goal, unsupported)

              :missing_evidence unless same_batch?(goal, current)
            end

            def finish_feedback(result:, event:, select_next:, basis:, **)
              id = event[:goal_id]
              @context[:pending_removals]&.delete(id)
              @context[:suspended_removals]&.delete(id)
              remember(result)
              select_work if select_next == true
              revised = result[:goals].find { |entry| entry[:id] == id }
              revised = goals.find { |entry| entry[:id] == id } if revised&.dig(:requires_review) && revised[:verified]
              receipt = { recorded: true, reason: result[:reason], goal: revised || { id: id, status: event[:outcome] } }
              receipt[:review_retry] = true if basis == :review
              receipt
            end

            # An earlier, untrustworthy presentation can only be replaced
            # under the current review policy and the same active source grant.
            def retry_basis(goal:, stale_sources:, current_sources:, unsupported_sources:, **)
              return unless goal && goal[:status] == 'ready'
              return :review if unsupported_details?(goal, unsupported_sources)
              return :source if !goal[:review_status] && same_batch?(goal, stale_sources)
              return :review if goal[:review_status] == 'withheld' && goal[:reason] == 'unsupported_details' && goal[:next_action] == 'retry'
              return unless goal[:requires_review] && goal[:review_status] == 'withheld' && goal[:reason] == 'invalid_review'

              :review if !goal[:requires_evidence] || same_batch?(goal, current_sources)
            end

            def check_details?(goal)
              Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ChecklistEvidence.applies_to_goal?(goal: goal)
            end

            def unsupported_details?(goal, sources)
              goal[:verified] && check_details?(goal) && same_batch?(goal, sources)
            end

            # Earlier references can still support their label-only presentation.
            # A request to show exact wording also needs the identified lookup
            # that supplied these documents to this draft on the current attempt.
            def current_passages?(goal:, facts:, binding:, **)
              need = facts.grep(Hash).find { |fact| fact[:id] == goal[:need_id] }
              return true unless need&.dig(:evidence_requirement, :display)
              return false unless binding && binding[:source_spans]

              saved = @context.fetch(:pursuit).fetch(:goals).find { |row| row[:id] == goal[:id] }
              return false unless saved && saved[:research_turns]

              policy = Legion::Extensions::Agentic::Executive.settings[:goal_management][:research]
              tools = Legion::Extensions::Agentic::Executive::GoalManagement::Research.available_tools
              review = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ResearchReview
              calls = review.visible(rows: saved[:research_turns], policy: policy, tools: tools).filter_map do |row|
                next unless row[:tool] == Legion::Extensions::Agentic::Executive::KNOWLEDGE_RETRIEVE && row[:provided_to].include?('work')
                next unless row.values_at(:stage, :outcome, :status) == %w[work drafted observed] && row[:attempt_id] == binding[:attempt_id]

                call = row.slice(:id, :tool, :sources)
                call if binding[:calls].include?(call)
              end
              Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ResearchEvidence.cited?(sources: binding[:primary_sources], calls: calls)
            end

            # The host obtains passages through its existing source check. A
            # missing or different excerpt cannot authorize a replacement.
            def detail_check(goal:, facts:, binding:, **)
              candidates = facts.select { |fact| fact.is_a?(Hash) && fact[:id] == goal[:need_id] }.uniq
              proof = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::SourceEvidence
              checklist = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ChecklistEvidence
              maximum = Legion::Extensions::Agentic::Executive::PROMPT_CEILINGS[:list_item_characters]
              lambda do |texts:, **, &present|
                next unless candidates.one?

                need = candidates.first
                passages = proof.passages(texts: texts, sources: binding[:primary_sources], spans: binding[:source_spans], maximum: maximum)
                next unless passages
                next false unless checklist.supported?(need: need, artifact: goal[:artifact], sources: passages)
                next true unless present && need.dig(:evidence_requirement, :display) == 'verbatim'
                next unless goal[:status] == 'ready' && goal[:verified] && !paused?(goal: goal)
                next unless proof.covered?(requirement: need[:evidence_requirement], sources: passages)

                display = presentation(goal: goal, need: need, binding: binding, passages: passages)
                next unless display

                present.call(display)
                true
              end
            end

            def presentation(goal:, need:, binding:, passages:, **)
              if need[:review_requirement]
                saved = @context.fetch(:pursuit).fetch(:goals).find { |row| row[:id] == goal[:id] }
                assessment = review_binding(need[:review_requirement], saved&.dig(:research_turns), binding[:calls])
                return unless assessment
              end

              prompt = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitRequest
              prompt.quoted_artifact(artifact: goal[:artifact], passages: passages, review: assessment)
            end

            def same_batch?(goal, batch)
              return false unless goal && goal[:status] == 'ready' && goal[:requires_evidence]
              return false unless Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::SourceEvidence.valid_batch?(sources: batch)

              source_binding(goal_id: goal[:id]).fetch(:primary_sources) == batch
            end

            def budget_outcome(response, stopped)
              return :invalid_response if %i[invalid_citation invalid_review].include?(stopped)
              return :success if stopped || response[:success] == true

              RETRY.fetch(response[:reason], :error)
            end

            def source_bindings
              evidence = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ResearchEvidence
              return {} unless evidence.valid?(context: @context)

              policy = Legion::Extensions::Agentic::Executive.settings[:goal_management][:research]
              return {} unless policy[:enabled] && policy[:stages][:work] && policy[:tools][:knowledge]

              Array(@context[:goal_research]).to_h { |row| [row[:goal_id], row] }
            end

            def source_binding(goal_id:, bindings: source_bindings, **)
              saved = bindings[goal_id]
              return { primary_sources: [], source_spans: [] } unless saved && saved[:primary_sources]

              json_load(json_dump(saved.slice(:primary_sources, :source_spans)))
            end

            def source_stop(claim:, response:, **)
              requirement = claim.dig(:request, :input, :need, :evidence_requirement)
              return unless requirement

              proof = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::SourceEvidence
              return response[:reason] if proof::STOPS.key?(response[:reason])
              return unless response[:success] == true

              case claim.dig(:step, :stage)
              when 'work'
                evidence = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ResearchEvidence
                return :missing_evidence unless proof.valid_spans?(spans: response[:source_spans], sources: response[:primary_sources])
                return :missing_evidence unless evidence.cited?(sources: response[:primary_sources], calls: response[:research])
                return :missing_evidence unless evidence.cited?(sources: response[:primary_sources], calls: observed_calls(claim))
                return :missing_evidence unless proof.covered?(requirement: requirement, sources: response[:primary_sources])
              when 'verify'
                return :missing_evidence unless proof.valid_spans?(spans: claim[:source_spans], sources: claim[:primary_sources])
              end
              nil
            end

            def review_stop(claim:, response:, **)
              requirement = claim.dig(:request, :input, :need, :review_requirement)
              return unless requirement
              return :missing_review if response[:reason] == :missing_review
              return unless response[:success] == true

              case claim.dig(:step, :stage)
              when 'work'
                evidence = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ResearchReview
                assessment = evidence.confirmed(requirement: requirement, turns: claim[:research_turns], calls: response[:research])
                draft = response[:data]
              when 'verify'
                assessment = claim[:confirmed_review]
                draft = claim.dig(:request, :input, :artifact)
              else
                return
              end
              return :missing_review unless assessment

              :invalid_review unless Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitRequest.reviewed_artifact(
                artifact: draft, review: assessment
              )
            end

            def check_verdict(claim:, response:, review_goal:, **)
              if response[:success] == true && !authored_excerpts?(claim, response[:data])
                log.warn '[executive] action=verify_deliverable status=rejected reason=invalid_citation'
                return { success: false, reason: :invalid_output }
              end

              criteria = claim.dig(:request, :input, :need, :deliverable_requirement, :criteria)
              response = check_deliverable(claim: claim, response: response, criteria: criteria) if response[:success] == true && criteria&.any?
              response = independent_check(claim: claim, response: response) if review_goal && response[:success] == true
              return response unless response[:success] == true && claim[:confirmed_review]

              prompt = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitRequest
              limits = Legion::Extensions::Agentic::Executive.settings[:goal_management][:prompt]
              unless prompt.valid_challenge_quote?(artifact: claim.dig(:request, :input, :artifact), data: response[:data], limits: limits)
                log.warn '[executive] action=verify_challenge status=rejected reason=invalid_citation'
                return { success: false, reason: :invalid_output }
              end

              response.merge(data: response[:data].except(:challenge_quotes))
            end

            def authored_excerpts?(claim, data)
              input = claim.dig(:request, :input)
              scope = input.dig(:need, :evidence_requirement, :scope)
              return true unless scope && data.is_a?(Hash) && data[:passed] == true

              quotes = data.values_at(:quotes, :challenge_quotes, :alternative_quotes).compact.flatten(1)
              Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::SourceEvidence.authored_quotes?(
                body: input.dig(:artifact, :body), scope: scope, sources: claim[:primary_sources], spans: claim[:source_spans],
                quotes: quotes, ordered: data.fetch(:deliverable_quotes, [])
              )
            end

            def check_deliverable(claim:, response:, criteria:, **)
              prompt = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitRequest
              limits = Legion::Extensions::Agentic::Executive.settings[:goal_management][:prompt]
              unless prompt.valid_deliverable_quotes?(artifact: claim.dig(:request, :input, :artifact), data: response[:data], criteria: criteria, limits: limits)
                log.warn '[executive] action=verify_deliverable status=rejected reason=invalid_citation'
                return { success: false, reason: :invalid_output }
              end

              response.merge(data: response[:data].except(:deliverable_quotes))
            end

            def observed_calls(claim)
              Array(claim[:research_turns]).filter_map do |turn|
                next unless turn[:stage] == 'work' && turn[:status] == 'observed' && turn[:provided_to].include?('work')

                turn.slice(:id, :tool, :sources)
              end
            end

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

            def retain_research(claim:, outcome:, **)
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

            def defer(step:, review_goal:, outcome:, now:, **)
              remember(review(review_goal: review_goal), now: now) if review_goal && step[:stage] == 'verify' && !step[:independent_review]
              log.debug { "[executive] action=finish status=deferred reason=#{outcome}" }
              { status: :deferred, reason: outcome }
            end

            def independent_check(claim:, response:, **)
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

              if step[:stage] == 'verify' && step.dig(:need, :evidence_requirement)
                expected = source_binding(goal_id: step[:goal_id])
                return :step_changed unless expected == claim.slice(:primary_sources, :source_spans)
              end
              if step[:stage] == 'verify' && step.dig(:need, :review_requirement)
                assessment = review_binding(step.dig(:need, :review_requirement), prior_research(plan), research_calls[step[:goal_id]])
                return :step_changed unless claim.key?(:confirmed_review) && assessment == claim[:confirmed_review]
              end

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

            def review_binding(requirement, turns, calls)
              policy = Legion::Extensions::Agentic::Executive.settings[:goal_management][:research]
              return unless policy[:stages][:work] && Legion::Extensions::Agentic::Executive::GoalManagement::Research.available_tools.include?(
                Legion::Extensions::Agentic::Executive::PLEXUS_REVIEW
              )

              evidence = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ResearchReview
              current = Array(turns).last(policy[:max_turns_per_goal]).select do |row|
                row[:outcome] == 'drafted' && row[:question] && row[:question].size <= policy[:question_characters] &&
                  row[:sources].size <= policy[:max_items] && row[:sources].size <= policy[:plexus_turns]
              end
              evidence.confirmed(requirement: requirement, turns: current, calls: calls)
            end

            def projected_review(&)
              facts = @knowledge.call[:facts]
              result = review(facts: facts, &)
              marked = result[:goals].select do |goal|
                goal[:requires_review] && (goal[:verified] || goal[:stage] == 'verify' || goal[:reason] == 'unsupported_details')
              end
              return result if marked.empty?

              calls = research_calls
              saved = result[:snapshot][:goals].to_h { |item| [item[:id], item[:research_turns]] }
              requirements = facts.filter_map { |fact| [fact[:id], fact[:review_requirement]] if fact.is_a?(Hash) }.to_h
              marked.each do |goal|
                assessment = review_binding(requirements[goal[:need_id]], saved[goal[:id]], calls[goal[:id]])
                next if project_assessment(goal, assessment)

                goal.delete(:artifact)
                goal.delete(:review_basis)
                goal.delete(:next_action) if goal[:reason] == 'unsupported_details'
                goal.merge!(verified: false, review_status: 'withheld')
              end
              result
            end

            def project_assessment(goal, assessment)
              return false if paused?(goal: goal) || !assessment
              return true unless goal[:artifact]

              preview = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitRequest.reviewed_artifact(
                artifact: goal[:artifact], review: assessment
              )
              unless preview
                goal.merge!(reason: 'invalid_review', next_action: 'retry') if goal[:status] == 'ready'
                return false
              end

              goal[:artifact] = preview
              true
            end

            def review(selection: nil, event: nil, review_goal: nil, stale_goal_id: nil, confirmed_goal_id: nil, reviewed_goal_id: nil,
                       facts: @knowledge.call[:facts], **, &)
              @planner.review(
                domain: 'general', facts: facts, snapshot: @context[:pursuit], subjects: current_subjects,
                constraints: constraints, selection: selection, event: event, review_goal: review_goal, stale_goal_id: stale_goal_id,
                confirmed_goal_id: confirmed_goal_id, reviewed_goal_id: reviewed_goal_id,
                held_ids: Array(@context[:pending_removals]) | Array(@context[:suspended_removals]), &
              )
            end

            # The host prepares this projection before entering its store transaction.
            # Reading it here performs no source I/O or inference.
            def current_subjects
              @current_subjects = @subjects&.call
            end

            def review_confirmation_id(claim:, step:, stopped:, **)
              return unless claim.dig(:request, :input, :need, :review_requirement) && stopped.nil?

              step[:goal_id]
            end

            def constraints
              @context[:preferences].filter_map do |item|
                next if item[:task] || item[:operation] != 'set' || held?(item[:fact_id])

                item.slice(:id, :domain, :value).merge(source: 'explicit', scope: @context[:key] == 'global' ? 'standing' : 'project')
              end
            end

            def remember(result, now: Time.now.to_i, **)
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
              return if result[:reason] == :subject_reader_unavailable || (@subjects && @current_subjects.nil?)

              ids = (@knowledge.call.values_at(:facts, :hypotheses).flatten + result[:goals] + result[:snapshot].fetch(:graded, [])).map { |row| row[:id] }
              if @current_subjects
                ids |= @current_subjects.map do |row|
                  Digest::SHA256.hexdigest(json_dump([result[:snapshot][:scope], 'wonder', row[:subject][:wonder_id]]))
                end
              end
              @context[:pending_removals]&.select! { |id| ids.include?(id) }
              @context[:suspended_removals]&.select! { |id| ids.include?(id) }
            end
          end
        end
      end
    end
  end
end
