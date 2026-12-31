# frozen_string_literal: true

source 'https://rubygems.org'

gemspec

# Local development uses the sibling gems. CI resolves their published versions.
data_sdk = File.expand_path('.ci-dependencies/legion-data', __dir__)
data_path = File.file?(File.join(data_sdk, 'legion-data.gemspec')) ? data_sdk : '../../legion-data'
{
  'legion-data'         => data_path,
  'lex-agentic-defense' => '../lex-agentic-defense',
  'lex-mesh'            => '../../extensions/lex-mesh',
  'lex-privatecore'     => '../../extensions/lex-privatecore'
}.each do |name, path|
  gem name, path: path, require: false if File.directory?(File.expand_path(path, __dir__))
end

gem 'rspec', '~> 3.13'
gem 'rubocop'
gem 'rubocop-legion'
gem 'rubocop-rspec'
