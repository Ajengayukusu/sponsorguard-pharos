// Sponsored check-in bot: a second, independent app consuming SponsorGuard
// through the client library. Read-only; broadcasts nothing.
import { previewDecision } from "../../client/sponsorguard-client.mjs";

const RPC = "https://atlantic.dplabs-internal.com";
const TARGET = "0xd8352b9ee0622bd13e1bee8c2e137a02d1f09fdd"; // GuardedCheckIn
const senders = [
  ["Wallet A", "0x7a93b182704CdB9475EBA6829f36026576a5b155"],
  ["Wallet B (control)", "0x7f4cAAc131af05a3936C924742765622A45D8929"],
  ["Wallet C (no grant)", "0x6F64120A5CFB3845853A0911810c3E5Fb91eC27c"],
];
let failures = 0;
for (const [label, sender] of senders) {
  try {
    const r = await previewDecision(RPC, { sender, nonce: 0, gasLimit: 60000,
      maxFeePerGas: 10_000_000_000n, to: TARGET,
      data: "0xe95a644f" + "0".repeat(63) + "1" });
    console.log(`${label}: ${r.decision} reserve=${r.reserveWei} wei remaining=${r.userBudgetRemainingWei} wei`);
  } catch (err) {
    failures++;
    console.error(`${label}: preview failed (${err.message}). Nothing was signed or spent.`);
  }
}
if (failures > 0) process.exitCode = 1;
