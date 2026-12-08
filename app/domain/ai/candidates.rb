module Ai
  # Retrieval step of the matching assistant: a short list of open invoices
  # an unidentified payment could plausibly settle. The model only ever
  # chooses among these, and only these ids are accepted back.
  #
  #   - customers whose known payer names / IBANs are nearest to the payment's
  #     payer (pgvector, cosine distance on the HNSW index), and
  #   - any open invoice whose amount due equals the payment amount.
  module Candidates
    MAX_CUSTOMERS = 5
    MAX_INVOICES = 20
    MAX_DISTANCE = 0.6

    module_function

    # @return [Array<Hash>] JSON-ready candidate invoices
    def for(payment)
      customer_ids = similar_customers(payment)
      scope = Invoice.open.where(currency: payment.currency).includes(:customer)
      by_customer = scope.where(customer_id: customer_ids).order(:due_on).limit(MAX_INVOICES).to_a
      by_amount = scope.where("total_minor - amount_paid_minor - amount_credited_minor = ?", payment.amount_minor)
                       .order(:due_on).limit(MAX_INVOICES).to_a
      (by_customer + by_amount).uniq(&:id).first(MAX_INVOICES).map { |invoice| describe(invoice) }
    end

    def similar_customers(payment)
      query = [ payment.payer_name, payment.payer_iban ].compact.join(" ")
      return [] if PayerAliases.normalize(query).empty?

      PayerAlias.nearest_neighbors(:embedding, Embedder.embed(query), distance: "cosine")
                .limit(MAX_CUSTOMERS * 3).to_a
                .select { |a| a.neighbor_distance <= MAX_DISTANCE }
                .map(&:customer_id).uniq.first(MAX_CUSTOMERS)
    end

    def describe(invoice)
      {
        "invoice_id" => invoice.id, "number" => invoice.number, "customer" => invoice.customer.name,
        "customer_payment_reference" => invoice.customer.payment_reference,
        "amount_due" => Money.new(invoice.amount_due_minor, invoice.currency).amount_string,
        "currency" => invoice.currency, "issued_on" => invoice.issued_on.iso8601, "due_on" => invoice.due_on.iso8601
      }
    end
  end
end
