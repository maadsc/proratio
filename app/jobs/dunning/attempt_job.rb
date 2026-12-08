module Dunning
  class AttemptJob
    include Sidekiq::Job

    # Safe to retry: the PSP deduplicates on "attempt:<id>".
    sidekiq_options queue: "critical", retry: 5

    def perform(attempt_id)
      Attempt.call(attempt_id)
    end
  end
end
