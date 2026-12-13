# sponsorguard-client

Zero-dependency JavaScript client for SponsorGuard on Pharos Atlantic
(chain 688689). Preview a sponsorship decision read-only, decode the named
decline reason, and build the type 0x53 envelope a wallet signs. No keys are
handled here; signing stays with the caller's wallet.

```js
import { previewDecision, buildSponsoredTx } from "sponsorguard-client";

const ctx = {
  sender: "0xYourUser", nonce: 0, gasLimit: 60000,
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

Package-ready for npm (`package.json` complete); not yet published, so use it
from this repository path until publication.
