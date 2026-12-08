# Concurrency specs need real, committed transactions on several connections:
# they opt out of transactional fixtures (tag :non_transactional) and the
# database is truncated afterwards. TRUNCATE does not fire the row-level
# append-only trigger (credit notes, allocations, revenue).
RSpec.configure do |config|
  config.around(:each, :non_transactional) do |example|
    self.use_transactional_tests = false
    example.run
  ensure
    tables = ActiveRecord::Base.connection.tables - %w[schema_migrations ar_internal_metadata]
    ActiveRecord::Base.connection.execute("TRUNCATE #{tables.join(', ')} RESTART IDENTITY CASCADE")
  end
end
