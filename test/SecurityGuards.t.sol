// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {ReentrancyGuardTransient} from "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";

import {SkewBook} from "../src/SkewBook.sol";
import {ISkewBook} from "../src/interfaces/ISkewBook.sol";
import {QuoteResult} from "../src/libraries/ASMath.sol";
import {SkewBookFixture} from "./utils/SkewBookFixture.sol";

/// @notice Fee-on-transfer token retaining 1% fee on every transferFrom.
contract FeeOnTransferToken is ERC20 {
    constructor() ERC20("Fee Token", "FEE") {}

    function mint(address to, uint256 amt) external {
        _mint(to, amt);
    }

    function _update(address from, address to, uint256 value) internal override {
        if (from != address(0) && to != address(0)) {
            uint256 fee = value / 100;
            super._update(from, address(0xdead), fee);
            super._update(from, to, value - fee);
        } else {
            super._update(from, to, value);
        }
    }
}

/// @notice Token attempting mutating and view reentrancy during `transferFrom`.
contract ReentrantCallbackToken is ERC20 {
    ISkewBook public targetHook;
    bool public attemptViewReentry;

    constructor() ERC20("Reenter Token", "REENT") {}

    function configure(ISkewBook _hook, bool _attemptView) external {
        targetHook = _hook;
        attemptViewReentry = _attemptView;
    }

    function mint(address to, uint256 amt) external {
        _mint(to, amt);
    }

    function transferFrom(address from, address to, uint256 value) public override returns (bool) {
        if (address(targetHook) != address(0)) {
            if (attemptViewReentry) {
                targetHook.getSnapshot();
            } else {
                targetHook.deposit(1e18, 1e6, 0, from);
            }
        }
        return super.transferFrom(from, to, value);
    }
}

/// @notice Attacker helper minting direct ERC-6909 claims to SkewBook inside PoolManager.
contract ClaimDonator is IUnlockCallback {
    IPoolManager public immutable pm;

    constructor(IPoolManager _pm) {
        pm = _pm;
    }

    function donateClaims(Currency cur, address recipient, uint256 amount) external {
        pm.unlock(abi.encode(cur, recipient, amount));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        (Currency cur, address recipient, uint256 amount) = abi.decode(data, (Currency, address, uint256));
        pm.sync(cur);
        ERC20(Currency.unwrap(cur)).transferFrom(tx.origin, address(pm), amount);
        pm.settle();
        pm.mint(recipient, cur.toId(), amount);
        return "";
    }
}

