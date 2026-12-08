module Payments
  # Works through the unmatched payments. Several workers can run this at
  # the same time: each claims one payment with FOR UPDATE SKIP LOCKED, so a
  # payment being processed is invisible to the others (no double
  # processing, no waiting), and each payment is settled in its own short
  # transaction.
  module MatchRun
    module_function

    # @return [Hash] counts by outcome
    def call(limit: 500, by: "matcher")
      counts = Hash.new(0)
      limit.times do
        outcome = process_next(by)
        break if outcome.nil?

        counts[outcome] += 1
      end
      Infra::Instrumentation.instrument("payments.matched", **counts.symbolize_keys) if counts.any?
      counts
    end

    def process_next(by)
      Payment.transaction do
        payment = Payment.where(match_status: "unmatched").order(:id).lock("FOR UPDATE SKIP LOCKED").first
        return nil unless payment

        proposal = Matcher.call(payment)
        if proposal.none?
          payment.update!(match_status: "suspense", customer_id: payment.customer_id || proposal.customer_id)
          :suspense
        else
          Allocate.call(payment, proposal.allocations, method: proposal.method, by:, customer_id: proposal.customer_id)
          proposal.method.to_sym
        end
      rescue Allocate::Invalid => e
        # Data changed between the proposal and the locks (e.g. the invoice
        # was just paid by card): leave it for a human rather than guess.
        payment.update!(match_status: "suspense")
        Rails.logger.info({ event: "payments.match_rejected", payment_id: payment.id, reason: e.message }.to_json)
        :suspense
      end
    end
  end
end
