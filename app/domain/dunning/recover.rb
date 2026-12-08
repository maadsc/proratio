module Dunning
  # A past_due subscription becomes active again once none of its invoices
  # is overdue any more. Runs in the caller's transaction (after a payment).
  module Recover
    module_function

    def call(subscription_ids, today: Date.current)
      return if subscription_ids.empty?

      Subscription.where(id: subscription_ids, status: "past_due").find_each do |subscription|
        next if Invoice.open.where(subscription_id: subscription.id).where(due_on: ...today).exists?

        subscription.update!(status: "active")
        subscription.customer.bump_entitlements_version!
        Webhooks::Outbox.publish!("subscription.recovered", subscription, Representations.subscription(subscription))
      end
    end
  end
end
