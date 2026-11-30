// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {CommonBase} from "forge-std/Base.sol";
import {StdUtils} from "forge-std/StdUtils.sol";
import {StdCheats} from "forge-std/StdCheats.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

import {DemoToken} from "../../src/DemoToken.sol";
import {SkewBook} from "../../src/SkewBook.sol";
import {SkewBookRouter} from "../../src/SkewBookRouter.sol";
import {ISkewBook} from "../../src/interfaces/ISkewBook.sol";
import {ASMath, CurveParams, QuoteResult} from "../../src/libraries/ASMath.sol";
import {MockOracle} from "../../src/oracles/MockOracle.sol";

/// @notice Stateful fuzzer handler exercising all SkewBook actions across multiple actors and oracle regimes.
contract SkewBookHandler is CommonBase, StdCheats, StdUtils {
    SkewBook public immutable hook;
    SkewBookRouter public immutable router;
    MockOracle public immutable oracle;
    DemoToken public immutable weth;
    DemoToken public immutable usdc;
    address public immutable admin;
    address public immutable curator;
    address public immutable guardian;

    PoolKey internal _poolKey;
    address[] public lpActors;
    address[] public traderActors;

    uint256 public ghost_deposits;
    uint256 public ghost_withdraws;
    uint256 public ghost_swaps;
    uint256 public ghost_tunes;
    bool public oracleFrozen;

    constructor(
        SkewBook _hook,
        SkewBookRouter _router,
        MockOracle _oracle,
        DemoToken _weth,
        DemoToken _usdc,
        address _admin,
        address _curator,
        address _guardian,
        address[] memory _lps,
        address[] memory _traders
    ) {
        hook = _hook;
        router = _router;
        oracle = _oracle;
        weth = _weth;
        usdc = _usdc;
        admin = _admin;
        curator = _curator;
        guardian = _guardian;
        _poolKey = _hook.poolKey();

        for (uint256 i = 0; i < _lps.length; ++i) {
            lpActors.push(_lps[i]);
        }
        for (uint256 i = 0; i < _traders.length; ++i) {
            traderActors.push(_traders[i]);
        }
    }

    function lpCount() external view returns (uint256) {
        return lpActors.length;
    }

    function deposit(uint256 actorSeed, uint256 raw0, uint256 raw1) external {
        if (hook.paused()) return;
        address actor = lpActors[actorSeed % lpActors.length];
        uint256 amt0 = bound(raw0, 0.05e18, 20e18);
        uint256 amt1 = bound(raw1, 100e6, 40_000e6);

        vm.startPrank(admin);
        weth.mint(actor, amt0);
        usdc.mint(actor, amt1);
        vm.stopPrank();

        vm.startPrank(actor);
        weth.approve(address(hook), amt0);
        usdc.approve(address(hook), amt1);
        try hook.deposit(amt0, amt1, 1, actor) {
            ++ghost_deposits;
        } catch {}
        vm.stopPrank();
    }

    function withdraw(uint256 actorSeed, uint256 pctBps) external {
        address actor = lpActors[actorSeed % lpActors.length];
        uint256 bal = hook.balanceOf(actor);
        if (bal < 10) return;

        // Keep overall LP share backing realistic while allowing full zeroing of any single LP cleanly.
        uint256 shares = FullMath.mulDiv(bal, bound(pctBps, 500, 10_000), 10_000);
        if (shares == 0) shares = 1;

        vm.prank(actor);
        try hook.withdraw(shares, 0, 0, actor) {
            ++ghost_withdraws;
        } catch {}
    }

    function swapExactIn(uint256 actorSeed, bool zeroForOne, uint256 pctOfReserveBps) external {
        if (hook.paused()) return;
        address actor = traderActors[actorSeed % traderActors.length];

        uint256 outRes = zeroForOne ? hook.reserve1() : hook.reserve0();
        uint16 capBps = hook.curveParams().maxSwapFractionBps;
        if (outRes < 1e6 || capBps < 20) return;

        // Pick an input safely within half the per-swap cap to exercise rich skew regimes cleanly.
        uint256 fracBps = bound(pctOfReserveBps, 5, capBps / 2);
        uint256 inRes = zeroForOne ? hook.reserve0() : hook.reserve1();
        uint256 amountIn = FullMath.mulDiv(inRes, fracBps, 10_000);
        if (amountIn < 1e6) return;

        try hook.previewSwap(zeroForOne, -int256(amountIn)) returns (QuoteResult memory q, bool) {
            if (q.amountOut == 0) return;
            _fundAndApproveRouter(actor, zeroForOne, amountIn);
            vm.prank(actor);
            try router.swap(
                _poolKey,
                SwapParams({
                    zeroForOne: zeroForOne,
                    amountSpecified: -int256(amountIn),
                    sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
                }),
                q.amountOut,
                block.timestamp + 60
            ) {
                ++ghost_swaps;
            } catch {}
        } catch {}
    }

    function swapExactOut(uint256 actorSeed, bool zeroForOne, uint256 pctOfCapBps) external {
        if (hook.paused()) return;
        address actor = traderActors[actorSeed % traderActors.length];

        uint256 outRes = zeroForOne ? hook.reserve1() : hook.reserve0();
        uint16 capBps = hook.curveParams().maxSwapFractionBps;
        if (outRes < 1e6 || capBps < 20) return;

        uint256 maxOut = FullMath.mulDiv(outRes, capBps, 10_000);
        uint256 amountOut = FullMath.mulDiv(maxOut, bound(pctOfCapBps, 50, 8_000), 10_000);
        if (amountOut < 1_000) return;

        try hook.previewSwap(zeroForOne, int256(amountOut)) returns (QuoteResult memory q, bool) {
            if (q.amountIn == 0) return;
            _fundAndApproveRouter(actor, zeroForOne, q.amountIn);
            vm.prank(actor);
            try router.swap(
                _poolKey,
                SwapParams({
                    zeroForOne: zeroForOne,
                    amountSpecified: int256(amountOut),
                    sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
                }),
                q.amountIn,
                block.timestamp + 60
            ) {
                ++ghost_swaps;
            } catch {}
        } catch {}
    }

    function tuneCurator(
        uint32 gammaBps,
        uint16 baseSpreadBps,
        uint16 kappaBps,
        int16 targetSkewBps,
        uint16 maxShiftBps,
        uint16 maxSwapFractionBps
    ) external {
        ISkewBook.CuratorMandate memory m = hook.mandate();
        CurveParams memory next = CurveParams({
            gammaBps: uint32(bound(gammaBps, m.gammaMinBps, m.gammaMaxBps)),
            baseSpreadBps: uint16(bound(baseSpreadBps, m.baseSpreadMinBps, m.baseSpreadMaxBps)),
            kappaBps: uint16(bound(kappaBps, m.kappaMinBps, m.kappaMaxBps)),
            targetSkewBps: int16(bound(int256(targetSkewBps), m.targetSkewMinBps, m.targetSkewMaxBps)),
            maxShiftBps: uint16(bound(maxShiftBps, 1, m.maxShiftCapBps)),
            maxSwapFractionBps: uint16(bound(maxSwapFractionBps, 100, m.maxSwapFractionCapBps))
        });

        vm.prank(curator);
        hook.tune(next);
        ++ghost_tunes;
    }

    function guardianOrAdminAction(uint8 mode) external {
        uint8 op = mode % 3;
        if (op == 0) {
            vm.prank(guardian);
            hook.pause(true);
        } else if (op == 1) {
            vm.prank(admin);
            hook.pause(false);
        } else {
            CurveParams memory cur = hook.curveParams();
            ISkewBook.CuratorMandate memory m = hook.mandate();
            cur.gammaBps = m.gammaMaxBps;
            cur.baseSpreadBps = m.baseSpreadMaxBps;
            cur.kappaBps = m.kappaMaxBps;
            cur.maxShiftBps = cur.maxShiftBps > 50 ? cur.maxShiftBps - 10 : cur.maxShiftBps;
            cur.maxSwapFractionBps = cur.maxSwapFractionBps > 200 ? cur.maxSwapFractionBps - 50 : cur.maxSwapFractionBps;
            vm.prank(guardian);
            try hook.tighten(cur) {} catch {}
        }
    }

    function advanceClockAndOracle(int16 tickDelta, uint16 dtSeconds, bool flipFreeze) external {
        uint256 dt = bound(dtSeconds, 1, 180);
        vm.roll(block.number + 1);
        vm.warp(block.timestamp + dt);

        if (flipFreeze) {
            vm.prank(oracle.owner());
            if (oracleFrozen) {
                oracle.unfreeze();
                oracleFrozen = false;
            } else {
                oracle.freeze();
                oracleFrozen = true;
            }
        }

        if (!oracleFrozen) {
            (uint160 s,) = oracle.latestPrice();
            int24 curTick = TickMath.getTickAtSqrtPrice(s);
            int24 nextTick = int24(bound(int256(curTick) + int256(tickDelta) / 64, -220_000, -180_000));
            vm.prank(oracle.owner());
            oracle.setTick(nextTick);
        }
    }

    function _fundAndApproveRouter(address actor, bool zeroForOne, uint256 amt) private {
        DemoToken tok = zeroForOne ? weth : usdc;
        vm.prank(admin);
        tok.mint(actor, amt);
        vm.prank(actor);
        tok.approve(address(router), amt);
    }
}
