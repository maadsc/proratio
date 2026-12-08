require "rails_helper"

RSpec.describe "Payment matching assistant" do
  let(:acme) { create(:customer, name: "Acme Software SAS", tax_rate: 0) }
  let(:globex) { create(:customer, name: "Globex Analytics", tax_rate: 0) }
  let!(:acme_march) { open_invoice_for(acme, "120.00") }
  let!(:acme_april) { open_invoice_for(acme, "80.00") }
  let!(:globex_march) { open_invoice_for(globex, "200.00") }
  let(:payment) do
    PayerAliases.learn(acme.id, "ACME SOFTWARE SAS", source: "payer_name")
    bank_payment("200.00", payer_name: "ACME SOFTW. PARIS", remittance_info: "march + april", match_status: "suspense")
  end

  def answer(decision: "match", allocations: [], confidence: "high")
    { "decision" => decision, "allocations" => allocations, "confidence" => confidence, "rationale" => "Payer name and amounts." }
  end

  describe Ai::Candidates do
    it "offers open invoices of look-alike payers and invoices of the same amount" do
      numbers = described_class.for(payment).pluck("number")
      expect(numbers).to include(acme_march.number, acme_april.number, globex_march.number)
    end
  end

  describe Ai::PaymentMatchAssistant do
    def assistant(*responses) = described_class.new(client: FakeAnthropic.new(*responses), model: "claude-opus-5-5")

    it "stores a valid proposal, which an operator then accepts" do
      fake = assistant(FakeAnthropic.json(answer(allocations: [ { "invoice_id" => acme_march.id, "amount" => "120.00" },
                                                               { "invoice_id" => acme_april.id, "amount" => "80.00" } ])))
      suggestion = fake.suggest(payment)

      expect(suggestion).to have_attributes(status: "proposed", input_tokens: 900, output_tokens: 80, prompt_version: "match-v1")
      Ai::DecideSuggestion.accept(suggestion, by: "operator@example.test")

      expect(payment.reload.match_status).to eq("matched")
      expect(PaymentAllocation.where(payment:).pluck(:method).uniq).to eq([ "ai_assisted" ])
      expect(suggestion.reload).to have_attributes(status: "accepted", decided_by: "operator@example.test")
    end

    it "sends a cached system prompt and a JSON schema, never tools" do
      client = FakeAnthropic.new(FakeAnthropic.json(answer(decision: "no_match")))
      described_class.new(client:, model: "claude-opus-5-5").suggest(payment)

      request = client.requests.sole
      expect(request[:system_].sole[:cache_control]).to eq(type: "ephemeral")
      expect(request[:output_config][:format_][:type]).to eq(:json_schema)
      expect(request).not_to have_key(:tools)
      expect(request[:messages].sole[:content]).to include("<transfer>", "ACME SOFTW. PARIS", acme_march.number)
    end

    it "marks answers that break the rules invalid instead of applying them" do
      fake = assistant(FakeAnthropic.json(answer(allocations: [ { "invoice_id" => acme_march.id, "amount" => "120.00" },
                                                               { "invoice_id" => globex_march.id, "amount" => "80.00" } ])))
      suggestion = fake.suggest(payment)

      expect(suggestion.status).to eq("invalid")
      expect(suggestion.validation_errors).to include("allocations span several customers")
      expect { Ai::DecideSuggestion.accept(suggestion, by: "x") }.to raise_error(Ai::DecideSuggestion::NotProposed)
    end

    it "records refusals, truncation and API errors without raising" do
      expect(assistant(FakeAnthropic.refusal).suggest(payment).status).to eq("refused")
      expect(assistant(FakeAnthropic.text("{\"decision\":", stop_reason: :max_tokens)).suggest(payment).status).to eq("failed")
      expect(assistant(FakeAnthropic.text("not json")).suggest(payment).error).to eq("answer is not valid JSON")

      error = Anthropic::Errors::APIConnectionError.new(url: URI("https://api.anthropic.com"), request: nil)
      expect(assistant(error).suggest(payment)).to have_attributes(status: "failed", error: a_string_including("APIConnectionError"))
    end

    describe ".validate" do
      let(:candidates) { Ai::Candidates.for(payment) }

      def errors_for(allocations) = described_class.validate(answer(allocations:), payment, candidates)

      it "accepts only candidate invoices, exact amounts within what is due and received" do
        expect(errors_for([ { "invoice_id" => acme_march.id, "amount" => "120.00" } ])).to eq([])
        expect(errors_for([ { "invoice_id" => 999_999, "amount" => "1.00" } ])).to eq([ "invoice 999999 is not a candidate" ])
        expect(errors_for([ { "invoice_id" => acme_march.id, "amount" => "120.005" } ])).to eq([ "invalid amount \"120.005\"" ])
        expect(errors_for([ { "invoice_id" => acme_march.id, "amount" => "130.00" } ]).first).to match(/exceeds the 120.00 due/)
        expect(errors_for([ { "invoice_id" => acme_march.id, "amount" => "120.00" }, { "invoice_id" => acme_march.id, "amount" => "0.01" } ]))
          .to include("an invoice appears twice")
        expect(described_class.validate(answer(allocations: []), payment, candidates)).to eq([ "a match needs at least one allocation" ])
      end
    end
  end

  describe Ai::Eval do
    it "scores the assistant on the labelled cases" do
      cases = YAML.safe_load_file(Rails.root.join("spec/fixtures/ai/match_cases.yml"), permitted_classes: [ Date ])
      # A perfect assistant answers each case with its expected decision.
      responses = cases.map { |c| FakeAnthropic.json(c["expected"].merge("confidence" => "high", "rationale" => "ok")) }
      report = described_class.run(assistant: Ai::PaymentMatchAssistant.new(client: FakeAnthropic.new(*responses), model: "test"))

      expect(report[:summary]).to include(cases: cases.size, accuracy: 1.0, false_match_rate: 0.0)
    end

    it "counts a wrong proposal as a false match" do
      kase = YAML.safe_load_file(Rails.root.join("spec/fixtures/ai/match_cases.yml"), permitted_classes: [ Date ]).first
      wrong = FakeAnthropic.json(answer(decision: "no_match"))
      result = described_class.evaluate(kase, Ai::PaymentMatchAssistant.new(client: FakeAnthropic.new(wrong), model: "test"))
      expect(result.outcome).to eq(kase["expected"]["decision"] == "match" ? :missed : :correct)
    end
  end
end
