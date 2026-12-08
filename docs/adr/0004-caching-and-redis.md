# ADR 0004: What Redis is used for

Status: accepted

## Context

Redis is already there for Sidekiq. It is tempting to use it for everything; it is also the component whose data we are least willing to treat as authoritative (eviction, failover with lost writes).

## Decision

Redis holds **nothing that cannot be rebuilt from PostgreSQL**. It is used for:

**Entitlements cache.** The customer's product asks "what may this customer use?" on every request. [`Entitlements::Resolver`](../../app/domain/entitlements/resolver.rb) caches the static part (plan, status, features, quotas) under `entitlements/v1/<customer>/<version>`. Every change to entitlements increments `customers.entitlements_version` **in the same transaction** as the change. The old key becomes unreachable at commit; nothing is deleted, so there is no window in which a reader repopulates the cache with pre-change data after a delete. Old keys expire. `race_condition_ttl` lets one caller recompute an expiring hot key while others get the previous value for a few seconds. Usage counters are not cached: they come from hourly rollups in one indexed read.

**Rate limiting.** A token bucket per API key, as a Lua script so the read-refill-take is atomic, using Redis `TIME` so app servers with skewed clocks agree.

**Work sets.** The "hours to re-aggregate" set fed by usage ingestion. Losing it would delay the dashboards; billing reads the events, not the rollups.

**Mutual exclusion for singleton jobs.** `SET NX PX` with a random token and a compare-and-delete script, for jobs that should not overlap (statement polling, rollup). These are *efficiency* locks: correctness never depends on them, because the work underneath is idempotent and protected by PostgreSQL constraints.

## Rejected

- **Distributed locks for correctness** (e.g. "only one billing run at a time"). A Redis lock can be lost (expiry during a GC pause, failover). Correctness is enforced by row locks and constraints in the database that holds the data.
- **Delete-on-write cache invalidation.** Correct only if the delete happens after commit and no reader repopulates in between; the versioned key makes both concerns disappear.

## Consequences

- A Redis outage degrades the system (no cache, no rate limiting, jobs pause) but loses no business data.
- Tests use Redis database 15, flushed before each example.
