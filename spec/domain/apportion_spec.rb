require "rails_helper"

RSpec.describe Apportion do
  it "always sums to the total" do
    expect(described_class.split(100, [ 1, 1, 1 ])).to eq([ 34, 33, 33 ])
    expect(described_class.split(-100, [ 1, 1, 1 ]).sum).to eq(-100)
    expect(described_class.split(7, [ 0, 5, 0 ])).to eq([ 0, 7, 0 ])
  end

  it "keeps every part within one unit of its exact share (property)" do
    random = Random.new(42)
    200.times do
      total = random.rand(-1_000_000..1_000_000)
      weights = Array.new(random.rand(1..12)) { random.rand(0..500) }
      weights[0] = 1 if weights.all?(&:zero?)
      parts = described_class.split(total, weights)

      expect(parts.sum).to eq(total)
      parts.zip(weights).each do |part, weight|
        exact = Rational(total * weight, weights.sum)
        expect((part - exact).abs).to be < 1
      end
    end
  end
end
