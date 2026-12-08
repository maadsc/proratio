require "sidekiq/web"

# The Sidekiq dashboard is mounted outside development only when a password
# is configured, and always behind HTTP basic auth there.
if ENV["ADMIN_PASSWORD"].present?
  Sidekiq::Web.use Rack::Auth::Basic, "Sidekiq" do |user, password|
    ActiveSupport::SecurityUtils.secure_compare(user, ENV.fetch("ADMIN_USER", "admin")) &
      ActiveSupport::SecurityUtils.secure_compare(password, ENV.fetch("ADMIN_PASSWORD"))
  end
end
