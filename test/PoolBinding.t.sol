// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {CustomRevert} from "@uniswap/v4-core/src/libraries/CustomRevert.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Constants} from "@uniswap/v4-core/test/utils/Constants.sol";

import {Charter} from "../src/Charter.sol";
import {ICharter} from "../src/interfaces/ICharter.sol";

import {CharterFixture} from "./utils/CharterFixture.sol";

/// @notice Charter opens exactly one pool, its own, at the oracle price, and nobody else can open another.
contract PoolBindingTest is CharterFixture {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    function test_binding_deploymentOpensItsPoolAtTheOraclePrice() public {
        oracle.setTick(1_200);
        Charter second = _deployCharter(_defaultMandate(), 0x5555);

        (uint160 sqrtPriceX96, int24 tick,,) = poolManager.getSlot0(second.poolKey().toId());
        assertEq(sqrtPriceX96, oracle.sqrtPriceX96(), "the pool exists as soon as the hook does, at the oracle price");
        assertEq(tick, 1_200, "not at a price a first initializer picked");
    }

    function test_binding_outsideInitializeReverts() public {
        bytes memory refused = abi.encodeWithSelector(
            CustomRevert.WrappedError.selector,
            address(charter),
            IHooks.beforeInitialize.selector,
            abi.encodeWithSelector(ICharter.PoolBound.selector),
            abi.encodeWithSelector(Hooks.HookCallFailed.selector)
        );

        PoolKey memory otherKey = charterKey;
        otherKey.fee = 500;
        otherKey.tickSpacing = 10;
        vm.prank(stranger);
        vm.expectRevert(refused);
        poolManager.initialize(otherKey, Constants.SQRT_PRICE_1_1);

        vm.prank(stranger);
        vm.expectRevert(refused);
        poolManager.initialize(charterKey, Constants.SQRT_PRICE_1_2);
    }
}
