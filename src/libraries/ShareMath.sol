// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {NotImplemented} from "../NotImplemented.sol";

/// @notice Everything the vault owns: idle ERC-6909 claims in the PoolManager plus its single position.
/// @dev Never stored. `Charter.holdings()` reads both from the PoolManager. Tokens sent to the hook's own
/// address are not holdings, so a donation cannot move what a share is worth.
struct Holdings {
    uint256 idle0;
    uint256 idle1;
    uint128 liquidity;
    int24 tickLower;
    int24 tickUpper;
}

/// @notice A pro-rata part of `Holdings`: what one batch of shares puts in or takes out.
struct Slice {
    uint256 idle0;
    uint256 idle1;
    uint128 liquidity;
}

/// @notice Share accounting. Shares are a claim on a fraction of each component of `Holdings`, so minting
/// and burning never needs a price.
/// @dev This file imports no price type on purpose. A depositor pays `shares / supply` of the idle balances
/// and of the position's liquidity in kind; whatever spot is, the amounts the pool charges for that
/// liquidity are the amounts the existing LPs hold for theirs (the Gamma 2024 class has no input to push).
library ShareMath {
    /// @dev Locked forever on the first deposit so supply can never return to a donation-inflatable state.
    uint256 internal constant DEAD_SHARES = 1e3;

    error DepositTooSmall();

    /// @notice Shares for the deposit that opens the vault, including `DEAD_SHARES`.
    /// @dev The first depositor sets the idle ratio; there is nothing to be proportional to yet.
    function seedShares(uint256 amount0, uint256 amount1) internal pure returns (uint256 shares) {
        // TODO: shares = sqrt(amount0 * amount1), falling back to max(amount0, amount1) for a single-sided seed
        // TODO: revert DepositTooSmall unless shares > DEAD_SHARES
        revert NotImplemented();
    }

    /// @notice The most shares whose `sliceIn` fits inside the caller's budget.
    /// @param total0 idle0 plus the position's currency0 at pool spot (sizing only, see below)
    /// @param total1 idle1 plus the position's currency1 at pool spot
    /// @dev Spot enters here only to size the request. The price paid is always `sliceIn`, in kind.
    function sharesForBudget(uint256 total0, uint256 total1, uint256 supply, uint256 amount0Max, uint256 amount1Max)
        internal
        pure
        returns (uint256 shares)
    {
        // TODO: shares = min over the sides with total_i > 0 of floor(amount_iMax * supply / total_i)
        // TODO: shave for the two ceil roundings in sliceIn (idle and liquidity) so the pull never exceeds the budget
        revert NotImplemented();
    }

    /// @notice What `shares` new shares must add. Rounds every component up (against the depositor).
    function sliceIn(Holdings memory h, uint256 supply, uint256 shares) internal pure returns (Slice memory) {
        // TODO: each component = ceil(component * shares / supply)
        revert NotImplemented();
    }

    /// @notice What burning `shares` takes out. Rounds every component down (against the withdrawer).
    function sliceOut(Holdings memory h, uint256 supply, uint256 shares) internal pure returns (Slice memory) {
        // TODO: each component = floor(component * shares / supply)
        revert NotImplemented();
    }
}
