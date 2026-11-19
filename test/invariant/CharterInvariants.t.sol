// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {StdInvariant} from "forge-std/StdInvariant.sol";
import {IERC20} from "forge-std/interfaces/IERC20.sol";

import {TransientStateLibrary} from "@uniswap/v4-core/src/libraries/TransientStateLibrary.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";

import {Mandate} from "../../src/libraries/MandateLib.sol";
import {Holdings} from "../../src/libraries/ShareMath.sol";

import {CharterFixture} from "../utils/CharterFixture.sol";
import {PriceMover} from "../utils/PriceMover.sol";
import {CharterHandler} from "./CharterHandler.sol";

/// @notice What holds after any sequence of what Charter's callers can do (see `CharterHandler`):
/// every holder can always take everything out, the share ledger adds up, Charter never leaves an open
/// PoolManager delta or holds an ERC-20, and a fee share reaches the curator only on time and only while
/// the vault holds at least part of the gain it paid for.
/// forge-config: default.invariant.runs = 128
/// forge-config: default.invariant.depth = 300
/// forge-config: default.invariant.fail-on-revert = false
contract CharterInvariantTest is StdInvariant, CharterFixture {
    using TransientStateLibrary for *;

    CharterHandler internal handler;

    function setUp() public override {
        super.setUp();
        // A short term so fees vest inside a run.
        Mandate memory m = charter.mandate();
        m.pay.vestEpochs = 2;
        _replaceMandate(m);

        address[] memory lps = new address[](4);
        lps[0] = alice;
        for (uint256 i = 1; i < lps.length; i++) {
            lps[i] = makeAddr(string.concat("lp", vm.toString(i)));
            _fund(lps[i], 1_000e18);
        }
        _fundVault();

        PriceMover market = new PriceMover(poolManager);
        IERC20(Currency.unwrap(currency0)).transfer(address(market), 1_000_000e18);
        IERC20(Currency.unwrap(currency1)).transfer(address(market), 1_000_000e18);

        handler = new CharterHandler(charter, oracle, market, curator, guardian, owner, address(this), lps);
        targetContract(address(handler));
    }

    /// @notice Every holder, one after another, withdraws their whole balance, whatever the pause flag, a
    /// pending mandate, the feed or the epoch say. Run on a snapshot and rolled back.
    function invariant_everyHolderCanAlwaysWithdrawEverything() public {
        assertEq(handler.withdrawFailures(), 0, "a holder's withdrawal reverted inside the run");
        address[] memory holders = handler.holders();
        uint256 snapshot = vm.snapshotState();
        for (uint256 i; i < holders.length; i++) {
            uint256 balance = charter.balanceOf(holders[i], SHARES);
            if (balance == 0) continue;
            vm.prank(holders[i]);
            (bool ok, bytes memory reason) =
                address(charter).call(abi.encodeCall(charter.withdraw, (balance, 0, 0, holders[i])));
            assertTrue(ok, string.concat("a full withdrawal reverted: ", vm.toString(reason)));
            assertEq(charter.balanceOf(holders[i], SHARES), 0, "and took every share");
        }
        vm.revertToState(snapshot);
    }

    /// @notice LPs, the curator, Charter's escrow and the dead shares hold every share there is.
    function invariant_shareBalancesSumToTheSupply() public view {
        address[] memory holders = handler.holders();
        uint256 sum = charter.balanceOf(address(charter), SHARES) + charter.balanceOf(address(0), SHARES);
        for (uint256 i; i < holders.length; i++) {
            sum += charter.balanceOf(holders[i], SHARES);
        }
        assertEq(sum, charter.totalShares(), "share balances sum to the supply");
    }

    /// @notice Between calls the PoolManager is locked with no open delta for Charter, Charter holds no
    /// ERC-20 (every token is a claim or in the position), and its claims are backed by tokens the
    /// PoolManager holds.
    function invariant_noOpenDeltaAndClaimsAreBacked() public view {
        assertFalse(poolManager.isUnlocked(), "the PoolManager is locked between calls");
        assertEq(poolManager.getNonzeroDeltaCount(), 0, "with no open delta");
        assertEq(poolManager.currencyDelta(address(charter), currency0), 0, "none for Charter in currency0");
        assertEq(poolManager.currencyDelta(address(charter), currency1), 0, "nor currency1");
        assertEq(currency0.balanceOf(address(charter)), 0, "Charter holds no currency0");
        assertEq(currency1.balanceOf(address(charter)), 0, "nor currency1");
        Holdings memory h = charter.holdings();
        assertLe(h.idle0, currency0.balanceOf(address(poolManager)), "currency0 claims are backed");
        assertLe(h.idle1, currency1.balanceOf(address(poolManager)), "currency1 claims are backed");
    }

    /// @notice A fee share reaches the curator only at an on-time settlement, and never once the vault has
    /// given back the whole gain the oldest tranche paid for: there the clawback burns every tranche whole.
    function invariant_feeSharesVestOnlyOnTimeAndWhileTheirGainHolds() public view {
        assertEq(handler.lateReleases(), 0, "a late settlement released fee shares");
        assertEq(handler.releasesOfGivenBackGains(), 0, "fee shares vested after their gain was given back");
    }

    /// @dev Printed with -vv at the end of each run: what the run actually reached.
    function afterInvariant() external {
        emit log_named_uint("deposits", handler.deposits());
        emit log_named_uint("withdrawals", handler.withdrawals());
        emit log_named_uint("rebalances", handler.rebalances());
        emit log_named_uint("settlements", handler.settlements());
        emit log_named_uint("on time", handler.onTimeSettlements());
        emit log_named_uint("that paid a fee", handler.settlementsThatPaid());
        emit log_named_uint("that burned", handler.settlementsThatBurned());
        emit log_named_uint("that released", handler.settlementsThatReleased());
    }
}
