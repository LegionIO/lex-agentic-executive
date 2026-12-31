# frozen_string_literal: true

module Legion
  module Extensions
    module Agentic
      module Executive
        module LoadBalancing
          # Local receiver for subsystem load and rebalancing.
          class Client
            include Legion::Extensions::Agentic::Executive::LoadBalancing::Runners::CognitiveLoadBalancing

            def engine
              @engine ||= Legion::Extensions::Agentic::Executive::LoadBalancing::Helpers::LoadBalancer.new
            end
          end
        end
      end
    end
  end
end
