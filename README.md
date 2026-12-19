# SponsorGuard

![SponsorGuard cover: quota dial and lighthouse in the Pharos blue palette](docs/assets/cover.png)

**A layered policy sponsor for Pharos Atlantic sponsored transactions.**
Track 1 submission for the *Build Gasless on Pharos* Developer Challenge
(Pharos Atlantic Testnet, chain ID 688689).

## 60-second verify (no wallet, nothing signed)

1. **Dashboard trial:** open
   https://ajengayukusu.github.io/sponsorguard-pharos/ and tap the three
   reviewer-trial buttons. Each one asks the deployed guard's read-only
   `checkPayment` and shows the named decision: B `Approved`, C
   `UserBudgetInsufficient`, A `SelectorNotAllowed`.
2. **Contract tests:** `forge test` (160 tests: 23 unit, 31 fuzz,
   105 adversarial, 1 invariant campaign checking 12 invariants).
3. **Client preview:** `node examples/second-app/checkin-bot.mjs`
   previews wallets A, B, and C against the deployed guard read-only
   (expected: A `Approved`, B `Approved`, C `UserBudgetInsufficient`).

Scope, honestly: SponsorGuard is a policy contract plus a client library
and dashboard. It is not a relayer or paymaster network at GasPass or
Gasreef scale, and it has no relay backend. All seven layers are enabled in the live deployment since
19 Dec 2026; see the live-configuration table below.

## Judge quickstart (2 minutes, no wallet)

1. **Live dashboard:** https://ajengayukusu.github.io/sponsorguard-pharos/
   reads Atlantic directly. Try the Policy preview: pick a sender,
   target, and function, and the deployed guard returns its named
   decision read-only. Nothing is signed, nothing is spent.
2. **Demo video (1:56):** https://youtu.be/W730F59MKLc
3. **Proof:** [`SUBMISSION_PROOF.md`](SUBMISSION_PROOF.md) maps every
   guide requirement to its receipt; `evidence/*.json` holds the
   machine-readable record, including the live run through
   SponsorGuard itself (B control approved with sender delta exactly
   0 wei, eleven landed named declines across eight distinct reasons,
   a 34-transaction live campaign on 19 Dec 2026 (28 approved, 6
   declined, in `evidence/live-campaign-2026-12-19.json`), and
   `FeeCapTooHigh` proven by preview because the node rejects that
   broadcast).
