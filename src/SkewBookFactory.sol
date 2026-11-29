// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Create2} from "@openzeppelin/contracts/utils/Create2.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";

import {SkewBook} from "./SkewBook.sol";

/// @title SkewBookFactory
/// @notice Deterministic CREATE2 factory validating canonical SkewBook bytecode, deploying hooks, and initializing pools.
contract SkewBookFactory {
    struct DeployedPool {
        address hook;
        PoolId poolId;
        PoolKey key;
        address curator;
        string label;
    }

    error InvalidCreationCode();
    error InvalidPoolManager();
    error InvalidHookAddress();

    IPoolManager public immutable poolManager;
    bytes32 public immutable creationCodeHash;

    DeployedPool[] private _pools;
    mapping(address => bool) public isSkewBookPool;

    event PoolDeployed(address indexed hook, PoolId indexed poolId, address indexed curator, string label);

    constructor(IPoolManager _poolManager, bytes32 _creationCodeHash) {
        if (address(_poolManager) == address(0)) revert InvalidPoolManager();
        if (_creationCodeHash == bytes32(0)) revert InvalidCreationCode();
        poolManager = _poolManager;
        creationCodeHash = _creationCodeHash;
    }

    /// @notice Deterministically deploy a canonical SkewBook hook and initialize its Uniswap v4 pool.
    function deployPool(
        bytes32 salt,
        SkewBook.InitConfig calldata cfg,
        PoolKey calldata key,
        uint160 initSqrtPriceX96,
        bytes calldata skewBookCreationCode,
        string calldata label
    ) external returns (address hook, PoolId poolId) {
        if (cfg.poolManager != poolManager) revert InvalidPoolManager();
        if (keccak256(skewBookCreationCode) != creationCodeHash) revert InvalidCreationCode();

        bytes memory initCode = abi.encodePacked(skewBookCreationCode, abi.encode(cfg));
        hook = Create2.deploy(0, salt, initCode);
        if (key.hooks != IHooks(hook)) revert InvalidHookAddress();

        poolId = key.toId();
        poolManager.initialize(key, initSqrtPriceX96);

        isSkewBookPool[hook] = true;
        _pools.push(DeployedPool({hook: hook, poolId: poolId, key: key, curator: cfg.curator, label: label}));
        emit PoolDeployed(hook, poolId, cfg.curator, label);
    }

    /// @notice Compute the CREATE2 hook address before deployment for off-chain or script salt mining.
    function computeHookAddress(
        bytes32 salt,
        SkewBook.InitConfig calldata cfg,
        bytes calldata skewBookCreationCode
    ) external view returns (address) {
        if (keccak256(skewBookCreationCode) != creationCodeHash) revert InvalidCreationCode();
        bytes32 initCodeHash = keccak256(abi.encodePacked(skewBookCreationCode, abi.encode(cfg)));
        return Create2.computeAddress(salt, initCodeHash, address(this));
    }

    function poolCount() external view returns (uint256) {
        return _pools.length;
    }

    function getPools() external view returns (DeployedPool[] memory) {
        return _pools;
    }
}
