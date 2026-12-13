# Benchmark: SponsorGuard vs the reference sponsors

Measured from primary sources only: the starter-kit `ChallengeSponsor.sol`
(284 lines, read in full), the deployed SponsorGuard source in this repo,
and live Atlantic receipts. No invented numbers; every row is checkable in
the named source.

| Property | ChallengeSponsor (kit reference) | SponsorGuard (this entry) |
| --- | --- | --- |
| Policy layers | 1 budget + single target/selector allowlist | 7 independent layers (call isolation, cost caps, per-user budget, per-selector budget, epoch quotas, bucketed global budget, circuit breaker) |
| Named decline reasons | 8 (Paused, WrongChain, NotSingleCall, WrongTarget, NonZeroValue, WrongSelector, GasLimitTooHigh, InsufficientBudget) | 14, adding SenderMismatch, FeeCapTooHigh, UserTxQuotaExceeded, SelectorTxQuotaExceeded, SelectorBudgetInsufficient, GlobalBudgetExceeded |
| Targets / selectors | Exactly 1 target, 1 selector, fixed at construction | Allowlist mapping, many targets each with its own selector set, owner-managed |
| Fee cap | None in policy (registry cap only) | Per-policy `maxFeePerGas` cap, decline by name |
| Per-function budget | No | Yes, per (user, selector) budget distinct from user budget |
| Rate quotas | No | Per-user and per-selector epoch quotas, O(1) reset |
| Global pool ceiling | No | Bucketed epoch budget, 16 sender-keyed buckets, parallel-safe |
| Grant safety | Grant-once initial budget | Grant-once + idempotent batch top-ups + revoke |
| Circuit breaker | Pause flag | Operator trips instantly, only owner resumes |
| Read-only preview | `checkPayment` | `checkPayment` + client library + dashboard preview, no wallet |
| Reservation rule | `gasLimit * maxFeePerGas` upfront, kept on revert | Same protocol rule, bounded by gas and fee caps (max 0.003 PROS per call at deployed settings) |
| Live proof | Kata control B delta exactly 0 wei (tx 0x1116cd05...13e4ea) | Same kata proof plus live run through SponsorGuard itself: B approved delta 0 (0x4748acd3...fbb813f), C declined UserBudgetInsufficient (0xc6fc359e...b58101c), A declined SelectorNotAllowed (0xd356016e...e6b90a) |
| Tests | Kit proof-pack | 160 tests (23 unit, 31 fuzz x512, 105 adversarial, 12 invariants), 97.25% line coverage |

Reading: the reference sponsor proves the protocol; SponsorGuard layers the
defences a real sponsorship pool needs so one hot function, one heavy user,
or one inflated gas limit cannot drain it, and every decline is named before
anything is signed.
