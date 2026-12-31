# frozen_string_literal: true

require 'digest/sha2'
require 'legion/json'
require 'legion/extensions/agentic/executive/volition/helpers/intention'
require 'legion/extensions/agentic/executive/goal_management/helpers/pursuit_request'
require 'legion/extensions/agentic/executive/goal_management/helpers/research_review'

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          module Helpers
            # Packages the local APIs for goal hierarchies and scoped work.
            module PursuitSnapshot
              include Legion::JSON::Helper
              include Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitRequest

              MAX_GOALS = 16
              MAX_FACTS = 128
              MAX_ATTEMPTS = 12
              MAX_HISTORY = 128
              HEX = /\A[0-9a-f]{64}\z/
              TOKEN = /\A[a-z][a-z0-9_.-]{0,63}\z/
              REFERENCE = /\A[a-zA-Z0-9][a-zA-Z0-9_.:-]{0,127}\z/
              KEYS = %i[id number need_id focus source evidence_ids approach status stage attempts revision failures replans receipts history
                        plan draft review note retry_reason seal outcome constraint_ids constraint_marks constraint_signature
                        basis redacted outcome_ids explicit_need independent_review research_turns evidence_stop].freeze
              GRADED_KEYS = %i[id number need_id focus source evidence_ids approach receipts history outcome explicit_need constraint_ids constraint_marks].freeze

              def valid?(snapshot:, **)
                return false unless @scope
                return false unless bind_identity_encoding(snapshot)
                return true if snapshot.nil?
                return false unless valid_context?(snapshot)

                valid_goals?(snapshot[:goals], snapshot[:sequence], snapshot[:retired]) && valid_grades?(snapshot)
              end

              # All pursuit identities (including seals and replay/retirement
              # hashes) retain the native encoding of their exact owner scope.
              # A formatter change cannot create a new owner or rewrite history.
              def bind_identity_encoding(snapshot)
                return false unless snapshot.nil? || snapshot.is_a?(Hash)

                compact = Digest::SHA256.hexdigest(json_generate(@owner.values))
                pretty = Digest::SHA256.hexdigest(json_pretty_generate(@owner.values))
                scope = snapshot ? snapshot[:scope] : compact
                return false unless [compact, pretty].include?(scope)

                @scope = scope.dup.freeze
                @pretty_identity = scope == pretty
                true
              end

              def valid_context?(snapshot)
                return false unless snapshot.is_a?(Hash) && snapshot.except(:graded).size == 6 && snapshot[:scope] == @scope && [1, 2].include?(snapshot[:version])
                return false unless token?(snapshot[:domain]) && integer?(snapshot[:sequence], 0, (1 << 63) - 1)

                @snapshot_version = snapshot[:version]
                ids?(snapshot[:retired], MAX_FACTS)
              end

              def valid_goals?(rows, sequence, retired)
                return false unless rows.is_a?(Array) && rows.size <= MAX_GOALS && rows.all? { |goal| valid_goal?(goal, sequence) }

                rows.count { |goal| goal[:status] == 'active' } <= 1 &&
                  %i[id need_id source].all? { |field| rows.uniq { |goal| goal[field] }.size == rows.size } &&
                  rows.none? { |goal| retired.include?(retirement_key(goal[:need_id])) }
              end

              def valid_grades?(snapshot)
                records = snapshot.fetch(:graded, [])
                return false unless records.is_a?(Array) && records.size <= MAX_GOALS
                return false unless records.all? { |row| valid_grade_group?(row, snapshot[:sequence]) && snapshot[:retired].include?(retirement_key(row[:need_id])) }

                all = records + snapshot[:goals]
                return false unless all.uniq { |row| row[:need_id] }.size == all.size

                receipts = all.flat_map { |row| row[:receipts] }
                return false unless receipts.uniq.size == receipts.size

                valid_outcomes?(all.flat_map { |row| row[:history] }, snapshot[:goals])
              end

              def valid_outcomes?(events, goals)
                return false unless ids?(events.map { |row| row[:id] }, MAX_HISTORY)
                return false unless events.uniq { |row| row[:order] }.size == events.size

                outcomes = events.reject { |row| row[:kind] == 'attempt' }.to_h { |row| [row[:id], row[:order]] }
                goals.all? do |goal|
                  refs = goal.fetch(:outcome_ids, [])
                  ids?(refs, MAX_HISTORY) && refs.all? { |id| outcomes.key?(id) && outcomes[id] < goal[:number] }
                end
              end

              def valid_grade_group?(row, sequence)
                return false unless row.is_a?(Hash) && (row.keys - (GRADED_KEYS + (@snapshot_version == 2 ? [:subject] : []))).empty? && valid_origin?(row, sequence)
                return false unless ids?(row[:receipts], MAX_ATTEMPTS + 1) && valid_history?(row, sequence)

                events = row[:history]
                return false if events.empty? || row[:receipts].size < events.size + events.count { |event| event[:kind] == 'attempt' }
                return false if row.key?(:outcome) && !%w[helpful unhelpful resolved].include?(row[:outcome])

                valid_basis?(row) && scoped_attempts?(row)
              end

              # A linked set of checks from a different goal is still invalid.
              # Reconstruct each work ID from this goal's acknowledged revisions.
              def scoped_attempts?(group)
                receipts = group[:receipts]
                previous = 1
                group[:history].each do |event|
                  position = if event[:kind] == 'attempt'
                               ((previous + 1)..receipts.length).find do |revision|
                                 attempt_id({ id: group[:id], stage: 'work', revision: revision }) == event[:id]
                               end
                             else
                               receipts.index(event[:id]) + 1
                             end
                  return false unless position && position > previous

                  previous = position
                end
                true
              end

              def digest(parts)
                encoded = @pretty_identity ? json_pretty_generate(parts) : json_generate(parts)
                Digest::SHA256.hexdigest(encoded)
              end

              def digest?(id)
                id.is_a?(String) && id.ascii_only? && HEX.match?(id)
              end

              def token?(name)
                name.is_a?(String) && name.ascii_only? && (TOKEN.match?(name) || HEX.match?(name))
              end

              def event_id?(id)
                id.is_a?(String) && id.ascii_only? && REFERENCE.match?(id)
              end

              def integer?(value, low, high)
                value.is_a?(Integer) && value.between?(low, high)
              end

              def ids?(items, limit)
                items.is_a?(Array) && items.size <= limit && items.uniq.size == items.size && items.all? { |id| digest?(id) }
              end

              def valid_owner?
                agent = @owner[:agent_id]
                text?(value: agent, minimum: 1, max_bytes: 512) && !%w[anonymous unknown default].include?(agent.strip.downcase) &&
                  digest?(@owner[:identity]) && digest?(@owner[:generation])
              end

              def owner_matches?(row)
                @owner.all? { |key, value| !row.key?(key) || row[key] == value }
              end

              def goal_id(need_id, number)
                digest([@scope, 'pursuit', need_id, number])
              end

              def retirement_key(need_id)
                digest([@scope, 'retired', need_id])
              end

              def attempt_id(goal)
                digest([@scope, goal[:id], goal[:stage], goal[:revision]])
              end

              def seal(goal)
                data = [@scope, goal[:id], goal[:source], goal[:approach], goal[:evidence_ids], goal[:plan].values_at(:objective, :benefit, :steps, :criteria),
                        goal[:draft].values_at(:title, :body), goal[:review].values_at(:passed, :quotes, :reason)]
                data.concat(goal.values_at(:constraint_ids, :constraint_marks)) if goal.fetch(:constraint_marks, []).any?
                digest(data)
              end

              def valid_goal?(goal, sequence)
                return false unless goal.is_a?(Hash) && (goal.keys - (KEYS + (@snapshot_version == 2 ? [:subject] : []))).empty?
                return false if goal.key?(:independent_review) && !(goal[:independent_review] == true && goal[:stage] == 'verify')
                return false unless valid_origin?(goal, sequence)

                valid_basis?(goal) && valid_counters?(goal) && valid_history?(goal, sequence) && valid_progress?(goal) &&
                  valid_schedule?(goal) && valid_research?(goal)
              end

              def valid_research?(goal)
                return true unless goal.key?(:research_turns)

                turns = goal[:research_turns]
                return false if goal[:redacted] || !turns.is_a?(Array) || turns.empty? || turns.size > MAX_HISTORY
                return false unless turns.all?(Hash) && ids?(turns.map { |row| row[:id] }, MAX_HISTORY)
                return false unless Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::ResearchReview.ordered?(turns: turns)

                turns.all? do |row|
                  next false unless integer?(row[:revision], 1, goal[:revision])
                  next false if row[:stage] == 'plan' && !digest?(row[:reference_revision])

                  row[:attempt_id] == attempt_id({ id: goal[:id], stage: row[:stage], revision: row[:revision] })
                end
              end

              def valid_origin?(goal, sequence)
                return false unless integer?(goal[:number], 1, sequence) && %i[need_id focus source].all? { |k| digest?(goal[k]) }
                return false unless goal[:id] == goal_id(goal[:need_id], goal[:number])

                if goal.key?(:subject)
                  return false unless valid_question_origin?(goal)
                elsif goal.key?(:explicit_need) && goal[:explicit_need] != true
                  return false
                end

                choices = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Pursuit::APPROACHES.values
                return false unless choices.any? { |options| options.include?(goal[:approach]) }

                ids?(goal[:evidence_ids], 64) && (goal.key?(:subject) || goal[:evidence_ids].any?)
              end

              def valid_question_origin?(goal)
                subject = goal[:subject]
                @snapshot_version == 2 && Legion::Extensions::Agentic::Executive::Volition::Helpers::Intention.valid_source?(source: subject) &&
                  !goal.key?(:explicit_need) && goal[:need_id] == digest([@scope, 'wonder', subject[:wonder_id]]) &&
                  goal[:focus] == digest(['wonder', subject[:wonder_id]]) && goal[:evidence_ids] == []
              end

              def valid_basis_reason?(goal)
                basis = goal.fetch(:basis, goal.key?(:subject) ? 'supported_question' : 'supported_need')
                Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitPreferences::REASONS.key?(basis) &&
                  (basis != 'supported_question' || goal.key?(:subject))
              end

              def valid_basis?(goal)
                return false unless valid_basis_reason?(goal)
                return false if goal.key?(:constraint_signature) && !digest?(goal[:constraint_signature])

                refs = goal.fetch(:constraint_ids, [])
                marks = goal.fetch(:constraint_marks, [])
                return false unless ids?(refs, Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitPreferences::LIMIT)
                return false unless ids?(marks, Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::PursuitPreferences::LIMIT)
                return false if refs.empty? != marks.empty? || refs.size > marks.size
                return true unless goal.key?(:redacted)

                goal[:redacted] == true && %w[helpful unhelpful].include?(goal[:outcome]) && goal[:stage] == 'closed' &&
                  refs.empty? && !goal[:plan] && no_draft?(goal)
              end

              def valid_counters?(goal)
                return false unless integer?(goal[:attempts], 0, MAX_ATTEMPTS) && integer?(goal[:replans], 0, 1) && integer?(goal[:failures], 0, 2)
                return false unless goal[:revision].is_a?(Integer)
                return false unless ids?(goal[:receipts], MAX_ATTEMPTS + 1) && goal[:revision] == goal[:receipts].size + 1

                goal[:receipts].size == goal[:attempts] + (goal[:outcome] ? 1 : 0)
              end

              # Each completed stage may have used at most one extra attempt.
              # The only legitimate reason for a second plan is a failed first check.
              def valid_schedule?(goal)
                work = goal[:history].count { |row| row[:kind] == 'attempt' }
                checks = goal[:history].select { |row| row[:kind] == 'check' }
                replan = checks.first&.dig(:success) == false ? 1 : 0
                return false unless goal[:replans] == replan

                plans = replan + (goal[:plan] || goal[:redacted] ? 1 : 0)
                return false unless work.between?(checks.size, plans)

                stages = plans + work + checks.size
                return false unless (goal[:attempts] - goal[:failures]).between?(stages, stages * 2)

                valid_disposition?(goal, checks, replan)
              end

              def valid_disposition?(goal, checks, replan)
                if goal.key?(:evidence_stop)
                  return false unless goal[:status] == 'blocked' && checks.size == replan && goal[:failures].positive?

                  return Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::SourceEvidence::STOPS.keys.map(&:to_s).include?(goal[:evidence_stop])
                end

                if checks.size > replan
                  return false unless goal[:failures].zero?

                  checks.last[:success] ? (goal.key?(:seal) || goal[:redacted] || goal[:outcome] == 'unhelpful') : goal[:status] == 'blocked'
                else
                  !goal[:seal] && (goal[:status] == 'blocked') == (goal[:failures] == 2)
                end
              end

              def valid_progress?(goal)
                return false if goal[:plan] && !valid_result?(stage: 'plan', data: goal[:plan])
                return false if goal[:draft] && !valid_result?(stage: 'work', data: goal[:draft])
                return false unless valid_notes?(goal)

                return valid_pending?(goal) if goal[:status] == 'active'
                return goal[:stage] == 'feedback' && !goal[:outcome] && valid_review?(goal) if goal[:status] == 'ready'

                goal[:stage] == 'closed' && valid_closed?(goal)
              end

              def valid_notes?(goal)
                return false if goal[:note] && (goal[:stage] != 'plan' || !model_text?(value: goal[:note], minimum: 8, maximum: 320))
                return true unless goal.key?(:retry_reason)

                goal[:status] == 'active' && goal[:failures] == 1 && valid_retry?(stage: goal[:stage], reason: goal[:retry_reason])
              end

              def valid_closed?(goal)
                case goal[:status]
                when 'blocked' then !goal[:outcome] && no_draft?(goal)
                when 'abandoned' then goal[:outcome] == 'unhelpful' && no_draft?(goal)
                when 'completed'
                  %w[resolved helpful].include?(goal[:outcome]) &&
                    (goal[:redacted] || valid_review?(goal) || (goal[:outcome] == 'resolved' && no_draft?(goal)))
                else false
                end
              end

              def valid_pending?(goal)
                return false if goal[:seal] || goal[:review] || goal[:outcome] || goal[:attempts] >= MAX_ATTEMPTS || goal[:failures] > 1

                case goal[:stage]
                when 'plan' then !goal[:plan] && !goal[:draft]
                when 'work' then goal[:plan] && !goal[:draft]
                when 'verify' then goal[:plan] && goal[:draft] && goal[:history].last&.dig(:kind) == 'attempt'
                else false
                end
              end

              def valid_review?(goal)
                verified?(plan: goal[:plan], artifact: goal[:draft], verdict: goal[:review]) && goal[:seal] == seal(goal)
              end

              def no_draft?(goal)
                !goal[:seal] && !goal[:draft] && !goal[:review]
              end

              def valid_history?(goal, sequence)
                entries = goal[:history]
                return false unless entries.is_a?(Array) && entries.size <= 5 && entries.all?(Hash)
                return false unless ids?(entries.map { |item| item[:id] }, 5)
                return false unless ordered?(entries, goal[:number], sequence)

                valid_attempts?(entries, goal) && valid_benefit?(entries, goal)
              end

              def ordered?(entries, previous, sequence)
                entries.all? do |row|
                  next false unless integer?(row[:order], previous + 1, sequence)

                  previous = row[:order]
                end
              end

              def valid_attempts?(entries, goal)
                attempt = nil
                checked = nil
                entries.each do |row|
                  case row[:kind]
                  when 'attempt'
                    return false unless row.size == 3 && (attempt.nil? || checked == false)

                    attempt = row[:id]
                    checked = nil
                  when 'check', 'benefit'
                    return false unless valid_grade?(row, attempt, goal)
                    return false unless row[:kind] == 'check' ? checked.nil? : checked == true

                    checked = row[:success] if row[:kind] == 'check'
                  else return false
                  end
                end
                !goal[:seal] || checked == true
              end

              def valid_benefit?(entries, goal)
                annotations = entries.select { |row| row[:kind] == 'benefit' }
                return annotations.empty? unless %w[helpful unhelpful].include?(goal[:outcome])

                annotations.one? && entries.last == annotations.first && entries.last[:success] == (goal[:outcome] == 'helpful')
              end

              def valid_grade?(row, attempt, goal)
                row.size == 5 && attempt && row[:attempt_id] == attempt && goal[:receipts].include?(row[:id]) &&
                  [true, false].include?(row[:success])
              end
            end
          end
        end
      end
    end
  end
end
