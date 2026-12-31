# frozen_string_literal: true

module Legion
  module Extensions
    module Agentic
      module Executive
        module DissonanceResolution
          class Client
            include Legion::Extensions::Agentic::Executive::DissonanceResolution::Runners::CognitiveDissonanceResolution

            def engine
              @engine ||= Legion::Extensions::Agentic::Executive::DissonanceResolution::Helpers::ResolutionEngine.new
            end
          end
        end
      end
    end
  end
end
