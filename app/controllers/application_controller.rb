class ApplicationController < ActionController::Base
  allow_browser versions: :modern

  # Back office protection when deployed (set ADMIN_PASSWORD).
  if ENV["ADMIN_PASSWORD"].present?
    http_basic_authenticate_with name: ENV.fetch("ADMIN_USER", "admin"), password: ENV.fetch("ADMIN_PASSWORD")
  end

  around_action :with_correlation_id

  private

  def with_correlation_id(&)
    Current.set(correlation_id: request.request_id, actor: operator, &)
  end

  # Recorded on manual allocations and on AI suggestion decisions.
  def operator = ENV.fetch("ADMIN_USER", "operator")

  def append_info_to_payload(payload)
    super
    payload[:correlation_id] = Current.correlation_id
  end
end
