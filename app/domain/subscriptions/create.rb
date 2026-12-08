module Subscriptions
  # Starts a subscription and bills its first period in advance.
  class Create
    class Invalid < StandardError; end
    class AlreadySubscribed < StandardError; end

    def self.call(...) = new(...).call

    def initialize(customer:, plan:, quantity: 1, start_on: Date.current)
      @customer = customer
      @plan = plan
      @quantity = quantity
      @start_on = start_on
    end

    def call
      validate!
      Subscription.transaction do
        subscription = Subscription.create!(
          customer: @customer, plan: @plan, quantity: @quantity, status: "active",
          billing_anchor_day: @start_on.day, started_on: @start_on, current_period_start: @start_on,
          current_period_end: Billing::Calendar.next_boundary(@start_on, anchor_day: @start_on.day, interval: @plan.interval)
        )
        @customer.bump_entitlements_version!
        Billing::BillSubscription.initial!(subscription, today: @start_on)
        Webhooks::Outbox.publish!("subscription.created", subscription, Representations.subscription(subscription))
        subscription
      end
    rescue ActiveRecord::RecordNotUnique => e
      raise unless e.message.include?("index_subscriptions_one_live_per_customer")

      raise AlreadySubscribed, "#{@customer.external_ref} already has a live subscription"
    end

    private

    def validate!
      raise Invalid, "plan #{@plan.code} is not available" unless @plan.active?
      raise Invalid, "plan is billed in #{@plan.currency}, customer in #{@customer.currency}" if @plan.currency != @customer.currency
      raise Invalid, "quantity must be a positive integer" unless @quantity.is_a?(Integer) && @quantity.positive?
    end
  end
end
