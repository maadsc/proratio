module Payments
  # Imports every statement waiting in the bank's SFTP inbox. Each file is
  # imported in its own transaction, then moved to archive/ (or rejected/
  # with a .error note) so a bad file never blocks the ones after it.
  # Re-running after a crash between the import and the move is harmless:
  # the import of an already-imported file is a no-op (checksum).
  module PollStatements
    INBOX = "bank/inbox".freeze
    ARCHIVE = "bank/archive".freeze
    REJECTED = "bank/rejected".freeze

    module_function

    def call(gateway: Sftp.gateway)
      gateway.list(INBOX).select { |name| name.end_with?(".xml") }.map do |name|
        import_one(gateway, name)
      end
    end

    def import_one(gateway, name)
      result = ImportStatement.call(gateway.read("#{INBOX}/#{name}"), file_name: name)
      gateway.move("#{INBOX}/#{name}", "#{ARCHIVE}/#{name}")
      [ name, result.duplicate ? :duplicate : :imported ]
    rescue Camt053::Invalid, ImportStatement::ConflictingStatement => e
      gateway.move("#{INBOX}/#{name}", "#{REJECTED}/#{name}")
      gateway.write("#{REJECTED}/#{name}.error", "#{e.class.name}: #{e.message}\n")
      Infra::Instrumentation.instrument("bank_statement.rejected", file: name, error: e.message)
      [ name, :rejected ]
    end
  end
end
