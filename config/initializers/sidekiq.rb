redis_config = {
  url: ENV.fetch("REDIS_URL", "redis://localhost:6379/0"),
  ssl_params: { verify_mode: OpenSSL::SSL::VERIFY_NONE }
}

Sidekiq.configure_client do |config|
  config.redis = redis_config
  config.client_middleware { |chain| chain.add Infra::Sidekiq::CorrelationClientMiddleware }
end

Sidekiq.configure_server do |config|
  config.redis = redis_config
  config.client_middleware { |chain| chain.add Infra::Sidekiq::CorrelationClientMiddleware }
  config.server_middleware { |chain| chain.add Infra::Sidekiq::CorrelationServerMiddleware }

  schedule_file = Rails.root.join("config/schedule.yml")
  config.on(:startup) do
    Sidekiq::Cron::Job.load_from_hash!(YAML.load_file(schedule_file)) if schedule_file.exist?
  end
end

# Jobs carry ids and primitives only. This turns a mistake (passing an AR
# object or a BigDecimal) into an immediate error instead of a subtle one.
Sidekiq.strict_args!
