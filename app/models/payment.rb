class Payment < ApplicationRecord
  MATCH_STATUSES = %w[unmatched matched partially_matched suspense].freeze

  belongs_to :customer, optional: true
  belongs_to :bank_statement, optional: true
  has_many :allocations, class_name: "PaymentAllocation", dependent: :restrict_with_exception
  has_many :match_suggestions, dependent: :destroy

  scope :needing_attention, -> { where(match_status: %w[suspense partially_matched]) }

  def unallocated_minor = amount_minor - amount_allocated_minor
  def money(attribute = :amount_minor) = Money.new(public_send(attribute), currency)
end
