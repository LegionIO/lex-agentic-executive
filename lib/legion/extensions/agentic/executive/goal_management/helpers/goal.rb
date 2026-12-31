# frozen_string_literal: true

require 'securerandom'
require 'time'
require 'legion/extensions/agentic/executive/goal_management/helpers/constants'
require 'legion/extensions/agentic/executive/settings'

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          module Helpers
            # Represents a hierarchical goal, its task binding and lifecycle progress.
            class Goal
              attr_reader :id, :content, :parent_id, :sub_goal_ids, :status,
                          :priority, :progress, :domain, :deadline,
                          :created_at, :updated_at, :task_id, :runner_mapping

              def self.from_h(hash:, **)
                goal = allocate
                goal.instance_variable_set(:@id, hash[:id])
                goal.instance_variable_set(:@content, hash[:content])
                goal.instance_variable_set(:@parent_id, hash[:parent_id])
                goal.instance_variable_set(:@sub_goal_ids, hash[:sub_goal_ids] || [])
                goal.instance_variable_set(:@status, hash[:status]&.to_sym || :proposed)
                priority = hash[:priority]
                priority = Legion::Extensions::Agentic::Executive.settings[:goal_management][:default_priority] if priority.nil?
                goal.instance_variable_set(:@priority, priority.to_f)
                goal.instance_variable_set(:@progress, (hash[:progress] || 0.0).to_f)
                goal.instance_variable_set(:@domain, hash[:domain]&.to_sym || :general)
                deadline = hash[:deadline]
                goal.instance_variable_set(:@deadline, deadline.is_a?(String) ? Time.parse(deadline) : deadline)
                goal.instance_variable_set(:@task_id, hash[:task_id])
                goal.instance_variable_set(:@runner_mapping, hash[:runner_mapping])
                goal.instance_variable_set(:@created_at, hash[:created_at] ? Time.parse(hash[:created_at].to_s) : Time.now)
                goal.instance_variable_set(:@updated_at, hash[:updated_at] ? Time.parse(hash[:updated_at].to_s) : Time.now)
                goal
              end

              def initialize(content:, parent_id: nil, domain: :general,
                             priority: Legion::Extensions::Agentic::Executive.settings[:goal_management][:default_priority], deadline: nil, **)
                @id             = SecureRandom.uuid
                @content        = content
                @parent_id      = parent_id
                @sub_goal_ids   = []
                @status         = :proposed
                @priority       = priority.clamp(0.0, 1.0)
                @progress       = 0.0
                @domain         = domain
                @deadline       = deadline
                @created_at     = Time.now
                @updated_at     = Time.now
                @task_id        = nil
                @runner_mapping = nil
              end

              def activate!
                return false unless %i[proposed blocked].include?(@status)

                @status     = :active
                @updated_at = Time.now
                true
              end

              def complete!
                return false unless %i[active blocked].include?(@status)

                @status     = :completed
                @progress   = 1.0
                @updated_at = Time.now
                true
              end

              def abandon!
                return false if %i[completed abandoned].include?(@status)

                @status     = :abandoned
                @updated_at = Time.now
                true
              end

              def block!
                return false unless @status == :active

                @status     = :blocked
                @updated_at = Time.now
                true
              end

              def unblock!
                return false unless @status == :blocked

                @status     = :active
                @updated_at = Time.now
                true
              end

              def advance_progress!(amount)
                return false if %i[completed abandoned].include?(@status)

                @progress   = (@progress + amount).clamp(0.0, 1.0).round(10)
                @updated_at = Time.now
                true
              end

              def boost_priority!(amount: Legion::Extensions::Agentic::Executive.settings[:goal_management][:priority_boost], **)
                @priority   = (@priority + amount).clamp(0.0, 1.0).round(10)
                @updated_at = Time.now
              end

              def decay_priority!(**)
                @priority   = (@priority - Legion::Extensions::Agentic::Executive.settings[:goal_management][:priority_decay]).clamp(0.0, 1.0).round(10)
                @updated_at = Time.now
              end

              def assign_task!(task_id:, runner_mapping:, **)
                @task_id        = task_id
                @runner_mapping = runner_mapping
                @updated_at     = Time.now
              end

              def add_sub_goal(goal_id)
                @sub_goal_ids << goal_id unless @sub_goal_ids.include?(goal_id)
              end

              def root?
                @parent_id.nil?
              end

              def leaf?
                @sub_goal_ids.empty?
              end

              def blocked?
                @status == :blocked
              end

              def completed?
                @status == :completed
              end

              def active?
                @status == :active
              end

              def overdue?
                !@deadline.nil? && Time.now > @deadline
              end

              def priority_label
                thresholds = Legion::Extensions::Agentic::Executive.settings[:goal_management][:priority_thresholds]
                Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Constants::PRIORITY_LABELS.find do |label|
                  @priority >= thresholds[label]
                end || :trivial
              end

              def progress_label
                thresholds = Legion::Extensions::Agentic::Executive.settings[:goal_management][:progress_thresholds]
                Legion::Extensions::Agentic::Executive::GoalManagement::Helpers::Constants::PROGRESS_LABELS.find do |label|
                  @progress >= thresholds[label]
                end || :not_started
              end

              def to_h
                {
                  id:             @id,
                  content:        @content,
                  parent_id:      @parent_id,
                  sub_goal_ids:   @sub_goal_ids.dup,
                  status:         @status,
                  priority:       @priority,
                  priority_label: priority_label,
                  progress:       @progress,
                  progress_label: progress_label,
                  domain:         @domain,
                  deadline:       @deadline,
                  overdue:        overdue?,
                  root:           root?,
                  leaf:           leaf?,
                  task_id:        @task_id,
                  runner_mapping: @runner_mapping,
                  created_at:     @created_at,
                  updated_at:     @updated_at
                }
              end
            end
          end
        end
      end
    end
  end
end
