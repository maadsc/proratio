# A name or IBAN a customer has paid under. The embedding powers the
# similarity search that finds candidate customers for an unidentified bank
# transfer (see Ai::Candidates).
class PayerAlias < ApplicationRecord
  belongs_to :customer
  has_neighbors :embedding
end
