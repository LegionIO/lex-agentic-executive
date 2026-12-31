# frozen_string_literal: true

source 'https://rubygems.org'

gemspec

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
