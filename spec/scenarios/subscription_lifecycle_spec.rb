require "rails_helper"

# End-to-end billing of one subscription through its life: first invoice,
# renewals with metered usage, late usage, plan change, cancellation.
RSpec.describe "Subscription billing lifecycle" do
  let(:customer) { create(:customer, tax_rate: "0.2") }
  let(:team) { create(:plan, :with_api_calls, code: "team", name: "Team", unit_amount_minor: 4_900) }
  let(:business) { create(:plan, :with_api_calls, code: "business", name: "Business", unit_amount_minor: 9_900) }

  def bill(subscription, on:)
    travel_to(on.in_time_zone.change(hour: 1)) { Billing::BillSubscription.call(subscription.id, today: on) }
  end

  def lines(invoice) = invoice.lines.map { |l| [ l.kind, l.amount_minor ] }

  after do
    violations = Invariants::Checker.call
    raise "books out of balance: #{violations}" if violations.any?
  end

  it "bills the first period in advance when the subscription starts" do
    subscription = subscribe(customer, team, start_on: Date.new(2026, 1, 15))
    invoice = subscription.invoices.sole

    expect(invoice).to have_attributes(number: "INV-2026-000001", status: "open", subtotal_minor: 4_900, tax_minor: 980,
                                       total_minor: 5_880, issued_on: Date.new(2026, 1, 15), due_on: Date.new(2026, 1, 29),
                                       period_start: Date.new(2026, 1, 15), period_end: Date.new(2026, 2, 15))
    expect(OutboxEvent.pluck(:event_type)).to contain_exactly("invoice.finalized", "subscription.created")
  end

  it "renews with the closed period's usage in arrears and the next period in advance" do
    subscription = subscribe(customer, team, start_on: Date.new(2026, 1, 15))
    ingest(usage(customer, 7_000, at: Time.utc(2026, 1, 20, 10)), usage(customer, 5_000, at: Time.utc(2026, 2, 14, 23, 59)),
           usage(customer, 999, at: Time.utc(2026, 2, 15, 0, 0)), # next period (UTC days)
           now: Time.utc(2026, 2, 15, 0, 30))

    renewal = bill(subscription, on: Date.new(2026, 2, 15)).sole

    expect(lines(renewal)).to eq([ [ "usage", 2_000 ], [ "subscription", 4_900 ] ]) # 12 000 calls: 1 000 free + 11 000
    expect(renewal).to have_attributes(subtotal_minor: 6_900, tax_minor: 1_380, total_minor: 8_280,
                                       period_start: Date.new(2026, 2, 15), period_end: Date.new(2026, 3, 15))
    expect(subscription.reload.current_period_end).to eq(Date.new(2026, 3, 15))
  end

  it "is idempotent and catches up on every missed boundary" do
    subscription = subscribe(customer, team, start_on: Date.new(2026, 1, 31))

    invoices = bill(subscription, on: Date.new(2026, 4, 2))
    expect(invoices.map(&:period_start)).to eq([ Date.new(2026, 2, 28), Date.new(2026, 3, 31) ])
    expect(bill(subscription, on: Date.new(2026, 4, 2))).to be_empty
    expect(Invoice.pluck(:number)).to eq(%w[INV-2026-000001 INV-2026-000002 INV-2026-000003])
  end

  it "re-rates the previous period when usage arrives late" do
    subscription = subscribe(customer, team, start_on: Date.new(2026, 1, 15))
    ingest(usage(customer, 12_000, at: Time.utc(2026, 2, 1)), now: Time.utc(2026, 2, 1, 1))
    bill(subscription, on: Date.new(2026, 2, 15))

    # Offline device: 1 000 calls from Feb 10 reach us after that period was invoiced.
    ingest(usage(customer, 1_000, at: Time.utc(2026, 2, 10)), now: Time.utc(2026, 2, 20))
    march = bill(subscription, on: Date.new(2026, 3, 15)).sole

    expect(lines(march)).to eq([ [ "usage_rerate", 100 ], [ "subscription", 4_900 ] ]) # 13 000 -> 21.00, 20.00 billed
    expect(march.lines.first.description).to start_with("Late usage: 1000 API calls (2026-01-15 to 2026-02-14)")
  end

  it "prorates a mid-period upgrade on the next invoice" do
    subscription = subscribe(customer, team, start_on: Date.new(2026, 1, 15))
    travel_to(Time.zone.local(2026, 1, 25, 10)) do
      preview = Subscriptions::Change.preview(subscription, plan: business)
      result = Subscriptions::Change.call(subscription, plan: business)
      expect(result.proration).to eq(preview.proration)
      # 21 of 31 days left: -49.00 x 21/31 = -33.19 ; 99.00 x 21/31 = 67.06
      expect([ result.proration.credit.minor, result.proration.charge.minor ]).to eq([ -3_319, 6_706 ])
    end

    renewal = bill(subscription, on: Date.new(2026, 2, 15)).sole
    expect(lines(renewal)).to eq([ [ "proration_credit", -3_319 ], [ "proration_charge", 6_706 ], [ "subscription", 9_900 ] ])
    expect(PendingItem.uninvoiced).to be_empty
  end

  it "carries a negative balance forward instead of refunding it" do
    subscription = subscribe(customer, business, start_on: Date.new(2026, 1, 15))
    # Downgrade on the first day: -99.00 + 49.00, then the next period at 49.00 -> -1.00
    Subscriptions::Change.call(subscription, plan: team, effective_on: Date.new(2026, 1, 15))

    february = bill(subscription, on: Date.new(2026, 2, 15)).sole
    expect(february).to have_attributes(subtotal_minor: 0, total_minor: 0, status: "paid")
    expect(lines(february).last).to eq([ "credit_carried_forward", 100 ])

    march = bill(subscription, on: Date.new(2026, 3, 15)).sole
    expect(lines(march)).to eq([ [ "credit_carried_forward", -100 ], [ "subscription", 4_900 ] ])
    expect(march.subtotal_minor).to eq(4_800)
  end

  it "bills the last usage and stops at the end of a canceled period" do
    subscription = subscribe(customer, team, start_on: Date.new(2026, 1, 15))
    Subscriptions::Cancel.call(subscription)
    ingest(usage(customer, 3_000, at: Time.utc(2026, 2, 1)), now: Time.utc(2026, 2, 1, 1))

    final = bill(subscription, on: Date.new(2026, 2, 15)).sole
    expect(lines(final)).to eq([ [ "usage", 400 ] ])
    expect(final.period_start).to be_nil
    expect(subscription.reload.status).to eq("canceled")
    expect(bill(subscription, on: Date.new(2026, 3, 15))).to be_empty
  end

  it "refuses a second live subscription" do
    subscribe(customer, team, start_on: Date.new(2026, 1, 15))
    expect { subscribe(customer, business, start_on: Date.new(2026, 1, 20)) }
      .to raise_error(Subscriptions::Create::AlreadySubscribed)
  end

  it "voids an unpaid invoice with a numbered credit note and reverses its revenue" do
    subscription = subscribe(customer, create(:plan, :yearly, code: "team-yearly"), start_on: Date.new(2026, 11, 15))
    invoice = subscription.invoices.sole
    expect(invoice.revenue_entries.sum(:amount_minor)).to eq(49_000)

    credit_note = Invoicing::Void.call(invoice, reason: "Signed by mistake", today: Date.new(2026, 12, 2))

    expect(credit_note.number).to eq("CN-2026-000001")
    expect(invoice.reload).to have_attributes(status: "void", amount_due_minor: 0)
    expect(invoice.revenue_entries.sum(:amount_minor)).to eq(0)
    # November was already reported: its reversal is booked in December.
    expect(invoice.revenue_entries.where(credit_note:).group(:month).sum(:amount_minor).keys.min).to eq(Date.new(2026, 12, 1))
  end
end
