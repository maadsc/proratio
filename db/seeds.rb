# Demo data: FICTITIOUS customers with a year of billing history, generated
# through the real services (subscriptions, changes, usage, renewals, card
# attempts, bank statements dropped in the SFTP inbox, matching), so the
# seeded books satisfy every invariant. Deterministic and idempotent.
#
#   bin/rails db:seed
if Plan.exists?
  puts "Seeds already loaded."
  return
end

rng = Random.new(2026)
today = Date.current
history_start = today << 11
api_tiers = [ { "up_to" => 10_000, "unit_amount" => "0" }, { "up_to" => 250_000, "unit_amount" => "0.0008" },
              { "up_to" => nil, "unit_amount" => "0.0005" } ]
storage_tiers = [ { "up_to" => 50, "unit_amount" => "0" }, { "up_to" => nil, "unit_amount" => "0.12" } ]

plans = {
  starter: Plan.create!(code: "starter", name: "Starter", currency: "EUR", interval: "month", unit_amount_minor: 1_900,
                        features: { "sso" => false, "audit_log" => false, "seats_max" => 3 }),
  team: Plan.create!(code: "team", name: "Team", currency: "EUR", interval: "month", unit_amount_minor: 4_900,
                     features: { "sso" => false, "audit_log" => true, "seats_max" => 50 }),
  business: Plan.create!(code: "business", name: "Business", currency: "EUR", interval: "month", unit_amount_minor: 9_900,
                         features: { "sso" => true, "audit_log" => true, "seats_max" => 500 }),
  team_yearly: Plan.create!(code: "team-yearly", name: "Team (yearly)", currency: "EUR", interval: "year", unit_amount_minor: 49_000,
                            features: { "sso" => false, "audit_log" => true, "seats_max" => 50 }),
  team_usd: Plan.create!(code: "team-usd", name: "Team (USD)", currency: "USD", interval: "month", unit_amount_minor: 5_500,
                         features: { "sso" => false, "audit_log" => true, "seats_max" => 50 })
}
plans.each_value do |plan|
  MeteredComponent.create!(plan:, feature_key: "api_calls", unit_label: "API calls", pricing_model: "graduated", tiers: api_tiers)
  next if plan.code == "starter"

  MeteredComponent.create!(plan:, feature_key: "storage_gb_days", unit_label: "GB-days", pricing_model: "volume", tiers: storage_tiers)
end

COUNTRIES = { "FR" => "0.2", "DE" => "0.19", "NL" => "0.21", "BE" => "0.21", "ES" => "0.21", "IE" => "0.23" }.freeze
names = [
  "Northwind Labs", "Brightline Studio", "Cedar Robotics", "Bluefin Analytics", "Harbor & Pine", "Quillstone",
  "Lumen Field Services", "Orbitwise", "Saltmarsh Logistics", "Copperleaf Health", "Tidewater Media", "Kestrel Works",
  "Mapleton Legal", "Fernhill Energy", "Granite Peak Software", "Silverbirch Learning", "Redwood Assembly",
  "Oakridge Clinics", "Pebble & Co", "Juniper Freight", "Larkspur Retail", "Ironbark Security", "Willowmere Travel",
  "Driftwood Games", "Sunfield Agritech", "Blackcomb Finance", "Marigold Events", "Thornbury Architects"
]
legal_forms = { "FR" => "SAS", "DE" => "GmbH", "NL" => "B.V.", "BE" => "SA", "ES" => "S.L.", "IE" => "Ltd", "US" => "Inc." }

customers = names.each_with_index.map do |name, i|
  country = i % 9 == 8 ? "US" : COUNTRIES.keys[i % COUNTRIES.size]
  ref = format("cus_%04d", i + 1)
  ref += "-declined" if i == 6 # the sandbox PSP declines this customer's card
  Customer.create!(
    name: "#{name} #{legal_forms.fetch(country)}", email: "billing@#{name.downcase.gsub(/[^a-z]+/, '')}.example",
    external_ref: ref, currency: country == "US" ? "USD" : "EUR", country:, tax_rate: COUNTRIES.fetch(country, "0"),
    card_on_file: i % 4 == 0 || i == 6
  )
end

# Timeline: subscription starts, plan changes and cancellations, applied in
# date order with the billing run caught up before each one.
timeline = []
customers.each_with_index do |customer, i|
  plan = if customer.currency == "USD" then plans[:team_usd]
  elsif i % 7 == 3 then plans[:team_yearly]
  else [ plans[:starter], plans[:team], plans[:team], plans[:business] ][i % 4]
  end
  start_on = history_start + rng.rand(0..240)
  timeline << [ start_on, :start, customer, plan, rng.rand(1..12) ]
  if plan.interval == "month" && plan.currency == "EUR" && rng.rand < 0.35
    upgrade = { "starter" => :team, "team" => :business, "business" => :business }.fetch(plan.code)
    timeline << [ start_on + rng.rand(20..90), :change, customer, plans[upgrade], nil ]
  end
  timeline << [ start_on + rng.rand(60..200), :cancel, customer, nil, nil ] if rng.rand < 0.12
end

