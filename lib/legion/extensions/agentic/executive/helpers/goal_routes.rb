# frozen_string_literal: true

require 'concurrent/atomic/atomic_reference'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Helpers
          # Inherit this hook so the job builder registers only advance.
          module GoalRoutes
            @context = Concurrent::AtomicReference.new

            # A process-local operation installed by the host for the current
            # boot. The helper is outside the runner's callable job surface.
            class << self
              def context(**)
                @context.get
              end

              def context=(callback)
                @context.set(callback)
              end

              def unbind!(context:, **)
                @context.compare_and_set(context, nil)
              end
            end

            def skip_routes(**) = [:advance]
          end
        end
      end
    end
  end
end
