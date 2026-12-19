import { test } from "node:test";
import assert from "node:assert/strict";
import { encodeCheckPayment, decodeDecision, decodeCheckPaymentResult,
  buildSponsoredTx, previewDecision } from "../sponsorguard-client.mjs";

const ctx = { sender: "0x7f4cAAc131af05a3936C924742765622A45D8929", nonce: 0,
  gasLimit: 60000, maxFeePerGas: 10000000000n,
  to: "0xd8352b9ee0622bd13e1bee8c2e137a02d1f09fdd",
  data: "0xe95a644f" + "0".repeat(63) + "1" };

// Vector produced by `cast calldata` for the same context, 14 Dec 2026.
const CAST_VECTOR = "0xba6e0dc6000000000000000000000000000000000000000000000000000000000000002000000000000000000000000000000000000000000000000000000000000a82310000000000000000000000007f4caac131af05a3936c924742765622a45d89290000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000ea6000000000000000000000000000000000000000000000000000000002540be40000000000000000000000000000000000000000000000000000000002540be4000000000000000000000000000000000000000000000000000000000000000100000000000000000000000000000000000000000000000000000000000000020000000000000000000000000000000000000000000000000000000000000000010000000000000000000000000000000000000000000000000000000000000020000000000000000000000000d8352b9ee0622bd13e1bee8c2e137a02d1f09fdd000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000600000000000000000000000000000000000000000000000000000000000000024e95a644f00000000000000000000000000000000000000000000000000000000000000010000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000";

test("encodeCheckPayment is byte-identical to cast calldata", () => {
  assert.equal(encodeCheckPayment(ctx), CAST_VECTOR);
});
test("decision decoder names every decline", () => {
  assert.equal(decodeDecision(0), "Approved");
  assert.equal(decodeDecision(7), "SelectorNotAllowed");
  assert.equal(decodeDecision(12), "UserBudgetInsufficient");
  assert.equal(decodeDecision(14), "GlobalBudgetExceeded");
});
test("result decoder reads reserve and remaining budget", () => {
  const word = (v) => v.toString(16).padStart(64, "0");
  const r = decodeCheckPaymentResult("0x" + word(0) + word(600000000000000) + word(57400000000000000));
  assert.equal(r.approved, true);
  assert.equal(r.reserveWei, 600000000000000n);
});
test("0x53 envelope starts with type byte and RLP list", () => {
  const tx = buildSponsoredTx({ nonce: 1, maxFeePerGas: 1000000000n, gasLimit: 60000,
    to: ctx.to, data: ctx.data });
  assert.ok(tx.signingPayload.startsWith("0x53f8") || tx.signingPayload.startsWith("0x53f7"));
  const signed = tx.serialize({ yParity: 0, r: 1n, s: 2n });
  assert.ok(signed.length > tx.signingPayload.length);
});
test("previewDecision posts eth_call and decodes", async () => {
  const word = (v) => v.toString(16).padStart(64, "0");
  const fetchImpl = async (url, opts) => {
    const body = JSON.parse(opts.body);
    assert.equal(body.method, "eth_call");
    return { ok: true, status: 200, json: async () => ({ result: "0x" + word(12) + word(600000000000000) + word(0) }) };
  };
  const r = await previewDecision("https://example.invalid", ctx, { fetchImpl });
  assert.equal(r.decision, "UserBudgetInsufficient");
  assert.equal(r.approved, false);
});

test("previewDecision throws on HTTP error instead of decoding garbage", async () => {
  const fetchImpl = async () => ({ ok: false, status: 502, statusText: "Bad Gateway",
    json: async () => { throw new Error("not json"); } });
  await assert.rejects(() => previewDecision("https://example.invalid", ctx, { fetchImpl }),
    /RPC HTTP 502/);
});
test("previewDecision throws on RPC error and on missing result", async () => {
  const rpcError = async () => ({ ok: true, status: 200,
    json: async () => ({ error: { code: -32000, message: "boom" } }) });
  await assert.rejects(() => previewDecision("https://example.invalid", ctx, { fetchImpl: rpcError }),
    /eth_call failed/);
  const noResult = async () => ({ ok: true, status: 200, json: async () => ({}) });
  await assert.rejects(() => previewDecision("https://example.invalid", ctx, { fetchImpl: noResult }),
    /no eth_call result/);
});
test("result decoder rejects malformed hex", () => {
  assert.throws(() => decodeCheckPaymentResult("0x1234"), /malformed/);
  assert.throws(() => decodeCheckPaymentResult(undefined), /not a hex string/);
});
