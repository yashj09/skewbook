// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script, console2} from "forge-std/Script.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolId} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";

import {DemoToken} from "../src/DemoToken.sol";
import {SkewBook} from "../src/SkewBook.sol";
import {SkewBookFactory} from "../src/SkewBookFactory.sol";
import {SkewBookFaucet} from "../src/SkewBookFaucet.sol";
import {SkewBookRouter} from "../src/SkewBookRouter.sol";
import {ISkewBook} from "../src/interfaces/ISkewBook.sol";
import {CurveParams} from "../src/libraries/ASMath.sol";
import {IPyth, PythOracle, PythStructs} from "../src/oracles/PythOracle.sol";

/// @title DeploySkewBookSepolia
/// @notice Deterministic multi-tier deployment of SkewBook + Factory + Router + Faucet + PythOracle on Unichain Sepolia (1301).
/// @dev Rehearse offline/fork: `forge script script/DeploySkewBookSepolia.s.sol --fork-url https://sepolia.unichain.org -vv`
///      Broadcast live:       `DEPLOY_OUT=deployments/unichain-sepolia.json forge script script/DeploySkewBookSepolia.s.sol --rpc-url https://sepolia.unichain.org --private-key ... --broadcast`
contract DeploySkewBookSepolia is Script {
    address internal constant POOL_MANAGER_SEPOLIA = 0x00B036B58a818B1BC34d502D3fE730Db729e62AC;
    address internal constant V4_QUOTER_SEPOLIA = 0x572B9cDBcd8c2b8F3Fe849B9d250F35284455d7f;
    address internal constant PYTH_SEPOLIA = 0x2880aB155794e7179c9eE2e38200202908C17B43;
    address internal constant FLASHBLOCK_SEPOLIA = 0x056466f1a50a6B5e4DCCF106074ee0083D721a42;
    bytes32 internal constant ETH_USD_FEED_ID = 0xff61491a931112ddf1bd8147cd1b641375f79f5825126d665480874634fd0ace;

    uint160 internal constant HOOK_FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG | Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG
            | Hooks.BEFORE_SWAP_FLAG | Hooks.AFTER_SWAP_FLAG | Hooks.BEFORE_SWAP_RETURNS_DELTA_FLAG
    );

    struct TierSpec {
        string key;
        string label;
        uint24 fee;
        CurveParams params;
    }

    function run() external {
        uint256 pk = vm.envOr(
            "PRIVATE_KEY", uint256(0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80)
        );
        address deployer = vm.addr(pk);
        string memory outPath = vm.envOr("DEPLOY_OUT", string("deployments/fork-rehearsal.json"));

        require(POOL_MANAGER_SEPOLIA.code.length > 0, "Run against Unichain Sepolia or fork");

        vm.startBroadcast(pk);

        DemoToken weth = new DemoToken("SkewBook Demo WETH", "mWETH", 18, deployer);
        DemoToken usdc = new DemoToken("SkewBook Demo USDC", "mUSDC", 6, deployer);
        bool wethIsZero = address(weth) < address(usdc);
        (address c0, address c1) = wethIsZero ? (address(weth), address(usdc)) : (address(usdc), address(weth));
        (uint8 dp0, uint8 dp1) = wethIsZero ? (uint8(18), uint8(6)) : (uint8(6), uint8(18));

        SkewBookFaucet faucet = new SkewBookFaucet(weth, usdc, 10e18, 20_000e6, 0);
        weth.setMinter(address(faucet), true);
        usdc.setMinter(address(faucet), true);

        PythOracle pythOracle = new PythOracle(IPyth(PYTH_SEPOLIA), ETH_USD_FEED_ID, dp0, dp1, !wethIsZero, 0);
        (uint160 initSqrtPriceX96,) = pythOracle.latestPrice();
        PythStructs.Price memory rawPyth = IPyth(PYTH_SEPOLIA).getPriceUnsafe(ETH_USD_FEED_ID);
        uint256 ethPriceUsd = uint256(uint64(rawPyth.price)) / (10 ** uint256(int256(-rawPyth.expo)));

        SkewBookRouter router = new SkewBookRouter(IPoolManager(POOL_MANAGER_SEPOLIA));
        SkewBookFactory factory =
            new SkewBookFactory(IPoolManager(POOL_MANAGER_SEPOLIA), keccak256(type(SkewBook).creationCode));

        ISkewBook.CuratorMandate memory mandate = ISkewBook.CuratorMandate({
            gammaMinBps: 500,
            gammaMaxBps: 20_000,
            baseSpreadMinBps: 3,
            baseSpreadMaxBps: 80,
            kappaMinBps: 1,
            kappaMaxBps: 50,
            targetSkewMinBps: -1_000,
            targetSkewMaxBps: 1_000,
            maxShiftCapBps: 350,
            maxSwapFractionCapBps: 2_500,
            oracleMaxAge: 180
        });

        TierSpec[3] memory specs = _tierSpecs();
        uint256 wethSeed = 10e18;
        uint256 usdcSeed = 10 * ethPriceUsd * 1e6;
        weth.mint(deployer, wethSeed * 3 + 10e18);
        usdc.mint(deployer, usdcSeed * 3 + 20_000e6);

        string memory tiersJson = "[";
        for (uint256 i = 0; i < 3; ++i) {
            SkewBook.InitConfig memory cfg = SkewBook.InitConfig({
                poolManager: IPoolManager(POOL_MANAGER_SEPOLIA),
                oracle: pythOracle,
                admin: deployer,
                curator: deployer,
                guardian: deployer,
                mandate: mandate,
                initialParams: specs[i].params,
                maxStepTicks: 150
            });

            (bytes32 salt, address expectedHook) = _mineSalt(factory, cfg);
            PoolKey memory key = PoolKey({
                currency0: Currency.wrap(c0),
                currency1: Currency.wrap(c1),
                fee: specs[i].fee,
                tickSpacing: 60,
                hooks: IHooks(expectedHook)
            });

            (address hookAddr, PoolId poolId) = factory.deployPool(
                salt, cfg, key, initSqrtPriceX96, type(SkewBook).creationCode, specs[i].label
            );

            weth.approve(hookAddr, type(uint256).max);
            usdc.approve(hookAddr, type(uint256).max);
            (uint256 dep0, uint256 dep1) = wethIsZero ? (wethSeed, usdcSeed) : (usdcSeed, wethSeed);
            SkewBook(hookAddr).deposit(dep0, dep1, 1, deployer);

            console2.log(specs[i].key, hookAddr);
            console2.logBytes32(PoolId.unwrap(poolId));

            tiersJson = string.concat(
                tiersJson,
                _formatTierJson(specs[i], hookAddr, PoolId.unwrap(poolId), c0, c1, i == 2)
            );
        }
        tiersJson = string.concat(tiersJson, "]");

        vm.stopBroadcast();

        _writeCombinedJson(
            deployer,
            address(pythOracle),
            address(faucet),
            address(router),
            address(factory),
            address(weth),
            address(usdc),
            wethIsZero,
            c0,
            c1,
            tiersJson,
            outPath
        );
    }

    function _writeCombinedJson(
        address deployer,
        address pythOracle,
        address faucet,
        address router,
        address factory,
        address weth,
        address usdc,
        bool wethIsZero,
        address c0,
        address c1,
        string memory tiersJson,
        string memory outPath
    ) private {
        string memory p1 = string.concat(
            "{\n",
            '  "chainId": ',
            vm.toString(block.chainid),
            ",\n",
            '  "deployer": "',
            vm.toString(deployer),
            '",\n',
            '  "poolManager": "',
            vm.toString(POOL_MANAGER_SEPOLIA),
            '",\n',
            '  "v4Quoter": "',
            vm.toString(V4_QUOTER_SEPOLIA),
            '",\n',
            '  "pyth": "',
            vm.toString(PYTH_SEPOLIA),
            '",\n',
            '  "flashblockNumber": "',
            vm.toString(FLASHBLOCK_SEPOLIA),
            '",\n',
            '  "pythFeedId": "',
            vm.toString(ETH_USD_FEED_ID),
            '",\n'
        );
        string memory p2 = string.concat(
            '  "pythOracle": "',
            vm.toString(pythOracle),
            '",\n',
            '  "faucet": "',
            vm.toString(faucet),
            '",\n',
            '  "router": "',
            vm.toString(router),
            '",\n',
            '  "factory": "',
            vm.toString(factory),
            '",\n',
            '  "demoWeth": "',
            vm.toString(weth),
            '",\n',
            '  "demoUsdc": "',
            vm.toString(usdc),
            '",\n',
            '  "wethIsCurrency0": ',
            wethIsZero ? "true" : "false",
            ",\n",
            '  "currency0": "',
            vm.toString(c0),
            '",\n',
            '  "currency1": "',
            vm.toString(c1),
            '",\n',
            '  "tiers": ',
            tiersJson,
            "\n}\n"
        );
        vm.writeFile(outPath, string.concat(p1, p2));
        console2.log("Wrote deployment manifest:", outPath);
    }

    function _tierSpecs() private pure returns (TierSpec[3] memory s) {
        s[0] = TierSpec({
            key: "safe",
            label: "SkewBook Safe (gamma=0.60, base=12 bps)",
            fee: 100,
            params: CurveParams({
                gammaBps: 6_000,
                baseSpreadBps: 12,
                kappaBps: 6,
                targetSkewBps: 0,
                maxShiftBps: 150,
                maxSwapFractionBps: 2_000
            })
        });
        s[1] = TierSpec({
            key: "balanced",
            label: "SkewBook Balanced (gamma=1.00, base=9 bps)",
            fee: 0,
            params: CurveParams({
                gammaBps: 10_000,
                baseSpreadBps: 9,
                kappaBps: 5,
                targetSkewBps: 0,
                maxShiftBps: 200,
                maxSwapFractionBps: 2_000
            })
        });
        s[2] = TierSpec({
            key: "aggressive",
            label: "SkewBook Aggressive (gamma=1.40, base=7 bps)",
            fee: 500,
            params: CurveParams({
                gammaBps: 14_000,
                baseSpreadBps: 7,
                kappaBps: 4,
                targetSkewBps: 0,
                maxShiftBps: 280,
                maxSwapFractionBps: 2_000
            })
        });
    }

    function _formatTierJson(
        TierSpec memory spec,
        address hookAddr,
        bytes32 poolId,
        address c0,
        address c1,
        bool isLast
    ) private pure returns (string memory) {
        return string.concat(
            '{\n      "key": "',
            spec.key,
            '",\n      "label": "',
            spec.label,
            '",\n      "hook": "',
            vm.toString(hookAddr),
            '",\n      "poolId": "',
            vm.toString(poolId),
            '",\n      "poolKey": {\n        "currency0": "',
            vm.toString(c0),
            '",\n        "currency1": "',
            vm.toString(c1),
            '",\n        "fee": ',
            vm.toString(spec.fee),
            ',\n        "tickSpacing": 60,\n        "hooks": "',
            vm.toString(hookAddr),
            '"\n      }\n    }',
            isLast ? "" : ", "
        );
    }

    function _mineSalt(SkewBookFactory factory, SkewBook.InitConfig memory cfg)
        private
        view
        returns (bytes32 salt, address hookAddr)
    {
        bytes32 initCodeHash = keccak256(abi.encodePacked(type(SkewBook).creationCode, abi.encode(cfg)));
        for (uint256 i = 0; i < 250_000; ++i) {
            salt = bytes32(i);
            hookAddr = address(
                uint160(uint256(keccak256(abi.encodePacked(bytes1(0xff), address(factory), salt, initCodeHash))))
            );
            if ((uint160(hookAddr) & Hooks.ALL_HOOK_MASK) == HOOK_FLAGS && hookAddr.code.length == 0) {
                return (salt, hookAddr);
            }
        }
        revert("Hook salt not found");
    }
}
