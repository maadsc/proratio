module Payments
  # Decides how a received payment settles open invoices. Pure: it reads
  # what it is given and returns a proposal; Payments::Allocate applies it.
  #
  # Strategies, most certain first:
  #   1. reference     invoice numbers quoted in the remittance text
  #   2. exact_amount  payer identified, one open invoice for exactly that amount
  #   3. combination   payer identified, a set of open invoices summing exactly
  #                    to the amount (one transfer for several months)
  #   4. oldest_first  payer identified, nothing exact: settle the oldest first
  # The payer is identified by an invoice number, the customer's payment
  # reference (PRT-XXXXXX), or a known IBAN / payer name. Anything else goes
  # to suspense, for a human (helped by the matching assistant).
  class Matcher
    INVOICE_NUMBER = /\bINV-\d{4}-\d{6}\b/
    PAYMENT_REFERENCE = /\bPRT-[2-9A-HJ-NP-Z]{6}\b/
    MAX_COMBINATION_CANDIDATES = 16 # 2^16 subsets at worst

    Allocation = Data.define(:invoice_id, :amount_minor)
    Proposal = Data.define(:method, :customer_id, :allocations) do
      def none? = allocations.empty?
    end

    NO_MATCH = Proposal.new(method: nil, customer_id: nil, allocations: []).freeze

    def self.call(...) = new(...).call

    # @param payment [Payment]
    # @param invoice_scope [ActiveRecord::Relation] open invoices to consider
    def initialize(payment, invoice_scope: Invoice.open)
      @payment = payment
      @invoices = invoice_scope.where(currency: payment.currency)
    end

    def call
      by_reference || by_customer || NO_MATCH
    end

    private

    def remittance = @payment.remittance_info.to_s.upcase

    def by_reference
      numbers = remittance.scan(INVOICE_NUMBER).uniq
      return if numbers.empty?

      invoices = @invoices.where(number: numbers).index_by(&:number)
      ordered = numbers.filter_map { |number| invoices[number] }
      return if ordered.empty?

      proposal("reference", ordered.first.customer_id, fill(ordered))
    end

    def by_customer
      customer_id = identify_customer
      return unless customer_id

      open = @invoices.where(customer_id:).order(:due_on, :id).to_a
      return Proposal.new(method: nil, customer_id:, allocations: []) if open.empty?

      exact = open.find { |invoice| invoice.amount_due_minor == @payment.unallocated_minor }
      return proposal("exact_amount", customer_id, [ allocation(exact, exact.amount_due_minor) ]) if exact

      subset = exact_subset(open.first(MAX_COMBINATION_CANDIDATES))
      return proposal("combination", customer_id, subset.map { |i| allocation(i, i.amount_due_minor) }) if subset

      proposal("oldest_first", customer_id, fill(open))
    end

    def identify_customer
      return @payment.customer_id if @payment.customer_id

      reference = remittance[PAYMENT_REFERENCE]
      return Customer.where(payment_reference: reference).pick(:id) if reference

      known_payer
    end

    def known_payer
      keys = [ @payment.payer_iban, @payment.payer_name ].compact.map { |value| PayerAliases.normalize(value) }.reject(&:empty?)
      return if keys.empty?

      ids = PayerAlias.where(normalized: keys).distinct.pluck(:customer_id)
      ids.first if ids.one? # an alias shared by two customers proves nothing
    end

    # Smallest set of invoices whose amounts due sum exactly to the payment;
    # among sets of equal size, the one with the oldest invoices (the
    # enumeration follows due-date order). Deterministic.
    def exact_subset(invoices)
      target = @payment.unallocated_minor
      (2..invoices.size).each do |size|
        invoices.combination(size) do |combo|
          return combo if combo.sum(&:amount_due_minor) == target
        end
      end
      nil
    end

    # Settles invoices in order until the payment is used up.
    def fill(invoices)
      remaining = @payment.unallocated_minor
      invoices.filter_map do |invoice|
        amount = [ remaining, invoice.amount_due_minor ].min
        next if amount <= 0

        remaining -= amount
        allocation(invoice, amount)
      end
    end

    def allocation(invoice, amount) = Allocation.new(invoice_id: invoice.id, amount_minor: amount)

    def proposal(method, customer_id, allocations)
      Proposal.new(method: allocations.empty? ? nil : method, customer_id:, allocations:)
    end
  end
end
