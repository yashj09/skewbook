// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

import {SkewBook} from "../src/SkewBook.sol";
import {ISkewBook} from "../src/interfaces/ISkewBook.sol";
import {CurveParams} from "../src/libraries/ASMath.sol";
import {MockOracle} from "../src/oracles/MockOracle.sol";
import {BaseTest} from "./utils/BaseTest.sol";

contract SkewBookFlagsTest is BaseTest {
    uint160 internal constant EXPECTED_FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
            | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
    );

    function test_flagsMaskEquals0x2AC8() public pure {
        assertEq(EXPECTED_FLAGS, uint160(0x2AC8), "SkewBook exact permission bits must equal 0x2AC8");
    }

    function test_deployCodeTo_validatesExactHookPermissions() public {
        deployArtifacts();
        MockOracle mockOracle = new MockOracle(TickMath.getSqrtPriceAtTick(-200_310));

        SkewBook.InitConfig memory cfg = SkewBook.InitConfig({
            poolManager: poolManager,
            oracle: mockOracle,
            admin: address(this),
            curator: makeAddr("curator"),
            guardian: makeAddr("guardian"),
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

        address hookAddr = address(uint160(type(uint160).max & ~Hooks.ALL_HOOK_MASK) | EXPECTED_FLAGS);
        deployCodeTo("src/SkewBook.sol:SkewBook", abi.encode(cfg), hookAddr);
        SkewBook hook = SkewBook(hookAddr);

        Hooks.Permissions memory perms = hook.getHookPermissions();
        assertTrue(perms.beforeInitialize);
        assertFalse(perms.afterInitialize);
        assertTrue(perms.beforeAddLiquidity);
        assertTrue(perms.beforeRemoveLiquidity);
        assertFalse(perms.afterAddLiquidity);
        assertFalse(perms.afterRemoveLiquidity);
        assertTrue(perms.beforeSwap);
        assertTrue(perms.afterSwap);
        assertFalse(perms.beforeDonate);
        assertFalse(perms.afterDonate);
        assertTrue(perms.beforeSwapReturnDelta);
        assertFalse(perms.afterSwapReturnDelta);
    }

    function test_wrongFlagsAddressRevertsOnDeploy() public {
        deployArtifacts();
        MockOracle mockOracle = new MockOracle(TickMath.getSqrtPriceAtTick(-200_310));

        SkewBook.InitConfig memory cfg = SkewBook.InitConfig({
            poolManager: poolManager,
            oracle: mockOracle,
            admin: address(this),
            curator: makeAddr("curator"),
            guardian: makeAddr("guardian"),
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

        vm.expectRevert();
        new SkewBook(cfg);
    }
}
