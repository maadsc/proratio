module Payments
  # Several of these can run in parallel (SKIP LOCKED queue in MatchRun).
  # When money-critical queues are falling behind, matching yields and comes
  # back later instead of competing for workers and DB connections.
  class MatchJob
    include Sidekiq::Job

    sidekiq_options queue: "default", retry: 3

    def perform
      if (queue = Infra::Backpressure.saturated_queue("critical" => 10.0))
        Infra::Instrumentation.instrument("backpressure.deferred", job: self.class.name, queue:)
        return self.class.perform_in(Infra::Backpressure.retry_delay)
      end

      MatchRun.call
    end
  end
end
