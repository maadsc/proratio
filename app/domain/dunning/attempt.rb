module Dunning
  # One card charge attempt for an open invoice.
  #
  # The network call to the PSP is made *outside* any database transaction
  # (never hold row locks while waiting on a third party). This is safe to
  # retry because the PSP deduplicates on our idempotency key: if the job
  # dies after the charge but before recording it, the retry gets the same
  # charge back and records it once.
  #
  # Schedule after the due date: day 0, 3, 7, 14. The first failure puts the
  # subscription past_due (access kept, see Entitlements); the last one marks
  # the invoice uncollectible and cancels the subscription.
  class Attempt
    RETRY_SCHEDULE_DAYS = [ 0, 3, 7, 14 ].freeze

    def self.call(...) = new(...).call

    def initialize(attempt_id, gateway: Psp::Gateway.current, now: Time.current)
      @attempt_id = attempt_id
      @gateway = gateway
      @now = now
    end

    def call
      attempt = PaymentAttempt.includes(invoice: :customer).find(@attempt_id)
      return :skipped unless attempt.status == "scheduled" && attempt.scheduled_for <= @now
      return skip(attempt) unless attempt.invoice.status == "open" && attempt.invoice.amount_due_minor.positive?

      invoice = attempt.invoice
      result = @gateway.charge(customer: invoice.customer, amount: invoice.money(:total_minor) - invoice.money(:amount_paid_minor),
                               idempotency_key: "attempt:#{attempt.id}")
      record(attempt.id, result)
    end

    private

    def skip(attempt)
      attempt.update!(status: "skipped")
      :skipped
    end

    # Lock order, shared with Payments::Allocate: invoice, then its attempts.
    def record(attempt_id, result)
      PaymentAttempt.transaction do
        Invoice.lock.find(PaymentAttempt.where(id: attempt_id).pick(:invoice_id))
        attempt = PaymentAttempt.lock.find(attempt_id)
        return :already_recorded unless attempt.status == "scheduled"

        attempt.update!(status: result.succeeded? ? "succeeded" : "failed", provider_ref: result.charge_id,
                        failure_code: result.failure_code, attempted_at: @now)
        if result.succeeded?
          invoice = attempt.invoice
          Payments::RecordCardPayment.call(invoice:, provider_ref: result.charge_id,
                                           amount: invoice.money(:total_minor) - invoice.money(:amount_paid_minor),
                                           received_on: @now.to_date)
          :succeeded
        else
          handle_failure(attempt)
          :failed
        end
      end
    end

    def handle_failure(attempt)
      invoice = attempt.invoice
      subscription = invoice.subscription
      next_offset = RETRY_SCHEDULE_DAYS[attempt.attempt_no]
      if next_offset
        PaymentAttempt.create!(invoice:, attempt_no: attempt.attempt_no + 1,
                               scheduled_for: (invoice.due_on + next_offset).in_time_zone.change(hour: 9))
        if subscription&.status == "active"
          subscription.update!(status: "past_due")
          Webhooks::Outbox.publish!("subscription.past_due", subscription, Representations.subscription(subscription))
        end
      else
        invoice.update!(status: "uncollectible")
        Webhooks::Outbox.publish!("invoice.uncollectible", invoice, Representations.invoice(invoice))
        if subscription&.live?
          subscription.update!(status: "canceled", canceled_at: Time.current)
          subscription.customer.bump_entitlements_version!
          Webhooks::Outbox.publish!("subscription.canceled", subscription, Representations.subscription(subscription))
        end
      end
    end
  end
end
