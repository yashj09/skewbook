// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";

import {IPriceOracle} from "../interfaces/IPriceOracle.sol";

library PythStructs {
    struct Price {
        int64 price;
        uint64 conf;
        int32 expo;
        uint256 publishTime;
    }
}

interface IPyth {
    function getPriceNoOlderThan(bytes32 id, uint256 age) external view returns (PythStructs.Price memory price);
    function getPriceUnsafe(bytes32 id) external view returns (PythStructs.Price memory price);
}

/// @notice `IPriceOracle` adapter reading a Pyth pull feed and converting `(price, expo)` into Uniswap v4 Q64.96
/// raw token units (`sqrt(currency1 per currency0) * 2^96`).
/// @dev Set `invert = true` when the Pyth feed is quoted in currency0 per currency1 (e.g. ETH/USD when
/// currency0 is USDC and currency1 is WETH). Set `maxAge = 0` to delegate staleness solely to Charter's
/// `mandate.oracleMaxAge` via `OraclePriceLib.read`.
contract PythOracle is IPriceOracle {
    error InvalidConfig();
    error InvalidPrice(int64 price);
    error UnsupportedExponent(int256 netExp);

    uint256 internal constant Q128 = 1 << 128;
    uint256 internal constant Q192 = 1 << 192;

    IPyth public immutable pyth;
    bytes32 public immutable priceFeedId;
    uint8 public immutable decimals0;
    uint8 public immutable decimals1;
    bool public immutable invert;
    uint256 public immutable maxAge;

    constructor(
        IPyth pyth_,
        bytes32 priceFeedId_,
        uint8 decimals0_,
        uint8 decimals1_,
        bool invert_,
        uint256 maxAge_
    ) {
        if (address(pyth_) == address(0) || priceFeedId_ == bytes32(0) || decimals0_ > 36 || decimals1_ > 36) {
            revert InvalidConfig();
        }
        pyth = pyth_;
        priceFeedId = priceFeedId_;
        decimals0 = decimals0_;
        decimals1 = decimals1_;
        invert = invert_;
        maxAge = maxAge_;
    }

    function latestPrice() external view returns (uint160 sqrtPriceX96, uint48 updatedAt) {
        PythStructs.Price memory p =
            maxAge > 0 ? pyth.getPriceNoOlderThan(priceFeedId, maxAge) : pyth.getPriceUnsafe(priceFeedId);
        if (p.price <= 0) revert InvalidPrice(p.price);

        sqrtPriceX96 = _toSqrtPriceX96(uint256(uint64(p.price)), p.expo);
        updatedAt = SafeCast.toUint48(p.publishTime);
    }

    function _toSqrtPriceX96(uint256 price, int32 expo) private view returns (uint160) {
        int256 decDiff = int256(uint256(decimals1)) - int256(uint256(decimals0));
        int256 netExp = invert ? decDiff - int256(expo) : int256(expo) + decDiff;
        // 10^58 * int64_max (9.22e18) = 9.22e76 < type(uint256).max (1.15e77), preventing overflow.
        if (netExp < -58 || netExp > 58) revert UnsupportedExponent(netExp);

        uint256 factor = 10 ** uint256(netExp >= 0 ? netExp : -netExp);
        (uint256 num, uint256 den) = invert
            ? (netExp >= 0 ? (factor, price) : (1, price * factor))
            : (netExp >= 0 ? (price * factor, 1) : (price, factor));

        // Full Q192 scaling gives full precision up to 2^63 raw ratio; larger ratios drop to Q128 and shift by 32.
        if (num / den < (1 << 63)) {
            return SafeCast.toUint160(Math.sqrt(Math.mulDiv(num, Q192, den)));
        }
        return SafeCast.toUint160(Math.sqrt(Math.mulDiv(num, Q128, den)) << 32);
    }
}
