require "spec_helper"
ENV["RAILS_ENV"] ||= "test"
# Tests use their own Redis database so they never touch development data.
ENV["REDIS_URL"] = ENV.fetch("REDIS_URL", "redis://localhost:6379/0").sub(%r{/\d+\z}, "/15")

require_relative "../config/environment"
abort("The Rails environment is running in production mode!") if Rails.env.production?
require "rspec/rails"
require "sidekiq/testing"
require "webmock/rspec"

Rails.root.glob("spec/support/**/*.rb").sort.each { |f| require f }

begin
  ActiveRecord::Migration.maintain_test_schema!
rescue ActiveRecord::PendingMigrationError => e
  abort e.to_s.strip
end

Sidekiq::Testing.fake!
WebMock.disable_net_connect!(allow_localhost: true)

RSpec.configure do |config|
  config.use_transactional_fixtures = true
  config.infer_spec_type_from_file_location!
  config.filter_rails_from_backtrace!

  config.include FactoryBot::Syntax::Methods
  config.include BillingHelpers
  config.include ActiveSupport::Testing::TimeHelpers

  config.before do
    Sidekiq::Job.clear_all
    Rails.cache.clear
    Infra::RedisPool.with(&:flushdb)
    Psp::Gateway.current = Psp::SandboxGateway.new
  end
end
