module Revenue
  # Spreads an amount over the days of its service period and sums it by
  # calendar month (revenue is earned as the service is delivered, not when
  # it is invoiced).
  #
  #   990.00 EUR billed for Nov 15 -> Feb 15 (92 days):
  #     Nov 16 days, Dec 31, Jan 31, Feb 14  ->  172.17 + 333.59 + 333.59 + 150.65
  #
  # The split is done on days with the largest remainder method, so the months
  # always add up to the invoiced amount, to the cent.
  module Schedule
    module_function

    # @param amount_minor [Integer] may be negative (credit lines)
    # @param period [Range<Date>] end exclusive
    # @return [Hash{Date => Integer}] first day of month => minor units
    def split(amount_minor, period)
      raise ArgumentError, "empty service period" unless period.end > period.begin

      months = days_by_month(period)
      parts = Apportion.split(amount_minor, months.values)
      months.keys.zip(parts).to_h
    end

    def days_by_month(period)
      result = {}
      cursor = period.begin
      while cursor < period.end
        month = cursor.beginning_of_month
        stop = [ month.next_month, period.end ].min
        result[month] = (stop - cursor).to_i
        cursor = stop
      end
      result
    end
  end
end
