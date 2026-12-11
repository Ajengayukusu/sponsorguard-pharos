// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ISponsor} from "../../contracts/ISponsor.sol";
import {SponsorGuard} from "../../contracts/SponsorGuard.sol";
import {GuardedCheckIn} from "../../contracts/GuardedCheckIn.sol";
import {SponsorGuardTestBase} from "./SponsorGuardTestBase.sol";

/// @dev Invariant targeting without forge-std: the runner reads the
///      targeted contracts back through the public getter below.
abstract contract InvariantTargeting {
    address[] private _targetedContracts;

    function targetContract(address newTargetedContract_) internal {
        _targetedContracts.push(newTargetedContract_);
    }

    function targetContracts() public view returns (address[] memory) {
        return _targetedContracts;
    }
}

/// @dev Stateful attacker/operator mix for the invariant campaign. Every
///      action is bounded so the campaign explores policy state instead of
///      reverting, and ghost accounting mirrors what the guard may create,
///      reserve, or count. C is never credited: any C approval is a breach.
contract SponsorGuardHandler is SponsorGuardTestBase {
    SponsorGuard internal target;
    address internal ownerAccount;

    uint256 public ghostCredited; // initial user grants + user top-ups (A + B)
    uint256 public ghostCreditedA;
    uint256 public ghostCreditedB;
    uint256 public ghostReserved; // sum of reserves on every approval
    uint256 public ghostApprovalsWhilePaused;
    uint256 public ghostApprovalsForC;
    uint256 public ghostEpoch;
    bool public ghostPaused;
    uint256 public ghostApprovalsInEpochA;
    uint256 public ghostApprovalsInEpochB;
    uint256 internal batchNonce;

    bytes4 internal constant CHECKIN = GuardedCheckIn.checkIn.selector;
    bytes4 internal constant PING = GuardedCheckIn.ping.selector;

    constructor(SponsorGuard target_, address ownerAccount_, address app_) {
        target = target_;
        ownerAccount = ownerAccount_;
        appAddress = app_;
        ghostCredited = 2 * BUDGET;
        ghostCreditedA = BUDGET;
        ghostCreditedB = BUDGET;
    }

    // The handler must not run the base fixture; the invariant contract
    // deploys and configures the guard, then hands ownership here.
    function setUp() public override {}

    function _actor(uint256 seed) internal pure returns (address) {
        return seed % 2 == 0 ? A : B;
    }

    function _record(address actor, bool approved, uint256 reserve) internal {
        if (!approved) return;
        if (target.paused()) ghostApprovalsWhilePaused += 1;
        if (actor == C) ghostApprovalsForC += 1;
        ghostReserved += reserve;
        if (actor == A) ghostApprovalsInEpochA += 1;
        if (actor == B) ghostApprovalsInEpochB += 1;
    }

    function payValid(uint256 actorSeed, uint256 selectorSeed, uint64 gasSeed, uint256 feeSeed) public {
        address actor = _actor(actorSeed);
        bytes4 selector = selectorSeed % 2 == 0 ? CHECKIN : PING;
        uint64 gasLimit = uint64(_bound(gasSeed, 1, GAS_CAP));
        uint256 fee = _bound(feeSeed, 0, FEE_CAP);
        ISponsor.PaymentContext memory ctx = _ctx(actor, selector, gasLimit, fee);
        ctx.calls[0].to = _app();
        bool approved = _payOn(target, actor, ctx);
        _record(actor, approved, uint256(gasLimit) * fee);
    }

    function payTampered(uint256 actorSeed, uint256 modeSeed) public {
        address actor = _actor(actorSeed);
        ISponsor.PaymentContext memory ctx = _ctx(actor, CHECKIN, GAS, FEE);
        ctx.calls[0].to = _app();
        uint256 mode = modeSeed % 5;
        if (mode == 0) ctx.calls[0].value = 1;
        if (mode == 1) ctx.chainId = CHAIN_ID + 1;
        if (mode == 2) ctx.calls[0].to = STRANGER;
        if (mode == 3) ctx.gasLimit = GAS_CAP + 1;
        if (mode == 4) ctx.maxFeePerGas = FEE_CAP + 1;
        bool approved = _payOn(target, actor, ctx);
        require(!approved, "tampered context must never approve");
    }

    function paySpoofed(uint256 actorSeed) public {
        address victim = _actor(actorSeed);
        ISponsor.PaymentContext memory ctx = _ctx(victim, CHECKIN, GAS, FEE);
        ctx.calls[0].to = _app();
        bool approved = _payOn(target, STRANGER, ctx);
        require(!approved, "spoofed sender must never approve");
    }

    function payAsUncreditedC(uint64 gasSeed, uint256 feeSeed) public {
        uint64 gasLimit = uint64(_bound(gasSeed, 0, GAS_CAP));
        uint256 fee = _bound(feeSeed, 0, FEE_CAP);
        ISponsor.PaymentContext memory ctx = _ctx(C, CHECKIN, gasLimit, fee);
        ctx.calls[0].to = _app();
        bool approved = _payOn(target, C, ctx);
        _record(C, approved, uint256(gasLimit) * fee);
    }

    function topUp(uint256 actorSeed, uint256 amountSeed) public {
        address actor = _actor(actorSeed);
        uint256 amount = _bound(amountSeed, 0, 0.005 ether);
        bytes32 batchId = keccak256(abi.encodePacked("invariant-batch", batchNonce++));
        vm.prank(OPERATOR);
        target.topUpUserBudget(batchId, _one(actor), amount);
        ghostCredited += amount;
        if (actor == A) ghostCreditedA += amount;
        if (actor == B) ghostCreditedB += amount;
    }

    function topUpReplay(uint256 amountSeed) public {
        uint256 amount = _bound(amountSeed, 0, 1 ether);
        vm.prank(OPERATOR);
        target.topUpUserBudget(keccak256("invariant-replay"), _one(A), amount);
        if (!ghostReplayApplied) {
            ghostReplayApplied = true;
            ghostCredited += amount;
            ghostCreditedA += amount;
            ghostReplayAmount = amount;
        }
    }

    bool public ghostReplayApplied;
    uint256 public ghostReplayAmount;

    function togglePause() public {
        bool next = !target.paused();
        vm.prank(ownerAccount);
        target.setPaused(next);
        ghostPaused = next;
    }

    function advanceEpoch() public {
        vm.prank(ownerAccount);
        target.advanceEpoch();
        ghostEpoch += 1;
        ghostApprovalsInEpochA = 0;
        ghostApprovalsInEpochB = 0;
    }

    function _app() internal view returns (address) {
        return appAddress;
    }

    address public appAddress;
}

