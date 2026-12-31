# frozen_string_literal: true

require 'legion/logging'

require 'legion/extensions/agentic/executive/flexibility_training/helpers/constants'
require 'legion/extensions/agentic/executive/flexibility_training/helpers/training_task'
require 'legion/extensions/agentic/executive/flexibility_training/helpers/switch_trial'
require 'legion/extensions/agentic/executive/flexibility_training/helpers/flexibility_engine'

module Legion
  module Extensions
    module Agentic
      module Executive
        module FlexibilityTraining
          module Runners
            # Local callable operations for practice tasks and measured switching trials.
            module CognitiveFlexibilityTraining
              include Legion::Logging::Helper
              include Legion::Extensions::Agentic::Executive::FlexibilityTraining::Helpers
              include Legion::Extensions::Helpers::Lex if Legion::Extensions.const_defined?(:Helpers) &&
                                                          Legion::Extensions::Helpers.const_defined?(:Lex)

              def register_task(name:, domain:, difficulty: 0.5, engine: nil, **)
                eng    = engine || flexibility_engine
                result = eng.register_task(name: name, domain: domain, difficulty: difficulty)

                if result.is_a?(Legion::Extensions::Agentic::Executive::FlexibilityTraining::Helpers::TrainingTask)
                  log.debug { '[flexibility_training] action=register_task status=registered' }
                  { success: true, task: result.to_h }
                else
                  log.warn '[flexibility_training] action=register_task status=rejected'
                  { success: false }.merge(result)
                end
              end

              def perform_switch(from_task_id:, to_task_id:, engine: nil, **)
                eng    = engine || flexibility_engine
                result = eng.perform_switch(from_task_id: from_task_id, to_task_id: to_task_id)

                if result.is_a?(Legion::Extensions::Agentic::Executive::FlexibilityTraining::Helpers::SwitchTrial)
                  log.debug { "[flexibility_training] action=perform_switch cost=#{result.switch_cost.round(2)} accuracy=#{result.accuracy.round(2)}" }
                  { success: true, trial: result.to_h }
                else
                  log.warn '[flexibility_training] action=perform_switch status=rejected'
                  { success: false }.merge(result)
                end
              end

              def start_training_session(engine: nil, **)
                eng = engine || flexibility_engine
                eng.start_session
                log.debug { '[flexibility_training] action=start_training_session status=started' }
                { success: true, status: :session_started }
              end

              def end_training_session(engine: nil, **)
                eng     = engine || flexibility_engine
                session = eng.end_session

                if session
                  log.debug { "[flexibility_training] action=end_training_session trials=#{session.size}" }
                  { success: true, status: :session_ended, trial_count: session.size }
                else
                  { success: false, reason: :no_active_session }
                end
              end

              def average_switch_cost(window: 50, engine: nil, **)
                eng  = engine || flexibility_engine
                cost = eng.average_switch_cost(window: window)
                log.debug { "[flexibility_training] action=average_switch_cost cost=#{cost.round(2)}" }
                label = Legion::Extensions::Agentic::Executive::FlexibilityTraining::Helpers::Constants.label_for(
                  cost, Legion::Extensions::Agentic::Executive::FlexibilityTraining::Helpers::Constants::SWITCH_COST_LABELS
                )
                { success: true, average_switch_cost: cost, label: label }
              end

              def switch_cost_between(from_task_id:, to_task_id:, engine: nil, **)
                eng  = engine || flexibility_engine
                cost = eng.switch_cost_between(from_id: from_task_id, to_id: to_task_id)
                log.debug { "[flexibility_training] action=switch_cost_between cost=#{cost.round(2)}" }
                label = Legion::Extensions::Agentic::Executive::FlexibilityTraining::Helpers::Constants.label_for(
                  cost, Legion::Extensions::Agentic::Executive::FlexibilityTraining::Helpers::Constants::SWITCH_COST_LABELS
                )
                { success: true, from_task_id: from_task_id, to_task_id: to_task_id, average_switch_cost: cost, label: label }
              end

              def flexibility_score(engine: nil, **)
                eng   = engine || flexibility_engine
                score = eng.flexibility_score
                log.debug { "[flexibility_training] action=flexibility_score score=#{score.round(2)}" }
                label = Legion::Extensions::Agentic::Executive::FlexibilityTraining::Helpers::Constants.label_for(
                  score, Legion::Extensions::Agentic::Executive::FlexibilityTraining::Helpers::Constants::FLEXIBILITY_LABELS
                )
                { success: true, flexibility_score: score, label: label }
              end

              def improvement_rate(engine: nil, **)
                eng  = engine || flexibility_engine
                rate = eng.improvement_rate
                log.debug { "[flexibility_training] action=improvement_rate rate=#{rate.round(2)}" }
                { success: true, improvement_rate: rate }
              end

              def hardest_switches(limit: 5, engine: nil, **)
                eng     = engine || flexibility_engine
                results = eng.hardest_switches(limit: limit)
                log.debug { "[flexibility_training] action=hardest_switches count=#{results.size}" }
                { success: true, switches: results, count: results.size }
              end

              def easiest_switches(limit: 5, engine: nil, **)
                eng     = engine || flexibility_engine
                results = eng.easiest_switches(limit: limit)
                log.debug { "[flexibility_training] action=easiest_switches count=#{results.size}" }
                { success: true, switches: results, count: results.size }
              end

              def training_report(engine: nil, **)
                eng    = engine || flexibility_engine
                report = eng.training_report
                log.debug { "[flexibility_training] action=training_report score=#{report[:flexibility_score]&.round(2)}" }
                { success: true, report: report }
              end

              def list_tasks(engine: nil, **)
                eng = engine || flexibility_engine
                tasks = eng.tasks.values
                log.debug { "[flexibility_training] action=list_tasks count=#{tasks.size}" }
                { success: true, tasks: tasks.map(&:to_h), count: tasks.size }
              end

              def get_task(task_id:, engine: nil, **)
                eng  = engine || flexibility_engine
                task = eng.tasks[task_id]
                log.debug { "[flexibility_training] action=get_task found=#{!task.nil?}" }
                task ? { success: true, task: task.to_h } : { success: false, reason: :not_found }
              end

              def list_trials(engine: nil, **)
                eng = engine || flexibility_engine
                trials = eng.trials
                log.debug { "[flexibility_training] action=list_trials count=#{trials.size}" }
                { success: true, trials: trials.map(&:to_h), count: trials.size }
              end
            end
          end
        end
      end
    end
  end
end
