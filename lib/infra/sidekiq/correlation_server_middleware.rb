module Infra
  module Sidekiq
    # Restores the correlation id and emits one structured line per job with
    # its queue latency and duration: the two numbers that matter on call.
    class CorrelationServerMiddleware
      include ::Sidekiq::ServerMiddleware

      def call(_worker, job, queue)
        Current.set(correlation_id: job["correlation_id"]) do
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          outcome = "ok"
          begin
            yield
          rescue StandardError
            outcome = "error"
            raise
          ensure
            Rails.logger.info(log_line(job, queue, outcome, started))
          end
        end
      end

      private

      def log_line(job, queue, outcome, started)
        {
          event: "job.performed", job_class: job["class"], jid: job["jid"], queue:,
          retry_count: job["retry_count"], outcome:, queue_latency_s: queue_latency(job),
          duration_ms: ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round(2),
          correlation_id: job["correlation_id"]
        }.compact.to_json
      end

      # Sidekiq 8 stores timestamps in milliseconds, earlier versions in seconds.
      def queue_latency(job)
        enqueued = job["enqueued_at"]&.to_f
        return unless enqueued

        enqueued /= 1000.0 if enqueued > 1e11
        (Time.now.to_f - enqueued).round(3)
      end
    end
  end
end
