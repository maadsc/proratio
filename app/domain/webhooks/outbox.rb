module Webhooks
  # Transactional outbox: the event row is written in the same transaction as
  # the business change, so an event exists if and only if the change was
  # committed. Delivery happens afterwards, from the row (DispatchJob), and is
  # retried until it succeeds: at-least-once, with a stable event id that
  # receivers use to ignore duplicates.
  module Outbox
    module_function

    def publish!(event_type, aggregate, payload)
      event = OutboxEvent.create!(event_type:, aggregate_type: aggregate.class.name, aggregate_id: aggregate.id,
                                  payload:, created_at: Time.current)
      # Enqueued only once the transaction has committed: a job must never
      # look for a row that does not exist yet (or never will).
      ActiveRecord.after_all_transactions_commit { DispatchJob.perform_async(event.id) }
      event
    end
  end
end
