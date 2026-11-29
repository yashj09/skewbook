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

import {SkewBook} from "../src/SkewBook.sol";
import {SkewBookFactory} from "../src/SkewBookFactory.sol";
import {SkewBookRouter, IPythPull} from "../src/SkewBookRouter.sol";
import {PythOracle, PythStructs, IPyth} from "../src/oracles/PythOracle.sol";
import {SkewBookFixture} from "./utils/SkewBookFixture.sol";

contract MockPythUpdater is IPyth, IPythPull {
    error InsufficientFee();
    error StalePrice();

    bytes32 public constant ETH_USD = 0xff61491a931112ddf1bd8147cd1b641375f79f5825126d665480874634fd0ace;
    uint256 public constant UPDATE_FEE = 1 wei;

    mapping(bytes32 => PythStructs.Price) internal _prices;

    function setPrice(bytes32 id, int64 price, int32 expo, uint256 publishTime) external {
        _prices[id] = PythStructs.Price({price: price, conf: 100_000, expo: expo, publishTime: publishTime});
    }

    function getPriceUnsafe(bytes32 id) external view returns (PythStructs.Price memory) {
        return _prices[id];
    }

    function getPriceNoOlderThan(bytes32 id, uint256 age) external view returns (PythStructs.Price memory p) {
        p = _prices[id];
        if (block.timestamp > p.publishTime + age) revert StalePrice();
    }

    function getUpdateFee(bytes[] calldata updateData) external pure returns (uint256) {
        return updateData.length * UPDATE_FEE;
    }

    function updatePriceFeeds(bytes[] calldata updateData) external payable {
        if (msg.value < updateData.length * UPDATE_FEE) revert InsufficientFee();
        for (uint256 i = 0; i < updateData.length; ++i) {
            (bytes32 id, int64 price, int32 expo, uint256 publishTime) =
                abi.decode(updateData[i], (bytes32, int64, int32, uint256));
            _prices[id] = PythStructs.Price({price: price, conf: 100_000, expo: expo, publishTime: publishTime});
        }
    }
}

