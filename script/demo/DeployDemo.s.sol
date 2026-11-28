// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";
import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolModifyLiquidityTest} from "@uniswap/v4-core/src/test/PoolModifyLiquidityTest.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";

import {Bindings, Charter, CHARTER_HOOK_FLAGS} from "../../src/Charter.sol";
import {ICharter} from "../../src/interfaces/ICharter.sol";
import {Mandate, SwapVenue} from "../../src/libraries/MandateLib.sol";
import {PayTerms} from "../../src/libraries/ParLite.sol";
import {MockOracle} from "../../src/oracles/MockOracle.sol";

import {DemoDesk} from "./DemoDesk.sol";

/// @notice DEMO ONLY. Deploys a complete, labelled Charter demo on Unichain Sepolia (chain 1301): two worthless
/// mintable demo tokens, a MockOracle the deployer moves, Charter at a mined hook address with a mandate tuned
/// for a live session, a hookless venue pool of the same pair with liquidity, and the first deposit.
/// @dev Run it with `--broadcast` and the deployer's key in `PRIVATE_KEY` (see deployments/README.md). It
/// writes every address to `deployments/<name>.json`, where the name is `fork-rehearsal` when the RPC is an
/// anvil fork and `unichain-sepolia` otherwise (override with `DEMO_DEPLOYMENT`). script/demo/gallery.sh
/// reads that file. The owner, the guardian and the mock oracle are the deployer EOA; the curator is a
/// `DemoDesk` the deployer operates.
contract DeployDemoScript is Script {
    using PoolIdLibrary for PoolKey;

    uint256 internal constant UNICHAIN_SEPOLIA = 1301;
    IPoolManager internal constant POOL_MANAGER = IPoolManager(0x00B036B58a818B1BC34d502D3fE730Db729e62AC);
    address internal constant POSITION_MANAGER = 0xf969Aee60879C54bAAed9F3eD26147Db216Fd664;
    address internal constant PERMIT2 = 0x000000000022D473030F116dDEE9F6B43aC78BA3;
    address internal constant POOL_SWAP_TEST = 0x9140a78c1A137c7fF1c151EC8231272aF78a99A4;
    PoolModifyLiquidityTest internal constant POOL_MODIFY_LIQUIDITY_TEST =
        PoolModifyLiquidityTest(0x5fa728C0A5cfd51BEe4B060773f50554c0C8A7AB);

    /// @dev 1 demo-A = 1 demo-B, so the oracle tick is 0 and every tick in the gallery reads as an offset.
    uint160 internal constant SQRT_PRICE_1_1 = 2 ** 96;
    uint32 internal constant TIMELOCK = 60;
    uint256 internal constant FIRST_DEPOSIT = 100e18;
    uint128 internal constant VENUE_LIQUIDITY = 100e18;
    uint256 internal constant DEPLOYER_FLOAT = 10_000e18;
    uint256 internal constant DESK_FLOAT = 1_000_000e18;

    struct Deployed {
        address deployer;
        MockERC20 token0;
        MockERC20 token1;
        MockOracle oracle;
        DemoDesk desk;
        Charter charter;
        bytes32 salt;
        PoolKey venueKey;
        Mandate agreed;
        uint256 firstShares;
        uint256 deployBlock;
    }

    function run() external {
        require(block.chainid == UNICHAIN_SEPOLIA, "DeployDemo: Unichain Sepolia (1301) or a fork of it only");
        require(
            vm.envOr("CHARTER_ALLOW_MOCK_ORACLE", uint256(0)) == 1,
            "DeployDemo: set CHARTER_ALLOW_MOCK_ORACLE=1; this demo binds a MockOracle the deployer moves"
        );
        _requireCode(address(POOL_MANAGER), "PoolManager");
        _requireCode(POSITION_MANAGER, "PositionManager");
        _requireCode(PERMIT2, "Permit2");
        _requireCode(POOL_SWAP_TEST, "PoolSwapTest");
        _requireCode(address(POOL_MODIFY_LIQUIDITY_TEST), "PoolModifyLiquidityTest");
        _requireCode(CREATE2_FACTORY, "CREATE2 deployer");

        Deployed memory d;
        d.deployer = _deployer();
        d.deployBlock = block.number;

        vm.startBroadcast(d.deployer);
        (d.token0, d.token1) = _tokens();
        d.oracle = new MockOracle(SQRT_PRICE_1_1);
        d.desk = new DemoDesk(POOL_MANAGER, d.deployer);
        d.token0.mint(d.deployer, DEPLOYER_FLOAT);
        d.token1.mint(d.deployer, DEPLOYER_FLOAT);
        d.token0.mint(address(d.desk), DESK_FLOAT);
        d.token1.mint(address(d.desk), DESK_FLOAT);

        d.venueKey = PoolKey(_c(d.token0), _c(d.token1), 500, 10, IHooks(address(0)));
        POOL_MANAGER.initialize(d.venueKey, SQRT_PRICE_1_1);
        d.token0.approve(address(POOL_MODIFY_LIQUIDITY_TEST), type(uint256).max);
        d.token1.approve(address(POOL_MODIFY_LIQUIDITY_TEST), type(uint256).max);
        POOL_MODIFY_LIQUIDITY_TEST.modifyLiquidity(
            d.venueKey,
            ModifyLiquidityParams({
                tickLower: TickMath.minUsableTick(10),
                tickUpper: TickMath.maxUsableTick(10),
                liquidityDelta: int256(uint256(VENUE_LIQUIDITY)),
                salt: 0
            }),
            ""
        );

        d.agreed = _demoMandate(address(d.desk));
        Bindings memory bindings = Bindings({
            oracle: d.oracle,
            owner: d.deployer,
            guardian: d.deployer,
            timelock: TIMELOCK,
            currency0: _c(d.token0),
            currency1: _c(d.token1),
            fee: 3000,
            tickSpacing: 60
        });
        bytes memory initCode =
            abi.encodePacked(type(Charter).creationCode, abi.encode(POOL_MANAGER, bindings, d.agreed));
        address expected;
        (expected, d.salt) = _mine(keccak256(initCode));
        // Through the CREATE2 deployer by an explicit call, not `new Charter{salt: ...}`: what a salted `new`
        // deploys from in a script depends on forge's `always_use_create_2_factory`, and the mined address
        // depends on the deployer.
        (bool ok, bytes memory deployed) = CREATE2_FACTORY.call(abi.encodePacked(d.salt, initCode));
        require(ok && address(bytes20(deployed)) == expected, "DeployDemo: hook address mismatch");
        d.charter = Charter(expected);
        d.desk.setCharter(ICharter(address(d.charter)));

        d.token0.approve(address(d.charter), type(uint256).max);
        d.token1.approve(address(d.charter), type(uint256).max);
        (d.firstShares,,) = d.charter.deposit(FIRST_DEPOSIT, FIRST_DEPOSIT, 0, d.deployer);
        vm.stopBroadcast();

        _log(d);
        _write(d);
    }

    /// @dev Tuned so the whole gallery fits one epoch of a live session. Price gates as in the test fixture;
    /// time terms short. `settlementGrace` is 5 minutes, not its 1-second minimum, so a settlement sent over a
    /// public RPC a few seconds after the epoch ends is still on time and can pay (and escrow) a fee.
    function _demoMandate(address curator) internal pure returns (Mandate memory) {
        return Mandate({
            curator: curator,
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
    }

    function _tokens() internal returns (MockERC20 token0, MockERC20 token1) {
        token0 = new MockERC20("Charter Demo Token A (worthless)", "cDEMO-A", 18);
        token1 = new MockERC20("Charter Demo Token B (worthless)", "cDEMO-B", 18);
        if (address(token0) > address(token1)) (token0, token1) = (token1, token0);
    }

    /// @dev HookMiner.find rehashes the init code and reads the code of every candidate, which over a remote RPC
    /// is thousands of round trips. Hash once; read code only at a match.
    function _mine(bytes32 initCodeHash) internal view returns (address hook, bytes32 salt) {
        uint160 mask = uint160((1 << 14) - 1);
        for (uint256 i; i < 1_000_000; i++) {
            hook = vm.computeCreate2Address(bytes32(i), initCodeHash, CREATE2_FACTORY);
            if (uint160(hook) & mask == CHARTER_HOOK_FLAGS && hook.code.length == 0) return (hook, bytes32(i));
        }
        revert("DeployDemo: no salt found");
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
        require(a.code.length > 0, string.concat("DeployDemo: no code at the ", what));
    }

    function _c(MockERC20 token) internal pure returns (Currency) {
        return Currency.wrap(address(token));
    }

    function _log(Deployed memory d) internal view {
        console2.log("DEMO ONLY: Charter is bound to a MockOracle whose price the deployer sets:", address(d.oracle));
        console2.log("DEMO ONLY: both tokens are worthless mintable demo tokens:", address(d.token0), address(d.token1));
        console2.log("Charter (hook, vault, share token):", address(d.charter));
        console2.log("Owner and guardian: the deployer EOA", d.deployer);
        console2.log("Curator: DemoDesk, operated by the deployer EOA", address(d.desk));
        console2.log("First deposit, shares minted:", d.firstShares);
        console2.log("Epoch 0 ends at (unix):", uint256(d.charter.epoch().endsAt));
    }

    function _write(Deployed memory d) internal {
        string memory name = _deploymentName();
        bool fork = keccak256(bytes(name)) == keccak256("fork-rehearsal");
        address[2] memory libs = _linkedLibraries(address(d.charter).code);
        PoolKey memory charterKey = d.charter.poolKey();

        string memory o = "demo";
        vm.serializeString(
            o,
            "network",
            fork
                ? "LOCAL ANVIL FORK of Unichain Sepolia (rehearsal; nothing here exists on the real chain)"
                : "Unichain Sepolia"
        );
        vm.serializeUint(o, "chainId", block.chainid);
        vm.serializeString(o, "explorer", fork ? "" : "https://sepolia.uniscan.xyz");
        vm.serializeString(o, "oracleNote", "DEMO ONLY: MockOracle, price set by the deployer EOA");
        vm.serializeUint(o, "deployBlock", d.deployBlock);
        vm.serializeAddress(o, "deployer", d.deployer);
        vm.serializeAddress(o, "owner", d.deployer);
        vm.serializeAddress(o, "guardian", d.deployer);
        vm.serializeAddress(o, "curator", address(d.desk));
        vm.serializeAddress(o, "token0", address(d.token0));
        vm.serializeAddress(o, "token1", address(d.token1));
        vm.serializeAddress(o, "oracle", address(d.oracle));
        vm.serializeAddress(o, "charter", address(d.charter));
        vm.serializeBytes32(o, "charterSalt", d.salt);
        vm.serializeBytes32(o, "charterPoolId", PoolId.unwrap(charterKey.toId()));
        vm.serializeUint(o, "charterFee", charterKey.fee);
        vm.serializeInt(o, "charterTickSpacing", charterKey.tickSpacing);
        vm.serializeBytes32(o, "venuePoolId", PoolId.unwrap(d.venueKey.toId()));
        vm.serializeUint(o, "venueFee", d.venueKey.fee);
        vm.serializeInt(o, "venueTickSpacing", d.venueKey.tickSpacing);
        vm.serializeUint(o, "venueLiquidity", VENUE_LIQUIDITY);
        vm.serializeAddress(o, "mandateLib", libs[0]);
        vm.serializeAddress(o, "positionLib", libs[1]);
        vm.serializeAddress(o, "poolManager", address(POOL_MANAGER));
        vm.serializeAddress(o, "positionManager", POSITION_MANAGER);
        vm.serializeAddress(o, "permit2", PERMIT2);
        vm.serializeAddress(o, "poolSwapTest", POOL_SWAP_TEST);
        vm.serializeAddress(o, "poolModifyLiquidityTest", address(POOL_MODIFY_LIQUIDITY_TEST));
        vm.serializeAddress(o, "create2Deployer", CREATE2_FACTORY);
        vm.serializeUint(o, "timelock", TIMELOCK);
        vm.serializeUint(o, "epochLength", d.agreed.epochLength);
        vm.serializeUint(o, "cooldown", d.agreed.cooldown);
        vm.serializeUint(o, "rebalanceBudget", d.agreed.rebalanceBudget);
        vm.serializeUint(o, "maxDeviation", d.agreed.maxDeviation);
        vm.serializeUint(o, "intraBlockDelta", d.agreed.intraBlockDelta);
        vm.serializeUint(o, "maxLossBps", d.agreed.maxLossBps);
        vm.serializeUint(o, "settlementGrace", d.agreed.pay.settlementGrace);
        vm.serializeUint(o, "vestEpochs", d.agreed.pay.vestEpochs);
        vm.serializeUint(o, "firstDepositShares", d.firstShares);
        vm.serializeUint(o, "epoch0EndsAt", d.charter.epoch().endsAt);
        // Struct-heavy calls, encoded here so the gallery needs no tuple literals: the owner's looser proposal
        // and the guardian's tighten back to the agreed terms.
        Mandate memory loose = _demoMandate(address(d.desk));
        loose.maxLossBps = 5_000;
        loose.maxDeviation = 5_000;
        vm.serializeBytes(o, "calldataProposeLoose", abi.encodeCall(ICharter.proposeMandate, (loose)));
        string memory json = vm.serializeBytes(o, "calldataTightenBack", abi.encodeCall(ICharter.tighten, (d.agreed)));

        string memory path = string.concat(vm.projectRoot(), "/deployments/", name, ".json");
        vm.writeJson(json, path);
        console2.log("Wrote", path);
    }

    /// @dev The two library addresses Charter's code links, MandateLib first: every PUSH20 naming a contract
    /// whose code opens with `PUSH20 <itself>`. PositionLib links MandateLib; MandateLib links nothing.
    /// test/LibraryCode.t.sol pins their code.
    function _linkedLibraries(bytes memory code) internal view returns (address[2] memory libs) {
        uint256 n;
        for (uint256 i; i + 20 < code.length; i++) {
            uint8 op = uint8(code[i]);
            if (op == 0x73) {
                address a = _word20(code, i + 1);
                if (a != libs[0] && a != libs[1] && _isLibrary(a)) {
                    require(n < 2, "DeployDemo: Charter links more than two libraries");
                    libs[n++] = a;
                }
            }
            if (op >= 0x60 && op <= 0x7f) i += op - 0x5f;
        }
        require(n == 2, "DeployDemo: expected two linked libraries");
        if (_links(libs[0].code, libs[1])) (libs[0], libs[1]) = (libs[1], libs[0]);
    }

    function _isLibrary(address a) internal view returns (bool) {
        bytes memory code = a.code;
        return code.length > 21 && uint8(code[0]) == 0x73 && _word20(code, 1) == a;
    }

    function _links(bytes memory code, address lib) internal pure returns (bool) {
        for (uint256 i = 21; i + 20 < code.length; i++) {
            if (uint8(code[i]) == 0x73 && _word20(code, i + 1) == lib) return true;
        }
        return false;
    }

    function _word20(bytes memory b, uint256 at) internal pure returns (address a) {
        assembly {
            a := shr(96, mload(add(add(b, 32), at)))
        }
    }
}
