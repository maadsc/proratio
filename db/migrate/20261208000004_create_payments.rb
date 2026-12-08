# Money coming in: card payments confirmed by the payment provider (PSP) and
# bank transfers read from camt.053 statements, then allocated to invoices.
class CreatePayments < ActiveRecord::Migration[8.1]
  def change
    create_table :bank_statements do |t|
      t.string :account_iban, null: false
      t.string :statement_ref, null: false
      t.string :file_name, null: false
      t.string :checksum, null: false # of the file's bytes
      t.string :content_digest, null: false # of its balances and entries
      t.string :currency, null: false, limit: 3
      t.bigint :opening_balance_minor, null: false
      t.bigint :closing_balance_minor, null: false
      t.date   :booked_from, null: false
      t.date   :booked_to, null: false
      t.integer :entries_count, null: false
      t.datetime :created_at, null: false
    end
    add_index :bank_statements, %i[account_iban statement_ref], unique: true
    add_index :bank_statements, :checksum, unique: true

    create_table :payments do |t|
      t.references :customer, foreign_key: true # null until identified
      t.references :bank_statement, foreign_key: true
      t.string  :source, null: false
      t.string  :provider_ref, null: false
      t.string  :currency, null: false, limit: 3
      t.bigint  :amount_minor, null: false
      t.date    :received_on, null: false
      t.string  :payer_name
      t.string  :payer_iban
      t.string  :remittance_info
      t.bigint  :amount_allocated_minor, null: false, default: 0
      t.string  :match_status, null: false, default: "unmatched"
      t.datetime :matched_at
      t.timestamps
    end
    add_index :payments, %i[source provider_ref], unique: true
    # The matching workers' queue (FOR UPDATE SKIP LOCKED).
    add_index :payments, :id, where: "match_status = 'unmatched'", name: "index_payments_to_match"
    add_index :payments, :match_status
    add_check_constraint :payments, "source IN ('card', 'bank_transfer')", name: "payments_source_valid"
    add_check_constraint :payments, "amount_minor > 0", name: "payments_amount_positive"
    add_check_constraint :payments, "amount_allocated_minor BETWEEN 0 AND amount_minor",
                         name: "payments_allocation_bounded"
    add_check_constraint :payments,
                         "match_status IN ('unmatched', 'matched', 'partially_matched', 'suspense')",
                         name: "payments_match_status_valid"
    add_check_constraint :payments, "(match_status = 'matched') = (amount_allocated_minor = amount_minor)",
                         name: "payments_matched_means_allocated"

    create_table :payment_allocations do |t|
      t.references :payment, null: false, foreign_key: true
      t.references :invoice, null: false, foreign_key: true
      t.bigint :amount_minor, null: false
      t.string :method, null: false
      t.string :allocated_by, null: false
      t.datetime :created_at, null: false
    end
    add_check_constraint :payment_allocations, "amount_minor > 0", name: "payment_allocations_positive"
    add_check_constraint :payment_allocations,
                         "method IN ('card', 'reference', 'exact_amount', 'combination', 'oldest_first', 'manual', " \
                         "'ai_assisted')",
                         name: "payment_allocations_method_valid"

    create_table :payment_attempts do |t|
      t.references :invoice, null: false, foreign_key: true, index: false
      t.integer  :attempt_no, null: false
      t.datetime :scheduled_for, null: false
      t.string   :status, null: false, default: "scheduled"
      t.string   :provider_ref
      t.string   :failure_code
      t.datetime :attempted_at
      t.timestamps
    end
    add_index :payment_attempts, %i[invoice_id attempt_no], unique: true
    add_index :payment_attempts, :scheduled_for, where: "status = 'scheduled'", name: "index_payment_attempts_due"
    add_check_constraint :payment_attempts, "status IN ('scheduled', 'succeeded', 'failed', 'skipped')",
                         name: "payment_attempts_status_valid"

    # Inbound PSP webhooks: the unique key turns a redelivery into a no-op.
    create_table :inbound_events do |t|
      t.string :provider, null: false
      t.string :external_id, null: false
      t.string :event_type, null: false
      t.jsonb  :payload, null: false
      t.string :status, null: false, default: "received"
      t.text   :error
      t.datetime :processed_at
      t.timestamps
    end
    add_index :inbound_events, %i[provider external_id], unique: true
    add_index :inbound_events, :status, where: "status <> 'processed'"

    reversible do |dir|
      dir.up do
        execute <<~SQL
          CREATE TRIGGER payment_allocations_append_only BEFORE UPDATE OR DELETE ON payment_allocations
            FOR EACH ROW EXECUTE FUNCTION forbid_mutation();
        SQL
      end
      dir.down { execute "DROP TRIGGER payment_allocations_append_only ON payment_allocations" }
    end
  end
end
