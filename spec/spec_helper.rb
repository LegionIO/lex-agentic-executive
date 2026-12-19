# frozen_string_literal: true

require 'bundler/setup'
require 'legion/logging'
require 'legion/settings'
require 'legion/cache/helper'
require 'legion/crypt/helper'
require 'legion/data/helper'
require 'legion/json/helper'
require 'legion/transport/helper'

module Legion
  module Extensions
    # Record the declarations that would be read by the host's runner builder.
    module Definitions
      def definition(function, **metadata)
        @definitions ||= {}
        @definitions[function] = metadata
      end

      def definition_for(function)
        @definitions.fetch(function)
      end
    end

    module Helpers
      module Lex
        include Legion::Logging::Helper
        include Legion::Settings::Helper
        include Legion::Cache::Helper
        include Legion::Crypt::Helper
        include Legion::Data::Helper
        include Legion::JSON::Helper
        include Legion::Transport::Helper
      end
    end

    module Actors
      class Every
        include Helpers::Lex
      end

      class Once
        include Helpers::Lex
      end
    end
  end
end

Legion::Settings.load
Legion::Logging.setup(log_file: File::NULL, level: 'fatal')

require 'legion/extensions/agentic/executive'

RSpec.shared_context 'with Executive goal settings' do
  let(:policy) { {} }

  around do |example|
    extensions = Legion::Settings[:extensions]
    present = extensions.key?(:agentic)
    previous = extensions[:agentic]
    extensions[:agentic] = { executive: { goal_management: policy } }
    example.run
  ensure
    if present
      extensions[:agentic] = previous
    else
      extensions.delete(:agentic)
    end
  end
end

RSpec.configure do |config|
  config.example_status_persistence_file_path = '.rspec_status'
  config.disable_monkey_patching!
  config.expect_with(:rspec) { |c| c.syntax = :expect }
end
