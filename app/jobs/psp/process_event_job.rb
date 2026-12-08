module Psp
  class ProcessEventJob
    include Sidekiq::Job

    sidekiq_options queue: "critical", retry: 10

    def perform(inbound_event_id)
      ProcessEvent.call(inbound_event_id)
    end
  end
end
