// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

import {IPriceOracle} from "../interfaces/IPriceOracle.sol";

/// @notice A sqrtPriceX96 that came from the external oracle and passed its staleness and range checks.
/// @dev Everything that puts a value on the vault (`Valuation`, `ParLite`, the swap-leg loss bound) takes
/// this type and nothing else, so pricing shares or pay off pool spot does not type-check. The only
/// `OraclePrice.wrap` in `src/` is in `read` below; keep it that way.
type OraclePrice is uint160;

using OraclePriceLib for OraclePrice global;

library OraclePriceLib {
    error StaleOracle(uint48 updatedAt, uint32 maxAge);
    error InvalidOraclePrice(uint160 sqrtPriceX96);

    function read(IPriceOracle oracle, uint32 maxAge) internal view returns (OraclePrice) {
        (uint160 sqrtPriceX96_, uint48 updatedAt) = oracle.latestPrice();
        if (block.timestamp > uint256(updatedAt) + maxAge) revert StaleOracle(updatedAt, maxAge);
        if (sqrtPriceX96_ < TickMath.MIN_SQRT_PRICE || sqrtPriceX96_ >= TickMath.MAX_SQRT_PRICE) {
            revert InvalidOraclePrice(sqrtPriceX96_);
        }
        return OraclePrice.wrap(sqrtPriceX96_);
    }

    function tryRead(IPriceOracle oracle, uint32 maxAge) internal view returns (bool ok, OraclePrice price) {
        if (address(oracle) == address(0)) return (false, OraclePrice.wrap(0));
        try oracle.latestPrice() returns (uint160 sqrtPriceX96_, uint48 updatedAt) {
            if (block.timestamp > uint256(updatedAt) + maxAge) return (false, OraclePrice.wrap(0));
            if (sqrtPriceX96_ < TickMath.MIN_SQRT_PRICE || sqrtPriceX96_ >= TickMath.MAX_SQRT_PRICE) {
                return (false, OraclePrice.wrap(0));
            }
            return (true, OraclePrice.wrap(sqrtPriceX96_));
        } catch {
            return (false, OraclePrice.wrap(0));
        }
    }

    function sqrtPriceX96(OraclePrice price) internal pure returns (uint160) {
        return OraclePrice.unwrap(price);
    }

    function tick(OraclePrice price) internal pure returns (int24) {
        return TickMath.getTickAtSqrtPrice(OraclePrice.unwrap(price));
    }
}
