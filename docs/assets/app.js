"use strict";
/* SponsorGuard dashboard. Rows marked (live) are reads from the Atlantic
   public RPC; recorded-config rows and the evidence ledger are verified
   records from the repository, not live reads. Nothing is estimated in
   the browser. */

const RPC = "https://atlantic.dplabs-internal.com";
const EXPLORER = "https://atlantic.pharosscan.xyz";
const REGISTRY = "0x6971878d08a820dCd2ac83a879752788aDE4F6C5";
const CHALLENGE_SPONSOR = "0xfa219F1493D5ee63cEbC266327E40F0A299D431B";
const SPONSOR_GUARD = "0x42648e81cbf39dff7552a6a1e5c91212c13cd934";

const WALLETS = [
  { id: "dial-a", key: "A", addr: "0x7a93b182704CdB9475EBA6829f36026576a5b155", grantWei: 20000000000000000n },
  { id: "dial-b", key: "B", addr: "0x7f4cAAc131af05a3936C924742765622A45D8929", grantWei: 10000000000000000n },
  { id: "dial-c", key: "C", addr: "0x6F64120A5CFB3845853A0911810c3E5Fb91eC27c", grantWei: 0n },
];

/* Verified on-chain evidence, 9-14 Dec 2026 (see SUBMISSION_PROOF.md). */
const EVIDENCE = [
  ["Warmup · sponsored type 0x53 (FaucetSponsor)", "ok", "Approved — sender paid 0", "0x9c1e75cb2a2ba91aa2e5b962d927b727d14833950813c07811a3848a4eedbfd8"],
  ["Kata 01 · C spoofed sender", "no", "Declined — C paid its own fee", "0xb6aefff3f2158bfd2048a836c3a538a6206020f0dbd2007c1c945a764e621477"],
  ["Kata 01 · A value tamper", "no", "Declined", "0x43520eaec1bed747b64312e8145948e75fc705e0ad59d88325a076ec3a8988d0"],
  ["Kata 01 · B control", "ok", "Approved — sender paid 0", "0x1116cd05c24aa170aa3d5a3962cfe83492b349ae647432fff9cf37a4cb13e4ea"],
  ["Kata 02 · A run(0)", "mid", "Reverted — approved first, 0.0015 PROS reserved", "0x261a48a1639c6bb841b01fb37f4b7d6259178219c0946057642131a17a88f920"],
  ["Kata 02 · A direct willPay", "mid", "Self-paid — budget untouched", "0x736e9bc6cbb48f7ef32f07168a4c70edcb0a7faa0027c7625009def78797ef17"],
  ["SponsorGuard deploy · 11 Dec", "ok", "Deployed — source verified on Pharosscan", "0x42d5dd8a426b70a4ddd28b1ef3881257bb64b0b2d6d43ce3552dfb5d52535c82"],
  ["SponsorGuard · setVaultMaxGasPrice 10 gwei", "ok", "Set — registry cap read back 10 gwei", "0xd21bcc864ed601700b62e899c02926e57377e95902a9c76512a2d6892532149e"],
  ["Live · vault initially locked 205 PROS, guard unpaused", "ok", "Active — 12 Dec 2026, initial lock", "0x5d35806e88403f44cea43246a9683da1383cff36f90b3b37cb0667964d9a90c0"],
  ["Live · B control through SponsorGuard", "ok", "Approved — sender paid 0, budget 0.06 to 0.058 PROS", "0x4748acd38d9d758e202e10af7bf9410dbaa67dfe6aa38a01708e9e9a5fbb813f"],
  ["Campaign 19 Dec · A selector quota decline", "bad", "SelectorTxQuotaExceeded after 8 approved check-ins", "0x2df8bf228c22560a951cf5323a155f50ffc06d1fcdba9184e1f179f1a4e2842d"],
  ["Campaign 19 Dec · A user quota decline", "bad", "UserTxQuotaExceeded after 12 approvals in one epoch", "0x96485bfe05fab4d61a512a2b012ce7e0c608bcd015bd11dd22c172d6211be29e"],
  ["Campaign 19 Dec · global bucket decline", "bad", "GlobalBudgetExceeded, bucket budget enforced live", "0xcac8ec9f4bac3aa1a13a96b7b0abf17d6f5865b9efc0933973e5959b393fdce3"],
  ["Campaign 19 Dec · approve after epoch reset", "ok", "Approved, sender paid 0, O(1) epoch reset proven", "0xece65c0f29532b94c3895cb326a1408c34ea43d1fb8bfbc78f30970938c1794c"],
  ["Live · C decline, no grant", "no", "UserBudgetInsufficient — C paid its own fee", "0xc6fc359e2290e7b3367bf930a3546e12317985102672764fca498ea49b58101c"],
  ["Live · A unknown selector", "no", "SelectorNotAllowed — budgets untouched", "0xd356016ec2837bf241e708f1a2db3a92d0daec8d940362311b8cdfac39e6b90a"],
  ["Live · A gas limit 300,001 · 14 Dec", "no", "GasLimitTooHigh — sponsor paid nothing", "0x1fb44fbe75d67d9d2e47fbd3b6ae4bf86f52ac5b5c195c9dc7326de63c5cad10"],
  ["Live · A value 1 wei · 14 Dec", "no", "NonZeroValue — 1 wei not transferred", "0xe75c838069cf6735e246a1216265ebdfbf2b04d00870dfd19b3965597ca6d35f"],
  ["Live · A target outside allowlist · 14 Dec", "no", "TargetNotAllowed — budgets untouched", "0xb95f38dc660b10870f007231f2a9679b2aca409854a688071128745ab86db55b"],
  ["Preview · fee 11 gwei · 14 Dec", "mid", "FeeCapTooHigh — preview-proven, node rejects broadcast, no receipt exists", null],
];

