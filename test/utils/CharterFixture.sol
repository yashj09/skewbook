// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "forge-std/interfaces/IERC20.sol";

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Constants} from "@uniswap/v4-core/test/utils/Constants.sol";
import {IPositionManager} from "@uniswap/v4-periphery/src/interfaces/IPositionManager.sol";

import {Bindings, Charter, CHARTER_HOOK_FLAGS} from "../../src/Charter.sol";
import {SwapLeg} from "../../src/interfaces/ICharter.sol";
import {Mandate, SwapVenue} from "../../src/libraries/MandateLib.sol";
import {PayTerms, Tranche} from "../../src/libraries/ParLite.sol";
import {MockOracle} from "../../src/oracles/MockOracle.sol";

import {BaseTest} from "./BaseTest.sol";
import {EasyPosm} from "./libraries/EasyPosm.sol";

/// @notice A live PoolManager, a Charter pool the deployment opened at the oracle price with nothing in it
/// yet, and a thin external venue for the swap leg. The test contract itself is the market: it holds both tokens and trades through the router.
abstract contract CharterFixture is BaseTest {
    using EasyPosm for IPositionManager;
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    uint256 internal constant SHARES = 0;
    uint256 internal constant SEED = 100e18;
    uint128 internal constant VENUE_LIQUIDITY = 20e18;
    int24 internal constant HALF_WIDTH = 600;
    uint32 internal constant TIMELOCK = 30 minutes;

    address internal owner = makeAddr("owner");
    address internal guardian = makeAddr("guardian");
    address internal curator = makeAddr("curator");
    address internal alice = makeAddr("alice");
    address internal stranger = makeAddr("stranger");

    Currency internal currency0;
    Currency internal currency1;
    MockOracle internal oracle;
    Charter internal charter;
    PoolKey internal charterKey;
    PoolKey internal venueKey;

    function setUp() public virtual {
        deployArtifactsAndLabel();
        (currency0, currency1) = deployCurrencyPair();
        oracle = new MockOracle(Constants.SQRT_PRICE_1_1);

        venueKey = PoolKey(currency0, currency1, 500, 10, IHooks(address(0)));
        poolManager.initialize(venueKey, Constants.SQRT_PRICE_1_1);
        positionManager.mint(
            venueKey,
            TickMath.minUsableTick(venueKey.tickSpacing),
            TickMath.maxUsableTick(venueKey.tickSpacing),
            VENUE_LIQUIDITY,
            type(uint128).max,
            type(uint128).max,
            address(this),
            block.timestamp,
            Constants.ZERO_BYTES
        );

        charter = _deployCharter(_defaultMandate(), 0x4444);
        charterKey = charter.poolKey();

        _fund(alice, 1_000e18);
        _approveCharter(address(this));
    }

    function _defaultMandate() internal view returns (Mandate memory) {
        return Mandate({
            curator: curator,
            pay: PayTerms({
                perfFeeBps: 2000, aumCapBase: 1_000e18, aumCapStep: 500e18, vestEpochs: 7, settlementGrace: 1 hours
            }),
            epochLength: 1 days,
            rebalanceBudget: 4,
            cooldown: 1 hours,
            maxDeviation: 100,
            intraBlockDelta: 20,
            minWidth: 120,
            maxWidth: 12_000,
            maxLossBps: 50,
            maxSkewBps: 0,
            oracleMaxAge: 1 hours,
            venue: SwapVenue({fee: 500, tickSpacing: 10, hooks: IHooks(address(0))})
        });
    }

    function _bindings() internal view returns (Bindings memory) {
        return Bindings({
            oracle: oracle,
            owner: owner,
            guardian: guardian,
            timelock: TIMELOCK,
            currency0: currency0,
            currency1: currency1,
            fee: 3000,
            tickSpacing: 60
        });
    }

    /// @dev `addressSalt` picks one of many addresses carrying exactly `CHARTER_HOOK_FLAGS`.
    function _deployCharter(Mandate memory mandate, uint160 addressSalt) internal returns (Charter) {
        address at = address(CHARTER_HOOK_FLAGS ^ (addressSalt << 144));
        deployCodeTo("Charter.sol:Charter", abi.encode(poolManager, _bindings(), mandate), at);
        vm.label(at, "Charter");
        return Charter(at);
    }

    function _fund(address who, uint256 amount) internal {
        IERC20(Currency.unwrap(currency0)).transfer(who, amount);
        IERC20(Currency.unwrap(currency1)).transfer(who, amount);
        _approveCharter(who);
    }

    function _approveCharter(address who) internal {
        vm.startPrank(who);
        IERC20(Currency.unwrap(currency0)).approve(address(charter), type(uint256).max);
        IERC20(Currency.unwrap(currency1)).approve(address(charter), type(uint256).max);
        vm.stopPrank();
    }

    /// @dev Alice makes the first deposit, which puts the vault's liquidity in range on the initial
    /// range (the mandate's widest, around the opening tick). No rebalance.
    function _fundVault() internal returns (uint256 aliceShares) {
        vm.prank(alice);
        (aliceShares,,) = charter.deposit(SEED, SEED, 0, alice);
    }

    /// @dev Alice funds the vault and the curator redeploys it around spot at `HALF_WIDTH`. Uses one
    /// rebalance of the budget.
    function _seedVault() internal returns (uint256 aliceShares) {
        aliceShares = _fundVault();
        _rebalanceAroundSpot();
    }

    function _noSwap() internal pure returns (SwapLeg memory) {
        return SwapLeg({zeroForOne: false, amountIn: 0});
    }

    function _rangeAroundSpot() internal view returns (int24 tickLower, int24 tickUpper) {
        int24 spacing = charterKey.tickSpacing;
        int24 center = (_spotTick() / spacing) * spacing;
        return (center - HALF_WIDTH, center + HALF_WIDTH);
    }

    function _rebalanceAroundSpot() internal {
        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();
        vm.prank(curator);
        charter.rebalance(tickLower, tickUpper, _noSwap());
    }

    function _afterCooldown() internal {
        vm.warp(block.timestamp + charter.mandate().cooldown);
        vm.roll(block.number + 1);
    }

    function _endEpoch() internal {
        vm.warp(block.timestamp + charter.mandate().epochLength);
        vm.roll(block.number + 1);
    }

    function _swapOnCharter(bool zeroForOne, uint256 amountIn) internal returns (uint256 amountOut) {
        BalanceDelta delta = swapRouter.swapExactTokensForTokens({
            amountIn: amountIn,
            amountOutMin: 0,
            zeroForOne: zeroForOne,
            poolKey: charterKey,
            hookData: Constants.ZERO_BYTES,
            receiver: address(this),
            deadline: block.timestamp
        });
        return uint256(int256(zeroForOne ? delta.amount1() : delta.amount0()));
    }

    /// @dev Round trips that leave spot roughly where it started and fees in the vault.
    function _washVolume(uint256 rounds, uint256 amountIn) internal {
        for (uint256 i = 0; i < rounds; i++) {
            uint256 out = _swapOnCharter(true, amountIn);
            _swapOnCharter(false, out);
        }
    }

    function _spotTick() internal view returns (int24 tick) {
        (, tick,,) = poolManager.getSlot0(charterKey.toId());
    }

    function _oracleTick() internal view returns (int24) {
        return TickMath.getTickAtSqrtPrice(oracle.sqrtPriceX96());
    }

    function _syncOracleToSpot() internal {
        (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(charterKey.toId());
        oracle.setSqrtPriceX96(sqrtPriceX96);
    }

    function _distance(int24 a, int24 b) internal pure returns (uint24) {
        return uint24(a > b ? a - b : b - a);
    }

    /// @dev Value in currency1 at the oracle price, computed here and not by the code under test.
    function _quote(uint256 amount0, uint256 amount1) internal view returns (uint256) {
        uint160 sqrtPriceX96 = oracle.sqrtPriceX96();
        return amount1 + FullMath.mulDiv(FullMath.mulDiv(amount0, sqrtPriceX96, 1 << 96), sqrtPriceX96, 1 << 96);
    }

    function _walletValue(address who) internal view returns (uint256) {
        return _quote(currency0.balanceOf(who), currency1.balanceOf(who));
    }

    function _shares(address who) internal view returns (uint256) {
        return charter.balanceOf(who, SHARES);
    }

    /// @dev Fee shares Charter holds for `who`, over every live tranche.
    function _escrowed(address who) internal view returns (uint256 total) {
        Tranche[] memory tranches = charter.escrow();
        for (uint256 i; i < tranches.length; i++) {
            if (tranches[i].curator == who) total += tranches[i].shares;
        }
    }

    /// @dev Replaces the mandate through the owner's timelock. It applies from the next epoch that opens.
    function _replaceMandate(Mandate memory next) internal {
        vm.prank(owner);
        charter.proposeMandate(next);
        vm.warp(block.timestamp + TIMELOCK);
        charter.executeMandate();
    }
}
