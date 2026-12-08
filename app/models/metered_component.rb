class MeteredComponent < ApplicationRecord
  belongs_to :plan

  validates :feature_key, :unit_label, presence: true
  validates :pricing_model, inclusion: { in: Pricing::Tiers::MODELS }
  validate :tiers_well_formed

  def pricing = Pricing::Tiers.new(pricing_model, tiers)

  private

  def tiers_well_formed
    Pricing::Tiers.new(pricing_model, tiers)
  rescue Pricing::Tiers::Invalid => e
    errors.add(:tiers, e.message)
  end
end
