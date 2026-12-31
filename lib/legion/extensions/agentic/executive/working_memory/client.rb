# frozen_string_literal: true

module Legion
  module Extensions
    module Agentic
      module Executive
        module WorkingMemory
          # Local receiver for working memory items, rehearsal and retrieval.
          class Client
            include Legion::Extensions::Agentic::Executive::WorkingMemory::Runners::WorkingMemory

            attr_reader :buffer

            def initialize(buffer: nil, **)
              @buffer = buffer || Legion::Extensions::Agentic::Executive::WorkingMemory::Helpers::Buffer.new
            end
          end
        end
      end
    end
  end
end
