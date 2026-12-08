require "csv"

module Exports
  # Monthly journal for the accounting firm: invoices and credit notes
  # issued, payments received, and the revenue recognised in the month, one
  # CSV uploaded atomically to their SFTP. Exporting a month twice is refused
  # by a unique index (the export is a fact: re-sending needs a decision).
  class MonthlyJournal
    class AlreadyExported < StandardError; end

    HEADER = %w[journal date document customer account debit_minor credit_minor currency].freeze

    def self.call(...) = new(...).call

    def initialize(month, gateway: Sftp.gateway)
      @month = month.beginning_of_month
      @gateway = gateway
    end

    def call
      raise AlreadyExported, "#{@month.strftime('%Y-%m')} was already exported" if ::AccountingExport.exists?(month: @month)

      rows = journal_rows
      csv = CSV.generate { |out| out << HEADER; rows.each { |row| out << row } }
      path = "accounting/outbox/journal-#{@month.strftime('%Y-%m')}.csv"
      checksum = Sftp.upload_atomically(@gateway, path, csv)
      ::AccountingExport.create!(month: @month, file_name: File.basename(path), checksum:, rows_count: rows.size,
                                 uploaded_at: Time.current)
    end

    private

    def range = @month..@month.end_of_month

    def journal_rows
      invoice_rows + credit_note_rows + payment_rows + revenue_rows
    end

    # Debit receivable (total), credit revenue (subtotal) and VAT (tax).
    def invoice_rows
      Invoice.finalized.where(issued_on: range).includes(:customer).order(:sequence_no).flat_map do |i|
        ref = i.customer.external_ref
        [
          [ "sales", i.issued_on, i.number, ref, "411-receivables", i.total_minor, 0, i.currency ],
          [ "sales", i.issued_on, i.number, ref, "487-deferred-revenue", 0, i.subtotal_minor, i.currency ],
          ([ "sales", i.issued_on, i.number, ref, "4457-vat-collected", 0, i.tax_minor, i.currency ] if i.tax_minor.positive?)
        ].compact
      end
    end

    def credit_note_rows
      CreditNote.where(issued_on: range).includes(invoice: :customer).order(:sequence_no).flat_map do |cn|
        ref = cn.invoice.customer.external_ref
        currency = cn.invoice.currency
        [
          [ "sales", cn.issued_on, cn.number, ref, "411-receivables", 0, cn.total_minor, currency ],
          [ "sales", cn.issued_on, cn.number, ref, "487-deferred-revenue", cn.subtotal_minor, 0, currency ],
          ([ "sales", cn.issued_on, cn.number, ref, "4457-vat-collected", cn.tax_minor, 0, currency ] if cn.tax_minor.positive?)
        ].compact
      end
    end

    def payment_rows
      Payment.where(received_on: range).includes(:customer).order(:id).flat_map do |p|
        ref = p.customer&.external_ref || "UNIDENTIFIED"
        [
          [ "bank", p.received_on, "PAY-#{p.id}", ref, "512-bank", p.amount_minor, 0, p.currency ],
          [ "bank", p.received_on, "PAY-#{p.id}", ref, p.customer ? "411-receivables" : "471-suspense", 0, p.amount_minor, p.currency ]
        ]
      end
    end

    # Recognised revenue moves from deferred revenue to revenue.
    def revenue_rows
      RevenueEntry.where(month: @month).group(:currency).sum(:amount_minor).flat_map do |currency, amount|
        [
          [ "revenue", @month.end_of_month, "REV-#{@month.strftime('%Y-%m')}", "", "487-deferred-revenue", amount, 0, currency ],
          [ "revenue", @month.end_of_month, "REV-#{@month.strftime('%Y-%m')}", "", "706-revenue", 0, amount, currency ]
        ]
      end
    end
  end
end
