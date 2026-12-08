module Billing
  # Mid-period change of a subscription (plan or seats): the customer is
  # credited the unused part of what they paid in advance and charged the
  # remaining part of the new price, both pro rata temporis to the day.
  #
  #   period Nov 10 -> Dec 10 (30 days), upgrade on Nov 25: 15 days remain
  #   credit = -old price x 15/30, charge = new price x 15/30
  #
  # Each amount is computed on an exact Rational and rounded once (half up).
  # Credit and charge are rounded separately because they appear as two
  # separate invoice lines and each line must be exactly reproducible.
  module Proration
    Result = Data.define(:credit, :charge, :days_remaining, :period_days) do
      def net = credit + charge
    end

    module_function

    # @param period [Range<Date>] current period, end exclusive
    # @param old_amount [Money] price of the period before the change
    # @param new_amount [Money] price of the period after the change
    def call(period:, effective_on:, old_amount:, new_amount:)
      unless effective_on >= period.begin && effective_on < period.end
        raise ArgumentError, "#{effective_on} is outside the current period #{period.begin}...#{period.end}"
      end

      period_days = Calendar.days(period)
      remaining = (period.end - effective_on).to_i
      fraction = Rational(remaining, period_days)

      Result.new(
        credit: -Money.new((old_amount.minor * fraction).round(half: :up), old_amount.currency),
        charge: Money.new((new_amount.minor * fraction).round(half: :up), new_amount.currency),
        days_remaining: remaining,
        period_days:
      )
    end
  end
end
