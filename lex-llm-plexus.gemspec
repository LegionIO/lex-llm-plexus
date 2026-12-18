# frozen_string_literal: true

require File.expand_path('lib/legion/extensions/llm/plexus/version', __dir__)

Gem::Specification.new do |spec|
  spec.name          = 'lex-llm-plexus'
  spec.version       = Legion::Extensions::Llm::Plexus::VERSION
  spec.authors       = ['LegionIO']
  spec.summary       = 'LegionIO cross-lineage model-to-model orchestration extension'
  spec.description   = 'Run bounded, role-inverted conversations and compare shared histories across ' \
                       'model routes through the LegionIO inference pipeline.'
  spec.homepage      = 'https://github.com/LegionIO/lex-llm-plexus'
  spec.license       = 'MIT'
  spec.required_ruby_version = '>= 3.4'

  spec.metadata['homepage_uri'] = spec.homepage
  spec.metadata['source_code_uri'] = "#{spec.homepage}/tree/main/lib"
  spec.metadata['documentation_uri'] = "#{spec.homepage}/blob/main/README.md"
  spec.metadata['changelog_uri'] = "#{spec.homepage}/blob/main/CHANGELOG.md"
  spec.metadata['bug_tracker_uri'] = "#{spec.homepage}/issues"
  spec.metadata['rubygems_mfa_required'] = 'true'

  # Keep the local research documents and run output out of the package.
  spec.files = Dir.glob('lib/**/*.rb', base: __dir__).sort + %w[config/turn_relationship.json README.md CHANGELOG.md LICENSE]
  spec.require_paths = ['lib']

  spec.add_dependency 'legion-data', '>= 1.11.0'
  spec.add_dependency 'legionio', '>= 1.9.54'
  spec.add_dependency 'legion-json', '>= 1.2.1'
  spec.add_dependency 'legion-llm', '>= 0.16.40'
  spec.add_dependency 'legion-logging', '>= 1.3.2'
  spec.add_dependency 'legion-settings', '>= 1.4.5'
  spec.add_dependency 'legion-transport', '>= 1.4.32'
  spec.add_dependency 'lex-conditioner', '>= 0.4.0'
  spec.add_dependency 'lex-lex', '>= 0.3.7'
  spec.add_dependency 'lex-llm', '>= 0.8.10'
  spec.add_dependency 'lex-tasker', '>= 0.4.0'
  spec.add_dependency 'lex-transformer', '>= 0.4.0'
end
