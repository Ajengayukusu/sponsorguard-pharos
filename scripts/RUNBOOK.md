# SponsorGuard deployment runbook — Pharos Atlantic

**Status: executed 11-12 Dec 2026.** SponsorGuard is deployed at
`0x42648e81cbf39dff7552a6a1e5c91212c13cd934` with GuardedCheckIn at
`0xd8352b9ee0622bd13e1bee8c2e137a02d1f09fdd`. The executed parameters
were a 10 gwei cap and an initial organizer lock of 205 PROS (not the
400 PROS / 20 gwei figures from the original 9 Dec funding request,
which are historical only). After the first sponsored fee the
recorded locked balance is 204.999849128 PROS. Defaults in the
scripts now match the executed live configuration. Live honesty:
epoch quotas are 0/0 and the bucket budget is 0 (layers 5-6 not
enabled live), `ping()` is allowlisted with selector budget 0, and
owner and operator are the same address.

## Gate (for any future redeployment)

Do not broadcast anything until all three are true:

1. The organizer has approved funding for the redeployment.
2. The deployer wallet holds the approved amount plus gas headroom
   (the runbook preflight warns when the balance is short).
3. `FUNDING_APPROVED=1` is set for the runbook script, so the plan is
   printed as a live plan, not a dry run.

## Tools

- Foundry (`forge`, `cast`) 1.9.x
- Node 18+ for the runbook script
- `forge build` must have produced `out/` artifacts

## Dry run (safe, read-only)

```bash
forge build
DEPLOYER_ADDRESS=0xYourDeployer OPERATOR_ADDRESS=0xYourOperator \
  node scripts/deploy_runbook.mjs
```

Prints: chain and registry checks, deployer balance and nonce, deploy
gas estimates for both contracts, and the full ordered plan with exact
calldata for every configuration call. Verified live on Atlantic on
9 Dec 2026.

## Execution order (after the gate opens)

The guard deploys **paused**. Nothing can be sponsored until the last
step, which is deliberate.

| # | Step | How |
|---|------|-----|
| 1 | Deploy GuardedCheckIn | `forge create … --broadcast` (plan step 1) |
| 2 | Deploy SponsorGuard(registry, operator, 300000, 10 gwei, 16 buckets) | `forge create … --broadcast` (plan step 2) |
| 3 | `allowTarget(GuardedCheckIn, true)` | `cast send` with plan calldata |
| 4 | `allowSelector(GuardedCheckIn, checkIn(uint256), true)` | `cast send` |
| 5 | `allowSelector(GuardedCheckIn, ping(), true)` | `cast send` |
| 6 | `grantInitialUserBudget([A, B], 0.06 PROS)` | `cast send` |
| 7 | `grantInitialSelectorBudget(A/B, checkIn, 0.06 PROS)` | `cast send` ×2 (executed config grants no `ping()` selector budget, so `ping()` previews `SelectorBudgetInsufficient`) |
| 8 | `setVaultMaxGasPrice(10 gwei)` | `cast send` — before locking; the cap sets the water level |
| 9 | Vault lock, initial 205 PROS | Executed path: organizer locked via SponsorRegistry `lockFor(guard)`. Self-funded alternative: `fundAndLock()` with value (script default 205 PROS) |
| 10 | `setPaused(false)` | `cast send` — always last |

Record every transaction hash. Amounts and accounts are runbook
environment variables (`LOCK_AMOUNT_PROS`, `GRANT_USER_PROS`,
`GRANT_SELECTOR_PROS`, `GRANT_ACCOUNTS`); defaults are listed in the
script header.

## Verify after deployment (read-only)

```bash
cast call <SponsorGuard> "vaultStatus()(uint256,uint256,uint256,uint256)" --rpc-url https://atlantic.dplabs-internal.com
cast call <SponsorGuard> "paused()(bool)" --rpc-url https://atlantic.dplabs-internal.com
cast call 0x6971878d08a820dCd2ac83a879752788aDE4F6C5 "lockedBalanceOf(address)(uint256)" <SponsorGuard> --rpc-url https://atlantic.dplabs-internal.com
```

Expected at execution: locked balance equals the initial lock
(205 PROS), gas-price cap 10 gwei, no pending exit, `paused` false.
After sponsored fees the locked balance falls by the fees paid
(recorded 204.999849128 PROS after the B control). Then:

- Verify both contracts' source on https://atlantic.pharosscan.xyz.
  (Done for the executed deployment.)
- Run one sponsored check-in from wallet B through the guard and
  decline probes, and add the hashes to the README, the dashboard
  evidence ledger, and `SUBMISSION_PROOF.md`. (Done: one approved
  control, five landed named declines, FeeCapTooHigh by preview.)
- Point the dashboard SponsorGuard panel at the deployed address.
  (Done; it reads the guard and registry live.)

## Exit / refund path

- `requestVaultExit()` on the guard starts a full exit of the locked
  balance; sponsorship stops at the registry level while it is pending.
- After the registry delay (256 blocks, read live), `claimVaultExit()`
  returns the funds to the owner.
- The organizer refund email format is `"Track 1 refund: <team name>"`
  to code@pharos.xyz, per the Step 2 guide.

## Safety

- Private keys live only in the local shell environment. Never in this
  repository, never in a committed file, never in a screenshot.
- The runbook script is read-only by construction in this revision; the
  funding gate exists so a dry run can never be mistaken for a live one.
- Testnet only.
