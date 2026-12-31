# frozen_string_literal: true

require 'digest/sha2'
require 'legion/json'
require 'legion/logging'
require 'legion/extensions/agentic/executive/goal_management/helpers/goal_validation'
require 'legion/extensions/agentic/executive/goal_management/helpers/deliverable'
require 'legion/extensions/agentic/executive/goal_management/helpers/pursuit_preferences'
require 'legion/extensions/agentic/executive/goal_management/helpers/pursuit_grounding'
require 'legion/extensions/agentic/executive/goal_management/helpers/pursuit_request'
require 'legion/extensions/agentic/executive/goal_management/helpers/pursuit_snapshot'
require 'legion/extensions/agentic/executive/goal_management/helpers/pursuit_history'

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          module Helpers
            # A single private context. The host owns authorisation, durable writes, retries
            # after process loss and model execution. This reducer never calls a tool or model.
            class Pursuit
              include Legion::Logging::Helper
              include Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitSnapshot
              include Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitHistory
              include Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitPreferences
              include Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitGrounding

              APPROACHES = {
                'need'        => %w[checklist draft comparison diagnostic_questions].freeze,
                'opportunity' => %w[draft comparison checklist diagnostic_questions].freeze,
                'question'    => %w[draft comparison checklist diagnostic_questions].freeze
              }.freeze
              FEEDBACK = %w[helpful unhelpful resolved cancelled forgotten retry].freeze

              def initialize(agent_id:, identity:, generation:, **)
                @owner = { agent_id: agent_id, identity: identity, generation: generation }
                @scope = digest(@owner.values) if valid_owner?
              end

              def inspect(**)
                "#<#{self.class.name}>"
              end

              # The host can supply a lower read limit than the snapshot format.
              # A late assessment belongs with the attempt it graded.
              def self.bounded_history(history:, limit:, **)
                return history if history.size <= limit

                groups = history.group_by { |item| item[:attempt_id] || item[:id] }
                retained = {}
                history.reverse_each do |item|
                  key = item[:attempt_id] || item[:id]
                  next if retained.key?(key)

                  limit -= groups.fetch(key).size
                  break if limit.negative?

                  retained[key] = true
                end
                history.select { |item| retained.key?(item[:attempt_id] || item[:id]) }
              end

              def review(domain:, snapshot:, facts:, selection:, event:, constraints: [], subjects: nil, **options, &)
                raise ArgumentError, 'invalid pursuit owner or state' unless valid?(snapshot: snapshot)
                raise ArgumentError, 'invalid pursuit domain' unless token?(domain) && (!snapshot || domain == snapshot[:domain])
                raise ArgumentError, 'supply an adoption or an event' if selection && event

                questions = question_records(subjects: subjects)
                if subject_reader_unavailable?(subjects: subjects, snapshot: snapshot)
                  return { changed: false, reason: :subject_reader_unavailable, snapshot: copy(snapshot), goals: [], needs: [],
                           selected: nil, next_step: nil, history: [] }
                end

                @questions = questions
                @goal_settings = Legion::Extensions::Agentic::Executive.settings[:goal_management]
                Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::GoalValidation.validate!(values: @goal_settings)
                @state = snapshot ? copy(snapshot) : { version: 1, scope: @scope, domain: domain, sequence: 0, goals: [], retired: [] }
                @held_ids = options.fetch(:held_ids, [])
                @review_goal = options[:review_goal]
                @stale_goal_id = options[:stale_goal_id]
                @confirmed_goal_id = options[:confirmed_goal_id]
                @reviewed_goal_id = options[:reviewed_goal_id]
                @facts = eligible_facts(facts)
                prepare_preferences(facts, constraints)
                @changed = reconcile
                @changed = true if snapshot && snapshot[:graded] != @state[:graded]
                reason = if event
                           receive(event)
                         elsif selection
                           adopt(selection)
                         elsif @changed
                           :source_changed
                         else
                           :review
                         end
                reconcile_review
                if @changed
                  trim_grades
                  reconcile_references
                end
                log_review(reason)
                result(reason, &)
              end

              # A departure may expire before the reviewer answers. Retain the
              # criterion only for this pending draft, including schema retries.
              def reconcile_review
                return unless @changed || @review_goal

                @state[:goals].each do |goal|
                  if goal[:stage] != 'verify'
                    goal.delete(:independent_review)
                  elsif goal[:id] == @review_goal && !goal[:independent_review]
                    goal[:independent_review] = true
                    @changed = true
                  end
                end
              end

              def log_review(reason)
                if reason == :invalid_event
                  log.warn '[executive] action=pursuit status=rejected reason=invalid_event'
                elsif reason != :review
                  log.debug do
                    status = reason != :retry && FEEDBACK.include?(reason.to_s) ? :feedback : reason
                    "[executive] action=pursuit status=#{status} changed=#{@changed}"
                  end
                end
              end

              def copy(value)
                json_load(json_dump(value))
              end

              def subject_reader_unavailable?(subjects:, snapshot:, **)
                subjects.nil? && snapshot && (snapshot[:goals] + snapshot.fetch(:graded, [])).any? { |goal| goal.key?(:subject) }
              end

              def question_text?(value)
                value.is_a?(String) && value.encoding == Encoding::UTF_8 && value.valid_encoding? && !value.strip.empty? &&
                  Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitPreferences.safe?(text: value, max_bytes: 320)
              end

              def question_record?(row)
                return false unless row.is_a?(Hash) && row.size == 3 && (row.keys - %i[subject question priority]).empty?
                return false unless Legion::Extensions::Agentic::Executive::Volition::Helpers::Intention.valid_source?(source: row[:subject])

                priority = row[:priority]
                question_text?(row[:question]) && (priority.is_a?(Integer) || priority.is_a?(Float)) && priority.finite? && priority.between?(0, 1)
              end

              def question_records(subjects:, **)
                return {} if subjects.nil?
                raise ArgumentError, 'invalid question collection' unless subjects.is_a?(Array) && subjects.size <= 32

                records = subjects.map do |row|
                  raise ArgumentError, 'invalid question record' unless question_record?(row)

                  subject = copy(row[:subject])
                  { id: digest([@scope, 'wonder', subject[:wonder_id]]), subject: subject, question: row[:question].dup,
                    priority: row[:priority], kind: 'question', source: 'system', explicit: false, evidence_ids: [],
                    topic: subject[:domain], value: row[:question].dup }
                end
                raise ArgumentError, 'duplicate question root' unless records.uniq { |row| row[:id] }.size == records.size

                records.to_h { |row| [row[:id], row] }
              end

              def record_for(goal:, **)
                return @facts[goal[:need_id]] unless goal.key?(:subject)

                record = @questions[goal[:need_id]]
                record if record && record[:subject] == goal[:subject]
              end

              def admitted_record?(fact)
                fact && (fact.key?(:subject) ? fact[:priority].positive? : supported?(fact))
              end

              def eligible_facts(facts)
                unless facts.is_a?(Array) && facts.size <= Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitSnapshot::MAX_FACTS
                  raise ArgumentError, 'invalid fact collection'
                end

                facts.select { |fact| eligible?(fact) }
                     .group_by { |fact| fact[:id] }
                     .filter_map { |_id, rows| rows.first if rows.uniq.one? }
                     .to_h { |fact| [fact[:id], fact] }
              end

              def eligible?(fact)
                return false unless fact.is_a?(Hash) && owner_matches?(fact)
                return false if fact.key?(:subject)
                return false if fact.values_at(:replayed, :quoted, :internal, :temporary, :revoked, :resolved, :incognito, :generated).any?
                return false unless %w[need opportunity].include?(fact[:kind]) && %w[standing project].include?(fact.fetch(:scope, 'standing'))
                return false unless digest?(fact[:id]) && ids?(fact[:evidence_ids], 64)
                return false unless Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitPreferences.safe_constraint?(row: fact)
                return false unless valid_requirements?(fact)

                supported?(fact, policy: Legion::Extensions::Agentic::Executive::EVIDENCE_FLOORS)
              end

              def valid_requirements?(fact)
                return true unless fact.key?(:evidence_requirement) || fact.key?(:review_requirement) || fact.key?(:deliverable_requirement)
                return false unless fact[:source] == 'explicit'

                proof = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::SourceEvidence
                checks = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ResearchReview
                return false if fact.key?(:evidence_requirement) && !proof.valid_requirement?(requirement: fact[:evidence_requirement])
                return false if fact.key?(:review_requirement) && !checks.valid_requirement?(requirement: fact[:review_requirement])

                if fact.dig(:evidence_requirement, :display) && !Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Deliverable.item_work?(need: fact)
                  return false
                end
                return true unless fact.key?(:deliverable_requirement)

                fact[:kind] == 'need' && Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Deliverable.valid?(item: fact[:deliverable_requirement])
              end

              def supported?(fact, policy: @goal_settings, **)
                confidence = fact[:confidence]
                return false unless (confidence.is_a?(Integer) || confidence.is_a?(Float)) && confidence.finite? && confidence.between?(0, 1)

                case fact[:source]
                when 'explicit' then confidence >= policy[:min_explicit_confidence] && fact[:evidence_ids].any?
                when 'inferred' then confidence >= policy[:min_inferred_confidence] && supporting_ids(fact: fact).size >= policy[:min_inferred_evidence]
                else false
                end
              end

              # Memory retains weaker observations for withdrawal. Only its
              # qualifying votes can justify adoption. Legacy facts carry one list.
              def supporting_ids(fact:, **)
                retained = fact[:evidence_ids]
                return retained unless fact[:source] == 'inferred' && fact.key?(:support_ids)

                votes = fact[:support_ids]
                return [] unless ids?(votes, retained.size) && (votes - retained).empty?

                votes
              end

              def fingerprint(fact)
                return digest([@scope, fact[:subject], fact[:question]]) if fact.key?(:subject)

                fields = [@scope, fact[:kind], canonical(fact[:topic]), canonical(fact[:value])]
                fields << fact[:evidence_requirement].values_at(:source, :references, :scope) if fact[:evidence_requirement]
                fields << fact.dig(:evidence_requirement, :display) if fact.dig(:evidence_requirement, :display)
                fields << fact[:review_requirement].values_at(:kind, :claim) if fact[:review_requirement]
                fields << fact[:deliverable_requirement].values_at(:format, :criteria) if fact[:deliverable_requirement]
                digest(fields)
              end

              # Removing a source also removes its work and all derived credit. Neither
              # a late completion nor a second copy of the retired evidence reopens work.
              def reconcile
                eligible = (@facts.keys + @questions.keys).map { |id| retirement_key(id) }
                pruned = @state[:retired].select! { |key| eligible.include?(key) }
                changed = !pruned.nil?
                graded.select! { |group| reconcile_grade(group) }
                @state[:goals].dup.each do |goal|
                  fact = record_for(goal: goal)
                  if !fact || goal[:source] != fingerprint(fact)
                    @state[:goals].delete(goal)
                    changed = true
                  elsif (goal[:evidence_ids] - fact[:evidence_ids]).any?
                    if renewed_judgment?(goal, fact)
                      goal[:explicit_need] = true
                      goal[:evidence_ids] = fact[:evidence_ids]
                      retire_work(goal)
                    else
                      @state[:goals].delete(goal)
                    end
                    changed = true
                  elsif goal[:seal] && !grounded?(goal, goal[:review])
                    goal[:stage] == 'closed' ? remove(goal) : @state[:goals].delete(goal)
                    changed = true
                  elsif reconcile_constraints(goal, fact)
                    changed = true
                  end
                end
                changed
              end

              def reconcile_constraints(goal, fact)
                previous = goal.fetch(:constraint_marks, [])
                current = constraint_marks(fact)
                ids = constraints_for(fact).map { |row| row[:id] }.uniq
                if previous == current && goal.fetch(:constraint_ids, []) == ids
                  # Older snapshots inferred a match from the words alone.
                  return false unless goal[:basis] == 'preference_fit' && goal[:approach] != preferred_approach(fact)
                  return goal.delete(:basis) if goal[:stage] == 'closed'
                end

                if goal[:status] == 'blocked' && (current - previous).any?
                  # A new supporting instruction can justify a fresh proposal.
                  # Reissuing the same preference with a new ID cannot.
                  if goal[:constraint_signature] == constraint_signature(fact)
                    bind_preferences(goal, fact)
                  else
                    @state[:goals].delete(goal)
                  end
                elsif goal[:stage] != 'closed'
                  @state[:goals].delete(goal)
                elsif (previous - current).empty?
                  return false
                elsif %w[helpful unhelpful].include?(goal[:outcome])
                  # Keep the person's actual assessment while removing text derived
                  # from withdrawn evidence. This goal cannot be proposed again.
                  %i[plan note draft review seal constraint_ids constraint_marks constraint_signature research_turns].each { |key| goal.delete(key) }
                  goal[:redacted] = true
                else
                  remove(goal)
                end
                true
              end

              def active
                @state[:goals].find { |goal| goal[:status] == 'active' }
              end

              def needs
                return [] if active

                if @state[:goals].count { |goal| goal[:status] == 'ready' } >= @goal_settings[:max_waiting]
                  # Report only a real candidate withheld from selection. The
                  # owner read cannot choose a method or create a queued job.
                  yield reason: :ready_queue_full if block_given? && candidate_facts.any? { |fact| !@held_ids.include?(fact[:id]) }
                  return []
                end
                return [] if at_capacity? && !retirable

                candidate_facts.map { |fact| proposal(fact) }
              end

              def candidate_facts
                used = (@state[:goals] + graded).map { |goal| goal[:source] }
                (@facts.values.select { |fact| supported?(fact) } + @questions.values.select { |fact| fact[:priority].positive? })
                  .reject { |fact| used.include?(fingerprint(fact)) || @state[:retired].include?(retirement_key(fact[:id])) }
                  .uniq { |fact| fingerprint(fact) }
                  .each_with_index.sort_by { |fact, index| [-(fact.key?(:subject) ? fact[:priority] : fact[:confidence]), index] }
                  .map(&:first).first(@goal_settings[:candidate_limit])
              end

              def proposal(fact)
                requested = fact.dig(:deliverable_requirement, :format)
                preference = preferred_approach(fact) unless requested
                options = requested ? [requested] : APPROACHES.fetch(fact[:kind])
                fact.slice(:id, :kind, :source, :confidence, :subject).merge(
                  evidence_ids: supporting_ids(fact: fact),
                  scope: @scope, domain: fact.key?(:subject) ? fact[:subject][:domain] : @state[:domain],
                  focus: fact.key?(:subject) ? digest(['wonder', fact[:subject][:wonder_id]]) : digest([canonical(fact[:topic])]),
                  explicit: fact[:source] == 'explicit', status: 'proposed', priority: fact.key?(:subject) ? fact[:priority] : fact[:confidence],
                  options: preference ? [preference] | options : options, preferred_approach: preference,
                  clarifying_options: ['diagnostic_questions'] & options
                ).compact
              end

              def adopt(selection)
                return :busy if active
                return :abstained unless selection.is_a?(Hash) && selection[:status].to_s == 'chosen' && owner_matches?(selection)

                need = needs.find { |entry| entry[:id] == selection[:need_id] }
                events = history
                return :stale_selection unless need && eligible_selection?(need, selection, events)

                basis, outcomes = selection_basis(selection, events)
                retire_work(retirable) if at_capacity?
                @state[:sequence] += 1
                record = {
                  id: goal_id(need[:id], @state[:sequence]), number: @state[:sequence], need_id: need[:id],
                  focus: need[:focus], source: fingerprint(record_for(goal: need.merge(need_id: need[:id]))), evidence_ids: need[:evidence_ids],
                  approach: selection[:approach], basis: basis, status: 'active', stage: 'plan', attempts: 0, revision: 1,
                  failures: 0, replans: 0, receipts: [], history: []
                }
                if need.key?(:subject)
                  record[:subject] = copy(need[:subject])
                  @state[:version] = 2
                end
                record[:explicit_need] = true if need[:explicit]
                record[:outcome_ids] = outcomes if outcomes.any?
                bind_preferences(record, record_for(goal: record))
                @state[:goals] << record
                @changed = true
                :adopted
              end

              def eligible_selection?(need, selection, events)
                return false if @held_ids.include?(need[:id])

                if need.key?(:subject)
                  return false unless selection[:subject] == need[:subject] && selection[:scope] == @scope
                  return false if selection.key?(:options) && selection[:options] != need[:options]
                elsif selection.key?(:subject)
                  return false
                end
                return false unless need[:options].include?(selection[:approach])
                return false if selection.key?(:scope) && selection[:scope] != @scope
                return false unless %i[domain focus evidence_ids].all? { |k| need[k] == selection[k] }

                refs = selection.fetch(:outcome_ids, [])
                ids?(refs, Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitSnapshot::MAX_HISTORY) &&
                  (refs - events.map { |item| item[:id] }).empty?
              end

              def at_capacity?
                @state[:goals].size >= Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitSnapshot::MAX_GOALS
              end

              def retirable
                @state[:goals].find { |entry| entry[:stage] == 'closed' && !held?(entry) }
              end

              def remove(goal)
                @state[:retired] |= [retirement_key(goal[:need_id])]
                @state[:goals].delete(goal)
              end

              def next_step(goal)
                return unless permitted_step?(goal)

                fact = record_for(goal: goal)
                step = { goal_id: goal[:id], attempt_id: attempt_id(goal), stage: goal[:stage], approach: goal[:approach],
                         need: fact.slice(:kind, :topic, :value, :evidence_requirement, :review_requirement, :deliverable_requirement) }
                step[:subject] = copy(goal[:subject]) if goal.key?(:subject)
                preferences = prompt_preferences(fact)
                step[:constraints] = preferences.map { |row| row.slice(:topic, :value) } if preferences.any?
                step[:plan] = goal[:plan] if goal[:plan]
                step[:artifact] = goal[:draft] if goal[:draft]
                step[:independent_review] = true if goal[:independent_review]
                step[:revision_note] = goal[:note] if goal[:note]
                step[:retry_reason] = goal[:retry_reason] if goal[:retry_reason]
                step
              end

              # Pause work without inventing a failure or changing a receipt.
              def permitted_step?(goal)
                return false unless goal[:attempts] < @goal_settings[:attempt_limit] && admitted_record?(record_for(goal: goal))

                requirement = record_for(goal: goal)[:deliverable_requirement]
                if requirement
                  return false unless goal[:approach] == requirement[:format]
                  return false unless Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Deliverable.fits?(
                    item: requirement, limits: @goal_settings[:prompt]
                  )
                end
                fits_prompt?(plan: goal[:plan], artifact: goal[:draft], note: goal[:note], limits: @goal_settings[:prompt])
              end

              def receive(event)
                return :invalid_event unless event.is_a?(Hash) && owner_matches?(event) && event_id?(event[:id])
                return :invalid_event if event.key?(:scope) && event[:scope] != @scope

                goal = @state[:goals].find { |entry| entry[:id] == event[:goal_id] }
                receipt = digest([@scope, 'event', event[:id]])
                return :duplicate if (@state[:goals] + graded).any? { |record| record[:receipts].include?(receipt) }
                return remove_grade(event) unless goal

                return feedback(goal, event, receipt) if event[:stage].to_s == 'feedback'
                return :stale_event unless goal[:status] == 'active' && permitted_step?(goal)
                return :stale_event unless goal[:stage] == event[:stage].to_s && event[:attempt_id] == attempt_id(goal)

                process_response(goal, event, receipt)
              end

              def evidence_stop?(goal, reason)
                return false unless Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::SourceEvidence::STOPS.key?(reason)

                fact = record_for(goal: goal)
                %i[missing_review invalid_review].include?(reason) ? fact.key?(:review_requirement) : fact.key?(:evidence_requirement)
              end

              def unreviewed?(goal)
                record_for(goal: goal).key?(:review_requirement) && @reviewed_goal_id != goal[:id]
              end

              def missing_review_stop(goal:, **)
                return unless goal[:stage] == 'verify' && unreviewed?(goal)

                :missing_review
              end

              def product_response(goal, data)
                item = record_for(goal: goal)[:deliverable_requirement]
                return data unless item

                product = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Deliverable
                if goal[:stage] == 'work'
                  pair = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Deliverable::PAIRS[item[:format]]
                  return data unless pair && data.is_a?(Hash) && pair.all? { |key| data.key?(key) }

                  rows = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitRequest.list(
                    minimum: product.minimum(format: item[:format]), limits: @goal_settings[:prompt]
                  )
                  return product.render(item: item, data: data, fields: { pair.first => rows, pair.last => rows })
                end

                return data unless goal[:stage] == 'verify' && data.is_a?(Hash) && data.key?(:deliverable_quotes)
                return data unless item[:criteria].any?

                prompt = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitRequest
                limits = @goal_settings[:prompt]
                return data unless prompt.valid_deliverable_quotes?(
                  artifact: goal[:draft], data: data, criteria: item[:criteria], limits: limits
                )

                data.except(:deliverable_quotes)
              end

              def process_response(goal, event, receipt)
                acknowledge(goal, receipt)
                goal[:attempts] += 1
                data = event[:result]
                stopped = event[:evidence_stop] || missing_review_stop(goal: goal)
                if evidence_stop?(goal, stopped)
                  goal[:evidence_stop] = stopped.to_s
                  goal[:failures] += 1
                  goal.delete(:independent_review)
                  return block(goal)
                end
                if goal[:stage] == 'verify' && (goal[:independent_review] || @review_goal == goal[:id])
                  return retry_or_block(goal, 'schema') unless valid_independent_review?(artifact: goal[:draft], data: data, limits: @goal_settings[:prompt])

                  data = data.except(:alternative_quotes)
                end
                data = product_response(goal, data)
                invalid = event[:error] ? 'schema' : invalid_reason(stage: goal[:stage], data: data, limits: @goal_settings[:prompt])
                return retry_or_block(goal, invalid) if invalid
                return retry_or_block(goal, 'substance') if goal[:stage] == 'work' && revise_content?(goal, data)

                goal[:failures] = 0
                goal.delete(:retry_reason)
                case goal[:stage]
                when 'plan' then planned(goal, data)
                when 'work' then drafted(goal, data, event[:attempt_id])
                when 'verify' then assessed(goal, data, receipt)
                end
              end

              def acknowledge(goal, receipt)
                @state[:sequence] += 1
                goal[:receipts] << receipt
                goal[:revision] += 1
                @changed = true
              end

              def retry_or_block(goal, reason)
                goal[:failures] += 1
                return block(goal) if goal[:failures] >= 2

                goal[:retry_reason] = reason
                :retry
              end

              def block(goal)
                goal[:stage] = 'closed'
                goal[:status] = 'blocked'
                goal.delete(:draft)
                goal.delete(:note)
                goal.delete(:retry_reason)
                :blocked
              end

              def planned(goal, data)
                goal[:plan] = data
                goal.delete(:note)
                goal[:stage] = 'work'
                :planned
              end

              def revise_content?(goal, data)
                return true if echo?(goal, data)
                return false if @review_goal == goal[:id]

                proof = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ChecklistEvidence
                correction = proof.draft_limit?(need: record_for(goal: goal), plan: goal.fetch(:plan), artifact: data)
                log.info '[executive] action=prepare_deliverable status=rejected reason=unsupported_details' if correction
                correction
              end

              def echo?(goal, data)
                need = record_for(goal: goal)
                body = canonical(data[:body])
                return true if body.scan(/[[:alnum:]]/).uniq.size < 8

                candidates = [need[:topic], need[:value], *goal[:plan].values_at(:objective, :benefit), goal[:plan][:steps].join(' ')]
                candidates.any? { |input| body == canonical(input) }
              end

              def drafted(goal, data, operation)
                goal[:history] << { id: operation, kind: 'attempt', order: @state[:sequence] }
                goal[:draft] = data
                goal[:stage] = 'verify'
                :drafted
              end

              def unsupported_details?(goal)
                return false unless goal[:draft]

                fact = record_for(goal: goal)
                return false unless Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ChecklistEvidence.applies?(need: fact, artifact: goal[:draft])
                return @confirmed_goal_id != goal[:id] if fact[:evidence_requirement]

                !Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ChecklistEvidence.supported?(need: fact, artifact: goal[:draft])
              end

              # Do not invalidate a legacy seal or trigger another job on read.
              # A required primary receipt is checked separately by the host.
              def withheld_details?(goal)
                goal[:seal] && !record_for(goal: goal)[:evidence_requirement] && unsupported_details?(goal)
              end

              def assessed(goal, data, receipt)
                unsupported = data[:passed] && unsupported_details?(goal)
                log.info '[executive] action=verify_deliverable status=rejected reason=unsupported_details' if unsupported
                valid = !unsupported && verified?(plan: goal[:plan], artifact: goal[:draft], verdict: data) && grounded?(goal, data)
                record_grade(goal, 'check', valid, receipt)
                if valid
                  goal[:status] = 'ready'
                  goal[:stage] = 'feedback'
                  goal[:review] = data
                  goal[:seal] = seal(goal)
                  return :ready
                end

                return block(goal) if goal[:replans].positive?

                goal[:note] = data[:passed] ? Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitRequest::CITATION_GUIDANCE : data[:reason]
                goal[:note] = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ChecklistEvidence.revision(artifact: goal[:draft]) if unsupported
                goal.delete(:draft)
                goal.delete(:plan)
                goal[:replans] += 1
                goal[:stage] = 'plan'
                :replan
              end

              def feedback(goal, event, receipt)
                outcome = event[:outcome].to_s
                return :invalid_event unless FEEDBACK.include?(outcome) && human?(event)
                return :stale_event if event[:revision] && goal[:revision] != event[:revision]

                return retry_work(goal) if outcome == 'retry'

                if %w[cancelled forgotten].include?(outcome)
                  remove(goal)
                  @changed = true
                  return outcome.to_sym
                end
                return :stale_event unless accepts_feedback?(goal, outcome)

                acknowledge(goal, receipt)
                record_grade(goal, 'benefit', outcome == 'helpful', receipt) unless outcome == 'resolved'
                goal[:stage] = 'closed'
                goal[:status] = outcome == 'unhelpful' ? 'abandoned' : 'completed'
                goal[:outcome] = outcome
                goal.delete(:note)
                goal.delete(:retry_reason)
                %i[draft review seal].each { |key| goal.delete(key) } if goal[:status] == 'abandoned' || !goal[:seal]
                outcome.to_sym
              end

              def accepts_feedback?(goal, outcome)
                return false if goal[:stage] == 'closed' || (goal[:status] != 'ready' && outcome != 'resolved')

                !%w[helpful unhelpful].include?(outcome) || !unsupported_details?(goal)
              end

              # The host still owns the spent budget. A fresh Self choice
              # must precede any further work and receives a new goal ID.
              def retry_work(goal)
                fact = record_for(goal: goal)
                replaceable = fact[:evidence_requirement] || fact[:review_requirement] || withheld_details?(goal)
                stale = goal[:status] == 'ready' && @stale_goal_id == goal[:id] && !held?(goal) && replaceable
                return :stale_event unless goal[:status] == 'blocked' || stale

                @state[:goals].delete(goal)
                @changed = true
                :retry
              end

              def human?(event)
                event.fetch(:source, 'human').to_s == 'human' &&
                  event.values_at(:internal, :replayed, :temporary, :quoted, :generated, :incognito).none?
              end

              def record_grade(goal, kind, success, receipt)
                attempt = goal[:history].reverse.find { |entry| entry[:kind] == 'attempt' }
                goal[:history] << { kind: kind, attempt_id: attempt.fetch(:id), id: receipt, order: @state[:sequence], success: success }
              end

              def describe(goal, outcomes)
                fact = record_for(goal: goal)
                plan = goal[:plan] || {}
                result = goal.slice(:id, :need_id, :approach, :status, :stage, :attempts, :revision, :replans, :evidence_ids, :outcome)
                result[:subject] = copy(goal[:subject]) if goal.key?(:subject)
                result.merge!(explain(goal, outcomes))
                result[:requires_evidence] = true if fact[:evidence_requirement]
                result[:requires_review] = true if fact[:review_requirement]
                result[:deliverable] = fact[:deliverable_requirement][:format] if fact[:deliverable_requirement]
                if goal[:evidence_stop]
                  result[:reason] = goal[:evidence_stop] unless held?(goal)
                  result[:why] = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::SourceEvidence::STOPS.fetch(goal[:evidence_stop].to_sym)
                end
                result.merge!(origin: goal.key?(:subject) ? 'system' : 'self', topic: fact[:topic], verified: !goal[:seal].nil?,
                              objective: plan[:objective] || "Prepare a private #{goal[:approach].tr('_', ' ')} for #{fact[:topic]}.",
                              benefit: plan[:benefit] || fact[:value])
                result.merge!(plan.slice(:steps, :criteria))
                if withheld_details?(goal)
                  result.merge!(verified: false, review_status: 'withheld', reason: 'unsupported_details')
                  result[:next_action] = 'retry' if goal[:status] == 'ready' && !held?(goal)
                  result[:why] = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ChecklistEvidence.revision(artifact: goal[:draft])
                elsif goal[:seal]
                  result[:artifact] = goal[:draft].merge(evidence_ids: goal[:evidence_ids])
                  result[:review_basis] = 'model_and_text_checks'
                end
                result
              end

              def result(reason, &)
                current = active
                events = history
                outcomes = events.to_h { |event| [event[:id], event] }
                values = { snapshot: @state, goals: @state[:goals].map { |goal| describe(goal, outcomes) }, history: events, needs: needs(&),
                           selected: current && describe(current, outcomes), next_step: current && next_step(current) }
                copy(values).merge(changed: @changed, reason: reason)
              end
            end
          end
        end
      end
    end
  end
end
