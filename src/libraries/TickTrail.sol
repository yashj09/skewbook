// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

/// @notice One storage slot of price memory, written at most once per block from `beforeSwap`, and only by a
/// swap that starts with liquidity at spot: one that does not is free and says nothing about price.
struct Trail {
    /// The pool tick before the first such swap of block `blockNumber`.
    int24 blockOpenTick;
    /// Follows the block-open tick, moving at most `MAX_STEP` per observed block.
    int24 truncatedTick;
    uint48 blockNumber;
}

/// @notice Block-open tick and a truncated multi-block tick, in the spirit of OpenZeppelin's
/// `BaseOracleHook` truncation but without the observation ring: Charter needs "where was price at the
/// open of this block" and "where has price been allowed to drift to", not a TWAP over arbitrary windows.
library TickTrail {
    /// @dev Per observed block, not per elapsed block. A quiet pool must not let one end-of-block push
    /// drag the truncated tick the whole way at the next open.
    int24 internal constant MAX_STEP = 50;

    function seed(int24 tick, uint48 blockNumber) internal pure returns (Trail memory) {
        return Trail({blockOpenTick: tick, truncatedTick: tick, blockNumber: blockNumber});
    }

    /// @notice Fold the pre-swap spot tick of a block's first swap into the trail.
    /// @dev Later swaps in the same block return `trail` unchanged, so the block-open tick is the one the
    /// block opened at. Callers may still skip the call (and its SSTORE) when `trail.blockNumber == blockNumber`.
    function observe(Trail memory trail, int24 preSwapTick, uint48 blockNumber) internal pure returns (Trail memory) {
        if (trail.blockNumber == blockNumber) return trail;
        int24 step = preSwapTick - trail.truncatedTick;
        if (step > MAX_STEP) step = MAX_STEP;
        else if (step < -MAX_STEP) step = -MAX_STEP;
        return Trail({blockOpenTick: preSwapTick, truncatedTick: trail.truncatedTick + step, blockNumber: blockNumber});
    }

    /// @notice The block-open tick as of now.
    /// @dev If no swap the trail records has hit the pool in this block, the stored value is from an older
    /// block and the open is taken as the current spot. Liquidity changes do not move price, but a free swap
    /// with nothing in range may have, so a rebalance after one is bounded by `maxDeviation`, not by
    /// `intraBlockDelta` (DESIGN.md, the backrun bound).
    function blockOpenTick(Trail memory trail, int24 spotTick, uint48 blockNumber) internal pure returns (int24) {
        return trail.blockNumber == blockNumber ? trail.blockOpenTick : spotTick;
    }
}
