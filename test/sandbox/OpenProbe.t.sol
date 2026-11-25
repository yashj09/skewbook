// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";

import {OpenProbe} from "../../script/demo/sandbox/OpenProbe.sol";
import {ICharter} from "../../src/interfaces/ICharter.sol";
import {MandateLib} from "../../src/libraries/MandateLib.sol";
import {EpochState} from "../../src/libraries/ParLite.sol";

import {PriceMover} from "../utils/PriceMover.sol";
import {CharterFixture} from "../utils/CharterFixture.sol";

/// @notice The probe's callers hold no tokens and have approved nothing.
contract OpenProbeTest is CharterFixture {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    OpenProbe internal probe;
    address internal judge = makeAddr("judge");

    function setUp() public override {
        super.setUp();
        probe = new OpenProbe(poolManager);
        _fundVault();
    }

    function test_pushThenDeposit_pastTheFeed_revertsAndLeavesSpotUntouched() public {
        bytes32 slot0Before = _slot0();
        uint256 sharesBefore = charter.totalShares();

        vm.expectPartialRevert(MandateLib.OracleDeviation.selector);
        vm.prank(judge);
        probe.pushThenDeposit(ICharter(address(charter)), 150, 10e18, 10e18);

        assertEq(_slot0(), slot0Before, "the refused push did not move the pool");
        assertEq(charter.totalShares(), sharesBefore, "no shares were minted");
    }

    function test_pushThenDeposit_withinTheFeed_depositsAndRestoresSpot() public {
        (uint160 sqrtBefore, int24 tickBefore,,) = poolManager.getSlot0(charterKey.toId());

        vm.prank(judge);
        (uint256 shares, uint256 amount0, uint256 amount1) =
            probe.pushThenDeposit(ICharter(address(charter)), 60, 10e18, 10e18);

        (uint160 sqrtAfter, int24 tickAfter,,) = poolManager.getSlot0(charterKey.toId());
        assertEq(sqrtAfter, sqrtBefore, "spot is back at the exact price it started at");
        assertEq(tickAfter, tickBefore, "and the same tick");
        assertGt(shares, 0, "the deposit inside the feed gate went through");
        assertEq(_shares(judge), shares, "to the caller, who held no tokens");
        assertLe(amount0, 10e18, "within the token0 budget");
        assertLe(amount1, 10e18, "within the token1 budget");
    }

    function test_faucet_mintsBothTokens_cappedAtTenThousand() public {
        MockERC20 t0 = MockERC20(Currency.unwrap(currency0));
        MockERC20 t1 = MockERC20(Currency.unwrap(currency1));

        probe.faucet(t0, t1, judge, 25e18);
        assertEq(t0.balanceOf(judge), 25e18, "token0 below the cap is minted in full");
        assertEq(t1.balanceOf(judge), 25e18, "token1 below the cap is minted in full");

        address greedy = makeAddr("greedy");
        probe.faucet(t0, t1, greedy, 1_000_000e18);
        assertEq(t0.balanceOf(greedy), 10_000e18, "token0 is capped");
        assertEq(t1.balanceOf(greedy), 10_000e18, "token1 is capped");
    }

    function test_churn_raisesEpochFees_andReturnsSpot() public {
        // A touch of the position books what it has earned so far: nothing yet.
        vm.prank(alice);
        charter.deposit(1e18, 1e18, 0, alice);
        EpochState memory before = charter.epoch();
        bytes32 slot0Before = _slot0();

        vm.prank(judge);
        probe.churn(ICharter(address(charter)), 60, 3);
        assertEq(_slot0(), slot0Before, "spot ends where it started");

        vm.prank(alice);
        charter.deposit(1e18, 1e18, 0, alice);
        EpochState memory afterChurn = charter.epoch();
        assertGt(afterChurn.fees0, before.fees0, "the vault earned token0 fees on the way back");
        assertGt(afterChurn.fees1, before.fees1, "and token1 fees on the way out");
    }

    /// @dev A swap down that stops exactly on a tick the pool steps to leaves it reporting the tick below.
    function test_churn_restoresTheTick_whenSpotWasLeftFromAbove() public {
        PriceMover mover = new PriceMover(poolManager);
        MockERC20(Currency.unwrap(currency0)).mint(address(mover), 100e18);
        MockERC20(Currency.unwrap(currency1)).mint(address(mover), 100e18);
        mover.moveTo(charterKey, 60);
        mover.moveTo(charterKey, 0);
        (uint160 sqrtPriceX96, int24 tick,,) = poolManager.getSlot0(charterKey.toId());
        assertEq(sqrtPriceX96, TickMath.getSqrtPriceAtTick(0), "spot sits exactly on tick 0's price");
        assertEq(tick, -1, "reported as the tick below");
        bytes32 slot0Before = _slot0();

        vm.prank(judge);
        probe.churn(ICharter(address(charter)), -40, 2);
        assertEq(_slot0(), slot0Before, "down and back");
        vm.prank(judge);
        probe.churn(ICharter(address(charter)), 90, 2);
        assertEq(_slot0(), slot0Before, "up and back");
    }

    function test_churn_zeroRounds_isANoOp() public {
        bytes32 slot0Before = _slot0();
        probe.churn(ICharter(address(charter)), 60, 0);
        assertEq(_slot0(), slot0Before);
    }

    function _slot0() internal view returns (bytes32) {
        (uint160 sqrtPriceX96, int24 tick, uint24 protocolFee, uint24 lpFee) = poolManager.getSlot0(charterKey.toId());
        return keccak256(abi.encode(sqrtPriceX96, tick, protocolFee, lpFee));
    }
}
