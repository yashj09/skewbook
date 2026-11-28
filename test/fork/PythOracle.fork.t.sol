// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";

import {Bindings, Charter, CHARTER_HOOK_FLAGS} from "../../src/Charter.sol";
import {Mandate, SwapVenue} from "../../src/libraries/MandateLib.sol";
import {OraclePrice, OraclePriceLib} from "../../src/libraries/OraclePrice.sol";
import {PayTerms} from "../../src/libraries/ParLite.sol";
import {Valuation} from "../../src/libraries/Valuation.sol";
import {IPyth, PythOracle, PythStructs} from "../../src/oracles/PythOracle.sol";

/// @notice Exercises `PythOracle` against the live Pyth contract and v4 PoolManager on Unichain Sepolia.
/// @dev Run with `forge test --match-path 'test/fork/*' --fork-url https://sepolia.unichain.org`.
/// Skips automatically in offline runs where Pyth has no code at the Unichain Sepolia address.
contract PythOracleForkTest is Test {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    address internal constant PYTH_UNICHAIN_SEPOLIA = 0x2880aB155794e7179c9eE2e38200202908C17B43;
    address internal constant POOL_MANAGER_UNICHAIN_SEPOLIA = 0x00B036B58a818B1BC34d502D3fE730Db729e62AC;
    bytes32 internal constant ETH_USD_FEED_ID = 0xff61491a931112ddf1bd8147cd1b641375f79f5825126d665480874634fd0ace;

    function setUp() public {
        if (PYTH_UNICHAIN_SEPOLIA.code.length == 0 || POOL_MANAGER_UNICHAIN_SEPOLIA.code.length == 0) {
            vm.skip(true);
        }
    }

    function test_fork_pythAdapterQuotesLiveFeedAndGatesStaleness() public {
        IPyth pyth = IPyth(PYTH_UNICHAIN_SEPOLIA);
        PythStructs.Price memory raw = pyth.getPriceUnsafe(ETH_USD_FEED_ID);
        assertGt(raw.price, 0, "live Pyth ETH/USD price is positive");
        assertLt(raw.expo, 0, "ETH/USD uses negative decimal exponent");

        // At current testnet block time without a fresh VAA push, maxAge-gated reads revert stale.
        PythOracle charterGated = new PythOracle(pyth, ETH_USD_FEED_ID, 18, 6, false, 0);
        if (block.timestamp > raw.publishTime + 1 hours) {
            PythOracle pythGated = new PythOracle(pyth, ETH_USD_FEED_ID, 18, 6, false, 1 hours);
            vm.expectRevert();
            pythGated.latestPrice();

            vm.expectRevert(
                abi.encodeWithSelector(OraclePriceLib.StaleOracle.selector, uint48(raw.publishTime), uint32(1 hours))
            );
            this.readOracle(charterGated, 1 hours);
        }

        // Move the fork clock inside the publish window and verify exact ETH/USDC quoting.
        vm.warp(raw.publishTime + 60);
        PythOracle oracle = new PythOracle(pyth, ETH_USD_FEED_ID, 18, 6, false, 1 hours);
        OraclePrice price = OraclePriceLib.read(oracle, 1 hours);

        uint256 quoteUsdc = Valuation.quote(1e18, 0, price);
        int256 usdcExp = int256(raw.expo) + 6;
        uint256 expectedUsdc = usdcExp >= 0
            ? uint256(uint64(raw.price)) * (10 ** uint256(usdcExp))
            : uint256(uint64(raw.price)) / (10 ** uint256(-usdcExp));
        assertApproxEqAbs(quoteUsdc, expectedUsdc, 2, "sqrtPriceX96 reproduces Pyth ETH/USD to micro-USDC");
        assertGt(quoteUsdc, 100e6, "ETH > $100");
        assertLt(quoteUsdc, 100_000e6, "ETH < $100,000");
    }

    function test_fork_charterOpensPoolOnSepoliaAtPythPrice() public {
        IPyth pyth = IPyth(PYTH_UNICHAIN_SEPOLIA);
        PythStructs.Price memory raw = pyth.getPriceUnsafe(ETH_USD_FEED_ID);
        vm.warp(raw.publishTime + 60);

        MockERC20 t0 = new MockERC20("Wrapped Ether", "WETH", 18);
        MockERC20 t1 = new MockERC20("USD Coin", "USDC", 6);
        bool inverted = address(t0) > address(t1);
        if (inverted) (t0, t1) = (t1, t0);

        PythOracle oracle =
            new PythOracle(pyth, ETH_USD_FEED_ID, inverted ? 6 : 18, inverted ? 18 : 6, inverted, 1 hours);
        (uint160 expectedSqrtPrice,) = oracle.latestPrice();

        Bindings memory b = Bindings({
            oracle: oracle,
            owner: address(this),
            guardian: address(this),
            timelock: 60,
            currency0: Currency.wrap(address(t0)),
            currency1: Currency.wrap(address(t1)),
            fee: 3000,
            tickSpacing: 60
        });
        Mandate memory m = _mandate();

        IPoolManager pm = IPoolManager(POOL_MANAGER_UNICHAIN_SEPOLIA);
        bytes32 salt = _mineSalt(keccak256(abi.encodePacked(type(Charter).creationCode, abi.encode(pm, b, m))));
        Charter charter = new Charter{salt: salt}(pm, b, m);
        (uint160 poolSqrtPrice,,,) = pm.getSlot0(charter.poolKey().toId());
        assertEq(poolSqrtPrice, expectedSqrtPrice, "Charter opened its Sepolia pool at Pyth's exact price");
    }

    function readOracle(PythOracle oracle, uint32 maxAge) external view returns (OraclePrice) {
        return OraclePriceLib.read(oracle, maxAge);
    }

    function _mandate() private view returns (Mandate memory) {
        return Mandate({
            curator: address(this),
            pay: PayTerms({
                perfFeeBps: 2000, aumCapBase: 1_000_000e18, aumCapStep: 500_000e18, vestEpochs: 2, settlementGrace: 1 hours
            }),
            epochLength: 1 days,
            rebalanceBudget: 4,
            cooldown: 1 hours,
            maxDeviation: 100,
            intraBlockDelta: 20,
            minWidth: 120,
            maxWidth: 12_000,
            maxLossBps: 50,
            maxSkewBps: 0,
            oracleMaxAge: 1 hours,
            venue: SwapVenue({fee: 0, tickSpacing: 0, hooks: IHooks(address(0))})
        });
    }

    function _mineSalt(bytes32 initCodeHash) private view returns (bytes32) {
        uint160 mask = uint160((1 << 14) - 1);
        for (uint256 i; i < 1_000_000; i++) {
            address candidate = vm.computeCreate2Address(bytes32(i), initCodeHash, address(this));
            if (uint160(candidate) & mask == CHARTER_HOOK_FLAGS && candidate.code.length == 0) {
                return bytes32(i);
            }
        }
        revert("PythOracleForkTest: no salt");
    }
}
