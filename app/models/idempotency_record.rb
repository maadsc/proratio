class IdempotencyRecord < ApplicationRecord
  belongs_to :api_key

  def completed? = response_status.present?
end
