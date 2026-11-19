// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

import {IPriceOracle} from "../../src/interfaces/IPriceOracle.sol";
import {OraclePrice, OraclePriceLib} from "../../src/libraries/OraclePrice.sol";
import {MockOracle} from "../../src/oracles/MockOracle.sol";

contract OraclePriceUnitTest is Test {
    uint32 internal constant MAX_AGE = 1 hours;

    MockOracle internal feed;

    function setUp() public {
        vm.warp(1_700_000_000);
        feed = new MockOracle(TickMath.getSqrtPriceAtTick(600));
    }

    function read(IPriceOracle oracle, uint32 maxAge) external view returns (uint160 sqrtPriceX96, int24 tick) {
        OraclePrice price = OraclePriceLib.read(oracle, maxAge);
        return (price.sqrtPriceX96(), price.tick());
    }

    function test_mockOracle_onlyItsDeployerMovesIt() public {
        assertEq(feed.owner(), address(this), "the deployer owns the mock");
        address stranger = makeAddr("stranger");
        vm.startPrank(stranger);
        vm.expectRevert(MockOracle.NotOwner.selector);
        feed.setTick(0);
        vm.expectRevert(MockOracle.NotOwner.selector);
        feed.setSqrtPriceX96(1 << 96);
        vm.expectRevert(MockOracle.NotOwner.selector);
        feed.freeze();
        vm.expectRevert(MockOracle.NotOwner.selector);
        feed.unfreeze();
        vm.stopPrank();
        (uint160 sqrtPriceX96,) = feed.latestPrice();
        assertEq(sqrtPriceX96, TickMath.getSqrtPriceAtTick(600), "nobody else moved the price");

        feed.setTick(0);
        (sqrtPriceX96,) = feed.latestPrice();
        assertEq(sqrtPriceX96, 1 << 96, "the deployer does");
    }

    function test_read_freshFeedPasses() public view {
        (uint160 sqrtPriceX96, int24 tick) = this.read(feed, MAX_AGE);
        assertEq(sqrtPriceX96, TickMath.getSqrtPriceAtTick(600), "the feed's price, unchanged");
        assertEq(tick, 600, "and its tick");
    }

    function test_read_feedExactlyMaxAgeOldPasses() public {
        feed.freeze();
        vm.warp(block.timestamp + MAX_AGE);
        this.read(feed, MAX_AGE);
    }

    function test_read_feedOneSecondPastMaxAgeReverts() public {
        feed.freeze();
        uint48 updatedAt = uint48(block.timestamp);
        vm.warp(block.timestamp + MAX_AGE + 1);
        vm.expectRevert(abi.encodeWithSelector(OraclePriceLib.StaleOracle.selector, updatedAt, MAX_AGE));
        this.read(feed, MAX_AGE);
    }

    function test_read_recoversWhenTheFeedUpdates() public {
        feed.freeze();
        vm.warp(block.timestamp + 1 days);
        vm.expectPartialRevert(OraclePriceLib.StaleOracle.selector);
        this.read(feed, MAX_AGE);

        feed.unfreeze();
        this.read(feed, MAX_AGE);
    }

    function test_read_rejectsPricesOutsideTheTickRange() public {
        feed.setSqrtPriceX96(TickMath.MIN_SQRT_PRICE - 1);
        vm.expectRevert(abi.encodeWithSelector(OraclePriceLib.InvalidOraclePrice.selector, TickMath.MIN_SQRT_PRICE - 1));
        this.read(feed, MAX_AGE);

        feed.setSqrtPriceX96(TickMath.MAX_SQRT_PRICE);
        vm.expectRevert(abi.encodeWithSelector(OraclePriceLib.InvalidOraclePrice.selector, TickMath.MAX_SQRT_PRICE));
        this.read(feed, MAX_AGE);

        feed.setSqrtPriceX96(TickMath.MIN_SQRT_PRICE);
        this.read(feed, MAX_AGE);
        feed.setSqrtPriceX96(TickMath.MAX_SQRT_PRICE - 1);
        this.read(feed, MAX_AGE);
    }
}
