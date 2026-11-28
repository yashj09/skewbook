// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {console2} from "forge-std/console2.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {PoolModifyLiquidityTest} from "@uniswap/v4-core/src/test/PoolModifyLiquidityTest.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";

import {SandboxDesk} from "../../script/demo/sandbox/SandboxDesk.sol";
import {SandboxFactory} from "../../script/demo/sandbox/SandboxFactory.sol";
import {SandboxOracle} from "../../script/demo/sandbox/SandboxOracle.sol";
import {Bindings, Charter, CHARTER_HOOK_FLAGS} from "../../src/Charter.sol";
import {ICharter, SwapLeg} from "../../src/interfaces/ICharter.sol";
import {Mandate, MandateLib} from "../../src/libraries/MandateLib.sol";
import {OraclePriceLib} from "../../src/libraries/OraclePrice.sol";
import {EpochState} from "../../src/libraries/ParLite.sol";
import {MockOracle} from "../../src/oracles/MockOracle.sol";

import {BaseTest} from "../utils/BaseTest.sol";

/// @notice A visitor with no tokens builds a vault of their own in two calls and holds every role in it.
contract SandboxFactoryTest is BaseTest {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    address internal constant CREATE2_DEPLOYER = 0x4e59b44847b379578588920cA78FbF26c0B4956C;
    /// @dev The deterministic deployment proxy's runtime code, for a test chain that does not ship it.
    bytes internal constant CREATE2_DEPLOYER_CODE =
        hex"7fffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffe03601600081602082378035828234f58015156039578182fd5b8082525050506014600cf3";
    uint256 internal constant GAS_BOUND = 15_000_000;
    uint256 internal constant SHARES = 0;

    SandboxFactory internal factory;
    PoolModifyLiquidityTest internal liquidityRouter;
    address internal visitor = makeAddr("visitor");
    address internal stranger = makeAddr("stranger");

    function setUp() public {
        deployArtifactsAndLabel();
        if (CREATE2_DEPLOYER.code.length == 0) vm.etch(CREATE2_DEPLOYER, CREATE2_DEPLOYER_CODE);
        liquidityRouter = new PoolModifyLiquidityTest(poolManager);
        factory = new SandboxFactory(poolManager, liquidityRouter, keccak256(type(Charter).creationCode));
    }

    // ---- create ----

    function test_create_givesTheCallerEveryRole() public {
        vm.prank(visitor);
        uint256 id = factory.create();
        SandboxFactory.Sandbox memory s = factory.get(id);

        assertEq(s.owner, visitor, "sandbox owner");
        assertEq(s.oracle.owner(), visitor, "oracle owner");
        assertEq(s.desk.operator(), visitor, "desk operator");
        assertEq(s.desk.wirer(), address(factory), "only the factory can also wire the desk");
        assertEq(s.charter, address(0), "not launched yet");
        assertEq(s.createdAt, block.timestamp);
        assertEq(factory.count(), 1);
        uint256[] memory ids = factory.sandboxesOf(visitor);
        assertEq(ids.length, 1);
        assertEq(ids[0], id);

        Bindings memory b = factory.bindingsOf(id);
        assertEq(b.owner, visitor, "vault owner to be");
        assertEq(b.guardian, visitor, "vault guardian to be");
        assertEq(address(b.oracle), address(s.oracle));
        assertEq(b.timelock, 60);
        assertEq(b.fee, 3000);
        assertEq(b.tickSpacing, 60);
    }

    function test_create_fundsTheCallerAndTheDesk_andSeedsTheVenue() public {
        vm.prank(visitor);
        SandboxFactory.Sandbox memory s = factory.get(factory.create());

        assertLt(uint160(address(s.token0)), uint160(address(s.token1)), "tokens are sorted");
        assertEq(s.token0.balanceOf(visitor), 10_000e18);
        assertEq(s.token1.balanceOf(visitor), 10_000e18);
        assertEq(s.token0.balanceOf(address(s.desk)), 1_000_000e18);
        assertEq(s.token1.balanceOf(address(s.desk)), 1_000_000e18);
        assertGe(s.token0.balanceOf(address(factory)), 100e18, "the first deposit's token0 is set aside");
        assertGe(s.token1.balanceOf(address(factory)), 100e18, "the first deposit's token1 is set aside");
        (uint160 price,,,) = poolManager.getSlot0(_venueKey(s).toId());
        assertEq(price, 2 ** 96, "the venue pool opens at 1:1");
        assertEq(poolManager.getLiquidity(_venueKey(s).toId()), 100e18, "with full-range liquidity");
        (uint160 feed,) = s.oracle.latestPrice();
        assertEq(feed, 2 ** 96, "the oracle opens at 1:1");
    }

    function test_create_twice_keepsSandboxesApart() public {
        vm.startPrank(visitor);
        uint256 first = factory.create();
        uint256 second = factory.create();
        vm.stopPrank();
        vm.prank(stranger);
        uint256 third = factory.create();

        assertEq(factory.sandboxesOf(visitor).length, 2);
        assertEq(factory.sandboxesOf(stranger).length, 1);
        assertEq(factory.sandboxesOf(stranger)[0], third);
        assertTrue(address(factory.get(first).token0) != address(factory.get(second).token0));
        assertEq(factory.get(third).owner, stranger);
    }

    function test_get_unknownId_revertsNotCreated() public {
        vm.expectRevert(SandboxFactory.NotCreated.selector);
        factory.get(0);
        vm.expectRevert(SandboxFactory.NotCreated.selector);
        factory.constructorArgs(0);
    }

    // ---- launch ----

    function test_launch_deploysAtTheMinedHookAddress_andSeedsTheCallersShares() public {
        (uint256 id, SandboxFactory.Sandbox memory s) = _create(visitor);
        bytes memory initCode = _initCode(id);
        (address expected, bytes32 salt) = _mine(initCode);

        vm.expectEmit(address(factory));
        emit SandboxFactory.SandboxLaunched(id, visitor, expected);
        vm.prank(visitor);
        address charter = factory.launch(id, salt, initCode);

        assertEq(charter, expected, "at the mined address");
        assertEq(uint160(charter) & ((1 << 14) - 1), CHARTER_HOOK_FLAGS, "which carries exactly Charter's hook flags");
        assertEq(factory.get(id).charter, charter);
        assertEq(address(s.desk.charter()), charter, "the desk is wired");

        Charter c = Charter(charter);
        assertEq(c.owner(), visitor);
        assertEq(c.guardian(), visitor);
        assertEq(address(c.oracle()), address(s.oracle));
        assertEq(c.timelock(), 60);
        assertEq(address(c.poolKey().hooks), charter);
        assertEq(c.mandate().curator, address(s.desk), "the desk is the curator");
        assertEq(
            keccak256(abi.encode(c.mandate())),
            keccak256(abi.encode(factory.sandboxMandate(address(s.desk)))),
            "under the sandbox mandate"
        );

        uint256 shares = c.balanceOf(visitor, SHARES);
        assertGt(shares, 0, "the first deposit's shares went to the caller");
        assertEq(c.balanceOf(address(factory), SHARES), 0, "none to the factory");
        assertGt(c.nav(), 199e18, "about 100 + 100 at 1:1");
        assertEq(c.epoch().endsAt, block.timestamp + 3 minutes, "epoch 0 is running");
        assertEq(s.token0.balanceOf(visitor), 10_000e18, "the caller's own float is untouched");
    }

    function test_launch_byAStranger_revertsNotSandboxOwner() public {
        (uint256 id,) = _create(visitor);
        bytes memory initCode = _initCode(id);
        (, bytes32 salt) = _mine(initCode);

        vm.expectRevert(SandboxFactory.NotSandboxOwner.selector);
        vm.prank(stranger);
        factory.launch(id, salt, initCode);
    }

    function test_launch_twice_revertsAlreadyLaunched() public {
        (uint256 id,) = _create(visitor);
        bytes memory initCode = _initCode(id);
        (, bytes32 salt) = _mine(initCode);
        vm.startPrank(visitor);
        factory.launch(id, salt, initCode);

        vm.expectRevert(SandboxFactory.AlreadyLaunched.selector);
        factory.launch(id, salt, initCode);
        (, bytes32 nextSalt) = _mine(initCode);
        vm.expectRevert(SandboxFactory.AlreadyLaunched.selector);
        factory.launch(id, nextSalt, initCode);
    }

    function test_launch_unknownId_revertsNotCreated() public {
        vm.expectRevert(SandboxFactory.NotCreated.selector);
        vm.prank(visitor);
        factory.launch(7, 0, "");
    }

    function test_launch_foreignConstructorArgs_revertsForeignInitCode() public {
        (uint256 id, SandboxFactory.Sandbox memory s) = _create(visitor);
        // Genuine Charter code, but under the loose mandate.
        bytes memory loose = abi.encodePacked(
            type(Charter).creationCode,
            abi.encode(poolManager, factory.bindingsOf(id), factory.looseMandate(address(s.desk)))
        );
        // Another sandbox's arguments.
        (uint256 otherId,) = _create(stranger);
        bytes memory others = _initCode(otherId);
        // The right arguments with a byte appended, and with one cut off.
        bytes memory genuine = _initCode(id);
        bytes memory longer = abi.encodePacked(genuine, hex"00");
        bytes memory shorter = new bytes(genuine.length - 1);
        for (uint256 i; i < shorter.length; i++) {
            shorter[i] = genuine[i];
        }

        vm.startPrank(visitor);
        vm.expectRevert(SandboxFactory.ForeignInitCode.selector);
        factory.launch(id, 0, loose);
        vm.expectRevert(SandboxFactory.ForeignInitCode.selector);
        factory.launch(id, 0, others);
        vm.expectRevert(SandboxFactory.ForeignInitCode.selector);
        factory.launch(id, 0, longer);
        vm.expectRevert(SandboxFactory.ForeignInitCode.selector);
        factory.launch(id, 0, shorter);
        vm.expectRevert(SandboxFactory.ForeignInitCode.selector);
        factory.launch(id, 0, "");
    }

    function test_launch_foreignCreationCode_revertsForeignInitCode() public {
        (uint256 id,) = _create(visitor);
        bytes memory args = factory.constructorArgs(id);
        bytes memory notCharter = abi.encodePacked(type(MockOracle).creationCode, args);
        bytes memory tampered = _initCode(id);
        tampered[100] = bytes1(uint8(tampered[100]) ^ 1);

        vm.startPrank(visitor);
        vm.expectRevert(SandboxFactory.ForeignInitCode.selector);
        factory.launch(id, 0, notCharter);
        vm.expectRevert(SandboxFactory.ForeignInitCode.selector);
        factory.launch(id, 0, tampered);
        vm.expectRevert(SandboxFactory.ForeignInitCode.selector);
        factory.launch(id, 0, args);
    }

    /// @dev The sandbox stays launchable: a bad salt costs the owner a transaction, not the sandbox.
    function test_launch_saltWithoutHookFlags_revertsDeployFailed_andCanBeRetried() public {
        (uint256 id,) = _create(visitor);
        bytes memory initCode = _initCode(id);
        (, bytes32 salt) = _mine(initCode);
        bytes32 badSalt = bytes32(uint256(salt) - 1);
        assertTrue(uint160(_create2Address(badSalt, keccak256(initCode))) & ((1 << 14) - 1) != CHARTER_HOOK_FLAGS);

        vm.startPrank(visitor);
        vm.expectRevert(SandboxFactory.DeployFailed.selector);
        factory.launch(id, badSalt, initCode);
        assertEq(factory.get(id).charter, address(0));
        assertTrue(factory.launch(id, salt, initCode) != address(0));
    }

    function test_desk_setCharter_onlyOnce_onlyOperatorOrWirer() public {
        SandboxDesk desk = new SandboxDesk(poolManager, visitor, address(this));
        vm.expectRevert(SandboxDesk.NotOperator.selector);
        vm.prank(stranger);
        desk.setCharter(ICharter(address(1)));

        desk.setCharter(ICharter(address(1)));
        vm.expectRevert(SandboxDesk.CharterAlreadySet.selector);
        vm.prank(visitor);
        desk.setCharter(ICharter(address(2)));

        // The wirer wires and nothing else.
        vm.expectRevert(SandboxDesk.NotOperator.selector);
        desk.rebalance(-600, 600, SwapLeg(false, 0));
    }

    function test_oracle_isMovedByItsNamedOwnerOnly() public {
        SandboxOracle oracle = new SandboxOracle(2 ** 96, visitor);
        vm.expectRevert(SandboxOracle.NotOwner.selector);
        oracle.setTick(10);
        vm.prank(visitor);
        oracle.setTick(0);
        (uint160 price, uint48 updatedAt) = oracle.latestPrice();
        assertEq(price, 2 ** 96);
        assertEq(updatedAt, block.timestamp);
    }

    // ---- mandates ----

    function test_mandates_areValid_andTheLooseOneTightensBack() public view {
        address desk = address(0xDE5C);
        Mandate memory agreed = factory.sandboxMandate(desk);
        Mandate memory loose = factory.looseMandate(desk);
        MandateLib.validate(agreed, 60);
        MandateLib.validate(loose, 60);

        assertTrue(MandateLib.tightens(loose, agreed), "the guardian can tighten from loose back to agreed");
        assertFalse(MandateLib.tightens(agreed, loose), "and never the other way");
        assertEq(loose.maxLossBps, 5_000);
        assertEq(loose.maxDeviation, 5_000);
        loose.maxLossBps = agreed.maxLossBps;
        loose.maxDeviation = agreed.maxDeviation;
        assertEq(keccak256(abi.encode(loose)), keccak256(abi.encode(agreed)), "nothing else differs");

        assertEq(agreed.curator, desk);
        assertEq(agreed.pay.perfFeeBps, 2000);
        assertEq(agreed.pay.aumCapBase, 1_000e18);
        assertEq(agreed.pay.aumCapStep, 500e18);
        assertEq(agreed.pay.vestEpochs, 2);
        assertEq(agreed.pay.settlementGrace, 300);
        assertEq(agreed.epochLength, 180);
        assertEq(agreed.rebalanceBudget, 3);
        assertEq(agreed.cooldown, 10);
        assertEq(agreed.maxDeviation, 100);
        assertEq(agreed.intraBlockDelta, 20);
        assertEq(agreed.minWidth, 120);
        assertEq(agreed.maxWidth, 12_000);
        assertEq(agreed.maxLossBps, 50);
        assertEq(agreed.maxSkewBps, 0);
        assertEq(agreed.oracleMaxAge, 60);
        assertEq(agreed.venue.fee, 500);
        assertEq(agreed.venue.tickSpacing, 10);
        assertEq(address(agreed.venue.hooks), address(0));
    }

    // ---- the gallery, steps a to i of script/demo/gallery.sh, by the sandbox owner ----

    function test_gallery_asTheSandboxOwner_insideOneEpoch() public {
        (uint256 id, SandboxFactory.Sandbox memory s) = _create(visitor);
        Charter charter = _launch(id);
        SandboxDesk desk = s.desk;
        PoolKey memory key = charter.poolKey();
        SwapLeg memory noSwap = SwapLeg({zeroForOne: false, amountIn: 0});
        uint48 epochEndsAt = charter.epoch().endsAt;

        vm.startPrank(visitor);
        s.token0.approve(address(charter), type(uint256).max);
        s.token1.approve(address(charter), type(uint256).max);

        // (a) A deposit at a pushed spot.
        _nextBlock();
        desk.moveTo(key, 150);
        _nextBlock();
        vm.expectPartialRevert(MandateLib.OracleDeviation.selector);
        charter.deposit(10e18, 10e18, 0, visitor);
        desk.moveTo(key, 0);

        // (b) A sane rebalance with a small swap leg.
        _nextBlock();
        desk.rebalance(-600, 600, SwapLeg({zeroForOne: true, amountIn: 0.1e18}));
        assertEq(charter.epoch().rebalances, 1);

        // (c) A fat-finger swap leg, after the cooldown.
        _wait(10);
        vm.expectPartialRevert(MandateLib.MaxLoss.selector);
        desk.rebalance(-600, 600, SwapLeg({zeroForOne: true, amountIn: 40e18}));

        // (d) Pump, then rebalance at the pumped price in a later block.
        desk.moveTo(key, 150);
        _nextBlock();
        vm.expectPartialRevert(MandateLib.OracleDeviation.selector);
        desk.rebalance(-600, 600, noSwap);
        desk.moveTo(key, 0);

        // (e) Push and rebalance in one transaction: inside the feed gate, outside the intra-block one.
        _nextBlock();
        vm.expectPartialRevert(MandateLib.IntraBlockMove.selector);
        desk.moveThenRebalance(key, 40, -600, 600, noSwap);
        desk.rebalance(-600, 600, noSwap);
        assertEq(charter.epoch().rebalances, 2, "the same rebalance with no push in its block");

        // (f) The budget of 3.
        _wait(10);
        desk.rebalance(-600, 600, noSwap);
        _wait(10);
        vm.expectRevert(abi.encodeWithSelector(MandateLib.Budget.selector, 3, 3));
        desk.rebalance(-600, 600, noSwap);

        // (g) A guardian pause stops the curator, not the LP.
        uint256 tenth = charter.balanceOf(visitor, SHARES) / 10;
        charter.pauseCurator();
        vm.expectRevert(ICharter.CuratorIsPaused.selector);
        desk.rebalance(-600, 600, noSwap);
        _withdrawPays(charter, s, tenth);
        charter.unpauseCurator();

        // (h) A looser mandate waits out the timelock.
        _nextBlock();
        charter.proposeMandate(factory.looseMandate(address(desk)));
        uint256 proposedAt = block.timestamp;
        vm.stopPrank();
        vm.expectRevert(abi.encodeWithSelector(ICharter.TimelockActive.selector, proposedAt + 60));
        vm.prank(stranger);
        charter.executeMandate();
        vm.startPrank(visitor);
        _withdrawPays(charter, s, tenth);
        _wait(60);
        vm.stopPrank();
        vm.prank(stranger);
        charter.executeMandate();
        assertEq(charter.mandate().maxLossBps, 5_000, "the loose mandate is in force");
        vm.startPrank(visitor);
        charter.tighten(factory.sandboxMandate(address(desk)));
        assertEq(charter.mandate().maxLossBps, 50, "and the guardian took it straight back");

        // A dead feed stops deposits, never withdrawals.
        s.oracle.freeze();
        _wait(61);
        assertLt(block.timestamp, epochEndsAt, "all of it inside the epoch the launch opened");
        vm.expectRevert(abi.encodeWithSelector(OraclePriceLib.StaleOracle.selector, block.timestamp - 61, 60));
        charter.deposit(10e18, 10e18, 0, visitor);
        _withdrawPays(charter, s, tenth);
        s.oracle.unfreeze();
        vm.stopPrank();

        // (i) Anyone settles.
        vm.warp(epochEndsAt + 2);
        vm.roll(block.number + 1);
        vm.prank(stranger);
        charter.settleEpoch();
        EpochState memory next = charter.epoch();
        assertEq(next.index, 1, "the next epoch is open");
        assertEq(next.rebalances, 0, "with a fresh budget");
        assertEq(charter.trackRecord(address(desk)).length, 1, "and the desk has a record");
    }

    // ---- gas ----

    function test_gas_createAndLaunch_fitUnderFifteenMillion() public {
        vm.startPrank(visitor);
        uint256 id = factory.create();
        uint256 createGas = vm.lastCallGas().gasTotalUsed + 21_000 + 16 * 4;

        bytes memory initCode = _initCode(id);
        (, bytes32 salt) = _mine(initCode);
        bytes memory callData = abi.encodeCall(SandboxFactory.launch, (id, salt, initCode));
        factory.launch(id, salt, initCode);
        uint256 launchGas = vm.lastCallGas().gasTotalUsed + 21_000 + _calldataGas(callData);
        vm.stopPrank();

        console2.log("create gas, with the intrinsic cost:", createGas);
        console2.log("launch gas, with the intrinsic and calldata cost:", launchGas);
        console2.log("launch calldata bytes:", callData.length);
        assertLt(createGas, GAS_BOUND, "create");
        assertLt(launchGas, GAS_BOUND, "launch");
    }

    // ---- helpers ----

    function _create(address who) internal returns (uint256 id, SandboxFactory.Sandbox memory s) {
        vm.prank(who);
        id = factory.create();
        s = factory.get(id);
    }

    function _launch(uint256 id) internal returns (Charter) {
        bytes memory initCode = _initCode(id);
        (, bytes32 salt) = _mine(initCode);
        vm.prank(factory.get(id).owner);
        return Charter(factory.launch(id, salt, initCode));
    }

    /// @dev What the browser builds: the linked creation code, then the arguments the factory names.
    function _initCode(uint256 id) internal view returns (bytes memory) {
        return abi.encodePacked(type(Charter).creationCode, factory.constructorArgs(id));
    }

    /// @dev What the browser mines: the first salt whose CREATE2 address carries exactly Charter's flags.
    function _mine(bytes memory initCode) internal view returns (address hook, bytes32 salt) {
        bytes32 initCodeHash = keccak256(initCode);
        for (uint256 i; i < 1_000_000; i++) {
            hook = _create2Address(bytes32(i), initCodeHash);
            if (uint160(hook) & ((1 << 14) - 1) == CHARTER_HOOK_FLAGS && hook.code.length == 0) {
                return (hook, bytes32(i));
            }
        }
        revert("no salt found");
    }

    /// @dev keccak256(0xff ++ deployer ++ salt ++ initCodeHash) in scratch memory: the miner calls this
    /// thousands of times and must not grow memory each time.
    function _create2Address(bytes32 salt, bytes32 initCodeHash) internal pure returns (address hook) {
        address deployer = CREATE2_DEPLOYER;
        assembly ("memory-safe") {
            let ptr := mload(0x40)
            mstore(ptr, or(shl(160, 0xff), deployer))
            mstore(add(ptr, 0x20), salt)
            mstore(add(ptr, 0x40), initCodeHash)
            hook := and(keccak256(add(ptr, 0x0b), 0x55), 0xffffffffffffffffffffffffffffffffffffffff)
        }
    }

    function _venueKey(SandboxFactory.Sandbox memory s) internal pure returns (PoolKey memory) {
        return PoolKey(Currency.wrap(address(s.token0)), Currency.wrap(address(s.token1)), 500, 10, IHooks(address(0)));
    }

    function _withdrawPays(Charter charter, SandboxFactory.Sandbox memory s, uint256 shares) internal {
        uint256 before0 = s.token0.balanceOf(visitor);
        uint256 before1 = s.token1.balanceOf(visitor);
        charter.withdraw(shares, 0, 0, visitor);
        assertGt(s.token0.balanceOf(visitor), before0, "the withdrawal paid token0");
        assertGt(s.token1.balanceOf(visitor), before1, "the withdrawal paid token1");
    }

    function _nextBlock() internal {
        _wait(1);
    }

    function _wait(uint256 secs) internal {
        vm.warp(block.timestamp + secs);
        vm.roll(block.number + 1);
    }

    /// @dev 4 gas a zero byte, 16 a non-zero one.
    function _calldataGas(bytes memory data) internal pure returns (uint256 gas) {
        for (uint256 i; i < data.length; i++) {
            gas += data[i] == 0 ? 4 : 16;
        }
    }
}
