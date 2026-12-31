# frozen_string_literal: true

require 'legion/logging'
require 'legion/extensions/agentic/executive/goal_management/helpers/constants'
require 'legion/extensions/agentic/executive/goal_management/helpers/goal'
require 'legion/extensions/agentic/executive/goal_management/helpers/goal_persistence'

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          # Creates state for goal hierarchies and scoped work when a receiving client or runner first needs it.
          module Helpers
            # Constructs receiver-owned faculty state lazily and preserves client injection.
            def engine
              @engine ||= Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::GoalEngine.new
            end

            # Stores a goal hierarchy and applies task outcomes to accepted goals.
            class GoalEngine
              include Legion::Logging::Helper

              attr_reader :goals, :root_goal_ids

              def initialize(**)
                @goals         = {}
                @root_goal_ids = []
                @mutex         = Mutex.new
                @dispatching   = {}
                @persistence   = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::GoalPersistence.new
                rehydrate_from_cache
              end

              def add_goal(content:, parent_id: nil, domain: :general,
                           priority: Legion::Extensions::Agentic::Executive.settings[:goal_management][:default_priority], deadline: nil, **)
                limits = Legion::Extensions::Agentic::Executive.settings[:goal_management]
                if @goals.size >= limits[:max_goals]
                  log.debug { '[goal_management] action=add_goal status=refused reason=goal_limit' }
                  return { success: false, error: 'goal limit reached' }
                end

                if parent_id
                  parent = @goals[parent_id]
                  unless parent
                    log.warn '[goal_management] action=add_goal status=rejected reason=missing_parent'
                    return { success: false, error: "parent goal #{parent_id} not found" }
                  end
                  if depth_of(parent_id) >= limits[:max_depth]
                    log.debug { '[goal_management] action=add_goal status=refused reason=depth_limit' }
                    return { success: false, error: 'max tree depth exceeded' }
                  end
                end

                goal = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Goal.new(content: content, parent_id: parent_id, domain: domain,
                                                                                                 priority: priority, deadline: deadline)
                admitted = @mutex.synchronize do
                  next false if @goals.size >= limits[:max_goals]

                  @goals[goal.id] = goal
                  if parent_id
                    @goals[parent_id].add_sub_goal(goal.id)
                  else
                    @root_goal_ids << goal.id
                  end
                  true
                end
                unless admitted
                  log.debug { '[goal_management] action=add_goal status=refused reason=goal_limit' }
                  return { success: false, error: 'goal limit reached' }
                end

                persist_goal(goal)
                log.info "[goal_management] action=add_goal goal_id=#{goal.id} count=#{@goals.size}"
                { success: true, goal: goal.to_h }
              end

              def decompose(goal_id:, sub_goals:, **)
                parent = @goals[goal_id]
                unless parent
                  log.warn '[goal_management] action=decompose status=rejected reason=missing_parent'
                  return { success: false, error: "goal #{goal_id} not found" }
                end

                created = sub_goals.map do |sg|
                  content  = sg.fetch(:content, sg.fetch('content', ''))
                  domain   = sg.fetch(:domain, sg.fetch('domain', parent.domain))
                  priority = sg.fetch(:priority, sg.fetch('priority', parent.priority))
                  deadline = sg.fetch(:deadline, sg.fetch('deadline', nil))

                  add_goal(content: content, parent_id: goal_id, domain: domain,
                           priority: priority, deadline: deadline)
                end

                failures = created.reject { |r| r[:success] }
                log.debug { "[goal_management] action=decompose created=#{created.size - failures.size} failed=#{failures.size}" }
                { success: true, parent_id: goal_id, created: created, failures: failures.size }
              end

              def activate_goal(goal_id:, **)
                goal = @goals[goal_id]
                return { success: false, error: "goal #{goal_id} not found" } unless goal

                activated = @mutex.synchronize { goal.activate! }
                persist_goal(goal) if activated
                log.info "[goal_management] action=activate goal_id=#{goal.id} status=#{goal.status}" if activated
                log.debug { "[goal_management] action=activate success=#{activated}" }
                { success: activated, goal_id: goal_id, status: goal.status }
              end

              def complete_goal(goal_id:, **)
                goal = @goals[goal_id]
                return { success: false, error: "goal #{goal_id} not found" } unless goal

                completed = @mutex.synchronize { goal.complete! }
                persist_goal(goal) if completed
                log.info "[goal_management] action=complete goal_id=#{goal.id} status=#{goal.status}" if completed
                log.debug { "[goal_management] action=complete success=#{completed}" }
                { success: completed, goal_id: goal_id, status: goal.status }
              end

              def abandon_goal(goal_id:, **)
                goal = @goals[goal_id]
                return { success: false, error: "goal #{goal_id} not found" } unless goal

                abandoned = @mutex.synchronize { goal.abandon! }
                persist_goal(goal) if abandoned
                log.info "[goal_management] action=abandon goal_id=#{goal.id} status=#{goal.status}" if abandoned
                log.debug { "[goal_management] action=abandon success=#{abandoned}" }
                { success: abandoned, goal_id: goal_id, status: goal.status }
              end

              def block_goal(goal_id:, **)
                goal = @goals[goal_id]
                return { success: false, error: "goal #{goal_id} not found" } unless goal

                blocked = @mutex.synchronize { goal.block! }
                persist_goal(goal) if blocked
                log.warn "[goal_management] action=block goal_id=#{goal.id} status=#{goal.status}" if blocked
                log.debug { "[goal_management] action=block success=#{blocked}" }
                { success: blocked, goal_id: goal_id, status: goal.status }
              end

              def unblock_goal(goal_id:, **)
                goal = @goals[goal_id]
                return { success: false, error: "goal #{goal_id} not found" } unless goal

                unblocked = @mutex.synchronize { goal.unblock! }
                persist_goal(goal) if unblocked
                log.info "[goal_management] action=unblock goal_id=#{goal.id} status=#{goal.status}" if unblocked
                log.debug { "[goal_management] action=unblock success=#{unblocked}" }
                { success: unblocked, goal_id: goal_id, status: goal.status }
              end

              def advance_progress(goal_id:, amount:, **)
                goal = @goals[goal_id]
                return { success: false, error: "goal #{goal_id} not found" } unless goal

                changed = []
                @mutex.synchronize do
                  goal.advance_progress!(amount)
                  propagate_progress_to_parent(goal_id, changed)
                  changed << goal
                end
                changed.each { |candidate| persist_goal(candidate) }
                log.debug { "[goal_management] action=advance_progress progress=#{goal.progress.round(2)}" }
                { success: true, goal_id: goal_id, progress: goal.progress }
              end

              def detect_conflicts(goal_id:, **)
                goal = @goals[goal_id]
                return { success: false, error: "goal #{goal_id} not found" } unless goal

                competing = @goals.values.select do |g|
                  g.id != goal_id &&
                    g.domain == goal.domain &&
                    %i[proposed active blocked].include?(g.status)
                end

                raw = competing.map do |g|
                  score = conflict_score(goal, g)
                  { goal_id: g.id, content: g.content, conflict_score: score, label: conflict_label(score) }
                end
                conflicts = raw.select { |c| c[:conflict_score] > 0.0 }
                               .sort_by { |c| -c[:conflict_score] }

                log.debug { "[goal_management] action=detect_conflicts conflicts=#{conflicts.size}" }
                { success: true, goal_id: goal_id, conflicts: conflicts, count: conflicts.size }
              end

              def active_goals
                @goals.values.select(&:active?)
              end

              def blocked_goals
                @goals.values.select(&:blocked?)
              end

              def overdue_goals
                @goals.values.select(&:overdue?)
              end

              def completed_goals
                @goals.values.select(&:completed?)
              end

              def goal_tree(goal_id:, **)
                goal = @goals[goal_id]
                return { success: false, error: "goal #{goal_id} not found" } unless goal

                { success: true, tree: build_tree(goal_id) }
              end

              def highest_priority(limit: Legion::Extensions::Agentic::Executive.settings[:goal_management][:highest_priority_limit], **)
                active = @goals.values.select { |g| %i[proposed active blocked].include?(g.status) }
                active.sort_by { |g| -g.priority }.first(limit)
              end

              def reprioritize!(signal:, **)
                domain = signal[:domain]&.to_sym
                values = Legion::Extensions::Agentic::Executive.settings[:goal_management]
                increments = values[:urgency_boost]
                target = increments.fetch(signal[:urgency]&.to_sym, increments[:low])
                step = values[:priority_boost]
                return { adjusted: 0, domain: domain, boost: target } if step.zero? || target.zero?

                # Preserve the original whole-step boost without looping on small increments.
                amount = target.fdiv(step).ceil * step
                adjusted = 0

                @goals.each_value do |goal|
                  next unless goal.domain == domain && goal.active?

                  @mutex.synchronize { goal.boost_priority!(amount: amount) }
                  persist_goal(goal)
                  adjusted += 1
                end

                log.info "[goal_engine] action=reprioritize adjusted=#{adjusted}" if adjusted.positive?
                { adjusted: adjusted, domain: domain, boost: target }
              end

              def assign_task_to_goal(goal_id:, task_id:, runner_mapping:, **)
                goal = @mutex.synchronize do
                  goal = @goals[goal_id]
                  return { success: false, error: "goal #{goal_id} not found" } unless goal
                  return { success: false, error: :invalid_task } unless task_id?(task_id)
                  return { success: false, error: :terminal_goal } if goal.completed? || goal.status == :abandoned
                  return { success: false, error: :task_assigned } if goal.task_id && [goal.task_id, goal.runner_mapping] != [task_id, runner_mapping]
                  return { success: false, error: :task_assigned } if @goals.values.any? { |other| other != goal && other.task_id == task_id }

                  goal.assign_task!(task_id: task_id, runner_mapping: runner_mapping)
                  goal
                end
                persist_goal(goal)
                { success: true, goal_id: goal_id, task_id: task_id }
              end

              def dispatch_leaf(goal_id:, dispatcher:, prior_results: nil, **)
                goal = @mutex.synchronize do
                  candidate = @goals[goal_id]
                  return unless candidate&.active? && candidate.leaf? && !candidate.task_id && !@dispatching[goal_id]

                  @dispatching[goal_id] = true
                  candidate
                end

                # Runner emits its terminal event before returning the generated task ID.
                # Keep the event lock free during invocation and consume the returned outcome once.
                begin
                  input = goal.to_h
                  input[:prior_results] = prior_results if prior_results && goal.domain&.to_sym == :perception
                  dispatch = dispatcher.dispatch_goal(goal: input)
                  record_dispatch(goal, dispatch) if dispatch[:dispatched]
                  dispatch
                ensure
                  @mutex.synchronize { @dispatching.delete(goal_id) }
                end
              end

              def decay_all_priorities!
                inactive = @goals.values.reject { |g| g.status == :active }
                @mutex.synchronize { inactive.each(&:decay_priority!) }
                log.debug { "[goal_management] action=decay_all inactive=#{inactive.size}" } if inactive.any?
                { decayed: inactive.size }
              end

              def update_from_task_event(task_id:, status:, result: nil, runner_class: nil, **)
                return { found: false } unless task_id?(task_id)

                changed = []
                outcome = @mutex.synchronize do
                  matches = @goals.values.select { |candidate| candidate.task_id == task_id }
                  return { found: false } unless matches.one?

                  goal = matches.first
                  return { found: false } if runner_class && goal.runner_mapping != runner_class.to_s

                  apply_outcome(goal, status, result, changed)
                end
                changed.each { |goal| persist_goal(goal) }
                outcome
              end

              def goal_report
                high = Legion::Extensions::Agentic::Executive.settings[:goal_management][:priority_thresholds][:high]
                statuses = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Constants::GOAL_STATUSES.to_h { |s| [s, 0] }
                @goals.each_value { |g| statuses[g.status] += 1 }
                {
                  total:         @goals.size,
                  root_goals:    @root_goal_ids.size,
                  statuses:      statuses,
                  overdue:       overdue_goals.size,
                  high_priority: @goals.values.count { |g| g.priority >= high }
                }
              end

              def to_h
                {
                  goals:         @goals.transform_values(&:to_h),
                  root_goal_ids: @root_goal_ids.dup,
                  report:        goal_report
                }
              end

              def task_id?(value)
                (value.is_a?(String) && !value.strip.empty?) || (value.is_a?(Integer) && value.positive?)
              end

              def record_dispatch(goal, dispatch)
                task_id = dispatch[:task_id]
                status = dispatch[:result][:status] if dispatch[:result].is_a?(Hash)
                if task_id
                  assigned = assign_task_to_goal(goal_id: goal.id, task_id: task_id, runner_mapping: dispatch[:runner_mapping])
                  unless assigned[:success]
                    log.warn '[goal_management] action=assign_task status=rejected'
                    return
                  end
                end

                # A queued task remains active. Synchronous clients return business
                # data without a task ID, while Runner supplies the destination status.
                return if status && !Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Constants::TERMINAL_TASK_STATUSES.include?(status)

                changed = []
                @mutex.synchronize do
                  next unless @goals[goal.id].equal?(goal) && goal.task_id == task_id && goal.active?

                  dispatch[:success] ? complete_from_execution(goal, changed) : block_from_execution(goal, nil, changed)
                end
                changed.each { |candidate| persist_goal(candidate) }
              end

              def apply_outcome(goal, status, result, changed)
                if goal.completed? || goal.status == :abandoned
                  return { found: true, goal_id: goal.id, new_status: goal.status, progress: goal.progress, ignored: :terminal_goal }
                end

                case status
                when 'task.completed'
                  return block_from_execution(goal, result, changed) if result.is_a?(Hash) && result[:success] == false

                  complete_from_execution(goal, changed)
                when 'task.exception', 'task.failed', 'task.blocked', 'task.expired'
                  block_from_execution(goal, result, changed)
                else
                  { found: true, goal_id: goal.id, unhandled_status: status }
                end
              end

              def complete_from_execution(goal, changed)
                if goal.complete!
                  propagate_progress_to_parent(goal.id, changed) if goal.parent_id
                  changed << goal
                end
                { found: true, goal_id: goal.id, new_status: goal.status, progress: goal.progress }
              end

              def block_from_execution(goal, result, changed)
                changed << goal if goal.block!
                { found: true, goal_id: goal.id, new_status: goal.status, error: result }
              end

              def persist_goal(goal)
                snapshot = @mutex.synchronize do
                  return false unless @goals[goal.id].equal?(goal)

                  goal.to_h
                end
                @persistence.save_goal(snapshot) do
                  @mutex.synchronize { @goals[goal.id].equal?(goal) && goal.to_h.except(:overdue) == snapshot.except(:overdue) }
                end
              end

              def rehydrate_from_cache
                cached = @persistence.load_all
                return if cached.empty?

                cached.each do |id, goal_hash|
                  goal = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Goal.from_h(hash: goal_hash)
                  @goals[id] = goal
                  @root_goal_ids << id if goal.root?
                end
                log.info "[goal_engine] rehydrated #{cached.size} goals from cache"
              rescue IOError, SystemCallError => e
                handle_exception(e, level: :warn, operation: :rehydrate_from_cache)
              end

              def depth_of(goal_id, current_depth = 0)
                goal = @goals[goal_id]
                return current_depth unless goal&.parent_id

                depth_of(goal.parent_id, current_depth + 1)
              end

              def propagate_progress_to_parent(goal_id, changed)
                goal = @goals[goal_id]
                return unless goal&.parent_id

                parent = @goals[goal.parent_id]
                return unless parent

                children = parent.sub_goal_ids.filter_map { |sid| @goals[sid] }
                return if children.empty?

                avg = children.sum(&:progress).round(10) / children.size
                parent.instance_variable_set(:@progress, avg.round(10))
                parent.instance_variable_set(:@updated_at, Time.now)
                changed << parent
                propagate_progress_to_parent(goal.parent_id, changed)
              end

              def conflict_score(goal_a, goal_b)
                priority_similarity = 1.0 - (goal_a.priority - goal_b.priority).abs
                combined_priority   = (goal_a.priority + goal_b.priority) / 2.0
                (priority_similarity * combined_priority).round(10)
              end

              def conflict_label(score)
                thresholds = Legion::Extensions::Agentic::Executive.settings[:goal_management][:conflict_thresholds]
                Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Constants::CONFLICT_LABELS.find { |label| score >= thresholds[label] } || :none
              end

              def build_tree(goal_id)
                goal = @goals[goal_id]
                return nil unless goal

                node = goal.to_h
                node[:children] = goal.sub_goal_ids.filter_map { |sid| build_tree(sid) }
                node
              end
            end
          end
        end
      end
    end
  end
end
