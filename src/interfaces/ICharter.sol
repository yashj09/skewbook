// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";

import {Mandate} from "../libraries/MandateLib.sol";
import {Holdings} from "../libraries/ShareMath.sol";
import {EpochRecord, EpochState, Tenure, Tranche} from "../libraries/ParLite.sol";

/// @notice The optional trade inside a rebalance, on the mandate's venue. `amountIn == 0` means no swap.
/// @dev No minimum-out: the oracle-measured `maxLossBps` is the bound, and it cannot be fat-fingered.
struct SwapLeg {
    bool zeroForOne;
    uint128 amountIn;
}

/// @notice A curator-signed rebalance order executable by any relayer under the vault's EIP-712 domain.
/// @dev Inherits `oracleMaxAge` and the external `venue` from the active mandate.
struct RebalanceIntent {
    int24 tickLower;
    int24 tickUpper;
    bool zeroForOne;
    uint128 amountIn;
    uint256 nonce;
    uint48 deadline;
}

/// @notice Everything a caller can do to a Charter vault. Shares are ERC-6909 id `SHARES` on the hook itself.
/// @dev Mandate-rule errors live in `MandateLib` (the feed gate's `OracleDeviation` among them), oracle errors
/// in `OraclePriceLib`, the payment error in `PositionLib`.
interface ICharter {
    event Deposited(address indexed sender, address indexed receiver, uint256 shares, uint256 amount0, uint256 amount1);
    event Withdrawn(address indexed owner, address indexed receiver, uint256 shares, uint256 amount0, uint256 amount1);
    event Rebalanced(address indexed curator, int24 tickLower, int24 tickUpper, uint128 liquidity, SwapLeg swap);
    event RebalancedWithIntent(address indexed curator, address indexed relayer, uint256 nonce);
    event NonceInvalidated(address indexed curator, uint256 nonce);
    /// @param feeShares minted into escrow for `curator`
    /// @param burned escrowed shares clawed back, from any curator's tranches
    event EpochSettled(
        address indexed curator, uint256 indexed index, EpochRecord record, uint256 feeShares, uint256 burned
    );
    event MandateProposed(Mandate mandate, uint48 executableAt);
    event MandateExecuted(Mandate mandate);
    event MandateTightened(Mandate mandate);
    event MandateCancelled();
    event CuratorPaused();
    event CuratorUnpaused();
    event PulledToIdle();

    error InvalidBindings();
    error PoolBound();
    error NotPoolManager();
    error LiquidityOnlyViaCharter();
    error Reentrancy();
    error NotCurator();
    error NotOwner();
    error NotGuardian();
    error NotOwnerOrGuardian();
    error CuratorIsPaused();
    error Slippage();
    error AumCapExceeded(uint256 nav, uint256 cap);
    error NoEpoch();
    error EpochNotEnded(uint48 endsAt);
    error NoPendingMandate();
    error TimelockActive(uint48 executableAt);
    error NotTightening();
    error IntentExpired(uint48 deadline);
    error InvalidSigner();
    error InvalidNonce(uint256 provided, uint256 expected);

    // ---- LPs ----

    /// @notice Add up to the given amounts in the vault's current proportions and mint shares for them.
    /// @dev Pays a pro-rata slice of every holding in kind, rounded against the depositor; pool spot never
    /// prices a share. The first deposit sets the ratio, locks dead shares and opens epoch 0. Every deposit
    /// reverts `MandateLib.OracleDeviation` unless pool spot is within `maxDeviation` ticks of the feed: the
    /// first deposit's split between position and idle is decided at spot. Settles an overdue epoch first,
    /// reverts `Slippage` if fewer than `minShares` or more than either budget, `AumCapExceeded` if NAV would
    /// pass `aumCap()`, and `PositionLib.NotPlainErc20` if a token delivers other than it was asked to.
    /// @return shares minted to `receiver`
    /// @return amount0 actually pulled from the caller
    /// @return amount1 actually pulled from the caller
    function deposit(uint256 amount0Max, uint256 amount1Max, uint256 minShares, address receiver)
        external
        returns (uint256 shares, uint256 amount0, uint256 amount1);

