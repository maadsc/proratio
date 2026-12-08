module Subscriptions
  # Cancels at the end of the paid period (no refund of time already paid
  # for). The last invoice still bills the period's metered usage.
  # `undo: true` withdraws a scheduled cancellation.
  class Cancel
    class Invalid < StandardError; end

    def self.call(...) = new(...).call

    def initialize(subscription, undo: false)
      @subscription = subscription
      @undo = undo
    end

    def call
      Subscription.transaction do
        @subscription.lock!
        raise Invalid, "subscription is already canceled" if @subscription.status == "canceled"
        return @subscription if @subscription.cancel_at_period_end == !@undo

        @subscription.update!(cancel_at_period_end: !@undo)
        SubscriptionChange.create!(subscription: @subscription, kind: @undo ? "reactivate" : "cancel",
                                   effective_on: @subscription.current_period_end, created_at: Time.current)
        Webhooks::Outbox.publish!("subscription.updated", @subscription, Representations.subscription(@subscription))
        @subscription
      end
    end
  end
end
