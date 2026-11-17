// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {BaseHook} from "@openzeppelin/uniswap-hooks/src/base/BaseHook.sol";

import {ERC6909} from "@uniswap/v4-core/src/ERC6909.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {Position} from "@uniswap/v4-core/src/libraries/Position.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {BeforeSwapDelta} from "@uniswap/v4-core/src/types/BeforeSwapDelta.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams, SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";

import {NotImplemented} from "./NotImplemented.sol";
import {ICharter, SwapLeg} from "./interfaces/ICharter.sol";
import {IPriceOracle} from "./interfaces/IPriceOracle.sol";
import {Mandate} from "./libraries/MandateLib.sol";
import {OraclePrice, OraclePriceLib} from "./libraries/OraclePrice.sol";
import {EpochRecord, EpochState, ParLite, TrackRecord, TrackRecordLib} from "./libraries/ParLite.sol";
import {Holdings} from "./libraries/ShareMath.sol";
import {TickTrail, Trail} from "./libraries/TickTrail.sol";
import {Valuation} from "./libraries/Valuation.sol";

/// @dev The single statement of Charter's permissions. `getHookPermissions` and the address miner both
/// derive from it. No `*ReturnDelta` flag and no dynamic fee: the pool stays routable.
uint160 constant CHARTER_HOOK_FLAGS = Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG
    | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG;

/// @notice What a Charter instance is bound to for life. None of it is in the mandate because none of it
/// may change: LPs who can always withdraw still should not have the pool, the feed or the exit window
/// moved under them.
struct Bindings {
    IPriceOracle oracle;
    /// Proposes mandates. Cannot act faster than `timelock`.
    address owner;
    /// Can only take power away from the curator.
    address guardian;
    /// Seconds between `proposeMandate` and `executeMandate`: the LP exit window.
    uint32 timelock;
    Currency currency0;
    Currency currency1;
    uint24 fee;
    int24 tickSpacing;
}

