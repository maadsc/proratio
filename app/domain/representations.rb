# Public JSON shapes, shared by the API and the webhook payloads so that a
# client sees the same object whichever way it arrives. Amounts are integer
# minor units plus currency (like most payment APIs): no decimal parsing on
# the client side, no float in transit.
module Representations
  module_function

  def customer(customer)
    {
      id: customer.external_ref, object: "customer", name: customer.name, email: customer.email,
      currency: customer.currency, country: customer.country, tax_rate: customer.tax_rate.to_s("F"),
      payment_reference: customer.payment_reference, created_at: customer.created_at.iso8601
    }
  end

  def subscription(subscription)
    {
      id: subscription.id, object: "subscription", customer: subscription.customer.external_ref,
      plan: subscription.plan.code, quantity: subscription.quantity, status: subscription.status,
      current_period_start: subscription.current_period_start.iso8601,
      current_period_end: subscription.current_period_end.iso8601,
      cancel_at_period_end: subscription.cancel_at_period_end
    }
  end

  def invoice(invoice)
    {
      id: invoice.id, object: "invoice", number: invoice.number, status: invoice.status,
      customer: invoice.customer.external_ref, currency: invoice.currency,
      subtotal: invoice.subtotal_minor, tax: invoice.tax_minor, total: invoice.total_minor,
      amount_paid: invoice.amount_paid_minor, amount_credited: invoice.amount_credited_minor,
      amount_due: invoice.amount_due_minor, tax_rate: invoice.tax_rate.to_s("F"),
      period_start: invoice.period_start&.iso8601, period_end: invoice.period_end&.iso8601,
      issued_on: invoice.issued_on&.iso8601, due_on: invoice.due_on&.iso8601,
      lines: invoice.lines.map { |line| invoice_line(line) }
    }
  end

  def invoice_line(line)
    {
      kind: line.kind, description: line.description, quantity: line.quantity.to_s("F"),
      unit_amount: line.unit_amount&.to_s("F"), amount: line.amount_minor, feature: line.feature_key,
      period_start: line.period_start&.iso8601, period_end: line.period_end&.iso8601
    }.compact
  end

  def payment(payment)
    {
      id: payment.id, object: "payment", source: payment.source, amount: payment.amount_minor,
      currency: payment.currency, received_on: payment.received_on.iso8601,
      amount_allocated: payment.amount_allocated_minor, match_status: payment.match_status,
      customer: payment.customer&.external_ref
    }
  end
end
