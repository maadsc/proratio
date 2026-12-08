require "rails_helper"

RSpec.describe Revenue::Schedule do
  it "spreads an amount over the days of its period, month by month, to the cent" do
    split = described_class.split(99_000, Date.new(2026, 11, 15)...Date.new(2027, 2, 15))
    expect(split).to eq(Date.new(2026, 11, 1) => 17_217, Date.new(2026, 12, 1) => 33_359,
                        Date.new(2027, 1, 1) => 33_359, Date.new(2027, 2, 1) => 15_065)
    expect(split.values.sum).to eq(99_000)
  end

  it "splits credits like charges" do
    expect(described_class.split(-1_000, Date.new(2026, 1, 20)...Date.new(2026, 2, 20)).values.sum).to eq(-1_000)
  end
end
