module Subscriptions
  # Changes the plan and/or the number of seats in the middle of a period.
  # The difference is prorated to the day (Billing::Proration) and added to
  # the next invoice as two pending items: a credit for the unused part of
  # the old price, a charge for the rest of the period at the new price.
  #
  # `preview` runs the same computation without writing anything, so the
  # amount shown to the customer before they confirm is the amount billed.
  class Change
    class Invalid < StandardError; end

    Preview = Data.define(:proration, :new_plan, :new_quantity)

    def self.call(...) = new(...).call
    def self.preview(...) = new(...).preview

    def initialize(subscription, plan: nil, quantity: nil, effective_on: Date.current)
      @subscription = subscription
      @new_plan = plan || subscription.plan
      @new_quantity = quantity || subscription.quantity
      @effective_on = effective_on
    end

    def preview
      validate!
      Preview.new(proration: proration, new_plan: @new_plan, new_quantity: @new_quantity)
    end

    def call
      Subscription.transaction do
        @subscription.lock!
        validate!
        result = proration
        change = record_change
        add_pending_items(result, change)
        @subscription.update!(plan: @new_plan, quantity: @new_quantity)
        @subscription.customer.bump_entitlements_version!
        Webhooks::Outbox.publish!("subscription.updated", @subscription, Representations.subscription(@subscription))
        Preview.new(proration: result, new_plan: @new_plan, new_quantity: @new_quantity)
      end
    end

    private

    def validate!
      raise Invalid, "subscription is #{@subscription.status}" if @subscription.status == "canceled"
      raise Invalid, "quantity must be a positive integer" unless @new_quantity.is_a?(Integer) && @new_quantity.positive?
      raise Invalid, "plan #{@new_plan.code} is not available" unless @new_plan.active?
      raise Invalid, "nothing to change" if @new_plan == @subscription.plan && @new_quantity == @subscription.quantity
      # A different interval or currency would move the renewal date or mix
      # currencies on one invoice: that is a new subscription, not a change.
      if @new_plan.interval != @subscription.plan.interval || @new_plan.currency != @subscription.plan.currency
        raise Invalid, "plan #{@new_plan.code} has a different interval or currency"
      end
      unless @effective_on >= @subscription.current_period_start && @effective_on < @subscription.current_period_end
        raise Invalid, "changes take effect within the current period"
      end
    end

    def proration
      Billing::Proration.call(
        period: @subscription.current_period_start...@subscription.current_period_end,
        effective_on: @effective_on,
        old_amount: Money.new(@subscription.recurring_amount_minor, @subscription.plan.currency),
        new_amount: Money.new(@new_plan.unit_amount_minor * @new_quantity, @new_plan.currency)
      )
    end

    def record_change
      SubscriptionChange.create!(
        subscription: @subscription, kind: @new_plan == @subscription.plan ? "quantity_change" : "plan_change",
        from_plan_id: @subscription.plan_id, to_plan_id: @new_plan.id, from_quantity: @subscription.quantity,
        to_quantity: @new_quantity, effective_on: @effective_on, created_at: Time.current
      )
    end

    def add_pending_items(result, change)
      period_end = @subscription.current_period_end
      items = [
        [ "proration_credit", result.credit, "Unused time on #{label(@subscription.plan, @subscription.quantity)}" ],
        [ "proration_charge", result.charge, "Remaining time on #{label(@new_plan, @new_quantity)}" ]
      ]
      items.reject { |_, amount, _| amount.zero? }.each do |kind, amount, description|
        PendingItem.create!(
          customer_id: @subscription.customer_id, subscription: @subscription, kind:, amount_minor: amount.minor,
          currency: amount.currency, period_start: @effective_on, period_end:, created_at: Time.current,
          description: "#{description} (#{@effective_on.iso8601} to #{(period_end - 1).iso8601})",
          source_key: "change:#{change.id}:#{kind}"
        )
      end
    end

    def label(plan, quantity) = "#{plan.name} x #{quantity}"
  end
end
