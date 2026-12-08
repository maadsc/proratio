module Webhooks
  # Fans an outbox event out to the endpoints subscribed to it: one delivery
  # row (unique per event and endpoint, so a re-dispatch adds nothing) and
  # one delivery job each.
  class DispatchJob
    include Sidekiq::Job

    sidekiq_options queue: "default", retry: 5

    def perform(outbox_event_id)
      event = OutboxEvent.find_by(id: outbox_event_id)
      return if event.nil? || event.dispatched_at

      endpoints = WebhookEndpoint.active.select { |endpoint| endpoint.subscribed_to?(event.event_type) }
      if endpoints.any?
        WebhookDelivery.insert_all(
          endpoints.map { |e| { outbox_event_id: event.id, webhook_endpoint_id: e.id, created_at: Time.current, updated_at: Time.current } },
          unique_by: %i[outbox_event_id webhook_endpoint_id]
        )
      end
      event.update!(dispatched_at: Time.current)
      event.deliveries.where(status: "pending").pluck(:id).each { |id| DeliverJob.perform_async(id) }
    end
  end
end
