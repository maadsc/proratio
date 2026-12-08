# ADR 0001: Money, rounding and splitting

Status: accepted

## Context

Prices come in several shapes: a per-seat fee, tiered unit prices smaller than a cent (0.0008 EUR per API call), a fraction of a period after a mid-period change, a tax rate. Invoices are legal documents: each printed line must be reproducible from its inputs, and the lines must add up to the printed total. Revenue is spread over months; payments are spread over invoices. Any of these done naively loses or creates cents.

## Decision

**Integer minor units plus an ISO currency, everywhere.** Columns are `bigint *_minor` with a `currency` column. [`Money`](../../app/domain/money.rb) is an immutable value object that knows each currency's exponent (`JPY` has none) and refuses `Float` input outright, with an error naming the value. Operations across currencies raise; there is no implicit conversion anywhere.

**Exact intermediate arithmetic, one rounding.** Tiered pricing ([`Pricing::Tiers`](../../app/domain/pricing/tiers.rb)) and proration ([`Billing::Proration`](../../app/domain/billing/proration.rb)) compute on `Rational` and round once, at the end, half away from zero (the usual commercial rule for invoices; `half_even` is available for other uses). Rounding tier by tier would make 1 001 + 1 001 calls cheaper billed separately than together.

**Tax on the subtotal, once.** Computing tax per line and summing gives a total that differs from `subtotal × rate` by a few cents on long invoices, which customers notice and accountants reject.

**Proration credit and charge as two lines, rounded separately.** Each is a line the customer can check by hand (`49.00 × 21/31`). Netting them first would be marginally more precise and impossible to explain.

**Splitting uses largest remainder (Hamilton).** [`Apportion.split`](../../app/domain/apportion.rb) gives each part the floor of its exact share, then hands the leftover units to the largest fractional remainders, ties broken by position. Parts always sum to the total, each part is within one unit of its exact share, and the result is deterministic. A property spec checks this on random inputs.

**Negative balances are carried, not refunded.** A downgrade can make an invoice's subtotal negative. The invoice is issued at zero with a "credit carried forward" line, and the credit becomes a pending item on the next invoice. Refunds are a separate, deliberate operation.

## Rejected

- **`BigDecimal` columns for amounts.** Exact, but invites arithmetic with arbitrary scale and makes "how many decimals does this currency have" everyone's problem. Integers make the invariant structural.
- **A money gem.** The needs are narrow (no FX, no formatting locales), and the rules above (no floats, one rounding point, explicit mode) are easier to enforce in 120 lines we own.

## Consequences

- Tier unit prices are stored as decimal **strings** in JSON (`"0.0008"`); a JSON number would be parsed as a float and is rejected.
- Display formatting happens only at the edges ([`ApplicationHelper#money`](../../app/helpers/application_helper.rb), the API returns integers).
