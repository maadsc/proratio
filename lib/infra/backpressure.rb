module Infra
  # Lets bulk, low-priority work yield when latency-sensitive queues are
  # falling behind, instead of competing for the same threads and DB pool.
  module Backpressure
    DEFAULT_LIMITS = { "critical" => 5.0, "default" => 30.0 }.freeze

    module_function

    # @return [String, nil] the first queue whose latency (age in seconds of
    #   its oldest job) exceeds its limit
    def saturated_queue(limits = DEFAULT_LIMITS)
      limits.each do |queue, max_latency|
        return queue if ::Sidekiq::Queue.new(queue).latency > max_latency
      end
      nil
    end

    def saturated?(limits = DEFAULT_LIMITS) = !saturated_queue(limits).nil?

    # Delay with full jitter so deferred jobs do not all come back together.
    def retry_delay(base: 30, cap: 300) = rand(base..cap)
  end
end
