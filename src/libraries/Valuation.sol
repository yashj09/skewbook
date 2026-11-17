// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {NotImplemented} from "../NotImplemented.sol";
import {OraclePrice} from "./OraclePrice.sol";
import {Holdings} from "./ShareMath.sol";

/// @notice Value in currency1 units at the oracle price. NAV, the HODL benchmark and the swap-leg loss
/// bound all go through `quote`, so the three can never disagree about what a token is worth.
library Valuation {
    /// @notice amount0 * price + amount1.
    function quote(uint256 amount0, uint256 amount1, OraclePrice price) internal pure returns (uint256) {
        // TODO: amount1 + mulDiv(mulDiv(amount0, sqrtP, 2^96), sqrtP, 2^96), rounding down
        revert NotImplemented();
    }

    /// @notice Token amounts behind `h` if the pool sat at the oracle price.
    /// @dev The position is re-priced at the oracle, not read at spot. `settleEpoch` is permissionless, so a
    /// caller who pushes spot first must not move NAV; with this the push changes nothing we read.
    function amountsAt(Holdings memory h, OraclePrice price) internal pure returns (uint256 amount0, uint256 amount1) {
        // TODO: LiquidityAmounts.getAmountsForLiquidity(price, sqrt(tickLower), sqrt(tickUpper), h.liquidity) + idle
        revert NotImplemented();
    }

    function nav(Holdings memory h, OraclePrice price) internal pure returns (uint256) {
        (uint256 amount0, uint256 amount1) = amountsAt(h, price);
        return quote(amount0, amount1, price);
    }
}
