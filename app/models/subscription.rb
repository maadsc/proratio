class Subscription < ApplicationRecord
  STATUSES = %w[active past_due canceled].freeze

  belongs_to :customer
  belongs_to :plan
  has_many :invoices, dependent: :restrict_with_exception
  has_many :subscription_changes, dependent: :restrict_with_exception
  has_many :usage_charges, dependent: :restrict_with_exception

  validates :status, inclusion: { in: STATUSES }
  validates :quantity, numericality: { only_integer: true, greater_than: 0 }

  scope :billable, -> { where(status: %w[active past_due]) }

  def live? = status != "canceled"
  def recurring_amount_minor = plan.unit_amount_minor * quantity
end
