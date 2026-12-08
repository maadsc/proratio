class Customer < ApplicationRecord
  # Unambiguous alphabet (no 0/O, 1/I) for a code read off bank statements.
  REFERENCE_ALPHABET = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ".chars.freeze

  has_many :subscriptions, dependent: :restrict_with_exception
  has_many :invoices, dependent: :restrict_with_exception
  has_many :payments, dependent: :restrict_with_exception
  has_many :pending_items, dependent: :restrict_with_exception
  has_many :payer_aliases, dependent: :destroy

  validates :name, :email, :external_ref, presence: true
  validates :currency, format: { with: /\A[A-Z]{3}\z/ }
  validates :country, format: { with: /\A[A-Z]{2}\z/ }
  validates :tax_rate, numericality: { greater_than_or_equal_to: 0, less_than: 1 }

  before_validation :assign_payment_reference, on: :create

  def live_subscription = subscriptions.where.not(status: "canceled").first

  # Called inside the transaction that changes entitlements, so the cache key
  # changes atomically with the data (see Entitlements::Resolver).
  def bump_entitlements_version!
    self.class.where(id:).update_all("entitlements_version = entitlements_version + 1, updated_at = now()")
  end

  private

  def assign_payment_reference
    self.payment_reference ||= "PRT-#{Array.new(6) { REFERENCE_ALPHABET.sample(random: SecureRandom) }.join}"
  end
end
