// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {CustomRevert} from "@uniswap/v4-core/src/libraries/CustomRevert.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary} from "@uniswap/v4-core/src/types/BeforeSwapDelta.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {Constants} from "@uniswap/v4-core/test/utils/Constants.sol";
import {IPositionManager} from "@uniswap/v4-periphery/src/interfaces/IPositionManager.sol";

import {Bindings, Charter, CHARTER_HOOK_FLAGS} from "../src/Charter.sol";
import {ICharter, SwapLeg} from "../src/interfaces/ICharter.sol";
import {Mandate, SwapVenue} from "../src/libraries/MandateLib.sol";

import {CharterFixture} from "./utils/CharterFixture.sol";
import {EasyPosm} from "./utils/libraries/EasyPosm.sol";

/// @notice A venue hook that calls back into Charter from inside the swap leg. Its Charter names it curator,
/// guardian and venue, so every role check passes and only the re-entry lock stands in the way.
contract ReentrantVenueHook {
    Charter public charter;
    address public target;
    bytes public reentry;

    function setCharter(Charter c) external {
        charter = c;
    }

    function arm(address target_, bytes calldata reentry_) external {
        target = target_;
        reentry = reentry_;
    }

    function rebalance(int24 tickLower, int24 tickUpper, SwapLeg calldata leg) external {
        charter.rebalance(tickLower, tickUpper, leg);
    }

    function beforeSwap(address, PoolKey calldata, SwapParams calldata, bytes calldata)
        external
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        if (reentry.length != 0) {
            (bool ok, bytes memory reason) = target.call(reentry);
            if (!ok) {
                assembly ("memory-safe") {
                    revert(add(reason, 0x20), mload(reason))
                }
            }
        }
        return (IHooks.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
    }
}

/// @notice While the swap leg runs the venue's hooks, the vault's liquidity is out of its pool and the freed
/// tokens sit in the unlock's deltas. Nothing that reads holdings, and no swap on Charter's pool, may run.
contract ReentrancyTest is CharterFixture {
    using EasyPosm for IPositionManager;

    ReentrantVenueHook internal hook;
    PoolKey internal hostileVenue;

    function setUp() public override {
        super.setUp();
        address at = address(uint160(Hooks.BEFORE_SWAP_FLAG) | (uint160(0x7777) << 144));
        deployCodeTo("Reentrancy.t.sol:ReentrantVenueHook", at);
        hook = ReentrantVenueHook(at);

        hostileVenue = PoolKey(currency0, currency1, 500, 10, IHooks(at));
        poolManager.initialize(hostileVenue, Constants.SQRT_PRICE_1_1);
        positionManager.mint(
            hostileVenue,
            TickMath.minUsableTick(10),
            TickMath.maxUsableTick(10),
            VENUE_LIQUIDITY,
            type(uint128).max,
            type(uint128).max,
            address(this),
            block.timestamp,
            Constants.ZERO_BYTES
        );

        Mandate memory m = _defaultMandate();
        m.curator = at;
        m.venue = SwapVenue({fee: 500, tickSpacing: 10, hooks: IHooks(at)});
        Bindings memory b = _bindings();
        b.guardian = at;
        address charterAt = address(CHARTER_HOOK_FLAGS ^ (uint160(0x6666) << 144));
        deployCodeTo("Charter.sol:Charter", abi.encode(poolManager, b, m), charterAt);
        charter = Charter(charterAt);
        charterKey = charter.poolKey();
        hook.setCharter(charter);
        _approveCharter(alice);
        _approveCharter(address(this));
        _fundVault();
    }

    function test_reentry_unarmedVenueHookLetsTheRebalanceThrough() public {
        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();
        hook.rebalance(tickLower, tickUpper, _leg());
        assertEq(charter.epoch().rebalances, 1, "the hostile setup is otherwise a working venue");
    }

    function test_reentry_depositRefused() public {
        _assertRefused(address(charter), abi.encodeCall(Charter.deposit, (1e18, 1e18, 0, address(hook))));
    }

    function test_reentry_withdrawRefused() public {
        _assertRefused(address(charter), abi.encodeCall(Charter.withdraw, (1, 0, 0, address(hook))));
    }

    function test_reentry_rebalanceRefused() public {
        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();
        _assertRefused(address(charter), abi.encodeCall(Charter.rebalance, (tickLower, tickUpper, _noSwap())));
    }

    function test_reentry_settleEpochRefused() public {
        _assertRefused(address(charter), abi.encodeCall(Charter.settleEpoch, ()));
    }

    function test_reentry_pullToIdleRefused() public {
        _assertRefused(address(charter), abi.encodeCall(Charter.pullToIdle, ()));
    }

    function test_reentry_viewsThatReadHoldingsRefused() public {
        _assertRefused(address(charter), abi.encodeCall(Charter.nav, ()));
        _assertRefused(address(charter), abi.encodeCall(Charter.holdings, ()));
    }

    function test_reentry_swapOnCharterPoolRefused() public {
        SwapParams memory push =
            SwapParams({zeroForOne: false, amountSpecified: -1, sqrtPriceLimitX96: TickMath.MAX_SQRT_PRICE - 1});
        bytes memory refused = abi.encodeWithSelector(
            CustomRevert.WrappedError.selector,
            address(charter),
            IHooks.beforeSwap.selector,
            abi.encodeWithSelector(ICharter.Reentrancy.selector),
            abi.encodeWithSelector(Hooks.HookCallFailed.selector)
        );
        _assertRefusedWith(
            address(poolManager), abi.encodeCall(IPoolManager.swap, (charterKey, push, Constants.ZERO_BYTES)), refused
        );
    }

    function test_reentry_secondUnlockRefusedByThePoolManager() public {
        _assertRefusedWith(
            address(poolManager),
            abi.encodeCall(IPoolManager.unlock, (Constants.ZERO_BYTES)),
            abi.encodeWithSelector(IPoolManager.AlreadyUnlocked.selector)
        );
    }

    function _assertRefused(address target, bytes memory call) internal {
        _assertRefusedWith(target, call, abi.encodeWithSelector(ICharter.Reentrancy.selector));
    }

    /// @dev The PoolManager wraps whatever the venue hook reverts with.
    function _assertRefusedWith(address target, bytes memory call, bytes memory reason) internal {
        hook.arm(target, call);
        (int24 tickLower, int24 tickUpper) = _rangeAroundSpot();
        vm.expectRevert(
            abi.encodeWithSelector(
                CustomRevert.WrappedError.selector,
                address(hook),
                IHooks.beforeSwap.selector,
                reason,
                abi.encodeWithSelector(Hooks.HookCallFailed.selector)
            )
        );
        hook.rebalance(tickLower, tickUpper, _leg());
    }

    function _leg() internal pure returns (SwapLeg memory) {
        return SwapLeg({zeroForOne: true, amountIn: 0.01e18});
    }
}
