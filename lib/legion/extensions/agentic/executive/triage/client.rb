# frozen_string_literal: true

module Legion
  module Extensions
    module Agentic
      module Executive
        module Triage
          class Client
            include Legion::Extensions::Agentic::Executive::Triage::Runners::CognitiveTriage

            def initialize(engine: nil)
              @default_engine = engine || Legion::Extensions::Agentic::Executive::Triage::Helpers::TriageEngine.new
            end
          end
        end
      end
    end
  end
end
