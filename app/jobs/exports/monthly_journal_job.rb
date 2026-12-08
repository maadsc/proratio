module Exports
  class MonthlyJournalJob
    include Sidekiq::Job

    sidekiq_options queue: "low", retry: 10

    # Defaults to the previous month (the cron runs on the 1st).
    def perform(month = nil)
      month = month ? Date.iso8601(month) : Date.current.prev_month
      MonthlyJournal.call(month)
    rescue MonthlyJournal::AlreadyExported
      nil
    end
  end
end
