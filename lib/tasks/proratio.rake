namespace :proratio do
  desc "Run billing, usage ingestion and payment matching concurrently on fresh customers, then check every invariant"
  task :stress, %i[threads customers] => :environment do |_task, args|
    threads = (args[:threads] || 8).to_i
    count = (args[:customers] || 40).to_i
    pool = ActiveRecord::Base.connection_pool.size
    abort "#{threads} threads need a pool of #{threads + 1}: run with RAILS_MAX_THREADS=#{threads + 1}" if threads >= pool
    tag = SecureRandom.hex(3)
    today = Date.current
    start_on = today << 1 # one boundary due today

    plan = Plan.create!(code: "stress-#{tag}", name: "Stress", currency: "EUR", interval: "month", unit_amount_minor: 2_900)
    MeteredComponent.create!(plan:, feature_key: "api_calls", unit_label: "API calls", pricing_model: "graduated",
                             tiers: [ { "up_to" => 100, "unit_amount" => "0" }, { "up_to" => nil, "unit_amount" => "0.01" } ])
    subscriptions = Array.new(count) do |i|
      customer = Customer.create!(name: "Stress #{tag} #{i}", email: "stress#{i}@example.test", external_ref: "stress-#{tag}-#{i}",
                                  currency: "EUR", country: "FR", tax_rate: "0.2")
      Subscriptions::Create.call(customer:, plan:, start_on:)
    end

    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    Array.new(threads) do |t|
      Thread.new do
        rng = Random.new(t)
        ActiveRecord::Base.connection_pool.with_connection do
          subscriptions.shuffle(random: rng).each do |subscription|
            case rng.rand(4)
            when 0
              events = Array.new(20) do |n|
                { customer_id: subscription.customer_id, feature_key: "api_calls", quantity: rng.rand(1..30),
                  occurred_at: Time.current - rng.rand(1..600).minutes, idempotency_key: "#{t}-#{n % 10}" }
              end
              Usage::Ingest.call(events)
            when 1 then Billing::BillSubscription.call(subscription.id, today:)
            when 2
              invoice = Invoice.open.where(customer_id: subscription.customer_id).order(:id).first
              if invoice
                Payment.insert_all([ { source: "bank_transfer", provider_ref: "stress-#{invoice.id}-#{t}", currency: "EUR",
                                       amount_minor: invoice.amount_due_minor, received_on: today, remittance_info: invoice.number,
                                       created_at: Time.current, updated_at: Time.current } ], unique_by: %i[source provider_ref])
              end
            else Payments::MatchRun.call(limit: 20)
            end
          end
        end
      end
    end.each(&:join)
    Payments::MatchRun.call
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

    invoices = Invoice.joins(:subscription).where(subscriptions: { plan_id: plan.id })
    puts format("%d threads over %d subscriptions in %.1fs: %d invoices, %d payments matched, %d in suspense",
                threads, count, elapsed, invoices.count, Payment.where(match_status: "matched").count,
                Payment.where(match_status: "suspense").count)
    violations = Invariants::Checker.call
    abort "INVARIANT VIOLATIONS: #{violations.keys.join(', ')}" if violations.any?
    puts "All invariants hold."
  end

  desc "Plans of the hot queries (run against seeded data)"
  task explain: :environment do
    customer = Customer.joins(:subscriptions).first or abort("Seed the database first (bin/rails db:seed)")
    {
      "payments to match (SKIP LOCKED queue)" => Payment.where(match_status: "unmatched").order(:id).limit(1),
      "open invoices of a customer (matcher)" => Invoice.open.where(customer_id: customer.id, currency: customer.currency).order(:due_on, :id),
      "usage of one feature over a period (rater, partition pruning)" =>
        UsageEvent.where(customer_id: customer.id, feature_key: "api_calls", occurred_at: 1.month.ago..Time.current).select("SUM(quantity)")
    }.each do |label, relation|
      puts "== #{label}", relation.explain(:analyze, :buffers), ""
    end
  end
end

namespace :usage do
  desc "Create the usage_events partitions for the coming months"
  task partitions: :environment do
    created = Usage::Partitions.ensure_ahead!(months: 3)
    puts created.any? ? "Created #{created.join(', ')}" : "Partitions already in place"
  end
end

namespace :ai do
  desc "Score the payment matching assistant on spec/fixtures/ai/match_cases.yml (calls the API)"
  task eval: :environment do
    abort "ANTHROPIC_API_KEY is not set" if ENV["ANTHROPIC_API_KEY"].blank?

    report = Ai::Eval.run
    report[:results].each do |result|
      puts format("%-36s %-12s %s", result.id, result.outcome, result.errors.join("; "))
    end
    puts "", JSON.pretty_generate(report[:summary])
  end
end
