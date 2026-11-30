// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {IV4Quoter} from "@uniswap/v4-periphery/src/interfaces/IV4Quoter.sol";

import {DemoToken} from "../../src/DemoToken.sol";
import {SkewBook, IFlashblockNumber} from "../../src/SkewBook.sol";
import {SkewBookFactory} from "../../src/SkewBookFactory.sol";
import {SkewBookRouter} from "../../src/SkewBookRouter.sol";
import {ISkewBook} from "../../src/interfaces/ISkewBook.sol";
import {CurveParams, QuoteResult} from "../../src/libraries/ASMath.sol";
import {IPyth, PythOracle, PythStructs} from "../../src/oracles/PythOracle.sol";

/// @notice End-to-end Unichain Sepolia (`chainId 1301`) fork verification against live PoolManager,
///         V4Quoter, Pyth pull feed, and FlashblockNumber predeploy.
/// @dev Run with `forge test --match-path 'test/fork/*' --fork-url https://sepolia.unichain.org -vv`.
contract SkewBookSepoliaForkTest is Test {
    address internal constant POOL_MANAGER_SEPOLIA = 0x00B036B58a818B1BC34d502D3fE730Db729e62AC;
    address internal constant V4_QUOTER_SEPOLIA = 0x572B9cDBcd8c2b8F3Fe849B9d250F35284455d7f;
    address internal constant PYTH_SEPOLIA = 0x2880aB155794e7179c9eE2e38200202908C17B43;
    address internal constant FLASHBLOCK_SEPOLIA = 0x056466f1a50a6B5e4DCCF106074ee0083D721a42;
    bytes32 internal constant ETH_USD_FEED_ID = 0xff61491a931112ddf1bd8147cd1b641375f79f5825126d665480874634fd0ace;

    uint160 internal constant HOOK_FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
            | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
    );

    function setUp() public {
        if (
            POOL_MANAGER_SEPOLIA.code.length == 0 || PYTH_SEPOLIA.code.length == 0
                || V4_QUOTER_SEPOLIA.code.length == 0 || FLASHBLOCK_SEPOLIA.code.length == 0
        ) {
            vm.skip(true);
        }
    }

    function test_fork_sepoliaFullLifecycle_depositQuoteSwapFlashblockFallbackAndWithdraw() public {
        IPoolManager pm = IPoolManager(POOL_MANAGER_SEPOLIA);
        IV4Quoter quoter = IV4Quoter(V4_QUOTER_SEPOLIA);
        IPyth pyth = IPyth(PYTH_SEPOLIA);

        PythStructs.Price memory raw = pyth.getPriceUnsafe(ETH_USD_FEED_ID);
        assertGt(raw.price, 0, "Sepolia Pyth ETH/USD price active");

        // Align timestamp to live Pyth publication so fresh oracle checks execute against real feed data first.
        vm.warp(raw.publishTime + 10);

        DemoToken tokenA = new DemoToken{salt: bytes32(uint256(101))}("Demo WETH", "mWETH", 18, address(this));
        DemoToken tokenB = new DemoToken{salt: bytes32(uint256(102))}("Demo USDC", "mUSDC", 6, address(this));
        bool wethIsZero = address(tokenA) < address(tokenB);
        (address c0, address c1) = wethIsZero ? (address(tokenA), address(tokenB)) : (address(tokenB), address(tokenA));
        (uint8 dp0, uint8 dp1) = wethIsZero ? (uint8(18), uint8(6)) : (uint8(6), uint8(18));

        PythOracle pythOracle = new PythOracle(pyth, ETH_USD_FEED_ID, dp0, dp1, !wethIsZero, 0);
        (uint160 initSqrtPriceX96,) = pythOracle.latestPrice();

        SkewBook.InitConfig memory cfg = SkewBook.InitConfig({
            poolManager: pm,
            oracle: pythOracle,
            admin: address(this),
            curator: address(this),
            guardian: address(this),
            mandate: ISkewBook.CuratorMandate({
                gammaMinBps: 500,
                gammaMaxBps: 15_000,
                baseSpreadMinBps: 5,
                baseSpreadMaxBps: 80,
                kappaMinBps: 2,
                kappaMaxBps: 50,
                targetSkewMinBps: -1_000,
                targetSkewMaxBps: 1_000,
                maxShiftCapBps: 300,
                maxSwapFractionCapBps: 2_500,
                oracleMaxAge: 120
            }),
            initialParams: CurveParams({
                gammaBps: 4_500,
                baseSpreadBps: 15,
                kappaBps: 10,
                targetSkewBps: 0,
                maxShiftBps: 150,
                maxSwapFractionBps: 2_000
            }),
            maxStepTicks: 150
        });

        SkewBookFactory factory = new SkewBookFactory(pm, keccak256(type(SkewBook).creationCode));
        (bytes32 salt, address expectedHook) = _mineSalt(factory, cfg);
        PoolKey memory key = PoolKey({
            currency0: Currency.wrap(c0),
            currency1: Currency.wrap(c1),
            fee: 0,
            tickSpacing: 60,
            hooks: IHooks(expectedHook)
        });
        factory.deployPool(salt, cfg, key, initSqrtPriceX96, type(SkewBook).creationCode, "Sepolia Balanced");
        SkewBook hook = SkewBook(expectedHook);
        SkewBookRouter router = new SkewBookRouter(pm);

        // Mint and deposit balanced reserves based on live ETH/USD price.
        uint256 ethPriceUsd = uint256(uint64(raw.price)) / (10 ** uint256(int256(-raw.expo)));
        uint256 wethSeed = 20e18;
        uint256 usdcSeed = 20 * ethPriceUsd * 1e6;
        tokenA.mint(address(this), 40e18);
        tokenB.mint(address(this), 40 * ethPriceUsd * 1e6);
        tokenA.approve(address(hook), type(uint256).max);
        tokenB.approve(address(hook), type(uint256).max);
        tokenA.approve(address(router), type(uint256).max);
        tokenB.approve(address(router), type(uint256).max);

        (uint256 dep0, uint256 dep1) = wethIsZero ? (wethSeed, usdcSeed) : (usdcSeed, wethSeed);
        (,, uint256 lpShares) = hook.deposit(dep0, dep1, 1, address(this));
        assertGt(lpShares, 0);

        // Live V4Quoter simulation on Sepolia PoolManager matches actual swap execution.
        uint128 swapIn = wethIsZero ? uint128(1e18) : uint128(ethPriceUsd * 1e6);
        (uint256 quotedOut,) = quoter.quoteExactInputSingle(
            IV4Quoter.QuoteExactSingleParams({poolKey: key, zeroForOne: true, exactAmount: swapIn, hookData: ""})
        );
        assertGt(quotedOut, 0);

        BalanceDelta d = router.swap(
            key,
            SwapParams({
                zeroForOne: true,
                amountSpecified: -int256(uint256(swapIn)),
                sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1
            }),
            quotedOut,
            raw.publishTime + 70
        );
        assertEq(uint256(int256(d.amount1())), quotedOut, "Sepolia V4Quoter matches router swap output");

        // Verify FlashblockNumber predeploy was read as volatility clock.
        uint256 liveFb = IFlashblockNumber(FLASHBLOCK_SEPOLIA).getFlashblockNumber();
        assertEq(hook.volState().lastClock, uint48(liveFb), "Flashblock clock matches live Unichain predeploy");

        // Age past oracleMaxAge -> verify graceful truncated TWAP fallback keeps swaps & withdrawals alive.
        vm.warp(raw.publishTime + 600);
        assertFalse(hook.getSnapshot().oracleLive);
        (QuoteResult memory fallbackQuote, bool usedFallback) = hook.previewSwap(false, -int256(quotedOut / 2));
        assertTrue(usedFallback);
        assertGt(fallbackQuote.amountOut, 0);

        router.swap(
            key,
            SwapParams({
                zeroForOne: false,
                amountSpecified: -int256(quotedOut / 2),
                sqrtPriceLimitX96: TickMath.MAX_SQRT_PRICE - 1
            }),
            fallbackQuote.amountOut,
            raw.publishTime + 660
        );

        (uint256 out0, uint256 out1) = hook.withdraw(lpShares, 0, 0, address(this));
        assertGt(out0, 0);
        assertGt(out1, 0);
    }

    function _mineSalt(SkewBookFactory factory, SkewBook.InitConfig memory cfg)
        private
        view
        returns (bytes32 salt, address hookAddr)
    {
        bytes32 initCodeHash = keccak256(abi.encodePacked(type(SkewBook).creationCode, abi.encode(cfg)));
        for (uint256 i = 0; i < 250_000; ++i) {
            salt = bytes32(i);
            hookAddr = address(
                uint160(uint256(keccak256(abi.encodePacked(bytes1(0xff), address(factory), salt, initCodeHash))))
            );
            if ((uint160(hookAddr) & HOOK_FLAGS) == HOOK_FLAGS && (uint160(hookAddr) & Hooks.ALL_HOOK_MASK) == HOOK_FLAGS)
            {
                return (salt, hookAddr);
            }
        }
        revert("Salt not found");
    }
}
