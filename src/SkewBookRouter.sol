// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Permit.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {CurrencySettler} from "@openzeppelin/uniswap-hooks/src/utils/CurrencySettler.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";

import {ISkewBook} from "./interfaces/ISkewBook.sol";

interface IPythPull {
    function getUpdateFee(bytes[] calldata updateData) external view returns (uint256 feeAmount);
    function updatePriceFeeds(bytes[] calldata updateData) external payable;
}

/// @title SkewBookRouter
/// @notice Single-transaction UX router bundling Pyth pull updates, EIP-2612 permits, swaps, and LP deposits.
contract SkewBookRouter is IUnlockCallback, ReentrancyGuardTransient {
    using CurrencySettler for Currency;
    using SafeERC20 for IERC20;

    struct PermitData {
        uint256 amount;
        uint256 deadline;
        uint8 v;
        bytes32 r;
        bytes32 s;
    }

    struct SwapCallbackData {
        address trader;
        PoolKey key;
        SwapParams params;
        uint256 minOutOrMaxIn;
    }

    error NotPoolManager();
    error ExpiredDeadline(uint256 deadline);
    error InsufficientPythFee(uint256 required, uint256 provided);
    error SlippageExceeded();
    error RefundFailed();
    error InvalidPoolPair();

    IPoolManager public immutable poolManager;

    constructor(IPoolManager _poolManager) {
        poolManager = _poolManager;
    }

    /// @notice Execute a swap without Pyth pull updates.
    function swap(PoolKey calldata key, SwapParams calldata params, uint256 minOutOrMaxIn, uint256 deadline)
        external
        nonReentrant
        returns (BalanceDelta delta)
    {
        delta = _executeSwap(key, params, minOutOrMaxIn, deadline);
    }

    /// @notice Atomically update Pyth price feeds (if payload provided) and execute a swap.
    function swapExactWithPyth(
        PoolKey calldata key,
        IPythPull pyth,
        bytes[] calldata pythUpdateData,
        SwapParams calldata params,
        uint256 minOutOrMaxIn,
        uint256 deadline
    ) external payable nonReentrant returns (BalanceDelta delta) {
        _applyPythUpdateAndRefund(pyth, pythUpdateData);
        delta = _executeSwap(key, params, minOutOrMaxIn, deadline);
    }

    /// @notice Atomically consume an EIP-2612 permit on the input token, update Pyth (optional), and swap.
    function swapWithPythAndPermit(
        PoolKey calldata key,
        IPythPull pyth,
        bytes[] calldata pythUpdateData,
        SwapParams calldata params,
        uint256 minOutOrMaxIn,
        PermitData calldata permit,
        uint256 deadline
    ) external payable nonReentrant returns (BalanceDelta delta) {
        address inToken = Currency.unwrap(params.zeroForOne ? key.currency0 : key.currency1);
        _tryPermit(inToken, msg.sender, address(this), permit);
        _applyPythUpdateAndRefund(pyth, pythUpdateData);
        delta = _executeSwap(key, params, minOutOrMaxIn, deadline);
    }

    /// @notice Atomically consume EIP-2612 permits on both pool tokens, deposit into `hook`, and refund leftovers.
    function depositWithPermit(
        ISkewBook hook,
        uint256 amount0Desired,
        uint256 amount1Desired,
        uint256 minShares,
        PermitData calldata permit0,
        PermitData calldata permit1,
        address receiver
    ) external nonReentrant returns (uint256 amount0Used, uint256 amount1Used, uint256 shares) {
        PoolKey memory key = hook.poolKey();
        if (address(key.hooks) != address(hook)) revert InvalidPoolPair();

        address token0 = Currency.unwrap(key.currency0);
        address token1 = Currency.unwrap(key.currency1);

        _tryPermit(token0, msg.sender, address(this), permit0);
        _tryPermit(token1, msg.sender, address(this), permit1);

        if (amount0Desired > 0) {
            IERC20(token0).safeTransferFrom(msg.sender, address(this), amount0Desired);
            IERC20(token0).forceApprove(address(hook), amount0Desired);
        }
        if (amount1Desired > 0) {
            IERC20(token1).safeTransferFrom(msg.sender, address(this), amount1Desired);
            IERC20(token1).forceApprove(address(hook), amount1Desired);
        }

        (amount0Used, amount1Used, shares) = hook.deposit(amount0Desired, amount1Desired, minShares, receiver);

        if (amount0Desired > amount0Used) {
            IERC20(token0).forceApprove(address(hook), 0);
            IERC20(token0).safeTransfer(msg.sender, amount0Desired - amount0Used);
        }
        if (amount1Desired > amount1Used) {
            IERC20(token1).forceApprove(address(hook), 0);
            IERC20(token1).safeTransfer(msg.sender, amount1Desired - amount1Used);
        }
    }

    /// @inheritdoc IUnlockCallback
    function unlockCallback(bytes calldata rawData) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        SwapCallbackData memory data = abi.decode(rawData, (SwapCallbackData));

        BalanceDelta delta = poolManager.swap(data.key, data.params, "");

        Currency inCur = data.params.zeroForOne ? data.key.currency0 : data.key.currency1;
        Currency outCur = data.params.zeroForOne ? data.key.currency1 : data.key.currency0;
        int128 rawIn = data.params.zeroForOne ? delta.amount0() : delta.amount1();
        int128 rawOut = data.params.zeroForOne ? delta.amount1() : delta.amount0();

        uint256 amountIn = rawIn < 0 ? uint256(uint128(-rawIn)) : 0;
        uint256 amountOut = rawOut > 0 ? uint256(uint128(rawOut)) : 0;

        bool exactInput = data.params.amountSpecified < 0;
        if (exactInput) {
            if (amountOut < data.minOutOrMaxIn) revert SlippageExceeded();
        } else {
            if (amountIn > data.minOutOrMaxIn) revert SlippageExceeded();
        }

        inCur.settle(poolManager, data.trader, amountIn, false);
        outCur.take(poolManager, data.trader, amountOut, false);
        return abi.encode(delta);
    }

    function _executeSwap(PoolKey calldata key, SwapParams calldata params, uint256 minOutOrMaxIn, uint256 deadline)
        private
        returns (BalanceDelta delta)
    {
        if (block.timestamp > deadline) revert ExpiredDeadline(deadline);
        delta = abi.decode(
            poolManager.unlock(abi.encode(SwapCallbackData(msg.sender, key, params, minOutOrMaxIn))), (BalanceDelta)
        );
    }

    function _applyPythUpdateAndRefund(IPythPull pyth, bytes[] calldata pythUpdateData) private {
        uint256 fee;
        if (pythUpdateData.length > 0 && address(pyth) != address(0)) {
            fee = pyth.getUpdateFee(pythUpdateData);
            if (msg.value < fee) revert InsufficientPythFee(fee, msg.value);
            pyth.updatePriceFeeds{value: fee}(pythUpdateData);
        }
        uint256 refund = msg.value - fee;
        if (refund > 0) {
            (bool ok,) = msg.sender.call{value: refund}("");
            if (!ok) revert RefundFailed();
        }
    }

    function _tryPermit(address token, address owner, address spender, PermitData calldata p) private {
        if (p.deadline == 0 || p.amount == 0) return;
        try IERC20Permit(token).permit(owner, spender, p.amount, p.deadline, p.v, p.r, p.s) {} catch {}
    }
}
