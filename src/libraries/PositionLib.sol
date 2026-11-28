// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {ERC20} from "solmate/src/tokens/ERC20.sol";
import {SafeTransferLib} from "solmate/src/utils/SafeTransferLib.sol";

import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Position} from "@uniswap/v4-core/src/libraries/Position.sol";
import {SafeCast} from "@uniswap/v4-core/src/libraries/SafeCast.sol";
import {SqrtPriceMath} from "@uniswap/v4-core/src/libraries/SqrtPriceMath.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {TransientStateLibrary} from "@uniswap/v4-core/src/libraries/TransientStateLibrary.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams, SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {LiquidityAmounts} from "@uniswap/v4-periphery/src/libraries/LiquidityAmounts.sol";

import {Mandate, MandateLib, RebalanceSnapshot} from "./MandateLib.sol";
import {OraclePrice} from "./OraclePrice.sol";
import {EpochState} from "./ParLite.sol";
import {Holdings, ShareMath, Slice} from "./ShareMath.sol";
import {TickTrail, Trail} from "./TickTrail.sol";

/// @notice The vault's one position. Its liquidity is read from the PoolManager, never stored.
struct Range {
    int24 tickLower;
    int24 tickUpper;
}

/// @notice A rebalance as the curator asked for it, with the oracle price Charter read once for it.
struct Rebalance {
    int24 tickLower;
    int24 tickUpper;
    bool zeroForOne;
    /// 0 for a swapless re-range.
    uint128 amountIn;
    OraclePrice price;
}

/// @notice A deposit as the LP asked for it, with the oracle price Charter read once for it.
struct Deposit {
    address payer;
    /// The supply before the deposit; 0 for the first.
    uint256 supply;
    uint256 amount0Max;
    uint256 amount1Max;
    OraclePrice price;
}

/// @notice What `PositionLib.unlock` can be asked to do. Each Charter entry point encodes exactly one.
enum Op {
    Deposit,
    Withdraw,
    Rebalance,
    PullToIdle,
    CollectFees
}