    /// @notice Burn shares for their pro-rata slice of every holding. No fee.
    /// @dev Depends on no oracle, pause flag, pending mandate or epoch deadline. It cannot be blocked by
    /// any role or by a dead feed. An LP who leaves before `settleEpoch` is not diluted by that epoch's fee.
    /// Escrowed fee shares are ordinary shares the hook holds: they count in the supply a slice is cut
    /// against, and a clawback after the LP has left does not reach them.
    function withdraw(uint256 shares, uint256 amount0Min, uint256 amount1Min, address receiver)
        external
        returns (uint256 amount0, uint256 amount1);

    // ---- Curator ----

    /// @notice Move all liquidity to a new range, optionally trading on the mandate's venue first.
    /// @dev One unlock: remove, swap, add as much as the balances allow, settle. Reverts with a `MandateLib`
    /// error unless every mandate rule holds.
    function rebalance(int24 tickLower, int24 tickUpper, SwapLeg calldata swap) external;

    /// @notice Execute a curator-signed EIP-712 `RebalanceIntent` submitted by any relayer.
    /// @dev Enforces expiry, sequential per-curator nonce, pause flag, and every mandate rule.
    function rebalanceWithIntent(RebalanceIntent calldata intent, bytes calldata signature) external;

    /// @notice Advance the calling curator's nonce by 1, invalidating any unused intent signed for it.
    function invalidateNonce() external;

    // ---- Anyone ----

    /// @notice Close the running epoch once it has ended: value NAV and the tenure's HODL basket at the
    /// oracle; below the relative mark, burn the part of each escrowed fee the vault gave back; release the
    /// tranches that vest; on a new high of NAV over HODL, mint the performance fee at the epoch's own rate
    /// into escrow; append the curator's record and open the next epoch. Reverts `NoEpoch` before the first
    /// deposit. Later than `endsAt + pay.settlementGrace` it is late: it still claws back, but pays no fee,
    /// releases nothing and earns no AUM-cap step, and the next on-time settlement does what it skipped.
    function settleEpoch() external returns (EpochRecord memory);

    /// @notice Apply the pending mandate once its timelock has passed. Never touches `curatorPaused`.
    function executeMandate() external;

    // ---- Owner ----

    /// @notice Queue a replacement mandate. Replaces any earlier proposal and restarts the timelock.
    function proposeMandate(Mandate calldata next) external;

    /// @notice Lift a guardian pause at once. The curator gets back exactly the mandate LPs already accepted.
    function unpauseCurator() external;

    // ---- Owner or guardian ----

    /// @notice Drop the pending proposal. Cancelling only ever keeps power from the curator.
    function cancelMandate() external;

    // ---- Guardian (can only take power away) ----

    function pauseCurator() external;

    /// @notice Replace the mandate now and cancel any pending proposal, which the owner must re-propose.
    /// Reverts `NotTightening` unless `MandateLib.tightens(current, next)`, and `InvalidMandate` unless
    /// `next` passes `MandateLib.validate`.
    function tighten(Mandate calldata next) external;

    /// @notice Remove the position and hold everything idle.
    function pullToIdle() external;

    // ---- Views ----

    function poolKey() external view returns (PoolKey memory);
    function mandate() external view returns (Mandate memory);
    function pendingMandate() external view returns (Mandate memory next, uint48 executableAt);
    function curatorPaused() external view returns (bool);
    function totalShares() external view returns (uint256);
    function holdings() external view returns (Holdings memory);
    function epoch() external view returns (EpochState memory);

    /// @notice NAV in currency1 units at the oracle price. Reverts on a stale feed.
    function nav() external view returns (uint256);

    /// @notice The deposit ceiling on NAV, derived from the running epoch's pay terms and its curator's
    /// record (the mandate's, before the first deposit): one step per on-time epoch whose ratio rose.
    function aumCap() external view returns (uint256);

    function trackRecord(address curator) external view returns (EpochRecord[] memory);

    /// @notice The running curator's benchmark basket, the ratio of NAV to it they must beat to be paid,
    /// and the ratio the running epoch opened at. All zero before the first deposit.
    function tenure() external view returns (Tenure memory);

    /// @notice Fees held back for curators, oldest first: whose, from which epoch, when they vest, how many
    /// shares are left and the span of the ratio they paid for. At most `ParLite.MAX_VEST_EPOCHS`.
    function escrow() external view returns (Tranche[] memory);

    function DOMAIN_SEPARATOR() external view returns (bytes32);
    function nonces(address curator) external view returns (uint256);
}
