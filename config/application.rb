require_relative "boot"

require "rails"
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
require "action_controller/railtie"
require "action_view/railtie"
require "action_cable/engine"

Bundler.require(*Rails.groups)

module Proratio
  class Application < Rails::Application
    config.load_defaults 8.1

    # lib/ holds infrastructure used by initializers (Sidekiq middleware,
    # instrumentation): loaded once, not reloaded.
    config.autoload_lib_once(ignore: %w[assets tasks])

    config.time_zone = "Europe/Paris"
    config.active_record.default_timezone = :utc

    # Triggers, functions, check constraints and sequences live in the schema:
    # schema.rb cannot represent them faithfully, structure.sql can.
    config.active_record.schema_format = :sql

    config.active_job.queue_adapter = :sidekiq

    config.generators do |g|
      g.test_framework :rspec
      g.system_tests nil
      g.helper false
    end
  end
end
