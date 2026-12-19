# frozen_string_literal: true

require 'bundler/setup'
require 'legion/logging'
require 'legion/settings'
require 'legion/extensions/core'

Legion::Settings.load
Legion::Logging.setup(log_file: File::NULL, level: 'fatal')

require 'legion/extensions/agentic/executive'

RSpec.configure do |config|
  config.example_status_persistence_file_path = '.rspec_status'
  config.disable_monkey_patching!
  config.expect_with(:rspec) { |c| c.syntax = :expect }
end
