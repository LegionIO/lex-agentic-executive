# frozen_string_literal: true

module Legion
  module Extensions
    module Agentic
      module Executive
        module GoalManagement
          module Helpers
            module Constants
              GOAL_STATUSES = %i[proposed active blocked completed abandoned].freeze
              TERMINAL_TASK_STATUSES = %w[task.completed task.exception task.failed task.blocked task.expired].freeze
              PRIORITY_LABELS = %i[critical high moderate low].freeze
              PROGRESS_LABELS = %i[complete nearly_done in_progress started].freeze
              CONFLICT_LABELS = %i[severe significant moderate minor].freeze
            end
          end
        end
      end
    end
  end
end
