// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {ERC6909} from "@uniswap/v4-core/src/ERC6909.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {MessageHashUtils} from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {LPFeeLibrary} from "@uniswap/v4-core/src/libraries/LPFeeLibrary.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {BeforeSwapDelta, BeforeSwapDeltaLibrary} from "@uniswap/v4-core/src/types/BeforeSwapDelta.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams, SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";

import {ICharter, RebalanceIntent, SwapLeg} from "./interfaces/ICharter.sol";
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
    Tenure,
    TrackRecord,
    TrackRecordLib,
    Tranche
} from "./libraries/ParLite.sol";
import {Deposit, Op, PositionLib, Range, Rebalance} from "./libraries/PositionLib.sol";
import {Holdings, ShareMath} from "./libraries/ShareMath.sol";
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
    /// Seconds between `proposeMandate` and `executeMandate`: the LP exit window. At least
    /// `Charter.MIN_TIMELOCK`.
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
/// their outputs. Its unlock callback is `PositionLib.unlock`, linked, which runs as this contract.
contract Charter is ICharter, ERC6909, IUnlockCallback {
    using LPFeeLibrary for uint24;
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;
    using TrackRecordLib for TrackRecord;
    using TrackRecordLib for Tenure;

    /// @notice ERC-6909 id of the vault share.
    uint256 public constant SHARES = 0;
    /// @notice The shortest `Bindings.timelock`: LPs always get at least this long to leave before a
    /// proposed mandate applies. A demo deployment may use it; a real one should give days.
    uint32 public constant MIN_TIMELOCK = 60;
    bytes32 private constant _EIP712_DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");
    bytes32 private constant _EIP712_NAME_HASH = keccak256("Charter");
    bytes32 private constant _EIP712_VERSION_HASH = keccak256("1");
    bytes32 public constant REBALANCE_INTENT_TYPEHASH = keccak256(
        "RebalanceIntent(int24 tickLower,int24 tickUpper,bool zeroForOne,uint128 amountIn,uint256 nonce,uint48 deadline)"
    );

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
    uint256 private immutable _cachedChainId;
    bytes32 private immutable _cachedDomainSeparator;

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
    /// @dev The running epoch's curator's. One curator runs at a time, so one tenure is live.
    Tenure internal _tenure;
    mapping(address curator => TrackRecord) internal _records;
    mapping(address curator => uint256) private _curatorNonces;
    /// @dev Fees held for curators, oldest first, at most `ParLite.MAX_VEST_EPOCHS`. Their shares are this
    /// contract's own balance, inside `totalShares`.
    Tranche[] internal _escrow;

    /// @dev The swap leg runs an external pool's hooks mid-rebalance, while the position is out of the pool
    /// and the freed tokens sit in this unlock's deltas, not in `holdings()`. Nothing that reads holdings,
    /// and no swap on Charter's pool, may run then.
    bool private transient _entered;

    modifier nonReentrant() {
        _notEntered();
        _entered = true;
        _;
        _entered = false;
    }

    function _notEntered() private view {
        if (_entered) revert Reentrancy();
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
        // The MVP moves ERC-20s only, and a dynamic fee is a fee this hook would never set. Nothing here can
        // be changed later, so a zero role or feed, or an exit window too short to use, is refused now.
        if (
            b.currency0.isAddressZero() || b.fee.isDynamicFee() || address(b.oracle) == address(0)
                || b.owner == address(0) || b.guardian == address(0) || b.timelock < MIN_TIMELOCK
        ) revert InvalidBindings();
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
        _cachedChainId = block.chainid;
        _cachedDomainSeparator = _buildDomainSeparator();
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
    /// inlines a packed struct copy at every site, which alone put Charter over EIP-170; see `MandateLib.store`.
    function _store(Mandate storage to, Mandate memory m) private {
        MandateLib.store(to, m);
    }

    function _load(Mandate storage from) private pure returns (Mandate memory) {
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

    /// @dev Must stay O(1) and must never revert outside a Charter op: a revert here bricks the pool. Inside
    /// one it must: mid-rebalance the pool is empty, and a swap from the venue's hooks would move spot for
    /// free just before the add.
    function beforeSwap(address, PoolKey calldata, SwapParams calldata, bytes calldata)
        external
        onlyPoolManager
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        _notEntered();
        // With nothing in range the swap is free, so its price says nothing: the trail does not follow it.
        if (_trail.blockNumber != block.number && poolManager.getLiquidity(poolId) > 0) {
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
            _unlock(
                abi.encode(
                    Op.Deposit,
                    Deposit({
                        payer: msg.sender, supply: supply, amount0Max: amount0Max, amount1Max: amount1Max, price: price
                    })
                )
            ),
            (uint256, uint256, uint256)
        );
        if (supply == 0) {
            _mintShares(address(0), ShareMath.DEAD_SHARES);
            shares -= ShareMath.DEAD_SHARES;
            _mintShares(receiver, shares);
            _openEpoch(price);
        } else {
            _mintShares(receiver, shares);
        }
        if (shares < minShares || amount0 > amount0Max || amount1 > amount1Max) revert Slippage();
        uint256 value = Valuation.nav(_holdings(), price);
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
        _rebalance(msg.sender, tickLower, tickUpper, swap);
    }

    /// @inheritdoc ICharter
    function rebalanceWithIntent(RebalanceIntent calldata intent, bytes calldata signature) external nonReentrant {
        if (block.timestamp > intent.deadline) revert IntentExpired(intent.deadline);
        bytes32 structHash = keccak256(
            abi.encode(
                REBALANCE_INTENT_TYPEHASH,
                intent.tickLower,
                intent.tickUpper,
                intent.zeroForOne,
                intent.amountIn,
                intent.nonce,
                intent.deadline
            )
        );
        address signer = ECDSA.recover(MessageHashUtils.toTypedDataHash(DOMAIN_SEPARATOR(), structHash), signature);
        if (signer != _mandate.curator) revert InvalidSigner();
        if (curatorPaused) revert CuratorIsPaused();
        uint256 currentNonce = _curatorNonces[signer];
        if (intent.nonce != currentNonce) revert InvalidNonce(intent.nonce, currentNonce);
        _curatorNonces[signer] = currentNonce + 1;
        _rebalance(signer, intent.tickLower, intent.tickUpper, SwapLeg(intent.zeroForOne, intent.amountIn));
        emit RebalancedWithIntent(signer, msg.sender, intent.nonce);
    }

    /// @inheritdoc ICharter
    /// @dev Allowed even while paused so a curator can revoke stale off-chain signatures before unpause.
    function invalidateNonce() external {
        if (msg.sender != _mandate.curator) revert NotCurator();
        uint256 invalidated = _curatorNonces[msg.sender]++;
        emit NonceInvalidated(msg.sender, invalidated);
    }

    function _rebalance(address curator_, int24 tickLower, int24 tickUpper, SwapLeg memory swap) private {
        Rebalance memory r = Rebalance({
            tickLower: tickLower,
            tickUpper: tickUpper,
            zeroForOne: swap.zeroForOne,
            amountIn: swap.amountIn,
            price: OraclePriceLib.read(oracle, _mandate.oracleMaxAge)
        });
        PositionLib.check(poolManager, poolId, _mandate, _epoch, _trail, _lastRebalanceAt, tickSpacing, r);
        _epoch.rebalances++;
        _lastRebalanceAt = uint48(block.timestamp);
        uint128 liquidity = abi.decode(_unlock(abi.encode(Op.Rebalance, r)), (uint128));
        emit Rebalanced(curator_, tickLower, tickUpper, liquidity, swap);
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
    /// @dev Reads no oracle, epoch or mandate, so a dead feed cannot stop it. A second call finds no
    /// liquidity and does nothing.
    function pullToIdle() external onlyGuardian nonReentrant {
        if (_positionLiquidity() == 0) return;
        _unlock(abi.encode(Op.PullToIdle));
        emit PulledToIdle();
    }

    // ---------------------------------------------------------------- PoolManager

    function _unlock(bytes memory data) private returns (bytes memory) {
        return poolManager.unlock(data);
    }

    /// @dev The whole body is `PositionLib.unlock`, linked: `data` is `abi.encode(Op, args...)`, each entry
    /// point encoding exactly one op, and every branch ends with every delta settled.
    function unlockCallback(bytes calldata data) external onlyPoolManager returns (bytes memory) {
        return PositionLib.unlock(poolManager, poolKey(), _range, _epoch, _mandate, data);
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

    /// @dev Reverts `Reentrancy` inside a Charter op, when part of the vault sits in unlock deltas this
    /// cannot see; `nav()` likewise.
    function holdings() external view returns (Holdings memory) {
        _notEntered();
        return _holdings();
    }

    function _holdings() private view returns (Holdings memory) {
        return PositionLib.holdings(poolManager, poolKey(), _range);
    }

    function _positionLiquidity() private view returns (uint128) {
        return PositionLib.positionLiquidity(poolManager, poolId, _range);
    }

    function epoch() external view returns (EpochState memory) {
        return _epoch;
    }

    function nav() external view returns (uint256) {
        _notEntered();
        return Valuation.nav(_holdings(), OraclePriceLib.read(oracle, _mandate.oracleMaxAge));
    }

    function aumCap() public view returns (uint256) {
        if (totalShares == 0) return ParLite.aumCap(_mandate.pay, _records[_mandate.curator].positiveEpochs);
        return ParLite.aumCap(_epoch.pay, _records[_epoch.curator].positiveEpochs);
    }

    function trackRecord(address curator) external view returns (EpochRecord[] memory) {
        return _records[curator].epochs;
    }

    function tenure() external view returns (Tenure memory) {
        return _tenure;
    }

    function escrow() external view returns (Tranche[] memory) {
        return _escrow;
    }

    function DOMAIN_SEPARATOR() public view returns (bytes32) {
        return block.chainid == _cachedChainId ? _cachedDomainSeparator : _buildDomainSeparator();
    }

    function nonces(address curator) external view returns (uint256) {
        return _curatorNonces[curator];
    }

    function _buildDomainSeparator() private view returns (bytes32) {
        return keccak256(
            abi.encode(_EIP712_DOMAIN_TYPEHASH, _EIP712_NAME_HASH, _EIP712_VERSION_HASH, block.chainid, address(this))
        );
    }

    // ---------------------------------------------------------------- single writers

    /// @dev The only place an epoch closes, fee shares are minted, burned or released, and the next epoch
    /// opens. Runs at most once per epoch: it moves `_epoch.endsAt` forward.
    function _settleEpoch(OraclePrice price) private returns (EpochRecord memory) {
        if (_positionLiquidity() > 0) _unlock(abi.encode(Op.CollectFees));
        EpochState memory e = _epoch;
        Settlement memory s = MandateLib.settle(
            e,
            _tenure,
            _escrow,
            EpochClose({
                nav: Valuation.nav(_holdings(), price), supply: totalShares, price: price, at: uint48(block.timestamp)
            })
        );
        if (s.burned > 0) _burnShares(address(this), s.burned);
        if (s.feeShares > 0) _mintShares(address(this), s.feeShares);
        for (uint256 i; i < s.released.length; i++) {
            _release(s.released[i].curator, s.released[i].shares);
        }
        uint256 index = _records[e.curator].append(_tenure, _escrow, s);
        emit EpochSettled(e.curator, index, s.record, s.feeShares, s.burned);
        _openEpoch(price);
        return s.record;
    }

    /// @dev Copies the mandate's curator, pay terms and epoch length into the new epoch. Under a curator
    /// other than the last epoch's (every curator is nonzero, so the first epoch counts), it starts a tenure
    /// on what the vault holds at the oracle now, and the escrow it inherits is restated into it. Otherwise
    /// the tenure's basket and mark carry on.
    function _openEpoch(OraclePrice price) private {
        address curator = _mandate.curator;
        if (curator != _epoch.curator) {
            (uint256 amount0, uint256 amount1) = Valuation.amountsAt(_holdings(), price);
            _tenure.begin(_escrow, HodlBasket({amount0: amount0, amount1: amount1, shares: totalShares}));
        }
        _epoch = EpochState({
            index: _epoch.endsAt == 0 ? 0 : _epoch.index + 1,
            startedAt: uint48(block.timestamp),
            endsAt: uint48(block.timestamp + _mandate.epochLength),
            rebalances: 0,
            curator: curator,
            pay: _mandate.pay,
            fees0: 0,
            fees1: 0
        });
    }

    /// @dev With `_burnShares`, the only writers of `totalShares`. Fee shares are minted to, and clawed back
    /// from, this contract's own balance.
    function _mintShares(address to, uint256 amount) private {
        totalShares += amount;
        _mint(to, SHARES, amount);
    }

    function _burnShares(address from, uint256 amount) private {
        totalShares -= amount;
        _burn(from, SHARES, amount);
    }

    /// @dev Hands a vested tranche from escrow to its curator. Supply is unchanged.
    function _release(address to, uint256 amount) private {
        balanceOf[address(this)][SHARES] -= amount;
        balanceOf[to][SHARES] += amount;
        emit Transfer(msg.sender, address(this), to, SHARES, amount);
    }
}
