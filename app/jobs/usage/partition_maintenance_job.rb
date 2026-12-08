module Usage
  class PartitionMaintenanceJob
    include Sidekiq::Job

    sidekiq_options queue: "low", retry: 5

    def perform
      created = Partitions.ensure_ahead!(months: 3)
      Infra::Instrumentation.instrument("usage.partitions_created", partitions: created) if created.any?
    end
  end
end