contract SkewBookRouterTest is SkewBookFixture {
    function setUp() public {
        _setupSkewBookFixture();
    }

    function test_faucet_mintsDemoPairInOneTransaction() public {
        address user = makeAddr("newUser");
        vm.prank(user);
        faucet.claim();

        assertEq(weth.balanceOf(user), 10e18);
        assertEq(usdc.balanceOf(user), 20_000e6);
    }

    function test_router_swapExactWithPyth_updatesPythAtomicallyAndRefundsExcessEth() public {
        MockPythUpdater mockPyth = new MockPythUpdater();
        mockPyth.setPrice(mockPyth.ETH_USD(), 200_000_000_000, -8, block.timestamp);
        PythOracle pythOracle = new PythOracle(mockPyth, mockPyth.ETH_USD(), 18, 6, false, 120);

        // Deploy a second pool backed by `pythOracle`.
        SkewBook.InitConfig memory cfg = SkewBook.InitConfig({
            poolManager: poolManager,
            oracle: pythOracle,
            admin: admin,
            curator: curator,
            guardian: guardian,
            mandate: defaultMandate,
            initialParams: defaultParams,
            maxStepTicks: 150
        });
        address expectedHook = address(uint160(type(uint160).max & ~Hooks.ALL_HOOK_MASK) - 0x40000 + HOOK_FLAGS);
        deployCodeTo("src/SkewBook.sol:SkewBook", abi.encode(cfg), expectedHook);
        PoolKey memory pythKey = PoolKey({
            currency0: Currency.wrap(address(weth)),
            currency1: Currency.wrap(address(usdc)),
            fee: 100, // distinct pool fee key for PoolManager uniqueness
            tickSpacing: 60,
            hooks: IHooks(expectedHook)
        });
        poolManager.initialize(pythKey, ETH_2000_SQRT_PRICE);
        SkewBook pythHook = SkewBook(expectedHook);

        vm.startPrank(lp);
        weth.approve(expectedHook, type(uint256).max);
        usdc.approve(expectedHook, type(uint256).max);
        pythHook.deposit(20e18, 40_000e6, 0, lp);
        vm.stopPrank();

        // Advance time so Pyth feed goes stale until router bundles the Hermes update payload.
        vm.warp(block.timestamp + 300);
        bytes[] memory payload = new bytes[](1);
        // Move ETH price to $2,100 (`2100 * 1e8`) inside update payload.
        payload[0] = abi.encode(mockPyth.ETH_USD(), int64(210_000_000_000), int32(-8), block.timestamp);

        vm.deal(trader, 1 ether);
        uint256 traderEthBefore = trader.balance;

        vm.prank(trader);
        BalanceDelta delta = router.swapExactWithPyth{value: 0.1 ether}(
            pythKey,
            mockPyth,
            payload,
            SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1}),
            2_050e6,
            block.timestamp + 60
        );

        assertGt(uint256(int256(delta.amount1())), 2_050e6, "swap priced using fresh $2,100 Pyth update");
        assertEq(traderEthBefore - trader.balance, 1 wei, "excess msg.value refunded atomically");
        assertTrue(pythHook.getSnapshot().oracleLive, "Pyth feed updated cleanly in same tx");
    }

    function test_router_depositWithPermit_and_swapWithPythAndPermit() public {
        address alice = vm.addr(0xA11A);
        vm.prank(admin);
        weth.mint(alice, 20e18);
        vm.prank(admin);
        usdc.mint(alice, 50_000e6);

        // Push pool slightly off balance first so deposit refunds excess USDC cleanly.
        _swap(true, -2e18, 0);

        uint256 dl = block.timestamp + 300;
        SkewBookRouter.PermitData memory p0 = _signPermit(0xA11A, weth, address(router), 5e18, dl);
        SkewBookRouter.PermitData memory p1 = _signPermit(0xA11A, usdc, address(router), 20_000e6, dl);

        vm.prank(alice);
        (uint256 u0, uint256 u1, uint256 shares) = router.depositWithPermit(hook, 5e18, 20_000e6, 1, p0, p1, alice);

        assertApproxEqRel(u0, 5e18, 1e14, "6-decimal USDC ratio rounds down cleanly");
        assertLe(u0, 5e18);
        assertLt(u1, 20_000e6, "unused USDC returned to alice");
        assertEq(usdc.balanceOf(address(router)), 0, "no residual USDC stuck in router");
        assertGt(shares, 0);
        assertEq(hook.balanceOf(alice), shares);

        // Now execute a zero-pre-approval swap using EIP-2612 permit!
        SkewBookRouter.PermitData memory swapPermit = _signPermit(0xA11A, weth, address(router), 1e18, dl);
        bytes[] memory emptyUpdates = new bytes[](0);
        vm.prank(alice);
        BalanceDelta d = router.swapWithPythAndPermit(
            poolKey,
            IPythPull(address(0)),
            emptyUpdates,
            SwapParams({zeroForOne: true, amountSpecified: -1e18, sqrtPriceLimitX96: TickMath.MIN_SQRT_PRICE + 1}),
            1_800e6,
            swapPermit,
            dl
        );
        assertGt(uint256(int256(d.amount1())), 1_800e6);
    }

    function test_factory_tracksDeployedPoolsAndRejectsUnverifiedCreationCode() public {
        SkewBookFactory factory = new SkewBookFactory(poolManager, keccak256(type(SkewBook).creationCode));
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
        (bytes32 salt, address expected) = _mineSalt(factory, cfg);
        PoolKey memory key2 = PoolKey({
            currency0: Currency.wrap(address(weth)),
            currency1: Currency.wrap(address(usdc)),
            fee: 500,
            tickSpacing: 60,
            hooks: IHooks(expected)
        });

        vm.expectRevert(SkewBookFactory.InvalidCreationCode.selector);
        factory.deployPool(salt, cfg, key2, ETH_2000_SQRT_PRICE, hex"deadbeef", "Fake");

        (address deployedHook, PoolId id2) =
            factory.deployPool(salt, cfg, key2, ETH_2000_SQRT_PRICE, type(SkewBook).creationCode, "Conservative");
        assertEq(deployedHook, expected);
        assertTrue(factory.isSkewBookPool(deployedHook));
        assertEq(factory.poolCount(), 1);
        assertEq(PoolId.unwrap(factory.getPools()[0].poolId), PoolId.unwrap(id2));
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
            if ((uint160(hookAddr) & Hooks.ALL_HOOK_MASK) == HOOK_FLAGS && hookAddr.code.length == 0) {
                return (salt, hookAddr);
            }
        }
        revert("Salt not found");
    }
}
