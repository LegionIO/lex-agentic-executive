# frozen_string_literal: true

require 'securerandom'
require 'legion/extensions/agentic/executive/chunking/version'
require 'legion/extensions/agentic/executive/chunking/helpers/constants'
require 'legion/extensions/agentic/executive/chunking/helpers/information_item'
require 'legion/extensions/agentic/executive/chunking/helpers/chunk'
require 'legion/extensions/agentic/executive/chunking/helpers/chunking_engine'
require 'legion/extensions/agentic/executive/chunking/runners/cognitive_chunking'
require 'legion/extensions/agentic/executive/chunking/client'

module Legion
  module Extensions
    module Agentic
      module Executive
        # Packages the local APIs for grouping and retrieving related information.
        module Chunking
        end
      end
    end
  end
end
