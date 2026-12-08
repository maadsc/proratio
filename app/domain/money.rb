# An amount in integer minor units (cents, pence, yen) and its ISO currency.
#
# Rules, because a cent that appears or disappears is a bug report:
#  - Floats are refused everywhere: 0.1 + 0.2 != 0.3 in binary floating point.
#  - Two currencies never mix implicitly.
#  - Rounding happens only where a decimal becomes minor units
#    (Money.from_decimal), with an explicit mode.
#  - Splitting an amount (Money#allocate) never loses or creates a unit.
class Money
  include Comparable

  class CurrencyMismatch < ArgumentError; end
  class FloatNotAllowed < ArgumentError; end

  # ISO 4217 minor-unit exponents for the currencies we bill in.
  EXPONENTS = { "EUR" => 2, "USD" => 2, "GBP" => 2, "CHF" => 2, "SEK" => 2, "DKK" => 2, "PLN" => 2, "JPY" => 0 }.freeze

  # Commercial rounding (half away from zero) for amounts printed on invoices.
  DEFAULT_ROUNDING = :half_up

  attr_reader :minor, :currency

  def self.exponent(currency)
    EXPONENTS.fetch(currency) { raise ArgumentError, "unsupported currency #{currency.inspect}" }
  end

  def self.zero(currency) = new(0, currency)

  # Parses user or file input into an exact decimal; refuses floats.
  def self.decimal(value)
    case value
    when BigDecimal then value
    when Integer then BigDecimal(value)
    when Rational then BigDecimal(value, 30)
    when String
      raise ArgumentError, "invalid decimal #{value.inspect}" unless value.strip.match?(/\A-?\d+(\.\d+)?\z/)

      BigDecimal(value.strip)
    when Float then raise FloatNotAllowed, "refusing float #{value.inspect}: pass a String, Integer or BigDecimal"
    else raise ArgumentError, "cannot convert #{value.class} to a decimal"
    end
  end

  # "12.345" EUR -> 1235 cents (half_up). Any exact numeric is accepted;
  # Rationals are rounded without an intermediate BigDecimal.
  def self.from_decimal(amount, currency, rounding: DEFAULT_ROUNDING)
    scale = 10**exponent(currency)
    exact = amount.is_a?(Rational) ? amount * scale : Rational(decimal(amount)) * scale
    new(exact.round(half: rounding == :half_even ? :even : :up), currency)
  end

  # Exact conversion only: "12.34" EUR -> 1234, "12.345" EUR -> error.
  def self.parse(amount, currency)
    scaled = decimal(amount) * (10**exponent(currency))
    raise ArgumentError, "#{amount} has more decimals than #{currency} allows" unless scaled.frac.zero?

    new(scaled.to_i, currency)
  end

  def initialize(minor, currency)
    raise FloatNotAllowed, "refusing float #{minor.inspect}" if minor.is_a?(Float)
    raise ArgumentError, "minor units must be an Integer, got #{minor.class}" unless minor.is_a?(Integer)

    self.class.exponent(currency)
    @minor = minor
    @currency = currency
    freeze
  end

  def +(other) = Money.new(minor + same_currency!(other).minor, currency)
  def -(other) = Money.new(minor - same_currency!(other).minor, currency)
  def -@ = Money.new(-minor, currency)
  def abs = Money.new(minor.abs, currency)

  def <=>(other)
    return nil unless other.is_a?(Money) && other.currency == currency

    minor <=> other.minor
  end

  def zero? = minor.zero?
  def positive? = minor.positive?
  def negative? = minor.negative?

  def to_d = BigDecimal(minor) / (10**self.class.exponent(currency))

  # "1234.50" for 123450 EUR cents: built from integers, never via a Float.
  def amount_string
    exponent = self.class.exponent(currency)
    return minor.to_s if exponent.zero?

    units, fraction = minor.abs.divmod(10**exponent)
    "#{'-' if negative?}#{units}.#{fraction.to_s.rjust(exponent, '0')}"
  end

  def to_s = "#{amount_string} #{currency}"

  def inspect = "#<Money #{self}>"
  def hash = [ minor, currency ].hash
  def eql?(other) = other.is_a?(Money) && other.minor == minor && other.currency == currency
  alias == eql?

  # Splits the amount in proportion to the weights; the parts always add up
  # to exactly the original amount (largest remainder method).
  def allocate(weights) = Apportion.split(minor, weights).map { |part| Money.new(part, currency) }

  private

  def same_currency!(other)
    raise ArgumentError, "expected Money, got #{other.class}" unless other.is_a?(Money)
    raise CurrencyMismatch, "#{currency} vs #{other.currency}" unless other.currency == currency

    other
  end
end
