#!/usr/bin/env node
/**
 * SponsorGuard — deployment runbook executor.
 *
 * Runs the full post-funding deployment sequence against Pharos Atlantic:
 *   1. Deploy GuardedCheckIn (demo target)
 *   2. Deploy SponsorGuard (starts paused)
 *   3. Allowlist the target and its selectors
 *   4. Grant initial user + selector budgets
 *   5. Set the registry gas-price cap through the guard
 *   6. Lock the funded balance (fundAndLock)
 *   7. Unpause — always last
 *   8. Read back the deployed state and print the verification summary
 *
 * DEFAULT MODE IS A DRY RUN: read-only RPC calls plus a printed plan with
 * exact calldata. Nothing is signed, nothing is broadcast.
 *
 * This script never signs or broadcasts in this revision. Its jobs are
 * the preflight reads, the gas estimates, and the exact ordered plan
 * (commands + calldata). Execution after the funding decision follows
 * the printed plan step by step with forge/cast — see scripts/RUNBOOK.md.
 * Setting BROADCAST=1 without FUNDING_APPROVED=1 is refused outright, so
 * the plan cannot be mistaken for a live run before the organizer's
 * Track 1 funding decision has landed.
 *
 * Optional environment:
 *   PHAROS_RPC_URL        default https://atlantic.dplabs-internal.com
 *   OPERATOR_ADDRESS      default: the deployer address
 *   DEPLOYER_ADDRESS      dry-run balance/nonce read (no key needed)
 *   LOCK_AMOUNT_PROS      default 400 (the approved Track 1 funding amount)
 *   GRANT_USER_PROS       default 0.06  (10 max-cost calls per user)
 *   GRANT_SELECTOR_PROS   default 0.06
 *   GAS_CAP               default 300000
 *   FEE_CAP_GWEI          default 20
 *   BUCKET_COUNT          default 16
 *   GRANT_ACCOUNTS        default: the cohort A and B wallets
 */
import { readFileSync, existsSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const RPC = process.env.PHAROS_RPC_URL || "https://atlantic.dplabs-internal.com";
const REGISTRY = "0x6971878d08a820dCd2ac83a879752788aDE4F6C5";
const EXPECTED_CHAIN_ID = 688689;
const BROADCAST = process.env.BROADCAST === "1";
const FUNDING_APPROVED = process.env.FUNDING_APPROVED === "1";

const GAS_CAP = BigInt(process.env.GAS_CAP || "300000");
const FEE_CAP_WEI = BigInt(process.env.FEE_CAP_GWEI || "20") * 1_000_000_000n;
const BUCKETS = BigInt(process.env.BUCKET_COUNT || "16");
const LOCK_WEI = BigInt(Math.round(Number(process.env.LOCK_AMOUNT_PROS || "400") * 1e6)) * 10n ** 12n;
const GRANT_USER_WEI = BigInt(Math.round(Number(process.env.GRANT_USER_PROS || "0.06") * 1e6)) * 10n ** 12n;
const GRANT_SELECTOR_WEI = BigInt(Math.round(Number(process.env.GRANT_SELECTOR_PROS || "0.06") * 1e6)) * 10n ** 12n;
const GRANT_ACCOUNTS = (process.env.GRANT_ACCOUNTS ||
  "0x7a93b182704CdB9475EBA6829f36026576a5b155,0x7f4cAAc131af05a3936C924742765622A45D8929")
  .split(",").map((s) => s.trim()).filter(Boolean);

/* Function selectors (verified with `cast sig`). */
const SEL = {
  allowTarget: "0xbe03d120",          // allowTarget(address,bool)
  allowSelector: "0xd8899c0b",        // allowSelector(address,bytes4,bool)
  grantUser: "0x32ad63b6",            // grantInitialUserBudget(address[],uint256)
  grantSelector: "0xe61c6bbd",        // grantInitialSelectorBudget(address,bytes4,uint256)
  setVaultMaxGasPrice: "0xad62e9c7",  // setVaultMaxGasPrice(uint256)
  fundAndLock: "0xe2d3274b",          // fundAndLock()
  setPaused: "0x16c38b3c",            // setPaused(bool)
  vaultStatus: "0x24a8166e",          // vaultStatus()
  checkIn: "e95a644f",                // GuardedCheckIn.checkIn(uint256)
  ping: "5c36b186",                   // GuardedCheckIn.ping()
};

let rpcId = 0;
async function rpc(method, params) {
  const res = await fetch(RPC, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ jsonrpc: "2.0", id: ++rpcId, method, params }),
  });
  const body = await res.json();
  if (body.error) throw new Error(`${method}: ${JSON.stringify(body.error)}`);
  return body.result;
}
const word = (v) => BigInt(v).toString(16).padStart(64, "0");
const addrWord = (a) => a.toLowerCase().replace(/^0x/, "").padStart(64, "0");
const boolWord = (b) => word(b ? 1n : 0n);
const bytes4Word = (s) => s.padEnd(64, "0");
const pros = (wei) => `${(Number(wei) / 1e18).toFixed(6).replace(/\.?0+$/, "")} PROS`;

