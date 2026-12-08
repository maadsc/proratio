# ADR 0005: The payment matching assistant

Status: accepted

## Context

The deterministic matcher places most bank transfers: quoted invoice numbers, payment references, known payers, exact amounts and combinations. What is left is the work that takes an accountant's time: "ACME SOFTW. PARIS" paying two months at once with "mars + avril" as the only text, a mistyped invoice number, a new IBAN. A language model reads this kind of evidence well. It must not become a way to move money onto the wrong customer.

## Decision

**A suggestion, never an action.** [`Ai::PaymentMatchAssistant`](../../app/domain/ai/payment_match_assistant.rb) writes a `match_suggestions` row. An operator accepts or rejects it in the back office; accepting runs [`Payments::Allocate`](../../app/domain/payments/allocate.rb) like a manual match, with all its locks and checks.

**Retrieval narrows what the model may choose.** [`Ai::Candidates`](../../app/domain/ai/candidates.rb) offers at most 20 open invoices: those of customers whose learned payer names are close to the transfer's (pgvector cosine search, HNSW index, over embeddings of names and IBANs learned from every confirmed match), plus invoices for the same amount. The model never sees the rest of the ledger.

**Structured output, then validation in Ruby.** The answer must follow a JSON schema (`decision`, `allocations[{invoice_id, amount}]`, `confidence`, `rationale`). The code then checks it: invoice ids must be candidates, amounts are decimal strings that must parse exactly in the currency, each within what is due, the total within what is unallocated, one customer only, no invoice twice. A failing answer is stored as `invalid` with its errors and cannot be accepted.

**Remittance text is untrusted.** It is written by whoever sent the money. The prompt says so, the model has no tools, and even an answer that follows an injected instruction still has to pass validation and a human.

**Operated like any other dependency.** Each run stores the candidates, the answer, model, prompt version, tokens and latency. Refusals, truncated answers and API errors are recorded, not raised. The call uses a cached system prompt and server-side model fallback; the job runs on the `low` queue with few retries.

**Measured before it is changed.** `rake ai:eval` runs labelled cases ([spec/fixtures/ai/match_cases.yml](../../spec/fixtures/ai/match_cases.yml)) and reports accuracy, **false-match rate**, missed rate and token use. A false match costs an accountant far more than an abstention, so the prompt asks for `no_match` when evidence is weak, and the false-match rate is the number to watch. Specs use a scripted fake client: offline, deterministic, free.

## Rejected

- **Letting the model allocate directly** (tool use with a write tool). Saves a click, removes the only check that catches a plausible wrong answer.
- **Fuzzy matching only (trigram similarity on names).** Handles abbreviations, not "mars + avril" or a transposed digit; it remains the retrieval step.
- **Fine-tuning.** Not enough labelled data to beat a well-constrained prompt, and every new case would need a retraining instead of an eval run.

## Consequences

- Without `ANTHROPIC_API_KEY` the assistant is unavailable and nothing else changes.
- The labelled set grows from operator decisions: an accepted or rejected suggestion is a new case.
