module Psp
  # Port to the card payment provider. The provider deduplicates charges on
  # our idempotency key, which is what makes a retried attempt safe: the
  # same key returns the same charge instead of charging the card twice.
  module Gateway
    Result = Data.define(:status, :charge_id, :failure_code) do
      def succeeded? = status == "succeeded"
    end

    module_function

    def current
      @current ||= SandboxGateway.new
    end

    attr_writer :current
    module_function :current=
  end

  # Deterministic stand-in used in development, tests and the demo:
  # customers whose external_ref ends in "-declined" have their cards
  # declined, the others are charged. Charges are remembered by idempotency
  # key, like a real provider.
  class SandboxGateway
    def initialize
      @charges = {}
      @mutex = Mutex.new
    end

    def charge(customer:, amount:, idempotency_key:)
      @mutex.synchronize do
        @charges[idempotency_key] ||=
          if customer.external_ref.end_with?("-declined")
            Gateway::Result.new(status: "failed", charge_id: "ch_#{Digest::SHA256.hexdigest(idempotency_key)[0, 16]}",
                                failure_code: "card_declined")
          else
            Gateway::Result.new(status: "succeeded", charge_id: "ch_#{Digest::SHA256.hexdigest(idempotency_key)[0, 16]}",
                                failure_code: nil)
          end
      end
    end
  end
end
