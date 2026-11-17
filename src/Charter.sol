// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {ERC20} from "solmate/src/tokens/ERC20.sol";
import {SafeTransferLib} from "solmate/src/utils/SafeTransferLib.sol";

import {ERC6909} from "@uniswap/v4-core/src/ERC6909.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {LPFeeLibrary} from "@uniswap/v4-core/src/libraries/LPFeeLibrary.sol";
import {Position} from "@uniswap/v4-core/src/libraries/Position.sol";
import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {TransientStateLibrary} from "@uniswap/v4-core/src/libraries/TransientStateLibrary.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary} from "@uniswap/v4-core/src/types/BeforeSwapDelta.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams, SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {LiquidityAmounts} from "@uniswap/v4-periphery/src/libraries/LiquidityAmounts.sol";

import {NotImplemented} from "./NotImplemented.sol";
import {ICharter, SwapLeg} from "./interfaces/ICharter.sol";
import {IPriceOracle} from "./interfaces/IPriceOracle.sol";
import {Mandate, MandateLib} from "./libraries/MandateLib.sol";
import {OraclePrice, OraclePriceLib} from "./libraries/OraclePrice.sol";
import {
    EpochClose,
    EpochRecord,
    EpochState,
    HodlBasket,
    ParLite,
    Settlement,
    TrackRecord,
    TrackRecordLib
} from "./libraries/ParLite.sol";
import {Holdings, ShareMath, Slice} from "./libraries/ShareMath.sol";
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
contract Charter is ICharter, ERC6909, IUnlockCallback {
    using LPFeeLibrary for uint24;
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;
    using TransientStateLibrary for IPoolManager;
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

    IPoolManager public immutable poolManager;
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
        _enter();
        _;
        _entered = false;
    }

    function _enter() private {
        if (_entered) revert Reentrancy();
        _entered = true;
    }

    modifier onlyPoolManager() {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        _;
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

    constructor(IPoolManager manager, Bindings memory b, Mandate memory initialMandate) {
        Hooks.validateHookPermissions(IHooks(address(this)), getHookPermissions());
        poolManager = manager;
        // The MVP moves ERC-20s only, and a dynamic fee is a fee this hook would never set.
        if (b.currency0.isAddressZero() || b.fee.isDynamicFee()) revert InvalidBindings();
        _validate(initialMandate, b.tickSpacing);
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
        _store(_mandate, initialMandate);

        // The PoolManager skips a hook's callbacks when the hook is the caller, so this is the one
        // initialize `beforeInitialize` does not refuse: one key for life, opened at the oracle price.
        int24 tick = manager.initialize(key, OraclePriceLib.read(b.oracle, initialMandate.oracleMaxAge).sqrtPriceX96());
        _trail = TickTrail.seed(tick, uint48(block.number));
        _range = _initialRange(tick, initialMandate.maxWidth, b.tickSpacing);
    }

    /// @dev The widest range the mandate allows, around the opening tick: until the curator's first
    /// rebalance the vault holds the least concentrated position LPs agreed to. Clamped to the usable ticks.
    function _initialRange(int24 tick, int24 width, int24 spacing) private pure returns (Range memory r) {
        int24 floor = tick / spacing * spacing;
        if (floor > tick) floor -= spacing;
        r.tickLower = floor - width / spacing / 2 * spacing;
        r.tickUpper = r.tickLower + width;
        if (r.tickLower < TickMath.minUsableTick(spacing)) r.tickLower = TickMath.minUsableTick(spacing);
        if (r.tickUpper > TickMath.maxUsableTick(spacing)) r.tickUpper = TickMath.maxUsableTick(spacing);
    }

    /// @dev Every mandate write goes through here. Every key naming this hook but its own reverts
    /// `PoolBound`, so a venue naming it is Charter's own pool or a pool that can never exist.
    function _validate(Mandate memory m, int24 spacing) private view {
        MandateLib.validate(m, spacing);
        if (address(m.venue.hooks) == address(this)) revert MandateLib.InvalidMandate();
    }

    /// @dev The only writer of a stored mandate, and `_load` the only reader of a whole one. Legacy codegen
    /// inlines a packed struct copy at every site, which alone put Charter over EIP-170. Copying field by
    /// field through a storage pointer emits it once; a field added to `Mandate` must be added here
    /// (test/Roles.t.sol `test_mandateWrites_keepEveryField` catches a miss).
    function _store(Mandate storage to, Mandate memory m) private {
        to.curator = m.curator;
        to.pay = m.pay;
        to.epochLength = m.epochLength;
        to.rebalanceBudget = m.rebalanceBudget;
        to.cooldown = m.cooldown;
        to.maxDeviation = m.maxDeviation;
        to.intraBlockDelta = m.intraBlockDelta;
        to.minWidth = m.minWidth;
        to.maxWidth = m.maxWidth;
        to.maxLossBps = m.maxLossBps;
        to.oracleMaxAge = m.oracleMaxAge;
        to.venue = m.venue;
    }

    function _load(Mandate storage from) private view returns (Mandate memory) {
        return from;
    }

    // ---------------------------------------------------------------- hook callbacks

    function getHookPermissions() public pure returns (Hooks.Permissions memory) {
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
    function beforeInitialize(address, PoolKey calldata, uint160) external pure returns (bytes4) {
        revert PoolBound();
    }

    /// @dev Unconditional. The PoolManager skips a hook's callbacks when the hook itself is the caller, so
    /// this only ever runs for somebody else.
    function beforeAddLiquidity(address, PoolKey calldata, ModifyLiquidityParams calldata, bytes calldata)
        external
        pure
        returns (bytes4)
    {
        revert LiquidityOnlyViaCharter();
    }

    /// @dev Unconditional, as above.
    function beforeRemoveLiquidity(address, PoolKey calldata, ModifyLiquidityParams calldata, bytes calldata)
        external
        pure
        returns (bytes4)
    {
        revert LiquidityOnlyViaCharter();
    }

    /// @dev Must stay O(1) and must never revert for a legal swap: a revert here bricks the pool.
    function beforeSwap(address, PoolKey calldata, SwapParams calldata, bytes calldata)
        external
        onlyPoolManager
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        if (_trail.blockNumber != block.number) {
            (, int24 tick,,) = poolManager.getSlot0(poolId);
            _trail = TickTrail.observe(_trail, tick, uint48(block.number));
        }
        return (IHooks.beforeSwap.selector, BeforeSwapDeltaLibrary.ZERO_DELTA, 0);
    }

    // ---------------------------------------------------------------- LPs

    /// @inheritdoc ICharter
    function deposit(uint256 amount0Max, uint256 amount1Max, uint256 minShares, address receiver)
        external
        nonReentrant
        returns (uint256 shares, uint256 amount0, uint256 amount1)
    {
        OraclePrice price = OraclePriceLib.read(oracle, _mandate.oracleMaxAge);
        // A joiner must not buy into a fee that is owed but not yet minted.
        if (totalShares > 0 && block.timestamp >= _epoch.endsAt) _settleEpoch(price);
        uint256 supply = totalShares;
        (shares, amount0, amount1) = abi.decode(
            _unlock(abi.encode(Op.Deposit, msg.sender, supply, amount0Max, amount1Max)), (uint256, uint256, uint256)
        );
        if (supply == 0) {
            _mintShares(address(0), ShareMath.DEAD_SHARES);
            shares -= ShareMath.DEAD_SHARES;
            _mintShares(receiver, shares);
            _openEpoch(price);
        } else {
            _mintShares(receiver, shares);
        }
        if (shares < minShares) revert Slippage();
        uint256 value = Valuation.nav(holdings(), price);
        uint256 cap = aumCap();
        if (value > cap) revert AumCapExceeded(value, cap);
        emit Deposited(msg.sender, receiver, shares, amount0, amount1);
    }

    /// @inheritdoc ICharter
    /// @dev Keep it this way: `nonReentrant` is the only modifier, and the body may depend on holdings and
    /// shares and nothing else. test/WithdrawNeverBlocked.t.sol holds the line.
    function withdraw(uint256 shares, uint256 amount0Min, uint256 amount1Min, address receiver)
        external
        nonReentrant
        returns (uint256 amount0, uint256 amount1)
    {
        uint256 supply = totalShares;
        _burnShares(msg.sender, shares);
        (amount0, amount1) = abi.decode(_unlock(abi.encode(Op.Withdraw, receiver, supply, shares)), (uint256, uint256));
        if (amount0 < amount0Min || amount1 < amount1Min) revert Slippage();
        emit Withdrawn(msg.sender, receiver, shares, amount0, amount1);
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
        //         4. _clear(currency, address(this), address(this)) for each: no ERC-20 moves, only claims
        // TODO: _epoch.rebalances++; _lastRebalanceAt = block.timestamp; emit Rebalanced
        revert NotImplemented();
    }

    // ---------------------------------------------------------------- anyone

    /// @inheritdoc ICharter
    function settleEpoch() external nonReentrant returns (EpochRecord memory) {
        if (totalShares == 0) revert NoEpoch();
        if (block.timestamp < _epoch.endsAt) revert EpochNotEnded(_epoch.endsAt);
        return _settleEpoch(OraclePriceLib.read(oracle, _mandate.oracleMaxAge));
    }

    /// @inheritdoc ICharter
    /// @dev `curatorPaused` is not a term of the mandate, so a guardian pause outlives this.
    function executeMandate() external nonReentrant {
        uint48 executableAt = _pending.executableAt;
        if (executableAt == 0) revert NoPendingMandate();
        if (block.timestamp < executableAt) revert TimelockActive(executableAt);
        Mandate memory next = _load(_pending.mandate);
        _store(_mandate, next);
        delete _pending;
        emit MandateExecuted(next);
    }

    // ---------------------------------------------------------------- owner or guardian

    /// @inheritdoc ICharter
    function cancelMandate() external onlyOwnerOrGuardian {
        _cancelPending();
    }

    /// @dev A second call finds nothing pending and does nothing.
    function _cancelPending() private {
        if (_pending.executableAt == 0) return;
        delete _pending;
        emit MandateCancelled();
    }

    // ---------------------------------------------------------------- owner

    /// @inheritdoc ICharter
    function proposeMandate(Mandate memory next) external onlyOwner {
        _validate(next, tickSpacing);
        uint48 executableAt = uint48(block.timestamp + timelock);
        _store(_pending.mandate, next);
        _pending.executableAt = executableAt;
        emit MandateProposed(next, executableAt);
    }

    /// @inheritdoc ICharter
    /// @dev No timelock: the curator gets back the mandate LPs already accepted and nothing more.
    function unpauseCurator() external onlyOwner {
        curatorPaused = false;
        emit CuratorUnpaused();
    }

    // ---------------------------------------------------------------- guardian

    /// @inheritdoc ICharter
    /// @dev Only `unpauseCurator` clears it.
    function pauseCurator() external onlyGuardian {
        curatorPaused = true;
        emit CuratorPaused();
    }

    /// @inheritdoc ICharter
    function tighten(Mandate memory next) external onlyGuardian {
        _validate(next, tickSpacing);
        if (!MandateLib.tightens(_load(_mandate), next)) revert NotTightening();
        _store(_mandate, next);
        emit MandateTightened(next);
        // The proposal was written against the looser mandate; executing it later would undo this.
        _cancelPending();
    }

    /// @inheritdoc ICharter
    function pullToIdle() external onlyGuardian nonReentrant {
        // TODO: if the position has liquidity, one unlock (Op.PullToIdle): _modifyPosition(-all), then
        //       _clear(currency, address(this), address(this)) for each
        // TODO: emit PulledToIdle. A second call finds no liquidity and does nothing.
        revert NotImplemented();
    }

    // ---------------------------------------------------------------- PoolManager

    function _unlock(bytes memory data) private returns (bytes memory) {
        return poolManager.unlock(data);
    }

    /// @dev `data` is `abi.encode(Op, args...)`, each entry point encoding exactly one op. Every branch
    /// ends with every delta settled.
    function unlockCallback(bytes calldata data) external onlyPoolManager returns (bytes memory) {
        Op op = abi.decode(data[:32], (Op));
        if (op == Op.Deposit) {
            (, address payer, uint256 supply, uint256 amount0Max, uint256 amount1Max) =
                abi.decode(data, (Op, address, uint256, uint256, uint256));
            return _depositOp(payer, supply, amount0Max, amount1Max);
        }
        if (op == Op.Withdraw) {
            (, address receiver, uint256 supply, uint256 shares) = abi.decode(data, (Op, address, uint256, uint256));
            return _withdrawOp(receiver, supply, shares);
        }
        if (op == Op.CollectFees) {
            _collectFees();
            return "";
        }
        // TODO: Op.Rebalance, Op.PullToIdle
        revert NotImplemented();
    }

    /// @dev The first deposit sets the ratio: the whole budget goes in, as much of it as fits into the
    /// range at spot becomes liquidity and the rest idle claims. Later deposits pay `sliceIn` in kind.
    function _depositOp(address payer, uint256 supply, uint256 amount0Max, uint256 amount1Max)
        private
        returns (bytes memory)
    {
        uint256 shares;
        uint256 amount0 = amount0Max;
        uint256 amount1 = amount1Max;
        if (supply == 0) {
            shares = ShareMath.seedShares(amount0Max, amount1Max);
            Range memory r = _range;
            (uint160 sqrtPriceX96,,,) = poolManager.getSlot0(poolId);
            uint128 liquidity = LiquidityAmounts.getLiquidityForAmounts(
                sqrtPriceX96,
                TickMath.getSqrtPriceAtTick(r.tickLower),
                TickMath.getSqrtPriceAtTick(r.tickUpper),
                amount0Max,
                amount1Max
            );
            if (liquidity > 0) _modifyPosition(int256(uint256(liquidity)));
        } else {
            _collectFees();
            Holdings memory h = holdings();
            (uint256 position0, uint256 position1) = _chargeAtSpot(h);
            shares = ShareMath.sharesForBudget(h, position0, position1, supply, amount0Max, amount1Max);
            if (shares == 0) revert ShareMath.DepositTooSmall();
            Slice memory slice = ShareMath.sliceIn(h, supply, shares);
            BalanceDelta charged;
            if (slice.liquidity > 0) charged = _modifyPosition(int256(uint256(slice.liquidity)));
            amount0 = slice.idle0 + uint128(-charged.amount0());
            amount1 = slice.idle1 + uint128(-charged.amount1());
        }
        _pay(currency0, payer, amount0);
        _pay(currency1, payer, amount1);
        _settleClaims(currency0);
        _settleClaims(currency1);
        return abi.encode(shares, amount0, amount1);
    }

    function _withdrawOp(address receiver, uint256 supply, uint256 shares) private returns (bytes memory) {
        _collectFees();
        Slice memory slice = ShareMath.sliceOut(holdings(), supply, shares);
        BalanceDelta released;
        if (slice.liquidity > 0) released = _modifyPosition(-int256(uint256(slice.liquidity)));
        uint256 amount0 = slice.idle0 + uint128(released.amount0());
        uint256 amount1 = slice.idle1 + uint128(released.amount1());
        if (amount0 > 0) poolManager.take(currency0, receiver, amount0);
        if (amount1 > 0) poolManager.take(currency1, receiver, amount1);
        _settleClaims(currency0);
        _settleClaims(currency1);
        return abi.encode(amount0, amount1);
    }

    /// @dev Turns the position's accrued swap fees into idle claims, so the next slice cut includes them and
    /// every share owns its part.
    function _collectFees() private {
        if (_positionLiquidity() == 0) return;
        _modifyPosition(0);
        _settleClaims(currency0);
        _settleClaims(currency1);
    }

    /// @dev Nets this contract's open delta in `currency` against its idle claims: a credit is minted, a
    /// debt burned. Every op ends here, so only `_pay` and `take` ever move an ERC-20.
    function _settleClaims(Currency currency) private {
        int256 delta = poolManager.currencyDelta(address(this), currency);
        if (delta > 0) poolManager.mint(address(this), currency.toId(), uint256(delta));
        else if (delta < 0) poolManager.burn(address(this), currency.toId(), uint256(-delta));
    }

    function _pay(Currency currency, address payer, uint256 amount) private {
        if (amount == 0) return;
        poolManager.sync(currency);
        SafeTransferLib.safeTransferFrom(ERC20(Currency.unwrap(currency)), payer, address(poolManager), amount);
        poolManager.settle();
    }

    /// @dev What `Pool.modifyLiquidity` would charge, rounded up, to add `h.liquidity` on `h`'s range now.
    /// Spot only sizes the request; the price paid is `sliceIn`, in kind.
    function _chargeAtSpot(Holdings memory h) private view returns (uint256 amount0, uint256 amount1) {
        (uint160 sqrtPriceX96, int24 tick,,) = poolManager.getSlot0(poolId);
        uint160 sqrtLower = TickMath.getSqrtPriceAtTick(h.tickLower);
        uint160 sqrtUpper = TickMath.getSqrtPriceAtTick(h.tickUpper);
        if (tick < h.tickLower) {
            amount0 = SqrtPriceMath.getAmount0Delta(sqrtLower, sqrtUpper, h.liquidity, true);
        } else if (tick < h.tickUpper) {
            amount0 = SqrtPriceMath.getAmount0Delta(sqrtPriceX96, sqrtUpper, h.liquidity, true);
            amount1 = SqrtPriceMath.getAmount1Delta(sqrtLower, sqrtPriceX96, h.liquidity, true);
        } else {
            amount1 = SqrtPriceMath.getAmount1Delta(sqrtLower, sqrtUpper, h.liquidity, true);
        }
    }

    // ---------------------------------------------------------------- views

    function poolKey() public view returns (PoolKey memory) {
        return PoolKey({
            currency0: currency0, currency1: currency1, fee: fee, tickSpacing: tickSpacing, hooks: IHooks(address(this))
        });
    }

    function mandate() external view returns (Mandate memory) {
        return _load(_mandate);
    }

    function pendingMandate() external view returns (Mandate memory next, uint48 executableAt) {
        return (_load(_pending.mandate), _pending.executableAt);
    }

    /// @dev Derived on every call, all from the PoolManager: idle is the hook's ERC-6909 claims, liquidity
    /// is the position's. There is no stored copy to drift, and a token sent to the hook is not NAV.
    function holdings() public view returns (Holdings memory) {
        return Holdings({
            idle0: _claims(currency0),
            idle1: _claims(currency1),
            liquidity: _positionLiquidity(),
            tickLower: _range.tickLower,
            tickUpper: _range.tickUpper
        });
    }

    function _claims(Currency currency) private view returns (uint256) {
        return poolManager.balanceOf(address(this), currency.toId());
    }

    function _positionLiquidity() private view returns (uint128) {
        Range memory r = _range;
        return poolManager.getPositionLiquidity(
            poolId, Position.calculatePositionKey(address(this), r.tickLower, r.tickUpper, bytes32(0))
        );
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
        Range memory r = _range;
        (BalanceDelta callerDelta, BalanceDelta feesAccrued) = poolManager.modifyLiquidity(
            poolKey(),
            ModifyLiquidityParams({
                tickLower: r.tickLower, tickUpper: r.tickUpper, liquidityDelta: liquidityDelta, salt: bytes32(0)
            }),
            ""
        );
        _epoch.fees0 += uint128(feesAccrued.amount0());
        _epoch.fees1 += uint128(feesAccrued.amount1());
        return callerDelta - feesAccrued;
    }

    /// @dev The only place an epoch closes, fee shares are minted and the next epoch opens. Runs at most
    /// once per epoch: it moves `_epoch.endsAt` forward.
    function _settleEpoch(OraclePrice price) private returns (EpochRecord memory) {
        if (_positionLiquidity() > 0) _unlock(abi.encode(Op.CollectFees));
        EpochState memory e = _epoch;
        TrackRecord storage record = _records[e.curator];
        Settlement memory s = ParLite.settle(
            e,
            EpochClose({
                nav: Valuation.nav(holdings(), price),
                supply: totalShares,
                price: price,
                highWaterMark: record.highWaterMark
            })
        );
        if (s.feeShares > 0) _mintShares(e.curator, s.feeShares);
        uint256 index = record.append(s);
        emit EpochSettled(e.curator, index, s.record, s.feeShares);
        _openEpoch(price);
        return s.record;
    }

    /// @dev Copies the mandate's curator, pay terms and epoch length into the new epoch, snapshots the HODL
    /// basket at the oracle, and starts a first-time curator's high-water mark at today's NAV per share.
    function _openEpoch(OraclePrice price) private {
        (uint256 amount0, uint256 amount1) = Valuation.amountsAt(holdings(), price);
        uint256 supply = totalShares;
        address curator = _mandate.curator;
        _epoch = EpochState({
            startedAt: uint48(block.timestamp),
            endsAt: uint48(block.timestamp + _mandate.epochLength),
            rebalances: 0,
            curator: curator,
            pay: _mandate.pay,
            hodl: HodlBasket({amount0: amount0, amount1: amount1, shares: supply}),
            fees0: 0,
            fees1: 0
        });
        // Rounded down, as `ParLite.settle` rounds NAV per share.
        _records[curator].open(FullMath.mulDiv(Valuation.quote(amount0, amount1, price), ParLite.WAD, supply));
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
