# frozen_string_literal: true

require 'tmpdir'
# Background metering can outlive a fixture's settings overlay.
spec_home = Dir.mktmpdir('plexus-spec-')
owner_pid = Process.pid
ENV['HOME'] = spec_home
at_exit { FileUtils.remove_entry_secure(spec_home) if Process.pid == owner_pid && File.directory?(spec_home) }

ENV['LEGION_DNS_BOOTSTRAP'] = 'false'
ENV['LEGION_MODE'] = 'lite'

require 'bundler/setup'
require 'legion/logging'
Legion::Logging.setup(level: 'fatal', log_file: File::NULL, log_stdout: false, async: false, color: false)
require 'legion/settings'
require 'legion/extensions/core'
require 'legion/llm'
require 'legion/extensions/llm/plexus'

# The isolated fixtures start below the daemon's discovery phase.
Legion::Extensions::Llm::Plexus.extend(Legion::Extensions::Core)
Legion::Extensions::Llm::Plexus.build_settings
# These fixtures exercise the optional task graph with explicit turn counts.
Legion::Settings.loader.settings[:extensions][:llm][:plexus].merge!(task_chains: true, max_turns: 10, deathmatch_turns: 4)
