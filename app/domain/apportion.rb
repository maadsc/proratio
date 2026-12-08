# Splits an integer total into integer parts proportional to weights, with
# the largest remainder method (Hamilton): every part gets the floor of its
# exact share, then the units left over go one by one to the largest
# fractional remainders. Guarantees:
#  - the parts sum to exactly the total;
#  - each part differs from its exact share by less than one unit;
#  - ties are broken by position, so the result is deterministic.
#
# Used to spread an invoice line over the days of its service period
# (revenue recognition) and to split a payment across invoices.
module Apportion
  module_function

  # @param total [Integer] may be negative (credits are split like charges)
  # @param weights [Array<Integer, Rational>] non-negative, at least one > 0
  # @return [Array<Integer>]
  def split(total, weights)
    raise ArgumentError, "total must be an Integer" unless total.is_a?(Integer)
    raise ArgumentError, "weights must not be empty" if weights.empty?
    raise ArgumentError, "weights must be non-negative" if weights.any?(&:negative?)

    weight_sum = weights.sum(Rational(0))
    raise ArgumentError, "at least one weight must be positive" if weight_sum.zero?

    return split(-total, weights).map(&:-@) if total.negative?

    exact = weights.map { |w| Rational(total) * w / weight_sum }
    parts = exact.map(&:floor)
    leftover = total - parts.sum

    exact.each_with_index
         .sort_by { |share, index| [ -(share - share.floor), index ] }
         .first(leftover)
         .each { |_, index| parts[index] += 1 }
    parts
  end
end
