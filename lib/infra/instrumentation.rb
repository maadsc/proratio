module Infra
  # Thin wrapper over ActiveSupport::Notifications so business events share
  # one namespace ("*.proratio") and one structured (JSON) log format.
  module Instrumentation
    NAMESPACE = "proratio".freeze

    module_function

    def instrument(event, payload = {}, &)
      ActiveSupport::Notifications.instrument("#{event}.#{NAMESPACE}", payload, &)
    end

    def subscribe!
      ActiveSupport::Notifications.subscribe(/\.#{NAMESPACE}\z/o) do |event|
        Rails.logger.info(log_line(event))
      end
    end

    def log_line(event)
      payload = event.payload.except(:exception_object)
      {
        event: event.name.delete_suffix(".#{NAMESPACE}"),
        duration_ms: event.duration.round(2),
        correlation_id: Current.correlation_id
      }.merge(payload).compact.to_json
    end
  end
end
