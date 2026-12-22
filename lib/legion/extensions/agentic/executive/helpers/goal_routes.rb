# frozen_string_literal: true

module Legion
  module Extensions
    module Agentic
      module Executive
        module Helpers
          # Inherit this hook so the job builder registers only advance.
          module GoalRoutes
            @lock = Mutex.new

            # A process-local operation installed by the host for the current
            # boot. The helper is outside the runner's callable job surface.
            class << self
              def context(**)
                @lock.synchronize { @context }
              end

              def context=(callback)
                @lock.synchronize { @context = callback }
              end
            end

            def skip_routes(**) = [:advance]
          end
        end
      end
    end
  end
end
