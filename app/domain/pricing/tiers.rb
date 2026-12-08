module Pricing
  # Tiered prices for a metered feature.
  #
  #   graduated: each unit is priced by the tier it falls in
  #              (first 1 000 calls free, the next 9 000 at 0.002, ...)
  #   volume:    every unit is priced at the rate of the tier the total
  #              falls in (10 500 calls -> all at the 10 001+ rate)
  #
  # Each tier may also carry a flat fee, charged once when the quantity
  # reaches that tier. Unit prices are exact decimals in major units (they
  # can be smaller than a cent); the total is rounded to minor units once,
  # at the end, never tier by tier.
  class Tiers
    MODELS = %w[graduated volume].freeze

    class Invalid < ArgumentError; end

    Tier = Data.define(:up_to, :unit_amount, :flat_amount_minor)
    Price = Data.define(:quantity, :amount, :breakdown)

    attr_reader :model, :tiers

    def initialize(model, tiers)
      raise Invalid, "unknown pricing model #{model.inspect}" unless MODELS.include?(model)

      @model = model
      @tiers = parse(tiers)
      freeze
    end

    # @param quantity [Integer]
    # @param currency [String]
    # @return [Price] amount is a Money; breakdown explains the computation
    def price(quantity, currency)
      raise ArgumentError, "quantity must be a non-negative Integer" unless quantity.is_a?(Integer) && quantity >= 0

      exact_minor, breakdown = model == "graduated" ? graduated(quantity, currency) : volume(quantity, currency)
      Price.new(quantity:, amount: Money.from_decimal(exact_minor / scale(currency), currency), breakdown:)
    end

    private

    def scale(currency) = 10**Money.exponent(currency)

    def graduated(quantity, currency)
      total = Rational(0)
      breakdown = []
      lower = 0
      tiers.each do |tier|
        break if quantity <= lower

        upper = tier.up_to ? [ quantity, tier.up_to ].min : quantity
        units = upper - lower
        amount = (Rational(tier.unit_amount) * units * scale(currency)) + tier.flat_amount_minor
        total += amount
        breakdown << { from: lower + 1, to: upper, units:, unit_amount: tier.unit_amount.to_s("F"),
                       flat_amount_minor: tier.flat_amount_minor }
        lower = tier.up_to || quantity
      end
      [ total, breakdown ]
    end

    def volume(quantity, currency)
      return [ Rational(0), [] ] if quantity.zero?

      tier = tiers.find { |t| t.up_to.nil? || quantity <= t.up_to }
      amount = (Rational(tier.unit_amount) * quantity * scale(currency)) + tier.flat_amount_minor
      [ amount, [ { from: 1, to: quantity, units: quantity, unit_amount: tier.unit_amount.to_s("F"),
                    flat_amount_minor: tier.flat_amount_minor } ] ]
    end

    def parse(raw)
      raise Invalid, "tiers must be a non-empty array" unless raw.is_a?(Array) && raw.any?

      parsed = raw.map { |t| t.respond_to?(:to_h) ? t.to_h.stringify_keys : t }.map do |t|
        up_to = t["up_to"]
        raise Invalid, "up_to must be a positive integer or null" unless up_to.nil? || (up_to.is_a?(Integer) && up_to.positive?)

        unit = Money.decimal(t.fetch("unit_amount", "0")) # a Float is refused, not stringified
        raise Invalid, "unit_amount must be >= 0" if unit.negative?

        flat = t.fetch("flat_amount_minor", 0)
        raise Invalid, "flat_amount_minor must be a non-negative integer" unless flat.is_a?(Integer) && flat >= 0

        Tier.new(up_to:, unit_amount: unit, flat_amount_minor: flat)
      end
      validate_order!(parsed)
      parsed.freeze
    rescue ArgumentError => e
      raise e if e.is_a?(Invalid)

      raise Invalid, e.message
    end

    def validate_order!(parsed)
      bounds = parsed.map(&:up_to)
      raise Invalid, "the last tier must be open-ended (up_to: null)" unless bounds.last.nil?
      raise Invalid, "only the last tier may be open-ended" if bounds[0...-1].any?(&:nil?)
      raise Invalid, "tiers must be in strictly increasing order" unless bounds[0...-1].each_cons(2).all? { |a, b| a < b }
    end
  end
end
