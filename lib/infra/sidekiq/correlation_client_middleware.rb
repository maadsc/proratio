module Infra
  module Sidekiq
    # Propagates the HTTP request id (or the parent job's correlation id) to
    # every job it enqueues, so one business operation can be followed across
    # web requests, jobs and webhooks in the logs.
    class CorrelationClientMiddleware
      include ::Sidekiq::ClientMiddleware

      def call(_worker_class, job, _queue, _redis_pool)
        job["correlation_id"] ||= Current.correlation_id || SecureRandom.uuid
        yield
      end
    end
  end
end
