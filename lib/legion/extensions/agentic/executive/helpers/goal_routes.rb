# frozen_string_literal: true

module Legion
  module Extensions
    module Agentic
      module Executive
        module Helpers
          # Inherit this hook so the job builder registers only advance.
          module GoalRoutes
            def skip_routes(**) = [:advance]
          end
        end
      end
    end
  end
end
