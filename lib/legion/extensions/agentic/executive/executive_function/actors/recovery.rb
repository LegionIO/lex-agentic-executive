# frozen_string_literal: true

require 'legion/extensions/actors/every'
require 'legion/extensions/agentic/executive/settings'

module Legion
  module Extensions
    module Agentic
      module Executive
        module ExecutiveFunction
          module Actor
            # Collects local executive statistics on the configured interval.
            class Recovery < Legion::Extensions::Actors::Every
              def remote_invocable?
                false
              end

              def runner_class
                Legion::Extensions::Agentic::Executive::ExecutiveFunction::Runners::ExecutiveFunction
              end

              def runner_function
                'executive_function_stats'
              end

              def time
                seconds = Legion::Extensions::Agentic::Executive.settings[:executive_function][:recovery_seconds]
                raise ArgumentError, 'executive_function.recovery_seconds must be a positive integer' unless seconds.is_a?(Integer) && seconds.positive?

                seconds
              end

              def run_now?
                false
              end

              def use_runner?
                false
              end

              def check_subtask?
                false
              end

              def generate_task?
                false
              end
            end
          end
        end
      end
    end
  end
end
