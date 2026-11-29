// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {IV4Quoter} from "@uniswap/v4-periphery/src/interfaces/IV4Quoter.sol";

import {ISkewBook} from "../src/interfaces/ISkewBook.sol";
import {CurveParams, QuoteResult} from "../src/libraries/ASMath.sol";
import {SkewBookFixture} from "./utils/SkewBookFixture.sol";

contract DirectLiquidityProbe is IUnlockCallback {
    IPoolManager public immutable pm;

    constructor(IPoolManager _pm) {
        pm = _pm;
    }

    function tryAdd(PoolKey calldata key) external {
        pm.unlock(abi.encode(key));
    }

    function unlockCallback(bytes calldata rawKey) external returns (bytes memory) {
        PoolKey memory key = abi.decode(rawKey, (PoolKey));
        pm.modifyLiquidity(
            key, ModifyLiquidityParams({tickLower: -60, tickUpper: 60, liquidityDelta: 1e18, salt: bytes32(0)}), ""
        );
        return "";
    }
}

contract SkewBookCoreTest is SkewBookFixture {
    function setUp() public {
        _setupSkewBookFixture();
    }

    function test_depositsAreProportional_lockDeadShares_andPreserveSkew() public {
        assertEq(hook.balanceOf(address(0)), hook.DEAD_SHARES(), "dead shares permanently locked");
        assertEq(hook.reserve0(), 50e18);
        assertEq(hook.reserve1(), 100_000e6);

        // Push pool off-balance first via swap (sell 4 WETH for USDC).
        _swap(true, -4e18, 0);
        int24 skewBefore = hook.getSnapshot().inventorySkewBps;
        assertGt(skewBefore, 0, "pool holds excess WETH");

        // Second LP supplies skewed amounts; hook pulls exact proportional ratio preserving skew!
        address lp2 = makeAddr("lp2");
        vm.startPrank(admin);
        weth.mint(lp2, 100e18);
        usdc.mint(lp2, 200_000e6);
        vm.stopPrank();

        vm.startPrank(lp2);
        weth.approve(address(hook), type(uint256).max);
        usdc.approve(address(hook), type(uint256).max);
        (uint256 used0, uint256 used1, uint256 shares) = hook.deposit(50e18, 200_000e6, 1, lp2);
        vm.stopPrank();

        assertGt(shares, 0);
        assertApproxEqRel(used0, 50e18, 1e14, "6-decimal USDC ratio rounds down within 1e-4");
        assertLe(used0, 50e18);
        assertLt(used1, 200_000e6, "proportional pull leaves unused USDC with depositor");
        assertApproxEqAbs(hook.getSnapshot().inventorySkewBps, skewBefore, 2, "deposit never alters skew");
    }

    function test_withdraw_worksEvenWhilePausedAndWithBrokenOracle() public {
        vm.prank(guardian);
        hook.pause(true);
        assertTrue(hook.paused());

        // Break/freeze oracle completely well past maxAge.
        oracle.freeze();
        vm.warp(block.timestamp + 10 days);

        uint256 shares = hook.balanceOf(lp);
        uint256 wethBefore = weth.balanceOf(lp);
        uint256 usdcBefore = usdc.balanceOf(lp);

        vm.prank(lp);
        (uint256 out0, uint256 out1) = hook.withdraw(shares, 0, 0, lp);

        assertGt(out0, 49.9e18);
        assertGt(out1, 99_900e6);
        assertEq(weth.balanceOf(lp) - wethBefore, out0);
        assertEq(usdc.balanceOf(lp) - usdcBefore, out1);
        assertEq(hook.balanceOf(lp), 0);
    }

    function test_asymmetricSkew_givesTakerDiscountToRebalanceAndDefendsToxicDirection() public {
        // Build substantial excess ETH inventory via two toxic ETH dumps.
        _swap(true, -8e18, 0);
        _swap(true, -8e18, 0);

        // Increase gamma toward aggressive edge of mandate with tight base spread to highlight skew discount.
        CurveParams memory agg = defaultParams;
        agg.gammaBps = 15_000;
        agg.baseSpreadBps = 5;
        agg.kappaBps = 2;
        agg.maxShiftBps = 300;
        vm.prank(curator);
        hook.tune(agg);

        (QuoteResult memory qDump,) = hook.previewSwap(true, -2e18);
        (QuoteResult memory qRebalance,) = hook.previewSwap(false, -4_000e6);

        assertGt(qDump.effectiveSpreadBps, int24(uint24(qDump.halfSpreadBps)), "selling more ETH pays surcharge");
        assertLt(qRebalance.effectiveSpreadBps, 0, "buying ETH pulls inventory toward balance at discount vs oracle");

        uint256 ethBefore = weth.balanceOf(trader);
        BalanceDelta delta = _swap(false, -4_000e6, qRebalance.amountOut);
        assertEq(uint256(int256(delta.amount0())), qRebalance.amountOut);
        assertEq(weth.balanceOf(trader) - ethBefore, qRebalance.amountOut);
        assertGt(qRebalance.amountOut, 2e18, "discounted buyer receives more than oracle spot 2 WETH");
    }

    function test_volatilityEwma_widensHalfSpreadOnTickJumpAndDecaysOnCalmClocks() public {
        uint64 sigmaCalm = hook.volState().sigmaBps;
        (QuoteResult memory qCalm,) = hook.previewSwap(true, -1e18);

        // Advance clock + jump oracle price ~3% (+300 ticks).
        vm.roll(block.number + 1);
        vm.warp(block.timestamp + 1);
        oracle.setTick(-200_011);

        _swap(true, -0.5e18, 0);
        uint64 sigmaVol = hook.volState().sigmaBps;
        assertGt(sigmaVol, sigmaCalm, "volatility EWMA jumps on tick displacement");

        (QuoteResult memory qVol,) = hook.previewSwap(true, -1e18);
        assertGt(qVol.halfSpreadBps, qCalm.halfSpreadBps, "wider half-spread protects LPs during volatility");

        // Wait many quiet blocks without price change -> EWMA decays cleanly.
        for (uint256 i = 0; i < 6; ++i) {
            vm.roll(block.number + 25);
            vm.warp(block.timestamp + 25);
            _swap(false, -100e6, 0);
        }
        assertLt(hook.volState().sigmaBps, sigmaVol, "volatility decays toward calm floor");
    }

    function test_oracleStale_fallsBackToTruncatedSkewOracleAndResistsFlashSpike() public {
        int24 initialTruncated = hook.getSnapshot().truncatedTick;

        // First test flash spike clamping on fresh oracle: jump +3,000 ticks in one block -> truncated clamps at +150.
        vm.warp(block.timestamp + 5);
        oracle.setTick(initialTruncated + 3_000);
        _swap(true, -0.5e18, 0);
        assertEq(hook.getSnapshot().truncatedTick, initialTruncated + 150, "truncated tick clamped at +maxStepTicks");

        // Now freeze oracle past `oracleMaxAge` (120s).
        oracle.freeze();
        vm.warp(block.timestamp + 200);

        ISkewBook.PoolSnapshot memory snap = hook.getSnapshot();
        assertFalse(snap.oracleLive);
        (QuoteResult memory qFallback, bool usedFallback) = hook.previewSwap(false, -2_000e6);
        assertTrue(usedFallback);
        assertGt(qFallback.amountOut, 0);

        BalanceDelta d = _swap(false, -2_000e6, qFallback.amountOut);
        assertEq(uint256(int256(d.amount0())), qFallback.amountOut, "swap executes cleanly on fallback TWAP");
    }

    function test_v4Quoter_matchesActualExecutionWeiForWei() public {
        (uint256 quotedOut,) = quoter.quoteExactInputSingle(
            IV4Quoter.QuoteExactSingleParams({poolKey: poolKey, zeroForOne: true, exactAmount: 2e18, hookData: ""})
        );
        BalanceDelta dIn = _swap(true, -int256(2e18), quotedOut);
        assertEq(uint256(int256(dIn.amount1())), quotedOut, "exact-input execution matches V4Quoter");

        (uint256 quotedIn,) = quoter.quoteExactOutputSingle(
            IV4Quoter.QuoteExactSingleParams({poolKey: poolKey, zeroForOne: false, exactAmount: 1e18, hookData: ""})
        );
        BalanceDelta dOut = _swap(false, int256(1e18), quotedIn);
        assertEq(uint256(int256(-dOut.amount1())), quotedIn, "exact-output execution matches V4Quoter");
    }

    function test_directPoolManagerModifyLiquidityReverts() public {
        DirectLiquidityProbe probe = new DirectLiquidityProbe(poolManager);
        vm.expectRevert();
        probe.tryAdd(poolKey);
    }
}
