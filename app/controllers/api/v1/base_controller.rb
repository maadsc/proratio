module Api
  module V1
    # Bearer-token API. Errors follow RFC 9457 (application/problem+json), so
    # clients get one machine-readable shape for every failure.
    class BaseController < ActionController::API
      include ActionController::HttpAuthentication::Token::ControllerMethods

      around_action :with_correlation_id
      before_action :authenticate!
      before_action :rate_limit!
      include IdempotentRequests

      rescue_from ActiveRecord::RecordNotFound do |e|
        problem(:not_found, "Not found", e.message)
      end
      rescue_from ActionController::ParameterMissing, ActiveRecord::RecordInvalid, ArgumentError,
                  Subscriptions::Create::Invalid, Subscriptions::Change::Invalid, Subscriptions::Cancel::Invalid,
                  Usage::Ingest::BatchTooLarge do |e|
        problem(:unprocessable_content, "Invalid request", e.message)
      end
      rescue_from Subscriptions::Create::AlreadySubscribed do |e|
        problem(:conflict, "Already subscribed", e.message)
      end

      private

      def authenticate!
        Current.api_key = authenticate_with_http_token { |token, _| ApiKey.authenticate(token) }
        problem(:unauthorized, "Unauthorized", "a valid bearer token is required") unless Current.api_key
      end

      def rate_limit!
        decision = Infra::RateLimiter.check("api_key:#{Current.api_key.id}", per_minute: Current.api_key.rate_limit_per_minute)
        response.headers["RateLimit-Limit"] = Current.api_key.rate_limit_per_minute.to_s
        response.headers["RateLimit-Remaining"] = decision.remaining.to_s
        return if decision.allowed

        response.headers["Retry-After"] = decision.retry_after.to_s
        problem(:too_many_requests, "Rate limit exceeded", "retry in #{decision.retry_after} s")
      end

      def with_correlation_id(&)
        Current.set(correlation_id: request.request_id, &)
      end

      def problem(status, title, detail)
        code = Rack::Utils.status_code(status)
        render json: { type: "about:blank", title:, status: code, detail:, correlation_id: request.request_id },
               status:, content_type: "application/problem+json"
      end

      def find_customer(ref) = Customer.find_by!(external_ref: ref)
    end
  end
end
