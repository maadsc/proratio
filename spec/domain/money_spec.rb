require "rails_helper"

RSpec.describe Money do
  describe ".parse" do
    it "converts exact decimal strings to minor units" do
      expect(described_class.parse("1234.50", "EUR").minor).to eq(123_450)
      expect(described_class.parse("12000", "JPY").minor).to eq(12_000)
      expect(described_class.parse("-0.01", "EUR").minor).to eq(-1)
    end

    it "refuses more decimals than the currency has" do
      expect { described_class.parse("12.345", "EUR") }.to raise_error(ArgumentError, /more decimals/)
      expect { described_class.parse("10.5", "JPY") }.to raise_error(ArgumentError)
    end

    it "refuses floats and malformed input" do
      expect { described_class.parse(0.1, "EUR") }.to raise_error(Money::FloatNotAllowed)
      expect { described_class.parse("1,5", "EUR") }.to raise_error(ArgumentError)
      expect { described_class.parse("1e3", "EUR") }.to raise_error(ArgumentError)
    end
  end

  describe ".from_decimal" do
    it "rounds half up by default and half even on request" do
      expect(described_class.from_decimal("0.125", "EUR").minor).to eq(13)
      expect(described_class.from_decimal("0.125", "EUR", rounding: :half_even).minor).to eq(12)
      expect(described_class.from_decimal("-0.125", "EUR").minor).to eq(-13)
    end

    it "rounds Rationals exactly, without an intermediate decimal" do
      expect(described_class.from_decimal(Rational(1, 3), "EUR").minor).to eq(33)
      expect(described_class.from_decimal(Rational(2, 3), "EUR").minor).to eq(67)
    end
  end

  it "never mixes currencies" do
    expect { described_class.new(100, "EUR") + described_class.new(100, "USD") }.to raise_error(Money::CurrencyMismatch)
    expect(described_class.new(100, "EUR") <=> described_class.new(100, "USD")).to be_nil
  end

  it "formats amounts from integers" do
    expect(described_class.new(123_405, "EUR").to_s).to eq("1234.05 EUR")
    expect(described_class.new(-5, "EUR").amount_string).to eq("-0.05")
    expect(described_class.new(1_500, "JPY").to_s).to eq("1500 JPY")
  end

  it "allocates without losing a cent" do
    parts = described_class.new(10_000, "EUR").allocate([ 1, 1, 1 ])
    expect(parts.map(&:minor)).to eq([ 3_334, 3_333, 3_333 ])
  end
end
