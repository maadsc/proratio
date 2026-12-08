module Usage
  # Keeps usage_rollups (customer x feature x hour) up to date for dashboards
  # and quota checks, without scanning usage_events.
  #
  # Ingestion adds "customer|feature|hour" to a Redis set. This job takes the
  # whole set atomically (RENAME to a key of its own), recomputes each hour
  # from usage_events with a full SUM and upserts it. Recomputing instead of
  # incrementing makes the job idempotent: running it twice, or after a
  # crash, gives the same rows. A crash leaves the renamed set behind; the
  # next run finds and finishes it, so no flagged hour is ever lost.
  module Rollup
    PROCESSING_PREFIX = "#{Ingest::DIRTY_HOURS_KEY}:processing:".freeze

    module_function

    # @return [Integer] number of hours recomputed
    def call(run_id: SecureRandom.uuid)
      # Sets left behind by a crashed run (SCAN, never KEYS, on a shared Redis).
      keys = Infra::RedisPool.with { |redis| redis.scan_each(match: "#{PROCESSING_PREFIX}*").to_a }
      claimed = claim(run_id)
      keys << claimed if claimed
      keys.sum { |key| process(key) }
    end

    def claim(run_id)
      key = "#{PROCESSING_PREFIX}#{run_id}"
      Infra::RedisPool.with { |redis| redis.rename(Ingest::DIRTY_HOURS_KEY, key) }
      key
    rescue Redis::CommandError # nothing flagged since the last run
      nil
    end

    def process(key)
      members = Infra::RedisPool.with { |redis| redis.smembers(key) }
      members.each_slice(500) { |slice| recompute(slice) }
      Infra::RedisPool.with { |redis| redis.del(key) }
      members.size
    end

    def recompute(members)
      values = members.map do |member|
        customer_id, feature_key, hour = member.split("|", 3)
        ActiveRecord::Base.sanitize_sql_array([ "(?::bigint, ?::text, ?::timestamptz)", Integer(customer_id), feature_key, hour ])
      end
      ActiveRecord::Base.connection.execute(<<~SQL)
        INSERT INTO usage_rollups (customer_id, feature_key, hour, quantity, updated_at)
        SELECT d.customer_id, d.feature_key, d.hour, COALESCE(SUM(e.quantity), 0), now()
        FROM (VALUES #{values.join(', ')}) AS d (customer_id, feature_key, hour)
        LEFT JOIN usage_events e
          ON e.customer_id = d.customer_id AND e.feature_key = d.feature_key
         AND e.occurred_at >= d.hour AND e.occurred_at < d.hour + interval '1 hour'
        GROUP BY d.customer_id, d.feature_key, d.hour
        ON CONFLICT (customer_id, feature_key, hour)
          DO UPDATE SET quantity = EXCLUDED.quantity, updated_at = EXCLUDED.updated_at
      SQL
    end

    # Usage so far in a range, from the rollups (dashboards, quotas).
    def quantity(customer_id, feature_key, range)
      UsageRollup.where(customer_id:, feature_key:, hour: range.begin...range.end).sum(:quantity)
    end
  end
end
