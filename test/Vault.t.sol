// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "forge-std/interfaces/IERC20.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";

import {Charter} from "../src/Charter.sol";
import {ICharter} from "../src/interfaces/ICharter.sol";
import {Mandate, MandateLib} from "../src/libraries/MandateLib.sol";
import {Holdings, ShareMath} from "../src/libraries/ShareMath.sol";

import {CharterFixture} from "./utils/CharterFixture.sol";

/// @notice The share ledger through the hook: in-kind deposits and withdrawals, the initial range, fee
/// collection before a slice is cut, and holdings that only the PoolManager can change.
contract VaultTest is CharterFixture {
    address internal bob = makeAddr("bob");
    address internal carol = makeAddr("carol");

    function setUp() public override {
        super.setUp();
        _fund(bob, 1_000e18);
        _fund(carol, 1_000e18);
    }

    // ---------------------------------------------------------------- initial range

    function test_firstDeposit_deploysOnTheWidestMandateRangeAroundTheOpeningTick() public {
        Holdings memory h = charter.holdings();
        assertEq(h.tickLower, -6_000, "half of maxWidth below the opening tick");
        assertEq(h.tickUpper, 6_000, "and half above");
        assertEq(h.liquidity, 0, "nothing is deployed before the first deposit");

        vm.prank(alice);
        (uint256 shares, uint256 used0, uint256 used1) = charter.deposit(SEED, SEED, 0, alice);
        assertEq(used0, SEED, "the first deposit takes its whole budget");
        assertEq(used1, SEED, "on both sides");
        assertEq(shares + ShareMath.DEAD_SHARES, SEED, "sqrt(amount0 * amount1) shares, dead shares included");

        h = charter.holdings();
        assertGt(h.liquidity, 0, "the vault is in range from the first deposit, with no rebalance");
        assertLt(h.idle0 + h.idle1, SEED / 1e9, "a balanced seed at a centred spot leaves only dust idle");
    }

    function test_initialRange_floorsANegativeOpeningTick() public {
        oracle.setTick(-1_230);
        Holdings memory h = _deployCharter(_defaultMandate(), 0x5555).holdings();
        assertEq(h.tickLower, -7_260, "the opening tick floors to -1_260, then 6_000 below");
        assertEq(h.tickUpper, 4_740, "and 12_000 wide, so the opening tick is inside");
    }

    function test_initialRange_isClampedToTheUsableTicks() public {
        Mandate memory wide = _defaultMandate();
        wide.maxWidth = 1_800_000;
        Charter second = _deployCharter(wide, 0x5555);
        Holdings memory h = second.holdings();
        assertEq(h.tickLower, TickMath.minUsableTick(60), "a maxWidth past the tick range stops at the edge");
        assertEq(h.tickUpper, TickMath.maxUsableTick(60), "on both sides");

        _approveCharterAt(alice, address(second));
        vm.prank(alice);
        second.deposit(SEED, SEED, 0, alice);
        assertGt(second.holdings().liquidity, 0, "and the first deposit still lands");
    }

    // ---------------------------------------------------------------- round trips

    function testFuzz_depositWithdraw_neverReturnsMoreThanPaid(uint256 amount0Max, uint256 amount1Max) public {
        _fundVault();
        amount0Max = bound(amount0Max, 1e6, 300e18);
        amount1Max = bound(amount1Max, 1e6, 300e18);

        vm.prank(bob);
        (uint256 shares, uint256 paid0, uint256 paid1) = charter.deposit(amount0Max, amount1Max, 0, bob);
        vm.prank(bob);
        (uint256 out0, uint256 out1) = charter.withdraw(shares, 0, 0, bob);

        assertLe(out0, paid0, "currency0: a round trip never profits");
        assertLe(out1, paid1, "currency1: a round trip never profits");
    }

    /// @dev The test contract is the depositor and the market. Whether it pushes spot before depositing and
    /// unwinds after, or deposits and then pushes, it ends no richer at the oracle. The feed gate is opened so
    /// this holds at any spot, not only within `maxDeviation`: it is the in-kind slice that leaves nothing to
    /// take.
    function testFuzz_depositAroundAPricePush_endsNoRicher(
        uint256 amount0Max,
        uint256 amount1Max,
        uint256 push,
        bool zeroForOne,
        bool pushFirst
    ) public {
        _openFeedGate();
        _fundVault();
        amount0Max = bound(amount0Max, 1e6, 200e18);
        amount1Max = bound(amount1Max, 1e6, 200e18);
        push = bound(push, 1e15, 150e18);
        uint256 valueBefore = _walletValue(address(this));

        uint256 shares;
        uint256 pushedOut;
        if (pushFirst) {
            pushedOut = _swapOnCharter(zeroForOne, push);
            (shares,,) = charter.deposit(amount0Max, amount1Max, 0, address(this));
        } else {
            (shares,,) = charter.deposit(amount0Max, amount1Max, 0, address(this));
            pushedOut = _swapOnCharter(zeroForOne, push);
        }
        if (pushFirst) _swapOnCharter(!zeroForOne, pushedOut);
        charter.withdraw(shares, 0, 0, address(this));
        if (!pushFirst) _swapOnCharter(!zeroForOne, pushedOut);

        assertLe(_walletValue(address(this)), valueBefore, "no ordering of push, deposit and withdraw pays");
    }

    /// @dev The same push with the mandate's own gate: a deposit after a push either goes through with spot
    /// inside `maxDeviation` of the feed or reverts `OracleDeviation` with it outside, and the pusher ends no
    /// richer either way.
    function testFuzz_depositAfterAPricePush_isGatedAndEndsNoRicher(
        uint256 amount0Max,
        uint256 amount1Max,
        uint256 push,
        bool zeroForOne
    ) public {
        _fundVault();
        amount0Max = bound(amount0Max, 1e6, 200e18);
        amount1Max = bound(amount1Max, 1e6, 200e18);
        push = bound(push, 1e15, 150e18);
        uint256 valueBefore = _walletValue(address(this));

        uint256 pushedOut = _swapOnCharter(zeroForOne, push);
        bool inside = _distance(_spotTick(), _oracleTick()) <= charter.mandate().maxDeviation;
        try charter.deposit(amount0Max, amount1Max, 0, address(this)) returns (uint256 shares, uint256, uint256) {
            assertTrue(inside, "a deposit only goes through with spot inside the feed gate");
            _swapOnCharter(!zeroForOne, pushedOut);
            charter.withdraw(shares, 0, 0, address(this));
        } catch (bytes memory reason) {
            assertFalse(inside, "and only reverts with spot outside it");
            assertEq(bytes4(reason), MandateLib.OracleDeviation.selector, "on the feed gate");
            _swapOnCharter(!zeroForOne, pushedOut);
        }
        assertLe(_walletValue(address(this)), valueBefore, "the push never pays");
    }

    /// @dev Spot sizes the request and must be read exactly as `Pool.modifyLiquidity` charges, with spot
    /// below, inside or above the range. The feed gate is opened so every branch is reachable.
    function testFuzz_deposit_pullsNoMoreThanTheBudgetAtAnySpot(
        uint256 push,
        bool zeroForOne,
        uint256 amount0Max,
        uint256 amount1Max
    ) public {
        _openFeedGate();
        _fundVault();
        push = bound(push, 0, 150e18);
        if (push > 0) _swapOnCharter(zeroForOne, push);
        amount0Max = bound(amount0Max, 0, 200e18);
        amount1Max = bound(amount1Max, 0, 200e18);
        uint256 balance0 = currency0.balanceOf(bob);
        uint256 balance1 = currency1.balanceOf(bob);

        vm.prank(bob);
        try charter.deposit(amount0Max, amount1Max, 0, bob) returns (uint256, uint256 used0, uint256 used1) {
            assertLe(used0, amount0Max, "currency0 pulled stays inside the budget");
            assertLe(used1, amount1Max, "currency1 pulled stays inside the budget");
            // A charge read off the wrong branch overstates the position: safe, but it sells short.
            assertTrue(
                amount0Max - used0 <= 1e6 || amount1Max - used1 <= 1e6, "and the binding side is spent to the dust"
            );
            assertEq(balance0 - currency0.balanceOf(bob), used0, "and is what the deposit reports");
            assertEq(balance1 - currency1.balanceOf(bob), used1, "on both sides");
        } catch (bytes memory reason) {
            assertEq(reason, abi.encodeWithSelector(ShareMath.DepositTooSmall.selector), "only a dust budget fails");
        }
    }

    /// @dev The fuzz above shows the unlock never pulls more than the budget. Should it ever report that it
    /// did, the deposit reverts: here the PoolManager's answer is mocked to one unit over on either side.
    function test_deposit_revertsIfTheUnlockReportsPullingMoreThanTheBudget() public {
        _fundVault();
        bytes memory unlock = abi.encodeWithSelector(IPoolManager.unlock.selector);

        vm.mockCall(address(poolManager), unlock, abi.encode(abi.encode(uint256(1e18), uint256(10e18 + 1), uint256(0))));
        vm.prank(bob);
        vm.expectRevert(ICharter.Slippage.selector);
        charter.deposit(10e18, 10e18, 0, bob);

        vm.mockCall(address(poolManager), unlock, abi.encode(abi.encode(uint256(1e18), uint256(0), uint256(10e18 + 1))));
        vm.prank(bob);
        vm.expectRevert(ICharter.Slippage.selector);
        charter.deposit(10e18, 10e18, 0, bob);

        vm.mockCall(address(poolManager), unlock, abi.encode(abi.encode(uint256(1e18), uint256(10e18), uint256(10e18))));
        vm.prank(bob);
        (uint256 shares,,) = charter.deposit(10e18, 10e18, 0, bob);
        assertEq(shares, 1e18, "exactly the budget is accepted");
        vm.clearMockedCalls();
    }

    // ---------------------------------------------------------------- what counts as holdings

    function test_donationToTheHook_doesNotChangeNav() public {
        uint256 aliceShares = _fundVault();
        uint256 navBefore = charter.nav();
        bytes memory holdingsBefore = abi.encode(charter.holdings());

        IERC20(Currency.unwrap(currency0)).transfer(address(charter), 50e18);
        IERC20(Currency.unwrap(currency1)).transfer(address(charter), 50e18);

        assertEq(charter.nav(), navBefore, "tokens sent to the hook's address are not NAV");
        assertEq(abi.encode(charter.holdings()), holdingsBefore, "nor holdings");

        vm.prank(alice);
        (uint256 out0, uint256 out1) = charter.withdraw(aliceShares, 0, 0, alice);
        assertLe(out0, SEED, "and no share can withdraw them");
        assertLe(out1, SEED, "on either side");
    }

    function test_feeCollection_isSharedByEveryShareAndNotSoldToALateJoiner() public {
        uint256 aliceShares = _fundVault();
        vm.prank(bob);
        (uint256 bobShares, uint256 bobPaid0, uint256 bobPaid1) = charter.deposit(50e18, 50e18, 0, bob);

        _washVolume(10, 5e18);

        vm.prank(carol);
        (uint256 carolShares, uint256 carolPaid0, uint256 carolPaid1) = charter.deposit(50e18, 50e18, 0, carol);
        assertGt(charter.epoch().fees0 + charter.epoch().fees1, 0, "the joiner's deposit collected the fees first");
        vm.prank(carol);
        (uint256 carolOut0, uint256 carolOut1) = charter.withdraw(carolShares, 0, 0, carol);
        assertLe(carolOut0, carolPaid0, "a joiner paid in kind for the fees already earned");
        assertLe(carolOut1, carolPaid1, "so she takes none of them out");

        vm.prank(alice);
        (uint256 alice0, uint256 alice1) = charter.withdraw(aliceShares, 0, 0, alice);
        vm.prank(bob);
        (uint256 bob0, uint256 bob1) = charter.withdraw(bobShares, 0, 0, bob);

        uint256 aliceGain = _quote(alice0, alice1) - _quote(SEED, SEED);
        uint256 bobGain = _quote(bob0, bob1) - _quote(bobPaid0, bobPaid1);
        assertGt(bobGain, 0, "the fees reached the second depositor");
        assertApproxEqRel(
            aliceGain * bobShares / aliceShares, bobGain, 1e9, "and per share every holder earned the same"
        );
    }

    /// @dev A mandate whose feed gate admits any spot. Only `maxDeviation` changes, and it applies at once.
    function _openFeedGate() internal {
        Mandate memory m = charter.mandate();
        m.maxDeviation = type(uint24).max;
        _replaceMandate(m);
    }

    function _approveCharterAt(address who, address at) internal {
        vm.startPrank(who);
        IERC20(Currency.unwrap(currency0)).approve(at, type(uint256).max);
        IERC20(Currency.unwrap(currency1)).approve(at, type(uint256).max);
        vm.stopPrank();
    }
}
