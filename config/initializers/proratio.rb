# Application settings, read once at boot from the environment.
Rails.application.configure do
  # A well-known development secret must never verify production traffic:
  # production refuses to boot without a real one (except for the asset
  # build, which runs with SECRET_KEY_BASE_DUMMY and receives no traffic).
  config.x.psp.webhook_secret =
    if Rails.env.production? && !ENV["SECRET_KEY_BASE_DUMMY"]
      ENV.fetch("PSP_WEBHOOK_SECRET")
    else
      ENV.fetch("PSP_WEBHOOK_SECRET", "dev-psp-secret")
    end
  config.x.psp.tolerance = 5.minutes

  config.x.sftp.local_root = ENV.fetch("SFTP_LOCAL_ROOT", Rails.root.join("tmp/sftp").to_s)
  config.x.sftp.host = ENV["SFTP_HOST"]

  config.x.ai.model = ENV.fetch("ANTHROPIC_MODEL", "claude-opus-5-5")

  # Usage events older than this are refused at ingestion: a closed period can
  # only be re-rated once (see Usage::Rater), not forever.
  config.x.usage.max_lateness = 35.days

  config.after_initialize { Infra::Instrumentation.subscribe! }
end

# The initial schema creates its tables and constraints together; every
# migration after it is checked for locking/rewriting operations.
StrongMigrations.start_after = 20261208000099
StrongMigrations.target_version = 17
StrongMigrations.lock_timeout = 10.seconds
StrongMigrations.statement_timeout = 1.hour
StrongMigrations.auto_analyze = true