def bill_until(subscription, date)
  Billing::BillSubscription.call(subscription.id, today: date) if subscription
end

usage_profiles = {}
timeline.sort_by { |date, kind| [ date, kind == :start ? 0 : 1 ] }.each do |date, kind, customer, plan, seats|
  next if date > today

  subscription = customer.subscriptions.where.not(status: "canceled").first
  bill_until(subscription, date)
  subscription&.reload
  case kind
  when :start
    Subscriptions::Create.call(customer:, plan:, quantity: seats, start_on: date)
    usage_profiles[customer.id] = [ rng.rand(200..12_000), rng.rand(1..40) ] # API calls and GB per day
  when :change
    next unless subscription&.status == "active" && subscription.plan != plan

    Subscriptions::Change.call(subscription, plan:, effective_on: date)
  when :cancel
    Subscriptions::Cancel.call(subscription) if subscription&.status == "active"
  end
end

# Daily usage, ingested as the product would send it (idempotency key per
# customer, feature and day), then every subscription billed up to today.
customers.each do |customer|
  calls_per_day, gb = usage_profiles.fetch(customer.id)
  subscription = customer.subscriptions.order(:id).first
  (subscription.started_on...today).each_slice(30) do |days| # one batch per 30 days, inside the lateness window
    events = days.flat_map do |day|
      at = Time.utc(day.year, day.month, day.day, 12)
      [ { customer_id: customer.id, feature_key: "api_calls", quantity: (calls_per_day * rng.rand(0.5..1.5)).round + 1,
          occurred_at: at, idempotency_key: "seed-calls-#{day}" },
        { customer_id: customer.id, feature_key: "storage_gb_days", quantity: gb + (day - subscription.started_on).to_i / 30,
          occurred_at: at, idempotency_key: "seed-storage-#{day}" } ]
    end
    Usage::Ingest.call(events, now: events.last[:occurred_at] + 1.hour)
  end
end
Usage::Rollup.call
Subscription.billable.find_each { |subscription| bill_until(subscription, today) }

# Card customers: run every attempt that is due (the declined one goes
# through the whole dunning schedule).
5.times do
  PaymentAttempt.where(status: "scheduled", scheduled_for: ..Time.current).pluck(:id).each { |id| Dunning::Attempt.call(id) }
end

# Bank transfers for the other customers, in monthly camt.053 statements
# dropped in the SFTP inbox. Remittance texts vary like real ones: invoice
# number, payment reference, nothing useful, several invoices at once.
gateway = Sftp.gateway
payer_iban = ->(customer) { format("%s76%023d", customer.country == "US" ? "FR" : customer.country, customer.id * 7_919) }
transfers = Invoice.open.where("issued_on < ?", today - 10).includes(:customer).order(:issued_on).filter_map do |invoice|
  customer = invoice.customer
  next if customer.card_on_file? || rng.rand < 0.12 # some invoices stay unpaid (overdue)

  remittance = case rng.rand(10)
  when 0..4 then "#{invoice.number} #{customer.name.split.first.upcase}"
  when 5..6 then "VIR #{customer.payment_reference}"
  when 7 then "PAIEMENT FACTURE #{invoice.issued_on.strftime('%m/%Y')}"
  else "VIREMENT SEPA"
  end
  paid_on = [ invoice.due_on + rng.rand(-10..12), today - 1 ].min
  { amount: invoice.money(:total_minor), credit: true, booked_on: paid_on, reference: "BNK-#{invoice.id}",
    payer_name: customer.name.upcase.delete(".").truncate(28, omission: ""), payer_iban: payer_iban.call(customer), remittance: }
end
transfers.group_by { |t| [ t[:amount].currency, t[:booked_on].beginning_of_month ] }.each do |(currency, month), entries|
  account = currency == "USD" ? "IE29AIBK93115212345678" : "FR7630006000011234567890189"
  xml = Payments::Camt053.build(reference: "STMT-#{currency}-#{month.strftime('%Y%m')}", iban: account, currency:,
                                opening: Money.parse(currency == "USD" ? "25000.00" : "84000.00", currency),
                                entries: entries.sort_by { |e| e[:booked_on] })
  gateway.write("bank/inbox/camt053_#{currency.downcase}_#{month.strftime('%Y%m')}.xml", xml)
end
Payments::PollStatements.call(gateway:)
Payments::MatchRun.call(limit: 10_000)

ApiKey.find_or_create_by!(name: "demo") { |key| key.token_digest = ApiKey.digest("sk_demo_only_not_a_secret") }
WebhookEndpoint.create!(url: "https://hooks.example.test/proratio", secret: SecureRandom.hex(32),
                        event_types: %w[invoice.finalized invoice.paid subscription.past_due subscription.canceled])
OutboxEvent.pending.update_all(dispatched_at: Time.current) # history is not replayed to the demo endpoint

violations = Invariants::Checker.call
abort "Seeded data breaks invariants: #{violations.keys.join(', ')}" if violations.any?
puts "Seeded #{Customer.count} customers, #{Invoice.finalized.count} invoices, #{Payment.count} payments " \
     "(#{Payment.needing_attention.count} to reconcile). Demo API key: sk_demo_only_not_a_secret"
