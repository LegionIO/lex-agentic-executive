# frozen_string_literal: true

require 'legion/extensions/agentic/executive/settings'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Flexibility
          module Actor
            # Advances local flexibility state on the configured interval.
            class Tick < Legion::Extensions::Actors::Every
              def remote_invocable?
                false
              end

              def time
                seconds = Legion::Extensions::Agentic::Executive.settings[:flexibility][:tick_seconds]
                raise ArgumentError, 'flexibility.tick_seconds must be a positive integer' unless seconds.is_a?(Integer) && seconds.positive?

                seconds
              end

              def use_runner?
                false
              end

              def runner_function
                :update_cognitive_flexibility
              end

              def runner_class
                Legion::Extensions::Agentic::Executive::Flexibility::Runners::CognitiveFlexibility
              end
            end
          end
        end
      end
    end
  end
end
