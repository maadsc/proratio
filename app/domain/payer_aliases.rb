# Names and IBANs customers pay under, learned from every settled payment.
# The exact normalized form identifies a payer (Payments::Matcher); the
# embedding finds look-alikes for the matching assistant (Ai::Candidates).
module PayerAliases
  LEGAL_FORMS = %w[sa sas sasu sarl eurl gmbh ag bv nv ltd limited llc inc plc spa srl ab oy as].freeze

  module_function

  # "ACME Software S.A.S." and "Acme software sas" -> "acme software"
  def normalize(value)
    words = value.to_s.unicode_normalize(:nfkd).gsub(/\p{Mn}/, "").downcase
                 .gsub(/(?<=\b[a-z])\.(?=[a-z]\b)/, "") # s.a.s -> sas
                 .gsub(/[^a-z0-9]+/, " ").split
    words.reject { |word| LEGAL_FORMS.include?(word) }.join(" ")
  end

  def learn_from(payment)
    [ [ payment.payer_name, "payer_name" ], [ payment.payer_iban, "payer_iban" ] ].each do |value, source|
      learn(payment.customer_id, value, source:) if value.present?
    end
  end

  def learn(customer_id, value, source:)
    normalized = normalize(value)
    return if normalized.empty?

    PayerAlias.upsert(
      { customer_id:, alias: value, normalized:, source:, embedding: Ai::Embedder.embed(normalized),
        created_at: Time.current, updated_at: Time.current },
      unique_by: %i[customer_id normalized], update_only: %i[alias]
    )
  end
end
