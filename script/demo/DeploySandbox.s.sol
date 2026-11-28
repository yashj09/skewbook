// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script} from "forge-std/Script.sol";
import {VmSafe} from "forge-std/Vm.sol";
import {console2} from "forge-std/console2.sol";

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {PoolModifyLiquidityTest} from "@uniswap/v4-core/src/test/PoolModifyLiquidityTest.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";

import {Bindings, Charter, CHARTER_HOOK_FLAGS} from "../../src/Charter.sol";
import {IPriceOracle} from "../../src/interfaces/IPriceOracle.sol";
import {Mandate, SwapVenue} from "../../src/libraries/MandateLib.sol";
import {PayTerms} from "../../src/libraries/ParLite.sol";

import {OpenProbe} from "./sandbox/OpenProbe.sol";
import {SandboxFactory} from "./sandbox/SandboxFactory.sol";

/// @notice DEMO ONLY. Deploys the `SandboxFactory` and the `OpenProbe` on Unichain Sepolia (chain 1301), then
/// creates and launches one example sandbox owned by the deployer.
/// @dev The factory deploys only Charter creation code with one hash, so that hash has to be of the code a
/// browser can rebuild: Charter linked to the MandateLib and PositionLib that are already live. Run with both
/// `--libraries` flags (see deployments/README.md). Without them forge picks the library addresses itself, and
/// the script stops at `_requireLinkedTo` unless they are the live ones. The script also requires that the linked code, with the live
/// vault's constructor arguments and salt, gives the live vault's address. It writes
/// `deployments/<name>-sandbox.json`, where the name is `fork-rehearsal` when the RPC is an anvil fork and
/// `unichain-sepolia` otherwise (override with `DEMO_DEPLOYMENT`), and leaves `deployments/<name>.json` alone.
/// A run without `--broadcast` writes nothing: its addresses would be simulated ones.
contract DeploySandboxScript is Script {
    uint256 internal constant UNICHAIN_SEPOLIA = 1301;
    IPoolManager internal constant POOL_MANAGER = IPoolManager(0x00B036B58a818B1BC34d502D3fE730Db729e62AC);
    PoolModifyLiquidityTest internal constant POOL_MODIFY_LIQUIDITY_TEST =
        PoolModifyLiquidityTest(0x5fa728C0A5cfd51BEe4B060773f50554c0C8A7AB);
    /// @dev The live deployment this script links against and checks itself against.
    string internal constant LIVE_DEPLOYMENT = "/deployments/unichain-sepolia.json";

    struct Deployed {
        address deployer;
        uint256 deployBlock;
        address mandateLib;
        address positionLib;
        bytes32 creationCodeHash;
        SandboxFactory factory;
        OpenProbe probe;
        uint256 exampleId;
        bytes32 exampleSalt;
        address exampleCharter;
        uint256 exampleShares;
    }

    function run() external {
        require(block.chainid == UNICHAIN_SEPOLIA, "DeploySandbox: Unichain Sepolia (1301) or a fork of it only");
        _requireCode(address(POOL_MANAGER), "PoolManager");
        _requireCode(address(POOL_MODIFY_LIQUIDITY_TEST), "PoolModifyLiquidityTest");
        _requireCode(CREATE2_FACTORY, "CREATE2 deployer");

        string memory live = vm.readFile(string.concat(vm.projectRoot(), LIVE_DEPLOYMENT));
        bytes memory creationCode = type(Charter).creationCode;

        Deployed memory d;
        d.deployer = _deployer();
        d.deployBlock = block.number;
        d.mandateLib = vm.parseJsonAddress(live, ".mandateLib");
        d.positionLib = vm.parseJsonAddress(live, ".positionLib");
        d.creationCodeHash = keccak256(creationCode);
        _requireLinkedTo(creationCode, d.mandateLib, "MandateLib");
        _requireLinkedTo(creationCode, d.positionLib, "PositionLib");
        _requireReproducesLive(creationCode, live);

        vm.startBroadcast(d.deployer);
        d.factory = new SandboxFactory(POOL_MANAGER, POOL_MODIFY_LIQUIDITY_TEST, d.creationCodeHash);
        d.probe = new OpenProbe(POOL_MANAGER);
        d.exampleId = d.factory.create();
        bytes memory initCode = abi.encodePacked(creationCode, d.factory.constructorArgs(d.exampleId));
        address expected;
        (expected, d.exampleSalt) = _mine(keccak256(initCode));
        d.exampleCharter = d.factory.launch(d.exampleId, d.exampleSalt, initCode);
        vm.stopBroadcast();

        require(d.exampleCharter == expected, "DeploySandbox: hook address mismatch");
        d.exampleShares = Charter(d.exampleCharter).balanceOf(d.deployer, 0);
        require(d.exampleShares > 0, "DeploySandbox: the example sandbox minted no shares");

        _log(d);
        if (vm.isContext(VmSafe.ForgeContext.ScriptBroadcast)) _write(d);
        else console2.log("Dry run (no --broadcast): nothing sent, no deployment file written");
    }

    /// @dev The linked creation code is the genuine one if, with the live vault's constructor arguments and
    /// its recorded salt, it gives the live vault's address. The arguments are DeployDemo's: its bindings and
    /// its `_demoMandate`, with the addresses the live deployment recorded.
    function _requireReproducesLive(bytes memory creationCode, string memory live) internal view {
        Bindings memory bindings = Bindings({
            oracle: IPriceOracle(vm.parseJsonAddress(live, ".oracle")),
            owner: vm.parseJsonAddress(live, ".owner"),
            guardian: vm.parseJsonAddress(live, ".guardian"),
            timelock: uint32(vm.parseJsonUint(live, ".timelock")),
            currency0: Currency.wrap(vm.parseJsonAddress(live, ".token0")),
            currency1: Currency.wrap(vm.parseJsonAddress(live, ".token1")),
            fee: uint24(vm.parseJsonUint(live, ".charterFee")),
            tickSpacing: int24(vm.parseJsonInt(live, ".charterTickSpacing"))
        });
        Mandate memory agreed = Mandate({
            curator: vm.parseJsonAddress(live, ".curator"),
            pay: PayTerms({
                perfFeeBps: 2000, aumCapBase: 1_000e18, aumCapStep: 500e18, vestEpochs: 2, settlementGrace: 5 minutes
            }),
            epochLength: 6 minutes,
            rebalanceBudget: 2,
            cooldown: 15,
            maxDeviation: 100,
            intraBlockDelta: 20,
            minWidth: 120,
            maxWidth: 12_000,
            maxLossBps: 50,
            maxSkewBps: 0,
            oracleMaxAge: 1 hours,
            venue: SwapVenue({fee: 500, tickSpacing: 10, hooks: IHooks(address(0))})
        });
        address charter = vm.parseJsonAddress(live, ".charter");
        _requireCode(charter, "live Charter");
        bytes32 initCodeHash = keccak256(abi.encodePacked(creationCode, abi.encode(POOL_MANAGER, bindings, agreed)));
        address reproduced =
            vm.computeCreate2Address(vm.parseJsonBytes32(live, ".charterSalt"), initCodeHash, CREATE2_FACTORY);
        console2.log("Live Charter:", charter);
        console2.log("Reproduced from the linked creation code:", reproduced);
        require(
            reproduced == charter, "DeploySandbox: the linked creation code does not reproduce the live Charter address"
        );
    }

    /// @dev A linked library shows in the code as `PUSH20 <address>`.
    function _requireLinkedTo(bytes memory code, address lib, string memory what) internal view {
        _requireCode(lib, what);
        bool found;
        for (uint256 i; i + 21 <= code.length && !found; i++) {
            address a;
            assembly {
                a := shr(96, mload(add(add(code, 33), i)))
            }
            found = uint8(code[i]) == 0x73 && a == lib;
        }
        require(
            found,
            string.concat(
                "DeploySandbox: Charter's creation code is not linked to the live ", what, "; pass --libraries"
            )
        );
    }

    /// @dev As in DeployDemo: hash the init code once, and read code only at a match.
    function _mine(bytes32 initCodeHash) internal view returns (address hook, bytes32 salt) {
        uint160 mask = uint160((1 << 14) - 1);
        for (uint256 i; i < 1_000_000; i++) {
            hook = vm.computeCreate2Address(bytes32(i), initCodeHash, CREATE2_FACTORY);
            if (uint160(hook) & mask == CHARTER_HOOK_FLAGS && hook.code.length == 0) return (hook, bytes32(i));
        }
        revert("DeploySandbox: no salt found");
    }

    function _deployer() internal view returns (address) {
        address[] memory wallets = vm.getWallets();
        return wallets.length > 0 ? wallets[0] : msg.sender;
    }

    function _deploymentName() internal returns (string memory) {
        string memory name = vm.envOr("DEMO_DEPLOYMENT", string(""));
        if (bytes(name).length > 0) return name;
        try vm.rpc("anvil_nodeInfo", "[]") {
            return "fork-rehearsal";
        } catch {
            return "unichain-sepolia";
        }
    }

    function _requireCode(address a, string memory what) internal view {
        require(a.code.length > 0, string.concat("DeploySandbox: no code at the ", what));
    }

    function _log(Deployed memory d) internal pure {
        console2.log("DEMO ONLY: every sandbox binds an oracle its owner moves, and worthless mintable tokens");
        console2.log("SandboxFactory:", address(d.factory));
        console2.log("OpenProbe:", address(d.probe));
        console2.log("Charter creation code hash, linked to the live libraries:");
        console2.logBytes32(d.creationCodeHash);
        console2.log("Example sandbox id and Charter:", d.exampleId, d.exampleCharter);
        console2.log("Example sandbox owner (the deployer) and its shares:", d.deployer, d.exampleShares);
    }

    function _write(Deployed memory d) internal {
        string memory name = _deploymentName();
        bool fork = keccak256(bytes(name)) == keccak256("fork-rehearsal");
        SandboxFactory.Sandbox memory s = d.factory.get(d.exampleId);

        string memory o = "sandbox";
        vm.serializeString(
            o,
            "network",
            fork
                ? "LOCAL ANVIL FORK of Unichain Sepolia (rehearsal; nothing here exists on the real chain)"
                : "Unichain Sepolia"
        );
        vm.serializeUint(o, "chainId", block.chainid);
        vm.serializeString(o, "explorer", fork ? "" : "https://sepolia.uniscan.xyz");
        vm.serializeUint(o, "deployBlock", d.deployBlock);
        vm.serializeAddress(o, "deployer", d.deployer);
        vm.serializeAddress(o, "sandboxFactory", address(d.factory));
        vm.serializeAddress(o, "openProbe", address(d.probe));
        vm.serializeBytes32(o, "charterCreationCodeHash", d.creationCodeHash);
        vm.serializeAddress(o, "mandateLib", d.mandateLib);
        vm.serializeAddress(o, "positionLib", d.positionLib);
        vm.serializeAddress(o, "poolManager", address(POOL_MANAGER));
        vm.serializeAddress(o, "poolModifyLiquidityTest", address(POOL_MODIFY_LIQUIDITY_TEST));
        vm.serializeAddress(o, "create2Deployer", CREATE2_FACTORY);
        vm.serializeUint(o, "exampleSandboxId", d.exampleId);
        vm.serializeAddress(o, "exampleOwner", s.owner);
        vm.serializeAddress(o, "exampleCharter", d.exampleCharter);
        vm.serializeBytes32(o, "exampleCharterSalt", d.exampleSalt);
        vm.serializeAddress(o, "exampleToken0", address(s.token0));
        vm.serializeAddress(o, "exampleToken1", address(s.token1));
        vm.serializeAddress(o, "exampleOracle", address(s.oracle));
        vm.serializeAddress(o, "exampleDesk", address(s.desk));
        string memory json = vm.serializeUint(o, "exampleFirstDepositShares", d.exampleShares);

        string memory path = string.concat(vm.projectRoot(), "/deployments/", name, "-sandbox.json");
        vm.writeJson(json, path);
        console2.log("Wrote", path);
    }
}
