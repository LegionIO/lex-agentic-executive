# frozen_string_literal: true

require 'legion/logging'
require 'legion/extensions/agentic/executive/goal_management/helpers/goal'
require 'legion/extensions/agentic/executive/goal_management/helpers/goal_persistence'

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          module Helpers
            class GoalEngine
              include Legion::Logging::Helper
              include Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Constants

              attr_reader :goals, :root_goal_ids

              def initialize(**)
                @goals         = {}
                @root_goal_ids = []
                @mutex         = Mutex.new
                @dispatching   = {}
                @persistence   = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::GoalPersistence.new
                rehydrate_from_cache
              end

              def add_goal(content:, parent_id: nil, domain: :general, priority: DEFAULT_PRIORITY, deadline: nil)
                return { success: false, error: 'goal limit reached' } if @goals.size >= MAX_GOALS

                if parent_id
                  parent = @goals[parent_id]
                  return { success: false, error: "parent goal #{parent_id} not found" } unless parent
                  return { success: false, error: 'max tree depth exceeded' } if depth_of(parent_id) >= MAX_DEPTH
                end

                prune_if_needed
                goal = Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Goal.new(content: content, parent_id: parent_id, domain: domain,
                                                                                                 priority: priority, deadline: deadline)
                @goals[goal.id] = goal

                if parent_id
                  @goals[parent_id].add_sub_goal(goal.id)
                else
                  @root_goal_ids << goal.id
                end

                persist_goal(goal)
                log.debug "[goal_management] add_goal id=#{goal.id} domain=#{domain} priority=#{priority.round(2)}"
                { success: true, goal: goal.to_h }
              end

              def decompose(goal_id:, sub_goals:)
                parent = @goals[goal_id]
                return { success: false, error: "goal #{goal_id} not found" } unless parent

                created = sub_goals.map do |sg|
                  content  = sg.fetch(:content, sg.fetch('content', ''))
                  domain   = sg.fetch(:domain, sg.fetch('domain', parent.domain))
                  priority = sg.fetch(:priority, sg.fetch('priority', parent.priority))
                  deadline = sg.fetch(:deadline, sg.fetch('deadline', nil))

                  add_goal(content: content, parent_id: goal_id, domain: domain,
                           priority: priority, deadline: deadline)
                end

                failures = created.reject { |r| r[:success] }
                log.debug "[goal_management] decompose parent=#{goal_id} created=#{created.size - failures.size} failed=#{failures.size}"
                { success: true, parent_id: goal_id, created: created, failures: failures.size }
              end

              def activate_goal(goal_id:)
                goal = @goals[goal_id]
                return { success: false, error: "goal #{goal_id} not found" } unless goal

                activated = goal.activate!
                persist_goal(goal) if activated
                log.debug "[goal_management] activate goal=#{goal_id} result=#{activated}"
                { success: activated, goal_id: goal_id, status: goal.status }
              end

              def complete_goal(goal_id:)
                goal = @goals[goal_id]
                return { success: false, error: "goal #{goal_id} not found" } unless goal

                completed = goal.complete!
                persist_goal(goal) if completed
                log.debug "[goal_management] complete goal=#{goal_id} result=#{completed}"
                { success: completed, goal_id: goal_id, status: goal.status }
              end

              def abandon_goal(goal_id:)
                goal = @goals[goal_id]
                return { success: false, error: "goal #{goal_id} not found" } unless goal

                abandoned = goal.abandon!
                persist_goal(goal) if abandoned
                log.debug "[goal_management] abandon goal=#{goal_id} result=#{abandoned}"
                { success: abandoned, goal_id: goal_id, status: goal.status }
              end

              def block_goal(goal_id:)
                goal = @goals[goal_id]
                return { success: false, error: "goal #{goal_id} not found" } unless goal

                blocked = goal.block!
                persist_goal(goal) if blocked
                log.debug "[goal_management] block goal=#{goal_id} result=#{blocked}"
                { success: blocked, goal_id: goal_id, status: goal.status }
              end

              def unblock_goal(goal_id:)
                goal = @goals[goal_id]
                return { success: false, error: "goal #{goal_id} not found" } unless goal

                unblocked = goal.unblock!
                persist_goal(goal) if unblocked
                log.debug "[goal_management] unblock goal=#{goal_id} result=#{unblocked}"
                { success: unblocked, goal_id: goal_id, status: goal.status }
              end

              def advance_progress(goal_id:, amount:)
                goal = @goals[goal_id]
                return { success: false, error: "goal #{goal_id} not found" } unless goal

                goal.advance_progress!(amount)
                propagate_progress_to_parent(goal_id)
                persist_goal(goal)
                log.debug "[goal_management] advance_progress goal=#{goal_id} progress=#{goal.progress.round(2)}"
                { success: true, goal_id: goal_id, progress: goal.progress }
              end

              def detect_conflicts(goal_id:)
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

                log.debug "[goal_management] detect_conflicts goal=#{goal_id} conflicts=#{conflicts.size}"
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

              def goal_tree(goal_id:)
                goal = @goals[goal_id]
                return { success: false, error: "goal #{goal_id} not found" } unless goal

                { success: true, tree: build_tree(goal_id) }
              end

              def highest_priority(limit: 5)
                active = @goals.values.select { |g| %i[proposed active blocked].include?(g.status) }
                active.sort_by { |g| -g.priority }.first(limit)
              end

              URGENCY_BOOST = { critical: 0.3, high: 0.2, moderate: 0.1, low: 0.05 }.freeze

              def reprioritize!(signal:)
                domain = signal[:domain]&.to_sym
                boost = URGENCY_BOOST[signal[:urgency]&.to_sym] || 0.05
                adjusted = 0

                @goals.each_value do |goal|
                  next unless goal.domain == domain && goal.active?

                  times = (boost / Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Constants::PRIORITY_BOOST).ceil
                  times.times { goal.boost_priority! }
                  persist_goal(goal)
                  adjusted += 1
                end

                log.info "[goal_engine] reprioritize! domain=#{domain} boost=#{boost} adjusted=#{adjusted}"
                { adjusted: adjusted, domain: domain, boost: boost }
              end

              def assign_task_to_goal(goal_id:, task_id:, runner_mapping:, **)
                @mutex.synchronize do
                  goal = @goals[goal_id]
                  return { success: false, error: "goal #{goal_id} not found" } unless goal
                  return { success: false, error: :invalid_task } unless task_id?(task_id)
                  return { success: false, error: :terminal_goal } if goal.completed? || goal.status == :abandoned
                  return { success: false, error: :task_assigned } if goal.task_id && [goal.task_id, goal.runner_mapping] != [task_id, runner_mapping]
                  return { success: false, error: :task_assigned } if @goals.values.any? { |other| other != goal && other.task_id == task_id }

                  goal.assign_task!(task_id: task_id, runner_mapping: runner_mapping)
                  persist_goal(goal)
                  { success: true, goal_id: goal_id, task_id: task_id }
                end
              end

              def dispatch_leaf(goal_id:, dispatcher:, **)
                goal = @mutex.synchronize do
                  candidate = @goals[goal_id]
                  return unless candidate&.active? && candidate.leaf? && !candidate.task_id && !@dispatching[goal_id]

                  @dispatching[goal_id] = true
                  candidate
                end

                # Runner emits its terminal event before returning the generated task ID.
                # Keep the event lock free during invocation and consume the returned outcome once.
                begin
                  dispatch = dispatcher.dispatch_goal(goal: goal.to_h)
                  record_dispatch(goal, dispatch) if dispatch[:dispatched]
                  dispatch
                ensure
                  @mutex.synchronize { @dispatching.delete(goal_id) }
                end
              end

              def decay_all_priorities!
                inactive = @goals.values.reject { |g| g.status == :active }
                inactive.each(&:decay_priority!)
                log.debug "[goal_management] decay_all inactive=#{inactive.size}"
                { decayed: inactive.size }
              end

              def update_from_task_event(task_id:, status:, result: nil, runner_class: nil, **)
                return { found: false } unless task_id?(task_id)

                @mutex.synchronize do
                  matches = @goals.values.select { |candidate| candidate.task_id == task_id }
                  return { found: false } unless matches.one?

                  goal = matches.first
                  return { found: false } if runner_class && goal.runner_mapping != runner_class.to_s

                  apply_outcome(goal, status, result)
                end
              end

              def goal_report
                statuses = GOAL_STATUSES.to_h { |s| [s, 0] }
                @goals.each_value { |g| statuses[g.status] += 1 }
                {
                  total:         @goals.size,
                  root_goals:    @root_goal_ids.size,
                  statuses:      statuses,
                  overdue:       overdue_goals.size,
                  high_priority: @goals.values.count { |g| g.priority >= 0.6 }
                }
              end

              def to_h
                {
                  goals:         @goals.transform_values(&:to_h),
                  root_goal_ids: @root_goal_ids.dup,
                  report:        goal_report
                }
              end

              private

              def task_id?(value)
                (value.is_a?(String) && !value.strip.empty?) || (value.is_a?(Integer) && value.positive?)
              end

              def record_dispatch(goal, dispatch)
                task_id = dispatch[:task_id]
                status = dispatch[:result][:status] if dispatch[:result].is_a?(Hash)
                if task_id
                  assigned = assign_task_to_goal(goal_id: goal.id, task_id: task_id, runner_mapping: dispatch[:runner_mapping])
                  return unless assigned[:success]
                end

                # A queued task remains active. Synchronous clients return business
                # data without a task ID, while Runner supplies the destination status.
                return if status && !%w[task.completed task.exception task.failed task.blocked task.expired].include?(status)

                @mutex.synchronize do
                  next unless goal.task_id == task_id && goal.active?

                  dispatch[:success] ? complete_from_execution(goal) : block_from_execution(goal)
                end
              end

              def apply_outcome(goal, status, result)
                if goal.completed? || goal.status == :abandoned
                  return { found: true, goal_id: goal.id, new_status: goal.status, progress: goal.progress, ignored: :terminal_goal }
                end

                case status
                when 'task.completed'
                  return block_from_execution(goal, result) if result.is_a?(Hash) && result[:success] == false

                  complete_from_execution(goal)
                when 'task.exception', 'task.failed', 'task.blocked', 'task.expired'
                  block_from_execution(goal, result)
                else
                  { found: true, goal_id: goal.id, unhandled_status: status }
                end
              end

              def complete_from_execution(goal)
                if goal.complete!
                  propagate_progress_to_parent(goal.id) if goal.parent_id
                  persist_goal(goal)
                end
                { found: true, goal_id: goal.id, new_status: goal.status, progress: goal.progress }
              end

              def block_from_execution(goal, result = nil)
                persist_goal(goal) if goal.block!
                { found: true, goal_id: goal.id, new_status: goal.status, error: result }
              end

              def persist_goal(goal)
                @persistence.save_goal(goal.to_h)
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
                failure = IOError.new('Unable to restore cached goals')
                frames = caller_locations(0, 32).filter_map do |location|
                  source = location.absolute_path&.match(%r{/lib/(legion/extensions/[a-z0-9_/-]+\.rb)\z})
                  "#{source[1]}:#{location.lineno}" if source
                end
                failure.set_backtrace(frames)
                handle_exception(failure, level: :warn, operation: :rehydrate_from_cache, error_class: e.class.name)
              end

              def depth_of(goal_id, current_depth = 0)
                goal = @goals[goal_id]
                return current_depth unless goal&.parent_id

                depth_of(goal.parent_id, current_depth + 1)
              end

              def propagate_progress_to_parent(goal_id)
                goal = @goals[goal_id]
                return unless goal&.parent_id

                parent = @goals[goal.parent_id]
                return unless parent

                children = parent.sub_goal_ids.filter_map { |sid| @goals[sid] }
                return if children.empty?

                avg = children.sum(&:progress).round(10) / children.size
                parent.instance_variable_set(:@progress, avg.round(10))
                parent.instance_variable_set(:@updated_at, Time.now)
                persist_goal(parent)
                propagate_progress_to_parent(goal.parent_id)
              end

              def conflict_score(goal_a, goal_b)
                priority_similarity = 1.0 - (goal_a.priority - goal_b.priority).abs
                combined_priority   = (goal_a.priority + goal_b.priority) / 2.0
                (priority_similarity * combined_priority).round(10)
              end

              def conflict_label(score)
                Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Constants::CONFLICT_LABELS.find do |l|
                  l[:range].cover?(score)
                end&.fetch(:label, :none) || :none
              end

              def build_tree(goal_id)
                goal = @goals[goal_id]
                return nil unless goal

                node = goal.to_h
                node[:children] = goal.sub_goal_ids.filter_map { |sid| build_tree(sid) }
                node
              end

              def prune_if_needed
                return if @goals.size < MAX_GOALS

                candidates = @goals.values
                                   .select { |g| %i[completed abandoned].include?(g.status) }
                                   .sort_by(&:updated_at)

                to_remove = candidates.first([candidates.size, 10].min)
                to_remove.each { |g| remove_goal(g.id) }
              end

              def remove_goal(goal_id)
                goal = @goals.delete(goal_id)
                return unless goal

                @root_goal_ids.delete(goal_id)

                return unless goal.parent_id

                parent = @goals[goal.parent_id]
                parent&.sub_goal_ids&.delete(goal_id)
              end
            end
          end
        end
      end
    end
  end
end
