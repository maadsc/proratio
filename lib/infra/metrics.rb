module Infra
  # Prometheus text exposition for /metrics: the few numbers that tell, at a
  # glance, whether billing and collections are healthy. Gauges are read from
  # the database and Sidekiq at scrape time (cheap, indexed queries).
  module Metrics
    module_function

    def render
      gauges.map do |name, (help, samples)|
        lines = [ "# HELP proratio_#{name} #{help}", "# TYPE proratio_#{name} gauge" ]
        samples.each do |labels, value|
          label_text = labels.empty? ? "" : "{#{labels.map { |k, v| %(#{k}="#{v}") }.join(',')}}"
          lines << "proratio_#{name}#{label_text} #{value}"
        end
        lines.join("\n")
      end.join("\n") + "\n"
    end

    def gauges
      {
        sidekiq_queue_latency_seconds: [ "Age of the oldest job in each queue",
                                         queues.map { |q| [ { queue: q.name }, q.latency.round(3) ] } ],
        sidekiq_queue_size: [ "Jobs waiting in each queue", queues.map { |q| [ { queue: q.name }, q.size ] } ],
        sidekiq_dead_jobs: [ "Jobs that exhausted their retries", [ [ {}, ::Sidekiq::DeadSet.new.size ] ] ],
        subscriptions_overdue_for_billing: [ "Live subscriptions whose period ended more than 2 hours ago",
                                             [ [ {}, Subscription.billable.where(current_period_end: ..Date.yesterday).count ] ] ],
        payments_unreconciled: [ "Received payments not fully allocated",
                                 Payment.where.not(match_status: "matched").group(:match_status).count.map { |s, c| [ { status: s }, c ] } ],
        invoices_open_amount_minor: [ "Amount due on open invoices",
                                      Invoice.open.group(:currency)
                                             .sum(Arel.sql("total_minor - amount_paid_minor - amount_credited_minor"))
                                             .map { |c, v| [ { currency: c }, v ] } ],
        webhook_deliveries_dead: [ "Webhook deliveries given up on", [ [ {}, WebhookDelivery.where(status: "dead").count ] ] ],
        outbox_events_pending: [ "Events not yet dispatched", [ [ {}, OutboxEvent.pending.count ] ] ]
      }
    end

    def queues = ::Sidekiq::Queue.all
  end
end
