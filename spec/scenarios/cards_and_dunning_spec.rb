require "rails_helper"

RSpec.describe "Card payments and dunning" do
  let(:plan) { create(:plan, unit_amount_minor: 4_900) }

  def start(customer)
    travel_to(Time.zone.local(2026, 3, 1, 8)) { subscribe(customer, plan, start_on: Date.new(2026, 3, 1)) }
  end

  def run_attempt(attempt, at:)
    Dunning::Attempt.call(attempt.id, now: at)
  end

  it "charges the card on the due date and records the payment once" do
    customer = create(:customer, card_on_file: true)
    subscription = start(customer)
    invoice = subscription.invoices.sole
    attempt = invoice.payment_attempts.sole
    expect(Dunning::AttemptJob.jobs.size).to eq(1)

    expect(run_attempt(attempt, at: Time.zone.local(2026, 3, 1, 9))).to eq(:succeeded)
    expect(run_attempt(attempt, at: Time.zone.local(2026, 3, 1, 9))).to eq(:skipped) # job retried

    expect(invoice.reload.status).to eq("paid")
    expect(Payment.where(source: "card").sole).to have_attributes(amount_minor: 5_880, match_status: "matched")
  end

  it "ignores the PSP webhook for a charge already recorded by the attempt" do
    customer = create(:customer, card_on_file: true)
    invoice = start(customer).invoices.sole
    run_attempt(invoice.payment_attempts.sole, at: Time.zone.local(2026, 3, 1, 9))
    charge_id = invoice.payment_attempts.sole.provider_ref

    inbound = InboundEvent.create!(provider: "psp", external_id: "evt_1", event_type: "charge.succeeded", payload: {
      "id" => "evt_1", "type" => "charge.succeeded", "created" => Time.zone.local(2026, 3, 1, 9).to_i,
      "data" => { "charge_id" => charge_id, "amount" => 5_880, "currency" => "EUR", "metadata" => { "invoice_number" => invoice.number } }
    })
    Psp::ProcessEvent.call(inbound.id)

    expect(inbound.reload.status).to eq("processed")
    expect(Payment.where(source: "card").count).to eq(1)
    expect(Invariants::Checker.call).to eq({})
  end

  it "retries on days 3, 7 and 14, then gives up and cancels" do
    customer = create(:customer, external_ref: "cus_brightside-declined", card_on_file: true)
    subscription = start(customer)
    invoice = subscription.invoices.sole

    expect(run_attempt(invoice.payment_attempts.sole, at: Time.zone.local(2026, 3, 1, 9))).to eq(:failed)
    expect(subscription.reload.status).to eq("past_due")
    expect(Entitlements::Resolver.call(customer.reload)["active"]).to be(true) # access kept during dunning

    [ 3, 7, 14 ].each do |day|
      attempt = invoice.payment_attempts.find_by!(status: "scheduled")
      expect(attempt.scheduled_for.to_date).to eq(invoice.due_on + day)
      run_attempt(attempt, at: attempt.scheduled_for)
    end

    expect(invoice.payment_attempts.order(:attempt_no).pluck(:status)).to eq(%w[failed failed failed failed])
    expect(invoice.reload.status).to eq("uncollectible")
    expect(subscription.reload.status).to eq("canceled")
    expect(Entitlements::Resolver.call(customer.reload)["active"]).to be(false)
  end

  it "recovers a past_due subscription when the customer pays by transfer" do
    customer = create(:customer, external_ref: "cus_latepay-declined", card_on_file: true)
    subscription = start(customer)
    invoice = subscription.invoices.sole
    run_attempt(invoice.payment_attempts.sole, at: Time.zone.local(2026, 3, 1, 9))

    travel_to(Time.zone.local(2026, 3, 2, 10)) do
      payment = bank_payment("58.80", remittance_info: invoice.number)
      Payments::MatchRun.call
      expect(payment.reload.match_status).to eq("matched")
    end

    expect(subscription.reload.status).to eq("active")
    expect(invoice.payment_attempts.where(status: "scheduled")).to be_empty
    expect(OutboxEvent.pluck(:event_type)).to include("subscription.past_due", "invoice.paid", "subscription.recovered")
  end

  describe Psp::Event do
    it "rejects payloads it does not understand" do
      expect { described_class.parse("{") }.to raise_error(Psp::Event::Malformed)
      expect { described_class.new("id" => "evt", "type" => "refund.created", "data" => {}) }.to raise_error(Psp::Event::Malformed)
      expect { described_class.new("id" => "evt", "type" => "charge.succeeded", "data" => { "charge_id" => "ch", "amount" => "1.5" }) }
        .to raise_error(Psp::Event::Malformed)
    end
  end
end
