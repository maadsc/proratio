module Billing
  # Billing period arithmetic. Periods are half-open date ranges
  # [start, end): the end date is the first day of the next period.
  #
  # A subscription renews on its anchor day. When a month is shorter than the
  # anchor, the renewal falls on the last day of that month and *returns* to
  # the anchor afterwards: anchor 31 renews on Jan 31, Feb 28, Mar 31, Apr 30.
  # (Naively adding one month to the previous renewal date would drift to the
  # 28th for ever after February.)
  module Calendar
    module_function

    # @return [Date] the period boundary that follows `from`
    def next_boundary(from, anchor_day:, interval:)
      months = interval == "year" ? 12 : 1
      target = from >> months # Date#>> clamps to the end of the month
      Date.new(target.year, target.month, [ anchor_day, Time.days_in_month(target.month, target.year) ].min)
    end

    # The period containing `date`, for a subscription started on `started_on`.
    def period_containing(date, started_on:, anchor_day:, interval:)
      raise ArgumentError, "#{date} is before the subscription started (#{started_on})" if date < started_on

      start = started_on
      loop do
        finish = next_boundary(start, anchor_day:, interval:)
        return start...finish if date < finish

        start = finish
      end
    end

    def days(range) = (range.end - range.begin).to_i
  end
end
