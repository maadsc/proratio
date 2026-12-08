class WebhookDelivery < ApplicationRecord
  belongs_to :outbox_event
  belongs_to :webhook_endpoint

  def delivered? = status == "delivered"
  def dead? = status == "dead"
end
