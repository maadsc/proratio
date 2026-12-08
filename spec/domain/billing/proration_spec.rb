require "rails_helper"

RSpec.describe Billing::Proration do
  let(:period) { Date.new(2026, 11, 10)...Date.new(2026, 12, 10) }

  it "credits the unused part and charges the rest, to the day" do
    result = described_class.call(period:, effective_on: Date.new(2026, 11, 25),
                                  old_amount: Money.parse("49.00", "EUR"), new_amount: Money.parse("99.00", "EUR"))
    expect(result.days_remaining).to eq(15)
    expect(result.period_days).to eq(30)
    expect(result.credit).to eq(Money.parse("-24.50", "EUR"))
    expect(result.charge).to eq(Money.parse("49.50", "EUR"))
    expect(result.net).to eq(Money.parse("25.00", "EUR"))
  end

  it "rounds each line half up on the exact fraction" do
    # 10.00 x 7/30 = 2.3333.. -> 2.33 ; 20.00 x 7/30 = 4.6666.. -> 4.67
    result = described_class.call(period:, effective_on: Date.new(2026, 12, 3),
                                  old_amount: Money.parse("10.00", "EUR"), new_amount: Money.parse("20.00", "EUR"))
    expect([ result.credit.minor, result.charge.minor ]).to eq([ -233, 467 ])
  end

  it "charges the full period on its first day and refuses dates outside it" do
    full = described_class.call(period:, effective_on: period.begin, old_amount: Money.parse("49.00", "EUR"),
                                new_amount: Money.parse("99.00", "EUR"))
    expect(full.net).to eq(Money.parse("50.00", "EUR"))
    expect { described_class.call(period:, effective_on: period.end, old_amount: Money.zero("EUR"), new_amount: Money.zero("EUR")) }
      .to raise_error(ArgumentError)
  end
end
