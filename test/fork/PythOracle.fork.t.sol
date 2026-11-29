// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";

import {OraclePrice, OraclePriceLib} from "../../src/libraries/OraclePrice.sol";
import {Valuation} from "../../src/libraries/Valuation.sol";
import {IPyth, PythOracle, PythStructs} from "../../src/oracles/PythOracle.sol";

/// @notice Exercises `PythOracle` against the live Pyth contract on Unichain Sepolia.
/// @dev Run with `forge test --match-path 'test/fork/*' --fork-url https://sepolia.unichain.org`.
/// Skips automatically in offline runs where Pyth has no code at the Unichain Sepolia address.
contract PythOracleForkTest is Test {
    address internal constant PYTH_UNICHAIN_SEPOLIA = 0x2880aB155794e7179c9eE2e38200202908C17B43;
    bytes32 internal constant ETH_USD_FEED_ID = 0xff61491a931112ddf1bd8147cd1b641375f79f5825126d665480874634fd0ace;

    function setUp() public {
        if (PYTH_UNICHAIN_SEPOLIA.code.length == 0) {
            vm.skip(true);
        }
    }

    function test_fork_pythAdapterQuotesLiveFeedAndGatesStaleness() public {
        IPyth pyth = IPyth(PYTH_UNICHAIN_SEPOLIA);
        PythStructs.Price memory raw = pyth.getPriceUnsafe(ETH_USD_FEED_ID);
        assertGt(raw.price, 0, "live Pyth ETH/USD price is positive");
        assertLt(raw.expo, 0, "ETH/USD uses negative decimal exponent");

        PythOracle hookGated = new PythOracle(pyth, ETH_USD_FEED_ID, 18, 6, false, 0);
        if (block.timestamp > raw.publishTime + 1 hours) {
            PythOracle pythGated = new PythOracle(pyth, ETH_USD_FEED_ID, 18, 6, false, 1 hours);
            vm.expectRevert();
            pythGated.latestPrice();

            vm.expectRevert(
                abi.encodeWithSelector(OraclePriceLib.StaleOracle.selector, uint48(raw.publishTime), uint32(1 hours))
            );
            this.readOracle(hookGated, 1 hours);
        }

        vm.warp(raw.publishTime + 60);
        PythOracle oracle = new PythOracle(pyth, ETH_USD_FEED_ID, 18, 6, false, 1 hours);
        OraclePrice price = OraclePriceLib.read(oracle, 1 hours);

        uint256 quoteUsdc = Valuation.quote(1e18, 0, price);
        int256 usdcExp = int256(raw.expo) + 6;
        uint256 expectedUsdc = usdcExp >= 0
            ? uint256(uint64(raw.price)) * (10 ** uint256(usdcExp))
            : uint256(uint64(raw.price)) / (10 ** uint256(-usdcExp));
        assertApproxEqAbs(quoteUsdc, expectedUsdc, 2, "sqrtPriceX96 reproduces Pyth ETH/USD to micro-USDC");
        assertGt(quoteUsdc, 100e6, "ETH > $100");
        assertLt(quoteUsdc, 100_000e6, "ETH < $100,000");
    }

    function readOracle(PythOracle oracle, uint32 maxAge) external view returns (OraclePrice) {
        return OraclePriceLib.read(oracle, maxAge);
    }
}