const $ = (s, r) => (r || document).querySelector(s);
const addrWord = (a) => a.toLowerCase().replace(/^0x/, "").padStart(64, "0");
const shortAddr = (a) => a.slice(0, 6) + "…" + a.slice(-4);
const shortHash = (h) => h.slice(0, 10) + "…" + h.slice(-8);

function fmtPros(wei) {
  if (wei === null || wei === undefined) return "—";
  const whole = wei / 10n ** 18n;
  /* Exact to the wei: keep all 18 fractional digits, trim only trailing
     zeros, so 204.999849128 PROS never renders truncated. */
  const frac = (wei % 10n ** 18n).toString().padStart(18, "0").replace(/0+$/, "");
  return frac ? `${whole}.${frac}` : `${whole}`;
}
function fmtInt(n) { return n === null ? "—" : n.toLocaleString("en-US"); }

/* ---------- quota dial (SVG) ---------- */
function polar(cx, cy, r, deg) {
  const rad = (deg * Math.PI) / 180;
  return [cx + r * Math.cos(rad), cy - r * Math.sin(rad)];
}
function arcPath(cx, cy, r, fromDeg, toDeg) {
  const [x1, y1] = polar(cx, cy, r, fromDeg);
  const [x2, y2] = polar(cx, cy, r, toDeg);
  const large = Math.abs(fromDeg - toDeg) > 180 ? 1 : 0;
  return `M ${x1.toFixed(1)} ${y1.toFixed(1)} A ${r} ${r} 0 ${large} 1 ${x2.toFixed(1)} ${y2.toFixed(1)}`;
}
function drawDial(svg, fraction) {
  const cx = 100, cy = 106, r = 76;
  let ticks = "";
  for (let d = 0; d <= 180; d += 15) {
    const [x1, y1] = polar(cx, cy, r - 13, d);
    const [x2, y2] = polar(cx, cy, r - 19, d);
    ticks += `<line x1="${x1.toFixed(1)}" y1="${y1.toFixed(1)}" x2="${x2.toFixed(1)}" y2="${y2.toFixed(1)}" stroke="#51749e" stroke-width="1.4"/>`;
  }
  const f = fraction === null ? 0 : Math.max(0, Math.min(1, fraction));
  const needleDeg = 180 * (1 - f);
  const [nx, ny] = polar(cx, cy, r - 22, needleDeg);
  svg.innerHTML =
    `<path d="${arcPath(cx, cy, r, 180, 0)}" fill="none" stroke="#cfdef8" stroke-width="13"/>` +
    `<path d="${arcPath(cx, cy, r, 180, 153)}" fill="none" stroke="#d64541" stroke-width="13"/>` +
    (f > 0.001 ? `<path d="${arcPath(cx, cy, r, 180, needleDeg)}" fill="none" stroke="#0b5fff" stroke-width="13"/>` : "") +
    ticks +
    `<line x1="${cx}" y1="${cy}" x2="${nx.toFixed(1)}" y2="${ny.toFixed(1)}" stroke="#06337a" stroke-width="3.4" stroke-linecap="round"/>` +
    `<circle cx="${cx}" cy="${cy}" r="7" fill="#06337a"/>` +
    `<circle cx="${cx}" cy="${cy}" r="3" fill="#2fb9f0"/>`;
}

