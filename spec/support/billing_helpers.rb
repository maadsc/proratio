module BillingHelpers
  def subscribe(customer, plan, start_on:, quantity: 1)
    Subscriptions::Create.call(customer:, plan:, quantity:, start_on:)
  end

  def money(amount, currency = "EUR") = Money.parse(amount, currency)

  def usage(customer, quantity, at:, feature: "api_calls", key: SecureRandom.uuid)
    { customer_id: customer.id, feature_key: feature, quantity:, occurred_at: at.iso8601, idempotency_key: key }
  end

  def ingest(*events, now:)
    Usage::Ingest.call(events, now:)
  end

  def open_invoice_for(customer, amount, issued_on: Date.new(2026, 3, 1))
    Invoice.transaction do
      invoice = Invoice.create!(customer:, currency: customer.currency, tax_rate: 0)
      invoice.lines.create!(position: 1, kind: "adjustment", description: "Services", amount_minor: money(amount, customer.currency).minor)
      Invoicing::Finalize.call(invoice, today: issued_on)
    end
  end

  def bank_payment(amount, currency: "EUR", **attributes)
    create(:payment, currency:, amount_minor: money(amount, currency).minor, **attributes)
  end
end
