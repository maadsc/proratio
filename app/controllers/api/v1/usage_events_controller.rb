module Api
  module V1
    # Batch ingestion. Each event carries its own idempotency_key, so this
    # endpoint is safe to retry without an Idempotency-Key header.
    class UsageEventsController < BaseController
      def create
        raw = params.require(:events)
        raise ArgumentError, "events must be an array" unless raw.is_a?(Array)

        events = raw.map { |e| e.permit(:customer, :feature_key, :quantity, :occurred_at, :idempotency_key).to_h }
        ids = Customer.where(external_ref: events.pluck("customer").uniq).pluck(:external_ref, :id).to_h
        result = Usage::Ingest.call(events.map { |e| e.merge("customer_id" => ids[e["customer"]], "quantity" => integer(e["quantity"])) })
        render json: { accepted: result.accepted, duplicates: result.duplicates, rejected: result.rejected },
               status: result.rejected.empty? ? :accepted : :multi_status
      end

      private

      def integer(value) = Integer(value, exception: false)
    end
  end
end
