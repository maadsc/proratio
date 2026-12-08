class BankStatement < ApplicationRecord
  has_many :payments, dependent: :restrict_with_exception
end
