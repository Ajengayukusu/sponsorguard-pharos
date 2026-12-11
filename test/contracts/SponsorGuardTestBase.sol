// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ISponsor} from "../../contracts/ISponsor.sol";
import {SponsorGuard} from "../../contracts/SponsorGuard.sol";
import {GuardedCheckIn} from "../../contracts/GuardedCheckIn.sol";
import {Vm, MockRegistry} from "./SponsorGuard.t.sol";

/// @dev Shared fixture for the fuzz, invariant, and adversarial suites.
///      The original unit suite in SponsorGuard.t.sol is untouched; this
///      base only mirrors its deployment shape (16 buckets, quotas and
///      bucket budget off unless a test enables them, A and B granted,
///      C deliberately ungranted) so every suite attacks the same policy.
abstract contract SponsorGuardTestBase {
    Vm internal constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    uint256 internal constant CHAIN_ID = 688689;
    uint64 internal constant GAS_CAP = 300_000;
    uint256 internal constant FEE_CAP = 20 gwei;
    uint256 internal constant FEE = 10 gwei;
    uint256 internal constant BUDGET = 0.01 ether;
    uint64 internal constant GAS = 60_000; // reserve per call = 0.0006 ether

    address internal constant OPERATOR = address(0x0FE1);
    address internal constant A = address(0xA11CE);
    address internal constant B = address(0xB0B);
    address internal constant C = address(0xC0FFEE);
    address internal constant STRANGER = address(0xBAD);

    MockRegistry internal registry;
    GuardedCheckIn internal app;
    SponsorGuard internal guard;

    receive() external payable {}

    function setUp() public virtual {
        vm.chainId(CHAIN_ID);
        registry = new MockRegistry();
        app = new GuardedCheckIn();
        guard = _deploy(16);
        _configure(guard);
        _grantAB(guard, BUDGET);
        guard.setPaused(false);
    }

    function _deploy(uint256 buckets) internal returns (SponsorGuard g) {
        g = new SponsorGuard(address(registry), OPERATOR, GAS_CAP, FEE_CAP, buckets);
    }

    function _configure(SponsorGuard g) internal {
        g.allowTarget(address(app), true);
        g.allowSelector(address(app), GuardedCheckIn.checkIn.selector, true);
        g.allowSelector(address(app), GuardedCheckIn.ping.selector, true);
        g.setQuotas(0, 0);
        g.setBucketBudget(0);
    }

    function _grantAB(SponsorGuard g, uint256 amount) internal {
        address[] memory ab = new address[](2);
        ab[0] = A;
        ab[1] = B;
        vm.prank(OPERATOR);
        g.grantInitialUserBudget(ab, amount);
        vm.startPrank(OPERATOR);
        g.grantInitialSelectorBudget(A, GuardedCheckIn.checkIn.selector, amount);
        g.grantInitialSelectorBudget(A, GuardedCheckIn.ping.selector, amount);
        g.grantInitialSelectorBudget(B, GuardedCheckIn.checkIn.selector, amount);
        g.grantInitialSelectorBudget(B, GuardedCheckIn.ping.selector, amount);
        vm.stopPrank();
    }

    function _one(address account) internal pure returns (address[] memory list) {
        list = new address[](1);
        list[0] = account;
    }

    function _data(bytes4 selector) internal pure returns (bytes memory) {
        if (selector == GuardedCheckIn.checkIn.selector) {
            return abi.encodeCall(GuardedCheckIn.checkIn, (1));
        }
        return abi.encodeWithSelector(selector);
    }

    function _ctx(address sender, bytes4 selector, uint64 gasLimit, uint256 fee)
        internal
        view
        returns (ISponsor.PaymentContext memory ctx)
    {
        ISponsor.Call[] memory calls = new ISponsor.Call[](1);
        calls[0] = ISponsor.Call({to: address(app), value: 0, data: _data(selector)});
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

    function _payOn(SponsorGuard g, address caller, ISponsor.PaymentContext memory ctx) internal returns (bool) {
        vm.prank(caller);
        return g.willPay(ctx);
    }

    function _decision(ISponsor.PaymentContext memory ctx) internal view returns (SponsorGuard.Decision) {
        (SponsorGuard.Decision d,,) = guard.checkPayment(ctx);
        return d;
    }

    function _decisionOn(SponsorGuard g, ISponsor.PaymentContext memory ctx)
        internal
        view
        returns (SponsorGuard.Decision)
    {
        (SponsorGuard.Decision d,,) = g.checkPayment(ctx);
        return d;
    }

    function _eq(uint256 a, uint256 b, string memory what) internal pure {
        require(a == b, what);
    }

    function _reserve() internal pure returns (uint256) {
        return uint256(GAS) * FEE;
    }

    /// @dev Inclusive bound without forge-std.
    function _bound(uint256 x, uint256 lo, uint256 hi) internal pure returns (uint256) {
        require(hi >= lo, "bound range");
        if (x < lo) return lo + (x % (hi - lo + 1));
        if (x > hi) return lo + (x % (hi - lo + 1));
        return x;
    }

    function _setBudgets(address user, bytes4 selector, uint256 userWei, uint256 selectorWei) internal {
        vm.startPrank(OPERATOR);
        guard.setUserBudget(user, userWei);
        guard.setSelectorBudget(user, selector, selectorWei);
        vm.stopPrank();
    }
}