/// @title SponsorGuard invariant suite
/// @notice Conservation and safety invariants under a stateful campaign of
///         valid payments, tampered contexts, spoofs, top-ups, replays,
///         pauses, and epoch advances. Budgets are never created from
///         nothing, the bucket ceiling is never crossed, and nobody is
///         approved while paused or without credit.
contract SponsorGuardInvariantTest is SponsorGuardTestBase, InvariantTargeting {
    SponsorGuardHandler internal handler;
    uint256 internal constant BUCKET_CEILING = 0.004 ether;
    bytes4 internal constant CHECKIN = GuardedCheckIn.checkIn.selector;
    bytes4 internal constant PING = GuardedCheckIn.ping.selector;

    function setUp() public override {
        super.setUp();
        guard.setBucketBudget(BUCKET_CEILING);
        handler = new SponsorGuardHandler(guard, address(this), address(app));
        targetContract(address(handler));
    }

    function invariant_user_budget_conservation() public view {
        _eq(
            guard.userBudgetWei(A) + guard.userBudgetWei(B) + handler.ghostReserved(),
            handler.ghostCredited(),
            "user budgets plus reserves equal everything ever credited"
        );
    }

    function invariant_selector_budget_conservation() public view {
        uint256 remaining = guard.selectorBudgetWei(A, CHECKIN) + guard.selectorBudgetWei(A, PING)
            + guard.selectorBudgetWei(B, CHECKIN) + guard.selectorBudgetWei(B, PING);
        _eq(remaining + handler.ghostReserved(), 4 * BUDGET, "selector budgets plus reserves equal initial grants");
    }

    function invariant_reserved_never_exceeds_credited() public view {
        require(handler.ghostReserved() <= handler.ghostCredited(), "cannot reserve more than credited");
    }

    function invariant_individual_budget_never_exceeds_credit() public view {
        require(guard.userBudgetWei(A) <= handler.ghostCreditedA(), "A budget bounded by A credit");
        require(guard.userBudgetWei(B) <= handler.ghostCreditedB(), "B budget bounded by B credit");
    }

    function invariant_bucket_ceiling_never_crossed() public view {
        for (uint256 bucket = 0; bucket < 16; ++bucket) {
            require(
                guard.bucketSpentWei(guard.epoch(), bucket) <= BUCKET_CEILING, "bucket spend within ceiling"
            );
        }
    }

    function invariant_no_approval_while_paused() public view {
        _eq(handler.ghostApprovalsWhilePaused(), 0, "circuit breaker holds under campaign");
    }

    function invariant_uncredited_user_never_approved() public view {
        _eq(handler.ghostApprovalsForC(), 0, "C never approved");
        _eq(guard.userBudgetWei(C), 0, "C budget stays zero");
        require(_decision(_run(C)) != SponsorGuard.Decision.Approved, "preview never approves C");
    }

    function invariant_epoch_counts_match_approvals() public view {
        _eq(guard.epoch(), handler.ghostEpoch(), "epoch tracking exact");
        _eq(guard.userTxCount(guard.epoch(), A), handler.ghostApprovalsInEpochA(), "A count exact");
        _eq(guard.userTxCount(guard.epoch(), B), handler.ghostApprovalsInEpochB(), "B count exact");
    }

    function invariant_selector_counts_bounded_by_user_counts() public view {
        uint256 epoch = guard.epoch();
        _eq(
            guard.selectorTxCount(epoch, A, CHECKIN) + guard.selectorTxCount(epoch, A, PING),
            guard.userTxCount(epoch, A),
            "A selector counts sum to user count"
        );
        _eq(
            guard.selectorTxCount(epoch, B, CHECKIN) + guard.selectorTxCount(epoch, B, PING),
            guard.userTxCount(epoch, B),
            "B selector counts sum to user count"
        );
    }

    function invariant_paused_state_matches_operator_actions() public view {
        require(guard.paused() == handler.ghostPaused(), "pause state only moves through the breaker");
    }

    function invariant_replay_batch_credited_once() public view {
        if (handler.ghostReplayApplied()) {
            require(guard.topUpApplied(keccak256("invariant-replay")), "replay batch marked applied");
        }
    }

    function invariant_policy_configuration_unchanged_by_campaign() public view {
        _eq(guard.maxGasLimitPerTx(), GAS_CAP, "gas cap untouched");
        _eq(guard.maxFeePerGasCap(), FEE_CAP, "fee cap untouched");
        _eq(guard.bucketCount(), 16, "bucket count untouched");
        require(guard.allowedTarget(address(app)), "target still allowlisted");
    }
}
