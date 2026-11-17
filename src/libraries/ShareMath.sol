// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {SafeCast} from "@uniswap/v4-core/src/libraries/SafeCast.sol";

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
    using SafeCast for uint256;

    /// @dev Locked forever on the first deposit so supply can never return to a donation-inflatable state.
    uint256 internal constant DEAD_SHARES = 1e3;

    error DepositTooSmall();

    /// @notice Shares for the deposit that opens the vault, including `DEAD_SHARES`.
    /// @dev The first depositor sets the idle ratio; there is nothing to be proportional to yet.
    function seedShares(uint256 amount0, uint256 amount1) internal pure returns (uint256 shares) {
        shares = amount0 == 0 || amount1 == 0 ? Math.max(amount0, amount1) : Math.sqrt(amount0 * amount1);
        if (shares <= DEAD_SHARES) revert DepositTooSmall();
    }

    /// @notice The most shares whose `sliceIn` fits inside the caller's budget once the pool has charged
    /// for the slice's liquidity.
    /// @param h the holdings `sliceIn` will cut from
    /// @param position0 currency0 the pool charges to add `h.liquidity` at spot, rounded up as the pool rounds
    /// @param position1 currency1 likewise
    /// @dev Spot enters here only to size the request. The price paid is always `sliceIn`, in kind.
    function sharesForBudget(
        Holdings memory h,
        uint256 position0,
        uint256 position1,
        uint256 supply,
        uint256 amount0Max,
        uint256 amount1Max
    ) internal pure returns (uint256 shares) {
        shares = type(uint256).max;
        if (h.idle0 + position0 > 0) {
            shares = Math.min(shares, _sharesFor(h.idle0 + position0, position0, h.liquidity, supply, amount0Max));
        }
        if (h.idle1 + position1 > 0) {
            shares = Math.min(shares, _sharesFor(h.idle1 + position1, position1, h.liquidity, supply, amount1Max));
        }
        if (shares == type(uint256).max) shares = 0;
    }

    /// @dev The pull for one currency is at most `total * shares / supply` plus: 1 for the ceil on idle,
    /// and for the position, one extra unit of liquidity from its ceil (worth at most
    /// `ceil(position / liquidity)`) plus 1 for the pool's own round-up.
    function _sharesFor(uint256 total, uint256 position, uint128 liquidity, uint256 supply, uint256 budget)
        private
        pure
        returns (uint256)
    {
        uint256 shave = liquidity == 0 ? 1 : 2 + Math.ceilDiv(position, liquidity);
        if (budget <= shave) return 0;
        return FullMath.mulDiv(budget - shave, supply, total);
    }

    /// @notice What `shares` new shares must add. Rounds every component up (against the depositor).
    function sliceIn(Holdings memory h, uint256 supply, uint256 shares) internal pure returns (Slice memory) {
        return Slice({
            idle0: FullMath.mulDivRoundingUp(h.idle0, shares, supply),
            idle1: FullMath.mulDivRoundingUp(h.idle1, shares, supply),
            liquidity: FullMath.mulDivRoundingUp(h.liquidity, shares, supply).toUint128()
        });
    }

    /// @notice What burning `shares` takes out. Rounds every component down (against the withdrawer).
    function sliceOut(Holdings memory h, uint256 supply, uint256 shares) internal pure returns (Slice memory) {
        return Slice({
            idle0: FullMath.mulDiv(h.idle0, shares, supply),
            idle1: FullMath.mulDiv(h.idle1, shares, supply),
            liquidity: FullMath.mulDiv(h.liquidity, shares, supply).toUint128()
        });
    }
}
