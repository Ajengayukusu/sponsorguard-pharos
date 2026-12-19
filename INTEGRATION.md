# Integrating SponsorGuard

How another Atlantic application adopts SponsorGuard as its policy
sponsor. SponsorGuard is the Track 1 deliverable of this repository:
an original `ISponsor` implementation whose seven implemented layers
are configured, not coded, per application. Note the reference
deployment at the end of this document does not enable layers 5-6
(quotas 0/0, bucket budget 0); set them above 0 to turn them on.

## 1. Deploy your guard

```bash
forge build
forge create contracts/SponsorGuard.sol:SponsorGuard \
  --rpc-url "$PHAROS_RPC_URL" --private-key "$DEPLOYER_PRIVATE_KEY" --broadcast \
  --constructor-args 0x6971878d08a820dCd2ac83a879752788aDE4F6C5 \
    "$OPERATOR_ADDRESS" 300000 10000000000 16
```

Constructor arguments, in order: SponsorRegistry address, operator
address (can trip the circuit breaker; only the owner resumes),
per-transaction gas cap, fee cap in wei, and global-budget bucket
count. Use at least 16 buckets so parallel execution is never
serialised behind one shared counter. The guard starts paused.

## 2. Configure the policy (owner calls, while paused)

| Step | Call | Effect |
|------|------|--------|
| Allowlist a target | `allowTarget(target, true)` | Layer 1 accepts calls to this contract |
| Allowlist a function | `allowSelector(target, selector, true)` | Layer 1 accepts this selector on that target |
| Grant a user | `grantInitialUserBudget(users[], budgetWei)` | One-time initial per-user budget (layer 3) |
| Grant a selector budget | `grantInitialSelectorBudget(user, selector, budgetWei)` | Per-(user, selector) budget (layer 4) |
| Set epoch quotas | `setQuotas(userTx, selectorTx)` | Per-epoch counts (layer 5) |
| Set bucket budget | `setBucketBudget(weiPerBucket)` | Per-epoch global ceiling per bucket (layer 6) |
| Top up later | `topUpUserBudget(batchId, users[], wei)` | Idempotent by batch id, applies exactly once |
| Revoke | `revokeUser(user)` | Zeroes budget, blocks initial re-grants |

Grants are one-time: re-running a grant batch never restores spent
budget. Only an explicit top-up with a fresh batch id adds credit.

## 3. Fund the vault

Set the registry gas-price cap before locking, then lock:

```text
guard.setVaultMaxGasPrice(capWei)   // owner wrapper
// then either the organizer locks via SponsorRegistry.lockFor(guard),
// or the owner funds it directly: guard.fundAndLock{value: amountWei}()
```

Sizing rule used by the organizer for this entry: at a 10 gwei cap,
the initial lock was 205 PROS; the registry water level scales with
the cap. After the first sponsored fee, the recorded locked balance
is 204.999849128 PROS. Max
cost of one sponsored call is `gasCap * feeCap` (here
300,000 x 10 gwei = 0.003 PROS). Unpause last, after the lock:
`setPaused(false)`.

## 4. Preview before signing (no wallet needed)

`checkPayment(ctx)` is read-only and returns the named `Decision`
plus the reservation that would be charged:

```solidity
(Decision d, uint256 reserve, uint256 budgetLeft) = guard.checkPayment(ctx);
```

Decision values, in contract enum order: `Approved`, `Paused`,
`WrongChain`, `SenderMismatch`, `NotSingleCall`, `TargetNotAllowed`,
`NonZeroValue`, `SelectorNotAllowed`, `GasLimitTooHigh`,
`FeeCapTooHigh`, `UserTxQuotaExceeded`, `SelectorTxQuotaExceeded`,
`UserBudgetInsufficient`, `SelectorBudgetInsufficient`,
`GlobalBudgetExceeded`. A client can show the exact decline reason
before the user signs anything. The live dashboard in `docs/`
demonstrates this against the deployed guard.

## 5. Send sponsored transactions

Users sign native type `0x53` transactions naming the guard as
payer. On approval the guard deducts the upfront reservation
(`gasLimit * maxFeePerGas`) from the user and selector budgets,
increments the epoch counters, charges the sender bucket, and emits
`SponsorshipApproved`. The registry settles the real fee
(`gasUsed * effectiveGasPrice`) against the locked balance. A
declined transaction is still included, pays nothing from the
vault, and the sender pays its own fee.

## 6. Operate

- Advance the epoch with `advanceEpoch()` to reset every quota and
  bucket ceiling in O(1). Epochs are owner-advanced, never
  clock-based, so `willPay` stays deterministic.
- Trip the circuit breaker with `setPaused(true)` (operator or
  owner). Only the owner resumes.
- Monitor with `vaultStatus()`, the public budget mappings, and the
  `SponsorshipApproved` and administrative events. Declines emit no
  event by design (the guard returns `false`); observe them through
  the `checkPayment` preview before signing and through the declined
  transaction receipts afterwards.
- Exit through the owner wrappers: `requestVaultExit()`, wait the
  registry delay, then `claimVaultExit()`.

## Reference deployment

SponsorGuard `0x42648e81cbf39dff7552a6a1e5c91212c13cd934` on Pharos
Atlantic (chain 688689), source-verified, live since 12 Dec 2026.
The organizer initially locked 205 PROS; the recorded current locked
balance is 204.999849128 PROS after the B control fee. Live config
honesty: epoch quotas are 0/0 and the bucket budget is 0, so layers
5-6 are implemented and tested but not enabled live; `ping()` is
allowlisted with selector budget 0, so it previews
`SelectorBudgetInsufficient`; owner and operator are the same
address in this deployment. Demo target GuardedCheckIn
`0xd8352b9ee0622bd13e1bee8c2e137a02d1f09fdd`. Proof:
[`SUBMISSION_PROOF.md`](SUBMISSION_PROOF.md). Tests: `forge test`
(160 passing; SponsorGuard line coverage 97.25%, function coverage
100%).
