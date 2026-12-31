# frozen_string_literal: true

require 'digest/sha2'
require 'legion/json'
require 'legion/logging'
require 'legion/extensions/agentic/executive/goal_management/helpers/goal_validation'
require 'legion/extensions/agentic/executive/goal_management/helpers/constants'
require 'legion/extensions/agentic/executive/goal_management/helpers/goal'

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          # Only persisted state errors are recoverable by the host. Invalid
          # caller arguments must still surface as programming errors.
          class InvalidSnapshot < ArgumentError; end

          module Helpers
            # One private agenda. Only independent observations affect decisions.
            class Deliberation
              include Legion::JSON::Helper
              include Legion::Logging::Helper

              SCHEMA_VERSION = 1
              MAX_OPEN = 16
              MAX_CLOSED = 16
              MAX_EVIDENCE = 8
              MAX_RECENT = 256
              MAX_WITHDRAWALS = 128
              MAX_VETOES = 256
              LABEL = /\A[a-z][a-z0-9_.-]{0,63}\z/
              REFERENCE = /\A[a-zA-Z0-9][a-zA-Z0-9_.:-]{0,127}\z/
              SOURCES = {
                'human'    => %w[accepted preference question friction rejected disconfirmed abandoned resolved revoked].freeze,
                'verified' => %w[failure success skill_gap friction disconfirmed].freeze
              }.freeze
              TERMINAL = %w[completed abandoned].freeze
              CLOSURES = %w[resolved rejected disconfirmed abandoned success revoked].freeze
              WITHDRAWALS = %w[abandoned revoked].freeze
              DISPOSITIONS = %w[resolved rejected disconfirmed abandoned success revoked superseded vetoed].freeze
              SIGNAL_FIELDS = %i[id source kind domain focus method goal_id at revision veto scope temporary origin replayed
                                 internal quoted generated forwarded document incognito agent_id identity generation].freeze
              GOAL_FIELDS = %i[id kind domain focus method status evidence_ids support revision explicit explicit_at at reason closed_by].freeze
              KINDS = %w[prevention skill_gap inquiry preparation].freeze

              def initialize(agent_id:, identity:, generation:, snapshot:, **)
                @owner = { agent_id: owner_id(agent_id), identity: owner_id(identity), generation: generation.nil? ? nil : owner_id(generation) }.compact

                @scope = digest(@owner.values)
                @goals = []
                @recent = []
                @withdrawals = []
                @vetoes = {}
                restore(snapshot) unless snapshot.nil? || snapshot == {}
              end

              def inspect(**)
                "#<#{self.class.name}>"
              end

              def review(signals:, domain: nil, **ranking)
                raise ArgumentError, 'expected a bounded batch of facts' unless signals.is_a?(Array) && signals.size <= MAX_RECENT
                raise ArgumentError, 'a ranking describes a single choice' if ranking.key?(:preferred_focus) && signals.size != 1

                @goal_settings = Legion::Extensions::Agentic::Executive.settings[:goal_management]
                Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::GoalValidation.validate!(values: @goal_settings)
                changed = false
                signals.each do |raw|
                  signal = evidence(raw)
                  next unless signal && !seen?(signal[:id])

                  # Even an unmatched disposition must never attach to a later goal
                  # when a caller replays a batch after restart.
                  @recent << signal[:id]
                  @recent.shift if @recent.size > MAX_RECENT
                  apply(signal, ranking)
                  changed = true
                end
                changed = true if refresh_priorities!
                goals = visible_goals
                active = goals.select { |goal| goal[:status] == 'active' && (!domain || domain.to_s == goal[:domain]) }
                log.debug { "[executive] action=deliberate signals=#{signals.size} active=#{active.size} changed=#{changed}" } if signals.any? || changed
                snapshot = { version: SCHEMA_VERSION, scope: @scope, goals: @goals, recent_ids: @recent, withdrawals: @withdrawals, vetoes: @vetoes.values }
                { snapshot: snapshot, goals: goals, selected: preferred_goal(active), vetoes: active_vetoes, changed: changed }
              end

              private

              # Apply any pending human decisions against their saved revisions
              # before a policy change can move a goal between active and blocked.
              def refresh_priorities!
                domains = @goals.map { |goal| goal[:domain] }.uniq
                changed = false
                domains.each { |domain| changed = true if choose(domain) }
                changed
              end

              def owner_id(value)
                raise ArgumentError, 'missing goal owner' unless value.is_a?(String) || value.is_a?(Symbol) || value.is_a?(Integer)

                text = value.to_s
                raise ArgumentError, 'invalid goal owner' unless text.valid_encoding? && text.bytesize <= 512 && !text.strip.empty?
                raise ArgumentError, 'unattributed goal owner' if %w[unknown anonymous default].include?(text.strip.downcase)

                text.dup.freeze
              end

              def digest(parts)
                Digest::SHA256.hexdigest(json_generate(parts)).freeze
              end

              # Historical JSON adapters emitted either compact or pretty JSON.
              # Admit only these exact encodings of the current tuple, never a
              # scope supplied by another owner or an arbitrary serializer.
              def digest_encodings(parts)
                [digest(parts), Digest::SHA256.hexdigest(json_pretty_generate(parts)).freeze].uniq
              end

              # Legacy callers can supply string keys. Keep only declared fields
              # without interning user text or accepting conflicting key forms.
              def fields(raw:, keys:, **)
                return unless raw.is_a?(Hash) && raw.keys.map(&:to_s).uniq.length == raw.size

                keys.each_with_object({}) do |key, row|
                  next unless raw.key?(key) || raw.key?(key.to_s)

                  row[key] = raw.fetch(key) { raw.fetch(key.to_s) }
                end
              end

              def restore(snapshot)
                data = fields(raw: snapshot, keys: %i[version scope recent_ids goals withdrawals vetoes])
                raise Legion::Extensions::Agentic::Executive::GoalManagement::InvalidSnapshot, 'invalid goal snapshot' unless data

                unless data[:version] == SCHEMA_VERSION && digest_encodings(@owner.values).include?(data[:scope])
                  raise Legion::Extensions::Agentic::Executive::GoalManagement::InvalidSnapshot, 'wrong goal snapshot version or owner'
                end

                @scope = data[:scope].dup.freeze

                recent = data[:recent_ids]
                rows = data[:goals]
                unless references?(recent, MAX_RECENT) && rows.is_a?(Array) && rows.size <= MAX_OPEN + MAX_CLOSED
                  raise Legion::Extensions::Agentic::Executive::GoalManagement::InvalidSnapshot, 'invalid goal snapshot shape'
                end

                stops = data[:withdrawals]
                unless references?(stops, MAX_WITHDRAWALS) && stops.all? { |item| /\A[0-9a-f]{64}\z/.match?(item) }
                  raise Legion::Extensions::Agentic::Executive::GoalManagement::InvalidSnapshot, 'invalid withdrawals'
                end

                @withdrawals = stops.map { |token| token.dup.freeze }
                @recent = recent.map { |id| id.dup.freeze }
                restore_vetoes(data.fetch(:vetoes, []))
                @goals = rows.map { |row| restore_goal(row) }
                validate_agenda!
              end

              def restore_vetoes(rows)
                unless rows.is_a?(Array) && rows.size <= MAX_VETOES
                  raise Legion::Extensions::Agentic::Executive::GoalManagement::InvalidSnapshot, 'invalid veto list'
                end

                rows.each do |raw|
                  entry = fields(raw: raw, keys: %i[domain focus id lifted_by at])&.compact
                  raise Legion::Extensions::Agentic::Executive::GoalManagement::InvalidSnapshot, 'invalid veto evidence' unless entry && valid_veto?(entry)

                  entry.transform_values! { |value| value.is_a?(String) ? value.dup.freeze : value }
                  @vetoes[entry.values_at(:domain, :focus)] = entry
                end
              end

              def valid_veto?(entry)
                key = entry.values_at(:domain, :focus)
                ids = [entry[:id]]
                ids << entry[:lifted_by] if entry.key?(:lifted_by)
                key.all? { |name| label?(name) } && valid_time?(entry[:at]) && references?(ids, 2) && !@vetoes.key?(key)
              end

              def active_vetoes
                @vetoes.values.filter_map { |entry| entry.slice(:domain, :focus) unless entry[:lifted_by] }
              end

              def validate_agenda!
                if @goals.any? { |g| !closed?(g) && vetoed?(g) }
                  raise Legion::Extensions::Agentic::Executive::GoalManagement::InvalidSnapshot, 'vetoed goal in open agenda'
                end

                active_domains = @goals.select { |g| g[:status] == 'active' }.map { |g| g[:domain] }
                closed = @goals.count { |g| closed?(g) }
                if closed > MAX_CLOSED || @goals.size - closed > MAX_OPEN
                  raise Legion::Extensions::Agentic::Executive::GoalManagement::InvalidSnapshot, 'invalid goal count'
                end
                return if active_domains.uniq == active_domains && @goals.uniq { |g| g[:id] }.size == @goals.size

                raise Legion::Extensions::Agentic::Executive::GoalManagement::InvalidSnapshot, 'conflicting goal snapshot'
              end

              def references?(values, limit)
                values.is_a?(Array) && values.length <= limit && values.uniq == values &&
                  values.all? { |item| item.is_a?(String) && item.ascii_only? && REFERENCE.match?(item) }
              end

              def restore_goal(raw)
                goal = fields(raw: raw, keys: GOAL_FIELDS)&.compact
                raise Legion::Extensions::Agentic::Executive::GoalManagement::InvalidSnapshot, 'invalid goal evidence' unless goal && valid_record?(goal)

                goal.transform_values! { |value| value.is_a?(String) ? value.dup.freeze : value }
                goal[:evidence_ids] = goal[:evidence_ids].map { |id| id.dup.freeze }
                goal
              end

              def valid_record?(goal)
                return false unless KINDS.include?(goal[:kind]) && label?(goal[:domain]) && label?(goal[:focus])
                return false unless references?(goal[:evidence_ids], MAX_EVIDENCE) && !goal[:evidence_ids].empty?
                return false unless goal[:revision].is_a?(Integer) && goal[:revision].positive?
                return false unless [true, false].include?(goal[:explicit]) && valid_time?(goal[:at])
                return false if goal[:explicit] && goal[:kind] != 'preparation'
                return false unless goal[:kind] == 'skill_gap' ? label?(goal[:method]) : goal[:method].nil?
                return false unless valid_status?(goal)

                goal_ids(goal).include?(goal[:id])
              end

              def valid_status?(goal)
                return false unless valid_time?(goal[:explicit_at])
                if goal.key?(:support) && !(goal[:kind] == 'preparation' && goal[:support].is_a?(Integer) && goal[:support].between?(0, goal[:evidence_ids].size))
                  return false
                end
                return DISPOSITIONS.include?(goal[:reason]) && references?([goal[:closed_by]], 1) if TERMINAL.include?(goal[:status])

                return false if goal[:reason] || goal[:closed_by]

                # Version 1 requires two independent observations. A deployment
                # can require more for activation without invalidating old rows.
                %w[proposed blocked].include?(goal[:status]) || (goal[:status] == 'active' && (goal[:explicit] || support_count(goal) >= 2))
              end

              def label?(value)
                value.is_a?(String) && value.ascii_only? && LABEL.match?(value)
              end

              def valid_time?(at)
                at.nil? || ((at.is_a?(Integer) || at.is_a?(Float)) && at.finite? && at >= 0)
              end

              def evidence(raw)
                row = fields(raw: raw, keys: SIGNAL_FIELDS)
                return unless row && trusted?(row)

                row[:at] = row[:at].to_f if row[:at].is_a?(Time)
                return unless valid_time?(row[:at])

                signal = typed_values(row)
                return unless signal
                return unless references?([signal[:id]], 1)
                return unless signal.slice(:domain, :focus, :method).values.all? { |token| label?(token) }
                return if !row[:revision].nil? && (!row[:revision].is_a?(Integer) || !row[:revision].positive?)
                return unless valid_instruction?(signal, row)

                signal.merge(at: row[:at], revision: row[:revision], veto: row[:veto]).compact
              end

              def valid_instruction?(signal, row)
                return false unless [nil, true, false].include?(row[:veto])
                return true unless row[:veto] || signal[:kind] == 'preference'
                return false if row[:temporary] || !%w[standing project].include?(row.fetch(:scope, 'standing').to_s)
                return false unless signal[:domain] && signal[:focus] && signal[:source] == 'human'

                !row[:veto] || signal[:kind] == 'rejected'
              end

              def typed_values(row)
                %i[id source kind domain focus method goal_id].each_with_object({}) do |key, signal|
                  value = row[key]
                  next if value.nil?
                  break unless value.is_a?(String) || value.is_a?(Symbol) || (key == :id && value.is_a?(Integer))

                  signal[key] = value.to_s.dup.freeze
                end
              end

              def trusted?(row)
                return false if row[:origin].to_s == 'self'
                return false if row.values_at(:replayed, :internal, :quoted, :generated, :forwarded, :document, :incognito).any?
                return false unless SOURCES.fetch(row[:source].to_s, []).include?(row[:kind].to_s)

                %i[agent_id identity generation].all? { |k| !row.key?(k) || row[k]&.to_s == @owner[k] }
              end

              def seen?(id)
                @recent.include?(id) || @goals.any? { |goal| goal[:evidence_ids].include?(id) || goal[:closed_by] == id } ||
                  @vetoes.values.any? { |veto| veto[:id] == id || veto[:lifted_by] == id }
              end

              def apply(signal, ranking)
                domain = if signal[:veto]
                           veto_focus(signal)
                         elsif CLOSURES.include?(signal[:kind])
                           close_matching(signal)
                         else
                           support(signal)
                         end
                return unless domain

                rank_choices(domain, ranking) if !signal[:veto] && %w[accepted rejected].include?(signal[:kind])
                choose(domain)
                trim_closed
              end

              def concern(signal)
                kind = case signal[:kind]
                       when 'accepted', 'preference' then 'preparation'
                       when 'question' then 'inquiry'
                       when 'friction' then 'prevention'
                       when 'failure' then signal[:method] ? 'skill_gap' : 'prevention'
                       when 'skill_gap' then 'skill_gap'
                       end
                return unless signal[:domain] && signal[:focus] && kind

                key = { kind: kind, domain: signal[:domain], focus: signal[:focus] }
                return key unless kind == 'skill_gap'

                key.merge(method: signal[:method]) if signal[:method]
              end

              def goal_id(record)
                goal_ids(record).first
              end

              def goal_ids(record)
                digest_encodings([@scope, record[:kind], record[:domain], record[:focus], record[:method], record[:evidence_ids].first])
              end

              def withdrawal_key(goal)
                withdrawal_keys(goal).first
              end

              def withdrawal_keys(goal)
                digest_encodings([@scope, goal[:kind], goal[:domain], goal[:focus], goal[:method]])
              end

              def stale?(record, signal)
                return true if signal[:revision] && signal[:revision] != record[:revision]

                record[:at] && signal[:at] && signal[:at] < record[:at]
              end

              # A person's instruction to stop applies across all methods and kinds
              # of pursuit, even before a goal exists. Never trim an active stop.
              def veto_focus(signal)
                key = signal.values_at(:domain, :focus)
                previous = @vetoes[key]
                return if previous && stale?(previous, signal)

                targets = @goals.select { |goal| !closed?(goal) && goal.values_at(:domain, :focus) == key }
                return if signal[:goal_id] && targets.none? { |goal| goal[:id] == signal[:goal_id] && !stale?(goal, signal) }
                return if signal[:at] && targets.any? { |goal| goal[:explicit_at] && goal[:explicit_at] > signal[:at] }

                reserve_veto_slot unless previous
                @vetoes[key] = signal.slice(:domain, :focus, :id, :at)
                targets.each { |goal| close(goal, signal, 'vetoed') }
                signal[:domain]
              end

              def reserve_veto_slot
                return if @vetoes.size < MAX_VETOES

                expired = @vetoes.find { |_, entry| entry[:lifted_by] }
                raise RangeError, 'active focus veto limit reached' unless expired

                @vetoes.delete(expired.first)
              end

              def vetoed?(record)
                entry = @vetoes[record.values_at(:domain, :focus)]
                entry && !entry[:lifted_by]
              end

              def supersedes_veto?(entry, signal)
                return true unless entry
                return false if entry[:at] && signal[:at] && signal[:at] <= entry[:at]
                return true if entry[:lifted_by]

                signal[:kind] == 'preference' && (entry[:at].nil? || !signal[:at].nil?)
              end

              def support(signal)
                key = concern(signal)
                return unless key

                veto = @vetoes[signal.values_at(:domain, :focus)]
                return unless supersedes_veto?(veto, signal)

                record = @goals.reverse.find { |goal| goal.slice(*key.keys) == key }
                return unless may_support?(record, key, signal)

                preferred = signal[:kind] == 'preference'
                return if key[:kind] == 'preparation' && !reconcile_choice(key, signal, preferred)

                record = new_record(key, signal) if !record || closed?(record)
                return unless record

                record_preference!(record, veto, signal) if preferred
                record[:evidence_ids] << signal[:id]
                # The first observation is the goal's stable anchor across compaction.
                record[:evidence_ids].delete_at(1) if record[:evidence_ids].size > MAX_EVIDENCE
                revise(record, signal)
                record[:domain]
              end

              def record_preference!(record, veto, signal)
                record[:explicit] = true
                record[:explicit_at] = signal[:at] if signal[:at]
                return unless veto

                veto[:lifted_by] = signal[:id]
                veto[:at] = signal[:at] if signal[:at]
              end

              def may_support?(record, key, signal)
                return false if signal[:goal_id] && (!record || record[:id] != signal[:goal_id] || closed?(record))
                return false if record && stale?(record, signal)
                return true if signal[:kind] == 'preference' || (record && !closed?(record))

                # A durable veto survives compaction. At capacity, wait for explicit
                # direction instead of silently dropping the oldest withdrawal.
                @withdrawals.size < MAX_WITHDRAWALS && !@withdrawals.intersect?(withdrawal_keys(key))
              end

              def reconcile_choice(key, signal, preferred)
                others = @goals.select do |goal|
                  !closed?(goal) && goal[:domain] == key[:domain] && goal[:kind] == key[:kind] && goal[:focus] != key[:focus]
                end
                return false if !preferred && others.any? { |goal| goal[:explicit] }
                return true unless preferred
                return false if others.any? { |goal| stale?(goal, signal) }

                others.each { |goal| close(goal, signal, 'superseded') }
                true
              end

              def new_record(key, signal)
                open = @goals.reject { |goal| closed?(goal) }
                # A narrower limit pauses new inferred goals. Never discard a
                # standing preference after it superseded a previous one.
                return if signal[:kind] != 'preference' && @goal_settings[:max_open] < MAX_OPEN && open.size >= @goal_settings[:max_open]

                if open.size >= MAX_OPEN
                  candidate = open.find { |goal| goal[:status] == 'proposed' }
                  return unless candidate

                  @goals.delete(candidate)
                end

                goal = key.merge(status: 'proposed', revision: 0, evidence_ids: [], explicit: false)
                goal[:id] = goal_id(goal.merge(evidence_ids: [signal[:id]]))
                @goals << goal
                goal
              end

              def revise(record, signal)
                record[:revision] += 1
                record[:at] = signal[:at] if signal[:at]
              end

              def closed?(record)
                TERMINAL.include?(record[:status])
              end

              def close_matching(signal)
                target = signal.slice(:goal_id, :domain, :focus, :method).transform_keys(goal_id: :id)
                return unless target[:id] || target[:domain]

                candidates = @goals.select { |goal| !closed?(goal) && goal.slice(*target.keys) == target }
                return if signal[:kind] == 'success' && !signal[:method]

                candidates.select! { |goal| closable?(goal, signal) }
                return if candidates.empty? || (candidates.size > 1 && signal[:kind] != 'revoked')
                return if candidates.any? { |goal| stale?(goal, signal) }

                candidates.each { |goal| close(goal, signal, signal[:kind]) }
                candidates.first[:domain]
              end

              def closable?(goal, signal)
                return goal[:kind] == 'skill_gap' if signal[:kind] == 'success'
                return goal[:kind] == 'preparation' if signal[:kind] == 'revoked'
                return goal[:kind] == 'preparation' && !goal[:explicit] if signal[:kind] == 'rejected'

                signal[:source] != 'verified' || goal[:kind] != 'preparation'
              end

              def close(goal, signal, reason)
                completed = %w[success resolved].include?(reason) && goal[:status] != 'proposed'
                transition(goal, completed ? :complete! : :abandon!)
                goal[:reason] = reason
                goal[:closed_by] = signal[:id]
                revise(goal, signal)
                if WITHDRAWALS.include?(reason) && @withdrawals.size < MAX_WITHDRAWALS
                  key = withdrawal_key(goal)
                  @withdrawals << key unless @withdrawals.include?(key)
                end
                @goals.delete(goal)
                @goals << goal
              end

              # Share the existing lifecycle without creating an engine or touching its cache.
              def transition(record, operation)
                goal = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Goal.from_h(hash: record)
                raise ArgumentError, 'invalid goal transition' unless goal.public_send(operation)

                record[:status] = goal.status.to_s
              end

              def qualified?(goal)
                goal[:explicit] || support_count(goal) >= @goal_settings[:min_support]
              end

              def support_count(goal)
                goal.fetch(:support, goal[:evidence_ids].length)
              end

              # The learning extension can narrow the eligible set. It cannot
              # supply evidence itself. Standalone callers use the latest votes.
              def rank_choices(domain, ranking)
                choices = @goals.select do |goal|
                  goal[:domain] == domain && goal[:kind] == 'preparation' && !goal[:explicit] && !closed?(goal)
                end
                recent = @recent.intersection(choices.flat_map { |goal| goal[:evidence_ids] }).last(MAX_EVIDENCE)
                choices.each do |goal|
                  ids = goal[:evidence_ids]
                  goal[:support] = if ranking.key?(:preferred_focus)
                                     ranking[:preferred_focus].to_s == goal[:focus] ? ids.size : 0
                                   else
                                     recent.intersection(ids).size
                                   end
                end
              end

              def priority(goal)
                return @goal_settings[:explicit_priority] if goal[:explicit]

                base = @goal_settings[:base_priority].fetch(goal[:kind].to_sym)
                votes = [support_count(goal), @goal_settings[:max_evidence]].min
                (base + ((votes - 1) * @goal_settings[:support_boost])).round(2).clamp(0, 1)
              end

              def preferred_goal(candidates)
                candidates = candidates.select { |goal| goal[:explicit] } if candidates.any? { |goal| goal[:explicit] }
                best = candidates.max_by { |goal| priority(goal) }
                best if candidates.one? { |goal| priority(goal) == priority(best) }
              end

              def choose(domain)
                candidates = @goals.select { |goal| !closed?(goal) && goal[:domain] == domain }
                current = candidates.find { |goal| goal[:status] == 'active' }
                winner = preferred_goal(candidates.select { |goal| qualified?(goal) })
                return false if current.equal?(winner)

                if current
                  transition(current, :block!)
                  current[:revision] += 1
                end
                return true unless winner

                transition(winner, :activate!)
                winner[:revision] += 1
                true
              end

              def trim_closed
                closed = @goals.select { |goal| closed?(goal) }
                closed.first(closed.size - MAX_CLOSED).each { |goal| @goals.delete(goal) } if closed.size > MAX_CLOSED
              end

              # Limit the projection, never the replay and withdrawal history.
              def visible_goals
                closed = @goals.select { |record| closed?(record) }.last(@goal_settings[:max_closed])
                @goals.filter_map do |record|
                  next if closed?(record) && !closed.include?(record)

                  goal = describe(record)
                  ids = goal[:evidence_ids]
                  limit = @goal_settings[:max_evidence]
                  goal[:evidence_ids] = [ids.first, *ids.last(limit - 1)] if ids.size > limit
                  goal[:support] = [goal[:support], limit].min if goal.key?(:support)
                  goal
                end
              end

              def describe(record)
                domain = record[:domain].tr('_', ' ')
                focus = record[:focus].tr('_', ' ')
                method = record[:method]&.tr('_', ' ')
                content, benefit, action = case record[:kind]
                                           when 'preparation'
                                             ["Have #{focus} evidence ready for the next #{domain}.", 'Avoid repeated requests for evidence.', 'prepare_evidence']
                                           when 'prevention'
                                             ["Isolate the recurring #{focus} problem in #{domain}.", 'Prevent another round of rework.', 'isolate_cause']
                                           when 'inquiry'
                                             ["Resolve the open #{focus} question in #{domain}.", 'Reduce uncertainty before the next decision.',
                                              'investigate_question']
                                           when 'skill_gap'
                                             ["Verify #{method} on a #{focus} example in #{domain}.", 'Avoid relying on an unverified method.', 'practice_method']
                                           end
                record.merge(origin: 'self', priority: priority(record), content: content, benefit: benefit, next_action: action,
                             evidence_ids: record[:evidence_ids].dup)
              end
            end
          end
        end
      end
    end
  end
end
