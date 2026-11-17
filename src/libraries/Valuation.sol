// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

import {OraclePrice} from "./OraclePrice.sol";
import {Holdings} from "./ShareMath.sol";

/// @notice Value in currency1 units at the oracle price. NAV, the HODL benchmark and the swap-leg loss
/// bound all go through `quote`, so the three can never disagree about what a token is worth.
/// @dev Everything rounds down: the value feeds the performance fee, and an overstated NAV pays the
/// curator for wei that do not exist.
library Valuation {
    /// @notice amount0 * price + amount1.
    function quote(uint256 amount0, uint256 amount1, OraclePrice price) internal pure returns (uint256) {
        uint256 sqrtP = price.sqrtPriceX96();
        // sqrtP^2 fits in 256 bits only below 2^128; above it, drop 64 bits first and round twice.
        uint256 value0 = sqrtP <= type(uint128).max
            ? FullMath.mulDiv(amount0, sqrtP * sqrtP, 1 << 192)
            : FullMath.mulDiv(amount0, FullMath.mulDiv(sqrtP, sqrtP, 1 << 64), 1 << 128);
        return amount1 + value0;
    }

    /// @notice Token amounts behind `h` if the pool sat at the oracle price.
    /// @dev The position is re-priced at the oracle, not read at spot. `settleEpoch` is permissionless, so a
    /// caller who pushes spot first must not move NAV; with this the push changes nothing we read.
    function amountsAt(Holdings memory h, OraclePrice price) internal pure returns (uint256 amount0, uint256 amount1) {
        amount0 = h.idle0;
        amount1 = h.idle1;
        if (h.liquidity == 0) return (amount0, amount1);

        uint160 sqrtP = price.sqrtPriceX96();
        uint160 sqrtLower = TickMath.getSqrtPriceAtTick(h.tickLower);
        uint160 sqrtUpper = TickMath.getSqrtPriceAtTick(h.tickUpper);
        if (sqrtP <= sqrtLower) {
            amount0 += SqrtPriceMath.getAmount0Delta(sqrtLower, sqrtUpper, h.liquidity, false);
        } else if (sqrtP < sqrtUpper) {
            amount0 += SqrtPriceMath.getAmount0Delta(sqrtP, sqrtUpper, h.liquidity, false);
            amount1 += SqrtPriceMath.getAmount1Delta(sqrtLower, sqrtP, h.liquidity, false);
        } else {
            amount1 += SqrtPriceMath.getAmount1Delta(sqrtLower, sqrtUpper, h.liquidity, false);
        }
    }

    function nav(Holdings memory h, OraclePrice price) internal pure returns (uint256) {
        (uint256 amount0, uint256 amount1) = amountsAt(h, price);
        return quote(amount0, amount1, price);
    }
}
