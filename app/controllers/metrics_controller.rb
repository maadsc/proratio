# Prometheus scrape endpoint. Protected by a bearer token when
# METRICS_TOKEN is set (it always is in production).
class MetricsController < ActionController::API
  include ActionController::HttpAuthentication::Token::ControllerMethods

  before_action :authenticate!, if: -> { ENV["METRICS_TOKEN"].present? }

  def show
    render plain: Infra::Metrics.render, content_type: "text/plain; version=0.0.4"
  end

  private

  def authenticate!
    authenticate_or_request_with_http_token do |token, _|
      ActiveSupport::SecurityUtils.secure_compare(token, ENV.fetch("METRICS_TOKEN"))
    end
  end
end
