# frozen_string_literal: true

source 'https://rubygems.org'

gemspec

# The normal CI companion mechanism supplies an immutable, qualified Cache SDK.
cache_sdk = File.expand_path('.ci-dependencies/legion-cache', __dir__)
gem 'legion-cache', path: cache_sdk, require: false if File.file?(File.join(cache_sdk, 'legion-cache.gemspec'))

# Local development uses the sibling gems. CI resolves their published versions.
{
  'legion-data'         => '../../legion-data',
  'lex-agentic-defense' => '../lex-agentic-defense',
  'lex-mesh'            => '../../extensions/lex-mesh',
  'lex-privatecore'     => '../../extensions/lex-privatecore'
}.each do |name, path|
  gem name, path: path, require: false if File.directory?(File.expand_path(path, __dir__))
end

gem 'rubocop-legion'
