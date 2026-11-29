// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {TransientSlot} from "@openzeppelin/contracts/utils/TransientSlot.sol";
import {BaseHook} from "@openzeppelin/uniswap-hooks/src/base/BaseHook.sol";
import {CurrencySettler} from "@openzeppelin/uniswap-hooks/src/utils/CurrencySettler.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {BeforeSwapDelta, toBeforeSwapDelta} from "@uniswap/v4-core/src/types/BeforeSwapDelta.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {SwapParams, ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {SafeCast} from "@uniswap/v4-core/src/libraries/SafeCast.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

import {ISkewBook} from "./interfaces/ISkewBook.sol";
import {IPriceOracle} from "./interfaces/IPriceOracle.sol";
import {ASMath, CurveParams, QuoteResult, VolState} from "./libraries/ASMath.sol";
import {CuratorMandateLib} from "./libraries/CuratorMandateLib.sol";
import {OraclePrice, OraclePriceLib} from "./libraries/OraclePrice.sol";
import {SkewOracle} from "./libraries/SkewOracle.sol";

/// @notice Minimal interface for Unichain FlashblockNumber predeploy (`0x056466f1a50a6B5e4DCCF106074ee0083D721a42`).
interface IFlashblockNumber {
    function getFlashblockNumber() external view returns (uint256);
}

/// @title SkewBook
/// @notice Uniswap v4 NoOp custom-curve hook pricing swaps with Avellaneda-Stoikov reservation shifts
///         and dynamic realized-volatility spreads, bounded by a timelocked LP CuratorMandate.
contract SkewBook is BaseHook, ReentrancyGuardTransient, IUnlockCallback, ISkewBook {
    using CurrencySettler for Currency;
    using OraclePriceLib for IPriceOracle;
    using SafeCast for uint256;
    using SkewOracle for SkewOracle.Observation;
    using TransientSlot for *;

    enum CallbackAction {
        Deposit,
        Withdraw
    }

    struct InitConfig {
        IPoolManager poolManager;
        IPriceOracle oracle;
        address admin;
        address curator;
        address guardian;
        CuratorMandate mandate;
        CurveParams initialParams;
        uint16 maxStepTicks;
    }

    uint256 public constant DEAD_SHARES = 1_000;
    uint48 public constant MANDATE_TIMELOCK = 1 days;
    address public constant FLASHBLOCK_NUMBER = 0x056466f1a50a6B5e4DCCF106074ee0083D721a42;

    bytes32 private constant _SWAP_AMOUNTS_SLOT = keccak256("skewbook.transient.swapAmounts");
    bytes32 private constant _SWAP_METRICS_SLOT = keccak256("skewbook.transient.swapMetrics");
    bytes32 public constant CURVE_PARAMS_TYPEHASH = keccak256(
        "CurveParams(uint32 gammaBps,uint16 baseSpreadBps,uint16 kappaBps,int16 targetSkewBps,uint16 maxShiftBps,uint16 maxSwapFractionBps)"
    );
    bytes32 public constant TUNE_INTENT_TYPEHASH = keccak256(
        "TuneIntent(CurveParams params,uint256 nonce,uint256 deadline)CurveParams(uint32 gammaBps,uint16 baseSpreadBps,uint16 kappaBps,int16 targetSkewBps,uint16 maxShiftBps,uint16 maxSwapFractionBps)"
    );

    bytes32 private constant _EIP712_DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");
    bytes32 private constant _NAME_HASH = keccak256("SkewBook");
    bytes32 private constant _VERSION_HASH = keccak256("1");

    IPriceOracle public immutable oracle;
    uint16 public immutable maxStepTicks;
    uint256 private immutable _cachedChainId;
    bytes32 private immutable _cachedDomainSeparator;

    address public admin;
    address public curator;
    address public guardian;

    PoolKey private _poolKey;
    PoolId private _poolId;
    bool private _initialized;
    bool public paused;

    uint256 public reserve0;
    uint256 public reserve1;
    uint256 private _totalSupply;
    mapping(address => uint256) private _balanceOf;
    mapping(address => mapping(uint256 => bool)) private _usedNonces;

    CuratorMandate private _mandate;
    MandateProposal private _pendingProposal;
    CurveParams private _curveParams;
    VolState private _volState;
    SkewOracle.Observation private _observation;

    constructor(InitConfig memory cfg) BaseHook(cfg.poolManager) {
        if (address(cfg.oracle) == address(0)) revert InvalidOracle();
        if (cfg.admin == address(0) || cfg.curator == address(0) || cfg.guardian == address(0)) {
            revert Unauthorized();
        }
        if (cfg.maxStepTicks == 0) revert SkewOracle.InvalidMaxStepTicks();

        CuratorMandateLib.validate(cfg.mandate);
        CuratorMandateLib.checkParams(cfg.mandate, cfg.initialParams);

        oracle = cfg.oracle;
        maxStepTicks = cfg.maxStepTicks;
        _cachedChainId = block.chainid;
        _cachedDomainSeparator = _buildDomainSeparator();
        admin = cfg.admin;
        curator = cfg.curator;
        guardian = cfg.guardian;
        _mandate = cfg.mandate;
        _curveParams = cfg.initialParams;
        _volState.sigmaBps = ASMath.BASE_VOL_BPS;
    }

    modifier onlyAdmin() {
        if (msg.sender != admin) revert Unauthorized();
        _;
    }

    modifier onlyCuratorOrAdmin() {
        if (msg.sender != curator && msg.sender != admin) revert Unauthorized();
        _;
    }

    modifier onlyGuardianOrAdmin() {
        if (msg.sender != guardian && msg.sender != admin) revert Unauthorized();
        _;
    }

    /// @inheritdoc BaseHook
    function getHookPermissions() public pure override returns (Hooks.Permissions memory) {
        return Hooks.Permissions({
            beforeInitialize: true,
            afterInitialize: false,
            beforeAddLiquidity: true,
            beforeRemoveLiquidity: true,
            afterAddLiquidity: false,
            afterRemoveLiquidity: false,
            beforeSwap: true,
            afterSwap: true,
            beforeDonate: false,
            afterDonate: false,
            beforeSwapReturnDelta: true,
            afterSwapReturnDelta: false,
            afterAddLiquidityReturnDelta: false,
            afterRemoveLiquidityReturnDelta: false
        });
    }

    /// @notice Deposit proportional reserves in exchange for SkewBook LP shares.
    function deposit(uint256 amount0Desired, uint256 amount1Desired, uint256 minShares, address receiver)
        external
        nonReentrant
        returns (uint256 amount0Used, uint256 amount1Used, uint256 shares)
    {
        if (!_initialized) revert PoolNotInitialized();
        if (paused) revert Paused();
        if (receiver == address(0)) revert Unauthorized();
        if (amount0Desired == 0 || amount1Desired == 0) revert ZeroAmount();

        uint256 supply = _totalSupply;
        bool initialSeed = supply == 0;

        if (initialSeed) {
            uint256 grossShares = Math.sqrt(amount0Desired * amount1Desired);
            if (grossShares <= DEAD_SHARES) revert ZeroShares();
            shares = grossShares - DEAD_SHARES;
            amount0Used = amount0Desired;
            amount1Used = amount1Desired;
        } else {
            uint256 s0 = FullMath.mulDiv(amount0Desired, supply, reserve0);
            uint256 s1 = FullMath.mulDiv(amount1Desired, supply, reserve1);
            shares = s0 < s1 ? s0 : s1;
            if (shares == 0) revert ZeroShares();
            amount0Used = FullMath.mulDivRoundingUp(shares, reserve0, supply);
            amount1Used = FullMath.mulDivRoundingUp(shares, reserve1, supply);
        }

        if (shares < minShares) revert SlippageExceeded();

        if (initialSeed) {
            _balanceOf[address(0)] += DEAD_SHARES;
            supply += DEAD_SHARES;
        }
        _balanceOf[receiver] += shares;
        _totalSupply = supply + shares;
        reserve0 += amount0Used;
        reserve1 += amount1Used;

        poolManager.unlock(abi.encode(CallbackAction.Deposit, msg.sender, amount0Used, amount1Used));

        emit Deposited(msg.sender, receiver, amount0Used, amount1Used, shares);
    }

    /// @notice Burn SkewBook shares for pro-rata reserves; intentionally ungated even while paused or stale.
    function withdraw(uint256 shares, uint256 amount0Min, uint256 amount1Min, address receiver)
        external
        nonReentrant
        returns (uint256 amount0Out, uint256 amount1Out)
    {
        if (!_initialized) revert PoolNotInitialized();
        if (shares == 0) revert ZeroShares();
        if (receiver == address(0)) revert Unauthorized();
        uint256 bal = _balanceOf[msg.sender];
        if (bal < shares) revert InsufficientShares();

        uint256 supply = _totalSupply;
        amount0Out = FullMath.mulDiv(shares, reserve0, supply);
        amount1Out = FullMath.mulDiv(shares, reserve1, supply);
        if (amount0Out < amount0Min || amount1Out < amount1Min) revert SlippageExceeded();

        _balanceOf[msg.sender] = bal - shares;
        _totalSupply = supply - shares;
        reserve0 -= amount0Out;
        reserve1 -= amount1Out;

        poolManager.unlock(abi.encode(CallbackAction.Withdraw, receiver, amount0Out, amount1Out));

        emit Withdrawn(msg.sender, receiver, shares, amount0Out, amount1Out);
    }

    /// @notice Update active Avellaneda-Stoikov quoting parameters strictly within the approved CuratorMandate.
    function tune(CurveParams calldata nextParams) external onlyCuratorOrAdmin {
        _applyTune(msg.sender, nextParams, false);
    }

    /// @notice Gaslessly execute a curator- or admin-signed EIP-712 parameter tune intent.
    function tuneWithIntent(TuneIntent calldata intent, bytes calldata signature) external {
        if (block.timestamp > intent.deadline) revert ExpiredIntent(intent.deadline);
        bytes32 paramsHash = keccak256(
            abi.encode(
                CURVE_PARAMS_TYPEHASH,
                intent.params.gammaBps,
                intent.params.baseSpreadBps,
                intent.params.kappaBps,
                intent.params.targetSkewBps,
                intent.params.maxShiftBps,
                intent.params.maxSwapFractionBps
            )
        );
        bytes32 digest = _hashTypedDataV4(keccak256(abi.encode(TUNE_INTENT_TYPEHASH, paramsHash, intent.nonce, intent.deadline)));
        (address signer, ECDSA.RecoverError err,) = ECDSA.tryRecoverCalldata(digest, signature);
        if (err != ECDSA.RecoverError.NoError || (signer != curator && signer != admin)) {
            revert InvalidSignature();
        }
        if (_usedNonces[signer][intent.nonce]) revert InvalidNonce(intent.nonce);
        _usedNonces[signer][intent.nonce] = true;
        _applyTune(signer, intent.params, true);
    }

    /// @notice Cancel an unused EIP-712 intent nonce before relay.
    function invalidateNonce(uint256 nonce) external onlyCuratorOrAdmin {
        if (_usedNonces[msg.sender][nonce]) revert InvalidNonce(nonce);
        _usedNonces[msg.sender][nonce] = true;
        emit NonceInvalidated(msg.sender, nonce);
    }

    /// @notice Propose a new CuratorMandate subject to `MANDATE_TIMELOCK` (or instant when strictly tightening).
    function proposeMandate(CuratorMandate calldata nextMandate) external onlyAdmin {
        CuratorMandateLib.validate(nextMandate);
        CuratorMandateLib.checkParams(nextMandate, _curveParams);

        uint48 executeAfter = CuratorMandateLib.tightens(_mandate, nextMandate)
            ? uint48(block.timestamp)
            : uint48(block.timestamp) + MANDATE_TIMELOCK;

        _pendingProposal = MandateProposal({mandate: nextMandate, executeAfter: executeAfter});
        emit MandateProposed(executeAfter, nextMandate);
    }

    /// @notice Execute a matured mandate proposal after timelock expiration.
    function executeMandate() external onlyAdmin {
        MandateProposal memory prop = _pendingProposal;
        if (prop.executeAfter == 0) revert NoPendingProposal();
        if (block.timestamp < prop.executeAfter) revert TimelockActive(prop.executeAfter);

        _mandate = prop.mandate;
        delete _pendingProposal;
        emit MandateExecuted(prop.mandate);
    }

    /// @notice Cancel a pending mandate proposal before execution.
    function cancelMandate() external onlyAdmin {
        if (_pendingProposal.executeAfter == 0) revert NoPendingProposal();
        delete _pendingProposal;
        emit MandateCancelled();
    }

    /// @notice Emergency pause (`guardian` or `admin`) or unpause (`admin` only).
    function pause(bool nextPaused) external {
        if (nextPaused) {
            if (msg.sender != guardian && msg.sender != admin) revert Unauthorized();
        } else {
            if (msg.sender != admin) revert Unauthorized();
        }
        paused = nextPaused;
        emit PausedStateChanged(msg.sender, nextPaused);
    }

    /// @notice Tighten-only defensive parameter adjustment usable immediately by the guardian during stress.
    function tighten(CurveParams calldata defensiveParams) external onlyGuardianOrAdmin {
        CuratorMandateLib.enforceDefensiveStep(_mandate, _curveParams, defensiveParams);
        _curveParams = defensiveParams;
        emit ParamsTuned(
            msg.sender,
            defensiveParams.gammaBps,
            defensiveParams.baseSpreadBps,
            defensiveParams.kappaBps,
            defensiveParams.targetSkewBps,
            defensiveParams.maxShiftBps,
            defensiveParams.maxSwapFractionBps,
            false
        );
    }

    function setCurator(address nextCurator) external onlyAdmin {
        if (nextCurator == address(0)) revert Unauthorized();
        emit CuratorUpdated(curator, nextCurator);
        curator = nextCurator;
    }

    function setGuardian(address nextGuardian) external onlyAdmin {
        if (nextGuardian == address(0)) revert Unauthorized();
        emit GuardianUpdated(guardian, nextGuardian);
        guardian = nextGuardian;
    }

    /// @inheritdoc IUnlockCallback
    function unlockCallback(bytes calldata rawData) external onlyPoolManager returns (bytes memory) {
        (CallbackAction action, address party, uint256 amount0, uint256 amount1) =
            abi.decode(rawData, (CallbackAction, address, uint256, uint256));
        PoolKey memory key = _poolKey;

        if (action == CallbackAction.Deposit) {
            _settleExactAndTakeClaims(key.currency0, party, amount0);
            _settleExactAndTakeClaims(key.currency1, party, amount1);
        } else {
            if (amount0 > 0) {
                key.currency0.settle(poolManager, address(this), amount0, true);
                key.currency0.take(poolManager, party, amount0, false);
            }
            if (amount1 > 0) {
                key.currency1.settle(poolManager, address(this), amount1, true);
                key.currency1.take(poolManager, party, amount1, false);
            }
        }
        return "";
    }

    /// @notice Preview a quote against current live (or truncated TWAP fallback) oracle state.
    function previewSwap(bool zeroForOne, int256 amountSpecified)
        external
        view
        nonReentrantView
        returns (QuoteResult memory quote, bool usedFallbackOracle)
    {
        if (!_initialized) revert PoolNotInitialized();
        (quote, usedFallbackOracle) = _quote(zeroForOne, amountSpecified);
    }

    /// @notice Return complete single-call UI/bot snapshot.
    function getSnapshot() external view nonReentrantView returns (PoolSnapshot memory snap) {
        (OraclePrice activePx, bool usedFallback) = _resolveOracle();
        (, uint48 updatedAt) = _tryOracleTimestamp();

        snap = PoolSnapshot({
            poolId: _poolId,
            reserve0: reserve0,
            reserve1: reserve1,
            totalSupply: _totalSupply,
            oracleSqrtPriceX96: activePx.sqrtPriceX96(),
            oracleUpdatedAt: updatedAt,
            oracleLive: !usedFallback,
            truncatedTick: _observation.lastTruncatedTick,
            inventorySkewBps: reserve0 == 0 && reserve1 == 0
                ? int24(0)
                : ASMath.inventorySkewBps(reserve0, reserve1, activePx, _curveParams.targetSkewBps),
            sigmaBps: _volState.sigmaBps,
            volClock: _volState.lastClock,
            paused: paused,
            curveParams: _curveParams,
            mandate: _mandate
        });
    }

    function poolKey() external view returns (PoolKey memory) {
        return _poolKey;
    }

    function balanceOf(address owner) external view returns (uint256) {
        return _balanceOf[owner];
    }

    function totalSupply() external view returns (uint256) {
        return _totalSupply;
    }

    function mandate() external view returns (CuratorMandate memory) {
        return _mandate;
    }

    function curveParams() external view returns (CurveParams memory) {
        return _curveParams;
    }

    function volState() external view returns (VolState memory) {
        return _volState;
    }

    function pendingProposal() external view returns (MandateProposal memory) {
        return _pendingProposal;
    }

    function isNonceUsed(address signer, uint256 nonce) external view returns (bool) {
        return _usedNonces[signer][nonce];
    }

    function DOMAIN_SEPARATOR() external view returns (bytes32) {
        return _domainSeparatorV4();
    }

    function _domainSeparatorV4() private view returns (bytes32) {
        return block.chainid == _cachedChainId ? _cachedDomainSeparator : _buildDomainSeparator();
    }

    function _buildDomainSeparator() private view returns (bytes32) {
        return keccak256(abi.encode(_EIP712_DOMAIN_TYPEHASH, _NAME_HASH, _VERSION_HASH, block.chainid, address(this)));
    }

    function _hashTypedDataV4(bytes32 structHash) private view returns (bytes32) {
        return keccak256(abi.encodePacked("\x19\x01", _domainSeparatorV4(), structHash));
    }

    function _beforeInitialize(address, PoolKey calldata key, uint160 sqrtPriceX96)
        internal
        override
        returns (bytes4)
    {
        if (_initialized) revert PoolAlreadyInitialized();
        if (address(key.hooks) != address(this) || key.currency0.isAddressZero()) revert InvalidPoolHook();

        _poolKey = key;
        _poolId = key.toId();
        _initialized = true;

        int24 initialTick = _tryLiveTick(sqrtPriceX96);
        _observation.seed(initialTick, uint48(block.timestamp), maxStepTicks);
        _volState.lastTick = initialTick;
        _volState.lastClock = _clock();

        emit PoolInitialized(_poolId, oracle, admin, curator, guardian, initialTick);
        return this.beforeInitialize.selector;
    }

    function _beforeAddLiquidity(address, PoolKey calldata, ModifyLiquidityParams calldata, bytes calldata)
        internal
        pure
        override
        returns (bytes4)
    {
        revert Unauthorized();
    }

    function _beforeRemoveLiquidity(address, PoolKey calldata, ModifyLiquidityParams calldata, bytes calldata)
        internal
        pure
        override
        returns (bytes4)
    {
        revert Unauthorized();
    }

    function _beforeSwap(address, PoolKey calldata key, SwapParams calldata params, bytes calldata)
        internal
        override
        returns (bytes4, BeforeSwapDelta, uint24)
    {
        if (paused) revert Paused();
        if (PoolId.unwrap(key.toId()) != PoolId.unwrap(_poolId)) revert PoolNotInitialized();

        (QuoteResult memory q, bool usedFallback) = _quote(params.zeroForOne, params.amountSpecified);

        if (params.zeroForOne) {
            reserve0 += q.amountIn;
            reserve1 -= q.amountOut;
        } else {
            reserve1 += q.amountIn;
            reserve0 -= q.amountOut;
        }

        bool exactInput = params.amountSpecified < 0;
        (Currency specified, Currency unspecified) =
            (params.zeroForOne == exactInput) ? (key.currency0, key.currency1) : (key.currency1, key.currency0);

        BeforeSwapDelta delta;
        if (exactInput) {
            specified.take(poolManager, address(this), q.amountIn, true);
            unspecified.settle(poolManager, address(this), q.amountOut, true);
            delta = toBeforeSwapDelta(q.amountIn.toInt128(), -q.amountOut.toInt128());
        } else {
            unspecified.take(poolManager, address(this), q.amountIn, true);
            specified.settle(poolManager, address(this), q.amountOut, true);
            delta = toBeforeSwapDelta(-q.amountOut.toInt128(), q.amountIn.toInt128());
        }

        _storeTransientSwap(q, usedFallback);
        return (this.beforeSwap.selector, delta, 0);
    }

    function _afterSwap(
        address sender,
        PoolKey calldata,
        SwapParams calldata params,
        BalanceDelta,
        bytes calldata
    ) internal override returns (bytes4, int128) {
        (bool ok, OraclePrice px) = oracle.tryRead(_mandate.oracleMaxAge);
        int24 activeTick;
        if (ok) {
            activeTick = _tickOf(px.sqrtPriceX96());
            _observation.record(activeTick, uint48(block.timestamp));
        } else {
            activeTick = _observation.lastTruncatedTick;
        }
        VolState memory nextVol = ASMath.updateVolatility(_volState, activeTick, _clock());
        _volState = nextVol;

        (QuoteResult memory q, bool usedFallback) = _loadTransientSwap();
        emit SwapSkewed(
            sender,
            params.zeroForOne,
            q.amountIn,
            q.amountOut,
            q.reservationShiftBps,
            q.halfSpreadBps,
            q.effectiveSpreadBps,
            q.preSkewBps,
            q.postSkewBps,
            nextVol.sigmaBps,
            usedFallback
        );
        return (this.afterSwap.selector, 0);
    }

    function _applyTune(address actor, CurveParams memory nextParams, bool viaSignedIntent) internal {
        CuratorMandateLib.checkParams(_mandate, nextParams);
        _curveParams = nextParams;
        emit ParamsTuned(
            actor,
            nextParams.gammaBps,
            nextParams.baseSpreadBps,
            nextParams.kappaBps,
            nextParams.targetSkewBps,
            nextParams.maxShiftBps,
            nextParams.maxSwapFractionBps,
            viaSignedIntent
        );
    }

    function _settleExactAndTakeClaims(Currency currency, address payer, uint256 amount) private {
        if (amount == 0) return;
        address token = Currency.unwrap(currency);
        uint256 beforeBal = IERC20(token).balanceOf(address(poolManager));
        currency.settle(poolManager, payer, amount, false);
        uint256 afterBal = IERC20(token).balanceOf(address(poolManager));
        if (afterBal - beforeBal != amount) revert NotPlainErc20();
        currency.take(poolManager, address(this), amount, true);
    }

    function _quote(bool zeroForOne, int256 amountSpecified)
        private
        view
        returns (QuoteResult memory q, bool usedFallback)
    {
        OraclePrice px;
        (px, usedFallback) = _resolveOracle();
        q = ASMath.quoteSwap(reserve0, reserve1, px, _curveParams, _volState.sigmaBps, zeroForOne, amountSpecified);
    }

    function _tryLiveTick(uint160 fallbackSqrtPriceX96) private view returns (int24) {
        (bool ok, OraclePrice px) = oracle.tryRead(_mandate.oracleMaxAge);
        return _tickOf(ok ? px.sqrtPriceX96() : fallbackSqrtPriceX96);
    }

    function _tickOf(uint160 sqrtPriceX96) private pure returns (int24) {
        return TickMath.getTickAtSqrtPrice(sqrtPriceX96);
    }

    function _resolveOracle() internal view returns (OraclePrice px, bool usedFallback) {
        bool ok;
        (ok, px) = oracle.tryRead(_mandate.oracleMaxAge);
        if (!ok) {
            px = _observation.fallbackPrice();
            usedFallback = true;
        }
    }

    function _tryOracleTimestamp() private view returns (uint160 sqrtP, uint48 updatedAt) {
        (bool ok, bytes memory ret) = address(oracle).staticcall(abi.encodeCall(IPriceOracle.latestPrice, ()));
        if (ok && ret.length >= 64) {
            (sqrtP, updatedAt) = abi.decode(ret, (uint160, uint48));
        }
    }

    function _clock() internal view returns (uint48) {
        address predeploy = FLASHBLOCK_NUMBER;
        if (predeploy.code.length > 0) {
            (bool ok, bytes memory ret) = predeploy.staticcall(abi.encodeCall(IFlashblockNumber.getFlashblockNumber, ()));
            if (ok && ret.length >= 32) {
                return uint48(abi.decode(ret, (uint256)));
            }
        }
        return uint48(block.number);
    }

    function _storeTransientSwap(QuoteResult memory q, bool usedFallback) private {
        uint256 packedAmounts = (uint256(uint128(q.amountIn)) << 128) | uint256(uint128(q.amountOut));
        uint256 packedMetrics = (uint256(uint24(q.reservationShiftBps)) << 96) | (uint256(q.halfSpreadBps) << 80)
            | (uint256(uint24(q.effectiveSpreadBps)) << 56) | (uint256(uint24(q.preSkewBps)) << 32)
            | (uint256(uint24(q.postSkewBps)) << 8) | (usedFallback ? 1 : 0);

        _SWAP_AMOUNTS_SLOT.asUint256().tstore(packedAmounts);
        _SWAP_METRICS_SLOT.asUint256().tstore(packedMetrics);
    }

    function _loadTransientSwap() private view returns (QuoteResult memory q, bool usedFallback) {
        uint256 packedAmounts = _SWAP_AMOUNTS_SLOT.asUint256().tload();
        uint256 packedMetrics = _SWAP_METRICS_SLOT.asUint256().tload();

        q.amountIn = packedAmounts >> 128;
        q.amountOut = uint128(packedAmounts);
        q.reservationShiftBps = int24(uint24(packedMetrics >> 96));
        q.halfSpreadBps = uint16(packedMetrics >> 80);
        q.effectiveSpreadBps = int24(uint24(packedMetrics >> 56));
        q.preSkewBps = int24(uint24(packedMetrics >> 32));
        q.postSkewBps = int24(uint24(packedMetrics >> 8));
        usedFallback = (packedMetrics & 1) == 1;
    }
}
