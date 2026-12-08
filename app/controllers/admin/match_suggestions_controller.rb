module Admin
  class MatchSuggestionsController < ApplicationController
    def accept
      suggestion = MatchSuggestion.find(params[:id])
      Ai::DecideSuggestion.accept(suggestion, by: operator)
      redirect_to admin_payments_path, notice: "Suggestion applied to payment ##{suggestion.payment_id}."
    rescue Ai::DecideSuggestion::NotProposed, Payments::Allocate::Invalid => e
      redirect_to admin_payment_path(suggestion.payment_id), alert: e.message
    end

    def reject
      suggestion = MatchSuggestion.find(params[:id])
      Ai::DecideSuggestion.reject(suggestion, by: operator)
      redirect_to admin_payment_path(suggestion.payment_id), notice: "Suggestion rejected."
    rescue Ai::DecideSuggestion::NotProposed => e
      redirect_to admin_payment_path(suggestion.payment_id), alert: e.message
    end
  end
end
