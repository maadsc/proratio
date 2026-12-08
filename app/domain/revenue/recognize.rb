module Revenue
  # Writes the revenue entries of a finalized invoice (one row per line and
  # month), and the reversal entries of a credit note.
  module Recognize
    # Lines that move a balance rather than sell a service.
    NON_REVENUE_KINDS = %w[credit_carried_forward].freeze

    module_function

    def invoice!(invoice)
      rows = invoice.lines.reject { |line| NON_REVENUE_KINDS.include?(line.kind) }.flat_map do |line|
        schedule_for(line, invoice).map do |month, amount|
          { invoice_line_id: line.id, invoice_id: invoice.id, month:, currency: invoice.currency,
            amount_minor: amount, created_at: Time.current }
        end
      end
      RevenueEntry.insert_all!(rows) if rows.any?
    end

    # Revenue already recognised stays in its month; the reversal of a past
    # month is booked in the month of the credit note (closed months are never
    # restated), the reversal of a future month in that future month.
    def reverse!(credit_note, today:)
      current_month = today.beginning_of_month
      reversals = Hash.new(0)
      RevenueEntry.where(invoice_id: credit_note.invoice_id, credit_note_id: nil).find_each do |entry|
        reversals[[ entry.invoice_line_id, [ entry.month, current_month ].max, entry.currency ]] -= entry.amount_minor
      end
      rows = reversals.reject { |_, amount| amount.zero? }.map do |(line_id, month, currency), amount|
        { invoice_line_id: line_id, invoice_id: credit_note.invoice_id, credit_note_id: credit_note.id, month:,
          currency:, amount_minor: amount, created_at: Time.current }
      end
      RevenueEntry.insert_all!(rows) if rows.any?
    end

    def schedule_for(line, invoice)
      return { invoice.issued_on.beginning_of_month => line.amount_minor } unless line.period_start && line.period_end
      return {} if line.amount_minor.zero?

      Schedule.split(line.amount_minor, line.period_start...line.period_end).reject { |_, amount| amount.zero? }
    end
  end
end
