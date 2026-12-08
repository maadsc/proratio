module Infra
  # Shared, thread-safe Redis connections for application code (locks).
  # Sidekiq and Rails.cache keep their own pools.
  module RedisPool
    module_function

    def pool
      @pool ||= ConnectionPool.new(size: ENV.fetch("REDIS_POOL", 5).to_i, timeout: 2) do
        Redis.new(url: ENV.fetch("REDIS_URL", "redis://localhost:6379/0"),
                  ssl_params: { verify_mode: OpenSSL::SSL::VERIFY_NONE })
      end
    end

    def with(&) = pool.with(&)
  end
end
