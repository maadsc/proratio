module Api
  module V1
    class CustomersController < BaseController
      def create
        customer = Customer.create!(customer_params)
        render json: Representations.customer(customer), status: :created
      end

      def show
        render json: Representations.customer(find_customer(params[:id]))
      end

      # The hot path: called by the customer's product on every request.
      # Cached (see Entitlements::Resolver) and conditional (ETag / 304).
      def entitlements
        payload = Entitlements::Resolver.call(find_customer(params[:id]))
        render json: payload if stale?(etag: payload, public: false)
      end

      private

      def customer_params
        params.expect(customer: %i[external_ref name email currency country tax_rate card_on_file])
      end
    end
  end
end
