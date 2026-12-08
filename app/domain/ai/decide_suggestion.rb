module Ai
  # An operator's decision on a match suggestion. Accepting applies it through
  # Payments::Allocate (all the usual checks, under the usual locks); the
  # decision and its author are recorded either way.
  module DecideSuggestion
    class NotProposed < StandardError; end

    module_function

    def accept(suggestion, by:)
      MatchSuggestion.transaction do
        suggestion.lock!
        raise NotProposed, "suggestion is #{suggestion.status}" unless suggestion.proposed?

        payment = suggestion.payment
        allocations = suggestion.suggestion["allocations"].map do |a|
          Payments::Matcher::Allocation.new(invoice_id: a["invoice_id"],
                                            amount_minor: Money.parse(a["amount"], payment.currency).minor)
        end
        Payments::Allocate.call(payment, allocations, method: "ai_assisted", by:)
        suggestion.update!(status: "accepted", decided_by: by, decided_at: Time.current)
      end
      suggestion
    end

    def reject(suggestion, by:)
      MatchSuggestion.transaction do
        suggestion.lock!
        raise NotProposed, "suggestion is #{suggestion.status}" unless suggestion.proposed?

        suggestion.update!(status: "rejected", decided_by: by, decided_at: Time.current)
      end
      suggestion
    end
  end
end
