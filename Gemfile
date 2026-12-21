# frozen_string_literal: true

source 'https://rubygems.org'

gemspec

# Pull request checks use the same sibling gems at pinned revisions.
companions = File.expand_path('.ci-dependencies', __dir__)

{
  'legion-data'         => '../../legion-data',
  'lex-agentic-defense' => '../lex-agentic-defense',
  'lex-mesh'            => '../../extensions/lex-mesh',
  'lex-privatecore'     => '../../extensions/lex-privatecore'
}.each do |name, sibling|
  path = File.directory?(companions) ? File.join(companions, name) : sibling
  gem name, path: path, require: false if File.directory?(File.expand_path(path, __dir__))
end

gem 'rubocop-legion'
