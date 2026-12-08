module Invoicing
  # Turns a draft into a legal invoice, in the caller's transaction:
  # totals and tax, gapless number, revenue schedule, first card attempt,
  # and the "invoice.finalized" event. After this the database refuses any
  # change to the invoice's content (trigger invoices_finalized_immutable).
  #
  # Tax is computed once on the invoice subtotal (not line by line, which
  # makes the printed total differ from the sum of rounded line taxes).
  # A negative subtotal (more credit than charges) is not refunded: it is
  # carried forward to the next invoice as a pending credit.
  class Finalize
    class NotDraft < StandardError; end

    PAYMENT_TERMS_DAYS = 14

    def self.call(...) = new(...).call

    def initialize(invoice, today: Date.current)
      @invoice = invoice
      @today = today
    end

    def call
      raise NotDraft, "invoice #{@invoice.id} is #{@invoice.status}" unless @invoice.status == "draft"

      Infra::Instrumentation.instrument("invoice.finalized", customer_id: @invoice.customer_id) do
        subtotal = carry_negative_balance(@invoice.lines.reload.sum(&:amount_minor))
        tax = tax_on(subtotal)
        sequence, number = Numbering.next!(@invoice.series, @today.year)
        total = subtotal + tax

        @invoice.update!(
          status: total.zero? ? "paid" : "open", number:, sequence_no: sequence, fiscal_year: @today.year,
          subtotal_minor: subtotal, tax_minor: tax, total_minor: total, issued_on: @today, due_on:,
          finalized_at: Time.current, paid_at: (Time.current if total.zero?)
        )
        Revenue::Recognize.invoice!(@invoice)
        schedule_card_payment if total.positive?
        Webhooks::Outbox.publish!("invoice.finalized", @invoice, Representations.invoice(@invoice))
        @invoice
      end
    end

    private

    def customer = @invoice.customer

    def due_on = customer.card_on_file? ? @today : @today + PAYMENT_TERMS_DAYS

    def tax_on(subtotal)
      return 0 unless subtotal.positive?

      (Rational(subtotal) * Rational(@invoice.tax_rate)).round(half: :up)
    end

    def carry_negative_balance(subtotal)
      return subtotal unless subtotal.negative?

      credit = -subtotal
      @invoice.lines.create!(position: @invoice.lines.size + 1, kind: "credit_carried_forward",
                             description: "Credit carried forward to the next invoice", amount_minor: credit)
      PendingItem.create!(customer_id: @invoice.customer_id, subscription_id: @invoice.subscription_id,
                          kind: "credit_carried_forward", description: "Credit carried forward",
                          amount_minor: -credit, currency: @invoice.currency, source_key: "carry:invoice:#{@invoice.id}",
                          created_at: Time.current)
      0
    end

    def schedule_card_payment
      return unless customer.card_on_file?

      attempt = PaymentAttempt.create!(invoice: @invoice, attempt_no: 1, scheduled_for: Time.current)
      ActiveRecord.after_all_transactions_commit { Dunning::AttemptJob.perform_async(attempt.id) }
    end
  end
end
