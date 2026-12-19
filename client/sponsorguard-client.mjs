// SponsorGuard client: zero-dependency helpers for Pharos Atlantic sponsored
// transactions (type 0x53). Preview a policy decision read-only, decode the
// named decline reason, and build the exact 0x53 envelope a wallet signs.
// No keys are handled here: signing stays with the caller's wallet.

export const ATLANTIC_CHAIN_ID = 688689n;
export const SPONSORGUARD = "0x42648e81cbf39dff7552a6a1e5c91212c13cd934";
export const CHECK_PAYMENT_SELECTOR = "0xba6e0dc6"; // checkPayment(PaymentContext)

export const DECISIONS = [
  "Approved","Paused","WrongChain","SenderMismatch","NotSingleCall",
  "TargetNotAllowed","NonZeroValue","SelectorNotAllowed","GasLimitTooHigh",
  "FeeCapTooHigh","UserTxQuotaExceeded","SelectorTxQuotaExceeded",
  "UserBudgetInsufficient","SelectorBudgetInsufficient","GlobalBudgetExceeded",
];
export const decodeDecision = (i) => DECISIONS[Number(i)] ?? `Unknown(${i})`;

const word = (v) => BigInt(v).toString(16).padStart(64, "0");
const addrWord = (a) => a.toLowerCase().replace(/^0x/, "").padStart(64, "0");
const bytesTail = (hex) => {
  const h = hex.replace(/^0x/, "");
  const padded = h.padEnd(Math.ceil(h.length / 64) * 64 || 64, "0");
  return word(h.length / 2) + padded;
};

/** ABI-encode a PaymentContext for checkPayment. ctx: {sender, nonce,
 *  gasLimit, maxFeePerGas, priorityFee?, to, value?, data, payerData?} */
export function encodeCheckPayment(ctx) {
  const data = ctx.data ?? "0x";
  const payerData = ctx.payerData ?? "0x";
  // tuple head: 8 words, calls and payerData are offsets
  const callTail = addrWord(ctx.to) + word(ctx.value ?? 0n) + word(96) + bytesTail(data);
  const callsTail = word(1) + word(32) + callTail;
  const head = [
    word(ctx.chainId ?? ATLANTIC_CHAIN_ID), addrWord(ctx.sender),
    word(ctx.nonce ?? 0), word(ctx.gasLimit), word(ctx.maxFeePerGas),
    word(ctx.priorityFee ?? ctx.maxFeePerGas),
    word(256), word(256 + callsTail.length / 2),
  ].join("");
  return CHECK_PAYMENT_SELECTOR + word(32) + head + callsTail + bytesTail(payerData);
}

export function decodeCheckPaymentResult(hex) {
  if (typeof hex !== "string") throw new Error("checkPayment result is not a hex string");
  const h = hex.replace(/^0x/, "");
  if (h.length < 192 || !/^[0-9a-fA-F]+$/.test(h)) {
    throw new Error(`malformed checkPayment result: ${h.length} hex chars, expected at least 192`);
  }
  const decision = BigInt("0x" + h.slice(0, 64));
  return {
    decision: decodeDecision(decision),
    approved: decision === 0n,
    reserveWei: BigInt("0x" + h.slice(64, 128)),
    userBudgetRemainingWei: BigInt("0x" + h.slice(128, 192)),
  };
}

/** Read-only preview against the deployed guard. fetchImpl injectable for tests. */
export async function previewDecision(rpcUrl, ctx, { guard = SPONSORGUARD, fetchImpl = fetch } = {}) {
  const res = await fetchImpl(rpcUrl, {
    method: "POST", headers: { "content-type": "application/json" },
    body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "eth_call",
      params: [{ to: guard, data: encodeCheckPayment(ctx) }, "latest"] }),
  });
  if (!res.ok) throw new Error(`RPC HTTP ${res.status}${res.statusText ? " " + res.statusText : ""}`);
  let json;
  try {
    json = await res.json();
  } catch {
    throw new Error("RPC returned a non-JSON response");
  }
  if (json.error) throw new Error(`eth_call failed: ${JSON.stringify(json.error)}`);
  if (typeof json.result !== "string") throw new Error("RPC response has no eth_call result");
  return decodeCheckPaymentResult(json.result);
}

// --- Type 0x53 envelope: 0x53 || RLP([chainId, nonce, maxPriorityFeePerGas,
// maxFeePerGas, gasLimit, to, value, data, accessList, payer, payerData,
// yParity, r, s]) — encoding proven against Atlantic, 9 Dec 2026.
const rlpBytes = (hex) => {
  const h = hex.replace(/^0x/, "");
  const len = h.length / 2;
  if (len === 1 && parseInt(h, 16) < 0x80) return h;
  if (len <= 55) return (0x80 + len).toString(16).padStart(2, "0") + h;
  const lenHex = len.toString(16).padStart(len.toString(16).length % 2 ? 3 : 2, "0");
  return (0xb7 + lenHex.length / 2).toString(16) + lenHex + h;
};
const rlpInt = (v) => {
  let h = BigInt(v).toString(16);
  if (h === "0") return rlpBytes("");
  if (h.length % 2) h = "0" + h;
  return rlpBytes(h);
};
const rlpList = (items) => {
  const payload = items.join("");
  const len = payload.length / 2;
  if (len <= 55) return (0xc0 + len).toString(16).padStart(2, "0") + payload;
  let lenHex = len.toString(16); if (lenHex.length % 2) lenHex = "0" + lenHex;
  return (0xf7 + lenHex.length / 2).toString(16) + lenHex + payload;
};

/** Unsigned 0x53 payload fields, ready for a wallet to sign (EIP-155 style
 *  preimage is the RLP list without signature fields). */
export function buildSponsoredTx(tx) {
  const fields = [
    rlpInt(tx.chainId ?? ATLANTIC_CHAIN_ID), rlpInt(tx.nonce),
    rlpInt(tx.maxPriorityFeePerGas ?? tx.maxFeePerGas), rlpInt(tx.maxFeePerGas),
    rlpInt(tx.gasLimit), rlpBytes(tx.to), rlpInt(tx.value ?? 0n),
    rlpBytes(tx.data ?? "0x"), rlpList([]),
    rlpBytes(tx.payer ?? SPONSORGUARD), rlpBytes(tx.payerData ?? "0x"),
  ];
  return { signingPayload: "0x53" + rlpList(fields),
    serialize: ({ yParity, r, s }) =>
      "0x53" + rlpList([...fields, rlpInt(yParity), rlpInt(r), rlpInt(s)]) };
}