/// @notice Curated-liquidity hook: the sole LP of the one pool it opens, an ERC-6909 share ledger over that
/// position and its idle claims, a mandate the curator cannot exceed, and Par-lite pay against HODL.
/// @dev The only contract with storage and the only caller of the PoolManager. Whether something is
/// allowed (`MandateLib`), what a share is (`ShareMath`), what the vault is worth (`Valuation`) and what
/// the curator is owed (`ParLite`) are pure libraries; this contract gathers their inputs and applies
/// their outputs.
contract Charter is ICharter, BaseHook, ERC6909, IUnlockCallback {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;
    using TrackRecordLib for TrackRecord;

    /// @notice ERC-6909 id of the vault share.
    uint256 public constant SHARES = 0;

    /// @dev What `unlockCallback` can be asked to do. Each external entry point encodes exactly one.
    enum Op {
        Deposit,
        Withdraw,
        Rebalance,
        PullToIdle,
        CollectFees
    }

    struct Range {
        int24 tickLower;
        int24 tickUpper;
    }

    struct Pending {
        Mandate mandate;
        /// 0 when nothing is pending.
        uint48 executableAt;
    }

    IPriceOracle public immutable oracle;
    address public immutable owner;
    address public immutable guardian;
    uint32 public immutable timelock;
    Currency public immutable currency0;
    Currency public immutable currency1;
    uint24 public immutable fee;
    int24 public immutable tickSpacing;
    PoolId public immutable poolId;

    Mandate internal _mandate;
    Pending internal _pending;
    /// @dev Not a mandate term. Set by `pauseCurator`, cleared by `unpauseCurator`, written nowhere else.
    bool public curatorPaused;

    /// @dev The vault's one position. Its liquidity is read from the PoolManager, never mirrored here.
    Range internal _range;
    Trail internal _trail;
    uint48 internal _lastRebalanceAt;

    uint256 public totalShares;
    EpochState internal _epoch;
    mapping(address curator => TrackRecord) internal _records;

    /// @dev The swap leg runs an external pool's hooks mid-rebalance, while the position is out of the pool
    /// and `holdings()` is wrong. Nothing that reads holdings may run then.
    bool private transient _entered;

    modifier nonReentrant() {
        if (_entered) revert Reentrancy();
        _entered = true;
        _;
        _entered = false;
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    modifier onlyGuardian() {
        if (msg.sender != guardian) revert NotGuardian();
        _;
    }

    modifier onlyOwnerOrGuardian() {
        if (msg.sender != owner && msg.sender != guardian) revert NotOwnerOrGuardian();
        _;
    }

    modifier onlyCurator() {
        if (msg.sender != _mandate.curator) revert NotCurator();
        if (curatorPaused) revert CuratorIsPaused();
        _;
    }

    constructor(IPoolManager manager, Bindings memory b, Mandate memory initialMandate) BaseHook(manager) {
        oracle = b.oracle;
        owner = b.owner;
        guardian = b.guardian;
        timelock = b.timelock;
        currency0 = b.currency0;
        currency1 = b.currency1;
        fee = b.fee;
        tickSpacing = b.tickSpacing;
        PoolKey memory key = PoolKey({
            currency0: b.currency0,
            currency1: b.currency1,
            fee: b.fee,
            tickSpacing: b.tickSpacing,
            hooks: IHooks(address(this))
        });
        poolId = key.toId();

        // TODO: MandateLib.validate(initialMandate, b.tickSpacing)
        // TODO: reject native currency0 (the MVP moves ERC-20s only) and a dynamic fee
        _mandate = initialMandate;

        // The PoolManager skips a hook's callbacks when the hook is the caller, so this is the one
        // initialize `_beforeInitialize` does not refuse: one key for life, opened at the oracle price.
        int24 tick = manager.initialize(key, OraclePriceLib.read(b.oracle, initialMandate.oracleMaxAge).sqrtPriceX96());
        _trail = TickTrail.seed(tick, uint48(block.number));
    }

    // ---------------------------------------------------------------- hook callbacks

    function getHookPermissions() public pure override returns (Hooks.Permissions memory) {
        return Hooks.Permissions({
            beforeInitialize: _flag(Hooks.BEFORE_INITIALIZE_FLAG),
            afterInitialize: _flag(Hooks.AFTER_INITIALIZE_FLAG),
            beforeAddLiquidity: _flag(Hooks.BEFORE_ADD_LIQUIDITY_FLAG),
            afterAddLiquidity: _flag(Hooks.AFTER_ADD_LIQUIDITY_FLAG),
            beforeRemoveLiquidity: _flag(Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG),
            afterRemoveLiquidity: _flag(Hooks.AFTER_REMOVE_LIQUIDITY_FLAG),
            beforeSwap: _flag(Hooks.BEFORE_SWAP_FLAG),
            afterSwap: _flag(Hooks.AFTER_SWAP_FLAG),
            beforeDonate: _flag(Hooks.BEFORE_DONATE_FLAG),
            afterDonate: _flag(Hooks.AFTER_DONATE_FLAG),
            beforeSwapReturnDelta: _flag(Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG),
            afterSwapReturnDelta: _flag(Hooks.AFTER_SWAP_RETURNS_DELTA_FLAG),
            afterAddLiquidityReturnDelta: _flag(Hooks.AFTER_ADD_LIQUIDITY_RETURNS_DELTA_FLAG),
            afterRemoveLiquidityReturnDelta: _flag(Hooks.AFTER_REMOVE_LIQUIDITY_RETURNS_DELTA_FLAG)
        });
    }

    function _flag(uint160 flag) private pure returns (bool) {
        return CHARTER_HOOK_FLAGS & flag != 0;
    }

    /// @dev Unconditional. The constructor's own initialize skips this callback, so it only ever runs for
    /// somebody else, on our key or on any other key naming this hook.
    function _beforeInitialize(address, PoolKey calldata, uint160) internal pure override returns (bytes4) {
        revert PoolBound();
    }

    /// @dev Unconditional. The PoolManager skips a hook's callbacks when the hook itself is the caller, so
    /// this only ever runs for somebody else.
    function _beforeAddLiquidity(address, PoolKey calldata, ModifyLiquidityParams calldata, bytes calldata)
        internal
        pure
        override
        returns (bytes4)
    {
        revert LiquidityOnlyViaCharter();
    }

    /// @dev Unconditional, as above.
    function _beforeRemoveLiquidity(address, PoolKey calldata, ModifyLiquidityParams calldata, bytes calldata)
        internal
        pure
        override
        returns (bytes4)
    {
        revert LiquidityOnlyViaCharter();
    }

    /// @dev Must stay O(1) and must never revert for a legal swap: a revert here bricks the pool.
    function _beforeSwap(address, PoolKey calldata, SwapParams calldata, bytes calldata)
        internal
        override
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        // TODO: if (_trail.blockNumber != block.number)
        //           _trail = TickTrail.observe(_trail, <slot0 tick before this swap>, uint48(block.number))
        // TODO: return (this.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0)
        revert NotImplemented();
    }

    // ---------------------------------------------------------------- LPs

    /// @inheritdoc ICharter
    function deposit(uint256 amount0Max, uint256 amount1Max, uint256 minShares, address receiver)
        external
        nonReentrant
        returns (uint256 shares, uint256 amount0, uint256 amount1)
    {
        // TODO: if (totalShares > 0 && block.timestamp >= _epoch.endsAt) _settleEpoch(): a joiner must not
        //       buy into an unminted fee
        // TODO: in one unlock (Op.Deposit):
        //         first deposit (totalShares == 0):
        //           shares = ShareMath.seedShares(amount0Max, amount1Max); slice = Slice(amount0Max, amount1Max, 0)
        //         otherwise:
        //           _modifyPosition(0); _settleDeltas() so accrued fees are idle claims before the slice is cut
        //           shares = ShareMath.sharesForBudget(totals at spot, totalShares, amount0Max, amount1Max)
        //           slice = ShareMath.sliceIn(holdings(), totalShares, shares); _modifyPosition(+slice.liquidity)
        //         poolManager.mint(this, currency.toId(), slice.idle) for each currency
        //         pay the whole debt of each currency from msg.sender (sync, transferFrom, settle)
        // TODO: first deposit: _mintShares(address(0), DEAD_SHARES); _mintShares(receiver, shares - DEAD_SHARES);
        //       _openEpoch(oracle price). Otherwise _mintShares(receiver, shares)
        // TODO: revert Slippage if shares < minShares
        // TODO: revert AumCapExceeded if Valuation.nav(holdings(), oracle price) > aumCap()
        revert NotImplemented();
    }

    /// @inheritdoc ICharter
    /// @dev Keep it this way: `nonReentrant` is the only modifier, and the body may depend on holdings and
    /// shares and nothing else. test/WithdrawNeverBlocked.t.sol holds the line.
    function withdraw(uint256 shares, uint256 amount0Min, uint256 amount1Min, address receiver)
        external
        nonReentrant
        returns (uint256 amount0, uint256 amount1)
    {
        // TODO: in one unlock (Op.Withdraw):
        //         if the position has liquidity, _modifyPosition(0); _settleDeltas() so accrued fees are idle
        //         claims shared by every share
        //         slice = ShareMath.sliceOut(holdings(), totalShares, shares)
        //         _modifyPosition(-slice.liquidity); poolManager.burn(this, currency.toId(), slice.idle) for each
        //         take the whole credit of each currency to receiver
        // TODO: _burnShares(msg.sender, shares)
        // TODO: revert Slippage if amount0 < amount0Min or amount1 < amount1Min
        revert NotImplemented();
    }

    // ---------------------------------------------------------------- curator

    /// @inheritdoc ICharter
    function rebalance(int24 tickLower, int24 tickUpper, SwapLeg calldata swap) external onlyCurator nonReentrant {
        // TODO: price = OraclePriceLib.read(oracle, m.oracleMaxAge); spot = slot0 tick
        // TODO: MandateLib.checkRebalance(m, RebalanceSnapshot({
        //           timestamp, _lastRebalanceAt, _epoch.rebalances, spot, price.tick(), _trail.truncatedTick,
        //           TickTrail.blockOpenTick(_trail, spot, block.number), tickLower, tickUpper, tickSpacing}))
        // TODO: in one unlock (Op.Rebalance):
        //         1. _modifyPosition(-all) on the old range
        //         2. if swap.amountIn > 0: poolManager.swap(_venueKey(), exact in, no price limit)
        //            MandateLib.checkSwapLeg(m, price, swap.zeroForOne, paid, received)
        //         3. _range = (tickLower, tickUpper)
        //            _modifyPosition(+LiquidityAmounts.getLiquidityForAmounts(spot, range, idle claims + open deltas))
        //         4. _settleDeltas(): no ERC-20 moves, only claims
        // TODO: _epoch.rebalances++; _lastRebalanceAt = block.timestamp; emit Rebalanced
        revert NotImplemented();
    }

    // ---------------------------------------------------------------- anyone

    /// @inheritdoc ICharter
    function settleEpoch() external nonReentrant returns (EpochRecord memory) {
        // TODO: revert NoEpoch if totalShares == 0
        // TODO: revert EpochNotEnded(_epoch.endsAt) while block.timestamp < _epoch.endsAt
        // TODO: return _settleEpoch()
        revert NotImplemented();
    }

    /// @inheritdoc ICharter
    function executeMandate() external nonReentrant {
        // TODO: revert NoPendingMandate if _pending.executableAt == 0
        // TODO: revert TimelockActive(executableAt) while block.timestamp < _pending.executableAt
        // TODO: _mandate = _pending.mandate; delete _pending; emit MandateExecuted
        //       `curatorPaused` is not a term of the mandate, so a guardian pause outlives this.
        revert NotImplemented();
    }

    // ---------------------------------------------------------------- owner or guardian

    /// @inheritdoc ICharter
    function cancelMandate() external onlyOwnerOrGuardian {
        // TODO: delete _pending; emit MandateCancelled. A second call finds nothing pending and does nothing.
        revert NotImplemented();
    }

    // ---------------------------------------------------------------- owner

    /// @inheritdoc ICharter
    function proposeMandate(Mandate calldata next) external onlyOwner {
        // TODO: MandateLib.validate(next, tickSpacing)
        // TODO: _pending = Pending(next, block.timestamp + timelock); emit MandateProposed
        revert NotImplemented();
    }

    /// @inheritdoc ICharter
    /// @dev No timelock: the curator gets back the mandate LPs already accepted and nothing more.
    function unpauseCurator() external onlyOwner {
        // TODO: curatorPaused = false; emit CuratorUnpaused
        revert NotImplemented();
    }

    // ---------------------------------------------------------------- guardian

    /// @inheritdoc ICharter
    function pauseCurator() external onlyGuardian {
        // TODO: curatorPaused = true; emit CuratorPaused. Only unpauseCurator clears it.
        revert NotImplemented();
    }

    /// @inheritdoc ICharter
    function tighten(Mandate calldata next) external onlyGuardian {
        // TODO: MandateLib.validate(next, tickSpacing)
        // TODO: revert NotTightening unless MandateLib.tightens(_mandate, next)
        // TODO: _mandate = next; emit MandateTightened
        // TODO: if (_pending.executableAt != 0) { delete _pending; emit MandateCancelled }
        //       The proposal was written against the looser mandate; executing it later would undo this.
        revert NotImplemented();
    }

    /// @inheritdoc ICharter
    function pullToIdle() external onlyGuardian nonReentrant {
        // TODO: if the position has liquidity, one unlock (Op.PullToIdle): _modifyPosition(-all); _settleDeltas()
        // TODO: emit PulledToIdle. A second call finds no liquidity and does nothing.
        revert NotImplemented();
    }

    // ---------------------------------------------------------------- PoolManager

    /// @dev `data` is `abi.encode(Op, bytes args)` built by `_unlock`. One branch per `Op`, each ending
    /// with every delta settled.
    function unlockCallback(bytes calldata) external onlyPoolManager returns (bytes memory) {
        revert NotImplemented();
    }

    // ---------------------------------------------------------------- views

    function poolKey() public view returns (PoolKey memory) {
        return PoolKey({
            currency0: currency0, currency1: currency1, fee: fee, tickSpacing: tickSpacing, hooks: IHooks(address(this))
        });
    }

    function mandate() external view returns (Mandate memory) {
        return _mandate;
    }

    function pendingMandate() external view returns (Mandate memory next, uint48 executableAt) {
        return (_pending.mandate, _pending.executableAt);
    }

    /// @dev Derived on every call, all from the PoolManager: idle is the hook's ERC-6909 claims, liquidity
    /// is the position's. There is no stored copy to drift, and a token sent to the hook is not NAV.
    function holdings() public view returns (Holdings memory) {
        Range memory r = _range;
        return Holdings({
            idle0: poolManager.balanceOf(address(this), currency0.toId()),
            idle1: poolManager.balanceOf(address(this), currency1.toId()),
            liquidity: poolManager.getPositionLiquidity(
                poolId, Position.calculatePositionKey(address(this), r.tickLower, r.tickUpper, bytes32(0))
            ),
            tickLower: r.tickLower,
            tickUpper: r.tickUpper
        });
    }

    function epoch() external view returns (EpochState memory) {
        return _epoch;
    }

    function nav() external view returns (uint256) {
        return Valuation.nav(holdings(), OraclePriceLib.read(oracle, _mandate.oracleMaxAge));
    }

    function aumCap() public view returns (uint256) {
        if (totalShares == 0) return ParLite.aumCap(_mandate.pay, _records[_mandate.curator].nonNegativeEpochs);
        return ParLite.aumCap(_epoch.pay, _records[_epoch.curator].nonNegativeEpochs);
    }

    function trackRecord(address curator) external view returns (EpochRecord[] memory) {
        return _records[curator].epochs;
    }

    function highWaterMark(address curator) external view returns (uint256) {
        return _records[curator].highWaterMark;
    }

    // ---------------------------------------------------------------- single writers

    /// @dev The only call site of `poolManager.modifyLiquidity`. Books the fees the call collected into
    /// `_epoch.fees0/1` and returns the rest, so no caller can forget the fee accounting.
    function _modifyPosition(int256 liquidityDelta) private returns (BalanceDelta principal) {
        // TODO: (callerDelta, feesAccrued) = poolManager.modifyLiquidity(poolKey(), {_range, liquidityDelta, salt 0}, "")
        // TODO: _epoch.fees0 += feesAccrued.amount0(); _epoch.fees1 += feesAccrued.amount1()
        // TODO: return callerDelta - feesAccrued
        revert NotImplemented();
    }

    /// @dev The only place an epoch closes, fee shares are minted and the next epoch opens. Runs at most
    /// once per epoch: it moves `_epoch.endsAt` forward.
    function _settleEpoch() private returns (EpochRecord memory) {
        // TODO: price = OraclePriceLib.read(oracle, _mandate.oracleMaxAge)
        // TODO: if the position has liquidity, unlock (Op.CollectFees): _modifyPosition(0); _settleDeltas()
        // TODO: e = _epoch; record = _records[e.curator]
        // TODO: s = ParLite.settle(e, EpochClose(Valuation.nav(holdings(), price), totalShares, price,
        //           record.highWaterMark))
        // TODO: _mintShares(e.curator, s.feeShares); index = record.append(s)
        // TODO: emit EpochSettled(e.curator, index, s.record, s.feeShares); _openEpoch(price)
        revert NotImplemented();
    }

    /// @dev Copies the mandate's curator, pay terms and epoch length into the new epoch, snapshots the HODL
    /// basket at the oracle, and starts a first-time curator's high-water mark at today's NAV per share.
    function _openEpoch(OraclePrice price) private {
        // TODO: (amount0, amount1) = Valuation.amountsAt(holdings(), price); m = _mandate
        // TODO: _epoch = EpochState(now, now + m.epochLength, 0, m.curator, m.pay,
        //           HodlBasket(amount0, amount1, totalShares), 0, 0)
        // TODO: _records[m.curator].open(Valuation.quote(amount0, amount1, price) * WAD / totalShares)
        revert NotImplemented();
    }

    /// @dev With `_burnShares`, the only writers of `totalShares`.
    function _mintShares(address to, uint256 amount) private {
        totalShares += amount;
        _mint(to, SHARES, amount);
    }

    function _burnShares(address from, uint256 amount) private {
        totalShares -= amount;
        _burn(from, SHARES, amount);
    }
}
