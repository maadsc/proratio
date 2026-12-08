# Run using bin/ci (same steps as .github/workflows/ci.yml)

CI.run do
  step "Style: Ruby", "bin/rubocop"
  step "Security: Brakeman", "bin/brakeman --quiet --no-pager --exit-on-warn --exit-on-error"
  step "Security: Gem audit", "bin/bundler-audit"
  step "Security: Importmap vulnerability audit", "bin/importmap audit"
  step "Tests: RSpec", "env COVERAGE=1 bundle exec rspec"
  step "Tests: Concurrency (5 random seeds)", "for i in 1 2 3 4 5; do bundle exec rspec spec/concurrency || exit 1; done"
end
