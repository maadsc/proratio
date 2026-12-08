# Idempotency-Key support for unsafe API requests (POST/PATCH/DELETE).
#
# The first request with a key runs inside a transaction that first inserts
# the key's row, then runs the action, then stores the response in that row.
# Everything commits together, so either the effect *and* the stored
# response exist, or neither does.
#
#  - Retried request, same key and same body: the stored response is
#    replayed (with "Idempotent-Replayed: true"); the action does not run.
#  - Same key, different request: 422, the key is bound to its first use.
#  - Two identical requests at the same instant: the second one's INSERT
#    waits on the unique index until the first commits, then replays it.
#    If the first takes longer than lock_timeout, the second gets 409 and
#    can retry later.
#  - 5xx responses are not stored (the transaction rolls back), so a retry
#    after a server error really retries.
module IdempotentRequests
  extend ActiveSupport::Concern

  HEADER = "Idempotency-Key".freeze

  included do
    around_action :idempotently, if: -> { !request.get? && request.headers[HEADER].present? }
  end

  private

  def idempotently
    key = request.headers[HEADER].to_s
    return problem(:bad_request, "Invalid idempotency key", "at most 255 characters") if key.length > 255

    fingerprint = Digest::SHA256.hexdigest([ request.method, request.path, request.raw_post ].join("\n"))
    ActiveRecord::Base.transaction do
      record = claim(key, fingerprint)
      next replay_or_reject(record, fingerprint) unless record.nil?

      run_action { yield }
      raise ActiveRecord::Rollback if response.status >= 500

      IdempotencyRecord.where(api_key_id: Current.api_key.id, key:)
                       .update_all(response_status: response.status, response_body: response.body,
                                   response_content_type: response.media_type, updated_at: Time.current)
    end
  rescue ActiveRecord::LockWaitTimeout
    problem(:conflict, "Request in progress", "a request with this idempotency key is still being processed")
  end

  # @return [IdempotencyRecord, nil] the existing record, or nil if this
  #   request claimed the key
  def claim(key, fingerprint)
    inserted = IdempotencyRecord.insert_all(
      [ { api_key_id: Current.api_key.id, key:, fingerprint:, request_method: request.method, request_path: request.path,
          created_at: Time.current, updated_at: Time.current } ],
      unique_by: %i[api_key_id key], returning: %w[id]
    )
    inserted.rows.any? ? nil : IdempotencyRecord.find_by!(api_key_id: Current.api_key.id, key:)
  end

  def replay_or_reject(record, fingerprint)
    if record.fingerprint != fingerprint
      problem(:unprocessable_content, "Idempotency key reused",
              "this key was already used for a different request (#{record.request_method} #{record.request_path})")
    else
      response.headers["Idempotent-Replayed"] = "true"
      render body: record.response_body, status: record.response_status, content_type: record.response_content_type
    end
  end

  # The action runs in a savepoint: if it fails with a handled error (a 4xx
  # rendered by rescue_from), its writes are undone but the key's row stays,
  # so the error response is stored and replayed like any other.
  def run_action
    ActiveRecord::Base.transaction(requires_new: true) { yield }
  rescue StandardError => e
    rescue_with_handler(e) || raise
  end
end
