require "net/http"

module Webhooks
  # Delivers one event to one endpoint. Retries transient failures (network
  # errors, 408/425/429/5xx) with exponential backoff and jitter; any other
  # 4xx means the receiver rejected the message, so retrying would not help:
  # the delivery is marked dead at once and shows up in /metrics.
  class DeliverJob
    include Sidekiq::Job

    sidekiq_options queue: "default", retry: 12

    # ~15s, 30s, 1.5min, 4.5min ... ~6h, with jitter so retries spread out.
    sidekiq_retry_in { |count, _exception| ((count**4) + 15 + rand(10 * (count + 1))).to_i }

    sidekiq_retries_exhausted do |job, exception|
      WebhookDelivery.where(id: job["args"].first)
                     .update_all(status: "dead", last_error: exception.message.truncate(500), updated_at: Time.current)
    end

    class TransientError < StandardError; end

    RETRYABLE_STATUSES = [ 408, 425, 429 ].freeze
    NETWORK_ERRORS = [ Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, Net::HTTPBadResponse ].freeze

    def perform(delivery_id)
      delivery = WebhookDelivery.includes(:webhook_endpoint, :outbox_event).find_by(id: delivery_id)
      return if delivery.nil? || delivery.delivered? || delivery.dead?

      handle_response(delivery, post(delivery))
    rescue *NETWORK_ERRORS => e
      record_failure(delivery, nil, e.message)
      raise TransientError, e.message
    end

    private

    def post(delivery)
      endpoint = delivery.webhook_endpoint
      event = delivery.outbox_event
      body = { id: event.public_id, type: event.event_type, created: event.created_at.to_i, data: event.payload }.to_json
      uri = URI(endpoint.url)
      request = Net::HTTP::Post.new(uri, {
        "Content-Type" => "application/json",
        "User-Agent" => "Proratio-Webhooks/1.0",
        "Proratio-Event-Id" => event.public_id,
        "Proratio-Signature" => Signature.header(body, secrets: endpoint.signing_secrets)
      })
      request.body = body
      Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 5, read_timeout: 10) do |http|
        http.request(request).code.to_i
      end
    end

    def handle_response(delivery, code)
      if (200..299).cover?(code)
        delivery.update!(status: "delivered", attempts: delivery.attempts + 1, last_response_status: code,
                         last_error: nil, delivered_at: Time.current)
      elsif code >= 500 || RETRYABLE_STATUSES.include?(code)
        record_failure(delivery, code, "HTTP #{code}")
        raise TransientError, "HTTP #{code} from #{delivery.webhook_endpoint.url}"
      else
        delivery.update!(status: "dead", attempts: delivery.attempts + 1, last_response_status: code,
                         last_error: "rejected by receiver (HTTP #{code})")
      end
    end

    def record_failure(delivery, code, message)
      delivery&.update!(attempts: delivery.attempts + 1, last_response_status: code, last_error: message.to_s.truncate(500))
    end
  end
end