4. **Contracts, source-verified on Pharosscan:** SponsorGuard
   [`0x42648e81cbf39dff7552a6a1e5c91212c13cd934`](https://atlantic.pharosscan.xyz/address/0x42648e81cbf39dff7552a6a1e5c91212c13cd934),
   demo target GuardedCheckIn
   [`0xd8352b9ee0622bd13e1bee8c2e137a02d1f09fdd`](https://atlantic.pharosscan.xyz/address/0xd8352b9ee0622bd13e1bee8c2e137a02d1f09fdd).
   Live since 12 Dec 2026. The organizer initially locked 205 PROS;
   the recorded locked balance after the 19 Dec 2026 campaign is
   204.997226268 PROS.
5. **Reproduce:** `forge test` runs 160 tests (unit, fuzz, invariant,
   adversarial). SponsorGuard line coverage 97.25%, function coverage
   100% (`forge coverage`). Adopting it in another app:
   [`INTEGRATION.md`](INTEGRATION.md) with the zero-dependency
   [`client/`](client/) library and a second example app in
   [`examples/second-app/`](examples/second-app/). Threat model:
   [`SECURITY.md`](SECURITY.md). Comparison against the reference
   sponsors: [`BENCHMARK.md`](BENCHMARK.md).

> *The harbour signal room for sponsored gas.*
> SponsorGuard is drawn like a nautical chart in the Pharos palette: a
> pale blue chart-paper surface, deep ocean-blue ink, bright Pharos blue
> and cyan accents, and signal-amber reserved for the moment a quota runs
> low. Its signature instrument is the **quota dial** — every budget in the
> system is a gauge with a needle, a safe arc, and a redline, because that
> is exactly what a sponsorship budget is. The decision ledger below is the
> chart table: one line per decision, in the open, auditable by anyone.

---

## The problem

On Atlantic, any application can ask a sponsor contract to pay its users'
gas through native sponsored transactions (type `0x53`). The sponsor's
`willPay` policy is the only thing standing between the sponsorship pool
and everyone who would drain it:

- An **inflated `gasLimit`** burns budget, because approval reserves
  `gasLimit * maxFeePerGas` up front — even for a trivial call.
- A **reverting call still spends quota**: approval is committed before
  the target runs, so a broken or malicious target can burn the pool one
  approved revert at a time.
- A **single hot function** can drain a user's whole budget, and a
  **single heavy user** can drain the pool for everyone else.
- A sponsor that writes shared state on every approval **serialises the
  chain's parallel execution** behind one storage slot.

The challenge's own reference sponsors each solve part of this. None of
them layers all of the defences at once. SponsorGuard does.

## What SponsorGuard adds

`contracts/SponsorGuard.sol` implements the Atlantic `ISponsor` interface
(`willPay`, selector `0x1e0cf379`) with seven layers, all enabled in the live deployment since
19 Dec 2026. Every layer can decline on its own, every decline has a
named reason, and the read-only `checkPayment` preview returns that
reason before anything is signed:

| # | Layer | Rule | Decline reason |
|---|-------|------|----------------|
| 1 | Call isolation | Exactly one call, zero value, target allowlisted, selector allowlisted for that target | `TargetNotAllowed`, `SelectorNotAllowed`, `NonZeroValue`, `NotSingleCall` |
| 2 | Cost caps | `gasLimit` ≤ cap and `maxFeePerGas` ≤ fee cap | `GasLimitTooHigh`, `FeeCapTooHigh` |
| 3 | Per-user budget | Upfront reservation must fit the sender's own budget | `UserBudgetInsufficient` |
| 4 | Per-selector budget | The same reservation must also fit the (sender, selector) budget | `SelectorBudgetInsufficient` |
| 5 | Epoch quotas | Per-user and per-selector transaction counts per epoch | `UserTxQuotaExceeded`, `SelectorTxQuotaExceeded` |
| 6 | Bucketed global budget | Per-epoch spend ceiling per sender bucket (aggregate ceiling = bucket budget × bucket count) | `GlobalBudgetExceeded` |
| 7 | Circuit breaker | Operator can pause instantly; only the owner can resume | `Paused` |

### Live deployment configuration (what is actually enabled)

Read back from the deployed guard on 19 Dec 2026 after the live
campaign and recorded in [`SUBMISSION_PROOF.md`](SUBMISSION_PROOF.md).
All seven layers are enabled live:

| Setting | Live value | Meaning |
|---------|------------|---------|
| Paused | `false` | Guard is active; layer 7 breaker is available, not tripped |
| Gas cap / fee cap | 300,000 gas / 10 gwei | Layer 2 active; max reservation 0.003 PROS per call |
| Allowlist | GuardedCheckIn with `checkIn(uint256)` and `ping()` | Layer 1 active |
| User budgets | A 0.03 PROS, B 0.032 PROS, C 0 | Layer 3 active; balances after the 19 Dec campaign reservations |
| Selector budgets | `checkIn(uint256)` and `ping()` granted to A and B | Layer 4 active for both selectors |
| Epoch quotas (layer 5) | user 12, selector 8, epoch 3 | **Enabled live**; quota declines landed on-chain 19 Dec 2026 |
| Bucketed global budget (layer 6) | 16 buckets, bucket budget 0.03 PROS per epoch | **Enabled live**; `GlobalBudgetExceeded` decline landed on-chain 19 Dec 2026 |
| Owner / operator | Same address | Role separation exists in code but is **not** separated in this deployment |
| Vault | Initially locked 205 PROS on 12 Dec 2026; recorded locked balance 204.997226268 PROS after the 19 Dec campaign | The 205 figure is the initial lock, not the current balance |

Plus the baseline rules every Atlantic policy must keep: the sender check
(`ctx.sender == msg.sender`, so nobody can debit anyone else and
`payerData` cannot redirect a budget), a deterministic decision (no block
time, number, or external calls), declines by returning `false`, and
writes that touch only slots keyed by the sender, the (sender, selector)
pair, the (epoch, sender) pair, or the sender's own budget bucket — never
one global counter.

**Epochs without clocks.** Quotas need periods, but `willPay` must stay
deterministic, so SponsorGuard never reads the clock. All per-epoch
counters are keyed by an `epoch` value that only the owner advances;
advancing it resets every quota and the bucketed budget in O(1), with no
iteration over accounts.

**Grant safety.** Initial grants are one-time: re-running a grant batch
never restores spent budget. Top-ups are keyed by batch id and apply
exactly once, so a retried funding script cannot double-credit. Revoking
a user zeroes its budget and blocks initial re-grants; only an explicit
top-up can restore it.

**Vault operation.** SponsorGuard locks its funds in the Atlantic
SponsorRegistry (`lockFor`), sets its gas-price cap before locking, and
supports the full exit flow (`withdraw` → delay → `claim`) through owner
wrappers, with a `vaultStatus` view for monitoring.

`contracts/GuardedCheckIn.sol` is the thin demo application: a check-in
contract whose calls are the transactions being sponsored, including a
zero-argument revert probe that demonstrates the approved-then-reverted
boundary.

## Architecture

```text
 user wallet ──signs 0x53──▶ Atlantic node ──willPay(ctx)──▶ SponsorGuard
                                                              │ implemented layers
                                                              │ (live config above)
                                                              ▼
                                        SponsorRegistry ◀── lockFor / caps / exit
                                                              │
                                        target call ──▶ GuardedCheckIn (demo app)
```

- The node builds the 8-field `PaymentContext` from the signed
  transaction and calls `willPay` as the recovered sender.
- SponsorGuard evaluates the layers in order and, on approval, deducts
  the upfront reservation (`gasLimit * maxFeePerGas`) from the user's
  budget and the selector budget, increments the epoch counters, charges
  the sender's global-budget bucket, and emits `SponsorshipApproved`.
- The registry settles the real fee (`gasUsed * effectiveGasPrice`)
  against the locked balance afterwards. Unused reservation headroom is
  a policy cost, not a protocol refund — which is why layer 2 exists.

## Repository layout

```text
contracts/
  ISponsor.sol        Atlantic sponsorship + registry interfaces (protocol ABI)
  SponsorGuard.sol    The Track 1 policy sponsor
  GuardedCheckIn.sol  Demo target application
test/contracts/
  SponsorGuard.t.sol          23 unit tests (no external libraries needed)
  SponsorGuardFuzz.t.sol      31 fuzz properties, 512 runs each
  SponsorGuardInvariant.t.sol 12 invariants, stateful campaign
  SponsorGuardPentest.t.sol   105 adversarial probes
  SponsorGuardTestBase.sol    Shared fixture for the three suites above
scripts/
  deploy_dry_run.mjs  Read-only Atlantic deployment dry run (never broadcasts)
  deploy_runbook.mjs  Full post-funding deployment runbook (dry-run default,
                      funding-gated, exact calldata plan)
  RUNBOOK.md          Deployment, verification, and exit/refund procedure
docs/
  index.html          Live status dashboard, published at
  assets/             https://ajengayukusu.github.io/sponsorguard-pharos/
                      — reads Atlantic directly from the browser:
                      ChallengeSponsor budgets as quota dials,
                      SponsorRegistry state, a read-only checkPayment
                      policy preview (no wallet needed), and the
                      evidence ledger below
SUBMISSION_PROOF.md   Boundaries, control, and fee-attribution proof
INTEGRATION.md        Adopting SponsorGuard in another Atlantic app
BENCHMARK.md          Comparison vs the reference sponsors
client/               Zero-dependency JS client (preview, decoder, 0x53 builder)
examples/second-app/  Independent consumer app built on the client
SECURITY.md           Threat model, defences, and honest limits
evidence/             Proof-pack JSON evidence (secret scan passed)
LICENSE               MIT
foundry.toml          Solidity 0.8.24, EVM paris, optimizer 200 runs
```

## Run the tests

Requires Foundry (forge 1.9.x used for the results below).

```bash
forge test
```

Verified result on this code (12 Dec 2026):

```text
Ran 5 test suites: 160 tests passed; 0 failed; 0 skipped
(23 unit + 31 fuzz at 512 runs each + 105 adversarial probes
 + 1 invariant campaign checking 12 invariants, 64 runs x depth 48)
```

The fuzz suite proves the properties, not examples: exact reserve
accounting at any gas/fee inside the caps, every named decline at any
input outside them, budget/quota/bucket boundaries exact to one wei,
grant and top-up idempotence, and `checkPayment` agreeing with
`willPay` on every generated context. The invariant campaign drives
valid payments, tampered contexts, spoofs, top-ups, replays, pauses,
and epoch advances against ghost accounting: budgets plus reserves
always equal everything ever credited, the bucket ceiling is never
crossed, and nobody is approved while paused or without credit. The
adversarial suite probes call smuggling, malformed calldata, identity
spoofing, replay, overflow-shaped inputs, role escalation, grant
abuse, bucket collisions, decision-reason priority, constructor
abuse, and vault exit abuse. Coverage (`forge coverage`): SponsorGuard 97.25% lines, 94.20%
statements, 100% functions; GuardedCheckIn 100% across the board.
The deployed contract source is
unchanged by these suites; they test the exact code that passed the
organizer's code review.

The suite covers, among others: the clean control approval and its exact
reservation; spoofed-sender and `payerData` redirection declines; every
call-isolation reason; gas-cap and fee-cap boundaries (at the cap
approves, one unit over declines); the per-user budget boundary (16
approvals at the test sizing, the 17th declines); the per-selector budget
boundary proven distinct from the user budget; per-user and per-selector
epoch quota boundaries and the epoch reset; the global bucket budget
boundary across two users sharing one bucket; grant non-restoration,
idempotent top-ups, and revoke semantics; the operator circuit breaker
(operator trips, only owner resumes); and the full vault fund → cap →
exit → claim cycle against a mock registry.

## Deployment dry run (read-only)

```bash
forge build
OPERATOR_ADDRESS=0xYourOperator node scripts/deploy_dry_run.mjs
```

The script checks the chain ID, confirms the registry is live, and
estimates deployment gas from the compiled bytecode. It never signs and
never broadcasts. Measured on Atlantic, block 34,261,829: deployment
estimate **3,070,223 gas** (≈ 0.0307 PROS at the observed 10 gwei).

Deployment (executed 11 Dec 2026 after the organizer's code review and
funding pre-approval) followed the standard order — deploy (it starts
paused), allowlist targets and selectors, grant budgets, set the
registry gas-price cap; the vault lock is performed by the organizer,
and unpause comes last, after the lock:

```bash
forge create contracts/SponsorGuard.sol:SponsorGuard \
  --rpc-url "$PHAROS_RPC_URL" --private-key "$DEPLOYER_PRIVATE_KEY" --broadcast \
  --constructor-args 0x6971878d08a820dCd2ac83a879752788aDE4F6C5 \
    "$OPERATOR_ADDRESS" 300000 10000000000 16
```

## Status — what is proven, what is pending

**Proven on-chain (Atlantic, 9 Dec 2026), by this team:**

- Step 1 warmup against FaucetSponsor, with exact fee attribution:
  sponsored tx `0x9c1e75cb2a2ba91aa2e5b962d927b727d14833950813c07811a3848a4eedbfd8`
  (sender balance delta exactly 0 wei; sponsor locked balance fell by
  exactly the 60,527 gas × 1 gwei fee). Faucet funding tx
  `0xbf4d062df093e83e60b3b12324049055a55ec3f6e19caf998b57cdef5c468c08`.
- Step 2 exercises against ChallengeSponsor
  (`0xfa219F1493D5ee63cEbC266327E40F0A299D431B`), both katas fully passed
  with receipts re-read from the RPC:
  - Identity & call isolation: C's spoof declined, C paid its own fee —
    `0xb6aefff3f2158bfd2048a836c3a538a6206020f0dbd2007c1c945a764e621477`;
    A's value tamper declined —
    `0x43520eaec1bed747b64312e8145948e75fc705e0ad59d88325a076ec3a8988d0`;
    B's clean control approved, sender delta 0 —
    `0x1116cd05c24aa170aa3d5a3962cfe83492b349ae647432fff9cf37a4cb13e4ea`.
  - Revert & ledger forensics: A's approved-then-reverted call kept its
    reservation (budget fell by exactly 0.0015 PROS) —
    `0x261a48a1639c6bb841b01fb37f4b7d6259178219c0946057642131a17a88f920`;
    A's direct self-paid `willPay` left its budget untouched —
    `0x736e9bc6cbb48f7ef32f07168a4c70edcb0a7faa0027c7625009def78797ef17`.
  - Budgets after the exercises: A 0.0185 PROS, B 0.00946523 PROS, C 0.
- The type 0x53 envelope encoding used above was independently derived
  and cryptographically verified by this team before the starter kit was
  available, and the kit's own encoder agrees with it.

**Submission package, mapped to the Step 2 guide**
([guide](https://gist.github.com/code-tsao/92d422995552b995c03150009f3c9249)):

- **Boundary 1 (on-chain, reverted receipt):** A's approved-then-reverted
  call against ChallengeSponsor — the reservation was kept and A's budget
  fell by exactly 0.0015 PROS. Tx
  `0x261a48a1639c6bb841b01fb37f4b7d6259178219c0946057642131a17a88f920`.
  A second on-chain decline boundary sits beside it: C's spoofed call,
  declined with no reservation, C paying its own fee. Tx
  `0xb6aefff3f2158bfd2048a836c3a538a6206020f0dbd2007c1c945a764e621477`.
- **Boundary 2 (reproducible decision):** SponsorGuard's per-selector
  budget boundary, proven in the test suite
  (`test_selector_budget_boundary_is_distinct_from_user_budget`): two
  approvals at the selector budget, the third declined with reason
  `SelectorBudgetInsufficient` while the user budget still has room —
  reproducible locally with `forge test`, and previewable on-chain
  through `checkPayment` once deployed.
- **Control (successful, from B):** tx
  `0x1116cd05c24aa170aa3d5a3962cfe83492b349ae647432fff9cf37a4cb13e4ea`,
  status 1, sender balance delta exactly 0.
- **Source + proof files:** this repository is the source.
  [`SUBMISSION_PROOF.md`](SUBMISSION_PROOF.md) maps every guide
  requirement to its receipt, and `evidence/*.json` holds the starter
  kit proof-pack output for the kata exercises (status
  `PROOF_PACK_READY`, 5 confirmed transactions, secret scan passed)
  plus this team's own live-run records (`live-guard.json`,
  `live-declines-step3.json`), which are not proof-pack output. **No private keys** are in this
  repository or in the proof files; the tree was scanned for every
  wallet key used in this challenge before publishing, with zero hits.

**Deployed (Atlantic, 11 Dec 2026):**

- The organizer's code review of this repository passed on 11 Dec 2026
  and vault funding was pre-approved. SponsorGuard is deployed at
  [`0x42648e81cbf39dff7552a6a1e5c91212c13cd934`](https://atlantic.pharosscan.xyz/address/0x42648e81cbf39dff7552a6a1e5c91212c13cd934)
  (deploy tx
  `0x42d5dd8a426b70a4ddd28b1ef3881257bb64b0b2d6d43ce3552dfb5d52535c82`,
  block 34,392,018), with GuardedCheckIn at
  [`0xd8352b9ee0622bd13e1bee8c2e137a02d1f09fdd`](https://atlantic.pharosscan.xyz/address/0xd8352b9ee0622bd13e1bee8c2e137a02d1f09fdd).
  Source for both contracts is verified on Pharosscan.
- Configuration read back on-chain after deployment: `bucketCount` 16,
  gas cap 300,000/tx, fee cap 10 gwei (the organizer's recommended cap;
  Atlantic baseFee is 1 gwei), GuardedCheckIn allowlisted with
  `checkIn(uint256)` and `ping()` selectors, user and selector budgets
  of 0.06 PROS granted to wallets A and B (C deliberately ungranted),
  registry `maxGasPriceOf(SponsorGuard)` read back as 10 gwei
  (set tx
  `0xd21bcc864ed601700b62e899c02926e57377e95902a9c76512a2d6892532149e`).
  Max cost per sponsored call: 300,000 × 10 gwei = 0.003 PROS.
- The organizer initially locked exactly **205 PROS** in
  SponsorRegistry on 12 Dec 2026 at the 10 gwei cap. That is the
  initial lock; after the B control fee below, the recorded locked
  balance is **204.999849128 PROS**. The guard was unpaused the same
  night (tx
  `0x5d35806e88403f44cea43246a9683da1383cff36f90b3b37cb0667964d9a90c0`)
  and is **live**.

**Live through SponsorGuard itself (12 Dec 2026):**

- **B control — Approved:** tx
  `0x4748acd38d9d758e202e10af7bf9410dbaa67dfe6aa38a01708e9e9a5fbb813f`,
  status 1, payer SponsorGuard, sender balance delta exactly 0 wei,
  B budget 0.06 → 0.058 PROS, vault paid the 150,872 gas × 1 gwei fee.
- **C decline — UserBudgetInsufficient:** tx
  `0xc6fc359e2290e7b3367bf930a3546e12317985102672764fca498ea49b58101c`,
  status 0, no reservation; C paid its own fee, sponsor paid nothing.
- **A decline — SelectorNotAllowed:** tx
  `0xd356016ec2837bf241e708f1a2db3a92d0daec8d940362311b8cdfac39e6b90a`,
  status 0; declined by name, budgets and vault unchanged.
- Three further live declines (14 Dec 2026), each previewed by name
  through `checkPayment` first: **GasLimitTooHigh** at gasLimit
  300,001, tx
  `0x1fb44fbe75d67d9d2e47fbd3b6ae4bf86f52ac5b5c195c9dc7326de63c5cad10`;
  **NonZeroValue** at 1 wei, tx
  `0xe75c838069cf6735e246a1216265ebdfbf2b04d00870dfd19b3965597ca6d35f`;
  **TargetNotAllowed**, tx
  `0xb95f38dc660b10870f007231f2a9679b2aca409854a688071128745ab86db55b`.
  All status 0, sponsor paid nothing, vault and budgets unchanged.
  **FeeCapTooHigh** is proven by the `checkPayment` preview at
  11 gwei; the node itself rejects such a broadcast
  (`TX_SPONSOR_GASPRICE_TOO_HIGH`) because the registry cap and the
  policy cap are both 10 gwei, so no receipt for it can exist under
  this configuration.
- **Live campaign (19 Dec 2026):** layers 5 and 6 enabled live
  (quotas user 12 and selector 8, bucket budget 0.03 PROS across 16
  buckets), then 34 sponsored transactions: 28 approved with sender
  delta exactly 0 wei and 6 named declines including
  `SelectorTxQuotaExceeded`, `UserTxQuotaExceeded`, and
  `GlobalBudgetExceeded`, plus an approve after an epoch advance
  proving the O(1) reset. Final state: epoch 3, budgets A 0.03 and
  B 0.032 PROS, locked balance 204.997226268 PROS.
- Full record with exact wei deltas: `evidence/live-guard.json`,
  `evidence/live-declines-step3.json`,
  `evidence/live-campaign-2026-12-19.json`, and the live section of
  `SUBMISSION_PROOF.md`.
- The live status dashboard (`docs/`,
  https://ajengayukusu.github.io/sponsorguard-pharos/) reads the
  deployed guard's vault state live from the RPC and offers a
  read-only `checkPayment` preview. The relay backend remains a
  later phase; the policy contract in this repository is the Track 1
  deliverable and does not depend on it.

## Security notes

- No private keys are in this repository, and none are needed to build or
  test it. Deployment keys belong in a local shell environment only.
- `willPay` grants no power based on `msg.sender` beyond debiting the
  sender's own budgets; every administrative function is owner- or
  operator-gated.
- Testnet only. Do not point this code at production payers or other
  participants' accounts.

## License

MIT — see [`LICENSE`](LICENSE). The Atlantic protocol interface in
`contracts/ISponsor.sol` is restated so the project builds standalone.
