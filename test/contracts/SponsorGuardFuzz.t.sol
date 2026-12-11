// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ISponsor} from "../../contracts/ISponsor.sol";
import {SponsorGuard} from "../../contracts/SponsorGuard.sol";
import {GuardedCheckIn} from "../../contracts/GuardedCheckIn.sol";
import {SponsorGuardTestBase} from "./SponsorGuardTestBase.sol";

/// @title SponsorGuard fuzz suite
/// @notice Property tests over the whole policy surface: exact reserve
///         accounting, every named decline, quota and bucket boundaries,
///         grant/top-up idempotence, and checkPayment/willPay agreement.
///         The deployed contract source is not modified by this suite.
contract SponsorGuardFuzzTest is SponsorGuardTestBase {
    bytes4 internal constant CHECKIN = GuardedCheckIn.checkIn.selector;
    bytes4 internal constant PING = GuardedCheckIn.ping.selector;

    function testFuzz_approved_reserve_is_exact(uint64 gasSeed, uint256 feeSeed) public {
        uint64 gasLimit = uint64(_bound(gasSeed, 1, GAS_CAP));
        uint256 fee = _bound(feeSeed, 1, FEE_CAP);
        uint256 reserve = uint256(gasLimit) * fee;
        _setBudgets(A, CHECKIN, reserve, reserve);
        (SponsorGuard.Decision d, uint256 quoted, uint256 remaining) =
            guard.checkPayment(_ctx(A, CHECKIN, gasLimit, fee));
        require(d == SponsorGuard.Decision.Approved, "approved");
        _eq(quoted, reserve, "quoted reserve exact");
        _eq(remaining, 0, "remaining after exact spend");
        require(_pay(A, _ctx(A, CHECKIN, gasLimit, fee)), "willPay approves");
        _eq(guard.userBudgetWei(A), 0, "user budget fully reserved");
        _eq(guard.selectorBudgetWei(A, CHECKIN), 0, "selector budget fully reserved");
        _eq(guard.bucketSpentWei(guard.epoch(), guard.bucketOf(A)), reserve, "bucket charged exactly");
    }

    function testFuzz_gas_above_cap_always_declines(uint64 gasSeed) public {
        uint64 gasLimit = uint64(_bound(gasSeed, GAS_CAP + 1, type(uint64).max));
        require(
            _decision(_ctx(A, CHECKIN, gasLimit, FEE)) == SponsorGuard.Decision.GasLimitTooHigh, "gas cap reason"
        );
        require(!_pay(A, _ctx(A, CHECKIN, gasLimit, FEE)), "declined");
        _eq(guard.userBudgetWei(A), BUDGET, "decline spends nothing");
    }

    function testFuzz_fee_above_cap_always_declines(uint256 feeSeed) public {
        uint256 fee = _bound(feeSeed, FEE_CAP + 1, type(uint256).max / 2);
        require(_decision(_ctx(A, CHECKIN, GAS, fee)) == SponsorGuard.Decision.FeeCapTooHigh, "fee cap reason");
        require(!_pay(A, _ctx(A, CHECKIN, GAS, fee)), "declined");
        _eq(guard.userBudgetWei(A), BUDGET, "decline spends nothing");
    }

    function testFuzz_wrong_chain_always_declines(uint256 chainSeed) public {
        ISponsor.PaymentContext memory ctx = _run(A);
        ctx.chainId = chainSeed == CHAIN_ID ? CHAIN_ID + 1 : chainSeed;
        require(_decision(ctx) == SponsorGuard.Decision.WrongChain, "chain reason");
        require(!_pay(A, ctx), "declined");
        _eq(guard.userBudgetWei(A), BUDGET, "decline spends nothing");
    }

    function testFuzz_nonzero_value_always_declines(uint256 valueSeed) public {
        ISponsor.PaymentContext memory ctx = _run(A);
        ctx.calls[0].value = _bound(valueSeed, 1, type(uint256).max);
        require(_decision(ctx) == SponsorGuard.Decision.NonZeroValue, "value reason");
        require(!_pay(A, ctx), "declined");
        _eq(guard.userBudgetWei(A), BUDGET, "decline spends nothing");
    }

    function testFuzz_unlisted_target_always_declines(address target) public {
        if (target == address(app)) target = address(0x1234);
        ISponsor.PaymentContext memory ctx = _run(A);
        ctx.calls[0].to = target;
        require(_decision(ctx) == SponsorGuard.Decision.TargetNotAllowed, "target reason");
        require(!_pay(A, ctx), "declined");
    }

    function testFuzz_unlisted_selector_always_declines(bytes4 selector) public {
        if (selector == CHECKIN || selector == PING) selector = bytes4(0xdeadbeef);
        ISponsor.PaymentContext memory ctx = _run(A);
        ctx.calls[0].data = abi.encodeWithSelector(selector, uint256(1));
        require(_decision(ctx) == SponsorGuard.Decision.SelectorNotAllowed, "selector reason");
        require(!_pay(A, ctx), "declined");
        _eq(guard.userBudgetWei(A), BUDGET, "decline spends nothing");
    }

    function testFuzz_spoofed_caller_never_spends_victim(address caller, uint64 gasSeed, uint256 feeSeed) public {
        if (caller == A) caller = STRANGER;
        uint64 gasLimit = uint64(_bound(gasSeed, 1, GAS_CAP));
        uint256 fee = _bound(feeSeed, 0, FEE_CAP);
        require(!_pay(caller, _ctx(A, CHECKIN, gasLimit, fee)), "spoof declined");
        _eq(guard.userBudgetWei(A), BUDGET, "victim budget untouched");
        _eq(guard.userTxCount(guard.epoch(), A), 0, "victim count untouched");
    }

    function testFuzz_payer_data_never_changes_decision(bytes memory payerData) public {
        ISponsor.PaymentContext memory ctx = _run(B);
        ctx.payerData = payerData;
        require(_decision(ctx) == SponsorGuard.Decision.Approved, "payerData ignored in preview");
        require(_pay(B, ctx), "payerData ignored in willPay");
        _eq(guard.userBudgetWei(B), BUDGET - _reserve(), "charged the sender, nobody else");
    }

    function testFuzz_nonce_never_changes_decision(uint64 nonce) public {
        ISponsor.PaymentContext memory ctx = _run(B);
        ctx.nonce = nonce;
        require(_pay(B, ctx), "nonce is protocol state, not policy");
        _eq(guard.userBudgetWei(B), BUDGET - _reserve(), "reserve exact");
    }

    function testFuzz_priority_fee_never_changes_decision(uint256 priorityFee) public {
        ISponsor.PaymentContext memory ctx = _run(B);
        ctx.effectivePriorityFeePerGas = priorityFee;
        require(_pay(B, ctx), "priority fee ignored");
        _eq(guard.userBudgetWei(B), BUDGET - _reserve(), "reserve uses maxFeePerGas only");
    }

    function testFuzz_user_budget_boundary_is_exact(uint64 gasSeed, uint256 feeSeed) public {
        uint64 gasLimit = uint64(_bound(gasSeed, 1, GAS_CAP));
        uint256 fee = _bound(feeSeed, 1, FEE_CAP);
        uint256 reserve = uint256(gasLimit) * fee;
        _setBudgets(A, CHECKIN, reserve - 1, reserve);
        require(
            _decision(_ctx(A, CHECKIN, gasLimit, fee)) == SponsorGuard.Decision.UserBudgetInsufficient,
            "one wei short declines"
        );
        vm.prank(OPERATOR);
        guard.setUserBudget(A, reserve);
        require(_decision(_ctx(A, CHECKIN, gasLimit, fee)) == SponsorGuard.Decision.Approved, "exact budget approves");
    }

    function testFuzz_selector_budget_boundary_is_exact(uint64 gasSeed, uint256 feeSeed) public {
        uint64 gasLimit = uint64(_bound(gasSeed, 1, GAS_CAP));
        uint256 fee = _bound(feeSeed, 1, FEE_CAP);
        uint256 reserve = uint256(gasLimit) * fee;
        _setBudgets(A, CHECKIN, reserve, reserve - 1);
        require(
            _decision(_ctx(A, CHECKIN, gasLimit, fee)) == SponsorGuard.Decision.SelectorBudgetInsufficient,
            "selector one wei short declines"
        );
        vm.prank(OPERATOR);
        guard.setSelectorBudget(A, CHECKIN, reserve);
        require(_decision(_ctx(A, CHECKIN, gasLimit, fee)) == SponsorGuard.Decision.Approved, "exact selector approves");
    }

    function testFuzz_user_quota_boundary(uint256 quotaSeed) public {
        uint256 quota = _bound(quotaSeed, 1, 12);
        _setBudgets(A, CHECKIN, 1 ether, 1 ether);
        guard.setQuotas(quota, 0);
        for (uint256 i = 0; i < quota; ++i) {
            require(_pay(A, _run(A)), "within quota");
        }
        require(_decision(_run(A)) == SponsorGuard.Decision.UserTxQuotaExceeded, "quota reason");
        require(!_pay(A, _run(A)), "past quota declined");
    }

    function testFuzz_selector_quota_boundary(uint256 quotaSeed) public {
        uint256 quota = _bound(quotaSeed, 1, 12);
        _setBudgets(A, CHECKIN, 1 ether, 1 ether);
        vm.prank(OPERATOR);
        guard.setSelectorBudget(A, PING, 1 ether);
        guard.setQuotas(0, quota);
        for (uint256 i = 0; i < quota; ++i) {
            require(_pay(A, _run(A)), "within selector quota");
        }
        require(_decision(_run(A)) == SponsorGuard.Decision.SelectorTxQuotaExceeded, "selector quota reason");
        require(_pay(A, _ctx(A, PING, GAS, FEE)), "other selector unaffected");
    }

    function testFuzz_bucket_ceiling_boundary(uint256 callsSeed) public {
        uint256 calls = _bound(callsSeed, 1, 12);
        SponsorGuard single = _deploy(1);
        _configure(single);
        _grantAB(single, 1 ether);
        single.setBucketBudget(calls * _reserve());
        single.setPaused(false);
        for (uint256 i = 0; i < calls; ++i) {
            require(_payOn(single, A, _run(A)), "within bucket ceiling");
        }
        require(
            _decisionOn(single, _run(A)) == SponsorGuard.Decision.GlobalBudgetExceeded, "bucket ceiling reason"
        );
        require(!_payOn(single, B, _run(B)), "shared bucket blocks every sender");
    }

    function testFuzz_topup_batch_applies_exactly_once(bytes32 batchId, uint256 amountSeed) public {
        uint256 amount = _bound(amountSeed, 0, 100 ether);
        vm.startPrank(OPERATOR);
        guard.topUpUserBudget(batchId, _one(A), amount);
        guard.topUpUserBudget(batchId, _one(A), amount);
        guard.topUpUserBudget(batchId, _one(B), amount);
        vm.stopPrank();
        _eq(guard.userBudgetWei(A), BUDGET + amount, "credited once");
        _eq(guard.userBudgetWei(B), BUDGET, "replay cannot redirect the batch");
    }

    function testFuzz_initial_grant_never_restores(uint256 firstSeed, uint256 secondSeed) public {
        uint256 first = _bound(firstSeed, 0, 100 ether);
        uint256 second = _bound(secondSeed, 0, 100 ether);
        vm.startPrank(OPERATOR);
        guard.grantInitialUserBudget(_one(C), first);
        guard.grantInitialUserBudget(_one(C), second);
        vm.stopPrank();
        _eq(guard.userBudgetWei(C), first, "second grant is a no-op");
    }

    function testFuzz_revoked_user_always_declines(uint64 gasSeed, uint256 feeSeed) public {
        vm.prank(OPERATOR);
        guard.revokeUser(A);
        uint64 gasLimit = uint64(_bound(gasSeed, 0, GAS_CAP));
        uint256 fee = _bound(feeSeed, 0, FEE_CAP);
        require(!_pay(A, _ctx(A, CHECKIN, gasLimit, fee)), "revoked declined at any price");
        _eq(guard.userBudgetWei(A), 0, "revoked budget stays zero");
    }

    function testFuzz_paused_always_declines(uint64 gasSeed, uint256 feeSeed) public {
        guard.setPaused(true);
        uint64 gasLimit = uint64(_bound(gasSeed, 0, GAS_CAP));
        uint256 fee = _bound(feeSeed, 0, FEE_CAP);
        require(_decision(_ctx(B, CHECKIN, gasLimit, fee)) == SponsorGuard.Decision.Paused, "paused reason first");
        require(!_pay(B, _ctx(B, CHECKIN, gasLimit, fee)), "paused declined");
        _eq(guard.userBudgetWei(B), BUDGET, "paused spends nothing");
    }

    function testFuzz_epoch_advance_resets_quotas(uint256 epochsSeed) public {
        uint256 epochs = _bound(epochsSeed, 1, 40);
        guard.setQuotas(1, 1);
        require(_pay(A, _run(A)), "first in epoch");
        require(!_pay(A, _run(A)), "quota spent");
        uint256 start = guard.epoch();
        for (uint256 i = 0; i < epochs; ++i) {
            guard.advanceEpoch();
        }
        _eq(guard.epoch(), start + epochs, "epoch advanced exactly");
        require(_pay(A, _run(A)), "quota reset in the new epoch");
        _eq(guard.userTxCount(start, A), 1, "old epoch count preserved");
    }

    function testFuzz_check_payment_agrees_with_will_pay(
        uint64 gasSeed,
        uint256 feeSeed,
        uint256 valueSeed,
        bool breakTarget,
        bool breakChain
    ) public {
        ISponsor.PaymentContext memory ctx = _ctx(
            A, CHECKIN, uint64(_bound(gasSeed, 0, GAS_CAP * 2)), _bound(feeSeed, 0, FEE_CAP * 2)
        );
        ctx.calls[0].value = valueSeed % 3 == 0 ? _bound(valueSeed, 1, 1 ether) : 0;
        if (breakTarget) ctx.calls[0].to = STRANGER;
        if (breakChain) ctx.chainId = CHAIN_ID + 1;
        (SponsorGuard.Decision d, uint256 quoted,) = guard.checkPayment(ctx);
        uint256 before = guard.userBudgetWei(A);
        bool paid = _pay(A, ctx);
        require(paid == (d == SponsorGuard.Decision.Approved), "preview and decision agree");
        if (paid) {
            _eq(before - guard.userBudgetWei(A), quoted, "charged exactly the quoted reserve");
        } else {
            _eq(guard.userBudgetWei(A), before, "decline charged nothing");
        }
    }

    function testFuzz_check_payment_never_mutates(uint256 callsSeed) public {
        uint256 calls = _bound(callsSeed, 1, 24);
        for (uint256 i = 0; i < calls; ++i) {
            guard.checkPayment(_run(A));
            guard.checkPayment(_run(C));
        }
        _eq(guard.userBudgetWei(A), BUDGET, "preview spends nothing");
        _eq(guard.userTxCount(guard.epoch(), A), 0, "preview counts nothing");
        _eq(guard.bucketSpentWei(guard.epoch(), guard.bucketOf(A)), 0, "preview charges no bucket");
    }

    function testFuzz_other_user_isolated(uint256 spendSeed) public {
        uint256 spends = _bound(spendSeed, 1, 12);
        _setBudgets(A, CHECKIN, 1 ether, 1 ether);
        for (uint256 i = 0; i < spends; ++i) {
            require(_pay(A, _run(A)), "A spends");
        }
        _eq(guard.userBudgetWei(B), BUDGET, "B budget untouched");
        _eq(guard.selectorBudgetWei(B, CHECKIN), BUDGET, "B selector budget untouched");
        _eq(guard.userTxCount(guard.epoch(), B), 0, "B count untouched");
    }

    function testFuzz_other_selector_isolated(uint256 spendSeed) public {
        uint256 spends = _bound(spendSeed, 1, 12);
        _setBudgets(A, CHECKIN, 1 ether, 1 ether);
        for (uint256 i = 0; i < spends; ++i) {
            require(_pay(A, _run(A)), "checkIn spends");
        }
        _eq(guard.selectorBudgetWei(A, PING), BUDGET, "ping budget untouched");
        _eq(guard.selectorTxCount(guard.epoch(), A, PING), 0, "ping count untouched");
    }

    function testFuzz_bucket_of_is_sender_keyed(address sender) public view {
        uint256 bucket = guard.bucketOf(sender);
        require(bucket < 16, "bucket inside range");
        _eq(bucket, uint160(sender) % 16, "bucket is sender-keyed");
    }

    function testFuzz_global_epoch_budget_is_bucket_times_count(uint256 bucketSeed) public {
        uint256 perBucket = _bound(bucketSeed, 0, 1_000_000 ether);
        guard.setBucketBudget(perBucket);
        _eq(guard.globalEpochBudgetWei(), perBucket * 16, "aggregate ceiling exact");
    }

    function testFuzz_caps_are_enforced_at_the_new_values(uint64 gasSeed, uint256 feeSeed) public {
        uint64 gasCap = uint64(_bound(gasSeed, 1, 1_000_000));
        uint256 feeCap = _bound(feeSeed, 1, 100 gwei);
        guard.setCaps(gasCap, feeCap);
        _setBudgets(A, CHECKIN, 10 ether, 10 ether);
        require(
            _decision(_ctx(A, CHECKIN, gasCap, feeCap)) == SponsorGuard.Decision.Approved, "at new caps approved"
        );
        require(
            _decision(_ctx(A, CHECKIN, gasCap + 1, feeCap)) == SponsorGuard.Decision.GasLimitTooHigh,
            "above new gas cap declined"
        );
        require(
            _decision(_ctx(A, CHECKIN, gasCap, feeCap + 1)) == SponsorGuard.Decision.FeeCapTooHigh,
            "above new fee cap declined"
        );
    }

    function testFuzz_zero_fee_needs_budget_and_counts_quota(uint64 gasSeed) public {
        uint64 gasLimit = uint64(_bound(gasSeed, 1, GAS_CAP));
        require(!_pay(C, _ctx(C, CHECKIN, gasLimit, 0)), "zero fee cannot bypass zero budget");
        guard.setQuotas(1, 0);
        require(_pay(A, _ctx(A, CHECKIN, gasLimit, 0)), "zero fee with budget approves, reserve zero");
        _eq(guard.userBudgetWei(A), BUDGET, "zero reserve charged");
        require(!_pay(A, _run(A)), "zero-fee approval still consumed the quota");
    }

    function testFuzz_topup_duplicate_accounts_credit_per_entry(uint256 countSeed, uint256 amountSeed) public {
        uint256 count = _bound(countSeed, 1, 8);
        uint256 amount = _bound(amountSeed, 0, 1 ether);
        address[] memory list = new address[](count);
        for (uint256 i = 0; i < count; ++i) {
            list[i] = A;
        }
        vm.prank(OPERATOR);
        guard.topUpUserBudget(keccak256("dup-batch"), list, amount);
        _eq(guard.userBudgetWei(A), BUDGET + count * amount, "each listed entry credited once per batch");
    }

    function testFuzz_grant_batch_skips_already_granted(uint256 amountSeed) public {
        uint256 amount = _bound(amountSeed, 0, 10 ether);
        address[] memory list = new address[](3);
        list[0] = A; // already granted in setUp
        list[1] = C; // fresh
        list[2] = B; // already granted
        vm.prank(OPERATOR);
        guard.grantInitialUserBudget(list, amount);
        _eq(guard.userBudgetWei(A), BUDGET, "A not restored");
        _eq(guard.userBudgetWei(B), BUDGET, "B not restored");
        _eq(guard.userBudgetWei(C), amount, "C granted exactly");
    }
}
