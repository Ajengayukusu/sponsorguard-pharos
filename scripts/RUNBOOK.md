# SponsorGuard deployment runbook — Pharos Atlantic

**Status: prepared, not executed.** Deployment happens only after the
organizer's Track 1 funding decision (due Thu 17 Dec 2026). The funding
request (400 PROS, 20 gwei cap) was sent 9 Dec 2026. Until the decision
lands, everything in this runbook runs in dry-run mode only.

## Gate

Do not broadcast anything until all three are true:

1. The organizer has approved the Track 1 funding request by email.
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
| 2 | Deploy SponsorGuard(registry, operator, 300000, 20 gwei, 16 buckets) | `forge create … --broadcast` (plan step 2) |
| 3 | `allowTarget(GuardedCheckIn, true)` | `cast send` with plan calldata |
| 4 | `allowSelector(GuardedCheckIn, checkIn(uint256), true)` | `cast send` |
| 5 | `allowSelector(GuardedCheckIn, ping(), true)` | `cast send` |
| 6 | `grantInitialUserBudget([A, B], 0.06 PROS)` | `cast send` |
| 7 | `grantInitialSelectorBudget(A/B, checkIn, 0.06 PROS)` | `cast send` ×2 |
| 8 | `setVaultMaxGasPrice(20 gwei)` | `cast send` — before locking; the cap sets the water level |
| 9 | `fundAndLock()` with the approved amount (default 400 PROS) | `cast send --value` |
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

Expected: locked balance equals the locked amount, gas-price cap
20 gwei, no pending exit, `paused` false. Then:

- Verify both contracts' source on https://atlantic.pharosscan.xyz.
- Run one sponsored check-in from wallet B through the guard and one
  decline probe (wallet C), and add both hashes to the README evidence
  table and to `SUBMISSION_PROOF.md`.
- Update the dashboard: it currently shows the honest pre-deployment
  state; point its SponsorGuard panel at the deployed address.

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
