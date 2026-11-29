// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {V4Quoter} from "@uniswap/v4-periphery/src/lens/V4Quoter.sol";

import {DemoToken} from "../../src/DemoToken.sol";
import {SkewBook} from "../../src/SkewBook.sol";
import {SkewBookFaucet} from "../../src/SkewBookFaucet.sol";
import {SkewBookRouter} from "../../src/SkewBookRouter.sol";
import {ISkewBook} from "../../src/interfaces/ISkewBook.sol";
import {CurveParams} from "../../src/libraries/ASMath.sol";
import {MockOracle} from "../../src/oracles/MockOracle.sol";
import {BaseTest} from "./BaseTest.sol";

abstract contract SkewBookFixture is BaseTest {
    uint160 internal constant HOOK_FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
            | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
    );

    // sqrt(2000e6 / 1e18) * 2^96 = sqrt(2e-9) * 2^96
    uint160 internal constant ETH_2000_SQRT_PRICE = 3_543_191_142_285_914_378_072_064;
    bytes32 internal constant PERMIT_TYPEHASH =
        keccak256("Permit(address owner,address spender,uint256 value,uint256 nonce,uint256 deadline)");

    uint256 internal adminPk;
    uint256 internal curatorPk;
    uint256 internal guardianPk;
    uint256 internal lpPk;
    uint256 internal traderPk;

    address internal admin;
    address internal curator;
    address internal guardian;
    address internal lp;
    address internal trader;

    DemoToken internal weth;
    DemoToken internal usdc;
    MockOracle internal oracle;
    SkewBook internal hook;
    SkewBookRouter internal router;
    SkewBookFaucet internal faucet;
    V4Quoter internal quoter;

    PoolKey internal poolKey;
    PoolId internal poolId;

    ISkewBook.CuratorMandate internal defaultMandate;
    CurveParams internal defaultParams;

    function _setupSkewBookFixture() internal {
        vm.warp(1_700_000_000);
        deployArtifactsAndLabel();

        adminPk = 0xA11CE;
        curatorPk = 0xC04A7;
        guardianPk = 0x6A4D1;
        lpPk = 0xB0B;
        traderPk = 0x74ADE;

        admin = vm.addr(adminPk);
        curator = vm.addr(curatorPk);
        guardian = vm.addr(guardianPk);
        lp = vm.addr(lpPk);
        trader = vm.addr(traderPk);

        _deploySortedDemoPair();
        oracle = new MockOracle(ETH_2000_SQRT_PRICE);

        defaultMandate = ISkewBook.CuratorMandate({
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
        });
        defaultParams = CurveParams({
            gammaBps: 4_500,
            baseSpreadBps: 15,
            kappaBps: 10,
            targetSkewBps: 0,
            maxShiftBps: 150,
            maxSwapFractionBps: 2_000
        });

        SkewBook.InitConfig memory cfg = SkewBook.InitConfig({
            poolManager: poolManager,
            oracle: oracle,
            admin: admin,
            curator: curator,
            guardian: guardian,
            mandate: defaultMandate,
            initialParams: defaultParams,
            maxStepTicks: 150
        });

        address targetHook = address(uint160(type(uint160).max & ~Hooks.ALL_HOOK_MASK) | HOOK_FLAGS);
        deployCodeTo("src/SkewBook.sol:SkewBook", abi.encode(cfg), targetHook);
        hook = SkewBook(targetHook);
        vm.label(address(hook), "SkewBookHook");

        router = new SkewBookRouter(poolManager);
        quoter = new V4Quoter(poolManager);
        faucet = new SkewBookFaucet(weth, usdc, 10e18, 20_000e6, 0);

        vm.prank(admin);
        weth.setMinter(address(faucet), true);
        vm.prank(admin);
        usdc.setMinter(address(faucet), true);

        poolKey = PoolKey({
            currency0: Currency.wrap(address(weth)),
            currency1: Currency.wrap(address(usdc)),
            fee: 0,
            tickSpacing: 60,
            hooks: IHooks(address(hook))
        });
        poolId = poolKey.toId();
        poolManager.initialize(poolKey, ETH_2000_SQRT_PRICE);

        // Seed 50 WETH + 100,000 USDC ($200k balanced) from `lp`.
        vm.startPrank(admin);
        weth.mint(lp, 100e18);
        usdc.mint(lp, 200_000e6);
        weth.mint(trader, 50e18);
        usdc.mint(trader, 100_000e6);
        vm.stopPrank();

        vm.startPrank(lp);
        weth.approve(address(hook), type(uint256).max);
        usdc.approve(address(hook), type(uint256).max);
        weth.approve(address(router), type(uint256).max);
        usdc.approve(address(router), type(uint256).max);
        hook.deposit(50e18, 100_000e6, 0, lp);
        vm.stopPrank();

        vm.startPrank(trader);
        weth.approve(address(router), type(uint256).max);
        usdc.approve(address(router), type(uint256).max);
        vm.stopPrank();
    }

    function _deploySortedDemoPair() private {
        weth = new DemoToken{salt: bytes32(uint256(1))}("Demo WETH", "mWETH", 18, admin);
        for (uint256 s = 2; s < 64; ++s) {
            address predicted = vm.computeCreate2Address(
                bytes32(s),
                keccak256(abi.encodePacked(type(DemoToken).creationCode, abi.encode("Demo USDC", "mUSDC", uint8(6), admin))),
                address(this)
            );
            if (predicted > address(weth)) {
                usdc = new DemoToken{salt: bytes32(s)}("Demo USDC", "mUSDC", 6, admin);
                return;
            }
        }
        revert("Failed to mine sorted DemoUSDC");
    }

    function _swap(bool zeroForOne, int256 amountSpecified, uint256 minOutOrMaxIn) internal returns (BalanceDelta) {
        vm.prank(trader);
        return router.swap(
            poolKey,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: amountSpecified,
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            minOutOrMaxIn,
            block.timestamp + 60
        );
    }

    function _signPermit(uint256 pk, DemoToken token, address spender, uint256 value, uint256 deadline)
        internal
        view
        returns (SkewBookRouter.PermitData memory p)
    {
        address owner = vm.addr(pk);
        bytes32 structHash = keccak256(abi.encode(PERMIT_TYPEHASH, owner, spender, value, token.nonces(owner), deadline));
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", token.DOMAIN_SEPARATOR(), structHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(pk, digest);
        p = SkewBookRouter.PermitData({amount: value, deadline: deadline, v: v, r: r, s: s});
    }

    function _signTuneIntent(uint256 pk, ISkewBook.TuneIntent memory intent)
        internal
        view
        returns (bytes memory sig)
    {
        bytes32 paramsHash = keccak256(
            abi.encode(
                hook.CURVE_PARAMS_TYPEHASH(),
                intent.params.gammaBps,
                intent.params.baseSpreadBps,
                intent.params.kappaBps,
                intent.params.targetSkewBps,
                intent.params.maxShiftBps,
                intent.params.maxSwapFractionBps
            )
        );
        bytes32 structHash = keccak256(abi.encode(hook.TUNE_INTENT_TYPEHASH(), paramsHash, intent.nonce, intent.deadline));
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", hook.DOMAIN_SEPARATOR(), structHash));
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(pk, digest);
        sig = abi.encodePacked(r, s, v);
    }
}
