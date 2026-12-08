require "rails_helper"

RSpec.describe Billing::Calendar do
  def boundaries(start, anchor, count, interval: "month")
    count.times.each_with_object([ start ]) do |_, dates|
      dates << described_class.next_boundary(dates.last, anchor_day: anchor, interval:)
    end
  end

  it "clamps short months and returns to the anchor day" do
    expect(boundaries(Date.new(2026, 1, 31), 31, 4))
      .to eq([ Date.new(2026, 1, 31), Date.new(2026, 2, 28), Date.new(2026, 3, 31), Date.new(2026, 4, 30), Date.new(2026, 5, 31) ])
  end

  it "handles leap years for yearly plans" do
    expect(boundaries(Date.new(2028, 2, 29), 29, 2, interval: "year"))
      .to eq([ Date.new(2028, 2, 29), Date.new(2029, 2, 28), Date.new(2030, 2, 28) ])
  end

  it "finds the period containing a date" do
    period = described_class.period_containing(Date.new(2026, 3, 5), started_on: Date.new(2026, 1, 31), anchor_day: 31,
                                                                     interval: "month")
    expect(period).to eq(Date.new(2026, 2, 28)...Date.new(2026, 3, 31))
  end
end
