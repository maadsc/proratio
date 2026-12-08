module Webhooks
  # Inbound PSP webhooks: verify the signature on the raw body, store the
  # event once (unique provider + event id), answer 202 at once, process in
  # a job. A redelivered event gets 200 and is not processed again.
  class PspController < ActionController::API
    def create
      body = request.raw_post
      Signature.verify!(body, request.headers["Psp-Signature"], secret: Rails.configuration.x.psp.webhook_secret,
                                                                tolerance: Rails.configuration.x.psp.tolerance)
      payload = JSON.parse(body)
      event = InboundEvent.create_with(event_type: payload["type"].to_s, payload:)
                          .find_or_create_by!(provider: "psp", external_id: payload.fetch("id"))
      if event.previously_new_record?
        Psp::ProcessEventJob.perform_async(event.id)
        render json: { status: "accepted" }, status: :accepted
      else
        render json: { status: "duplicate" }, status: :ok
      end
    rescue Signature::Invalid => e
      render json: { error: e.message }, status: :unauthorized
    rescue JSON::ParserError, KeyError => e
      render json: { error: "malformed payload: #{e.message}" }, status: :bad_request
    end
  end
end