/* ---------- batched JSON-RPC ---------- */
let rpcId = 0;
async function batch(calls) {
  const payload = calls.map(([method, params]) => ({ jsonrpc: "2.0", id: ++rpcId, method, params }));
  const res = await fetch(RPC, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify(payload),
  });
  if (!res.ok) throw new Error("RPC HTTP " + res.status);
  const bodies = await res.json();
  const byId = new Map(bodies.map((b) => [b.id, b]));
  return payload.map((p) => {
    const b = byId.get(p.id);
    return b && !b.error ? b.result : null;
  });
}
const call = (to, data) => ["eth_call", [{ to, data }, "latest"]];
const SEL = {
  remainingBudget: "0x41c354d9",
  lockedBalanceOf: "0x59355736",
  maxGasPriceOf: "0xf96f3820",
  withdrawDelay: "0xa292acb5",
  paused: "0x5c975abb",
  maxGasLimit: "0xac42f2d4",
};

async function load() {
  const conn = $("#conn");
  const sgDot = $("#sg-dot");
  const sgStatus = $("#sg-status");
  conn.className = "dot dot-wait";
  try {
    const calls = [
      ["eth_chainId", []],
      ["eth_blockNumber", []],
      ["eth_gasPrice", []],
      ...WALLETS.map((w) => call(CHALLENGE_SPONSOR, SEL.remainingBudget + addrWord(w.addr))),
      call(REGISTRY, SEL.lockedBalanceOf + addrWord(CHALLENGE_SPONSOR)),
      call(REGISTRY, SEL.maxGasPriceOf + addrWord(CHALLENGE_SPONSOR)),
      call(REGISTRY, SEL.withdrawDelay),
      call(CHALLENGE_SPONSOR, SEL.paused),
      call(CHALLENGE_SPONSOR, SEL.maxGasLimit),
      call(REGISTRY, SEL.lockedBalanceOf + addrWord(SPONSOR_GUARD)),
      call(REGISTRY, SEL.maxGasPriceOf + addrWord(SPONSOR_GUARD)),
      call(SPONSOR_GUARD, SEL.paused),
    ];
    const r = await batch(calls);
    const [chainId, block, gasPrice, bA, bB, bC, locked, capWei, delay, paused, gasLimit, sgLocked, sgCapWei, sgPaused] = r;
    const failed = r.filter((v) => v === null || v === undefined).length;

    $("#chain").textContent = "Chain " + (chainId ? Number(BigInt(chainId)) : "688689");
    $("#block").textContent = "Block " + fmtInt(block ? Number(BigInt(block)) : null);
    $("#gasprice").textContent = "Gas " + (gasPrice ? (Number(BigInt(gasPrice)) / 1e9).toString() + " gwei" : "—");

    const budgets = [bA, bB, bC];
    WALLETS.forEach((w, i) => {
      const fig = document.getElementById(w.id);
      const wei = budgets[i] ? BigInt(budgets[i]) : null;
      $("[data-val]", fig).textContent = wei === null ? "—" : fmtPros(wei) + " PROS";
      const frac = w.grantWei === 0n ? 0 : wei === null ? null : Number((wei * 10000n) / w.grantWei) / 10000;
      drawDial($("svg", fig), frac);
      const a = $("[data-addr]", fig);
      a.textContent = shortAddr(w.addr);
      a.href = `${EXPLORER}/address/${w.addr}`;
    });

    $("#reg-locked").textContent = locked ? fmtPros(BigInt(locked)) + " PROS" : "—";
    $("#reg-cap").textContent = capWei ? (Number(BigInt(capWei)) / 1e9).toString() + " gwei" : "—";
    $("#cs-status").textContent = paused === null ? "—" : BigInt(paused) === 0n ? "Active" : "Paused";
    $("#cs-gaslimit").textContent = gasLimit ? fmtInt(Number(BigInt(gasLimit))) + " gas" : "—";
    $("#reg-delay").textContent = delay ? fmtInt(Number(BigInt(delay))) + " blocks" : "—";
    const sgLockedEl = $("#sg-locked");
    sgLockedEl.textContent = sgLocked ? fmtPros(BigInt(sgLocked)) + " PROS" : "—";
    sgLockedEl.href = `${EXPLORER}/address/${REGISTRY}`;
    sgLockedEl.title = "Locked balance is held by SponsorRegistry for SponsorGuard";
    $("#sg-cap").textContent = sgCapWei ? (Number(BigInt(sgCapWei)) / 1e9).toString() + " gwei" : "—";
    $("#sg-paused").textContent = sgPaused === null ? "—" : BigInt(sgPaused) === 0n ? "Active" : "Paused";

    if (failed === 0) {
      conn.className = "dot dot-ok";
      $("#budget-note").textContent = "live read";
    } else {
      conn.className = "dot dot-amber";
      $("#budget-note").textContent = `partial RPC read (${failed} of ${r.length} calls failed)`;
    }
    if (sgPaused === null || sgLocked === null) {
      sgDot.className = "dot dot-amber";
      sgStatus.textContent = "RPC read incomplete: live guard state not confirmed. Recorded: organizer initially locked 205 PROS on 12 Dec 2026; recorded locked balance after the 19 Dec 2026 campaign is 204.997226268 PROS.";
    } else if (BigInt(sgPaused) === 0n) {
      sgDot.className = "dot dot-ok";
      sgStatus.textContent = `Live read: guard active, vault locked balance ${fmtPros(BigInt(sgLocked))} PROS (initially locked 205 PROS on 12 Dec 2026).`;
    } else {
      sgDot.className = "dot dot-err";
      sgStatus.textContent = `Live read: guard paused, vault locked balance ${fmtPros(BigInt(sgLocked))} PROS (initially locked 205 PROS on 12 Dec 2026).`;
    }
  } catch (err) {
    conn.className = "dot dot-err";
    sgDot.className = "dot dot-err";
    sgStatus.textContent = "RPC unreachable: live guard state not confirmed. Recorded: organizer initially locked 205 PROS on 12 Dec 2026; recorded locked balance after the 19 Dec 2026 campaign is 204.997226268 PROS.";
    $("#budget-note").textContent = "RPC unreachable — retrying";
    WALLETS.forEach((w) => drawDial($("svg", document.getElementById(w.id)), null));
  }
}

