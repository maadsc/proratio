module Payments
  # A card charge confirmed by the PSP, either synchronously (dunning
  # attempt) or later by webhook. The PSP's charge id is unique in
  # `payments`, so whichever path arrives second finds the payment already
  # there and changes nothing.
  module RecordCardPayment
    module_function

    # @return [Payment]
    def call(invoice:, provider_ref:, amount:, received_on: Date.current)
      # Savepoint: a duplicate-key race must not abort a caller's transaction.
      Payment.transaction(requires_new: true) do
        # The invoice is locked first on every card path (dunning attempt and
        # PSP webhook), so both serialize on it instead of deadlocking on the
        # payment's unique key.
        invoice = Invoice.lock.find(invoice.id)
        payment = Payment.create_with(
          customer_id: invoice.customer_id, currency: amount.currency, amount_minor: amount.minor, received_on:,
          match_status: "unmatched"
        ).find_or_create_by!(source: "card", provider_ref:)
        next payment unless payment.amount_allocated_minor.zero?

        to_allocate = [ amount.minor, invoice.amount_due_minor ].min
        if invoice.status == "open" && to_allocate.positive?
          Allocate.call(payment, [ Matcher::Allocation.new(invoice_id: invoice.id, amount_minor: to_allocate) ],
                        method: "card", by: "psp")
        else
          payment.update!(match_status: "suspense") # paid twice: needs a refund decision
        end
        payment
      end
    rescue ActiveRecord::RecordNotUnique
      Payment.find_by!(source: "card", provider_ref:)
    end
  end
end
