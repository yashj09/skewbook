// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {CurveParams, QuoteResult, VolState} from "../libraries/ASMath.sol";
import {IPriceOracle} from "./IPriceOracle.sol";

/// @notice Interface for the SkewBook Avellaneda-Stoikov curated market-making hook.
interface ISkewBook {
    /// @notice Timelock-enforced envelope bounding all active curator parameter updates.
    struct CuratorMandate {
        uint32 gammaMinBps;
        uint32 gammaMaxBps;
        uint16 baseSpreadMinBps;
        uint16 baseSpreadMaxBps;
        uint16 kappaMinBps;
        uint16 kappaMaxBps;
        int16 targetSkewMinBps;
        int16 targetSkewMaxBps;
        uint16 maxShiftCapBps;
        uint16 maxSwapFractionCapBps;
        uint32 oracleMaxAge;
    }

    /// @notice Pending timelocked mandate change waiting for `executeAfter`.
    struct MandateProposal {
        CuratorMandate mandate;
        uint48 executeAfter;
    }

    /// @notice EIP-712 signed payload allowing delegated gasless curator updates.
    struct TuneIntent {
        CurveParams params;
        uint256 nonce;
        uint256 deadline;
    }

    /// @notice Single-call read model for UI dashboards and verification scripts.
    struct PoolSnapshot {
        PoolId poolId;
        uint256 reserve0;
        uint256 reserve1;
        uint256 totalSupply;
        uint160 oracleSqrtPriceX96;
        uint48 oracleUpdatedAt;
        bool oracleLive;
        int24 truncatedTick;
        int24 inventorySkewBps;
        uint64 sigmaBps;
        uint48 volClock;
        bool paused;
        CurveParams curveParams;
        CuratorMandate mandate;
    }

    error Unauthorized();
    error PoolNotInitialized();
    error PoolAlreadyInitialized();
    error InvalidPoolHook();
    error Paused();
    error ZeroAmount();
    error ZeroShares();
    error InsufficientShares();
    error SlippageExceeded();
    error NotPlainErc20();
    error InvalidOracle();
    error TimelockActive(uint48 executeAfter);
    error NoPendingProposal();
    error ExpiredIntent(uint256 deadline);
    error InvalidSignature();
    error InvalidNonce(uint256 nonce);

    event PoolInitialized(
        PoolId indexed poolId,
        IPriceOracle indexed oracle,
        address admin,
        address curator,
        address guardian,
        int24 initialTick
    );
    event Deposited(
        address indexed caller, address indexed receiver, uint256 amount0, uint256 amount1, uint256 shares
    );
    event Withdrawn(
        address indexed caller, address indexed receiver, uint256 shares, uint256 amount0, uint256 amount1
    );
    event SwapSkewed(
        address indexed sender,
        bool indexed zeroForOne,
        uint256 amountIn,
        uint256 amountOut,
        int24 reservationShiftBps,
        uint16 halfSpreadBps,
        int24 effectiveSpreadBps,
        int24 preSkewBps,
        int24 postSkewBps,
        uint64 sigmaBps,
        bool usedFallbackOracle
    );
    event ParamsTuned(
        address indexed actor,
        uint32 gammaBps,
        uint16 baseSpreadBps,
        uint16 kappaBps,
        int16 targetSkewBps,
        uint16 maxShiftBps,
        uint16 maxSwapFractionBps,
        bool viaSignedIntent
    );
    event MandateProposed(uint48 executeAfter, CuratorMandate mandate);
    event MandateExecuted(CuratorMandate mandate);
    event MandateCancelled();
    event CuratorUpdated(address indexed previousCurator, address indexed newCurator);
    event GuardianUpdated(address indexed previousGuardian, address indexed newGuardian);
    event PausedStateChanged(address indexed actor, bool paused);
    event NonceInvalidated(address indexed curator, uint256 nonce);

    function deposit(uint256 amount0Desired, uint256 amount1Desired, uint256 minShares, address receiver)
        external
        returns (uint256 amount0Used, uint256 amount1Used, uint256 shares);

    function withdraw(uint256 shares, uint256 amount0Min, uint256 amount1Min, address receiver)
        external
        returns (uint256 amount0Out, uint256 amount1Out);

    function tune(CurveParams calldata nextParams) external;

    function tuneWithIntent(TuneIntent calldata intent, bytes calldata signature) external;

    function invalidateNonce(uint256 nonce) external;

    function proposeMandate(CuratorMandate calldata nextMandate) external;

    function executeMandate() external;

    function cancelMandate() external;

    function pause(bool nextPaused) external;

    function tighten(CurveParams calldata defensiveParams) external;

    function setCurator(address nextCurator) external;

    function setGuardian(address nextGuardian) external;

    function previewSwap(bool zeroForOne, int256 amountSpecified)
        external
        view
        returns (QuoteResult memory quote, bool usedFallbackOracle);

    function getSnapshot() external view returns (PoolSnapshot memory);

    function poolKey() external view returns (PoolKey memory);

    function balanceOf(address owner) external view returns (uint256);

    function totalSupply() external view returns (uint256);

    function mandate() external view returns (CuratorMandate memory);

    function curveParams() external view returns (CurveParams memory);

    function volState() external view returns (VolState memory);

    function pendingProposal() external view returns (MandateProposal memory);

    function isNonceUsed(address signer, uint256 nonce) external view returns (bool);

    function DOMAIN_SEPARATOR() external view returns (bytes32);
}
