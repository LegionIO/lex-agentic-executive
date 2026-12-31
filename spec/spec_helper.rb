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
        include Legion::Extensions::Helpers::Lex
      end

      class Once
        include Legion::Extensions::Helpers::Lex
      end
    end
  end
end

# The standalone actor specs use the host base declared above.
$LOADED_FEATURES << 'legion/extensions/actors/every'

Legion::Settings.load
Legion::Logging.setup(log_file: File::NULL, level: 'fatal')

require 'legion/extensions/agentic/executive'

RSpec.shared_context 'with Executive goal settings' do
  let(:policy) { {} }

  around do |example|
    Legion::Settings.with_overlay(extensions: { agentic: { executive: { goal_management: policy } } }) { example.run }
  end
end

RSpec.configure do |config|
  config.example_status_persistence_file_path = '.rspec_status'
  config.disable_monkey_patching!
  config.expect_with(:rspec) { |c| c.syntax = :expect }
end
