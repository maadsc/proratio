class Invoice < ApplicationRecord
  STATUSES = %w[draft open paid void uncollectible].freeze

  belongs_to :customer
  belongs_to :subscription, optional: true
  has_many :lines, -> { order(:position) }, class_name: "InvoiceLine", dependent: :destroy, inverse_of: :invoice
  has_many :payment_allocations, dependent: :restrict_with_exception
  has_many :payment_attempts, dependent: :restrict_with_exception
  has_many :credit_notes, dependent: :restrict_with_exception
  has_many :revenue_entries, dependent: :restrict_with_exception

  validates :status, inclusion: { in: STATUSES }

  scope :finalized, -> { where.not(status: "draft") }
  scope :open, -> { where(status: "open") }

  def amount_due_minor = total_minor - amount_paid_minor - amount_credited_minor
  def finalized? = status != "draft"
  def money(attribute) = Money.new(public_send(attribute), currency)
  def overdue?(today = Date.current) = status == "open" && due_on < today
end
