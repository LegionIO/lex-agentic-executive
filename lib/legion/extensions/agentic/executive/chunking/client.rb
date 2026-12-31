# frozen_string_literal: true

require 'legion/extensions/agentic/executive/chunking/runners/cognitive_chunking'

module Legion
  module Extensions
    module Agentic
      module Executive
        module Chunking
          # Local receiver for grouping and retrieving related information.
          class Client
            include Legion::Extensions::Agentic::Executive::Chunking::Runners::CognitiveChunking

            def initialize(**)
              @chunking_engine = Legion::Extensions::Agentic::Executive::Chunking::Helpers::ChunkingEngine.new
            end
          end
        end
      end
    end
  end
end
