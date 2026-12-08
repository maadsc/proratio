module Webhooks
  # HMAC-SHA256 signatures in the "t=<unix time>,v1=<hex>[,v1=<hex>]" format.
  # Signing the timestamp with the body lets receivers reject replays of an
  # old, validly signed message. During a secret rotation, outgoing messages
  # carry one v1 per active secret and a receiver accepts any of them.
  module Signature
    class Invalid < StandardError; end

    module_function

    def header(body, secrets:, at: Time.current)
      timestamp = at.to_i
      ([ "t=#{timestamp}" ] + Array(secrets).map { |secret| "v1=#{digest(secret, timestamp, body)}" }).join(",")
    end

    def verify!(body, header, secret:, tolerance:, now: Time.current)
      pairs = header.to_s.split(",").filter_map { |kv| kv.split("=", 2) if kv.include?("=") }
      timestamp = Integer(pairs.find { |k, _| k == "t" }&.last, exception: false)
      signatures = pairs.select { |k, _| k == "v1" }.map(&:last)
      raise Invalid, "malformed signature header" if timestamp.nil? || signatures.empty?
      raise Invalid, "signature timestamp outside tolerance" if (now.to_i - timestamp).abs > tolerance.to_i

      expected = digest(secret, timestamp, body)
      # Constant-time comparison: no timing side channel on the digest.
      raise Invalid, "signature mismatch" unless signatures.any? { |sig| ActiveSupport::SecurityUtils.secure_compare(expected, sig) }

      true
    end

    def digest(secret, timestamp, body) = OpenSSL::HMAC.hexdigest("SHA256", secret, "#{timestamp}.#{body}")
  end
end
