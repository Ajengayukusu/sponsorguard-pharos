# Security

SponsorGuard is a testnet policy sponsor for the Build Gasless on
Pharos challenge. This document states the threat model the design
defends, and the limits it does not claim to cover.

## Threat model

The sponsorship pool is the asset. Attackers are arbitrary senders
of native type `0x53` sponsored transactions, including malicious
target contracts. The guard must never let one sender debit another
sender's budget, never approve outside the configured policy, and
never serialise Atlantic parallel execution behind shared state.

| Threat | Defence | Proven by |
|--------|---------|-----------|
| Spoofed sender or `payerData` redirection | `ctx.sender == msg.sender` sender check before any accounting | Kata 01 spoof decline on-chain; unit and adversarial suites |
| Call smuggling, multi-call, value transfer | Layer 1: exactly one call, zero value, target and selector allowlists | `NotSingleCall`, `NonZeroValue`, `TargetNotAllowed`, `SelectorNotAllowed` tests; live A decline |
| Inflated gas limit or fee draining budget | Layer 2 caps; reservation is `gasLimit * maxFeePerGas` | Boundary tests at cap and one unit over; fuzz properties |
| One user draining the pool | Layer 3 per-user budget, grant-once, idempotent top-ups | Budget boundary tests; grant non-restoration tests |
| One hot function draining a user | Layer 4 per-(user, selector) budget | Selector boundary distinct from user budget |
| Burst abuse inside a period | Layer 5 per-user and per-selector epoch quotas | Quota boundary and epoch reset tests |
| Aggregate drain across many users | Layer 6 bucketed global budget, 16 sender-keyed buckets | Bucket boundary across two users sharing one bucket |
| Incident response | Layer 7 operator circuit breaker; only owner resumes | Pause tests; live unpause only after vault lock |
| Approved-then-reverted calls burning quota | Reservation is spent by design and priced by layer 2 caps | Kata 02 on-chain: budget fell exactly 0.0015 PROS |
| Replay, overflow-shaped inputs, malformed calldata | Deterministic decision, checked arithmetic, named declines | 105 adversarial probes; invariant campaign with ghost accounting |
| Role escalation, vault exit abuse | Owner/operator gating on every admin and exit wrapper | Adversarial suite role and exit probes |

Invariants proven by the stateful campaign: budgets plus reserves
always equal everything ever credited, the bucket ceiling is never
crossed, and nobody is approved while paused or without credit.
SponsorGuard line coverage is 97.25% and function coverage 100%
(`forge coverage`).

## Determinism and parallelism

`willPay` reads no block time, block number, or external state.
Epochs advance only by owner call. Writes touch only slots keyed by
the sender, the (sender, selector) pair, the (epoch, sender) pair,
or the sender's own budget bucket, never one global counter.

## Keys and secrets

No private keys are in this repository and none are needed to build
or test it. The tree was scanned for every wallet key used in this
challenge before publishing, with zero hits, and the proof pack
secret scan passed. Deployment keys belong in a local shell
environment only; `env.example` holds empty placeholders, never
values.

## Limits

- Testnet only. Do not point this code at production payers or
  other participants' accounts.
- The owner is trusted to configure allowlists, budgets, quotas,
  and epoch advances honestly; the operator can pause but cannot
  resume or move funds. In the live deployment owner and operator
  are the same address, so that separation is not in force live.
- Live configuration: epoch quotas are user 12 and selector 8 and
  the bucket budget is 0.03 PROS in the deployed guard since
  19 Dec 2026, so layers 5-6 (burst quotas and
  the bucketed global ceiling) are enabled live and were proven
  with landed decline receipts on 19 Dec 2026. All seven layers
  defend the live pool.
- Unused reservation headroom is a policy cost, not a protocol
  refund; layer 2 caps bound that cost per call.
- This is challenge code that passed the organizer's code review.
  It has not had an independent third-party audit.
