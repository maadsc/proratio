module Usage
  # Prices metered usage for a billing period, from usage_events (the source
  # of truth; the rollups are only a cache for dashboards).
  #
  # Late events: an event can arrive after its period was invoiced (offline
  # devices, client retries). With tiered prices, its cost depends on the
  # period's *total*, so it cannot be priced alone. The next invoice re-rates
  # the previous period: price(new total) - what was already billed, as a
  # separate "usage_rerate" line. One look-back period is enough because
  # ingestion refuses events older than the re-rating window.
  class Rater
    Charge = Data.define(:feature_key, :unit_label, :quantity, :amount, :breakdown, :kind)

    def initialize(subscription)
      @subscription = subscription
      @customer = subscription.customer
      @currency = subscription.plan.currency
    end

    # @param period [Range<Date>] end exclusive, in UTC days
    # @return [Array<Charge>] one per metered feature with usage
    def charges_for(period)
      components.filter_map do |component|
        quantity = quantity(component.feature_key, period)
        next if quantity.zero?

        price = component.pricing.price(quantity, @currency)
        Charge.new(feature_key: component.feature_key, unit_label: component.unit_label, quantity:,
                   amount: price.amount, breakdown: price.breakdown, kind: "period")
      end
    end

    # @return [Array<Charge>] the differences for a period already invoiced
    def rerates_for(period)
      billed = UsageCharge.where(subscription_id: @subscription.id, period_start: period.begin)
                          .group(:feature_key)
                          .pluck(:feature_key, Arel.sql("SUM(quantity)"), Arel.sql("SUM(amount_minor)"))
                          .to_h { |feature, quantity, amount| [ feature, [ quantity.to_i, amount.to_i ] ] }
      components.filter_map do |component|
        billed_quantity, billed_amount = billed.fetch(component.feature_key, [ 0, 0 ])
        quantity = quantity(component.feature_key, period)
        next if quantity <= billed_quantity

        amount = component.pricing.price(quantity, @currency).amount - Money.new(billed_amount, @currency)
        Charge.new(feature_key: component.feature_key, unit_label: component.unit_label,
                   quantity: quantity - billed_quantity, amount:, breakdown: [], kind: "rerate")
      end
    end

    def quantity(feature_key, period)
      UsageEvent.where(customer_id: @customer.id, feature_key:)
                .where(occurred_at: utc(period.begin)...utc(period.end))
                .sum(:quantity)
    end

    private

    def components = @components ||= @subscription.plan.metered_components.to_a

    def utc(date) = Time.utc(date.year, date.month, date.day)
  end
end
