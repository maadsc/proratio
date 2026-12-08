module Webhooks
  # Safety net of the outbox: an event whose dispatch job was lost (Redis
  # outage between COMMIT and enqueue, deploy at the wrong moment) is picked
  # up here after a minute. Dispatching is idempotent, so a race with the
  # regular path is harmless.
  class SweepJob
    include Sidekiq::Job

    sidekiq_options queue: "default", retry: 1

    def perform
      OutboxEvent.pending.where(created_at: ...1.minute.ago).order(:id).limit(1_000).pluck(:id).each do |id|
        DispatchJob.perform_async(id)
      end
    end
  end
end
