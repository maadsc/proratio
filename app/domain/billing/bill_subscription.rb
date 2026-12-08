module Billing
  # Produces the invoice of a subscription at a period boundary:
  #
  #   - the next period's fee, billed in advance;
  #   - the closed period's metered usage, billed in arrears;
  #   - the re-rating of the period before it, if late events arrived;
  #   - the customer's pending items (proration, carried-forward credit).
  #
  # Then it moves the subscription to its next period (or cancels it if a
  # cancellation was scheduled) and finalizes the invoice, all in one
  # transaction. It is safe to run any number of times, concurrently:
  #   - the subscription row is locked, so two runs are serialized;
  #   - the second run finds the period already advanced and does nothing;
  #   - the invoice's billing_key is unique, and the exclusion constraint
  #     invoices_no_double_billing refuses two invoices for the same days.
  # If the billing run was down for a while, every missed boundary is billed,
  # oldest first, each on its own invoice.
  class BillSubscription
    def self.call(subscription_id, today: Date.current)
      invoices = []
      loop do
        invoice, more = new(subscription_id, today:).bill_next_boundary
        invoices << invoice if invoice
        break unless more
      end
      invoices
    end

    # First invoice, when the subscription starts (inside Subscriptions::Create).
    def self.initial!(subscription, today:)
      new(subscription.id, today:).bill_initial(subscription)
    end

    def initialize(subscription_id, today:)
      @subscription_id = subscription_id
      @today = today
    end

    # @return [Array(Invoice|nil, Boolean)] the invoice, and whether another
    #   boundary is already due
    def bill_next_boundary
      Subscription.transaction do
        subscription = Subscription.lock.find(@subscription_id)
        boundary = subscription.current_period_end
        return [ nil, false ] unless subscription.live? && boundary <= @today

        invoice = Infra::Instrumentation.instrument("subscription.billed", subscription_id: subscription.id) do
          renew(subscription, boundary)
        end
        [ invoice, subscription.live? && subscription.current_period_end <= @today ]
      end
    end

    def bill_initial(subscription)
      invoice = new_invoice(subscription, "sub:#{subscription.id}:#{subscription.current_period_start}",
                            subscription.current_period_start...subscription.current_period_end)
      lines = [ fee_line(subscription, subscription.current_period_start...subscription.current_period_end) ]
      persist(invoice, lines)
    end

    private

    def renew(subscription, boundary)
      closed = subscription.current_period_start...boundary
      canceling = subscription.cancel_at_period_end
      next_period = boundary...Calendar.next_boundary(boundary, anchor_day: subscription.billing_anchor_day,
                                                                interval: subscription.plan.interval)
      invoice = new_invoice(subscription, "sub:#{subscription.id}:#{boundary}", canceling ? nil : next_period)

      lines = usage_lines(subscription, closed)
      lines.concat(pending_lines(subscription, invoice))
      lines << fee_line(subscription, next_period) unless canceling

      advance(subscription, canceling, next_period)
      return if lines.empty? # a canceled subscription with nothing left to bill

      persist(invoice, lines)
    end

    def new_invoice(subscription, billing_key, period)
      Invoice.new(customer: subscription.customer, subscription:, currency: subscription.plan.currency,
                  tax_rate: subscription.customer.tax_rate, billing_key:, period_start: period&.begin,
                  period_end: period&.end)
    end

    def fee_line(subscription, period)
      plan = subscription.plan
      {
        kind: "subscription", description: "#{plan.name} (#{period.begin.iso8601} to #{(period.end - 1).iso8601})",
        quantity: subscription.quantity, unit_amount: plan.unit_price.to_d,
        amount_minor: plan.unit_amount_minor * subscription.quantity, period_start: period.begin, period_end: period.end
      }
    end

    def usage_lines(subscription, closed)
      rater = Usage::Rater.new(subscription)
      previous = previous_period(subscription, closed)
      @usage_charges = rater.charges_for(closed).map { |charge| [ charge, closed ] }
      @usage_charges += rater.rerates_for(previous).map { |charge| [ charge, previous ] } if previous

      @usage_charges.map do |charge, period|
        {
          kind: charge.kind == "rerate" ? "usage_rerate" : "usage",
          description: usage_description(charge, period), quantity: charge.quantity,
          amount_minor: charge.amount.minor, feature_key: charge.feature_key,
          period_start: period.begin, period_end: period.end
        }
      end
    end

    def usage_description(charge, period)
      text = "#{charge.quantity} #{charge.unit_label} (#{period.begin.iso8601} to #{(period.end - 1).iso8601})"
      charge.kind == "rerate" ? "Late usage: #{text}" : text
    end

    # The period before the one being closed, as billed in advance by an
    # earlier invoice (nil for the first period of a subscription).
    def previous_period(subscription, closed)
      start = Invoice.where(subscription_id: subscription.id, period_end: closed.begin).where.not(status: "void")
                     .pick(:period_start)
      start && (start...closed.begin)
    end

    def pending_lines(subscription, invoice)
      @pending_items = PendingItem.uninvoiced.where(customer_id: subscription.customer_id, currency: invoice.currency)
                                  .order(:id).lock.to_a
      @pending_items.map do |item|
        { kind: item.kind, description: item.description, quantity: 1, amount_minor: item.amount_minor,
          period_start: item.period_start, period_end: item.period_end }
      end
    end

    def advance(subscription, canceling, next_period)
      if canceling
        subscription.update!(status: "canceled", canceled_at: Time.current)
        subscription.customer.bump_entitlements_version!
        Webhooks::Outbox.publish!("subscription.canceled", subscription, Representations.subscription(subscription))
      else
        subscription.update!(current_period_start: next_period.begin, current_period_end: next_period.end)
      end
    end

    def persist(invoice, lines)
      invoice.save!
      lines.each_with_index { |line, index| invoice.lines.create!(line.merge(position: index + 1)) }
      PendingItem.where(id: (@pending_items || []).map(&:id)).update_all(invoice_id: invoice.id)
      (@usage_charges || []).each do |charge, period|
        UsageCharge.create!(subscription_id: invoice.subscription_id, feature_key: charge.feature_key,
                            period_start: period.begin, period_end: period.end, kind: charge.kind,
                            quantity: charge.quantity, amount_minor: charge.amount.minor, invoice:, rated_at: Time.current)
      end
      Invoicing::Finalize.call(invoice, today: @today)
    end
  end
end