contract SecurityGuardsTest is SkewBookFixture {
    function setUp() public {
        _setupSkewBookFixture();
    }

    function test_feeOnTransferTokenRejectedAsNotPlainErc20() public {
        FeeOnTransferToken feeTok = new FeeOnTransferToken();
        (address t0, address t1) =
            address(feeTok) < address(usdc) ? (address(feeTok), address(usdc)) : (address(usdc), address(feeTok));

        SkewBook.InitConfig memory cfg = SkewBook.InitConfig({
            poolManager: poolManager,
            oracle: oracle,
            admin: admin,
            curator: curator,
            guardian: guardian,
            mandate: defaultMandate,
            initialParams: defaultParams,
            maxStepTicks: 150
        });
        address hAddr = address(uint160(type(uint160).max & ~Hooks.ALL_HOOK_MASK) - 0x80000 + HOOK_FLAGS);
        deployCodeTo("src/SkewBook.sol:SkewBook", abi.encode(cfg), hAddr);
        SkewBook feeHook = SkewBook(hAddr);

        poolManager.initialize(
            PoolKey({
                currency0: Currency.wrap(t0),
                currency1: Currency.wrap(t1),
                fee: 0,
                tickSpacing: 60,
                hooks: IHooks(hAddr)
            }),
            ETH_2000_SQRT_PRICE
        );

        feeTok.mint(lp, 100e18);
        vm.prank(admin);
        usdc.mint(lp, 100_000e6);

        vm.startPrank(lp);
        feeTok.approve(hAddr, type(uint256).max);
        usdc.approve(hAddr, type(uint256).max);
        vm.expectRevert(ISkewBook.NotPlainErc20.selector);
        feeHook.deposit(10e18, 20_000e6, 0, lp);
        vm.stopPrank();
    }

    function test_directTokenAndErc6909DonationsCannotInflateReservesOrQuotes() public {
        uint256 r0Before = hook.reserve0();
        uint256 r1Before = hook.reserve1();
        (QuoteResult memory qBefore,) = hook.previewSwap(true, -1e18);

        address attacker = makeAddr("attacker");
        vm.startPrank(admin);
        weth.mint(attacker, 50e18);
        usdc.mint(attacker, 100_000e6);
        vm.stopPrank();

        // Donate raw ERC-20 directly to PoolManager and hook.
        vm.startPrank(attacker);
        weth.transfer(address(hook), 10e18);
        usdc.transfer(address(poolManager), 20_000e6);
        vm.stopPrank();

        // Also donate PoolManager ERC-6909 claims directly to SkewBook!
        ClaimDonator donator = new ClaimDonator(poolManager);
        vm.startPrank(attacker, attacker);
        weth.approve(address(donator), type(uint256).max);
        donator.donateClaims(poolKey.currency0, address(hook), 20e18);
        vm.stopPrank();

        assertEq(hook.reserve0(), r0Before, "internal reserve0 immune to ERC-20 and ERC-6909 donations");
        assertEq(hook.reserve1(), r1Before, "internal reserve1 immune to ERC-20 and ERC-6909 donations");
        (QuoteResult memory qAfter,) = hook.previewSwap(true, -1e18);
        assertEq(qAfter.amountOut, qBefore.amountOut, "swap quote unchanged by external donations");
    }

    function test_transientReentrancyBlocksMutatingAndReadOnlyReentry() public {
        ReentrantCallbackToken rTok = new ReentrantCallbackToken();
        (address t0, address t1) =
            address(rTok) < address(usdc) ? (address(rTok), address(usdc)) : (address(usdc), address(rTok));

        SkewBook.InitConfig memory cfg = SkewBook.InitConfig({
            poolManager: poolManager,
            oracle: oracle,
            admin: admin,
            curator: curator,
            guardian: guardian,
            mandate: defaultMandate,
            initialParams: defaultParams,
            maxStepTicks: 150
        });
        address hAddr = address(uint160(type(uint160).max & ~Hooks.ALL_HOOK_MASK) - 0xC0000 + HOOK_FLAGS);
        deployCodeTo("src/SkewBook.sol:SkewBook", abi.encode(cfg), hAddr);
        SkewBook rHook = SkewBook(hAddr);

        poolManager.initialize(
            PoolKey({
                currency0: Currency.wrap(t0),
                currency1: Currency.wrap(t1),
                fee: 0,
                tickSpacing: 60,
                hooks: IHooks(hAddr)
            }),
            ETH_2000_SQRT_PRICE
        );

        rTok.mint(lp, 100e18);
        vm.prank(admin);
        usdc.mint(lp, 100_000e6);

        // Mutating reentrancy blocked by ReentrancyGuardTransient.
        rTok.configure(rHook, false);
        vm.startPrank(lp);
        rTok.approve(hAddr, type(uint256).max);
        usdc.approve(hAddr, type(uint256).max);
        vm.expectRevert(ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector);
        rHook.deposit(10e18, 20_000e6, 0, lp);

        // Read-only reentrancy into getSnapshot() also blocked by nonReentrantView!
        rTok.configure(rHook, true);
        vm.expectRevert(ReentrancyGuardTransient.ReentrancyGuardReentrantCall.selector);
        rHook.deposit(10e18, 20_000e6, 0, lp);
        vm.stopPrank();
    }

    function test_poolCannotInitializeTwiceOrUseNativeZeroCurrency() public {
        vm.expectRevert(); // PoolAlreadyInitialized inside PoolManager initialize hook call
        poolManager.initialize(poolKey, ETH_2000_SQRT_PRICE);

        PoolKey memory nativeKey = PoolKey({
            currency0: Currency.wrap(address(0)),
            currency1: Currency.wrap(address(usdc)),
            fee: 0,
            tickSpacing: 60,
            hooks: IHooks(address(hook))
        });
        vm.expectRevert(); // InvalidPoolHook / PoolAlreadyInitialized
        poolManager.initialize(nativeKey, ETH_2000_SQRT_PRICE);
    }
}
