# ADR 0003: Jobs, idempotency and the outbox

Status: accepted

## Context

Sidekiq gives at-least-once execution: a job can run twice (retry after a timeout whose work had in fact committed, a worker killed after the commit and before the ack). HTTP clients retry too. External systems (card processor, webhook receivers, bank SFTP) fail independently of us. None of this may produce a second charge, a second invoice, a lost event or a payment applied twice.

## Decision

**Every effect has a natural key, enforced by a unique index.** Usage events: `(customer, idempotency_key, occurred_at)`. Payments: `(source, provider_ref)` (bank reference or charge id). Bank statements: file checksum, and `(iban, statement_ref)` with a content digest so a re-sent identical statement is a no-op and a different one is refused. Inbound PSP events: `(provider, external_id)`. Invoices: `billing_key`. Jobs are written so that running them again finds the effect and stops.

**API idempotency stores the response in the same transaction as the effect.** [`IdempotentRequests`](../../app/controllers/concerns/idempotent_requests.rb) inserts the key's row, runs the action in a savepoint, stores the response, and commits it all together. A retry replays the stored bytes. A concurrent duplicate waits on the unique index and replays once the first commits (or gets `409` after `lock_timeout`). 5xx responses are not stored, so a retry after a crash really retries. The same key with a different body is a `422`.

**No network I/O inside a transaction.** Card charges ([`Dunning::Attempt`](../../app/domain/dunning/attempt.rb)) are made outside any transaction with the idempotency key `attempt:<id>`; the processor returns the same charge on retry, and the result is recorded under the invoice lock. Webhook deliveries happen in their own job.

**Transactional outbox for outgoing events.** Domain code writes an `outbox_events` row in its own transaction and schedules the dispatch with `ActiveRecord.after_all_transactions_commit`, so no job ever points at data that was rolled back. A sweep job every minute dispatches anything a crash left behind. Each `(event, endpoint)` pair is a unique delivery row; delivery retries 5xx/408/429/network errors with exponential backoff and jitter, and marks any other 4xx dead immediately (the receiver rejected it; retrying will not help).

**Queues by urgency, weighted.** `critical` (card attempts, statement imports) 6, `billing` 4, `default` 3, `low` 1 (assistant, exports, audits). Weighted so that `low` cannot starve but cannot crowd out collections either. The matching job backs off when the critical queue's latency is high: the work is not urgent and the database is shared.

**Shared queues without a coordinator.** The payment matcher claims rows with `FOR UPDATE SKIP LOCKED`: any number of workers, no double processing, no waiting. The usage rollup takes its whole work set from Redis with `RENAME`, which is atomic; a crashed run's renamed set is found by `SCAN` and finished by the next one. Recomputing an hour from the events (rather than incrementing) makes reprocessing harmless.

## Rejected

- **Exactly-once job execution** (unique-jobs plugins). Reduces duplicates but cannot eliminate them; correctness would still rest on idempotent effects, so the plugin adds a dependency without removing the need.
- **Publishing webhooks directly from callbacks.** Either before commit (event for data that may roll back) or after commit (event lost if the process dies in between).

## Consequences

- Every job argument is a primitive id (`strict_args!`), and jobs reload state rather than trusting arguments.
- Correlation ids flow from the HTTP request to the jobs it enqueues and into the logs, so one payment can be followed from webhook to allocation.
