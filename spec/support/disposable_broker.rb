# frozen_string_literal: true

require 'securerandom'
require 'socket'
require 'tmpdir'

# A test node with its own data, cookie, plugins, Erlang port mapper and three
# ephemeral loopback ports. No dependency on a machine's running RabbitMQ node.
class PlexusDisposableBroker
  HOST = '127.0.0.1'

  attr_reader :port, :user, :password

  def initialize(directory:, **)
    @directory = directory
    @user = "local_#{SecureRandom.hex(6)}"
    @password = SecureRandom.hex(24)
    sockets = Array.new(3) { TCPServer.new(HOST, 0) }
    @port, @distribution, @mapper = sockets.map { |socket| socket.local_address.ip_port }
    sockets.each(&:close)
  end

  def run
    write_config!
    mapper = spawn_child('epmd', '-address', HOST, '-port', @mapper.to_s)
    broker = spawn_child('rabbitmq-server')
    wait_for_broker!
    yield self
  ensure
    stop!(pid: broker) if broker
    stop!(pid: mapper) if mapper
  end

  private

  def write_config!
    File.write(File.join(@directory, 'enabled_plugins'), "[].\n")
    File.write(File.join(@directory, 'advanced.config'), "[{kernel,[{inet_dist_use_interface,{127,0,0,1}}]}].\n")
    File.write(File.join(@directory, 'rabbitmq.conf'), <<~CONFIG, perm: 0o600)
      listeners.tcp.1 = #{HOST}:#{port}
      default_user = #{user}
      default_pass = #{password}
      log.console = true
      log.console.level = info
    CONFIG
  end

  def environment
    {
      'PATH' => ENV.fetch('PATH'), 'HOME' => @directory, 'TMPDIR' => @directory, 'LANG' => 'en_US.UTF-8',
      'ERL_EPMD_ADDRESS' => HOST, 'ERL_EPMD_PORT' => @mapper.to_s,
      'ERL_CRASH_DUMP' => File.join(@directory, 'erl_crash.dump'),
      'RABBITMQ_NODENAME' => "#{user}@localhost",
      'RABBITMQ_CONF_ENV_FILE' => File.join(@directory, 'empty-env'),
      'RABBITMQ_CONFIG_FILE' => File.join(@directory, 'rabbitmq.conf'),
      'RABBITMQ_ADVANCED_CONFIG_FILE' => File.join(@directory, 'advanced.config'),
      'RABBITMQ_ENABLED_PLUGINS_FILE' => File.join(@directory, 'enabled_plugins'),
      'RABBITMQ_PLUGINS_EXPAND_DIR' => File.join(@directory, 'plugins'),
      'RABBITMQ_MNESIA_BASE' => File.join(@directory, 'data'),
      'RABBITMQ_LOG_BASE' => File.join(@directory, 'log'),
      'RABBITMQ_PID_FILE' => File.join(@directory, 'node.pid'),
      'RABBITMQ_NODE_IP_ADDRESS' => HOST, 'RABBITMQ_NODE_PORT' => port.to_s,
      'RABBITMQ_DIST_PORT' => @distribution.to_s,
      'RABBITMQ_SERVER_ADDITIONAL_ERL_ARGS' => '+S 2:2 +A 4 -start_epmd false -kernel inet_dist_use_interface {127,0,0,1}'
    }
  end

  def spawn_child(*argv)
    ::Process.spawn(environment, *argv, chdir: @directory, unsetenv_others: true, in: File::NULL,
                    out: File.join(@directory, "#{argv.first}.log"), err: %i[child out])
  end

  def wait_for_broker!
    log = File.join(@directory, 'rabbitmq-server.log')
    400.times do
      startup = File.read(log)
      raise 'the disposable RabbitMQ node failed to boot' if startup.include?('BOOT FAILED')
      return if startup.include?("started TCP listener on #{HOST}:#{port}") || startup.include?('Server startup complete')

      sleep 0.1
    end
    raise 'the isolated broker did not open its loopback listener'
  end

  def stop!(pid:)
    return if ::Process.waitpid(pid, ::Process::WNOHANG)

    ::Process.kill('TERM', pid)
    ::Process.waitpid(pid)
  end
end
