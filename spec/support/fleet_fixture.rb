# frozen_string_literal: true

require 'securerandom'
require 'legion/crypt'
require 'legion/llm/fleet'
require 'legion/transport/connection'
require 'legion/extensions/llm/transport/exchanges/fleet'

# A provider and reply inbox on the test transport. No application broker
# is used. Signing and validation use the regular Fleet protocol.
class PlexusFleetFixture
  FIELDS = %i[protocol_version request_id correlation_id operation provider provider_instance model
              execution_contract offering_id].freeze

  attr_reader :requests, :replies

  def self.settings
    {
      crypt:      { cluster_secret: SecureRandom.hex(32) },
      llm:        { fleet: { dispatch: { enabled: true, require_auth: true, timeouts: { chat: 2 } } } },
      extensions: { llm: { fleet: { compliance: { encrypt_fleet: false }, responder: { require_auth: true } } } }
    }
  end

  def self.open(provider:, broker: nil, **)
    # AMQP workers run on separate threads with process-level test settings.
    Legion::Settings.with_overlay(broker ? {} : settings) do
      fixture = new(provider: provider, broker: broker)
      fixture.subscribe
      yield fixture
    ensure
      fixture&.close
    end
  end

  def initialize(provider:, broker:, **)
    session = Legion::Transport::Connection.session
    if broker
      config = Legion::Settings[:transport][:connection]
      unless broker.is_a?(PlexusDisposableBroker) && config[:host] == PlexusDisposableBroker::HOST && config[:port] == broker.port &&
             session.open? && session.port == broker.port
        raise 'requires the disposable test broker'
      end
    elsif !Legion::Transport::Connection.lite_mode? || !session.is_a?(Legion::Transport::InProcess::Session) || !session.open?
      raise 'requires the Lite test pipeline'
    end

    @provider = provider
    @requests = []
    @replies = []
    @channel = session.create_channel
  end

  def subscribe
    @worker = Legion::Transport::Queue.new("plexus.fleet.#{SecureRandom.hex(8)}", channel: @channel)
    @worker.bind(Legion::Extensions::Llm::Transport::Exchanges::Fleet.new(channel: @channel), routing_key: 'llm.fleet.#')
    @worker.subscribe(manual_ack: false) do |delivery, properties, body|
      request = Legion::JSON.load(body)
      @requests << request.slice(*FIELDS).merge(
        type: properties.type, routing_key: delivery.routing_key, signed: request[:signed_token].to_s.count('.') == 2
      )
      Legion::Extensions::Llm::Fleet::ProviderResponder.call(payload: request, provider_family: @provider)
    end

    # Feed the framework's normal correlated reply handler on the test session.
    @inbox = Legion::Transport::Queue.new(Legion::LLM::Fleet::ReplyDispatcher.agent_queue_name, channel: @channel)
    @inbox.subscribe(manual_ack: false) do |_delivery, properties, body|
      response = Legion::JSON.load(body)
      @replies << response.slice(*FIELDS).merge(type: properties.type)
      Legion::LLM::Fleet::ReplyDispatcher.handle_delivery(body, correlation_id: properties.correlation_id, type: properties.type)
    end
  end

  def close
    @worker&.delete
    @inbox&.delete
    @channel.close
  end
end
