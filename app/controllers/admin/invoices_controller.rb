module Admin
  class InvoicesController < ApplicationController
    def show
      @invoice = Invoice.finalized.includes(:customer, :lines, :credit_notes, :payment_attempts,
                                            payment_allocations: :payment).find(params[:id])
      @revenue = @invoice.revenue_entries.group(:month).order(:month).sum(:amount_minor)
    end

    def void
      invoice = Invoice.find(params[:id])
      credit_note = Invoicing::Void.call(invoice, reason: params.require(:reason))
      redirect_to admin_invoice_path(invoice), notice: "Voided by credit note #{credit_note.number}."
    rescue Invoicing::Void::NotVoidable, ActionController::ParameterMissing => e
      redirect_to admin_invoice_path(params[:id]), alert: e.message
    end
  end
end
