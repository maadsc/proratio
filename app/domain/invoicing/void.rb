module Invoicing
  # Cancels an unpaid invoice the only legal way: a credit note for its full
  # amount, with its own gapless number. The invoice row itself is not
  # edited (apart from its settlement columns) and stays in the books.
  class Void
    class NotVoidable < StandardError; end

    def self.call(...) = new(...).call

    def initialize(invoice, reason:, today: Date.current)
      @invoice = invoice
      @reason = reason
      @today = today
    end

    def call
      Invoice.transaction do
        @invoice.lock!
        check_voidable!
        sequence, number = Numbering.next!("CN", @today.year)
        credit_note = CreditNote.create!(
          invoice: @invoice, series: "CN", fiscal_year: @today.year, sequence_no: sequence, number:,
          subtotal_minor: @invoice.subtotal_minor, tax_minor: @invoice.tax_minor, total_minor: @invoice.total_minor,
          reason: @reason, issued_on: @today, created_at: Time.current
        )
        @invoice.update!(status: "void", amount_credited_minor: @invoice.total_minor, voided_at: Time.current)
        @invoice.payment_attempts.where(status: "scheduled").update_all(status: "skipped", updated_at: Time.current)
        Revenue::Recognize.reverse!(credit_note, today: @today)
        Webhooks::Outbox.publish!("invoice.voided", @invoice, Representations.invoice(@invoice))
        credit_note
      end
    end

    private

    def check_voidable!
      raise NotVoidable, "only open invoices can be voided (#{@invoice.number} is #{@invoice.status})" unless @invoice.status == "open"
      raise NotVoidable, "#{@invoice.number} has payments allocated: refund them first" if @invoice.amount_paid_minor.positive?
    end
  end
end
