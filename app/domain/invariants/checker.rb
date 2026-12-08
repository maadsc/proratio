module Invariants
  # The money rules, as SQL queries that return the rows breaking them (empty
  # = healthy). The constraints and triggers make most of them impossible;
  # this checker is the independent audit that proves it on real data, run
  # hourly in production and at the end of every concurrency spec.
  module Checker
    CHECKS = {
      invoice_paid_matches_allocations: <<~SQL,
        SELECT i.id, i.number, i.amount_paid_minor, COALESCE(SUM(a.amount_minor), 0) AS allocated
        FROM invoices i LEFT JOIN payment_allocations a ON a.invoice_id = i.id
        GROUP BY i.id HAVING i.amount_paid_minor <> COALESCE(SUM(a.amount_minor), 0)
      SQL
      payment_allocated_matches_allocations: <<~SQL,
        SELECT p.id, p.amount_allocated_minor, COALESCE(SUM(a.amount_minor), 0) AS allocated
        FROM payments p LEFT JOIN payment_allocations a ON a.payment_id = p.id
        GROUP BY p.id HAVING p.amount_allocated_minor <> COALESCE(SUM(a.amount_minor), 0)
      SQL
      allocation_currency_consistent: <<~SQL,
        SELECT a.id FROM payment_allocations a
        JOIN payments p ON p.id = a.payment_id JOIN invoices i ON i.id = a.invoice_id
        WHERE p.currency <> i.currency OR (p.customer_id IS NOT NULL AND p.customer_id <> i.customer_id)
      SQL
      invoice_lines_sum_to_subtotal: <<~SQL,
        SELECT i.id, i.number, i.subtotal_minor, COALESCE(SUM(l.amount_minor), 0) AS lines
        FROM invoices i LEFT JOIN invoice_lines l ON l.invoice_id = i.id
        WHERE i.status <> 'draft'
        GROUP BY i.id HAVING i.subtotal_minor <> COALESCE(SUM(l.amount_minor), 0)
      SQL
      # Gapless: within a series and year, numbers are exactly 1..n.
      document_numbers_gapless: <<~SQL,
        SELECT series, fiscal_year, COUNT(*) AS issued, MAX(sequence_no) AS highest FROM (
          SELECT series, fiscal_year, sequence_no FROM invoices WHERE sequence_no IS NOT NULL
          UNION ALL
          SELECT series, fiscal_year, sequence_no FROM credit_notes
        ) d GROUP BY series, fiscal_year HAVING COUNT(*) <> MAX(sequence_no) OR MIN(sequence_no) <> 1
      SQL
      # Every cent invoiced as a service is recognised exactly once.
      revenue_matches_invoices: <<~SQL,
        SELECT l.id, l.amount_minor, COALESCE(SUM(r.amount_minor), 0) AS recognised
        FROM invoice_lines l JOIN invoices i ON i.id = l.invoice_id
        LEFT JOIN revenue_entries r ON r.invoice_line_id = l.id AND r.credit_note_id IS NULL
        WHERE i.status <> 'draft' AND l.kind <> 'credit_carried_forward'
        GROUP BY l.id HAVING l.amount_minor <> COALESCE(SUM(r.amount_minor), 0)
      SQL
      voided_revenue_fully_reversed: <<~SQL,
        SELECT r.invoice_id, SUM(r.amount_minor) AS net FROM revenue_entries r
        JOIN invoices i ON i.id = r.invoice_id WHERE i.status = 'void'
        GROUP BY r.invoice_id HAVING SUM(r.amount_minor) <> 0
      SQL
      usage_charges_match_lines: <<~SQL
        SELECT c.invoice_id, c.feature_key FROM usage_charges c
        GROUP BY c.invoice_id, c.feature_key, c.kind
        HAVING SUM(c.amount_minor) <> COALESCE((
          SELECT SUM(l.amount_minor) FROM invoice_lines l
          WHERE l.invoice_id = c.invoice_id AND l.feature_key = c.feature_key
            AND l.kind = CASE c.kind WHEN 'rerate' THEN 'usage_rerate' ELSE 'usage' END), 0)
      SQL
    }.freeze

    module_function

    # @return [Hash{Symbol => Array<Hash>}] only the checks that found rows
    def call
      CHECKS.each_with_object({}) do |(name, sql), violations|
        rows = ActiveRecord::Base.connection.select_all(sql).to_a
        violations[name] = rows if rows.any?
      end
    end

    def ok? = call.empty?
  end
end
