module Invoicing
  # Gapless, yearly document numbers: INV-2026-000001, INV-2026-000002, ...
  #
  # A PostgreSQL sequence is fast but not transactional: a rolled-back
  # transaction burns its number and leaves a hole, which invoicing rules do
  # not allow. Here the counter is a row updated *inside* the transaction that
  # finalizes the document:
  #  - the UPDATE takes a row lock, held until COMMIT, so concurrent
  #    finalizations of the same series take their numbers one after another;
  #  - a ROLLBACK undoes the increment, so the number is handed out again.
  # The cost is that finalizations of one series are serialized; they are
  # short transactions, and each series/year has its own row.
  module Numbering
    FORMAT = "%<series>s-%<year>d-%<sequence>06d".freeze

    module_function

    # Must run inside the transaction that persists the document.
    # @return [Array(Integer, String)] sequence number and formatted number
    def next!(series, fiscal_year)
      raise "Invoicing::Numbering.next! must run inside a transaction" unless ActiveRecord::Base.connection.transaction_open?

      sequence = ActiveRecord::Base.connection.select_value(ActiveRecord::Base.sanitize_sql_array([ <<~SQL, series, fiscal_year ]))
        INSERT INTO document_number_series (series, fiscal_year, next_value, created_at, updated_at)
        VALUES (?, ?, 2, now(), now())
        ON CONFLICT (series, fiscal_year)
          DO UPDATE SET next_value = document_number_series.next_value + 1, updated_at = now()
        RETURNING next_value - 1
      SQL
      [ sequence, format(FORMAT, series:, year: fiscal_year, sequence:) ]
    end
  end
end
