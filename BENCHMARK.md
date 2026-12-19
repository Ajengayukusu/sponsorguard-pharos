# Benchmark: SponsorGuard vs the reference sponsors

Compiled from primary sources: the starter-kit `ChallengeSponsor.sol`
(284 lines, read in full; the kit is not vendored in this repo), the
deployed SponsorGuard source in this repo
([`contracts/SponsorGuard.sol`](contracts/SponsorGuard.sol)), and live
Atlantic receipts recorded in [`SUBMISSION_PROOF.md`](SUBMISSION_PROOF.md)
and [`evidence/`](evidence/). Rows about SponsorGuard describe the
implemented contract; where the live deployment differs, the row says
so. This is a feature and proof comparison, not a performance benchmark.

| Property | ChallengeSponsor (kit reference) | SponsorGuard (this entry) |
| --- | --- | --- |
| Policy layers | 1 budget + single target/selector allowlist | 7 layers, all enabled live since 19 Dec 2026 (call isolation, cost caps, per-user budget, per-selector budget, epoch quotas 12/8, bucketed global budget 0.03 PROS per bucket, circuit breaker) |
| Named decline reasons | 8 (Paused, WrongChain, NotSingleCall, WrongTarget, NonZeroValue, WrongSelector, GasLimitTooHigh, InsufficientBudget) | 14, adding SenderMismatch, FeeCapTooHigh, UserTxQuotaExceeded, SelectorTxQuotaExceeded, SelectorBudgetInsufficient, GlobalBudgetExceeded |
| Targets / selectors | Exactly 1 target, 1 selector, fixed at construction | Allowlist mapping, many targets each with its own selector set, owner-managed |
| Fee cap | None in policy (registry cap only) | Per-policy `maxFeePerGas` cap, decline by name |
| Per-function budget | No | Yes, per (user, selector) budget distinct from user budget |
| Rate quotas | No | Per-user 12 and per-selector 8 epoch quotas enabled live, O(1) reset proven on-chain 19 Dec 2026 |
| Global pool ceiling | No | Bucketed epoch budget enabled live, 16 sender-keyed buckets at 0.03 PROS per bucket, parallel-safe, decline proven on-chain |
| Grant safety | Grant-once initial budget | Grant-once + idempotent batch top-ups + revoke |
| Circuit breaker | Pause flag | Operator trips instantly, only owner resumes in code; owner and operator are the same address in the live deployment |
| Read-only preview | `checkPayment` | `checkPayment` + client library + dashboard preview, no wallet |
| Reservation rule | `gasLimit * maxFeePerGas` upfront, kept on revert | Same protocol rule, bounded by gas and fee caps (max 0.003 PROS per call at deployed settings) |
| Live proof | Kata control B delta exactly 0 wei (tx 0x1116cd05...13e4ea) | Same kata proof plus live run through SponsorGuard itself: B approved delta 0 (0x4748acd3...fbb813f) and five landed named declines: UserBudgetInsufficient (0xc6fc359e...b58101c), SelectorNotAllowed (0xd356016e...e6b90a), GasLimitTooHigh (0x1fb44fbe...cad10), NonZeroValue (0xe75c8380...d35f), TargetNotAllowed (0xb95f38dc...db55b); FeeCapTooHigh proven by preview, node-rejected; plus 19 Dec 2026 campaign of 34 sponsored txs (28 approved delta 0, 6 named declines incl. quota and global bucket) in evidence/live-campaign-2026-12-19.json |
| Tests | Kit proof-pack | 160 tests (23 unit + 31 fuzz x512 + 105 adversarial + 1 invariant campaign checking 12 invariants), 97.25% line coverage |

Reading: the reference sponsor proves the protocol; SponsorGuard layers the
defences a real sponsorship pool needs so one hot function, one heavy user,
or one inflated gas limit cannot drain it, and every decline is named before
anything is signed. Honest scope: it is a policy contract with a client and
dashboard, not a relayer network; all seven layers are enabled live
(quotas and bucket budget set above 0) before they defend the live pool.
