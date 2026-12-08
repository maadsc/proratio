module Billing
  # Hourly: fans out one job per subscription whose period has ended. The
  # read uses the partial index on billable subscriptions; the jobs are
  # pushed in bulk (one Redis round trip per 1 000). Each job is idempotent,
  # so an overlap between two runs costs a little work and nothing else.
  class RunJob
    include Sidekiq::Job

    sidekiq_options queue: "billing", retry: 3

    def perform
      today = Date.current
      Subscription.billable.where(current_period_end: ..today).in_batches(of: 1_000) do |batch|
        ids = batch.pluck(:id)
        Sidekiq::Client.push_bulk("class" => BillSubscriptionJob, "args" => ids.map { |id| [ id, today.iso8601 ] })
      end
    end
  end
end
