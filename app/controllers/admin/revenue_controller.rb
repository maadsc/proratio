module Admin
  # Billed vs recognised revenue per month: what was invoiced in a month is
  # not what was earned in it (annual plans, mid-period changes, credits).
  class RevenueController < ApplicationController
    def show
      @year = params.fetch(:year, Date.current.year).to_i
      range = Date.new(@year, 1, 1)..Date.new(@year, 12, 31)
      @recognised = RevenueEntry.where(month: range).group(:currency, :month).sum(:amount_minor)
      @billed = Invoice.finalized.where(issued_on: range)
                       .group(:currency, Arel.sql("date_trunc('month', issued_on)::date"))
                       .sum(:subtotal_minor)
      @currencies = (@recognised.keys + @billed.keys).map(&:first).uniq.sort
      @months = (1..12).map { |m| Date.new(@year, m, 1) }
    end
  end
end
