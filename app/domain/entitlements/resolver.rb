module Entitlements
  # What a customer may use right now. This is the hottest read in the system
  # (the customer's product calls it on every request), so it is cached.
  #
  # What is cached: the part that changes only with a subscription event
  # (plan, status, features, quotas). It is keyed by the customer's
  # entitlements_version, which every such event increments in its own
  # transaction: a change makes the old key unreachable at once, nothing is
  # ever deleted, and there is no window where a stale entry can be written
  # back after an invalidation. Old entries simply expire.
  #
  # What is not cached: usage counters, which move constantly; they come from
  # the hourly rollups (one indexed range read).
  #
  # race_condition_ttl: when a hot entry expires, one caller recomputes it
  # while the others keep getting the previous value for a few seconds,
  # instead of all of them hitting the database at once.
  module Resolver
    TTL = 12.hours

    module_function

    def call(customer)
      static = Rails.cache.fetch(cache_key(customer), expires_in: TTL, race_condition_ttl: 10.seconds) do
        Infra::Instrumentation.instrument("entitlements.computed", customer_id: customer.id) { compute(customer) }
      end
      static.merge("usage" => usage(customer, static))
    end

    def cache_key(customer) = "entitlements/v1/#{customer.id}/#{customer.entitlements_version}"

    def compute(customer)
      subscription = customer.live_subscription
      return { "active" => false, "status" => "none", "features" => {}, "quotas" => {} } unless subscription

      plan = subscription.plan
      {
        "active" => true, # past_due keeps access during dunning
        "status" => subscription.status, "plan" => plan.code, "seats" => subscription.quantity,
        "features" => plan.features,
        "quotas" => plan.metered_components.to_h { |c| [ c.feature_key, { "unit" => c.unit_label, "included" => included(c) } ] },
        "period_start" => subscription.current_period_start.iso8601,
        "period_end" => subscription.current_period_end.iso8601
      }
    end

    # Units covered by the free first tier (graduated pricing), if any.
    def included(component)
      first = component.pricing.tiers.first
      first.unit_amount.zero? && first.flat_amount_minor.zero? ? first.up_to : 0
    end

    def usage(customer, static)
      return {} unless static["active"]

      # Billing days are UTC days (like usage rating).
      start, finish = static.values_at("period_start", "period_end").map { |d| Date.iso8601(d).to_time(:utc) }
      static["quotas"].keys.index_with { |feature| Usage::Rollup.quantity(customer.id, feature, start...finish) }
    end
  end
end
