// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

import {OraclePrice, OraclePriceLib} from "../../src/libraries/OraclePrice.sol";
import {Valuation} from "../../src/libraries/Valuation.sol";
import {IPyth, PythOracle, PythStructs} from "../../src/oracles/PythOracle.sol";

contract LocalMockPyth is IPyth {
    error StalePrice();

    mapping(bytes32 => PythStructs.Price) internal prices;

    function setPrice(bytes32 id, int64 price, uint64 conf, int32 expo, uint256 publishTime) external {
        prices[id] = PythStructs.Price({price: price, conf: conf, expo: expo, publishTime: publishTime});
    }

    function getPriceUnsafe(bytes32 id) external view returns (PythStructs.Price memory) {
        return prices[id];
    }

    function getPriceNoOlderThan(bytes32 id, uint256 age) external view returns (PythStructs.Price memory p) {
        p = prices[id];
        if (block.timestamp > p.publishTime + age) revert StalePrice();
    }
}

contract PythOracleUnitTest is Test {
    bytes32 internal constant ETH_USD = 0xff61491a931112ddf1bd8147cd1b641375f79f5825126d665480874634fd0ace;

    LocalMockPyth internal mockPyth;

    function setUp() public {
        vm.warp(1_700_000_000);
        mockPyth = new LocalMockPyth();
        // $2,000.00 ETH/USD at expo -8
        mockPyth.setPrice(ETH_USD, 200_000_000_000, 100_000, -8, block.timestamp);
    }

    function test_pyth_ethUsdc_18Over6Decimals() public {
        PythOracle oracle = new PythOracle(mockPyth, ETH_USD, 18, 6, false, 1 hours);
        OraclePrice price = OraclePriceLib.read(oracle, 1 hours);

        uint256 usdcOut = Valuation.quote(1e18, 0, price);
        assertApproxEqAbs(usdcOut, 2_000e6, 1, "1 ETH quotes to 2000 USDC within 1 wei");
    }

    function test_pyth_invertedUsdcEth_6Over18Decimals() public {
        PythOracle oracle = new PythOracle(mockPyth, ETH_USD, 6, 18, true, 1 hours);
        OraclePrice price = OraclePriceLib.read(oracle, 1 hours);

        uint256 ethOut = Valuation.quote(2_000e6, 0, price);
        assertApproxEqRel(ethOut, 1e18, 1e10, "2000 USDC quotes to ~1 ETH when inverted");
    }

    function test_pyth_equalDecimalsAndHighRatioBranch() public {
        PythOracle oracle = new PythOracle(mockPyth, ETH_USD, 18, 18, false, 1 hours);
        OraclePrice price = OraclePriceLib.read(oracle, 1 hours);
        assertApproxEqAbs(Valuation.quote(1e18, 0, price), 2_000e18, 1e10);

        // Ratio >= 2^63 hits the Q128 scaling fallback cleanly (1e22 USDC-wei per tiny unit, still inside TickMath bounds).
        PythOracle largeRatio = new PythOracle(mockPyth, ETH_USD, 24, 0, true, 1 hours);
        mockPyth.setPrice(ETH_USD, 1, 0, -2, block.timestamp); // price = 0.01 -> inv = 100 * 10^-24? No, 18,0 inverted with p=1e-2 -> 1e-16
        (uint160 sqrtPrice,) = largeRatio.latestPrice();
        // Actually use dec0=0, dec1=24, invert=false, p=2000e8 expo -8 -> ratio = 2000 * 1e24 ≈ 2e27 > 2^63.
        PythOracle highRatio = new PythOracle(mockPyth, ETH_USD, 0, 24, false, 0);
        mockPyth.setPrice(ETH_USD, 200_000_000_000, 0, -8, block.timestamp);
        (sqrtPrice,) = highRatio.latestPrice();
        assertGe(sqrtPrice, TickMath.MIN_SQRT_PRICE);
        assertLt(sqrtPrice, TickMath.MAX_SQRT_PRICE);
    }

    function test_pyth_enforcesMaxAgeOnPythOrCharterOracle() public {
        PythOracle pythGated = new PythOracle(mockPyth, ETH_USD, 18, 6, false, 60);
        PythOracle charterGated = new PythOracle(mockPyth, ETH_USD, 18, 6, false, 0);

        vm.warp(block.timestamp + 61);
        vm.expectRevert(LocalMockPyth.StalePrice.selector);
        pythGated.latestPrice();

        // When adapter maxAge == 0, Charter's OraclePriceLib owns staleness.
        uint48 updatedAt = uint48(block.timestamp - 61);
        vm.expectRevert(abi.encodeWithSelector(OraclePriceLib.StaleOracle.selector, updatedAt, uint32(60)));
        this.readThroughCharter(charterGated, 60);
    }

    function readThroughCharter(PythOracle oracle, uint32 maxAge) external view {
        OraclePriceLib.read(oracle, maxAge);
    }

    function test_pyth_rejectsInvalidPriceExponentAndConfig() public {
        PythOracle oracle = new PythOracle(mockPyth, ETH_USD, 18, 6, false, 0);

        mockPyth.setPrice(ETH_USD, 0, 0, -8, block.timestamp);
        vm.expectRevert(abi.encodeWithSelector(PythOracle.InvalidPrice.selector, int64(0)));
        oracle.latestPrice();

        mockPyth.setPrice(ETH_USD, -5, 0, -8, block.timestamp);
        vm.expectRevert(abi.encodeWithSelector(PythOracle.InvalidPrice.selector, int64(-5)));
        oracle.latestPrice();

        mockPyth.setPrice(ETH_USD, 100, 0, -80, block.timestamp);
        vm.expectRevert(abi.encodeWithSelector(PythOracle.UnsupportedExponent.selector, int256(-92)));
        oracle.latestPrice();

        vm.expectRevert(PythOracle.InvalidConfig.selector);
        new PythOracle(IPyth(address(0)), ETH_USD, 18, 6, false, 0);

        vm.expectRevert(PythOracle.InvalidConfig.selector);
        new PythOracle(mockPyth, bytes32(0), 18, 6, false, 0);

        vm.expectRevert(PythOracle.InvalidConfig.selector);
        new PythOracle(mockPyth, ETH_USD, 37, 6, false, 0);
    }
}
