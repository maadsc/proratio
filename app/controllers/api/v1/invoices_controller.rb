module Api
  module V1
    class InvoicesController < BaseController
      MAX_LIMIT = 100

      # Keyset pagination (?limit=&starting_after=<id>), newest first. Unlike
      # OFFSET, page 1 000 costs the same as page 1, and invoices created
      # while a client is paging do not shift the pages under it.
      def index
        limit = params.fetch(:limit, 25).to_i.clamp(1, MAX_LIMIT)
        scope = Invoice.finalized.includes(:customer, :lines).order(id: :desc)
        scope = scope.where(customer: find_customer(params[:customer])) if params[:customer].present?
        scope = scope.where(status: params[:status]) if params[:status].present?
        scope = scope.where(id: ...Integer(params[:starting_after])) if params[:starting_after].present?
        page = scope.limit(limit + 1).to_a
        render json: { object: "list", data: page.first(limit).map { |i| Representations.invoice(i) }, has_more: page.size > limit }
      end

      def show
        invoice = Invoice.finalized.includes(:customer, :lines).find(params[:id])
        render json: Representations.invoice(invoice) if stale?(invoice, public: false)
      end
    end
  end
end