/// @notice The vault's position: Charter's whole unlock callback (deposit, withdraw, rebalance, pull to
/// idle, fee collection), the rebalance's pre-trade snapshot, and the one call site of `modifyLiquidity`.
/// @dev Linked, not inlined, to keep Charter under EIP-170. Charter reaches every function by DELEGATECALL,
/// so this code runs as Charter: Charter's storage, its claims, its PoolManager deltas and its position key.
/// It is not a second contract with authority of its own; nothing here is callable to effect except through
/// Charter's role checks and lock.
library PositionLib {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;
    using TransientStateLibrary for IPoolManager;

    /// @notice The PoolManager received a different amount than the deposit transferred: a fee-on-transfer,
    /// rebasing or otherwise non-plain ERC-20. Charter supports plain ERC-20s only.
    error NotPlainErc20(Currency currency, uint256 sent, uint256 received);

    /// @notice Charter's `unlockCallback`. `data` is `abi.encode(Op, args...)`, each Charter entry point
    /// encoding exactly one op. Every branch ends with every delta settled.
    /// @dev The withdraw branch reads the range, the fee counter, the receiver, the supply and the shares,
    /// and nothing else: not `m`, no oracle, no deadline, no role.
    function unlock(
        IPoolManager manager,
        PoolKey memory key,
        Range storage range,
        EpochState storage epoch,
        Mandate storage m,
        bytes calldata data
    ) external returns (bytes memory) {
        Op op = abi.decode(data[:32], (Op));
        if (op == Op.Deposit) {
            (, Deposit memory d) = abi.decode(data, (Op, Deposit));
            (uint256 shares, uint256 amount0, uint256 amount1) = _deposit(manager, key, range, epoch, m, d);
            return abi.encode(shares, amount0, amount1);
        }
        if (op == Op.Withdraw) {
            (, address receiver, uint256 supply, uint256 shares) = abi.decode(data, (Op, address, uint256, uint256));
            (uint256 amount0, uint256 amount1) = _withdraw(manager, key, range, epoch, receiver, supply, shares);
            return abi.encode(amount0, amount1);
        }
        if (op == Op.Rebalance) {
            (, Rebalance memory r) = abi.decode(data, (Op, Rebalance));
            return abi.encode(_rebalance(manager, key, range, epoch, m, r));
        }
        if (op == Op.CollectFees) {
            _collectFees(manager, key, range, epoch);
            return "";
        }
        // Op.PullToIdle
        _modify(manager, key, range, epoch, -int256(uint256(positionLiquidity(manager, key.toId(), range))));
        _settleClaims(manager, key.currency0);
        _settleClaims(manager, key.currency1);
        return "";
    }

    /// @notice Gather what `MandateLib.checkRebalance` judges, all read once before the pool is touched, and
    /// run it.
    function check(
        IPoolManager manager,
        PoolId poolId,
        Mandate storage m,
        EpochState storage epoch,
        Trail storage trail,
        uint48 lastRebalanceAt,
        int24 tickSpacing,
        Rebalance memory r
    ) public view {
        (, int24 spot,,) = manager.getSlot0(poolId);
        Trail memory t = trail;
        RebalanceSnapshot memory s;
        s.timestamp = uint48(block.timestamp);
        s.epochEndsAt = epoch.endsAt;
        s.lastRebalanceAt = lastRebalanceAt;
        s.rebalancesThisEpoch = epoch.rebalances;
        s.spotTick = spot;
        s.oracleTick = r.price.tick();
        s.truncatedTick = t.truncatedTick;
        s.blockOpenTick = TickTrail.blockOpenTick(t, spot, uint48(block.number));
        s.tickLower = r.tickLower;
        s.tickUpper = r.tickUpper;
        s.tickSpacing = tickSpacing;
        s.swapAmountIn = r.amountIn;
        s.activeLiquidity = manager.getLiquidity(poolId);
        MandateLib.checkRebalance(m, s);
    }

    /// @dev The rebalance's unlock body: remove everything, trade, add as much as the claims and the freed
    /// credits allow on the new range at spot, and net the rest into claims. Spot is where `check` read it:
    /// removing liquidity does not move price, and Charter's `beforeSwap` refuses a swap while Charter's lock
    /// is held.
    function _rebalance(
        IPoolManager manager,
        PoolKey memory key,
        Range storage range,
        EpochState storage epoch,
        Mandate storage m,
        Rebalance memory r
    ) private returns (uint128 liquidity) {
        uint128 old = positionLiquidity(manager, key.toId(), range);
        if (old > 0) _modify(manager, key, range, epoch, -int256(uint256(old)));
        if (r.amountIn > 0) _swapLeg(manager, key, m, r);
        range.tickLower = r.tickLower;
        range.tickUpper = r.tickUpper;
        (uint160 sqrtPriceX96,,,) = manager.getSlot0(key.toId());
        liquidity = LiquidityAmounts.getLiquidityForAmounts(
            sqrtPriceX96,
            TickMath.getSqrtPriceAtTick(r.tickLower),
            TickMath.getSqrtPriceAtTick(r.tickUpper),
            _available(manager, key.currency0),
            _available(manager, key.currency1)
        );
        if (liquidity > 0) _modify(manager, key, range, epoch, int256(uint256(liquidity)));
        _settleClaims(manager, key.currency0);
        _settleClaims(manager, key.currency1);
        uint16 maxSkewBps = m.maxSkewBps;
        if (maxSkewBps > 0) MandateLib.checkSkew(maxSkewBps, holdings(manager, key, range), r.price);
    }

    /// @dev The deposit's unlock body. First the price gate: pool spot within `maxDeviation` of the feed, on
    /// every deposit. The first deposit (`supply == 0`) sets the ratio: the whole budget goes in, as much of it
    /// as fits into the range at spot becomes liquidity and the rest idle claims, so spot decides the split
    /// and a free push of an empty pool would otherwise decide it for the depositor. Later deposits collect
    /// fees, size shares to the budget against what the pool charges at spot, and pay `ShareMath.sliceIn` of
    /// every holding in kind.
    /// @return shares for the slice, dead shares included on the first deposit
    function _deposit(
        IPoolManager manager,
        PoolKey memory key,
        Range storage range,
        EpochState storage epoch,
        Mandate storage m,
        Deposit memory d
    ) private returns (uint256 shares, uint256 amount0, uint256 amount1) {
        (, int24 spot,,) = manager.getSlot0(key.toId());
        MandateLib.checkSpot(m.maxDeviation, spot, d.price.tick());
        (shares, amount0, amount1) = d.supply == 0
            ? _seed(manager, key, range, epoch, d.amount0Max, d.amount1Max)
            : _join(manager, key, range, epoch, d.supply, d.amount0Max, d.amount1Max);
        _pay(manager, key.currency0, d.payer, amount0);
        _pay(manager, key.currency1, d.payer, amount1);
        _settleClaims(manager, key.currency0);
        _settleClaims(manager, key.currency1);
    }

    /// @dev The withdraw's unlock body: collect fees, then pay `ShareMath.sliceOut` of every holding to
    /// `receiver`. Reads holdings and the share count and nothing else: no oracle, mandate, epoch deadline or
    /// role.
    /// @param supply the supply before the caller's shares were burned
    function _withdraw(
        IPoolManager manager,
        PoolKey memory key,
        Range storage range,
        EpochState storage epoch,
        address receiver,
        uint256 supply,
        uint256 shares
    ) private returns (uint256 amount0, uint256 amount1) {
        _collectFees(manager, key, range, epoch);
        Slice memory slice = ShareMath.sliceOut(holdings(manager, key, range), supply, shares);
        BalanceDelta released;
        if (slice.liquidity > 0) released = _modify(manager, key, range, epoch, -int256(uint256(slice.liquidity)));
        amount0 = slice.idle0 + uint128(released.amount0());
        amount1 = slice.idle1 + uint128(released.amount1());
        if (amount0 > 0) manager.take(key.currency0, receiver, amount0);
        if (amount1 > 0) manager.take(key.currency1, receiver, amount1);
        _settleClaims(manager, key.currency0);
        _settleClaims(manager, key.currency1);
    }

    /// @dev Turns the position's accrued swap fees into idle claims, so the next slice cut includes them and
    /// every share owns its part.
    function _collectFees(IPoolManager manager, PoolKey memory key, Range storage range, EpochState storage epoch)
        private
    {
        if (positionLiquidity(manager, key.toId(), range) == 0) return;
        _modify(manager, key, range, epoch, 0);
        _settleClaims(manager, key.currency0);
        _settleClaims(manager, key.currency1);
    }

    /// @dev Nets Charter's open delta in `currency` against its idle claims: a credit is minted, a debt
    /// burned. Every op ends here, so only the user's own `settle` and `take` ever move an ERC-20.
    function _settleClaims(IPoolManager manager, Currency currency) private {
        int256 delta = manager.currencyDelta(address(this), currency);
        if (delta > 0) manager.mint(address(this), currency.toId(), uint256(delta));
        else if (delta < 0) manager.burn(address(this), currency.toId(), uint256(-delta));
    }

    /// @notice Everything the vault owns, derived on every call, all from the PoolManager: idle is Charter's
    /// ERC-6909 claims, liquidity is its position's. There is no stored copy to drift, and a token sent to
    /// the hook is not NAV.
    function holdings(IPoolManager manager, PoolKey memory key, Range storage range)
        internal
        view
        returns (Holdings memory)
    {
        return Holdings({
            idle0: manager.balanceOf(address(this), key.currency0.toId()),
            idle1: manager.balanceOf(address(this), key.currency1.toId()),
            liquidity: positionLiquidity(manager, key.toId(), range),
            tickLower: range.tickLower,
            tickUpper: range.tickUpper
        });
    }

    function positionLiquidity(IPoolManager manager, PoolId poolId, Range storage range)
        internal
        view
        returns (uint128)
    {
        return manager.getPositionLiquidity(
            poolId, Position.calculatePositionKey(address(this), range.tickLower, range.tickUpper, bytes32(0))
        );
    }

    /// @dev The only call site of `modifyLiquidity`. Books the fees the call collected into `epoch.fees0/1`
    /// and returns the rest, so no caller can forget the fee accounting.
    function _modify(
        IPoolManager manager,
        PoolKey memory key,
        Range storage range,
        EpochState storage epoch,
        int256 liquidityDelta
    ) private returns (BalanceDelta) {
        (BalanceDelta callerDelta, BalanceDelta feesAccrued) = manager.modifyLiquidity(
            key,
            ModifyLiquidityParams({
                tickLower: range.tickLower, tickUpper: range.tickUpper, liquidityDelta: liquidityDelta, salt: bytes32(0)
            }),
            ""
        );
        epoch.fees0 += uint128(feesAccrued.amount0());
        epoch.fees1 += uint128(feesAccrued.amount1());
        return callerDelta - feesAccrued;
    }

    /// @dev Exact input on the mandate's venue, never Charter's own pool (Charter refuses a venue naming its
    /// hook). No price limit: the bound is value out against value in at the oracle. The amounts are the
    /// swap's caller delta, after any venue hook's own delta, and a sign the leg cannot have reverts.
    function _swapLeg(IPoolManager manager, PoolKey memory key, Mandate storage m, Rebalance memory r) private {
        Mandate memory mandate = m;
        BalanceDelta delta = manager.swap(
            PoolKey({
                currency0: key.currency0,
                currency1: key.currency1,
                fee: mandate.venue.fee,
                tickSpacing: mandate.venue.tickSpacing,
                hooks: mandate.venue.hooks
            }),
            SwapParams({
                zeroForOne: r.zeroForOne,
                amountSpecified: -int256(uint256(r.amountIn)),
                sqrtPriceLimitX96: r.zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            ""
        );
        (int128 paid, int128 received) =
            r.zeroForOne ? (-delta.amount0(), delta.amount1()) : (-delta.amount1(), delta.amount0());
        MandateLib.checkSwapLeg(mandate, r.price, r.zeroForOne, SafeCast.toUint128(paid), SafeCast.toUint128(received));
    }

    function _seed(
        IPoolManager manager,
        PoolKey memory key,
        Range storage range,
        EpochState storage epoch,
        uint256 amount0,
        uint256 amount1
    ) private returns (uint256 shares, uint256, uint256) {
        shares = ShareMath.seedShares(amount0, amount1);
        (uint160 sqrtPriceX96,,,) = manager.getSlot0(key.toId());
        uint128 liquidity = LiquidityAmounts.getLiquidityForAmounts(
            sqrtPriceX96,
            TickMath.getSqrtPriceAtTick(range.tickLower),
            TickMath.getSqrtPriceAtTick(range.tickUpper),
            amount0,
            amount1
        );
        if (liquidity > 0) _modify(manager, key, range, epoch, int256(uint256(liquidity)));
        return (shares, amount0, amount1);
    }

    function _join(
        IPoolManager manager,
        PoolKey memory key,
        Range storage range,
        EpochState storage epoch,
        uint256 supply,
        uint256 amount0Max,
        uint256 amount1Max
    ) private returns (uint256 shares, uint256 amount0, uint256 amount1) {
        _collectFees(manager, key, range, epoch);
        Holdings memory h = holdings(manager, key, range);
        (uint256 position0, uint256 position1) = _chargeAtSpot(manager, key, h);
        shares = ShareMath.sharesForBudget(h, position0, position1, supply, amount0Max, amount1Max);
        if (shares == 0) revert ShareMath.DepositTooSmall();
        Slice memory slice = ShareMath.sliceIn(h, supply, shares);
        BalanceDelta charged;
        if (slice.liquidity > 0) charged = _modify(manager, key, range, epoch, int256(uint256(slice.liquidity)));
        amount0 = slice.idle0 + uint128(-charged.amount0());
        amount1 = slice.idle1 + uint128(-charged.amount1());
    }

    /// @dev Pulls the depositor's own tokens into the PoolManager, the only ERC-20 that moves in. What the
    /// PoolManager credits is what its balance grew by; anything but `amount` would leave the shares paid
    /// for with tokens that never arrived, so it reverts.
    function _pay(IPoolManager manager, Currency currency, address payer, uint256 amount) private {
        if (amount == 0) return;
        manager.sync(currency);
        SafeTransferLib.safeTransferFrom(ERC20(Currency.unwrap(currency)), payer, address(manager), amount);
        uint256 received = manager.settle();
        if (received != amount) revert NotPlainErc20(currency, amount, received);
    }

    /// @dev What `Pool.modifyLiquidity` would charge, rounded up, to add `h.liquidity` on `h`'s range now.
    /// Spot only sizes the request; the price paid is `sliceIn`, in kind.
    function _chargeAtSpot(IPoolManager manager, PoolKey memory key, Holdings memory h)
        private
        view
        returns (uint256 amount0, uint256 amount1)
    {
        (uint160 sqrtPriceX96, int24 tick,,) = manager.getSlot0(key.toId());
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

    /// @dev Idle claims plus this unlock's open delta. Checked subtraction: a trade larger than the vault
    /// holds reverts here rather than at the final burn.
    function _available(IPoolManager manager, Currency currency) private view returns (uint256) {
        int256 delta = manager.currencyDelta(address(this), currency);
        uint256 claims = manager.balanceOf(address(this), currency.toId());
        return delta < 0 ? claims - uint256(-delta) : claims + uint256(delta);
    }
}
