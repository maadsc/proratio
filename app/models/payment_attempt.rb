class PaymentAttempt < ApplicationRecord
  belongs_to :invoice
end