/* ---------- checkPayment preview (read-only, no wallet) ---------- */
/* Decision enum order mirrors SponsorGuard.Decision in the contract. */
const DECISIONS = [
  "Approved", "Paused", "WrongChain", "SenderMismatch", "NotSingleCall",
  "TargetNotAllowed", "NonZeroValue", "SelectorNotAllowed",
  "GasLimitTooHigh", "FeeCapTooHigh", "UserTxQuotaExceeded",
  "SelectorTxQuotaExceeded", "UserBudgetInsufficient",
  "SelectorBudgetInsufficient", "GlobalBudgetExceeded",
];
const word = (n) => BigInt(n).toString(16).padStart(64, "0");

/* ABI-encodes checkPayment(PaymentContext) with one call. Verified
   byte-identical against `cast calldata` for the same context. */
function encodeCheckPayment(sender, target, value, selector, gas, feeWei) {
  const data = selector.replace(/^0x/, "");
  const bytesTail = word(data.length / 2) + data.padEnd(64, "0");
  const callTail = addrWord(target) + word(value) + word(96) + bytesTail;
  const callsTail = word(1) + word(32) + callTail;
  const head =
    word(688689) + addrWord(sender) + word(1) + word(gas) + word(feeWei) +
    word(0) + word(256) + word(256 + callsTail.length / 2);
  return "0xba6e0dc6" + word(32) + head + callsTail + word(0);
}

