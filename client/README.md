# sponsorguard-client

Zero-dependency JavaScript client for SponsorGuard on Pharos Atlantic
(chain 688689). Preview a sponsorship decision read-only, decode the named
decline reason, and build the type 0x53 envelope a wallet signs. No keys are
handled here; signing stays with the caller's wallet.

Runnable from the repository root: save as `preview.mjs` in the repo
root and run `node preview.mjs`. The sender below is wallet B, the
funded control wallet from the live run, so the preview returns
`Approved`; replace it with your own user address in a real app.

```js
import { previewDecision, buildSponsoredTx } from "./client/sponsorguard-client.mjs";

const ctx = {
  sender: "0x7f4cAAc131af05a3936C924742765622A45D8929", // wallet B (control)
  nonce: 0, gasLimit: 60000,
  maxFeePerGas: 10_000_000_000n,            // 10 gwei, the guard fee cap
  to: "0xd8352b9ee0622bd13e1bee8c2e137a02d1f09fdd",
  data: "0xe95a644f" + "0".repeat(63) + "1", // checkIn(1)
};

const decision = await previewDecision("https://atlantic.dplabs-internal.com", ctx);
if (!decision.approved) throw new Error(`SponsorGuard declines: ${decision.decision}`);

const tx = buildSponsoredTx({ nonce: 0, maxFeePerGas: 10_000_000_000n,
  gasLimit: 60000, to: ctx.to, data: ctx.data });
// Sign tx.signingPayload with the user wallet, then broadcast
// tx.serialize({ yParity, r, s }) with eth_sendRawTransaction.
```

The `checkPayment` encoder is byte-identical to `cast calldata` output
(pinned as a test vector) and the live preview was verified against the
deployed guard: wallet B returns `Approved`, wallet C returns
`UserBudgetInsufficient`. Run tests with `npm test` inside this folder.

Package-ready for npm (`package.json` complete); not yet published, so
import it by repository path as above until publication. A ready-made
runnable preview of three senders is
`node examples/second-app/checkin-bot.mjs` from the repo root.
