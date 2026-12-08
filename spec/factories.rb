FactoryBot.define do
  factory :plan do
    sequence(:code) { |n| "team-#{n}" }
    name { "Team" }
    currency { "EUR" }
    interval { "month" }
    unit_amount_minor { 4_900 }
    features { { "sso" => false, "audit_log" => true } }

    trait :yearly do
      interval { "year" }
      unit_amount_minor { 49_000 }
    end

    trait :with_api_calls do
      after(:create) do |plan|
        create(:metered_component, plan:)
      end
    end
  end

  factory :metered_component do
    plan
    feature_key { "api_calls" }
    unit_label { "API calls" }
    pricing_model { "graduated" }
    tiers do
      [ { "up_to" => 1_000, "unit_amount" => "0" },
        { "up_to" => 10_000, "unit_amount" => "0.002" },
        { "up_to" => nil, "unit_amount" => "0.001" } ]
    end
  end

  factory :customer do
    sequence(:name) { |n| "Northwind Labs #{n}" }
    sequence(:email) { |n| "billing#{n}@example.test" }
    sequence(:external_ref) { |n| "cus_#{n.to_s.rjust(6, '0')}" }
    currency { "EUR" }
    country { "FR" }
    tax_rate { "0.2" }
    card_on_file { false }
  end

  factory :payment do
    source { "bank_transfer" }
    sequence(:provider_ref) { |n| "TRF-#{n}" }
    currency { "EUR" }
    amount_minor { 5_880 }
    received_on { Date.new(2026, 3, 20) }
  end

  factory :webhook_endpoint do
    url { "https://hooks.example.test/proratio" }
    secret { SecureRandom.hex(32) }
  end
end
