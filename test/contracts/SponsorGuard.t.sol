// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ISponsor} from "../../contracts/ISponsor.sol";
import {SponsorGuard} from "../../contracts/SponsorGuard.sol";
import {GuardedCheckIn} from "../../contracts/GuardedCheckIn.sol";

/// @dev Minimal Foundry cheatcode surface, so the suite needs no external libraries.
interface Vm {
    function prank(address sender) external;
    function startPrank(address sender) external;
    function stopPrank() external;
    function chainId(uint256 newChainId) external;
    function deal(address account, uint256 newBalance) external;
    function roll(uint256 newHeight) external;
    function expectRevert(bytes4 revertData) external;
}

/// @dev In-memory stand-in for the Atlantic SponsorRegistry, matching the
///      documented registry semantics (full-exit only, delayed claim).
contract MockRegistry {
    mapping(address => uint256) public lockedBalanceOf;
    mapping(address => uint256) public maxGasPriceOf;
    mapping(address => uint256) internal pendingAmount;
    mapping(address => uint256) internal pendingReady;
    uint256 public constant DELAY = 256;

    function lock() external payable {
        lockedBalanceOf[msg.sender] += msg.value;
    }

    function lockFor(address sponsor) external payable {
        lockedBalanceOf[sponsor] += msg.value;
    }

    function setMaxGasPrice(uint256 price) external {
        maxGasPriceOf[msg.sender] = price;
    }

    function withdraw(uint256 amount) external {
        require(amount == lockedBalanceOf[msg.sender] && amount != 0, "full exit only");
        pendingAmount[msg.sender] = amount;
        pendingReady[msg.sender] = block.number + DELAY;
    }

    function claim() external {
        uint256 amount = pendingAmount[msg.sender];
        require(amount != 0 && block.number >= pendingReady[msg.sender], "not ready");
        pendingAmount[msg.sender] = 0;
        lockedBalanceOf[msg.sender] -= amount;
        (bool ok,) = msg.sender.call{value: amount}("");
        require(ok, "send failed");
    }

    function withdrawalOf(address sponsor) external view returns (uint256, uint256) {
        return (pendingAmount[sponsor], pendingReady[sponsor]);
    }

    function getWithdrawDelayBlocks() external pure returns (uint256) {
        return DELAY;
    }
}

