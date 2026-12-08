source "https://rubygems.org"

ruby file: ".ruby-version"

gem "rails", "~> 8.1.4", ">= 8.1.4.1"
gem "propshaft"
gem "pg", "~> 1.5"
gem "puma", ">= 6.0"
gem "importmap-rails"
gem "turbo-rails"
gem "stimulus-rails"
gem "bootsnap", require: false
gem "tzinfo-data", platforms: %i[windows jruby]

# Background jobs, caching, rate limiting
gem "sidekiq", "~> 8.0"
gem "sidekiq-cron", "~> 2.0"
gem "redis", "~> 5.3"
gem "connection_pool", "~> 2.4"

# pgvector: payer-name similarity search for the payment-matching assistant
gem "neighbor", "~> 0.6"

# Claude API (official Anthropic SDK)
gem "anthropic", "~> 1.0"

# Bank statements (ISO 20022 camt.053) and accounting exports over SFTP
gem "net-sftp", "~> 4.0"
gem "nokogiri", ">= 1.16"
gem "csv"

# Refuses migrations that would lock or rewrite large tables
gem "strong_migrations", "~> 2.0"

# One-line JSON request logs
gem "lograge", "~> 0.14"

group :development, :test do
  gem "debug", platforms: %i[mri windows], require: "debug/prelude"
  gem "rspec-rails", "~> 8.0"
  gem "factory_bot_rails", "~> 6.4"
  gem "bundler-audit", require: false
  gem "brakeman", require: false
  gem "rubocop-rails-omakase", require: false
  gem "rubocop-rspec", require: false
end

group :development do
  gem "web-console"
end

group :test do
  gem "webmock", "~> 3.24"
  gem "simplecov", require: false
end
