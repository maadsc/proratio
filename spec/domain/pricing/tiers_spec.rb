require "rails_helper"

RSpec.describe Pricing::Tiers do
  let(:tiers) do
    [ { "up_to" => 1_000, "unit_amount" => "0" },
      { "up_to" => 10_000, "unit_amount" => "0.002" },
      { "up_to" => nil, "unit_amount" => "0.001" } ]
  end

  describe "graduated" do
    subject(:pricing) { described_class.new("graduated", tiers) }

    it "prices each unit by the tier it falls in" do
      expect(pricing.price(500, "EUR").amount).to eq(Money.parse("0", "EUR"))
      expect(pricing.price(1_001, "EUR").amount).to eq(Money.parse("0.00", "EUR")) # 0.002 rounds to 0.00
      expect(pricing.price(10_000, "EUR").amount).to eq(Money.parse("18.00", "EUR"))
      expect(pricing.price(25_000, "EUR").amount).to eq(Money.parse("33.00", "EUR"))
    end

    it "rounds once, on the total, not tier by tier" do
      # 1 003 units: 3 x 0.002 = 0.006 -> 0.01. Rounding each tier would also give 0.01 here,
      # but 1 001 + 1 001 units billed separately would give 0.00 + 0.00.
      expect(pricing.price(1_003, "EUR").amount.minor).to eq(1)
    end

    it "explains the computation" do
      breakdown = pricing.price(12_000, "EUR").breakdown
      expect(breakdown.map { |t| t[:units] }).to eq([ 1_000, 9_000, 2_000 ])
    end
  end

  describe "volume" do
    subject(:pricing) { described_class.new("volume", tiers) }

    it "prices every unit at the rate of the tier the total falls in" do
      expect(pricing.price(5_000, "EUR").amount).to eq(Money.parse("10.00", "EUR"))
      expect(pricing.price(20_000, "EUR").amount).to eq(Money.parse("20.00", "EUR"))
      expect(pricing.price(0, "EUR").amount).to eq(Money.zero("EUR"))
    end
  end

  it "adds flat fees once per tier reached" do
    pricing = described_class.new("graduated", [ { "up_to" => 10, "unit_amount" => "0", "flat_amount_minor" => 1_000 },
                                                 { "up_to" => nil, "unit_amount" => "1.50", "flat_amount_minor" => 500 } ])
    expect(pricing.price(5, "EUR").amount.minor).to eq(1_000)
    expect(pricing.price(12, "EUR").amount.minor).to eq(1_000 + 500 + 300)
  end

  it "prices sub-cent rates in a zero-decimal currency" do
    pricing = described_class.new("graduated", [ { "up_to" => nil, "unit_amount" => "0.3" } ])
    expect(pricing.price(5, "JPY").amount).to eq(Money.new(2, "JPY")) # 1.5 -> 2
  end

  it "rejects malformed tiers" do
    expect { described_class.new("graduated", []) }.to raise_error(described_class::Invalid)
    expect { described_class.new("graduated", [ { "up_to" => 10, "unit_amount" => "1" } ]) }
      .to raise_error(described_class::Invalid, /open-ended/)
    expect { described_class.new("graduated", [ { "up_to" => 10 }, { "up_to" => 5 }, { "up_to" => nil } ]) }
      .to raise_error(described_class::Invalid, /increasing/)
    expect { described_class.new("graduated", [ { "up_to" => nil, "unit_amount" => 0.5 } ]) }
      .to raise_error(described_class::Invalid)
    expect { described_class.new("stairstep", tiers) }.to raise_error(described_class::Invalid)
  end
end
