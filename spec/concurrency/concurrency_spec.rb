require "rails_helper"

# Real threads, real connections, real commits: these specs exercise the
# locks and constraints the code relies on, which a single-connection
# transactional test cannot.
RSpec.describe "Concurrency", :non_transactional do
  def in_parallel(count)
    ready = Queue.new
    go = Queue.new
    threads = Array.new(count) do |i|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ready << true
          go.pop
          yield i
        end
      end
    end
    count.times { ready.pop }
    count.times { go << true }
    threads.map(&:value)
  end

  it "hands out gapless invoice numbers even when transactions roll back" do
    in_parallel(8) do |i|
      5.times do |n|
        ActiveRecord::Base.transaction do
          Invoicing::Numbering.next!("INV", 2026)
          raise ActiveRecord::Rollback if (i + n).odd?
        end
      end
    end
    committed = 8 * 5 / 2
    expect(DocumentNumberSeries.find_by!(series: "INV", fiscal_year: 2026).next_value).to eq(committed + 1)
  end

  it "bills a subscription once when two billing runs race" do
    customer = create(:customer)
    subscription = subscribe(customer, create(:plan), start_on: Date.new(2026, 1, 15))

    results = in_parallel(4) { Billing::BillSubscription.call(subscription.id, today: Date.new(2026, 2, 15)) }

    expect(results.map(&:size).sort).to eq([ 0, 0, 0, 1 ])
    expect(subscription.invoices.count).to eq(2)
    expect(Invariants::Checker.call).to eq({})
  end

  it "lets several matching workers share the queue without double-processing" do
    customers = create_list(:customer, 6, tax_rate: 0)
    customers.each do |customer|
      invoice = open_invoice_for(customer, "40.00")
      bank_payment("40.00", remittance_info: invoice.number)
    end

    counts = in_parallel(3) { Payments::MatchRun.call }

    expect(counts.sum { |c| c[:reference] }).to eq(6)
    expect(Payment.pluck(:match_status).uniq).to eq([ "matched" ])
    expect(PaymentAllocation.count).to eq(6)
    expect(Invariants::Checker.call).to eq({})
  end

  it "never over-allocates an invoice that two payments race to settle" do
    customer = create(:customer, tax_rate: 0)
    invoice = open_invoice_for(customer, "100.00")
    payments = Array.new(2) { bank_payment("100.00") }

    outcomes = in_parallel(2) do |i|
      Payments::Allocate.call(payments[i], [ Payments::Matcher::Allocation.new(invoice_id: invoice.id, amount_minor: 10_000) ],
                              method: "manual", by: "spec")
      :ok
    rescue Payments::Allocate::Invalid
      :refused
    end

    expect(outcomes.sort).to eq(%i[ok refused])
    expect(invoice.reload.amount_paid_minor).to eq(10_000)
  end

  it "records duplicate usage once when retries arrive at the same time" do
    customer = create(:customer)
    now = Time.current
    batch = Array.new(50) { |n| usage(customer, 1, at: now - 1.minute, key: "evt-#{n}") }

    results = in_parallel(4) { Usage::Ingest.call(batch, now:) }

    expect(results.sum(&:accepted)).to eq(50)
    expect(UsageEvent.count).to eq(50)
  end

  it "runs an API request once when the same Idempotency-Key arrives twice at once" do
    _key, token = ApiKey.issue!(name: "race")
    app = Rails.application
    body = { customer: { external_ref: "cus_race", name: "Race Co", email: "race@example.test", currency: "EUR", country: "FR" } }.to_json

    statuses = in_parallel(2) do
      env = Rack::MockRequest.env_for("/api/v1/customers", method: "POST", input: body,
                                                           "CONTENT_TYPE" => "application/json",
                                                           "HTTP_AUTHORIZATION" => "Bearer #{token}",
                                                           "HTTP_IDEMPOTENCY_KEY" => "same-key")
      app.call(env).first
    end

    expect(statuses).to all(eq(201))
    expect(Customer.where(external_ref: "cus_race").count).to eq(1)
  end
end
