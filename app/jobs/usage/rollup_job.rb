module Usage
  class RollupJob
    include Sidekiq::Job

    sidekiq_options queue: "default", retry: 3

    # Two overlapping runs would only recompute the same hours twice; the
    # mutex just avoids that wasted work.
    def perform
      Infra::RedisMutex.with_lock("usage-rollup", ttl: 5.minutes) { Rollup.call(run_id: jid) }
    rescue Infra::RedisMutex::NotAcquired
      nil
    end
  end
end
