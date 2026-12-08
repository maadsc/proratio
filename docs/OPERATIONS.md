# Operations

## Processes

| Process | Command | Scales on |
|---|---|---|
| web | `bundle exec puma -C config/puma.rb` | HTTP traffic (API, webhooks, back office) |
| worker | `bundle exec sidekiq -C config/sidekiq.yml` | queue latency |
| release | `bin/rails db:migrate` | once per deploy, before new code takes traffic |

Queues are weighted: `critical` 6 (card attempts, statement imports), `billing` 4, `default` 3 (matching, rollups, webhooks), `low` 1 (assistant, exports, audits). At volume, run one worker process on `critical,billing` and another on the rest, so a backlog of webhook deliveries never delays collections.

Each process needs `RAILS_MAX_THREADS` database connections (Sidekiq: its concurrency). Keep `processes × threads` under the PostgreSQL connection limit, or put PgBouncer (transaction mode) in front.

## Schedule

From [`config/schedule.yml`](../config/schedule.yml) (sidekiq-cron):

| Job | When | What |
|---|---|---|
| `Billing::RunJob` | hourly, :05 | fans out one `BillSubscriptionJob` per subscription whose period has ended |
| `Usage::RollupJob` | every minute | re-aggregates the hours that received usage |
| `Usage::PartitionMaintenanceJob` | daily 03:15 | creates the next three monthly partitions of `usage_events` |
| `Payments::PollStatementsJob` | every 10 min | imports camt.053 files from `bank/inbox` on the SFTP |
| `Payments::MatchJob` | every 5 min (and after each import) | matches unallocated transfers |
| `Dunning::ScheduleJob` | hourly | enqueues the card retries that are due |
| `Webhooks::SweepJob` | every minute | dispatches outbox events a crash left behind |
| `Exports::MonthlyJournalJob` | 1st of the month, 06:00 | previous month's journal to the accounting SFTP |
| `Invariants::AuditJob` | hourly, :30 | runs the invariant checks; reports violations to the error tracker |

All of them are safe to run twice or late.

## Configuration

| Variable | Required | Purpose |
|---|---|---|
| `DATABASE_URL` | yes | PostgreSQL 17 with the `vector` and `btree_gist` extensions |
| `REDIS_URL` | yes | Sidekiq, cache, rate limiting, locks |
| `SECRET_KEY_BASE` | yes | Rails secrets |
| `PSP_WEBHOOK_SECRET` | yes | HMAC secret for inbound card-processor webhooks; production refuses to boot without it |
| `ADMIN_PASSWORD`, `ADMIN_USER` | yes in production | basic auth for the back office and `/sidekiq` |
| `METRICS_TOKEN` | recommended | bearer token required by `/metrics` |
| `SFTP_HOST`, `SFTP_USER`, `SFTP_PRIVATE_KEY`, `SFTP_KNOWN_HOSTS_FILE`, `SFTP_ROOT` | no | bank and accounting SFTP; without `SFTP_HOST` a local folder (`SFTP_LOCAL_ROOT`, default `tmp/sftp`) is used |
| `ANTHROPIC_API_KEY`, `ANTHROPIC_MODEL` | no | the matching assistant (model defaults to `claude-opus-5-5`) |
| `DB_STATEMENT_TIMEOUT`, `DB_LOCK_TIMEOUT` | no | default 15 s and 5 s: every statement and lock wait is bounded |

## Observability

- `/health`: database, Redis and `critical` queue latency, with timings. `503` when degraded. `/up` only says the process is alive.
- `/metrics`: Prometheus gauges. Queue latency and size, dead jobs, subscriptions overdue for billing, unreconciled payments by status, open amount by currency, dead webhook deliveries, pending outbox events.
- Logs are one JSON line per request (lograge) with the correlation id, which is propagated into the jobs a request enqueues.
- Domain events are `ActiveSupport::Notifications` (`subscription.billed`, `invoice.finalized`, `usage.ingested`, `bank_statement.imported`, `payments.matched`, `ai.match_suggestion`…), logged with their duration.

Alerts worth having: `subscriptions_overdue_for_billing > 0` for an hour (the billing run is stuck), `critical` queue latency over a minute, any invariant violation, a rising `webhook_deliveries_dead`.

## Deploys and schema changes

- `strong_migrations` blocks unsafe migrations (adding a column with a volatile default, an index without `CONCURRENTLY`, renaming a column in use…). The schema is `db/structure.sql`, because triggers, exclusion constraints and partitions do not fit `schema.rb`.
- Changes that touch running code go in steps (expand, migrate, contract). For example, renaming a column: add the new one, write both, backfill in batches from a job, read the new one, stop writing the old one, drop it in a later deploy.
- Large backfills run in a job, in batches of a few thousand rows by primary key, each in its own short transaction, with `lock_timeout` set.
- New `usage_events` partitions are created by a daily job three months ahead. Rows that land in the `DEFAULT` partition (they should not) block the creation of the partition for their month: move them out first.

## Runbooks

**A statement file was rejected.** It is in `bank/rejected/` with a `.error` file next to it. `ConflictingStatement` means the bank re-issued a statement id with different content: compare with the archived one, then decide with finance. `Invalid` means the file is malformed or does not balance.

**A payment is in suspense.** Back office, Reconciliation. Allocate it by hand or ask the assistant. A card payment in suspense means an invoice was paid twice (card and transfer): it needs a refund decision.

**The invariant audit reported a violation.** The report lists the offending rows. Nothing repairs itself: find the cause before correcting data, and correct through domain operations (a credit note, a manual allocation), never by editing amounts.

**A webhook endpoint is failing.** Its deliveries retry with backoff for about a day, then go dead. Once the receiver is fixed, put its dead deliveries back in the queue:

```ruby
endpoint.deliveries.where(status: "dead").find_each do |delivery|
  delivery.update!(status: "pending")
  Webhooks::DeliverJob.perform_async(delivery.id)
end
```

Receivers deduplicate on `Proratio-Event-Id`, so a delivery that had in fact arrived does no harm.

**Rotating the webhook signing secret.** `WebhookEndpoint#rotate_secret!(grace: 24.hours)`: deliveries are signed with both secrets until the old one expires.
