# Amount waiting for the next invoice of a customer: proration, credit
# carried forward from a negative invoice, manual adjustment.
class PendingItem < ApplicationRecord
  KINDS = %w[proration_credit proration_charge credit_carried_forward adjustment].freeze

  belongs_to :customer
  belongs_to :subscription, optional: true
  belongs_to :invoice, optional: true

  scope :uninvoiced, -> { where(invoice_id: nil) }

  validates :kind, inclusion: { in: KINDS }
  validates :source_key, :description, presence: true
end
