require "rails_helper"

RSpec.describe "Usage metering" do
  let(:customer) { create(:customer) }
  let(:now) { Time.utc(2026, 3, 10, 12) }

  describe Usage::Ingest do
    it "accepts a batch once, however many times it is retried" do
      batch = [ usage(customer, 5, at: now - 1.hour, key: "evt-1"), usage(customer, 7, at: now - 1.hour, key: "evt-2") ]

      first = described_class.call(batch, now:)
      retry_result = described_class.call(batch, now:)

      expect([ first.accepted, first.duplicates ]).to eq([ 2, 0 ])
      expect([ retry_result.accepted, retry_result.duplicates ]).to eq([ 0, 2 ])
      expect(UsageEvent.sum(:quantity)).to eq(12)
    end

    it "rejects bad events one by one and keeps the good ones" do
      result = described_class.call([
        usage(customer, 1, at: now),
        usage(customer, 0, at: now),
        usage(customer, 1, at: now, feature: "API Calls"),
        usage(customer, 1, at: now + 1.hour),
        usage(customer, 1, at: now - 40.days),
        usage(customer, 1, at: now).merge(customer_id: nil),
        usage(customer, 1, at: now).merge(occurred_at: "yesterday")
      ], now:)

      expect(result.accepted).to eq(1)
      expect(result.rejected.map { |r| r[:index] }).to eq([ 1, 2, 3, 4, 5, 6 ])
      expect(result.rejected.map { |r| r[:error] }).to include("occurred_at is in the future", "unknown customer",
                                                               "occurred_at is older than the re-rating window")
    end

    it "refuses oversized batches" do
      expect { described_class.new(Array.new(1_001) { {} }) }.to raise_error(Usage::Ingest::BatchTooLarge)
    end

    it "stores events in their monthly partition" do
      described_class.call([ usage(customer, 1, at: now) ], now:)
      partition = ActiveRecord::Base.connection.select_value("SELECT tableoid::regclass::text FROM usage_events")
      expect(partition).to eq("usage_events_2026_03")
    end
  end

  describe Usage::Rollup do
    it "recomputes the flagged hours from the events, idempotently" do
      Usage::Ingest.call([ usage(customer, 5, at: Time.utc(2026, 3, 10, 9, 5)), usage(customer, 3, at: Time.utc(2026, 3, 10, 9, 55)),
                           usage(customer, 2, at: Time.utc(2026, 3, 10, 10, 1)) ], now:)

      expect(described_class.call).to eq(2)
      expect(UsageRollup.order(:hour).pluck(:quantity)).to eq([ 8, 2 ])

      Usage::Ingest.call([ usage(customer, 4, at: Time.utc(2026, 3, 10, 9, 30)) ], now:)
      described_class.call
      described_class.call # nothing flagged: no-op
      expect(UsageRollup.order(:hour).pluck(:quantity)).to eq([ 12, 2 ])
    end

    it "finishes the work of a run that crashed after claiming the set" do
      Usage::Ingest.call([ usage(customer, 5, at: now) ], now:)
      described_class.claim("crashed-run") # claimed, never processed

      Usage::Ingest.call([ usage(customer, 1, at: now + 1.minute) ], now:)
      described_class.call

      expect(UsageRollup.sole.quantity).to eq(6)
      expect(Infra::RedisPool.with { |r| r.keys("proratio:usage:*") }).to be_empty
    end
  end

  describe Usage::Partitions do
    it "creates the coming months' partitions, idempotently" do
      described_class.ensure_ahead!(from: Date.new(2027, 11, 15), months: 3)
      described_class.ensure_ahead!(from: Date.new(2027, 11, 15), months: 3)
      expect(described_class.list).to include("usage_events_2028_01", "usage_events_2028_02")
    end
  end
end
