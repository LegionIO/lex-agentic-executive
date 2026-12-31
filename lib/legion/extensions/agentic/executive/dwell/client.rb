# frozen_string_literal: true

module Legion
  module Extensions
    module Agentic
      module Executive
        module Dwell
          # Local receiver for topic engagement, dwell and rumination.
          class Client
            include Legion::Extensions::Agentic::Executive::Dwell::Runners::CognitiveDwell

            def initialize(engine: nil, **)
              @default_engine = engine || Legion::Extensions::Agentic::Executive::Dwell::Helpers::DwellEngine.new
            end
          end
        end
      end
    end
  end
end
