// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title GuardedCheckIn
/// @notice A deliberately small application used to prove SponsorGuard end
///         to end: users check in, and every check-in is a call that a
///         sponsor can pay for under SponsorGuard policy. The application
///         itself holds no sponsorship logic; all protection lives in the
///         guard, which is the point of the demonstration.
contract GuardedCheckIn {
    /// @notice How many times each address has checked in.
    mapping(address => uint256) public checkIns;

    /// @notice Total check-ins per epoch-like bucket chosen by the caller.
    /// @dev The argument exists so sponsored calls carry a realistic payload
    ///      and so a zero argument can act as a revert probe in tests.
    event CheckedIn(address indexed user, uint256 count, uint256 note);

    error ZeroNote();

    /// @notice Record a check-in for the caller.
    /// @param note A caller-supplied note value. Zero reverts, which makes
    ///        this function double as an approved-then-reverted probe: the
    ///        sponsor has already reserved budget when the revert happens.
    function checkIn(uint256 note) external returns (uint256 count) {
        if (note == 0) revert ZeroNote();
        count = ++checkIns[msg.sender];
        emit CheckedIn(msg.sender, count, note);
    }

    /// @notice A second, trivially cheap entry point. It exists so policies
    ///         can demonstrate that budgets and quotas are tracked per
    ///         function selector, not only per user.
    function ping() external pure returns (uint256) {
        return 1;
    }
}