async function preview() {
  const out = $("#pv-result");
  const gas = BigInt(Math.max(0, Math.floor(Number($("#pv-gas").value) || 0)));
  const feeWei = BigInt(Math.max(0, Math.round((Number($("#pv-fee").value) || 0) * 1e9)));
  const data = encodeCheckPayment(
    $("#pv-sender").value, $("#pv-target").value,
    BigInt($("#pv-value").value), $("#pv-function").value, gas, feeWei
  );
  out.innerHTML = '<span class="dim">Asking the guard…</span>';
  try {
    const [result] = await batch([call(SPONSOR_GUARD, data)]);
    if (!result || result.length < 2 + 64 * 3) throw new Error("empty result");
    const decision = Number(BigInt("0x" + result.slice(2, 66)));
    const reserve = BigInt("0x" + result.slice(66, 130));
    const remaining = BigInt("0x" + result.slice(130, 194));
    const name = DECISIONS[decision] || "Decision " + decision;
    const pill = decision === 0 ? "" : decision === 1 ? "mid" : "no";
    out.innerHTML =
      `<span class="pill ${pill}">${name}</span> ` +
      `<span class="mono">reserve ${fmtPros(reserve)} PROS · sender budget after ${fmtPros(remaining)} PROS</span>` +
      (decision === 1
        ? ' <span class="dim">Guard is paused; the preview itself is live.</span>'
        : "");
  } catch (err) {
    out.innerHTML = '<span class="pill no">RPC unreachable</span> <span class="dim">Preview failed, retry in a moment. Nothing was signed or spent.</span>';
  }
}

/* ---------- static fills ---------- */
(function init() {
  const reg = $("#reg-addr");
  reg.textContent = shortAddr(REGISTRY);
  reg.href = `${EXPLORER}/address/${REGISTRY}`;
  const sg = $("#sg-addr");
  sg.textContent = shortAddr(SPONSOR_GUARD);
  sg.href = `${EXPLORER}/address/${SPONSOR_GUARD}`;
  const tbody = $("#evidence");
  tbody.innerHTML = EVIDENCE.map(([check, kind, result, hash]) =>
    `<tr><td>${check}</td><td class="result"><span class="pill ${kind === "ok" ? "" : kind}">${result.split(" — ")[0]}</span> ${result.includes(" — ") ? result.split(" — ")[1] : ""}</td>` +
    (hash
      ? `<td class="tx"><a href="${EXPLORER}/tx/${hash}" target="_blank" rel="noopener">${shortHash(hash)}</a></td></tr>`
      : `<td class="tx dim">preview only, no receipt</td></tr>`)
  ).join("");
  WALLETS.forEach((w) => drawDial($("svg", document.getElementById(w.id)), null));
  $("#refresh").addEventListener("click", load);
  $("#pv-run").addEventListener("click", preview);
  preview();
  load();
  setInterval(load, 60000);
})();

// Reviewer trial: one tap fills the preview with a proven live scenario and runs it.
const TRIALS = {
  approve:  { sender: "0x7f4cAAc131af05a3936C924742765622A45D8929", fn: "0xe95a644f", expect: "Approved, as in live tx 0x4748acd3" },
  budget:   { sender: "0x6F64120A5CFB3845853A0911810c3E5Fb91eC27c", fn: "0xe95a644f", expect: "UserBudgetInsufficient, as in live tx 0xc6fc359e" },
  selector: { sender: "0x7a93b182704CdB9475EBA6829f36026576a5b155", fn: "0xdeadbeef", expect: "SelectorNotAllowed, as in live tx 0xd356016e" },
};
document.querySelectorAll("[data-trial]").forEach((btn) => {
  btn.addEventListener("click", () => {
    const t = TRIALS[btn.dataset.trial];
    document.getElementById("pv-sender").value = t.sender;
    document.getElementById("pv-target").selectedIndex = 0;
    document.getElementById("pv-function").value = t.fn;
    document.getElementById("pv-value").value = "0";
    document.getElementById("pv-gas").value = "60000";
    document.getElementById("pv-fee").value = "10";
    document.getElementById("pv-result").innerHTML =
      `<span class="dim">Expected: ${t.expect}. Asking the deployed guard...</span>`;
    document.getElementById("pv-run").click();
  });
});