function artifact(name, file) {
  const p = join(dirname(fileURLToPath(import.meta.url)), "..", "out", file, `${name}.json`);
  if (!existsSync(p)) throw new Error(`Missing artifact ${p}. Run \`forge build\` first.`);
  return JSON.parse(readFileSync(p, "utf8"));
}

async function main() {
  console.log(`Mode: ${BROADCAST ? "BROADCAST" : "DRY RUN (read-only, nothing will be sent)"}`);
  if (BROADCAST && !FUNDING_APPROVED) {
    console.error("Refusing to broadcast: FUNDING_APPROVED=1 is not set. Deployment waits for the organizer's Track 1 funding decision.");
    process.exit(1);
  }


  /* ---- Preflight (live reads) ---- */
  const chainId = Number(await rpc("eth_chainId", []));
  console.log(`Chain ID: ${chainId} (expected ${EXPECTED_CHAIN_ID})`);
  if (chainId !== EXPECTED_CHAIN_ID) { console.error("Wrong chain. Refusing to continue."); process.exit(1); }
  const block = Number(await rpc("eth_blockNumber", []));
  console.log(`Latest block: ${block}`);
  const regCode = await rpc("eth_getCode", [REGISTRY, "latest"]);
  if (regCode === "0x") { console.error("Registry has no code. Refusing to continue."); process.exit(1); }
  console.log(`Registry: ${REGISTRY} (live, ${regCode.length / 2 - 1} bytes)`);

  const deployer = process.env.DEPLOYER_ADDRESS || null;
  if (deployer) {
    const bal = BigInt(await rpc("eth_getBalance", [deployer, "latest"]));
    const nonce = Number(await rpc("eth_getTransactionCount", [deployer, "latest"]));
    console.log(`Deployer: ${deployer} — balance ${pros(bal)}, nonce ${nonce}`);
    const needed = LOCK_WEI + 10n ** 17n; // lock + generous gas headroom
    if (bal < needed) console.log(`  WARNING: balance is below lock amount + gas headroom (${pros(needed)}). Funding must land first.`);
  } else {
    console.log("Deployer: not set (DEPLOYER_ADDRESS) — balance check skipped in dry run.");
  }
  const operator = process.env.OPERATOR_ADDRESS || deployer || "0x0000000000000000000000000000000000000001";
  console.log(`Operator: ${operator}${process.env.OPERATOR_ADDRESS || deployer ? "" : "  <-- PLACEHOLDER"}`);

  /* ---- Deployment gas estimates ---- */
  const checkInArt = artifact("GuardedCheckIn", "GuardedCheckIn.sol");
  const guardArt = artifact("SponsorGuard", "SponsorGuard.sol");
  const from = deployer || "0x0000000000000000000000000000000000000001";
  const estCheckIn = BigInt(await rpc("eth_estimateGas", [{ from, data: checkInArt.bytecode.object }]));
  const guardArgs = addrWord(REGISTRY) + addrWord(operator) + word(GAS_CAP) + word(FEE_CAP_WEI) + word(BUCKETS);
  const estGuard = BigInt(await rpc("eth_estimateGas", [{ from, data: guardArt.bytecode.object + guardArgs }]));
  console.log(`Deploy gas estimate — GuardedCheckIn: ${estCheckIn}, SponsorGuard: ${estGuard}`);

  /* ---- The plan ---- */
  const GUARD = process.env.SPONSORGUARD_ADDRESS || "<SponsorGuard: deployed in step 2>";
  const CHECKIN = process.env.CHECKIN_ADDRESS || "<GuardedCheckIn: deployed in step 1>";
  const isAddr = (a) => /^0x[0-9a-fA-F]{40}$/.test(a);
  // Until the contracts exist, the address words of the calldata cannot be
  // encoded; show the selector plus a marker instead of a mangled template.
  const cd = (selector, build) => (isAddr(CHECKIN) ? selector + build() : `${selector} … (address words added once GuardedCheckIn is deployed)`);
  // grantInitialUserBudget(address[],uint256): head = offset(0x40), amount; tail = length + items
  const grantCalldata = SEL.grantUser + word(64n) + word(GRANT_USER_WEI) + word(BigInt(GRANT_ACCOUNTS.length)) + GRANT_ACCOUNTS.map(addrWord).join("");
  const steps = [
    ["Deploy GuardedCheckIn", "forge create contracts/GuardedCheckIn.sol:GuardedCheckIn --broadcast", null],
    ["Deploy SponsorGuard (starts paused)", `forge create contracts/SponsorGuard.sol:SponsorGuard --constructor-args ${REGISTRY} ${operator} ${GAS_CAP} ${FEE_CAP_WEI} ${BUCKETS} --broadcast`, null],
    ["allowTarget(GuardedCheckIn, true)", GUARD, cd(SEL.allowTarget, () => addrWord(CHECKIN) + boolWord(true))],
    ["allowSelector(GuardedCheckIn, checkIn(uint256), true)", GUARD, cd(SEL.allowSelector, () => addrWord(CHECKIN) + bytes4Word(SEL.checkIn) + boolWord(true))],
    ["allowSelector(GuardedCheckIn, ping(), true)", GUARD, cd(SEL.allowSelector, () => addrWord(CHECKIN) + bytes4Word(SEL.ping) + boolWord(true))],
    [`grantInitialUserBudget([${GRANT_ACCOUNTS.length} accounts], ${pros(GRANT_USER_WEI)})`, GUARD, grantCalldata],
    ...GRANT_ACCOUNTS.map((a) => [`grantInitialSelectorBudget(${a.slice(0, 6)}…, checkIn, ${pros(GRANT_SELECTOR_WEI)})`, GUARD,
      SEL.grantSelector + addrWord(a) + bytes4Word(SEL.checkIn) + word(GRANT_SELECTOR_WEI)]),
    [`setVaultMaxGasPrice(${FEE_CAP_WEI} wei = ${FEE_CAP_WEI / 10n ** 9n} gwei)`, GUARD, SEL.setVaultMaxGasPrice + word(FEE_CAP_WEI)],
    [`fundAndLock() with value ${pros(LOCK_WEI)}`, GUARD, SEL.fundAndLock],
    ["setPaused(false) — LAST", GUARD, SEL.setPaused + boolWord(false)],
  ];

  console.log("\nPlan:");
  steps.forEach(([label, a, b], i) => {
    if (b === null || b === undefined) console.log(`  ${i + 1}. ${label}\n     $ ${a}`);
    else console.log(`  ${i + 1}. ${label}\n     -> ${a}\n     data ${b}`);
  });
  console.log(`  ${steps.length + 1}. Read back: vaultStatus(), paused(), registry lockedBalanceOf(SponsorGuard), registry maxGasPriceOf(SponsorGuard)`);

  if (!BROADCAST) {
    console.log("\nDry run complete. No transaction was signed or broadcast.");
    console.log("Funding gate: execution unlocks only with FUNDING_APPROVED=1 after the organizer decision. See scripts/RUNBOOK.md.");
    return;
  }

  /* ---- Post-funding execution is manual, by design ---- */
  console.log("\nFunding gate is open (FUNDING_APPROVED=1). Execute the printed plan with forge/cast per scripts/RUNBOOK.md, recording each tx hash. This script remains read-only.");
}

main().catch((err) => { console.error(`Runbook failed: ${err.message}`); process.exit(1); });
