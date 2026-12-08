module Admin
  # The reconciliation queue: bank transfers the automatic matcher could not
  # settle. The operator allocates by hand or asks the assistant, then
  # accepts or rejects its suggestion.
  class PaymentsController < ApplicationController
    def index
      @payments = Payment.needing_attention.includes(:customer, :bank_statement).order(:received_on, :id)
    end

    def show
      @payment = Payment.includes(allocations: :invoice).find(params[:id])
      @suggestion = @payment.match_suggestions.order(id: :desc).first
      @open_invoices = Invoice.open.where(currency: @payment.currency).includes(:customer).order(:due_on, :id)
      customer_ids = related_customer_ids
      @open_invoices = @open_invoices.where(customer_id: customer_ids) if customer_ids.any? && params[:all].blank?
      @open_invoices = @open_invoices.limit(100)
    end

    # Manual allocation: allocations[<invoice id>] = "120.50"
    def allocate
      payment = Payment.find(params[:id])
      allocations = params.fetch(:allocations, {}).to_unsafe_h.filter_map do |invoice_id, amount|
        next if amount.blank?

        Payments::Matcher::Allocation.new(invoice_id: Integer(invoice_id),
                                          amount_minor: Money.parse(amount, payment.currency).minor)
      end
      Payments::Allocate.call(payment, allocations, method: "manual", by: operator)
      redirect_to admin_payments_path, notice: "Payment ##{payment.id} allocated."
    rescue Payments::Allocate::Invalid, ArgumentError => e
      redirect_to admin_payment_path(params[:id]), alert: e.message
    end

    def suggest
      Ai::SuggestMatchJob.perform_async(params[:id].to_i)
      redirect_to admin_payment_path(params[:id]), notice: "Asked the assistant; refresh in a few seconds."
    end

    private

    def related_customer_ids
      candidate_ids = Array(@suggestion&.candidates).filter_map { |c| c["invoice_id"] }
      from_suggestion = candidate_ids.any? ? Invoice.where(id: candidate_ids).distinct.pluck(:customer_id) : []
      [ @payment.customer_id, *from_suggestion ].compact.uniq
    end
  end
end
