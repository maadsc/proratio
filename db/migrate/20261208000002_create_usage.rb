# Usage events are the largest table by far: append-only, written in bulk,
# read by (customer, feature, time range). It is range-partitioned by month
# so that a billing query only touches one or two partitions and old months
# can be detached and archived without a DELETE.
class CreateUsage < ActiveRecord::Migration[8.1]
  def up
    execute <<~SQL
      CREATE TABLE usage_events (
        id              bigint GENERATED ALWAYS AS IDENTITY,
        customer_id     bigint NOT NULL REFERENCES customers (id),
        feature_key     text NOT NULL,
        quantity        bigint NOT NULL CHECK (quantity > 0),
        occurred_at     timestamptz NOT NULL,
        idempotency_key text NOT NULL,
        received_at     timestamptz NOT NULL DEFAULT now(),
        PRIMARY KEY (id, occurred_at),
        -- A unique index on a partitioned table must include the partition
        -- key: a retried event carries the same key *and* the same timestamp.
        CONSTRAINT usage_events_idempotent UNIQUE (customer_id, idempotency_key, occurred_at)
      ) PARTITION BY RANGE (occurred_at);

      CREATE INDEX index_usage_events_rating ON usage_events (customer_id, feature_key, occurred_at);

      -- Catches anything outside the pre-created months instead of failing the insert.
      CREATE TABLE usage_events_default PARTITION OF usage_events DEFAULT;
    SQL

    # Two years of monthly partitions; Usage::PartitionMaintenanceJob keeps
    # creating them ahead of time after that.
    (Date.new(2026, 1, 1)..Date.new(2027, 12, 1)).select { |d| d.day == 1 }.each do |month|
      execute <<~SQL
        CREATE TABLE usage_events_#{month.strftime('%Y_%m')} PARTITION OF usage_events
          FOR VALUES FROM ('#{month}') TO ('#{month.next_month}');
      SQL
    end

    create_table :usage_rollups do |t|
      t.references :customer, null: false, foreign_key: true, index: false
      t.string   :feature_key, null: false
      t.datetime :hour, null: false
      t.bigint   :quantity, null: false
      t.datetime :updated_at, null: false
    end
    add_index :usage_rollups, %i[customer_id feature_key hour], unique: true

    # What was billed for each (subscription, feature, period). A late event
    # for a closed period produces a "rerate" row with the difference.
    create_table :usage_charges do |t|
      t.references :subscription, null: false, foreign_key: true, index: false
      t.string  :feature_key, null: false
      t.date    :period_start, null: false
      t.date    :period_end, null: false
      t.string  :kind, null: false
      t.bigint  :quantity, null: false
      t.bigint  :amount_minor, null: false
      t.bigint  :invoice_id
      t.datetime :rated_at, null: false
    end
    add_index :usage_charges, %i[subscription_id feature_key period_start]
    add_index :usage_charges, :invoice_id
    add_check_constraint :usage_charges, "kind IN ('period', 'rerate')", name: "usage_charges_kind_valid"
  end

  def down
    drop_table :usage_charges
    drop_table :usage_rollups
    execute "DROP TABLE usage_events CASCADE"
  end
end
