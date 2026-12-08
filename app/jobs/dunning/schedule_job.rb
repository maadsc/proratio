module Dunning
  class ScheduleJob
    include Sidekiq::Job

    sidekiq_options queue: "critical", retry: 3

    def perform
      ids = PaymentAttempt.where(status: "scheduled", scheduled_for: ..Time.current).pluck(:id)
      Sidekiq::Client.push_bulk("class" => AttemptJob, "args" => ids.map { |id| [ id ] }) if ids.any?
    end
  end
end
