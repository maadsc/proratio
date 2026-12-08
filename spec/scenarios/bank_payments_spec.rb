require "rails_helper"

RSpec.describe "Bank payments" do
  let(:iban) { "FR7630006000011234567890189" }
  let(:acme) { create(:customer, name: "Acme Software SAS", tax_rate: 0) }
  let(:globex) { create(:customer, name: "Globex Analytics", tax_rate: 0) }

  def statement(reference, entries, opening: Money.parse("1000.00", "EUR"), created_at: Time.current)
    Payments::Camt053.build(reference:, iban:, currency: "EUR", opening:, entries:, created_at:)
  end

  def credit(amount, reference:, payer_name: "ACME SOFTWARE", remittance: nil, payer_iban: "DE89370400440532013000")
    { amount: money(amount), credit: true, booked_on: Date.new(2026, 3, 20), reference:, payer_name:, payer_iban:, remittance: }
  end

  describe Payments::Camt053 do
    it "round-trips a statement and checks its balances" do
      xml = statement("STMT-0320", [ credit("58.80", reference: "B1", remittance: "INV-2026-000001"),
                                     { amount: money("12.00"), credit: false, booked_on: Date.new(2026, 3, 20), reference: "B2" } ])
      parsed = described_class.parse(xml)

      expect(parsed.closing).to eq(money("1046.80"))
      expect(parsed.credits.map { |e| [ e.amount, e.remittance, e.payer_name ] })
        .to eq([ [ money("58.80"), "INV-2026-000001", "ACME SOFTWARE" ] ])
    end

    it "rejects a statement whose entries do not explain its balances" do
      xml = statement("STMT-BAD", [ credit("58.80", reference: "B1") ]).sub("1058.80", "1058.90")
      expect { described_class.parse(xml) }.to raise_error(Payments::Camt053::Invalid, /balance/)
    end
  end

  describe Payments::ImportStatement do
    it "imports credits once, even across re-sent or overlapping files" do
      first = described_class.call(statement("STMT-1", [ credit("10.00", reference: "B1"), credit("20.00", reference: "B2") ]),
                                             file_name: "a.xml")
      again = described_class.call(statement("STMT-1", [ credit("10.00", reference: "B1"), credit("20.00", reference: "B2") ],
                                                       created_at: 1.hour.from_now), # re-sent: new file header
                                             file_name: "a-copy.xml")
      overlapping = described_class.call(statement("STMT-2", [ credit("20.00", reference: "B2"), credit("30.00", reference: "B3") ]),
                                                   file_name: "b.xml")

      expect([ first.created, again.duplicate, overlapping.created ]).to eq([ 2, true, 1 ])
      expect(Payment.order(:id).pluck(:amount_minor)).to eq([ 1_000, 2_000, 3_000 ])
    end

    it "refuses a statement re-issued with different content" do
      described_class.call(statement("STMT-1", [ credit("10.00", reference: "B1") ]), file_name: "a.xml")
      expect { described_class.call(statement("STMT-1", [ credit("11.00", reference: "B1") ]), file_name: "a2.xml") }
        .to raise_error(Payments::ImportStatement::ConflictingStatement)
    end
  end

  describe Payments::Matcher do
    let!(:march) { open_invoice_for(acme, "100.00", issued_on: Date.new(2026, 3, 1)) }
    let!(:april) { open_invoice_for(acme, "120.00", issued_on: Date.new(2026, 4, 1)) }
    let!(:may) { open_invoice_for(acme, "80.00", issued_on: Date.new(2026, 5, 1)) }

    def proposal_for(amount, **attributes)
      Payments::Matcher.call(bank_payment(amount, **attributes))
    end

    def allocated(proposal) = proposal.allocations.map { |a| [ a.invoice_id, a.amount_minor ] }

    it "uses invoice numbers quoted in the remittance text first" do
      proposal = proposal_for("120.00", remittance_info: "Payment #{april.number.downcase} thanks")
      expect(proposal.method).to eq("reference")
      expect(allocated(proposal)).to eq([ [ april.id, 12_000 ] ])
    end

    it "identifies the payer by payment reference, then finds an exact amount" do
      proposal = proposal_for("80.00", remittance_info: "REF #{acme.payment_reference}")
      expect([ proposal.method, allocated(proposal) ]).to eq([ "exact_amount", [ [ may.id, 8_000 ] ] ])
    end

    it "finds the invoices a grouped transfer pays" do
      proposal = proposal_for("180.00", remittance_info: acme.payment_reference)
      expect([ proposal.method, allocated(proposal) ]).to eq([ "combination", [ [ march.id, 10_000 ], [ may.id, 8_000 ] ] ])
    end

    it "settles the oldest invoices first when nothing is exact" do
      proposal = proposal_for("150.00", remittance_info: acme.payment_reference)
      expect([ proposal.method, allocated(proposal) ]).to eq([ "oldest_first", [ [ march.id, 10_000 ], [ april.id, 5_000 ] ] ])
    end

    it "recognises a payer it has seen before, by name or IBAN" do
      PayerAliases.learn(acme.id, "ACME Software S.A.S.", source: "payer_name")
      expect(proposal_for("100.00", payer_name: "Acme software sas").customer_id).to eq(acme.id)
    end

    it "proves nothing from an alias shared by two customers" do
      PayerAliases.learn(acme.id, "ACME HOLDING", source: "payer_name")
      PayerAliases.learn(globex.id, "ACME HOLDING", source: "payer_name")
      expect(proposal_for("100.00", payer_name: "Acme Holding")).to be_none
    end
  end

  describe Payments::Allocate do
    let!(:invoice) { open_invoice_for(acme, "100.00") }

    def allocate(payment, amount, invoice_id: invoice.id)
      Payments::Allocate.call(payment, [ Payments::Matcher::Allocation.new(invoice_id:, amount_minor: money(amount).minor) ],
                              method: "manual", by: "spec")
    end

    it "settles invoices and payments, and learns the payer" do
      payment = bank_payment("60.00", payer_name: "ACME SOFTWARE")
      allocate(payment, "60.00")
      expect(invoice.reload).to have_attributes(status: "open", amount_due_minor: 4_000)

      allocate(bank_payment("40.00"), "40.00")
      expect(invoice.reload.status).to eq("paid")
      expect(payment.reload).to have_attributes(match_status: "matched", customer_id: acme.id)
      expect(PayerAlias.pluck(:normalized)).to include("acme software")
    end

    it "refuses to over-allocate a payment or an invoice" do
      expect { allocate(bank_payment("50.00"), "60.00") }.to raise_error(Payments::Allocate::Invalid, /left on the payment/)
      expect { allocate(bank_payment("150.00"), "150.00") }.to raise_error(Payments::Allocate::Invalid, /due/)
    end

    it "has the database refuse what the code would let through" do
      payment = bank_payment("50.00")
      expect { payment.update_columns(amount_allocated_minor: 6_000) }.to raise_error(ActiveRecord::StatementInvalid)
    end
  end

  describe Payments::MatchRun do
    it "settles what it can and leaves the rest in suspense" do
      invoice = open_invoice_for(acme, "58.80")
      settled = bank_payment("58.80", remittance_info: invoice.number)
      unknown = bank_payment("13.37", payer_name: "SOMEONE ELSE")

      expect(described_class.call).to eq(reference: 1, suspense: 1)
      expect(settled.reload.match_status).to eq("matched")
      expect(unknown.reload.match_status).to eq("suspense")
      expect(invoice.reload.status).to eq("paid")
      expect(Invariants::Checker.call).to eq({})
    end
  end
end
