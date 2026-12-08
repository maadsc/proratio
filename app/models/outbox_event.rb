class OutboxEvent < ApplicationRecord
  has_many :deliveries, class_name: "WebhookDelivery", dependent: :destroy

  scope :pending, -> { where(dispatched_at: nil) }

  def public_id = "evt_#{id}"
end
