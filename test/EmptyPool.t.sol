// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "forge-std/interfaces/IERC20.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";

import {Charter} from "../src/Charter.sol";
import {SwapLeg} from "../src/interfaces/ICharter.sol";
import {Mandate, MandateLib} from "../src/libraries/MandateLib.sol";

import {CharterFixture} from "./utils/CharterFixture.sol";
import {PriceMover} from "./utils/PriceMover.sol";

/// @notice A curator that is a contract, so it can move spot and rebalance in one transaction.
contract CuratorBot is PriceMover {
    Charter public charter;

    constructor(IPoolManager manager_) PriceMover(manager_) {}

    function bind(Charter charter_) external {
        charter = charter_;
    }

    function rebalance(int24 tickLower, int24 tickUpper) external {
        charter.rebalance(tickLower, tickUpper, SwapLeg({zeroForOne: false, amountIn: 0}));
    }

    /// @notice Move spot to `tick`, then rebalance, in this one transaction.
    function nudgeAndRebalance(int24 tick, int24 tickLower, int24 tickUpper) external {
        moveTo(charter.poolKey(), tick);
        charter.rebalance(tickLower, tickUpper, SwapLeg({zeroForOne: false, amountIn: 0}));
    }
}

/// @notice With no liquidity at spot (everything idle, or the position out of range) a swap is free and
/// carries no price: the trail does not follow it, and a rebalance is gated on the feed alone. A griefer
/// who parks spot off the feed at the end of every block costs the curator one free nudge inside the
/// rebalance's own transaction, and leaves nothing behind once they stop.
/// @dev Regression tests for the review's free rebalance DoS (reviewer B). Each of B's PoCs kept every
/// rebalance reverting for free; here the same grief fails to block the curator.
contract EmptyPoolTest is CharterFixture {
    CuratorBot internal bot;
    PriceMover internal griefer;

    function setUp() public override {
        super.setUp();
        bot = new CuratorBot(poolManager);
        Mandate memory m = _defaultMandate();
        m.curator = address(bot);
        charter = _deployCharter(m, 0x5555);
        charterKey = charter.poolKey();
        bot.bind(charter);
        _approveCharter(alice);
        _approveCharter(address(this));

        griefer = new PriceMover(poolManager);
        IERC20(Currency.unwrap(currency0)).transfer(address(griefer), 10_000e18);
        IERC20(Currency.unwrap(currency1)).transfer(address(griefer), 10_000e18);
    }

    function _nextBlock() internal {
        vm.roll(block.number + 1);
        vm.warp(block.timestamp + 12);
    }

    /// Reviewer B, PoC 2: after `pullToIdle`, a stranger parks spot near tick 300 as the last trade of
    /// every block. It alternates 300 and 310 so each block's first swap starts at the parked price, which a
    /// trail that followed free swaps would record.
    function test_emptyPool_freeGriefAfterPullToIdle_doesNotBlockTheCuratorOrDragTheTrail() public {
        _fundVault();
        bot.rebalance(-600, 600);
        vm.prank(guardian);
        charter.pullToIdle();
        _afterCooldown();
        uint256 grieferBefore = _walletValue(address(griefer));

        for (uint256 i; i < 5; i++) {
            griefer.moveTo(charterKey, i % 2 == 0 ? int24(300) : int24(310));
            _nextBlock();
            vm.expectPartialRevert(MandateLib.OracleDeviation.selector);
            bot.rebalance(-600, 600);
        }
        assertEq(_walletValue(address(griefer)), grieferBefore, "the grief is free");

        bot.nudgeAndRebalance(0, -600, 600);
        assertEq(charter.epoch().rebalances, 2, "a nudge back and a rebalance in one transaction go through");
        assertGt(charter.holdings().liquidity, 0, "and the claims are back in the pool");

        // With liquidity back at spot every gate applies again. Had the free pushes dragged the truncated
        // tick toward 300, this would revert OracleDeviation against it.
        _afterCooldown();
        bot.rebalance(-600, 600);
        assertEq(charter.epoch().rebalances, 3, "the trail never followed the free pushes");
    }

    /// Reviewer B, PoC 2b: the position is out of range after an honest market move, which is when the
    /// curator needs to rebalance, and a stranger parks spot at tick 400 every block.
    function test_emptyPool_freeGriefWhileOutOfRange_doesNotBlockTheCurator() public {
        _fundVault();
        bot.rebalance(-60, 60);
        _afterCooldown();
        oracle.setTick(90);
        griefer.moveTo(charterKey, 90);
        assertEq(_spotTick(), 90, "the market took spot through the range and out of it");
        _nextBlock();
        uint256 grieferBefore = _walletValue(address(griefer));

        for (uint256 i; i < 5; i++) {
            griefer.moveTo(charterKey, i % 2 == 0 ? int24(400) : int24(410));
            _nextBlock();
            vm.expectPartialRevert(MandateLib.OracleDeviation.selector);
            bot.rebalance(60, 180);
        }
        assertEq(_walletValue(address(griefer)), grieferBefore, "the grief is free");

        bot.nudgeAndRebalance(91, 60, 180);
        assertEq(charter.epoch().rebalances, 2, "the first nudge-and-rebalance goes through");
        assertEq(charter.holdings().tickLower, 60, "onto the new range");
    }

    /// The market moves far past the range while nothing is in range, so no swap moves the trail and the
    /// truncated tick stays where the vault last had liquidity. The curator's rebalance at the new price,
    /// on the feed, is not held to that stale tick.
    function test_emptyPool_staleTruncatedTickDoesNotStrandAnOutOfRangeVault() public {
        _fundVault();
        bot.rebalance(-60, 60);
        _afterCooldown();
        oracle.setTick(600);
        griefer.moveTo(charterKey, 600);
        for (uint256 i; i < 5; i++) {
            _nextBlock();
            griefer.moveTo(charterKey, i % 2 == 0 ? int24(610) : int24(600));
        }
        _nextBlock();

        // The vault sold all its currency0 on the way up, so the new range sits just below spot.
        bot.rebalance(480, 600);
        assertEq(charter.epoch().rebalances, 2, "the curator follows the market");
        assertGt(charter.holdings().liquidity, 0, "and redeploys its currency1 at the new price");
    }

    /// The feed gate still binds with nothing in range: a nudge that stops outside it is refused.
    function test_emptyPool_feedGateStillBinds() public {
        _fundVault();
        bot.rebalance(-600, 600);
        vm.prank(guardian);
        charter.pullToIdle();
        _afterCooldown();

        vm.expectPartialRevert(MandateLib.OracleDeviation.selector);
        bot.nudgeAndRebalance(101, -600, 600);
        bot.nudgeAndRebalance(100, -600, 600);
        assertEq(charter.epoch().rebalances, 2, "the edge of the gate passes");
    }

    /// Reviewer B, PoC 2b control: nobody griefs, and the same rebalance goes through.
    function test_emptyPool_outOfRangeRebalanceWithNoGrief() public {
        _fundVault();
        bot.rebalance(-60, 60);
        _afterCooldown();
        oracle.setTick(90);
        griefer.moveTo(charterKey, 90);
        _nextBlock();
        _nextBlock();
        bot.rebalance(60, 180);
        assertEq(charter.epoch().rebalances, 2);
    }
}
