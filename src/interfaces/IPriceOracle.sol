// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @notice External price feed for one currency pair, already expressed in the pool's own convention.
/// @dev Adapters (Pyth, RedStone) convert their wire format inside the adapter. Charter never sees
/// feed decimals, exponents or confidence intervals.
interface IPriceOracle {
    /// @return sqrtPriceX96 sqrt(currency1 per currency0) as a Q64.96, the same encoding as `slot0.sqrtPriceX96`
    /// @return updatedAt unix seconds of the observation behind the price
    function latestPrice() external view returns (uint160 sqrtPriceX96, uint48 updatedAt);
}
