# API access, idempotent requests, outgoing webhooks (transactional outbox),
# accounting exports and the payment-matching assistant.
class CreatePlatform < ActiveRecord::Migration[8.1]
  def change
    create_table :api_keys do |t|
      t.string  :name, null: false
      t.string  :token_digest, null: false
      t.boolean :active, null: false, default: true
      t.integer :rate_limit_per_minute, null: false, default: 600
      t.timestamps
    end
    add_index :api_keys, :token_digest, unique: true

    # Stored responses for Idempotency-Key: the unique index doubles as the
    # lock (a concurrent duplicate waits on it, then replays the response).
    create_table :idempotency_records do |t|
      t.references :api_key, null: false, foreign_key: true, index: false
      t.string  :key, null: false
      t.string  :request_method, null: false
      t.string  :request_path, null: false
      t.string  :fingerprint, null: false
      t.integer :response_status
      t.string  :response_content_type
      t.text    :response_body # verbatim, so a replay is byte-identical
      t.timestamps
    end
    add_index :idempotency_records, %i[api_key_id key], unique: true
    add_index :idempotency_records, :created_at

    create_table :webhook_endpoints do |t|
      t.string   :url, null: false
      t.string   :secret, null: false
      # During a rotation both secrets sign deliveries until the old one expires.
      t.string   :previous_secret
      t.datetime :previous_secret_expires_at
      t.string   :event_types, array: true, null: false, default: []
      t.boolean  :active, null: false, default: true
      t.timestamps
    end

    create_table :outbox_events do |t|
      t.string :event_type, null: false
      t.string :aggregate_type, null: false
      t.bigint :aggregate_id, null: false
      t.jsonb  :payload, null: false
      t.datetime :created_at, null: false
      t.datetime :dispatched_at
    end
    add_index :outbox_events, :id, where: "dispatched_at IS NULL", name: "index_outbox_events_pending"

    create_table :webhook_deliveries do |t|
      t.references :outbox_event, null: false, foreign_key: true, index: false
      t.references :webhook_endpoint, null: false, foreign_key: true
      t.string  :status, null: false, default: "pending"
      t.integer :attempts, null: false, default: 0
      t.integer :last_response_status
      t.text    :last_error
      t.datetime :delivered_at
      t.timestamps
    end
    add_index :webhook_deliveries, %i[outbox_event_id webhook_endpoint_id], unique: true
    add_check_constraint :webhook_deliveries, "status IN ('pending', 'delivered', 'dead')",
                         name: "webhook_deliveries_status_valid"

    create_table :accounting_exports do |t|
      t.date    :month, null: false
      t.string  :file_name, null: false
      t.string  :checksum, null: false
      t.integer :rows_count, null: false
      t.datetime :uploaded_at, null: false
      t.timestamps
    end
    add_index :accounting_exports, :month, unique: true

    # Names a customer pays under ("ACME SAS", "Acme Software S.A.S.",
    # an IBAN): learned from every confirmed match, searched by similarity.
    create_table :payer_aliases do |t|
      t.references :customer, null: false, foreign_key: true, index: false
      t.string :alias, null: false
      t.string :normalized, null: false
      t.string :source, null: false
      t.vector :embedding, limit: 256, null: false
      t.timestamps
    end
    add_index :payer_aliases, %i[customer_id normalized], unique: true
    add_index :payer_aliases, :embedding, using: :hnsw, opclass: :vector_cosine_ops

    create_table :match_suggestions do |t|
      t.references :payment, null: false, foreign_key: true
      t.string  :status, null: false, default: "pending"
      t.string  :model, null: false
      t.string  :prompt_version, null: false
      t.jsonb   :candidates, null: false, default: []
      t.jsonb   :suggestion
      t.jsonb   :validation_errors, null: false, default: []
      t.integer :input_tokens, null: false, default: 0
      t.integer :output_tokens, null: false, default: 0
      t.integer :duration_ms
      t.text    :error
      t.string  :decided_by
      t.datetime :decided_at
      t.timestamps
    end
    add_check_constraint :match_suggestions,
                         "status IN ('pending', 'proposed', 'no_match', 'invalid', 'refused', 'failed', " \
                         "'accepted', 'rejected')",
                         name: "match_suggestions_status_valid"
  end
end
