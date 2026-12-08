module Admin
  class CustomersController < ApplicationController
    def index
      @customers = Customer.order(:name).includes(subscriptions: :plan)
      @customers = @customers.where("name ILIKE ?", "%#{Customer.sanitize_sql_like(params[:q])}%") if params[:q].present?
      @customers = @customers.limit(200)
    end

    def show
      @customer = Customer.find(params[:id])
      @subscription = @customer.live_subscription
      @invoices = @customer.invoices.finalized.order(id: :desc).limit(50)
      @payments = @customer.payments.order(received_on: :desc).limit(20)
      @entitlements = Entitlements::Resolver.call(@customer)
    end
  end
end
