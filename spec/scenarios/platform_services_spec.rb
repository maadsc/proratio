require "rails_helper"

RSpec.describe "Platform services" do
  describe Entitlements::Resolver do
    let(:customer) { create(:customer) }
    let(:team) { create(:plan, :with_api_calls, code: "team", features: { "sso" => false }) }
    let(:enterprise) { create(:plan, :with_api_calls, code: "enterprise", unit_amount_minor: 19_900, features: { "sso" => true }) }

    it "is served from the cache until a subscription change bumps the version" do
      subscription = subscribe(customer, team, start_on: Date.new(2026, 12, 1))
      first = described_class.call(customer.reload)
      expect(first).to include("plan" => "team", "features" => { "sso" => false })
      expect(first["quotas"]).to eq("api_calls" => { "unit" => "API calls", "included" => 1_000 })

      queries = count_queries { described_class.call(customer) }
      expect(queries).to eq(1) # usage only: the static part is cached

      Subscriptions::Change.call(subscription, plan: enterprise, effective_on: Date.new(2026, 12, 5))
      expect(described_class.call(customer.reload)).to include("plan" => "enterprise", "features" => { "sso" => true })
    end

    it "adds this period's usage from the rollups" do
      subscribe(customer, team, start_on: Date.new(2026, 12, 1))
      Usage::Ingest.call([ usage(customer, 42, at: Time.utc(2026, 12, 3, 8)) ], now: Time.utc(2026, 12, 3, 9))
      Usage::Rollup.call
      expect(described_class.call(customer.reload)["usage"]).to eq("api_calls" => 42)
    end

    def count_queries(&)
      count = 0
      counter = ->(*, payload) { count += 1 unless payload[:name].in?(%w[SCHEMA TRANSACTION]) }
      ActiveSupport::Notifications.subscribed(counter, "sql.active_record", &)
      count
    end
  end

  describe Webhooks::Signature do
    let(:body) { %({"id":"evt_1"}) }
    let(:at) { Time.zone.local(2026, 12, 8, 10) }

    it "signs with every active secret and verifies any of them" do
      header = described_class.header(body, secrets: %w[new-secret old-secret], at:)
      expect(header.scan("v1=").size).to eq(2)
      expect(described_class.verify!(body, header, secret: "old-secret", tolerance: 300, now: at)).to be(true)
      expect(described_class.verify!(body, header, secret: "new-secret", tolerance: 300, now: at)).to be(true)
    end

    it "rejects tampering, wrong secrets and replays" do
      header = described_class.header(body, secrets: [ "s" ], at:)
      expect { described_class.verify!("#{body} ", header, secret: "s", tolerance: 300, now: at) }.to raise_error(described_class::Invalid)
      expect { described_class.verify!(body, header, secret: "x", tolerance: 300, now: at) }.to raise_error(described_class::Invalid)
      expect { described_class.verify!(body, header, secret: "s", tolerance: 300, now: at + 10.minutes) }
        .to raise_error(described_class::Invalid, /tolerance/)
      expect { described_class.verify!(body, "garbage", secret: "s", tolerance: 300, now: at) }.to raise_error(described_class::Invalid)
    end
  end

  describe "outgoing webhooks" do
    let!(:endpoint) { create(:webhook_endpoint, event_types: [ "invoice.finalized" ]) }
    let(:customer) { create(:customer, tax_rate: 0) }

    def deliver_all
      Webhooks::DispatchJob.drain
      Webhooks::DeliverJob.jobs.map { |job| job["args"].first }.tap { Webhooks::DeliverJob.clear }
    end

    it "delivers events from the outbox, signed, to subscribed endpoints only" do
      open_invoice_for(customer, "10.00")
      event = OutboxEvent.sole
      expect(Webhooks::DispatchJob.jobs.size).to eq(1) # enqueued after commit

      stub = stub_request(:post, endpoint.url).with { |request|
        Webhooks::Signature.verify!(request.body, request.headers["Proratio-Signature"], secret: endpoint.secret, tolerance: 300)
      }.to_return(status: 204)

      deliver_all.each { |id| Webhooks::DeliverJob.new.perform(id) }

      expect(stub).to have_been_requested.once
      expect(event.reload.dispatched_at).to be_present
      expect(WebhookDelivery.sole).to have_attributes(status: "delivered", attempts: 1, last_response_status: 204)
    end

    it "retries server errors and gives up at once on a rejection" do
      open_invoice_for(customer, "10.00")
      delivery_id = deliver_all.sole

      stub_request(:post, endpoint.url).to_return({ status: 503 }, { status: 410 })
      expect { Webhooks::DeliverJob.new.perform(delivery_id) }.to raise_error(Webhooks::DeliverJob::TransientError)
      Webhooks::DeliverJob.new.perform(delivery_id)

      expect(WebhookDelivery.find(delivery_id)).to have_attributes(status: "dead", attempts: 2, last_response_status: 410)
    end
  end

  describe Exports::MonthlyJournal do
    let(:root) { Rails.root.join("tmp/spec-sftp-#{SecureRandom.hex(4)}") }
    let(:gateway) { Sftp::LocalGateway.new(root:) }

    after { FileUtils.rm_rf(root) }

    it "uploads a balanced journal atomically, once per month" do
      customer = create(:customer, tax_rate: "0.2")
      subscribe(customer, create(:plan), start_on: Date.new(2026, 11, 10))

      export = described_class.call(Date.new(2026, 11, 1), gateway:)

      csv = CSV.parse(gateway.read("accounting/outbox/journal-2026-11.csv"), headers: true)
      sales = csv.select { |row| row["journal"] == "sales" }
      expect(sales.sum { |r| r["debit_minor"].to_i }).to eq(sales.sum { |r| r["credit_minor"].to_i })
      expect(gateway.list("accounting/outbox")).to contain_exactly("journal-2026-11.csv", "journal-2026-11.csv.sha256")
      expect(export.checksum).to eq(Digest::SHA256.hexdigest(gateway.read("accounting/outbox/journal-2026-11.csv")))
      expect { described_class.call(Date.new(2026, 11, 1), gateway:) }.to raise_error(described_class::AlreadyExported)
    end
  end

  describe Infra::RateLimiter do
    it "allows a burst up to the limit, then asks to wait" do
      decisions = Array.new(4) { described_class.check("spec-key", per_minute: 3) }
      expect(decisions.map(&:allowed)).to eq([ true, true, true, false ])
      expect(decisions.last.retry_after).to be_between(1, 20)
      expect(described_class.check("other-key", per_minute: 3).allowed).to be(true)
    end
  end

  describe Invariants::Checker do
    it "reports a payment allocation that does not match the invoice" do
      customer = create(:customer, tax_rate: 0)
      invoice = open_invoice_for(customer, "10.00")
      invoice.update_columns(amount_paid_minor: 500, status: "open")

      expect(described_class.call.keys).to include(:invoice_paid_matches_allocations)
    end
  end
end
