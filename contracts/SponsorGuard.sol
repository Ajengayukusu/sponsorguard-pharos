// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ISponsor, ISponsorRegistry} from "./ISponsor.sol";

/**
 * @title SponsorGuard
 * @notice A Track 1 policy sponsor for Pharos Atlantic sponsored
 *         transactions (type 0x53). SponsorGuard decides, inside `willPay`,
 *         whether this contract pays for a transaction, and it protects the
 *         sponsorship pool with layered, independently testable limits:
 *
 *         1. Call isolation   — exactly one call, zero value, target and
 *                               function selector must both be allowlisted.
 *         2. Cost caps        — a per-transaction gas-limit cap and a
 *                               per-transaction fee-price cap, so an
 *                               inflated `gasLimit` cannot burn budget
 *                               through the upfront reservation.
 *         3. Per-user budget  — each sender spends only its own granted
 *                               budget of upfront reservations
 *                               (`gasLimit * maxFeePerGas`).
 *         4. Per-selector budget — the same, split per function selector,
 *                               so one hot or abused function cannot drain
 *                               a user's budget for every other function.
 *         5. Epoch quotas     — per-user and per-selector transaction
 *                               counts inside an owner-advanced epoch.
 *         6. Bucketed global budget — a per-epoch spend ceiling enforced
 *                               through sender-keyed buckets, which bounds
 *                               total pool spend per epoch without writing
 *                               one shared slot on every approval.
 *         7. Circuit breaker  — the operator can pause instantly; only
 *                               the owner can resume.
 *
 * @dev Policy-writing rules honoured here (Atlantic v0.19.0):
 *      - `willPay` trusts `msg.sender`: it declines unless
 *        `ctx.sender == msg.sender`, so a direct caller can only ever
 *        debit itself, and `payerData` is ignored for accounting.
 *      - Declines return `false` (never revert), so `eth_call` previews
 *        and the read-only `checkPayment` expose the exact reason.
 *      - The decision is deterministic: no block time, block number,
 *        blockhash, or external calls are read while deciding.
 *      - Writes on approval touch only slots keyed by the sender, by
 *        (sender, selector), by (epoch, sender), or by the sender's own
 *        global-budget bucket. Nothing else is written, so unrelated
 *        senders never serialise behind one shared counter.
 *      - Approval writes persist even if the sponsored call reverts.
 *        That is protocol behaviour, and it is exactly why the caps and
 *        quotas above exist: a reverting call can only ever burn the
 *        bounded reservation of its own sender and selector.
 */
