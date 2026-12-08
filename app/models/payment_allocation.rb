class PaymentAllocation < ApplicationRecord
  METHODS = %w[card reference exact_amount combination oldest_first manual ai_assisted].freeze

  belongs_to :payment
  belongs_to :invoice
end
