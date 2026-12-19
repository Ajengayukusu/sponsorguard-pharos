# SponsorGuard — Submission Proof

Build Gasless on Pharos Developer Challenge, Track 1 (Custom `willPay`
Policy Contract). Pharos Atlantic Testnet, chain ID 688689.
Team: Ajeng Ayu Kusuma Wardani (solo), registration pack cohort_92.
Guide: https://gist.github.com/code-tsao/92d422995552b995c03150009f3c9249

## Deliverable

- **SponsorGuard** (policy sponsor):
  [`0x42648e81cbf39dff7552a6a1e5c91212c13cd934`](https://atlantic.pharosscan.xyz/address/0x42648e81cbf39dff7552a6a1e5c91212c13cd934)
  — deployed 11 Dec 2026, tx
  `0x42d5dd8a426b70a4ddd28b1ef3881257bb64b0b2d6d43ce3552dfb5d52535c82`,
  block 34,392,018. Source verified on Pharosscan.
- **GuardedCheckIn** (demo target):
  [`0xd8352b9ee0622bd13e1bee8c2e137a02d1f09fdd`](https://atlantic.pharosscan.xyz/address/0xd8352b9ee0622bd13e1bee8c2e137a02d1f09fdd)
  — tx `0x7298247421d0f7efa8a0819074e5d358b5733d4288ab021a8a8a07273f55c05e`,
  block 34,392,008. Source verified on Pharosscan.
- **Source:** https://github.com/Ajengayukusu/sponsorguard-pharos
  (original code, not a copy of the kit's reference contracts;
  160 Foundry tests, all passing — run `forge test`: 23 unit,
  31 fuzz properties at 512 runs each, 105 adversarial probes, and
  an invariant campaign checking 12 invariants).
- **Live dashboard:** https://ajengayukusu.github.io/sponsorguard-pharos/
  (reads Atlantic directly from the browser; includes a read-only
  `checkPayment` policy preview a judge can run without a wallet).
- **Organizer code review:** passed 11 Dec 2026; Track 1 vault funding
  pre-approved. Configuration follows the organizer's conditions:
  `bucketCount` 16, registry gas-price cap set to the recommended
  10 gwei (set tx
  `0xd21bcc864ed601700b62e899c02926e57377e95902a9c76512a2d6892532149e`,
  read back on-chain as 10,000,000,000 wei), GuardedCheckIn allowlisted
  with `checkIn(uint256)` and `ping()`, user and selector budgets of
  0.06 PROS granted to wallets A and B, wallet C deliberately ungranted.
  Max cost of one sponsored call: 300,000 gas × 10 gwei = 0.003 PROS.
- **Status: live.** The organizer initially locked exactly 205 PROS
  in SponsorRegistry (`0x6971878D08a820dCd2ac83a879752788aDE4F6C5`)
  on 12 Dec 2026. That is the initial lock, not the current balance:
  the recorded locked balance after the 19 Dec 2026 campaign is
  204.997226268 PROS. The guard sponsors real transactions: the
  original approved control and five landed named declines, plus a
  34-transaction live campaign on 19 Dec 2026 (28 approved with sender
  delta exactly 0 wei, 6 named declines), and `FeeCapTooHigh` proven
  by preview (the node rejects that broadcast). Receipts are in the
  live section below, in `evidence/live-guard.json`, in
  `evidence/live-declines-step3.json`, and in
  `evidence/live-campaign-2026-12-19.json`.

## Live deployment configuration (honest scope)

All seven layers are enabled in the live deployment since
19 Dec 2026, read back from the deployed guard after the campaign:

| Setting | Live value | Meaning |
|---------|------------|---------|
| Paused | `false` | Guard active; layer 7 breaker available, not tripped |
| Gas cap / fee cap | 300,000 gas / 10 gwei | Layer 2 active; max reservation 0.003 PROS per call |
| Allowlist | GuardedCheckIn with `checkIn(uint256)` and `ping()` | Layer 1 active |
| User budgets | A 0.03 PROS, B 0.032 PROS, C 0 | Layer 3 active; after campaign reservations |
| Selector budgets | `checkIn(uint256)` and `ping()` granted to A and B | Layer 4 active for both selectors |
| Epoch quotas (layer 5) | user 12, selector 8, epoch 3 | **Enabled live**, declines landed 19 Dec 2026 |
| Bucketed global budget (layer 6) | 16 buckets, bucket budget 0.03 PROS per epoch | **Enabled live**, decline landed 19 Dec 2026 |
| Owner / operator | Same address | Role separation exists in code but is **not** separated in this deployment |
| Vault | Initially locked 205 PROS on 12 Dec 2026; recorded locked balance 204.997226268 PROS after the 19 Dec campaign | 205 is the initial lock, not the current balance |

## Boundary 1 — on-chain, approved then reverted (reservation kept)

Against ChallengeSponsor (`0xfa219F1493D5ee63cEbC266327E40F0A299D431B`),
wallet A called `ReferenceApp.run(0)`. The sponsor approved, the target
reverted, and the quota reservation was still spent:

- Tx `0x261a48a1639c6bb841b01fb37f4b7d6259178219c0946057642131a17a88f920`
  — type `0x53`, status `0x0`, block 34,261,453, gasUsed 34,233,
  QuotaReserved log kept in the reverted receipt.
- A's budget fell by exactly the reservation: 0.02 → 0.0185 PROS
  (−0.0015 PROS). Sender balance delta: 0. Fee 0.000034233 PROS borne
  by the payer via SponsorRegistry.
- Explorer: https://atlantic.pharosscan.xyz/tx/0x261a48a1639c6bb841b01fb37f4b7d6259178219c0946057642131a17a88f920

A second on-chain decline boundary sits beside it — identity spoofing:
wallet C encoded wallet A in `payerData` to spend A's sponsorship.
Declined by `willPay`, no reservation, C paid its own fee:

- Tx `0xb6aefff3f2158bfd2048a836c3a538a6206020f0dbd2007c1c945a764e621477`
  — type `0x53`, status `0x0`, block 34,261,404, gasUsed 29,120, no
  QuotaReserved log; C's balance fell by exactly its own fee
  0.00002912 PROS. A's budget was unchanged by the attack.
- Value tampering was likewise declined: tx
  `0x43520eaec1bed747b64312e8145948e75fc705e0ad59d88325a076ec3a8988d0`
  (status `0x0`, no reservation, A paid its own fee).

## Boundary 2 — reproducible policy decision (per-selector budget)

SponsorGuard's per-(sender, selector) budget declines independently of
the per-user budget. Reproduce locally:

```bash
forge test --match-test test_selector_budget_boundary_is_distinct_from_user_budget
```

Two approvals fit the selector budget; the third declines with the named
reason `SelectorBudgetInsufficient` while the user budget still has
room. The same decision is previewable on-chain through the read-only
`checkPayment` view on the deployed guard, which returns the named
`Decision` reason before anything is signed. The full suite (160 tests: unit, fuzz, invariant, adversarial)
also covers the per-user budget boundary (16 approvals, 17th declines),
gas/fee cap edges (at cap approves, one unit over declines), epoch
quotas and reset, the bucketed global budget across two users, grant
non-restoration, idempotent top-ups, revoke, the circuit breaker, and
the vault fund → cap → exit → claim cycle.

## Live through SponsorGuard itself — 12 Dec 2026

Vault lock verified on-chain before any test: `lockedBalanceOf`
exactly 205 PROS (the initial lock) at the 10 gwei cap, guard still
paused. Unpause by
owner: tx
`0x5d35806e88403f44cea43246a9683da1383cff36f90b3b37cb0667964d9a90c0`,
block 34,504,079, status `0x1`. Then three sponsored type `0x53`
transactions with SponsorGuard as payer, each previewed first through
the read-only `checkPayment` view (named `Decision` shown) and every
receipt re-read from the RPC:

1. **B control — Approved.** `checkIn(uint256)` on GuardedCheckIn.
   Tx `0x4748acd38d9d758e202e10af7bf9410dbaa67dfe6aa38a01708e9e9a5fbb813f`,
   status `0x1`, block 34,504,102, gasUsed 150,872, payer
   SponsorGuard. Sender balance delta: exactly 0 wei. B budget
   0.06 → 0.058 PROS (reserve 200,000 gas × 10 gwei = 0.002 PROS).
   Vault paid the actual fee: locked balance fell by exactly
   150,872 × 1 gwei.
   Explorer: https://atlantic.pharosscan.xyz/tx/0x4748acd38d9d758e202e10af7bf9410dbaa67dfe6aa38a01708e9e9a5fbb813f
2. **C decline — UserBudgetInsufficient.** Same call, C holds no grant.
   Tx `0xc6fc359e2290e7b3367bf930a3546e12317985102672764fca498ea49b58101c`,
   status `0x0`, block 34,504,141, gasUsed 41,914, no logs, no
   reservation. C paid its own fee (balance delta exactly
   −41,914 × 1 gwei); the sponsor paid nothing and the vault did not
   move.
   Explorer: https://atlantic.pharosscan.xyz/tx/0xc6fc359e2290e7b3367bf930a3546e12317985102672764fca498ea49b58101c
3. **A decline — SelectorNotAllowed.** Non-allowlisted selector
   `0xdeadbeef` on GuardedCheckIn.
   Tx `0xd356016ec2837bf241e708f1a2db3a92d0daec8d940362311b8cdfac39e6b90a`,
   status `0x0`, block 34,504,489, gasUsed 30,411. Declined by name
   before any budget check; A paid its own fee; A budget and vault
   unchanged to the wei.
   Explorer: https://atlantic.pharosscan.xyz/tx/0xd356016ec2837bf241e708f1a2db3a92d0daec8d940362311b8cdfac39e6b90a

Post-run state read back: guard active (not paused), locked balance
204.999849128 PROS, user budgets A 0.06 / B 0.058 / C 0 PROS. Full
machine-readable record: `evidence/live-guard.json`.

Additional live decline receipts (14 Dec 2026), each previewed through
`checkPayment` first with the named decision matched, receipts re-read
from the RPC, sender wallet A:

4. **A decline — GasLimitTooHigh.** gasLimit 300,001, one unit above
   the 300,000 policy cap. Tx
   `0x1fb44fbe75d67d9d2e47fbd3b6ae4bf86f52ac5b5c195c9dc7326de63c5cad10`,
   status `0x0`, block 34,575,009, gasUsed 32,745, no logs. A paid its
   own fee; sponsor paid nothing; vault and budgets unchanged.
5. **A decline — NonZeroValue.** Value of exactly 1 wei. Tx
   `0xe75c838069cf6735e246a1216265ebdfbf2b04d00870dfd19b3965597ca6d35f`,
   status `0x0`, block 34,575,076, gasUsed 27,284. Sender delta equals
   its own fee only; the 1 wei was not transferred.
6. **A decline — TargetNotAllowed.** Target outside the allowlist. Tx
   `0xb95f38dc660b10870f007231f2a9679b2aca409854a688071128745ab86db55b`,
   status `0x0`, block 34,575,091, gasUsed 27,255. Declined by name
   before any other check; vault and budgets unchanged.
7. **FeeCapTooHigh — proven by preview, receipt cannot exist here.**
   `checkPayment` at maxFeePerGas 11 gwei returns the named
   `FeeCapTooHigh` decision, but broadcasting is rejected by the node
   itself (`TX_SPONSOR_GASPRICE_TOO_HIGH`) because the registry
   gas-price cap for SponsorGuard is 10 gwei, the same value as the
   guard policy cap. The node enforces the cap before `willPay` runs,
   so no on-chain receipt for this decision can exist under this
   configuration. No fee was paid and no nonce was consumed.

Post-run state read back: locked balance unchanged at
204.999849128 PROS, user budgets A 0.06 / B 0.058 / C 0 PROS, total
sender fees for the three landed declines 0.000087284 PROS. Full
machine-readable record: `evidence/live-declines-step3.json`.

## Control — successful sponsored transaction from B

- Tx `0x1116cd05c24aa170aa3d5a3962cfe83492b349ae647432fff9cf37a4cb13e4ea`
  — type `0x53`, status `0x1`, block 34,261,427, gasUsed 34,266,
  QuotaReserved log present, payer ChallengeSponsor via SponsorRegistry.
- Sender (wallet B) balance delta: exactly 0 wei. B's budget reserved
  0.00053477 PROS (0.01 → 0.00946523 PROS).
- Explorer: https://atlantic.pharosscan.xyz/tx/0x1116cd05c24aa170aa3d5a3962cfe83492b349ae647432fff9cf37a4cb13e4ea

Supporting Step 1 warmup evidence (FaucetSponsor): sponsored tx
`0x9c1e75cb2a2ba91aa2e5b962d927b727d14833950813c07811a3848a4eedbfd8`,
sender delta exactly 0 wei, sponsor locked balance fell by exactly the
60,527 gas × 1 gwei fee. The type `0x53` envelope encoding was derived
and cryptographically verified by this team before the starter kit was
available; the kit's encoder agrees with it.

## Evidence files

`evidence/` in this repository. The first four files are the starter
kit proof-pack output for the kata exercises (status
`PROOF_PACK_READY`, secret scan passed, 5 confirmed transactions).
The last two are this team's own live-run records, re-read
independently from the RPC; they are not proof-pack output:

- `evidence/boundary-summary.json`
- `evidence/challenge-01-isolation.json`
- `evidence/challenge-02-ledger-forensics.json`
- `evidence/b-control.json`
- `evidence/live-guard.json` (live SponsorGuard run, 12 Dec 2026:
  B control approved, C and A named declines)
- `evidence/live-declines-step3.json` (14 Dec 2026: GasLimitTooHigh,
  NonZeroValue, and TargetNotAllowed receipts, plus the
  FeeCapTooHigh preview the node would not let land)

Fee attribution is per transaction (receipt type `0x53`,
`gasUsed × effectiveGasPrice`, sender balance delta, decoded payer
logs), never from shared vault balance movement.

## Reproduction

Commands that run in this repository:

```bash
forge test                                   # 160 policy tests
npm test                                     # forge tests + client tests
forge build
node examples/second-app/checkin-bot.mjs     # read-only client preview
                                             # against the deployed guard
OPERATOR_ADDRESS=<operator address> node scripts/deploy_dry_run.mjs
                                             # read-only deployment dry run
```

The Step 1 and Step 2 kata exercises (warmup, isolation, ledger
forensics) were run with the organizer's starter kit, which is not
vendored in this repository, so its commands do not run from here.
The kit and its reproduction instructions are linked from the
official guide: https://gist.github.com/code-tsao/92d422995552b995c03150009f3c9249
The kata receipts themselves are recorded in the `evidence/` files
listed above and can be re-read on Pharosscan from the hashes in
this document.

## Safety

No private keys are in this repository or in the evidence files. The
tree was scanned for every wallet key used in this challenge before
publishing, with zero hits. Testnet only; no other participant's
wallet or sponsor was targeted.

## Live campaign — 19 Dec 2026 (layers 5 and 6 enabled and proven)

Owner configuration transactions enabled the epoch quotas and the
bucketed global budget live, then wallets A, B, and C ran a
34-transaction sponsored campaign through SponsorGuard. Every
transaction was previewed with `checkPayment` first and the receipt
matched the preview. Full machine-readable record with every hash,
block, gas used, sender delta, and state snapshot:
`evidence/live-campaign-2026-12-19.json`.

- Configuration: epoch advanced to a clean epoch, quotas set to
  user 12 and selector 8 per epoch, bucket budget set to 0.03 PROS
  per bucket per epoch across 16 buckets, `ping()` selector budgets
  topped up for A and B.
- Quota epoch: A and B each landed 8 approved `checkIn` calls, a
  `SelectorTxQuotaExceeded` decline, 4 approved `ping` calls, and a
  `UserTxQuotaExceeded` decline. C landed a `UserBudgetInsufficient`
  decline. That is 24 approvals and 5 declines in one epoch.
- Bucket epoch: with the bucket budget temporarily set to 0.004 PROS,
  A landed 2 approvals filling its bucket, then a
  `GlobalBudgetExceeded` decline.
- Reset: the epoch was advanced, the bucket budget restored to
  0.03 PROS, and A and B each approved again, proving the O(1) epoch
  reset live.
- Totals: 34 sponsored transactions, 28 approved with sender delta
  exactly 0 wei, 6 named declines where the sender paid only its own
  fee (0.000282467 PROS in total). The vault paid 0.00262286 PROS of
  sponsored fees during the campaign.
- Final live state read back: epoch 3, quotas user 12 and selector 8,
  bucket budget 0.03 PROS, bucketCount 16, paused false, user budgets
  A 0.03, B 0.032, C 0 PROS, locked balance 204.997226268 PROS.
- Key decline receipts: A selector quota
  `0x2df8bf228c22560a951cf5323a155f50ffc06d1fcdba9184e1f179f1a4e2842d`,
  A user quota
  `0x96485bfe05fab4d61a512a2b012ce7e0c608bcd015bd11dd22c172d6211be29e`,
  B selector quota
  `0x1f71c34cb02bb520741942802ff4374b70ea05652a8b3e8e33f875f0e2c9cbea`,
  B user quota
  `0x809ae7513ca7ddbef38effcd8df2ea9db11d740c1a0b53a791a8ee0e7b948f9a`,
  global bucket
  `0xcac8ec9f4bac3aa1a13a96b7b0abf17d6f5865b9efc0933973e5959b393fdce3`,
  approve after reset
  `0xece65c0f29532b94c3895cb326a1408c34ea43d1fb8bfbc78f30970938c1794c`.
