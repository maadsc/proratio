module Psp
  # Anti-corruption layer for the PSP's webhooks: the only class that knows
  # their JSON shape. Everything behind it works with this value object.
  #
  # Expected payload (generic card-processor format):
  #   { "id": "evt_...", "type": "charge.succeeded" | "charge.failed",
  #     "created": 1765190000,
  #     "data": { "charge_id": "ch_...", "amount": 5880, "currency": "EUR",
  #               "metadata": { "invoice_number": "INV-2026-000042" } } }
  class Event
    class Malformed < StandardError; end

    TYPES = %w[charge.succeeded charge.failed].freeze

    attr_reader :id, :type, :charge_id, :amount, :invoice_number, :failure_code, :created_at

    def self.parse(raw_body)
      new(JSON.parse(raw_body))
    rescue JSON::ParserError => e
      raise Malformed, "invalid JSON: #{e.message}"
    end

    def initialize(payload)
      raise Malformed, "payload must be an object" unless payload.is_a?(Hash)

      data = payload["data"]
      raise Malformed, "missing data" unless data.is_a?(Hash)

      @id = payload["id"].presence or raise Malformed, "missing id"
      @type = payload["type"]
      raise Malformed, "unsupported type #{@type.inspect}" unless TYPES.include?(@type)

      @charge_id = data["charge_id"].presence or raise Malformed, "missing charge_id"
      @amount = Money.new(Integer(data["amount"]), data["currency"].to_s)
      @invoice_number = data.dig("metadata", "invoice_number").presence or raise Malformed, "missing invoice_number"
      @failure_code = data["failure_code"]
      @created_at = Time.zone.at(Integer(payload["created"]))
    rescue ArgumentError, TypeError => e
      raise Malformed, e.message
    end

    def succeeded? = type == "charge.succeeded"
  end
end
