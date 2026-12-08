class UsageCharge < ApplicationRecord
  belongs_to :subscription
  belongs_to :invoice, optional: true
end
