// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {HookMiner} from "@uniswap/v4-periphery/src/utils/HookMiner.sol";

import {Bindings, Charter, CHARTER_HOOK_FLAGS} from "../src/Charter.sol";
import {Constants} from "@uniswap/v4-core/test/utils/Constants.sol";

import {MockOracle} from "../src/oracles/MockOracle.sol";
import {Mandate, SwapVenue} from "../src/libraries/MandateLib.sol";
import {PayTerms} from "../src/libraries/ParLite.sol";

import {BaseTest} from "./utils/BaseTest.sol";

/// @notice Mines and deploys Charter the way script/00_DeployHook.s.sol does, with this contract as the
/// CREATE2 deployer, and checks the address the miner found.
contract CharterFlagsTest is BaseTest {
    uint160 internal constant INTENDED = Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG
        | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG;

    function test_flags_deployedAddressHasExactlyIntendedPermissions() public {
        deployArtifactsAndLabel();
        (Currency currency0, Currency currency1) = deployCurrencyPair();

        Bindings memory bindings = Bindings({
            oracle: new MockOracle(Constants.SQRT_PRICE_1_1),
            owner: makeAddr("owner"),
            guardian: makeAddr("guardian"),
            timelock: 24 hours,
            currency0: currency0,
            currency1: currency1,
            fee: 3000,
            tickSpacing: 60
        });
        Mandate memory mandate = Mandate({
            curator: makeAddr("curator"),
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

        (address mined, bytes32 salt) = HookMiner.find(
            address(this), CHARTER_HOOK_FLAGS, type(Charter).creationCode, abi.encode(poolManager, bindings, mandate)
        );
        Charter charter = new Charter{salt: salt}(poolManager, bindings, mandate);

        assertEq(address(charter), mined, "deployed at the mined address");
        assertEq(
            uint160(address(charter)) & Hooks.ALL_HOOK_MASK,
            INTENDED,
            "address carries beforeInitialize, beforeAddLiquidity, beforeRemoveLiquidity, beforeSwap and nothing else"
        );

        Hooks.Permissions memory p = charter.getHookPermissions();
        assertTrue(p.beforeInitialize, "beforeInitialize binds the one pool key");
        assertTrue(p.beforeAddLiquidity, "beforeAddLiquidity keeps the hook the sole LP");
        assertTrue(p.beforeRemoveLiquidity, "beforeRemoveLiquidity keeps the hook the sole LP");
        assertTrue(p.beforeSwap, "beforeSwap records the block-open tick");
        assertFalse(p.afterInitialize, "no afterInitialize");
        assertFalse(p.afterAddLiquidity, "no afterAddLiquidity");
        assertFalse(p.afterRemoveLiquidity, "no afterRemoveLiquidity");
        assertFalse(p.afterSwap, "no afterSwap");
        assertFalse(p.beforeDonate, "no beforeDonate");
        assertFalse(p.afterDonate, "no afterDonate");
        assertFalse(p.beforeSwapReturnDelta, "no beforeSwapReturnDelta: the pool stays routable");
        assertFalse(p.afterSwapReturnDelta, "no afterSwapReturnDelta");
        assertFalse(p.afterAddLiquidityReturnDelta, "no afterAddLiquidityReturnDelta");
        assertFalse(p.afterRemoveLiquidityReturnDelta, "no afterRemoveLiquidityReturnDelta");
    }
}
