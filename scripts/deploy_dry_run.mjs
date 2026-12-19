#!/usr/bin/env node
/**
 * SponsorGuard — Atlantic deployment dry run.
 *
 * Read-only by construction: this script never signs and never broadcasts.
 * It verifies the Atlantic RPC, checks the SponsorRegistry is live, and
 * estimates the gas and cost of deploying SponsorGuard with the planned
 * constructor arguments, using the bytecode produced by `forge build`.
 *
 * Usage:
 *   forge build
 *   OPERATOR_ADDRESS=0xYourOperator node scripts/deploy_dry_run.mjs
 *
 * Optional environment:
 *   PHAROS_RPC_URL     default https://atlantic.dplabs-internal.com
 *   REGISTRY_ADDRESS   default the Atlantic SponsorRegistry
 *   GAS_CAP            default 300000
 *   FEE_CAP_GWEI       default 10 (executed live configuration)
 *   BUCKET_COUNT       default 16
 */
import { readFileSync, existsSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";

const RPC = process.env.PHAROS_RPC_URL || "https://atlantic.dplabs-internal.com";
const REGISTRY = process.env.REGISTRY_ADDRESS || "0x6971878d08a820dCd2ac83a879752788aDE4F6C5";
const OPERATOR = process.env.OPERATOR_ADDRESS || "0x0000000000000000000000000000000000000001";
const GAS_CAP = BigInt(process.env.GAS_CAP || "300000");
const FEE_CAP_WEI = BigInt(process.env.FEE_CAP_GWEI || "10") * 1_000_000_000n;
const BUCKETS = BigInt(process.env.BUCKET_COUNT || "16");
const EXPECTED_CHAIN_ID = 688689;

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

const word = (v) => v.toString(16).padStart(64, "0");
const addrWord = (a) => a.toLowerCase().replace(/^0x/, "").padStart(64, "0");

async function main() {
  const here = dirname(fileURLToPath(import.meta.url));
  const artifactPath = join(here, "..", "out", "SponsorGuard.sol", "SponsorGuard.json");
  if (!existsSync(artifactPath)) {
    console.error("Missing build artifact. Run `forge build` first.");
    process.exit(1);
  }
  const artifact = JSON.parse(readFileSync(artifactPath, "utf8"));
  const bytecode = artifact.bytecode.object;

  const chainId = Number(await rpc("eth_chainId", []));
  console.log(`RPC:              ${RPC}`);
  console.log(`Chain ID:         ${chainId} (expected ${EXPECTED_CHAIN_ID})`);
  if (chainId !== EXPECTED_CHAIN_ID) {
    console.error("Wrong chain. Refusing to continue.");
    process.exit(1);
  }
  const block = Number(await rpc("eth_blockNumber", []));
  console.log(`Latest block:     ${block}`);

  const registryCode = await rpc("eth_getCode", [REGISTRY, "latest"]);
  console.log(`Registry:         ${REGISTRY} (code ${registryCode.length / 2 - 1} bytes)`);
  if (registryCode === "0x") {
    console.error("Registry has no code at this address on this chain.");
    process.exit(1);
  }

  const args = addrWord(REGISTRY) + addrWord(OPERATOR) + word(GAS_CAP) + word(FEE_CAP_WEI) + word(BUCKETS);
  const data = bytecode + args;
  const from = "0x0000000000000000000000000000000000000001";
  const gas = await rpc("eth_estimateGas", [{ from, data }]);
  const gasPrice = await rpc("eth_gasPrice", []);
  const costWei = BigInt(gas) * BigInt(gasPrice);
  console.log(`Operator (arg):   ${OPERATOR}${process.env.OPERATOR_ADDRESS ? "" : "  <-- PLACEHOLDER, set OPERATOR_ADDRESS"}`);
  console.log(`Constructor:      gasCap=${GAS_CAP} feeCap=${FEE_CAP_WEI} wei buckets=${BUCKETS}`);
  console.log(`Deploy gas est.:  ${BigInt(gas)} gas at ${BigInt(gasPrice)} wei = ${costWei} wei`);
  console.log("Broadcast:        NONE (dry run). Deployment procedure: scripts/RUNBOOK.md.");
}

main().catch((err) => {
  console.error(`Dry run failed: ${err.message}`);
  process.exit(1);
});
