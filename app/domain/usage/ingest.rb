module Usage
  # Bulk, idempotent ingestion of usage events (up to MAX_BATCH per call).
  #
  #  - One multi-row INSERT ... ON CONFLICT DO NOTHING per batch: a client
  #    that retries a batch after a timeout is billed once, and the request
  #    costs one round trip whatever its size.
  #  - Each event is validated on its own; bad events are reported by index
  #    and the good ones are still accepted (partial success).
  #  - Events too far in the past are refused: their billing period is
  #    closed and has already been re-rated (see Usage::Rater).
  #  - The hours that received events are flagged in Redis, for the rollup
  #    job to re-aggregate (see Usage::Rollup).
  class Ingest
    MAX_BATCH = 1_000
    FUTURE_TOLERANCE = 5.minutes
    FEATURE_KEY = /\A[a-z][a-z0-9_]{0,63}\z/
    DIRTY_HOURS_KEY = "proratio:usage:dirty_hours".freeze

    Result = Data.define(:accepted, :duplicates, :rejected)

    class BatchTooLarge < ArgumentError; end

    def self.call(...) = new(...).call

    # @param events [Array<Hash>] customer_id, feature_key, quantity, occurred_at, idempotency_key
    def initialize(events, now: Time.current)
      raise BatchTooLarge, "at most #{MAX_BATCH} events per request (got #{events.size})" if events.size > MAX_BATCH

      @events = events
      @now = now
    end

    def call
      rows = []
      rejected = []
      @events.each_with_index do |event, index|
        row = validate(event.to_h.symbolize_keys)
        row.is_a?(String) ? rejected << { index:, error: row } : rows << row
      end
      inserted = rows.empty? ? [] : insert(rows)
      mark_dirty(inserted)
      Infra::Instrumentation.instrument("usage.ingested", accepted: inserted.size,
                                                         duplicates: rows.size - inserted.size, rejected: rejected.size)
      Result.new(accepted: inserted.size, duplicates: rows.size - inserted.size, rejected:)
    end

    private

    def validate(event)
      occurred_at = parse_time(event[:occurred_at])
      quantity = event[:quantity]
      return "unknown customer" unless event[:customer_id].is_a?(Integer)
      return "feature_key must match #{FEATURE_KEY.source}" unless event[:feature_key].to_s.match?(FEATURE_KEY)
      return "quantity must be a positive integer" unless quantity.is_a?(Integer) && quantity.positive?
      return "idempotency_key is required (max 255 chars)" unless event[:idempotency_key].to_s.length.between?(1, 255)
      return "occurred_at must be an ISO 8601 timestamp" unless occurred_at
      return "occurred_at is in the future" if occurred_at > @now + FUTURE_TOLERANCE
      return "occurred_at is older than the re-rating window" if occurred_at < @now - Rails.configuration.x.usage.max_lateness

      { customer_id: event[:customer_id], feature_key: event[:feature_key].to_s, quantity:,
        occurred_at: occurred_at.utc, idempotency_key: event[:idempotency_key].to_s, received_at: @now }
    end

    def parse_time(value)
      return value if value.is_a?(Time) || value.is_a?(ActiveSupport::TimeWithZone)

      Time.iso8601(value.to_s)
    rescue ArgumentError
      nil
    end

    # ON CONFLICT DO NOTHING (no target): skips rows that hit the
    # (customer_id, idempotency_key, occurred_at) unique constraint.
    def insert(rows)
      UsageEvent.insert_all(rows, returning: %w[customer_id feature_key occurred_at]).to_a
    end

    def mark_dirty(inserted)
      return if inserted.empty?

      members = inserted.map do |row|
        hour = Time.zone.parse(row["occurred_at"].to_s).utc.beginning_of_hour
        "#{row['customer_id']}|#{row['feature_key']}|#{hour.iso8601}"
      end.uniq
      Infra::RedisPool.with { |redis| redis.sadd(DIRTY_HOURS_KEY, members) }
    end
  end
end
