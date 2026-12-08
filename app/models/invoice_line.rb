class InvoiceLine < ApplicationRecord
  KINDS = %w[subscription usage usage_rerate proration_credit proration_charge credit_carried_forward adjustment].freeze

  belongs_to :invoice, inverse_of: :lines
  has_many :revenue_entries, dependent: :restrict_with_exception

  validates :kind, inclusion: { in: KINDS }
end
