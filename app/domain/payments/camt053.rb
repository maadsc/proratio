module Payments
  # ISO 20022 camt.053 (bank-to-customer statement), the XML end-of-day
  # statement European banks drop on SFTP. Only what reconciliation needs is
  # read: account, balances, and booked entries with their remittance info.
  #
  # The statement is checked before anything is imported: opening balance +
  # credits - debits must equal the closing balance, to the cent. A file that
  # does not balance is truncated or corrupt and is rejected as a whole.
  module Camt053
    NS = "urn:iso:std:iso:20022:tech:xsd:camt.053.001.08".freeze

    class Invalid < StandardError; end

    Entry = Data.define(:reference, :amount, :credit, :booked_on, :payer_name, :payer_iban, :remittance)
    Statement = Data.define(:reference, :iban, :currency, :opening, :closing, :entries) do
      def booked_range = entries.map(&:booked_on).minmax
      def credits = entries.select(&:credit)
    end

    module_function

    # @return [Statement]
    def parse(xml)
      doc = Nokogiri::XML(xml) { |config| config.strict.nonet }
      ns = { "c" => doc.root&.namespace&.href || NS }
      stmt = doc.at_xpath("//c:BkToCstmrStmt/c:Stmt", ns) or raise Invalid, "no <Stmt> element"
      currency = text(stmt, "c:Acct/c:Ccy", ns)
      statement = Statement.new(
        reference: text(stmt, "c:Id", ns), iban: text(stmt, "c:Acct/c:Id/c:IBAN", ns), currency:,
        opening: balance(stmt, "OPBD", currency, ns), closing: balance(stmt, "CLBD", currency, ns),
        entries: stmt.xpath("c:Ntry", ns).map { |node| entry(node, currency, ns) }
      )
      check_balances!(statement)
      statement
    rescue Nokogiri::XML::SyntaxError => e
      raise Invalid, "malformed XML: #{e.message}"
    end

    def check_balances!(statement)
      movement = statement.entries.sum(Money.zero(statement.currency)) { |e| e.credit ? e.amount : -e.amount }
      return if statement.opening + movement == statement.closing

      raise Invalid, "statement #{statement.reference} does not balance: #{statement.opening} + #{movement} " \
                     "!= #{statement.closing}"
    end

    def entry(node, currency, ns)
      amount_node = node.at_xpath("c:Amt", ns) or raise Invalid, "entry without amount"
      raise Invalid, "entry in #{amount_node['Ccy']} on a #{currency} account" if amount_node["Ccy"] != currency

      credit = text(node, "c:CdtDbtInd", ns) == "CRDT"
      details = node.at_xpath("c:NtryDtls/c:TxDtls", ns)
      party = credit ? "Dbtr" : "Cdtr"
      Entry.new(
        reference: text(node, "c:AcctSvcrRef", ns), amount: Money.parse(amount_node.text, currency), credit:,
        booked_on: Date.iso8601(text(node, "c:BookgDt/c:Dt", ns)),
        payer_name: details&.at_xpath("c:RltdPties/c:#{party}/c:Nm", ns)&.text&.strip,
        payer_iban: details&.at_xpath("c:RltdPties/c:#{party}Acct/c:Id/c:IBAN", ns)&.text&.strip,
        remittance: details&.xpath("c:RmtInf/c:Ustrd", ns)&.map { |n| n.text.strip }&.join(" ")
      )
    rescue Date::Error, ArgumentError => e
      raise Invalid, "invalid entry: #{e.message}"
    end

    def balance(stmt, code, currency, ns)
      node = stmt.xpath("c:Bal", ns).find { |bal| text(bal, "c:Tp/c:CdOrPrtry/c:Cd", ns) == code }
      raise Invalid, "missing #{code} balance" unless node

      amount = Money.parse(text(node, "c:Amt", ns), currency)
      text(node, "c:CdtDbtInd", ns) == "DBIT" ? -amount : amount
    end

    def text(node, path, ns)
      value = node.at_xpath(path, ns)&.text&.strip
      raise Invalid, "missing #{path}" if value.blank?

      value
    end

    # Builds a statement (seeds, specs, sandbox). Mirrors what #parse reads.
    def build(reference:, iban:, currency:, opening:, entries:, created_at: Time.current)
      closing = entries.sum(opening) { |e| e[:credit] == false ? -e[:amount] : e[:amount] }
      Nokogiri::XML::Builder.new(encoding: "UTF-8") do |xml|
        xml.Document(xmlns: NS) do
          xml.BkToCstmrStmt do
            xml.GrpHdr { xml.MsgId(reference); xml.CreDtTm(created_at.utc.iso8601) }
            xml.Stmt do
              xml.Id(reference)
              xml.Acct { xml.Id { xml.IBAN(iban) }; xml.Ccy(currency) }
              build_balance(xml, "OPBD", opening)
              build_balance(xml, "CLBD", closing)
              entries.each { |e| build_entry(xml, e) }
            end
          end
        end
      end.to_xml
    end

    def build_balance(xml, code, money)
      xml.Bal do
        xml.Tp { xml.CdOrPrtry { xml.Cd(code) } }
        xml.Amt(format_amount(money.abs), Ccy: money.currency)
        xml.CdtDbtInd(money.negative? ? "DBIT" : "CRDT")
      end
    end

    def build_entry(xml, e)
      credit = e[:credit] != false
      xml.Ntry do
        xml.Amt(format_amount(e[:amount]), Ccy: e[:amount].currency)
        xml.CdtDbtInd(credit ? "CRDT" : "DBIT")
        xml.Sts { xml.Cd("BOOK") }
        xml.BookgDt { xml.Dt(e[:booked_on].iso8601) }
        xml.AcctSvcrRef(e[:reference])
        xml.NtryDtls do
          xml.TxDtls do
            xml.RltdPties do
              xml.send(credit ? :Dbtr : :Cdtr) { xml.Nm(e[:payer_name]) } if e[:payer_name]
              xml.send(credit ? :DbtrAcct : :CdtrAcct) { xml.Id { xml.IBAN(e[:payer_iban]) } } if e[:payer_iban]
            end
            xml.RmtInf { xml.Ustrd(e[:remittance]) } if e[:remittance]
          end
        end
      end
    end

    def format_amount(money) = money.amount_string
  end
end
