// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {OraclePrice} from "./OraclePrice.sol";

/// @title SkewOracle
/// @notice Self-maintained truncated oracle fallback for NoOp hooks whose `slot0.tick` never moves.
/// @dev Caps per-timestamp tick movement at `maxStepTicks` and ignores intra-timestamp steps so a stale
///      external feed falls back safely without single-block flash-move manipulation.
library SkewOracle {
    uint16 internal constant DEFAULT_MAX_STEP_TICKS = 150;

    struct Observation {
        int56 tickCumulative;
        uint48 lastTimestamp;
        int24 lastTruncatedTick;
        uint16 maxStepTicks;
    }

    error InvalidMaxStepTicks();

    /// @notice Initialize observation at pool initialization or migration.
    function seed(Observation storage self, int24 initialTick, uint48 timestamp, uint16 maxStepTicks) internal {
        if (maxStepTicks == 0) revert InvalidMaxStepTicks();
        self.tickCumulative = 0;
        self.lastTimestamp = timestamp;
        self.lastTruncatedTick = _clampToTickBounds(initialTick);
        self.maxStepTicks = maxStepTicks;
    }

    /// @notice Record a new observation, clamping step movement per distinct timestamp.
    function record(Observation storage self, int24 observedTick, uint48 timestamp)
        internal
        returns (int24 truncatedTick)
    {
        if (timestamp <= self.lastTimestamp) {
            return self.lastTruncatedTick;
        }

        uint48 dt = timestamp - self.lastTimestamp;
        int24 prev = self.lastTruncatedTick;
        self.tickCumulative += int56(prev) * int56(uint56(dt));

        int24 diff = observedTick - prev;
        int24 step = int24(uint24(self.maxStepTicks));
        if (diff > step) diff = step;
        if (diff < -step) diff = -step;

        truncatedTick = _clampToTickBounds(prev + diff);
        self.lastTruncatedTick = truncatedTick;
        self.lastTimestamp = timestamp;
    }

    /// @notice Return the current truncated price as an `OraclePrice` fallback.
    function fallbackPrice(Observation storage self) internal view returns (OraclePrice) {
        return OraclePrice.wrap(TickMath.getSqrtPriceAtTick(self.lastTruncatedTick));
    }

    /// @notice Expose time-weighted average tick anchored cleanly against an older checkpoint.
    function averageTick(Observation storage self, int56 olderCumulative, uint32 windowSeconds, uint48 currentTs)
        internal
        view
        returns (int24)
    {
        if (windowSeconds == 0) return self.lastTruncatedTick;
        int56 currentCum = self.tickCumulative;
        if (currentTs > self.lastTimestamp) {
            currentCum += int56(self.lastTruncatedTick) * int56(uint56(currentTs - self.lastTimestamp));
        }
        return int24((currentCum - olderCumulative) / int56(uint56(windowSeconds)));
    }

    function _clampToTickBounds(int24 tick) private pure returns (int24) {
        if (tick < TickMath.MIN_TICK) return TickMath.MIN_TICK;
        if (tick > TickMath.MAX_TICK) return TickMath.MAX_TICK;
        return tick;
    }
}
