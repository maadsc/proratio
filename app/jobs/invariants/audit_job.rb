module Invariants
  # Hourly audit. A violation is an incident: it is reported to the error
  # tracker (Rails.error) with the offending rows, and logged as an event.
  class AuditJob
    include Sidekiq::Job

    sidekiq_options queue: "low", retry: 0

    class Violation < StandardError; end

    def perform
      violations = Checker.call
      Infra::Instrumentation.instrument("invariants.audited", violations: violations.keys)
      return if violations.empty?

      Rails.error.report(Violation.new("money invariants violated: #{violations.keys.join(', ')}"),
                         handled: true, severity: :error, context: { violations: violations.transform_values { |rows| rows.first(20) } })
    end
  end
end
