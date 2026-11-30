// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {TransientStateLibrary} from "@uniswap/v4-core/src/libraries/TransientStateLibrary.sol";

import {ASMath, CurveParams, QuoteResult} from "../../src/libraries/ASMath.sol";
import {CuratorMandateLib} from "../../src/libraries/CuratorMandateLib.sol";
import {OraclePrice} from "../../src/libraries/OraclePrice.sol";
import {SkewBookFixture} from "../utils/SkewBookFixture.sol";
import {SkewBookHandler} from "./SkewBookHandler.sol";

contract SkewBookInvariantsTest is SkewBookFixture {
    using TransientStateLibrary for *;

    SkewBookHandler internal handler;

    function setUp() public {
        _setupSkewBookFixture();

        address[] memory lps = new address[](3);
        lps[0] = lp;
        lps[1] = makeAddr("lp2");
        lps[2] = makeAddr("lp3");

        address[] memory traders = new address[](2);
        traders[0] = trader;
        traders[1] = makeAddr("trader2");

        handler = new SkewBookHandler(
            hook, router, oracle, weth, usdc, admin, curator, guardian, lps, traders
        );

        targetContract(address(handler));

        bytes4[] memory selectors = new bytes4[](7);
        selectors[0] = SkewBookHandler.deposit.selector;
        selectors[1] = SkewBookHandler.withdraw.selector;
        selectors[2] = SkewBookHandler.swapExactIn.selector;
        selectors[3] = SkewBookHandler.swapExactOut.selector;
        selectors[4] = SkewBookHandler.tuneCurator.selector;
        selectors[5] = SkewBookHandler.guardianOrAdminAction.selector;
        selectors[6] = SkewBookHandler.advanceClockAndOracle.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }

    /// @notice PoolManager ERC-6909 claims held by SkewBook always fully cover tracked reserves.
    function invariant_claimsAlwaysBackReservesAndDeadSharesLocked() public view {
        uint256 claim0 = poolManager.balanceOf(address(hook), poolKey.currency0.toId());
        uint256 claim1 = poolManager.balanceOf(address(hook), poolKey.currency1.toId());

        assertGe(claim0, hook.reserve0(), "ERC-6909 claim0 must cover reserve0");
        assertGe(claim1, hook.reserve1(), "ERC-6909 claim1 must cover reserve1");
        assertGt(hook.reserve0(), 0, "reserve0 never drained to zero");
        assertGt(hook.reserve1(), 0, "reserve1 never drained to zero");
        assertEq(hook.balanceOf(address(0)), hook.DEAD_SHARES(), "dead shares permanently locked");
        assertGe(hook.totalSupply(), hook.DEAD_SHARES());
    }

    /// @notice Total share supply always equals the exact sum of tracked LP balances + dead shares.
    function invariant_sharesConservedAcrossLps() public view {
        uint256 sum = hook.DEAD_SHARES();
        uint256 count = handler.lpCount();
        for (uint256 i = 0; i < count; ++i) {
            sum += hook.balanceOf(handler.lpActors(i));
        }
        assertEq(sum, hook.totalSupply(), "share accounting conservation violated");
    }

    /// @notice Curator and guardian actions can never move active parameters outside the timelocked mandate.
    function invariant_activeParamsAlwaysWithinMandate() public view {
        CuratorMandateLib.checkParams(hook.mandate(), hook.curveParams());
    }

    /// @notice Realized volatility state always remains clamped inside safe EWMA bounds.
    function invariant_volatilityAlwaysClamped() public view {
        uint64 sigma = hook.volState().sigmaBps;
        assertGe(sigma, ASMath.MIN_VOL_BPS, "sigma below floor");
        assertLe(sigma, ASMath.MAX_VOL_BPS, "sigma above ceiling");
    }

    /// @notice No dangling nonzero deltas ever persist on PoolManager between transactions.
    function invariant_poolManagerNoDanglingDeltas() public view {
        assertEq(poolManager.getNonzeroDeltaCount(), 0, "non-zero delta left open");
    }

    /// @notice Round-trip swap property at current state never extracts positive value under constant oracle.
    function invariant_noImmediateRoundTripDrainAtCurrentState() public view {
        if (hook.paused()) return;
        uint256 r0 = hook.reserve0();
        uint256 r1 = hook.reserve1();
        uint256 testIn = r0 / 2_000;
        if (testIn == 0) return;

        try hook.previewSwap(true, -int256(testIn)) returns (QuoteResult memory q1, bool) {
            if (q1.amountOut == 0) return;
            uint160 sqrtP = hook.getSnapshot().oracleSqrtPriceX96;
            try this.quoteAt(
                r0 + q1.amountIn,
                r1 - q1.amountOut,
                sqrtP,
                hook.curveParams(),
                hook.volState().sigmaBps,
                false,
                -int256(q1.amountOut)
            ) returns (QuoteResult memory q2) {
                assertLe(q2.amountOut, q1.amountIn + 2, "round-trip extracted value from hook");
            } catch {}
        } catch {}
    }

    function quoteAt(
        uint256 r0,
        uint256 r1,
        uint160 sqrtP,
        CurveParams memory params,
        uint64 sigmaBps,
        bool zeroForOne,
        int256 amountSpecified
    ) external pure returns (QuoteResult memory) {
        return ASMath.quoteSwap(r0, r1, OraclePrice.wrap(sqrtP), params, sigmaBps, zeroForOne, amountSpecified);
    }
}
