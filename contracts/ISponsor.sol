// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title ISponsor — Pharos Atlantic native sponsorship interface
/// @notice Interface definition for Atlantic v0.19.0 sponsored transactions
///         (transaction type 0x53). The node builds a `PaymentContext` from
///         the signed transaction and calls `willPay` on the payer contract
///         before executing the sponsored calls. The function's selector is
///         0x1e0cf379.
/// @dev This file restates the protocol interface so SponsorGuard can be
///      built and tested standalone. It is an interface definition, not
///      policy logic: every sponsor on Atlantic must expose this exact ABI.
interface ISponsor {
    /// @notice One call inside a sponsored transaction.
    struct Call {
        address to;
        uint256 value;
        bytes data;
    }

    /// @notice The eight-field context the node hands to the payer.
    struct PaymentContext {
        uint256 chainId;
        address sender;
        uint64 nonce;
        uint64 gasLimit;
        uint256 maxFeePerGas;
        uint256 effectivePriorityFeePerGas;
        Call[] calls;
        bytes payerData;
    }

    /// @notice Decide whether this contract pays for the transaction in `ctx`.
    /// @dev Returning canonical `true` approves. Approval side effects persist
    ///      even when the sponsored call later reverts; returning `false`,
    ///      reverting, or running out of gas declines and rolls back every
    ///      write made inside the call.
    function willPay(PaymentContext calldata ctx) external returns (bool);
}

/// @title ISponsorRegistry — Atlantic SponsorRegistry interface
/// @notice The registry holds the native funds locked behind each payer and
///         enforces the per-payer gas-price cap and exit delay.
interface ISponsorRegistry {
    /// @notice Lock native funds for the caller itself.
    function lock() external payable;

    /// @notice Lock native funds for another sponsor contract.
    function lockFor(address sponsor) external payable;

    /// @notice Native balance currently locked for `sponsor`.
    function lockedBalanceOf(address sponsor) external view returns (uint256);

    /// @notice Set the caller's own gas-price cap. Raising it raises the
    ///         water level the locked balance must stay above.
    function setMaxGasPrice(uint256 maxGasPrice) external;

    /// @notice Gas-price cap recorded for `sponsor`.
    function maxGasPriceOf(address sponsor) external view returns (uint256);

    /// @notice Begin a full exit. `amount` must equal the whole locked
    ///         balance; sponsorship stops while an exit is pending.
    function withdraw(uint256 amount) external;

    /// @notice Claim a matured exit after the registry delay has passed.
    function claim() external;

    /// @notice Pending exit for `sponsor`: amount and the block it matures.
    function withdrawalOf(address sponsor) external view returns (uint256 amount, uint256 readyBlock);

    /// @notice Exit delay, in blocks.
    function getWithdrawDelayBlocks() external view returns (uint256);
}
