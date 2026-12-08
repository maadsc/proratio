module Infra
  # Distributed token bucket (one per API key), in Redis.
  #
  # The whole read-refill-take sequence runs as one Lua script, which Redis
  # executes atomically: two API servers can never both take the last token.
  # Time comes from the Redis server (TIME), not from each app server, so
  # clock skew between servers does not change the rate.
  module RateLimiter
    Decision = Data.define(:allowed, :remaining, :retry_after)

    SCRIPT = <<~LUA.freeze
      local key = KEYS[1]
      local capacity = tonumber(ARGV[1])
      local refill_per_ms = tonumber(ARGV[2])
      local now_parts = redis.call("TIME")
      local now = tonumber(now_parts[1]) * 1000 + math.floor(tonumber(now_parts[2]) / 1000)

      local state = redis.call("HMGET", key, "tokens", "ts")
      local tokens = tonumber(state[1]) or capacity
      local ts = tonumber(state[2]) or now
      tokens = math.min(capacity, tokens + (now - ts) * refill_per_ms)

      local allowed = 0
      local retry_after_ms = 0
      if tokens >= 1 then
        tokens = tokens - 1
        allowed = 1
      else
        retry_after_ms = math.ceil((1 - tokens) / refill_per_ms)
      end

      redis.call("HSET", key, "tokens", tokens, "ts", now)
      redis.call("PEXPIRE", key, math.ceil(capacity / refill_per_ms) + 1000)
      return { allowed, math.floor(tokens), retry_after_ms }
    LUA

    module_function

    # @param per_minute [Integer] sustained rate; also the burst capacity
    def check(identifier, per_minute:)
      allowed, remaining, retry_after_ms = RedisPool.with do |redis|
        redis.eval(SCRIPT, keys: [ "proratio:ratelimit:#{identifier}" ], argv: [ per_minute, per_minute / 60_000.0 ])
      end
      Decision.new(allowed: allowed == 1, remaining:, retry_after: (retry_after_ms / 1000.0).ceil)
    end
  end
end
