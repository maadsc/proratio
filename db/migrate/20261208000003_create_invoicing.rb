# Invoices and credit notes are legal documents: once finalized they get a
# number from a gapless yearly series and can no longer change (a mistake is
# corrected by a credit note). These rules are enforced by the database.
class CreateInvoicing < ActiveRecord::Migration[8.1]
  def change
    # Gapless numbering: a sequence would leave holes on rollback, which
    # French and most EU invoicing rules do not allow. The counter row is
    # incremented inside the finalizing transaction, so a rollback gives the
    # number back and concurrent finalizations queue on the row lock.
    create_table :document_number_series do |t|
      t.string  :series, null: false
      t.integer :fiscal_year, null: false
      t.bigint  :next_value, null: false, default: 1
      t.timestamps
    end
    add_index :document_number_series, %i[series fiscal_year], unique: true
    add_check_constraint :document_number_series, "next_value >= 1", name: "document_number_series_positive"

    create_table :invoices do |t|
      t.references :customer, null: false, foreign_key: true, index: false
      t.references :subscription, foreign_key: true, index: false
      t.string  :currency, null: false, limit: 3
      t.string  :status, null: false, default: "draft"
      t.string  :series, null: false, default: "INV"
      t.integer :fiscal_year
      t.bigint  :sequence_no
      t.string  :number
      t.date    :period_start
      t.date    :period_end
      t.bigint  :subtotal_minor, null: false, default: 0
      t.decimal :tax_rate, precision: 5, scale: 4, null: false, default: 0
      t.bigint  :tax_minor, null: false, default: 0
      t.bigint  :total_minor, null: false, default: 0
      t.bigint  :amount_paid_minor, null: false, default: 0
      t.bigint  :amount_credited_minor, null: false, default: 0
      t.date    :issued_on
      t.date    :due_on
      # Natural key of an automatic invoice: "sub:<id>:<period start>".
      t.string  :billing_key
      t.datetime :finalized_at
      t.datetime :paid_at
      t.datetime :voided_at
      t.timestamps
    end
    add_index :invoices, :billing_key, unique: true
    add_index :invoices, :number, unique: true
    add_index :invoices, %i[series fiscal_year sequence_no], unique: true
    add_index :invoices, %i[customer_id status]
    # Matching and dunning read open invoices only.
    add_index :invoices, %i[customer_id due_on], where: "status = 'open'", name: "index_invoices_open"
    add_check_constraint :invoices, "status IN ('draft', 'open', 'paid', 'void', 'uncollectible')",
                         name: "invoices_status_valid"
    add_check_constraint :invoices, "(status = 'draft') = (number IS NULL)", name: "invoices_numbered_iff_final"
    add_check_constraint :invoices, "total_minor = subtotal_minor + tax_minor", name: "invoices_total_consistent"
    add_check_constraint :invoices, "total_minor >= 0 AND tax_minor >= 0", name: "invoices_amounts_non_negative"
    add_check_constraint :invoices,
                         "amount_paid_minor >= 0 AND amount_credited_minor >= 0 AND " \
                         "amount_paid_minor + amount_credited_minor <= total_minor",
                         name: "invoices_settlement_bounded"
    add_check_constraint :invoices,
                         "status <> 'paid' OR amount_paid_minor + amount_credited_minor = total_minor",
                         name: "invoices_paid_means_settled"

    create_table :invoice_lines do |t|
      t.references :invoice, null: false, foreign_key: true
      t.integer :position, null: false
      t.string  :kind, null: false
      t.string  :description, null: false
      t.decimal :quantity, precision: 20, scale: 6, null: false, default: 1
      t.decimal :unit_amount, precision: 24, scale: 10
      t.bigint  :amount_minor, null: false
      t.string  :feature_key
      t.date    :period_start
      t.date    :period_end
      t.datetime :created_at, null: false
    end
    add_check_constraint :invoice_lines,
                         "kind IN ('subscription', 'usage', 'usage_rerate', 'proration_credit', 'proration_charge', " \
                         "'credit_carried_forward', 'adjustment')",
                         name: "invoice_lines_kind_valid"

    create_table :credit_notes do |t|
      t.references :invoice, null: false, foreign_key: true
      t.string  :series, null: false, default: "CN"
      t.integer :fiscal_year, null: false
      t.bigint  :sequence_no, null: false
      t.string  :number, null: false
      t.bigint  :subtotal_minor, null: false
      t.bigint  :tax_minor, null: false
      t.bigint  :total_minor, null: false
      t.string  :reason, null: false
      t.date    :issued_on, null: false
      t.datetime :created_at, null: false
    end
    add_index :credit_notes, :number, unique: true
    add_index :credit_notes, %i[series fiscal_year sequence_no], unique: true
    add_check_constraint :credit_notes, "total_minor = subtotal_minor + tax_minor AND total_minor > 0",
                         name: "credit_notes_amounts_valid"

    # Recognised revenue per invoice line and calendar month (service period
    # spread day by day, exact to the cent: see Revenue::Schedule).
    # A credit note does not edit these rows: it adds reversal rows that
    # point to it, so the revenue of any past month stays reproducible.
    create_table :revenue_entries do |t|
      t.references :invoice_line, null: false, foreign_key: true, index: false
      t.references :invoice, null: false, foreign_key: true
      t.references :credit_note, foreign_key: true, index: false
      t.date   :month, null: false
      t.string :currency, null: false, limit: 3
      t.bigint :amount_minor, null: false
      t.datetime :created_at, null: false
    end
    # NULLS NOT DISTINCT (PostgreSQL 15+): at most one original entry per line
    # and month, and at most one reversal per credit note.
    add_index :revenue_entries, %i[invoice_line_id month credit_note_id], unique: true, nulls_not_distinct: true,
                                                                         name: "index_revenue_entries_unique"
    add_index :revenue_entries, :month

    add_foreign_key :pending_items, :invoices
    add_foreign_key :usage_charges, :invoices

    reversible do |dir|
      dir.up { execute INTEGRITY_SQL }
      dir.down { execute DROP_INTEGRITY_SQL }
    end
  end

  INTEGRITY_SQL = <<~SQL.freeze
    CREATE FUNCTION forbid_mutation() RETURNS trigger AS $$
    BEGIN
      RAISE EXCEPTION '% is append-only: % is not allowed', TG_TABLE_NAME, TG_OP
        USING ERRCODE = 'restrict_violation';
    END;
    $$ LANGUAGE plpgsql;

    CREATE TRIGGER credit_notes_append_only BEFORE UPDATE OR DELETE ON credit_notes
      FOR EACH ROW EXECUTE FUNCTION forbid_mutation();
    CREATE TRIGGER revenue_entries_append_only BEFORE UPDATE OR DELETE ON revenue_entries
      FOR EACH ROW EXECUTE FUNCTION forbid_mutation();
    CREATE TRIGGER usage_charges_no_delete BEFORE DELETE ON usage_charges
      FOR EACH ROW EXECUTE FUNCTION forbid_mutation();

    -- A finalized invoice keeps its content forever. Only its settlement
    -- columns (status, amounts paid/credited, timestamps) may move.
    CREATE FUNCTION guard_finalized_invoice() RETURNS trigger AS $$
    BEGIN
      IF TG_OP = 'DELETE' THEN
        IF OLD.status <> 'draft' THEN
          RAISE EXCEPTION 'invoice % is finalized and cannot be deleted', OLD.number
            USING ERRCODE = 'restrict_violation';
        END IF;
        RETURN OLD;
      END IF;

      IF OLD.status <> 'draft' AND (
           NEW.customer_id, NEW.subscription_id, NEW.currency, NEW.series, NEW.fiscal_year, NEW.sequence_no,
           NEW.number, NEW.period_start, NEW.period_end, NEW.subtotal_minor, NEW.tax_rate, NEW.tax_minor,
           NEW.total_minor, NEW.issued_on, NEW.due_on, NEW.finalized_at
         ) IS DISTINCT FROM (
           OLD.customer_id, OLD.subscription_id, OLD.currency, OLD.series, OLD.fiscal_year, OLD.sequence_no,
           OLD.number, OLD.period_start, OLD.period_end, OLD.subtotal_minor, OLD.tax_rate, OLD.tax_minor,
           OLD.total_minor, OLD.issued_on, OLD.due_on, OLD.finalized_at
         ) THEN
        RAISE EXCEPTION 'invoice % is finalized: its content cannot change', OLD.number
          USING ERRCODE = 'restrict_violation';
      END IF;

      IF OLD.status <> 'draft' AND NEW.status = 'draft' THEN
        RAISE EXCEPTION 'invoice % cannot go back to draft', OLD.number USING ERRCODE = 'restrict_violation';
      END IF;
      RETURN NEW;
    END;
    $$ LANGUAGE plpgsql;

    CREATE TRIGGER invoices_finalized_immutable BEFORE UPDATE OR DELETE ON invoices
      FOR EACH ROW EXECUTE FUNCTION guard_finalized_invoice();

    CREATE FUNCTION guard_invoice_lines() RETURNS trigger AS $$
    DECLARE
      parent_status text;
    BEGIN
      SELECT status INTO parent_status FROM invoices
        WHERE id = COALESCE(NEW.invoice_id, OLD.invoice_id);
      IF parent_status IS DISTINCT FROM 'draft' THEN
        RAISE EXCEPTION 'lines of a finalized invoice cannot change' USING ERRCODE = 'restrict_violation';
      END IF;
      RETURN COALESCE(NEW, OLD);
    END;
    $$ LANGUAGE plpgsql;

    CREATE TRIGGER invoice_lines_draft_only BEFORE INSERT OR UPDATE OR DELETE ON invoice_lines
      FOR EACH ROW EXECUTE FUNCTION guard_invoice_lines();

    -- Checked at COMMIT (deferred), after all lines of the transaction exist:
    -- a finalized invoice's subtotal is exactly the sum of its lines.
    CREATE FUNCTION check_invoice_balances() RETURNS trigger AS $$
    DECLARE
      lines_total bigint;
    BEGIN
      IF NEW.status = 'draft' THEN
        RETURN NULL;
      END IF;
      SELECT COALESCE(SUM(amount_minor), 0) INTO lines_total FROM invoice_lines WHERE invoice_id = NEW.id;
      IF lines_total <> NEW.subtotal_minor THEN
        RAISE EXCEPTION 'invoice %: lines sum to %, subtotal is %', NEW.number, lines_total, NEW.subtotal_minor
          USING ERRCODE = 'check_violation';
      END IF;
      RETURN NULL;
    END;
    $$ LANGUAGE plpgsql;

    CREATE CONSTRAINT TRIGGER invoices_balanced AFTER INSERT OR UPDATE ON invoices
      DEFERRABLE INITIALLY DEFERRED
      FOR EACH ROW EXECUTE FUNCTION check_invoice_balances();

    -- Two non-void invoices can never cover overlapping days of the same
    -- subscription: double billing is impossible, not just unlikely.
    ALTER TABLE invoices ADD CONSTRAINT invoices_no_double_billing
      EXCLUDE USING gist (subscription_id WITH =, daterange(period_start, period_end) WITH &&)
      WHERE (subscription_id IS NOT NULL AND period_start IS NOT NULL AND status <> 'void');
  SQL

  DROP_INTEGRITY_SQL = <<~SQL.freeze
    ALTER TABLE invoices DROP CONSTRAINT invoices_no_double_billing;
    DROP TRIGGER invoices_balanced ON invoices;
    DROP FUNCTION check_invoice_balances();
    DROP TRIGGER invoice_lines_draft_only ON invoice_lines;
    DROP FUNCTION guard_invoice_lines();
    DROP TRIGGER invoices_finalized_immutable ON invoices;
    DROP FUNCTION guard_finalized_invoice();
    DROP TRIGGER usage_charges_no_delete ON usage_charges;
    DROP TRIGGER revenue_entries_append_only ON revenue_entries;
    DROP TRIGGER credit_notes_append_only ON credit_notes;
    DROP FUNCTION forbid_mutation();
  SQL
end
