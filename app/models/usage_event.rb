# Partitioned by month on occurred_at (see db/structure.sql). Written in bulk
# by Usage::Ingest and read in aggregate by Usage::Rater, never row by row.
class UsageEvent < ApplicationRecord
  # A partitioned table's primary key must include the partition key.
  self.primary_key = %i[id occurred_at]

  belongs_to :customer
end