contract SponsorGuard is ISponsor {
    /// @notice Outcome of a policy evaluation. Index 0 is the only approval;
    ///         every other value names the first rule that declined.
    enum Decision {
        Approved,
        Paused,
        WrongChain,
        SenderMismatch,
        NotSingleCall,
        TargetNotAllowed,
        NonZeroValue,
        SelectorNotAllowed,
        GasLimitTooHigh,
        FeeCapTooHigh,
        UserTxQuotaExceeded,
        SelectorTxQuotaExceeded,
        UserBudgetInsufficient,
        SelectorBudgetInsufficient,
        GlobalBudgetExceeded
    }

    /// @notice The Atlantic SponsorRegistry this guard locks funds in.
    ISponsorRegistry public immutable registry;

    /// @notice Number of buckets the global epoch budget is spread across.
    /// @dev Bucket of a sender is `uint160(sender) % bucketCount`. With one
    ///      bucket the budget is a single strict global ceiling.
    uint256 public immutable bucketCount;

    address public owner;
    address public operator;
    bool public paused;

    /// @notice Current quota epoch. Only the owner advances it; advancing
    ///         resets every per-epoch counter and the bucketed budget,
    ///         because all of them are keyed by this value.
    uint256 public epoch;

    // ------------------------------------------------------------------
    // Policy configuration (owner)
    // ------------------------------------------------------------------

    uint64 public maxGasLimitPerTx;
    uint256 public maxFeePerGasCap;
    /// @notice Max sponsored transactions per user per epoch. 0 = unlimited.
    uint256 public userTxQuotaPerEpoch;
    /// @notice Max sponsored transactions per (user, selector) per epoch.
    ///         0 = unlimited.
    uint256 public selectorTxQuotaPerEpoch;
    /// @notice Spend ceiling per bucket per epoch, in wei of upfront
    ///         reservation. 0 = unlimited. The aggregate epoch ceiling is
    ///         this value multiplied by `bucketCount`.
    uint256 public bucketBudgetWeiPerEpoch;

    mapping(address => bool) public allowedTarget;
    mapping(address => mapping(bytes4 => bool)) public allowedSelector;

    // ------------------------------------------------------------------
    // Budgets and counters
    // ------------------------------------------------------------------

    /// @notice Remaining upfront-reservation budget of each user, in wei.
    mapping(address => uint256) public userBudgetWei;
    /// @notice Remaining budget of each (user, selector) pair, in wei.
    mapping(address => mapping(bytes4 => uint256)) public selectorBudgetWei;
    /// @notice Whether the one-time initial user grant was already used.
    mapping(address => bool) public userGranted;
    /// @notice Whether the one-time initial selector grant was used.
    mapping(address => mapping(bytes4 => bool)) public selectorGranted;
    /// @notice Top-up batch ids already applied (replay is a no-op).
    mapping(bytes32 => bool) public topUpApplied;

    /// @notice Sponsored transaction count per (epoch, user).
    mapping(uint256 => mapping(address => uint256)) public userTxCount;
    /// @notice Sponsored transaction count per (epoch, user, selector).
    mapping(uint256 => mapping(address => mapping(bytes4 => uint256))) public selectorTxCount;
    /// @notice Upfront reservations spent per (epoch, bucket), in wei.
    mapping(uint256 => mapping(uint256 => uint256)) public bucketSpentWei;

    // ------------------------------------------------------------------
    // Events and errors
    // ------------------------------------------------------------------

    event SponsorshipApproved(
        address indexed sender,
        uint64 indexed nonce,
        address indexed target,
        bytes4 selector,
        uint256 reservedWei,
        uint256 userBudgetRemainingWei,
        uint256 selectorBudgetRemainingWei
    );
    event UserBudgetGranted(address indexed user, uint256 amountWei);
    event SelectorBudgetGranted(address indexed user, bytes4 indexed selector, uint256 amountWei);
    event UserBudgetToppedUp(bytes32 indexed batchId, address indexed user, uint256 addedWei, uint256 remainingWei);
    event SelectorBudgetToppedUp(
        bytes32 indexed batchId, address indexed user, bytes4 indexed selector, uint256 addedWei, uint256 remainingWei
    );
    event UserRevoked(address indexed user, uint256 forfeitedWei);
    event TargetAllowed(address indexed target, bool allowed);
    event SelectorAllowed(address indexed target, bytes4 indexed selector, bool allowed);
    event CapsSet(uint64 maxGasLimitPerTx, uint256 maxFeePerGasCap);
    event QuotasSet(uint256 userTxQuotaPerEpoch, uint256 selectorTxQuotaPerEpoch);
    event BucketBudgetSet(uint256 bucketBudgetWeiPerEpoch);
    event EpochAdvanced(uint256 indexed epoch);
    event PausedSet(bool paused);
    event OperatorSet(address indexed operator);
    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);

    error NotOwner();
    error NotOperator();
    error ZeroAddress();
    error InvalidConfig();
    error TransferFailed();

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    modifier onlyOperator() {
        if (msg.sender != operator && msg.sender != owner) revert NotOperator();
        _;
    }

    /// @dev Deploys paused. Configure targets, caps, and budgets, set the
    ///      registry gas-price cap, lock funds, and only then unpause.
    constructor(
        address registry_,
        address operator_,
        uint64 maxGasLimitPerTx_,
        uint256 maxFeePerGasCap_,
        uint256 bucketCount_
    ) {
        if (registry_ == address(0) || operator_ == address(0)) revert ZeroAddress();
        if (maxGasLimitPerTx_ == 0 || bucketCount_ == 0) revert InvalidConfig();
        registry = ISponsorRegistry(registry_);
        owner = msg.sender;
        operator = operator_;
        maxGasLimitPerTx = maxGasLimitPerTx_;
        maxFeePerGasCap = maxFeePerGasCap_;
        bucketCount = bucketCount_;
        paused = true;
        emit OwnershipTransferred(address(0), msg.sender);
        emit OperatorSet(operator_);
        emit PausedSet(true);
    }

    // ------------------------------------------------------------------
    // Sponsorship decision
    // ------------------------------------------------------------------

    /// @inheritdoc ISponsor
    function willPay(PaymentContext calldata ctx) external override returns (bool) {
        if (ctx.sender != msg.sender) return false;
        (Decision decision, uint256 reserveWei, bytes4 selector) = _evaluate(ctx);
        if (decision != Decision.Approved) return false;

        address sender = msg.sender;
        uint256 userRemaining = userBudgetWei[sender] - reserveWei;
        uint256 selectorRemaining = selectorBudgetWei[sender][selector] - reserveWei;
        userBudgetWei[sender] = userRemaining;
        selectorBudgetWei[sender][selector] = selectorRemaining;
        userTxCount[epoch][sender] += 1;
        selectorTxCount[epoch][sender][selector] += 1;
        bucketSpentWei[epoch][_bucketOf(sender)] += reserveWei;

        emit SponsorshipApproved(
            sender, ctx.nonce, ctx.calls[0].to, selector, reserveWei, userRemaining, selectorRemaining
        );
        return true;
    }

    /// @notice Read-only preview of the decision `willPay` would make for
    ///         the same context, with the reservation it would charge.
    /// @dev Evaluates current state; a transaction landing first in the
    ///      same block can still change the outcome.
    function checkPayment(PaymentContext calldata ctx)
        external
        view
        returns (Decision decision, uint256 reserveWei, uint256 userBudgetRemainingWei)
    {
        bytes4 selector;
        (decision, reserveWei, selector) = _evaluate(ctx);
        userBudgetRemainingWei = userBudgetWei[ctx.sender];
        if (decision == Decision.Approved) userBudgetRemainingWei -= reserveWei;
    }

    /// @notice The global epoch budget bucket a sender spends from.
    function bucketOf(address sender) external view returns (uint256) {
        return _bucketOf(sender);
    }

    /// @notice Aggregate epoch spend ceiling across all buckets, in wei.
    ///         Zero means the global budget is disabled.
    function globalEpochBudgetWei() external view returns (uint256) {
        return bucketBudgetWeiPerEpoch * bucketCount;
    }

    function _bucketOf(address sender) internal view returns (uint256) {
        return uint160(sender) % bucketCount;
    }

    function _evaluate(PaymentContext calldata ctx)
        internal
        view
        returns (Decision decision, uint256 reserveWei, bytes4 selector)
    {
        if (paused) return (Decision.Paused, 0, bytes4(0));
        if (ctx.chainId != block.chainid) return (Decision.WrongChain, 0, bytes4(0));
        if (ctx.calls.length != 1) return (Decision.NotSingleCall, 0, bytes4(0));

        Call calldata c = ctx.calls[0];
        if (!allowedTarget[c.to]) return (Decision.TargetNotAllowed, 0, bytes4(0));
        if (c.value != 0) return (Decision.NonZeroValue, 0, bytes4(0));
        if (c.data.length < 4) return (Decision.SelectorNotAllowed, 0, bytes4(0));
        selector = bytes4(c.data[:4]);
        if (!allowedSelector[c.to][selector]) return (Decision.SelectorNotAllowed, 0, bytes4(0));

        if (ctx.gasLimit > maxGasLimitPerTx) return (Decision.GasLimitTooHigh, 0, selector);
        if (ctx.maxFeePerGas > maxFeePerGasCap) return (Decision.FeeCapTooHigh, 0, selector);

        if (userTxQuotaPerEpoch != 0 && userTxCount[epoch][ctx.sender] >= userTxQuotaPerEpoch) {
            return (Decision.UserTxQuotaExceeded, 0, selector);
        }
        if (
            selectorTxQuotaPerEpoch != 0
                && selectorTxCount[epoch][ctx.sender][selector] >= selectorTxQuotaPerEpoch
        ) {
            return (Decision.SelectorTxQuotaExceeded, 0, selector);
        }

        reserveWei = uint256(ctx.gasLimit) * ctx.maxFeePerGas;

        uint256 userAvail = userBudgetWei[ctx.sender];
        if (userAvail == 0 || userAvail < reserveWei) {
            return (Decision.UserBudgetInsufficient, reserveWei, selector);
        }
        uint256 selectorAvail = selectorBudgetWei[ctx.sender][selector];
        if (selectorAvail == 0 || selectorAvail < reserveWei) {
            return (Decision.SelectorBudgetInsufficient, reserveWei, selector);
        }

        if (bucketBudgetWeiPerEpoch != 0) {
            uint256 spent = bucketSpentWei[epoch][_bucketOf(ctx.sender)];
            if (spent + reserveWei > bucketBudgetWeiPerEpoch) {
                return (Decision.GlobalBudgetExceeded, reserveWei, selector);
            }
        }
        return (Decision.Approved, reserveWei, selector);
    }

    // ------------------------------------------------------------------
    // Budgets (operator)
    // ------------------------------------------------------------------

    /// @notice One-time initial user budgets. Re-running a grant batch does
    ///         not restore spent budget, and a revoked user stays at zero.
    function grantInitialUserBudget(address[] calldata accounts, uint256 amountWei) external onlyOperator {
        for (uint256 i = 0; i < accounts.length; ++i) {
            address account = accounts[i];
            if (account == address(0)) revert ZeroAddress();
            if (userGranted[account]) continue;
            userGranted[account] = true;
            userBudgetWei[account] = amountWei;
            emit UserBudgetGranted(account, amountWei);
        }
    }

    /// @notice One-time initial budget for one (user, selector) pair.
    function grantInitialSelectorBudget(address user, bytes4 selector, uint256 amountWei) external onlyOperator {
        if (user == address(0)) revert ZeroAddress();
        if (selectorGranted[user][selector]) return;
        selectorGranted[user][selector] = true;
        selectorBudgetWei[user][selector] = amountWei;
        emit SelectorBudgetGranted(user, selector, amountWei);
    }

    /// @notice Adds user budget once per `batchId`; replaying a batch is a
    ///         no-op, so a retried funding script can never double-credit.
    function topUpUserBudget(bytes32 batchId, address[] calldata accounts, uint256 addWei) external onlyOperator {
        if (topUpApplied[batchId]) return;
        topUpApplied[batchId] = true;
        for (uint256 i = 0; i < accounts.length; ++i) {
            address account = accounts[i];
            if (account == address(0)) revert ZeroAddress();
            userGranted[account] = true;
            uint256 remaining = userBudgetWei[account] + addWei;
            userBudgetWei[account] = remaining;
            emit UserBudgetToppedUp(batchId, account, addWei, remaining);
        }
    }

    /// @notice Adds selector budget once per `batchId`.
    function topUpSelectorBudget(bytes32 batchId, address user, bytes4 selector, uint256 addWei)
        external
        onlyOperator
    {
        if (user == address(0)) revert ZeroAddress();
        if (topUpApplied[batchId]) return;
        topUpApplied[batchId] = true;
        selectorGranted[user][selector] = true;
        uint256 remaining = selectorBudgetWei[user][selector] + addWei;
        selectorBudgetWei[user][selector] = remaining;
        emit SelectorBudgetToppedUp(batchId, user, selector, addWei, remaining);
    }

    /// @notice Sets a user's remaining budget to an absolute value. This is
    ///         the operator's deliberate correction tool; it is never used
    ///         by the grant flow, so it cannot silently restore quota.
    function setUserBudget(address user, uint256 amountWei) external onlyOperator {
        if (user == address(0)) revert ZeroAddress();
        userGranted[user] = true;
        userBudgetWei[user] = amountWei;
        emit UserBudgetGranted(user, amountWei);
    }

    /// @notice Sets a (user, selector) remaining budget to an absolute value.
    function setSelectorBudget(address user, bytes4 selector, uint256 amountWei) external onlyOperator {
        if (user == address(0)) revert ZeroAddress();
        selectorGranted[user][selector] = true;
        selectorBudgetWei[user][selector] = amountWei;
        emit SelectorBudgetGranted(user, selector, amountWei);
    }

    /// @notice Zeroes a user's budgets for abuse handling. The user stays
    ///         marked as granted, so an initial grant cannot re-enable it;
    ///         only an explicit top-up restores budget.
    function revokeUser(address user) external onlyOperator {
        if (user == address(0)) revert ZeroAddress();
        uint256 forfeited = userBudgetWei[user];
        userGranted[user] = true;
        userBudgetWei[user] = 0;
        emit UserRevoked(user, forfeited);
    }

    // ------------------------------------------------------------------
    // Policy configuration (owner)
    // ------------------------------------------------------------------

    function allowTarget(address target, bool allowed) external onlyOwner {
        if (target == address(0)) revert ZeroAddress();
        allowedTarget[target] = allowed;
        emit TargetAllowed(target, allowed);
    }

    function allowSelector(address target, bytes4 selector, bool allowed) external onlyOwner {
        if (target == address(0)) revert ZeroAddress();
        allowedSelector[target][selector] = allowed;
        emit SelectorAllowed(target, selector, allowed);
    }

    function setCaps(uint64 gasCap, uint256 feeCapWei) external onlyOwner {
        if (gasCap == 0) revert InvalidConfig();
        maxGasLimitPerTx = gasCap;
        maxFeePerGasCap = feeCapWei;
        emit CapsSet(gasCap, feeCapWei);
    }

    /// @notice Sets the per-epoch transaction quotas. Zero disables a quota.
    function setQuotas(uint256 userTxQuota, uint256 selectorTxQuota) external onlyOwner {
        userTxQuotaPerEpoch = userTxQuota;
        selectorTxQuotaPerEpoch = selectorTxQuota;
        emit QuotasSet(userTxQuota, selectorTxQuota);
    }

    /// @notice Sets the per-bucket epoch spend ceiling. Zero disables it.
    function setBucketBudget(uint256 bucketBudgetWei) external onlyOwner {
        bucketBudgetWeiPerEpoch = bucketBudgetWei;
        emit BucketBudgetSet(bucketBudgetWei);
    }

    /// @notice Starts a new quota epoch. All per-epoch counters and bucket
    ///         spends are keyed by the epoch value, so advancing it resets
    ///         them without iterating or rewriting any account.
    function advanceEpoch() external onlyOwner {
        epoch += 1;
        emit EpochAdvanced(epoch);
    }

    /// @notice Circuit breaker: the operator or owner can pause instantly.
    ///         Only the owner can resume.
    function setPaused(bool paused_) external {
        if (paused_) {
            if (msg.sender != operator && msg.sender != owner) revert NotOperator();
        } else if (msg.sender != owner) {
            revert NotOwner();
        }
        paused = paused_;
        emit PausedSet(paused_);
    }

    function setOperator(address operator_) external onlyOwner {
        if (operator_ == address(0)) revert ZeroAddress();
        operator = operator_;
        emit OperatorSet(operator_);
    }

    function transferOwnership(address newOwner) external onlyOwner {
        if (newOwner == address(0)) revert ZeroAddress();
        emit OwnershipTransferred(owner, newOwner);
        owner = newOwner;
    }

    // ------------------------------------------------------------------
    // Registry vault (owner)
    // ------------------------------------------------------------------

    /// @notice Sets this guard's gas-price cap in the registry. Set it
    ///         before locking: raising it raises the water level.
    function setVaultMaxGasPrice(uint256 priceWei) external onlyOwner {
        registry.setMaxGasPrice(priceWei);
    }

    /// @notice Locks `msg.value` in the registry for this guard.
    function fundAndLock() external payable onlyOwner {
        registry.lockFor{value: msg.value}(address(this));
    }

    /// @notice Begins a full exit of the locked balance. Sponsorship by
    ///         this guard stops at the registry level while it is pending.
    function requestVaultExit() external onlyOwner {
        registry.withdraw(registry.lockedBalanceOf(address(this)));
    }

    /// @notice Claims a matured exit and sweeps the proceeds to the owner.
    function claimVaultExit() external onlyOwner {
        registry.claim();
        _sweep(payable(owner));
    }

    /// @notice Sends any native balance held by this contract to `to`.
    function sweep(address payable to) external onlyOwner {
        if (to == address(0)) revert ZeroAddress();
        _sweep(to);
    }

    function lockedBalance() external view returns (uint256) {
        return registry.lockedBalanceOf(address(this));
    }

    function vaultStatus()
        external
        view
        returns (uint256 lockedWei, uint256 maxGasPriceWei, uint256 pendingExitWei, uint256 exitReadyBlock)
    {
        lockedWei = registry.lockedBalanceOf(address(this));
        maxGasPriceWei = registry.maxGasPriceOf(address(this));
        (pendingExitWei, exitReadyBlock) = registry.withdrawalOf(address(this));
    }

    function _sweep(address payable to) internal {
        uint256 amount = address(this).balance;
        if (amount == 0) return;
        (bool ok,) = to.call{value: amount}("");
        if (!ok) revert TransferFailed();
    }

    /// @dev Receives registry claims.
    receive() external payable {}
}
