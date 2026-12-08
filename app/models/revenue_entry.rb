class RevenueEntry < ApplicationRecord
  belongs_to :invoice_line
  belongs_to :invoice
  belongs_to :credit_note, optional: true
end
