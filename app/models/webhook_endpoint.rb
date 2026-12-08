class WebhookEndpoint < ApplicationRecord
  has_many :deliveries, class_name: "WebhookDelivery", dependent: :destroy

  validates :url, format: { with: /\A#{URI::DEFAULT_PARSER.make_regexp(%w[https http])}\z/ }
  validates :secret, presence: true

  scope :active, -> { where(active: true) }

  def subscribed_to?(event_type) = event_types.empty? || event_types.include?(event_type)

  # Secrets that sign a delivery right now: both of them during a rotation,
  # so receivers can switch to the new secret at their own pace.
  def signing_secrets(now = Time.current)
    in_grace = previous_secret.present? && previous_secret_expires_at.present? && previous_secret_expires_at > now
    in_grace ? [ secret, previous_secret ] : [ secret ]
  end

  def rotate_secret!(grace: 24.hours)
    update!(previous_secret: secret, previous_secret_expires_at: grace.from_now, secret: SecureRandom.hex(32))
  end
end
