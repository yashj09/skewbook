// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";

import {Charter} from "../../src/Charter.sol";
import {SwapLeg} from "../../src/interfaces/ICharter.sol";
import {Mandate} from "../../src/libraries/MandateLib.sol";
import {EpochRecord, EpochState, Tranche} from "../../src/libraries/ParLite.sol";
import {MockOracle} from "../../src/oracles/MockOracle.sol";

import {PriceMover} from "../utils/PriceMover.sol";

/// @notice Drives one Charter through everything its callers can do, in random order: LPs deposit,
/// withdraw and transfer shares; a market moves spot; the curator rebalances, with and without a swap leg;
/// anyone settles, on time or late; the guardian pulls to idle, pauses and cancels; the owner proposes and
/// unpauses; the feed moves, goes stale and comes back.
/// @dev Gated calls may revert (a gate, a stale feed, the cap, a cooldown) and are left to: forge's call
/// metrics then count how many went through across every run. A withdrawal by a holder must never revert,
/// so the handler catches it and counts the failure for the invariants to read; likewise a settlement that
/// releases fee shares it must not.
contract CharterHandler is Test {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    uint256 internal constant WAD = 1e18;
    uint256 internal constant SHARES = 0;

    Charter public immutable charter;
    IPoolManager public immutable manager;
    MockOracle public immutable oracle;
    PriceMover public immutable market;
    address public immutable curator;
    address public immutable guardian;
    address public immutable owner;
    /// Deployed the mock feed, so the only one who can move it.
    address public immutable feedOwner;
    PoolKey internal key;
    address[] internal lps;

    /// The handler keeps its own clock: a warp inside one call is not carried into the next.
    uint256 public time;
    uint256 public blockNumber;

    uint256 public withdrawFailures;
    uint256 public lateReleases;
    uint256 public releasesOfGivenBackGains;
    uint256 public settlements;
    uint256 public onTimeSettlements;
    uint256 public settlementsThatPaid;
    uint256 public settlementsThatBurned;
    uint256 public settlementsThatReleased;
    uint256 public rebalances;
    uint256 public deposits;
    uint256 public withdrawals;

    constructor(
        Charter charter_,
        MockOracle oracle_,
        PriceMover market_,
        address curator_,
        address guardian_,
        address owner_,
        address feedOwner_,
        address[] memory lps_
    ) {
        charter = charter_;
        manager = charter_.poolManager();
        oracle = oracle_;
        market = market_;
        curator = curator_;
        guardian = guardian_;
        owner = owner_;
        feedOwner = feedOwner_;
        key = charter_.poolKey();
        lps = lps_;
        time = block.timestamp;
        blockNumber = block.number;
    }

    modifier onTheClock() {
        vm.warp(time);
        vm.roll(blockNumber);
        _;
    }

    /// @notice Everyone who may hold shares outside Charter's escrow and the dead shares.
    function holders() external view returns (address[] memory all) {
        all = new address[](lps.length + 1);
        for (uint256 i; i < lps.length; i++) {
            all[i] = lps[i];
        }
        all[lps.length] = curator;
    }

    // ---------------------------------------------------------------- LPs

    function deposit(uint256 lpSeed, uint256 amount0, uint256 amount1) external onTheClock {
        address lp = lps[lpSeed % lps.length];
        amount0 = bound(amount0, 0, 60e18);
        amount1 = bound(amount1, 0, 60e18);
        vm.prank(lp);
        charter.deposit(amount0, amount1, 0, lp);
        deposits++;
    }

    /// @dev The curator may withdraw released fee shares like any holder.
    function withdraw(uint256 holderSeed, uint256 shares) external onTheClock {
        address holder = holderSeed % (lps.length + 1) == lps.length ? curator : lps[holderSeed % (lps.length + 1)];
        uint256 balance = charter.balanceOf(holder, SHARES);
        if (balance == 0) return;
        shares = bound(shares, 1, balance);
        vm.prank(holder);
        try charter.withdraw(shares, 0, 0, holder) {
            withdrawals++;
        } catch {
            withdrawFailures++;
        }
    }

    function transferShares(uint256 fromSeed, uint256 toSeed, uint256 shares) external onTheClock {
        address from = lps[fromSeed % lps.length];
        address to = lps[toSeed % lps.length];
        uint256 balance = charter.balanceOf(from, SHARES);
        if (balance == 0) return;
        vm.prank(from);
        charter.transfer(to, SHARES, bound(shares, 1, balance));
    }

    // ---------------------------------------------------------------- the market and the feed

    /// @dev Spot to anywhere within 400 ticks of where it is. Through the vault's liquidity it pays and
    /// leaves fees; with nothing in range it is free.
    function trade(uint256 tickSeed) external onTheClock {
        int24 target = _spot() + int24(int256(bound(tickSeed, 0, 800))) - 400;
        try market.moveTo(key, _clamp(target)) {} catch {}
    }

    /// @dev Round trips through the vault that end where they started: fees and no net move, the volume
    /// that pays a curator.
    function wash(uint256 rounds, uint256 ticks) external onTheClock {
        rounds = bound(rounds, 1, 5);
        int24 width = int24(int256(bound(ticks, 10, 200)));
        int24 start = _spot();
        for (uint256 i; i < rounds; i++) {
            try market.moveTo(key, _clamp(start + width)) {} catch {}
            try market.moveTo(key, start) {} catch {}
        }
    }

    function arbitrageToFeed() external onTheClock {
        try market.moveTo(key, TickMath.getTickAtSqrtPrice(oracle.sqrtPriceX96())) {} catch {}
    }

    function moveFeed(uint256 tickSeed) external onTheClock {
        int24 target = _feedTick() + int24(int256(bound(tickSeed, 0, 300))) - 150;
        vm.prank(feedOwner);
        oracle.setTick(_clamp(target));
    }

    function markFeedToSpot() external onTheClock {
        (uint160 sqrtPriceX96,,,) = manager.getSlot0(key.toId());
        vm.prank(feedOwner);
        oracle.setSqrtPriceX96(sqrtPriceX96);
    }

    /// @dev Stale one time in four, so the run spends time on both sides.
    function freezeFeed(uint256 seed) external onTheClock {
        vm.prank(feedOwner);
        if (seed % 4 == 0) oracle.freeze();
        else oracle.unfreeze();
    }

    // ---------------------------------------------------------------- the curator

    /// @dev In a block of its own, as a curator's transaction usually is; the gallery covers same-block pushes.
    function rebalance(uint256 centerSeed, uint256 halfWidthSeed, uint256 amountIn, bool zeroForOne) external {
        time += 2;
        blockNumber += 1;
        vm.warp(time);
        vm.roll(blockNumber);
        int24 spacing = key.tickSpacing;
        int24 halfWidth = int24(int256(bound(halfWidthSeed, 1, 20))) * spacing;
        int24 center = _spot() / spacing * spacing + (int24(int256(bound(centerSeed, 0, 6))) - 3) * spacing;
        uint128 leg = amountIn % 3 == 0 ? uint128(bound(amountIn, 1e15, 2e18)) : 0;
        vm.prank(curator);
        charter.rebalance(
            _clamp(center - halfWidth), _clamp(center + halfWidth), SwapLeg({zeroForOne: zeroForOne, amountIn: leg})
        );
        rebalances++;
    }

    // ---------------------------------------------------------------- anyone

    /// @dev Waits for the epoch's end first if it has not come, then settles up to two hours after it, so
    /// about half land inside the one-hour grace. Records whether the settlement released fee shares it must
    /// not: any at a late settlement, or any once the vault has given back the gain the oldest tranche paid
    /// for (the closing ratio at or below the bottom of its span `m0` and short of its top `m1`), where the
    /// clawback burns every tranche whole. A span rounding can leave a single point wide (`m0 == m1`) is
    /// held, not given back, at a ratio equal to it.
    function settle(uint256 offsetSeed) external {
        if (charter.totalShares() == 0) return;
        EpochState memory e = charter.epoch();
        if (time < e.endsAt) {
            time = e.endsAt + bound(offsetSeed, 0, 2 hours);
            blockNumber += 1;
        }
        vm.warp(time);
        vm.roll(blockNumber);
        Tranche[] memory before = charter.escrow();
        uint256 curatorBefore = charter.balanceOf(curator, SHARES);
        uint256 supplyBefore = charter.totalShares();
        bool late = time > uint256(e.endsAt) + e.pay.settlementGrace;
        EpochRecord memory r = charter.settleEpoch();
        settlements++;
        if (!late) onTimeSettlements++;
        if (r.feePaid > 0) settlementsThatPaid++;
        if (charter.totalShares() < supplyBefore) settlementsThatBurned++;
        uint256 released = charter.balanceOf(curator, SHARES) - curatorBefore;
        if (released > 0) {
            settlementsThatReleased++;
            if (late) lateReleases++;
            uint256 ratio = r.hodlEnd == 0 ? 0 : FullMath.mulDiv(r.navEnd, WAD, r.hodlEnd);
            if (before.length > 0 && ratio <= before[0].m0 && ratio < before[0].m1) releasesOfGivenBackGains++;
        }
    }

    // ---------------------------------------------------------------- roles

    function pullToIdle() external onTheClock {
        vm.prank(guardian);
        charter.pullToIdle();
    }

    /// @dev Paused one time in four.
    function pause(uint256 seed) external onTheClock {
        if (seed % 4 == 0) {
            vm.prank(guardian);
            charter.pauseCurator();
        } else {
            vm.prank(owner);
            charter.unpauseCurator();
        }
    }

    function proposeMandate(uint256 feeSeed, uint256 vestSeed) external onTheClock {
        Mandate memory next = charter.mandate();
        next.pay.perfFeeBps = uint16(bound(feeSeed, 0, 5_000));
        next.pay.vestEpochs = uint8(bound(vestSeed, 1, 4));
        vm.prank(owner);
        charter.proposeMandate(next);
    }

    function executeMandate() external onTheClock {
        charter.executeMandate();
    }

    function cancelMandate() external onTheClock {
        vm.prank(guardian);
        charter.cancelMandate();
    }

    // ---------------------------------------------------------------- time

    function wait(uint256 secondsSeed) external {
        time += bound(secondsSeed, 1, 2 days);
        blockNumber += 1;
    }

    /// @dev To the running epoch's end plus up to two hours: about half of these land inside the grace.
    function waitForEpochEnd(uint256 offsetSeed) external {
        uint256 endsAt = charter.epoch().endsAt;
        if (endsAt > time) time = endsAt;
        time += bound(offsetSeed, 0, 2 hours);
        blockNumber += 1;
    }

    function nextBlock() external {
        time += 2;
        blockNumber += 1;
    }

    // ---------------------------------------------------------------- helpers

    function _spot() internal view returns (int24 tick) {
        (, tick,,) = manager.getSlot0(key.toId());
    }

    function _feedTick() internal view returns (int24) {
        return TickMath.getTickAtSqrtPrice(oracle.sqrtPriceX96());
    }

    function _clamp(int24 tick) internal pure returns (int24) {
        if (tick < -60_000) return -60_000;
        if (tick > 60_000) return 60_000;
        return tick;
    }
}
