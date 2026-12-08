module Api
  module V1
    class SubscriptionsController < BaseController
      def create
        attrs = params.expect(subscription: %i[customer plan quantity start_on])
        subscription = Subscriptions::Create.call(
          customer: find_customer(attrs[:customer]), plan: Plan.find_by!(code: attrs[:plan]),
          quantity: Integer(attrs.fetch(:quantity, 1)),
          start_on: attrs[:start_on].present? ? Date.iso8601(attrs[:start_on]) : Date.current
        )
        render json: Representations.subscription(subscription), status: :created
      end

      def show
        render json: Representations.subscription(Subscription.find(params[:id]))
      end

      # Plan or seat change, effective today, prorated.
      def update
        change = Subscriptions::Change.call(Subscription.find(params[:id]), **change_args)
        render json: Representations.subscription(Subscription.find(params[:id])).merge(proration: proration_json(change.proration))
      end

      # What #update would bill, without changing anything.
      def preview
        change = Subscriptions::Change.preview(Subscription.find(params[:id]), **change_args)
        render json: { plan: change.new_plan.code, quantity: change.new_quantity, proration: proration_json(change.proration) }
      end

      def cancel
        subscription = Subscriptions::Cancel.call(Subscription.find(params[:id]), undo: params[:undo] == "true")
        render json: Representations.subscription(subscription)
      end

      private

      def change_args
        attrs = params.key?(:subscription) ? params.expect(subscription: %i[plan quantity]) : params.permit(:plan, :quantity)
        {
          plan: attrs[:plan].present? ? Plan.find_by!(code: attrs[:plan]) : nil,
          quantity: attrs[:quantity].present? ? Integer(attrs[:quantity]) : nil
        }
      end

      def proration_json(proration)
        { credit: proration.credit.minor, charge: proration.charge.minor, net: proration.net.minor,
          currency: proration.charge.currency, days_remaining: proration.days_remaining, period_days: proration.period_days }
      end
    end
  end
end
