module Billing
  class BillSubscriptionJob
    include Sidekiq::Job

    # Retried with backoff; BillSubscription is idempotent, so a retry after
    # a partial failure (the transaction rolled back) starts clean.
    sidekiq_options queue: "billing", retry: 8

    def perform(subscription_id, today)
      BillSubscription.call(subscription_id, today: Date.iso8601(today))
    end
  end
end
