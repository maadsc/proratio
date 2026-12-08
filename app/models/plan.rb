class Plan < ApplicationRecord
  INTERVALS = %w[month year].freeze

  has_many :metered_components, dependent: :restrict_with_exception
  has_many :subscriptions, dependent: :restrict_with_exception

  validates :code, :name, presence: true
  validates :interval, inclusion: { in: INTERVALS }
  validates :currency, format: { with: /\A[A-Z]{3}\z/ }
  validates :unit_amount_minor, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  def unit_price = Money.new(unit_amount_minor, currency)
  def months_per_period = interval == "year" ? 12 : 1
end
