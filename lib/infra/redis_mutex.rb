module Infra
  # Single-instance Redis lock (SET NX PX + compare-and-delete release).
  #
  # This is an *efficiency* lock, not a *correctness* lock: it stops two
  # workers from doing the same expensive work (e.g. polling the same SFTP
  # inbox), but a paused process can outlive its TTL. Every operation guarded
  # by it is therefore also idempotent at the database level (unique indexes),
  # which acts as the fencing mechanism. See docs/adr/0004-redis-usage.md.
  class RedisMutex
    class NotAcquired < StandardError; end

    RELEASE_SCRIPT = <<~LUA.freeze
      if redis.call("get", KEYS[1]) == ARGV[1] then
        return redis.call("del", KEYS[1])
      else
        return 0
      end
    LUA

    def self.with_lock(name, ttl:, wait: 0, &)
      new(name, ttl:).synchronize(wait:, &)
    end

    attr_reader :key

    def initialize(name, ttl:)
      @key = "proratio:lock:#{name}"
      @ttl_ms = (ttl.to_f * 1000).to_i
      @token = SecureRandom.uuid
    end

    def synchronize(wait: 0)
      raise NotAcquired, key unless acquire(wait:)

      begin
        yield
      ensure
        release
      end
    end

    def acquire(wait: 0)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + wait
      loop do
        return true if RedisPool.with { |r| r.set(key, @token, nx: true, px: @ttl_ms) }
        return false if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

        sleep(0.05 + (rand * 0.05))
      end
    end

    # Only the holder can release: a lock that expired and was taken by
    # another process is left untouched.
    def release
      RedisPool.with { |r| r.eval(RELEASE_SCRIPT, keys: [ key ], argv: [ @token ]) } == 1
    end
  end
end
