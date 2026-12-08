module Payments
  class PollStatementsJob
    include Sidekiq::Job

    sidekiq_options queue: "critical", retry: 5

    # One poller at a time per inbox (efficiency lock: imports are idempotent
    # anyway, by checksum and bank reference).
    def perform
      Infra::RedisMutex.with_lock("bank-statements", ttl: 10.minutes) { PollStatements.call }
    rescue Infra::RedisMutex::NotAcquired
      nil
    end
  end
end
