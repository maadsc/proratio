module Admin
  class DashboardController < ApplicationController
    def show
      @open_by_currency = Invoice.open.group(:currency)
                                 .sum(Arel.sql("total_minor - amount_paid_minor - amount_credited_minor"))
                                 .transform_values(&:to_i) # SUM(bigint) is numeric in PostgreSQL
      @overdue_count = Invoice.open.where(due_on: ...Date.current).count
      @live_subscriptions = Subscription.billable.count
      @past_due = Subscription.where(status: "past_due").count
      @to_reconcile = Payment.needing_attention.count
      @recent_invoices = Invoice.finalized.includes(:customer).order(id: :desc).limit(12)
      @violations = Rails.cache.fetch("invariants/last", expires_in: 5.minutes) { Invariants::Checker.call }
    end
  end
end
