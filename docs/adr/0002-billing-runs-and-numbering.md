# ADR 0002: Billing runs and document numbering

Status: accepted

## Context

An hourly job bills every subscription whose period has ended. It can run twice (overlapping cron, manual retry), run late (the worker was down over a weekend), or race with a plan change or a cancellation on the same subscription. Invoice and credit-note numbers must be sequential per year **without gaps**: a missing number has to be explained to an auditor.

## Decision

**One subscription, one transaction, one lock.** [`Billing::BillSubscription`](../../app/domain/billing/bill_subscription.rb) takes `SELECT … FOR UPDATE` on the subscription, builds the invoice for the boundary that is due, moves the subscription to its next period (or cancels it), and finalizes, all before `COMMIT`. A concurrent run waits on the lock, then sees the period already advanced and returns. A plan change takes the same lock, so it lands either before the invoice (and is prorated on it) or after (and goes to the next one).

**Catch-up is a loop, not a special case.** If several boundaries are due, each is billed in its own transaction, oldest first, each on its own invoice. A crash in the middle leaves a consistent state from which the next run continues.

**The database refuses double billing.** `billing_key` (`sub:<id>:<boundary>`) is unique, and an exclusion constraint (`btree_gist`) forbids two non-void invoices of the same subscription whose service periods overlap. These never fire in normal operation; they are there for the bug nobody has written yet.

**Gapless numbering with a counter row.** [`Invoicing::Numbering`](../../app/domain/invoicing/numbering.rb):

```sql
INSERT INTO document_number_series (series, fiscal_year, next_value) VALUES ('INV', 2026, 2)
ON CONFLICT (series, fiscal_year) DO UPDATE SET next_value = document_number_series.next_value + 1
RETURNING next_value - 1
```

runs inside the finalizing transaction. The row lock serializes finalizations of one series; a rollback undoes the increment, so the number is reused. A concurrency spec rolls back half of 40 parallel numberings and checks the counter.

**Finalized means immutable.** A trigger rejects changes to a finalized invoice other than its settlement columns (amount paid, credited, status). Lines can only be written while the invoice is a draft, and a deferred constraint trigger checks at `COMMIT` that they sum to the subtotal. Cancelling an invoice issues a credit note with its own gapless number.

## Rejected

- **A PostgreSQL `SEQUENCE`.** Fast and lock-free, but not transactional: rolled-back finalizations leave holes.
- **Numbering in a separate, later step.** Avoids the serialization, but leaves a window where an issued invoice has no number, which is worse than a short wait.
- **Advisory lock per customer for billing.** Would also work; the subscription row is already the natural unit and is needed anyway.

## Consequences

- Finalization throughput per series is bounded by how short the finalizing transaction is. It does no network I/O: the card attempt is enqueued after commit, webhook events go to the outbox.
- Usage is priced from `usage_events` (the source of truth), not from the rollups, so the bill never depends on whether the rollup job has caught up.
- Late usage is re-rated on the next invoice (`usage_rerate` lines): with tiered prices an event cannot be priced alone, so the period is priced again with its new total minus what was billed. Ingestion refuses events older than the re-rating window (35 days), which bounds the look-back to one period.