contract SponsorGuardTest {
    Vm internal constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    uint256 internal constant CHAIN_ID = 688689;
    uint64 internal constant GAS_CAP = 300_000;
    uint256 internal constant FEE_CAP = 20 gwei;
    uint256 internal constant FEE = 10 gwei;
    uint256 internal constant BUDGET = 0.01 ether;
    uint64 internal constant GAS = 60_000; // reserve per call = 60_000 * 10 gwei = 0.0006 ether

    address internal constant OPERATOR = address(0x0FE1);
    address internal constant A = address(0xA11CE);
    address internal constant B = address(0xB0B);
    address internal constant C = address(0xC0FFEE);
    address internal constant STRANGER = address(0xBAD);

    MockRegistry internal registry;
    GuardedCheckIn internal app;
    SponsorGuard internal guard;

    receive() external payable {}

    function setUp() public {
        vm.chainId(CHAIN_ID);
        registry = new MockRegistry();
        app = new GuardedCheckIn();
        guard = new SponsorGuard(address(registry), OPERATOR, GAS_CAP, FEE_CAP, 16);

        guard.allowTarget(address(app), true);
        guard.allowSelector(address(app), GuardedCheckIn.checkIn.selector, true);
        guard.allowSelector(address(app), GuardedCheckIn.ping.selector, true);
        guard.setQuotas(0, 0); // quotas off unless a test enables them
        guard.setBucketBudget(0); // global bucket budget off unless a test enables it

        address[] memory ab = new address[](2);
        ab[0] = A;
        ab[1] = B;
        vm.prank(OPERATOR);
        guard.grantInitialUserBudget(ab, BUDGET);
        vm.startPrank(OPERATOR);
        guard.grantInitialSelectorBudget(A, GuardedCheckIn.checkIn.selector, BUDGET);
        guard.grantInitialSelectorBudget(A, GuardedCheckIn.ping.selector, BUDGET);
        guard.grantInitialSelectorBudget(B, GuardedCheckIn.checkIn.selector, BUDGET);
        guard.grantInitialSelectorBudget(B, GuardedCheckIn.ping.selector, BUDGET);
        vm.stopPrank();

        guard.setPaused(false);
    }

    // ---------------------------------------------------------------- helpers

    function _ctx(address sender, bytes4 selector, uint64 gasLimit, uint256 fee)
        internal
        view
        returns (ISponsor.PaymentContext memory ctx)
    {
        ISponsor.Call[] memory calls = new ISponsor.Call[](1);
        bytes memory data;
        if (selector == GuardedCheckIn.checkIn.selector) {
            data = abi.encodeCall(GuardedCheckIn.checkIn, (1));
        } else {
            data = abi.encodeCall(GuardedCheckIn.ping, ());
        }
        calls[0] = ISponsor.Call({to: address(app), value: 0, data: data});
        ctx = ISponsor.PaymentContext({
            chainId: CHAIN_ID,
            sender: sender,
            nonce: 1,
            gasLimit: gasLimit,
            maxFeePerGas: fee,
            effectivePriorityFeePerGas: 0,
            calls: calls,
            payerData: ""
        });
    }

    function _run(address sender) internal view returns (ISponsor.PaymentContext memory) {
        return _ctx(sender, GuardedCheckIn.checkIn.selector, GAS, FEE);
    }

    function _pay(address caller, ISponsor.PaymentContext memory ctx) internal returns (bool) {
        vm.prank(caller);
        return guard.willPay(ctx);
    }

    function _decision(ISponsor.PaymentContext memory ctx) internal view returns (SponsorGuard.Decision) {
        (SponsorGuard.Decision d,,) = guard.checkPayment(ctx);
        return d;
    }

    function _eq(uint256 a, uint256 b, string memory what) internal pure {
        require(a == b, what);
    }

    function _reserve() internal pure returns (uint256) {
        return uint256(GAS) * FEE;
    }

    // ---------------------------------------------------------------- control & budgets

    function test_control_is_approved_and_reserves_from_both_budgets() public {
        require(_pay(B, _run(B)), "B control approved");
        _eq(guard.userBudgetWei(B), BUDGET - _reserve(), "user budget reserved");
        _eq(
            guard.selectorBudgetWei(B, GuardedCheckIn.checkIn.selector), BUDGET - _reserve(), "selector budget reserved"
        );
        _eq(guard.userTxCount(guard.epoch(), B), 1, "user tx count");
        _eq(guard.selectorTxCount(guard.epoch(), B, GuardedCheckIn.checkIn.selector), 1, "selector tx count");
    }

    function test_ungranted_user_is_declined() public {
        require(_decision(_run(C)) == SponsorGuard.Decision.UserBudgetInsufficient, "reason");
        require(!_pay(C, _run(C)), "C declined");
        _eq(guard.userBudgetWei(C), 0, "C budget stays zero");
    }

    function test_zero_fee_cannot_bypass_zero_budget() public {
        ISponsor.PaymentContext memory ctx = _run(C);
        ctx.maxFeePerGas = 0;
        require(!_pay(C, ctx), "zero reservation must not bypass zero budget");
    }

    function test_spoofed_sender_is_declined_and_spends_nothing() public {
        require(!_pay(STRANGER, _run(A)), "caller cannot describe another sender");
        _eq(guard.userBudgetWei(A), BUDGET, "A unchanged");
    }

    function test_payerData_cannot_redirect_budget() public {
        ISponsor.PaymentContext memory ctx = _run(C);
        ctx.payerData = abi.encode(A);
        require(!_pay(C, ctx), "C cannot spend A budget via payerData");
        _eq(guard.userBudgetWei(A), BUDGET, "A unchanged");
    }

    function test_other_users_state_is_untouched_by_approvals() public {
        require(_pay(A, _run(A)), "A approved");
        require(_pay(A, _run(A)), "A approved again");
        _eq(guard.userBudgetWei(B), BUDGET, "B budget untouched");
        _eq(guard.selectorBudgetWei(B, GuardedCheckIn.checkIn.selector), BUDGET, "B selector budget untouched");
        _eq(guard.userTxCount(guard.epoch(), B), 0, "B count untouched");
    }

    function test_selector_budgets_are_independent() public {
        require(_pay(A, _run(A)), "checkIn approved");
        _eq(guard.selectorBudgetWei(A, GuardedCheckIn.ping.selector), BUDGET, "ping budget untouched");
        require(_pay(A, _ctx(A, GuardedCheckIn.ping.selector, GAS, FEE)), "ping approved");
        _eq(guard.userBudgetWei(A), BUDGET - 2 * _reserve(), "user budget charged for both");
    }

    // ---------------------------------------------------------------- call & fee restrictions

    function test_call_restrictions_decline_with_reasons() public {
        ISponsor.PaymentContext memory ctx;

        ctx = _run(A);
        ctx.calls[0].to = address(guard);
        require(_decision(ctx) == SponsorGuard.Decision.TargetNotAllowed, "target");

        ctx = _run(A);
        ctx.calls[0].value = 1;
        require(_decision(ctx) == SponsorGuard.Decision.NonZeroValue, "value");

        ctx = _run(A);
        ctx.calls[0].data = abi.encodeWithSelector(bytes4(0xdeadbeef));
        require(_decision(ctx) == SponsorGuard.Decision.SelectorNotAllowed, "selector");

        ctx = _run(A);
        ctx.calls[0].data = hex"0102";
        require(_decision(ctx) == SponsorGuard.Decision.SelectorNotAllowed, "short data");

        ctx = _run(A);
        ctx.calls = new ISponsor.Call[](2);
        require(_decision(ctx) == SponsorGuard.Decision.NotSingleCall, "batch");

        ctx = _run(A);
        ctx.chainId = 1;
        require(_decision(ctx) == SponsorGuard.Decision.WrongChain, "chain");

        require(!_pay(A, ctx), "declined call returns false");
        _eq(guard.userBudgetWei(A), BUDGET, "declines spend nothing");
    }

    function test_gas_cap_and_fee_cap_decline() public view {
        require(
            _decision(_ctx(A, GuardedCheckIn.checkIn.selector, GAS_CAP + 1, FEE))
                == SponsorGuard.Decision.GasLimitTooHigh,
            "gas cap"
        );
        require(
            _decision(_ctx(A, GuardedCheckIn.checkIn.selector, GAS, FEE_CAP + 1))
                == SponsorGuard.Decision.FeeCapTooHigh,
            "fee cap"
        );
        require(
            _decision(_ctx(A, GuardedCheckIn.checkIn.selector, GAS_CAP, FEE_CAP)) == SponsorGuard.Decision.Approved,
            "at caps approved"
        );
    }

    // ---------------------------------------------------------------- boundaries

    function test_user_budget_boundary() public {
        // 0.01 ether / 0.0006 ether per call = 16 full calls, 17th declines.
        for (uint256 i = 0; i < 16; ++i) {
            require(_pay(A, _run(A)), "within user budget");
        }
        require(_decision(_run(A)) == SponsorGuard.Decision.UserBudgetInsufficient, "boundary reason");
        require(!_pay(A, _run(A)), "17th call exceeds user budget");
    }

    function test_selector_budget_boundary_is_distinct_from_user_budget() public {
        vm.prank(OPERATOR);
        guard.setSelectorBudget(A, GuardedCheckIn.checkIn.selector, 2 * _reserve());
        require(_pay(A, _run(A)), "first within selector budget");
        require(_pay(A, _run(A)), "second within selector budget");
        require(_decision(_run(A)) == SponsorGuard.Decision.SelectorBudgetInsufficient, "selector boundary reason");
        require(!_pay(A, _run(A)), "third exceeds selector budget");
        require(guard.userBudgetWei(A) > 0, "user budget still has room: boundary is the selector budget");
        // A different selector with its own budget still works.
        require(_pay(A, _ctx(A, GuardedCheckIn.ping.selector, GAS, FEE)), "ping still approved");
    }

    function test_user_tx_quota_boundary_and_epoch_reset() public {
        guard.setQuotas(3, 0);
        require(_pay(A, _run(A)), "1");
        require(_pay(A, _ctx(A, GuardedCheckIn.ping.selector, GAS, FEE)), "2");
        require(_pay(A, _run(A)), "3");
        require(_decision(_run(A)) == SponsorGuard.Decision.UserTxQuotaExceeded, "quota reason");
        require(!_pay(A, _run(A)), "4th call in epoch declined");

        guard.advanceEpoch();
        require(_pay(A, _run(A)), "new epoch resets the quota");
        _eq(guard.userTxCount(guard.epoch(), A), 1, "count in new epoch");
    }

    function test_selector_tx_quota_boundary() public {
        guard.setQuotas(0, 2);
        require(_pay(A, _run(A)), "1");
        require(_pay(A, _run(A)), "2");
        require(_decision(_run(A)) == SponsorGuard.Decision.SelectorTxQuotaExceeded, "selector quota reason");
        require(!_pay(A, _run(A)), "3rd call to same selector declined");
        require(_pay(A, _ctx(A, GuardedCheckIn.ping.selector, GAS, FEE)), "other selector unaffected");
    }

    function test_global_bucket_budget_boundary() public {
        SponsorGuard single = new SponsorGuard(address(registry), OPERATOR, GAS_CAP, FEE_CAP, 1);
        single.allowTarget(address(app), true);
        single.allowSelector(address(app), GuardedCheckIn.checkIn.selector, true);
        address[] memory ab = new address[](2);
        ab[0] = A;
        ab[1] = B;
        vm.prank(OPERATOR);
        single.grantInitialUserBudget(ab, BUDGET);
        vm.startPrank(OPERATOR);
        single.grantInitialSelectorBudget(A, GuardedCheckIn.checkIn.selector, BUDGET);
        single.grantInitialSelectorBudget(B, GuardedCheckIn.checkIn.selector, BUDGET);
        vm.stopPrank();
        single.setBucketBudget(2 * _reserve());
        single.setPaused(false);

        vm.prank(A);
        require(single.willPay(_run(A)), "A spends from the shared bucket");
        vm.prank(B);
        require(single.willPay(_run(B)), "B spends from the shared bucket");
        ISponsor.PaymentContext memory ctx = _run(A);
        (SponsorGuard.Decision d,,) = single.checkPayment(ctx);
        require(d == SponsorGuard.Decision.GlobalBudgetExceeded, "global boundary reason");
        vm.prank(A);
        require(!single.willPay(ctx), "third call exceeds the global epoch budget");
    }

    // ---------------------------------------------------------------- grants & roles

    function test_initial_grant_cannot_restore_spent_budget() public {
        require(_pay(A, _run(A)), "spend once");
        uint256 afterSpend = guard.userBudgetWei(A);
        address[] memory one = new address[](1);
        one[0] = A;
        vm.prank(OPERATOR);
        guard.grantInitialUserBudget(one, BUDGET);
        _eq(guard.userBudgetWei(A), afterSpend, "regrant must not restore");
    }

    function test_topup_batch_applies_once() public {
        address[] memory one = new address[](1);
        one[0] = A;
        vm.startPrank(OPERATOR);
        guard.topUpUserBudget(keccak256("batch-1"), one, 1 ether);
        guard.topUpUserBudget(keccak256("batch-1"), one, 1 ether);
        vm.stopPrank();
        _eq(guard.userBudgetWei(A), BUDGET + 1 ether, "batch applied exactly once");
    }

    function test_revoke_zeroes_and_blocks_initial_regrant() public {
        vm.prank(OPERATOR);
        guard.revokeUser(A);
        _eq(guard.userBudgetWei(A), 0, "revoked budget zero");
        address[] memory one = new address[](1);
        one[0] = A;
        vm.prank(OPERATOR);
        guard.grantInitialUserBudget(one, BUDGET);
        _eq(guard.userBudgetWei(A), 0, "revoked stays zero");
        require(!_pay(A, _run(A)), "revoked user declined");
    }

    function test_only_operator_can_grant() public {
        address[] memory one = new address[](1);
        one[0] = C;
        vm.prank(C);
        vm.expectRevert(SponsorGuard.NotOperator.selector);
        guard.grantInitialUserBudget(one, BUDGET);
    }

    function test_only_owner_configures_policy() public {
        vm.prank(OPERATOR);
        vm.expectRevert(SponsorGuard.NotOwner.selector);
        guard.setQuotas(1, 1);
    }

    // ---------------------------------------------------------------- pause / circuit breaker

    function test_deploys_paused_and_operator_can_trip_breaker() public {
        SponsorGuard fresh = new SponsorGuard(address(registry), OPERATOR, GAS_CAP, FEE_CAP, 16);
        require(fresh.paused(), "deploys paused");

        vm.prank(OPERATOR);
        guard.setPaused(true);
        require(_decision(_run(B)) == SponsorGuard.Decision.Paused, "paused reason");
        require(!_pay(B, _run(B)), "paused declines");

        vm.prank(OPERATOR);
        vm.expectRevert(SponsorGuard.NotOwner.selector);
        guard.setPaused(false);

        guard.setPaused(false);
        require(_pay(B, _run(B)), "owner resume restores approvals");
    }

    function test_only_owner_advances_epoch() public {
        vm.prank(OPERATOR);
        vm.expectRevert(SponsorGuard.NotOwner.selector);
        guard.advanceEpoch();
    }

    // ---------------------------------------------------------------- vault

    function test_vault_fund_cap_exit_and_claim() public {
        vm.deal(address(this), 500 ether);
        guard.setVaultMaxGasPrice(20 gwei);
        guard.fundAndLock{value: 400 ether}();
        (uint256 locked, uint256 cap, uint256 pending,) = guard.vaultStatus();
        _eq(locked, 400 ether, "locked");
        _eq(cap, 20 gwei, "cap");
        _eq(pending, 0, "no exit pending");

        guard.requestVaultExit();
        (,, pending,) = guard.vaultStatus();
        _eq(pending, 400 ether, "exit pending");

        uint256 before = address(this).balance;
        vm.roll(block.number + 256);
        guard.claimVaultExit();
        _eq(address(this).balance - before, 400 ether, "claimed back to owner");
    }

    function test_only_owner_manages_vault() public {
        vm.prank(OPERATOR);
        vm.expectRevert(SponsorGuard.NotOwner.selector);
        guard.requestVaultExit();
    }
}
