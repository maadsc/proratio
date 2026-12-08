module Psp
  # Applies a stored inbound PSP event. Runs in a job, after the webhook
  # request was acknowledged: the PSP gets a fast 2xx, and a failure here is
  # retried by Sidekiq instead of by the PSP.
  module ProcessEvent
    module_function

    def call(inbound_event_id)
      inbound = InboundEvent.find(inbound_event_id)
      return inbound if inbound.status == "processed"

      event = Event.new(inbound.payload)
      apply(event)
      inbound.update!(status: "processed", processed_at: Time.current, error: nil)
      inbound
    rescue Event::Malformed, ActiveRecord::RecordNotFound => e
      # Retrying will not fix bad input: park it for a human.
      inbound&.update!(status: "failed", error: e.message.truncate(500))
      inbound
    end

    def apply(event)
      invoice = Invoice.find_by!(number: event.invoice_number)
      if event.succeeded?
        Payments::RecordCardPayment.call(invoice:, provider_ref: event.charge_id, amount: event.amount,
                                         received_on: event.created_at.to_date)
      else
        Rails.logger.info({ event: "psp.charge_failed", invoice: invoice.number, code: event.failure_code }.to_json)
      end
    end
  end
end
