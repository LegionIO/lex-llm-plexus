# frozen_string_literal: true

source 'https://rubygems.org'

gemspec

# Local companion checkouts only. No path or branch pins in the packaged gem.
{
  'legion-llm'      => '../../legion-llm',
  'legionio'        => '../../LegionIO',
  'lex-llm'         => '../lex-llm',
  'lex-lex'         => '../../extensions-framework/lex-lex',
  'lex-tasker'      => '../../extensions-framework/lex-tasker',
  'lex-conditioner' => '../../extensions-framework/lex-conditioner',
  'lex-transformer' => '../../extensions-framework/lex-transformer'
}.each do |name, relative|
  root = File.expand_path(".ci-dependencies/#{name}", __dir__)
  root = File.expand_path(relative, __dir__) unless File.file?(File.join(root, "#{name}.gemspec"))
  gem name, path: root if Dir.exist?(root) && File.file?(File.join(root, "#{name}.gemspec"))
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
