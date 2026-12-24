# frozen_string_literal: true

source 'https://rubygems.org'

gemspec

# Local companion checkouts only. No path or branch pins in the packaged gem.
sources = {
  'legion-llm'      => '../../legion-llm',
  'legionio'        => '../../LegionIO',
  'lex-llm'         => '../lex-llm',
  'lex-lex'         => '../../extensions-framework/lex-lex',
  'lex-node'        => '../../extensions-framework/lex-node',
  'lex-tasker'      => '../../extensions-framework/lex-tasker',
  'lex-conditioner' => '../../extensions-framework/lex-conditioner',
  'lex-transformer' => '../../extensions-framework/lex-transformer'
}

# Use the CI set together. On a workstation, an older standalone
# host snapshot must not take precedence over a sibling checkout.
companions = File.expand_path('.ci-dependencies', __dir__)
staged = File.file?(File.join(companions, 'legion-gaia', 'legion-gaia.gemspec'))
{
  '../..'                    => %w[legion-data legion-gaia legion-mcp legion-apollo legion-transport],
  '../../extensions'         => %w[lex-apollo lex-knowledge lex-mesh lex-privatecore],
  '../../extensions-agentic' => %w[
    lex-agentic-affect lex-agentic-attention lex-agentic-defense lex-agentic-executive
    lex-agentic-homeostasis lex-agentic-imagination lex-agentic-inference lex-agentic-integration
    lex-agentic-language lex-agentic-learning lex-agentic-memory lex-agentic-self lex-agentic-social
    lex-coldstart lex-extinction lex-mind-growth lex-synapse lex-tick
  ]
}.each do |directory, names|
  names.each { |name| sources[name] ||= File.join(directory, name) }
end

framework = { 'lex-lex' => '0.3.7', 'lex-tasker' => '0.4.1', 'lex-conditioner' => '0.4.0', 'lex-transformer' => '0.4.0' }
sources.each do |name, relative|
  root = staged ? File.join(companions, name) : File.expand_path(relative, __dir__)
  if File.file?(File.join(root, "#{name}.gemspec"))
    gem name, path: root
  elsif framework.key?(name)
    gem name, ">= #{framework.fetch(name)}", group: :development
  end
end

group :development do
  gem 'bundler', '>= 2.0'
  gem 'legion-rbac'
  gem 'rake', '>= 13.0'
  gem 'rspec', '~> 3.12'
  gem 'rubocop', '>= 1.0'
  gem 'rubocop-legion', '~> 0.1'
  gem 'rubocop-rake', '>= 0.6'
  gem 'rubocop-rspec'
  gem 'sqlite3'
end
