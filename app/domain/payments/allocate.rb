module Payments
  # Applies allocations of a payment to invoices. Every path that moves money
  # onto an invoice (automatic matching, card payments, manual and
  # AI-assisted reconciliation) goes through here.
  #
  # Concurrency: rows are locked in one global order, payment first, then
  # invoices by ascending id. Two payments settling the same invoices can wait
  # for each other but never deadlock. Amounts are re-read under the locks,
  # so a proposal computed earlier on stale data is re-checked, not trusted.
  # The CHECK constraints on payments and invoices are the last line: even a
  # bug here cannot over-allocate.
  class Allocate
    class Invalid < StandardError; end

    def self.call(...) = new(...).call

    # @param allocations [Array<#invoice_id, #amount_minor>]
    def initialize(payment, allocations, method:, by:, customer_id: nil, today: Date.current)
      @payment = payment
      @allocations = allocations
      @method = method
      @by = by
      @customer_id = customer_id
      @today = today
    end

    def call
      Payment.transaction do
        @payment.lock!
        invoices = Invoice.where(id: @allocations.map(&:invoice_id)).order(:id).lock.index_by(&:id)
        validate!(invoices)
        @allocations.each { |allocation| apply(allocation, invoices.fetch(allocation.invoice_id)) }
        settle_payment(invoices.values)
        PayerAliases.learn_from(@payment) if @payment.customer_id
        @payment
      end
    end

    private

    def validate!(invoices)
      raise Invalid, "nothing to allocate" if @allocations.empty?
      raise Invalid, "unknown invoice" if invoices.size != @allocations.map(&:invoice_id).uniq.size
      raise Invalid, "an invoice appears twice" if @allocations.map(&:invoice_id).uniq.size != @allocations.size

      total = @allocations.sum(&:amount_minor)
      raise Invalid, "allocations exceed what is left on the payment" if total > @payment.unallocated_minor

      customers = invoices.values.map(&:customer_id).uniq
      raise Invalid, "allocations span several customers" if customers.size > 1
      if @payment.customer_id && customers.first != @payment.customer_id
        raise Invalid, "payment belongs to another customer"
      end

      @allocations.each do |allocation|
        invoice = invoices.fetch(allocation.invoice_id)
        raise Invalid, "amounts must be positive" unless allocation.amount_minor.positive?
        raise Invalid, "#{invoice.number} is #{invoice.status}" unless invoice.status == "open"
        raise Invalid, "#{invoice.number} is in #{invoice.currency}" unless invoice.currency == @payment.currency
        raise Invalid, "#{invoice.number} has only #{invoice.amount_due_minor} due" if allocation.amount_minor > invoice.amount_due_minor
      end
    end

    def apply(allocation, invoice)
      PaymentAllocation.create!(payment: @payment, invoice:, amount_minor: allocation.amount_minor, method: @method,
                                allocated_by: @by, created_at: Time.current)
      invoice.amount_paid_minor += allocation.amount_minor
      return invoice.save! unless invoice.amount_due_minor.zero?

      invoice.update!(status: "paid", paid_at: Time.current)
      invoice.payment_attempts.where(status: "scheduled").update_all(status: "skipped", updated_at: Time.current)
      Webhooks::Outbox.publish!("invoice.paid", invoice, Representations.invoice(invoice))
    end

    def settle_payment(invoices)
      @payment.customer_id ||= @customer_id || invoices.first&.customer_id
      @payment.amount_allocated_minor += @allocations.sum(&:amount_minor)
      @payment.match_status = @payment.unallocated_minor.zero? ? "matched" : "partially_matched"
      @payment.matched_at = Time.current
      @payment.save!
      Dunning::Recover.call(invoices.map(&:subscription_id).compact.uniq)
    end
  end
end
