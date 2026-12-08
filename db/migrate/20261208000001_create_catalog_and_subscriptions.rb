# Plans, customers and subscriptions. Money is stored as integer minor units
# (cents, or yen) with an explicit ISO 4217 currency; only unit prices of
# metered features may carry sub-minor precision (e.g. 0.0004 EUR per call).
class CreateCatalogAndSubscriptions < ActiveRecord::Migration[8.1]
  def change
    enable_extension "btree_gist"
    enable_extension "vector"

    create_table :plans do |t|
      t.string  :code, null: false
      t.string  :name, null: false
      t.string  :currency, null: false, limit: 3
      t.string  :interval, null: false
      t.bigint  :unit_amount_minor, null: false # per seat and per interval
      t.jsonb   :features, null: false, default: {}
      t.boolean :active, null: false, default: true
      t.timestamps
    end
    add_index :plans, :code, unique: true
    add_check_constraint :plans, "interval IN ('month', 'year')", name: "plans_interval_valid"
    add_check_constraint :plans, "unit_amount_minor >= 0", name: "plans_amount_non_negative"
    add_check_constraint :plans, "currency ~ '^[A-Z]{3}$'", name: "plans_currency_iso"

    create_table :metered_components do |t|
      t.references :plan, null: false, foreign_key: true, index: false
      t.string :feature_key, null: false
      t.string :unit_label, null: false
      t.string :pricing_model, null: false
      # [{ "up_to": 1000 | null, "unit_amount": "0.002", "flat_amount_minor": 0 }, ...]
      t.jsonb  :tiers, null: false
      t.timestamps
    end
    add_index :metered_components, %i[plan_id feature_key], unique: true
    add_check_constraint :metered_components, "pricing_model IN ('graduated', 'volume')",
                         name: "metered_components_model_valid"
    add_check_constraint :metered_components, "jsonb_typeof(tiers) = 'array' AND jsonb_array_length(tiers) > 0",
                         name: "metered_components_tiers_present"

    create_table :customers do |t|
      t.string  :name, null: false
      t.string  :email, null: false
      t.string  :external_ref, null: false
      t.string  :currency, null: false, limit: 3
      t.string  :country, null: false, limit: 2
      t.decimal :tax_rate, precision: 5, scale: 4, null: false, default: 0
      # Short code customers put on bank transfers ("PRT-7K2Q9X").
      t.string  :payment_reference, null: false
      t.boolean :card_on_file, null: false, default: false
      # Bumped in the same transaction as any change to what the customer is
      # entitled to; it is the version part of the entitlements cache key.
      t.bigint  :entitlements_version, null: false, default: 0
      t.timestamps
    end
    add_index :customers, :external_ref, unique: true
    add_index :customers, :payment_reference, unique: true
    add_check_constraint :customers, "tax_rate >= 0 AND tax_rate < 1", name: "customers_tax_rate_range"
    add_check_constraint :customers, "currency ~ '^[A-Z]{3}$'", name: "customers_currency_iso"

    create_table :subscriptions do |t|
      t.references :customer, null: false, foreign_key: true, index: false
      t.references :plan, null: false, foreign_key: true
      t.integer  :quantity, null: false, default: 1
      t.string   :status, null: false, default: "active"
      # Day of month the subscription renews on (31 renews on the last day of
      # shorter months, then back on the 31st).
      t.integer  :billing_anchor_day, null: false
      t.date     :started_on, null: false
      t.date     :current_period_start, null: false
      t.date     :current_period_end, null: false # exclusive
      t.boolean  :cancel_at_period_end, null: false, default: false
      t.datetime :canceled_at
      t.integer  :lock_version, null: false, default: 0
      t.timestamps
    end
    # One live subscription per customer.
    add_index :subscriptions, :customer_id, unique: true, where: "status <> 'canceled'",
                                            name: "index_subscriptions_one_live_per_customer"
    add_index :subscriptions, :customer_id
    # The hourly billing run only ever reads subscriptions that are due.
    add_index :subscriptions, :current_period_end, where: "status IN ('active', 'past_due')",
                                                   name: "index_subscriptions_billable"
    add_check_constraint :subscriptions, "status IN ('active', 'past_due', 'canceled')", name: "subscriptions_status_valid"
    add_check_constraint :subscriptions, "quantity > 0", name: "subscriptions_quantity_positive"
    add_check_constraint :subscriptions, "billing_anchor_day BETWEEN 1 AND 31", name: "subscriptions_anchor_valid"
    add_check_constraint :subscriptions, "current_period_end > current_period_start", name: "subscriptions_period_valid"

    create_table :subscription_changes do |t|
      t.references :subscription, null: false, foreign_key: true
      t.string  :kind, null: false
      t.bigint  :from_plan_id
      t.bigint  :to_plan_id
      t.integer :from_quantity
      t.integer :to_quantity
      t.date    :effective_on, null: false
      t.datetime :created_at, null: false
    end
    add_check_constraint :subscription_changes, "kind IN ('plan_change', 'quantity_change', 'cancel', 'reactivate')",
                         name: "subscription_changes_kind_valid"

    # Amounts waiting for the next invoice: proration credits and charges,
    # carried-forward credit, manual adjustments. Each has a natural key so
    # that a retried request or job never adds the same item twice.
    create_table :pending_items do |t|
      t.references :customer, null: false, foreign_key: true, index: false
      t.references :subscription, foreign_key: true
      t.string  :kind, null: false
      t.string  :description, null: false
      t.bigint  :amount_minor, null: false
      t.string  :currency, null: false, limit: 3
      t.date    :period_start
      t.date    :period_end
      t.bigint  :invoice_id
      t.string  :source_key, null: false
      t.datetime :created_at, null: false
    end
    add_index :pending_items, :source_key, unique: true
    add_index :pending_items, :customer_id, where: "invoice_id IS NULL", name: "index_pending_items_uninvoiced"
    add_index :pending_items, :invoice_id
    add_check_constraint :pending_items, "amount_minor <> 0", name: "pending_items_amount_non_zero"
    add_check_constraint :pending_items,
                         "kind IN ('proration_credit', 'proration_charge', 'credit_carried_forward', 'adjustment')",
                         name: "pending_items_kind_valid"
  end
end
