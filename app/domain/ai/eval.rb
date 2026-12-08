module Ai
  # Offline evaluation of the matching assistant on labelled cases
  # (spec/fixtures/ai/match_cases.yml): run it after any change to the
  # prompt, the schema, the candidate retrieval or the model, and compare.
  #
  #   bin/rails "ai:eval"            # live, needs ANTHROPIC_API_KEY
  #
  # The number that matters most is false_match_rate: proposing the wrong
  # invoice costs an accountant far more than proposing nothing.
  module Eval
    Result = Data.define(:id, :expected, :got, :outcome, :errors, :input_tokens, :output_tokens)

    module_function

    def run(path = Rails.root.join("spec/fixtures/ai/match_cases.yml"), assistant: PaymentMatchAssistant.new)
      cases = YAML.safe_load_file(path, permitted_classes: [ Date ])
      results = cases.map { |c| evaluate(c, assistant) }
      { results:, summary: summarize(results) }
    end

    def evaluate(kase, assistant)
      payment = build_payment(kase["payment"])
      candidates = kase["candidates"]
      reply = assistant.ask(payment, candidates)
      errors = reply.answer ? PaymentMatchAssistant.validate(reply.answer, payment, candidates) : [ "no answer (#{reply.stop_reason})" ]
      got = errors.empty? ? normalize(reply.answer) : :invalid
      Result.new(id: kase["id"], expected: normalize(kase["expected"]), got:, outcome: outcome(normalize(kase["expected"]), got),
                 errors:, input_tokens: reply.input_tokens, output_tokens: reply.output_tokens)
    end

    def build_payment(attrs)
      amount = Money.parse(attrs.fetch("amount"), attrs.fetch("currency"))
      Payment.new(source: "bank_transfer", provider_ref: "eval", currency: amount.currency, amount_minor: amount.minor,
                  received_on: Date.iso8601(attrs.fetch("received_on").to_s), payer_name: attrs["payer_name"],
                  payer_iban: attrs["payer_iban"], remittance_info: attrs["remittance"])
    end

    # Compares decisions, not wording: the set of (invoice, amount) pairs.
    def normalize(answer)
      return :no_match if answer.nil? || answer["decision"] == "no_match"

      answer["allocations"].map { |a| [ a["invoice_id"], BigDecimal(a["amount"].to_s) ] }.sort.to_set
    end

    def outcome(expected, got)
      return :invalid if got == :invalid
      return :correct if expected == got
      return :missed if got == :no_match # abstained although a match existed

      :false_match # proposed something wrong (or a match where none exists)
    end

    def summarize(results)
      total = results.size.nonzero? || 1
      counts = results.group_by(&:outcome).transform_values(&:size)
      {
        cases: results.size,
        accuracy: (counts.fetch(:correct, 0).to_f / total).round(3),
        false_match_rate: (counts.fetch(:false_match, 0).to_f / total).round(3),
        missed_rate: (counts.fetch(:missed, 0).to_f / total).round(3),
        invalid_rate: (counts.fetch(:invalid, 0).to_f / total).round(3),
        input_tokens: results.sum(&:input_tokens), output_tokens: results.sum(&:output_tokens)
      }
    end
  end
end
