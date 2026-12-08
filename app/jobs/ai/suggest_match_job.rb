module Ai
  class SuggestMatchJob
    include Sidekiq::Job

    # Model calls are slow and billed: low priority, few retries (the SDK
    # already retries transient API errors itself).
    sidekiq_options queue: "low", retry: 2

    def perform(payment_id)
      payment = Payment.find(payment_id)
      return unless payment.match_status.in?(%w[suspense partially_matched])

      PaymentMatchAssistant.new.suggest(payment)
    end
  end
end
