module Payments
  # Imports one camt.053 file: all of it or nothing.
  #
  # Idempotency, at two levels:
  #  - the same file (same checksum) imported twice is a no-op;
  #  - the same statement id with *different* content is refused loudly
  #    (a bank re-issuing a corrected statement needs a human, not a merge);
  #  - each entry's bank reference is unique, so an entry that appears in two
  #    overlapping statements is recorded once.
  # Only credits (money received) become payments; debits are out of scope.
  class ImportStatement
    class ConflictingStatement < StandardError; end

    Result = Data.define(:statement, :created, :duplicate)

    def self.call(...) = new(...).call

    def initialize(xml, file_name:)
      @xml = xml
      @file_name = file_name
    end

    def call
      checksum = Digest::SHA256.hexdigest(@xml)
      existing = BankStatement.find_by(checksum:)
      return Result.new(statement: existing, created: 0, duplicate: true) if existing

      parsed = Camt053.parse(@xml)
      BankStatement.transaction do
        statement = create_statement(parsed, checksum)
        return Result.new(statement:, created: 0, duplicate: true) unless statement.previously_new_record?

        created = insert_payments(parsed, statement)
        ActiveRecord.after_all_transactions_commit { MatchJob.perform_async }
        Infra::Instrumentation.instrument("bank_statement.imported", file: @file_name, entries: parsed.entries.size,
                                                                     payments_created: created)
        Result.new(statement:, created:, duplicate: false)
      end
    end

    private

    # A statement id seen before is a duplicate if the bank re-sent the same
    # content in a new file (new header timestamp), a conflict otherwise.
    def create_statement(parsed, checksum)
      from, to = parsed.booked_range
      BankStatement.transaction(requires_new: true) do
        BankStatement.create!(
          account_iban: parsed.iban, statement_ref: parsed.reference, file_name: @file_name, checksum:,
          currency: parsed.currency, opening_balance_minor: parsed.opening.minor, closing_balance_minor: parsed.closing.minor,
          booked_from: from || Date.current, booked_to: to || Date.current, entries_count: parsed.entries.size,
          content_digest: content_digest(parsed), created_at: Time.current
        )
      end
    rescue ActiveRecord::RecordNotUnique
      existing = BankStatement.find_by!(account_iban: parsed.iban, statement_ref: parsed.reference)
      return existing if existing.content_digest == content_digest(parsed)

      raise ConflictingStatement,
            "statement #{parsed.reference} for #{parsed.iban} was already imported with different content"
    end

    # What the statement says, independent of how the file is laid out.
    def content_digest(parsed)
      facts = [ parsed.iban, parsed.reference, parsed.opening.to_s, parsed.closing.to_s ] +
              parsed.entries.map { |e| [ e.reference, e.amount.to_s, e.credit, e.booked_on.iso8601, e.remittance ].join("|") }
      Digest::SHA256.hexdigest(facts.join("\n"))
    end

    def insert_payments(parsed, statement)
      rows = parsed.credits.map do |entry|
        {
          source: "bank_transfer", provider_ref: entry.reference, bank_statement_id: statement.id,
          currency: entry.amount.currency, amount_minor: entry.amount.minor, received_on: entry.booked_on,
          payer_name: entry.payer_name, payer_iban: entry.payer_iban, remittance_info: entry.remittance,
          match_status: "unmatched", created_at: Time.current, updated_at: Time.current
        }
      end
      return 0 if rows.empty?

      Payment.insert_all(rows, unique_by: %i[source provider_ref]).length
    end
  end
end
