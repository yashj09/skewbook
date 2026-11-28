// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolModifyLiquidityTest} from "@uniswap/v4-core/src/test/PoolModifyLiquidityTest.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {ModifyLiquidityParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";

import {Bindings} from "../../../src/Charter.sol";
import {ICharter} from "../../../src/interfaces/ICharter.sol";
import {Mandate, SwapVenue} from "../../../src/libraries/MandateLib.sol";
import {PayTerms} from "../../../src/libraries/ParLite.sol";

import {SandboxDesk} from "./SandboxDesk.sol";
import {SandboxOracle} from "./SandboxOracle.sol";

/// @notice DEMO ONLY. Gives any visitor a Charter vault of their own in two transactions, with every role:
/// they own the vault, guard it, move its oracle, operate its curator desk and hold its first shares.
/// @dev `create` deploys two worthless mintable tokens, a `SandboxOracle` the caller moves, a `SandboxDesk`
/// the caller operates and a hookless venue pool with liquidity. Charter is a hook, so its address has to
/// carry its flags: the caller reads `constructorArgs`, mines a CREATE2 salt off chain and sends the creation
/// code to `launch`, which deploys only the creation code this factory was built for, with exactly the
/// arguments it derives. `script/demo/DeployDemo.s.sol` does the same by hand for one deployment.
contract SandboxFactory {
    struct Sandbox {
        address owner;
        MockERC20 token0;
        MockERC20 token1;
        SandboxOracle oracle;
        SandboxDesk desk;
        /// Zero until `launch`.
        address charter;
        uint48 createdAt;
    }

    event SandboxCreated(
        uint256 indexed id,
        address indexed owner,
        MockERC20 token0,
        MockERC20 token1,
        SandboxOracle oracle,
        SandboxDesk desk
    );
    event SandboxLaunched(uint256 indexed id, address indexed owner, address charter);

    error NotSandboxOwner();
    error AlreadyLaunched();
    error NotCreated();
    error ForeignInitCode();
    error DeployFailed();

    /// @dev The deterministic deployment proxy, at this address on every chain that has it. The mined hook
    /// address depends on the deployer, so the browser mines against this one.
    address public constant CREATE2_DEPLOYER = 0x4e59b44847b379578588920cA78FbF26c0B4956C;
    /// @dev 1 token A = 1 token B, so the oracle tick is 0 and every tick in a demo reads as an offset.
    uint160 public constant SQRT_PRICE_1_1 = 2 ** 96;
    uint256 public constant OWNER_FLOAT = 10_000e18;
    uint256 public constant DESK_FLOAT = 1_000_000e18;
    uint256 public constant FIRST_DEPOSIT = 100e18;
    uint128 public constant VENUE_LIQUIDITY = 100e18;
    uint24 internal constant VENUE_FEE = 500;
    int24 internal constant VENUE_TICK_SPACING = 10;

    IPoolManager public immutable manager;
    PoolModifyLiquidityTest public immutable liquidityRouter;
    /// @notice keccak256 of Charter's creation code, linked to its libraries, without constructor arguments.
    bytes32 public immutable charterCreationCodeHash;

    Sandbox[] internal _sandboxes;
    mapping(address owner => uint256[] ids) internal _sandboxesOf;

    constructor(IPoolManager manager_, PoolModifyLiquidityTest liquidityRouter_, bytes32 charterCreationCodeHash_) {
        manager = manager_;
        liquidityRouter = liquidityRouter_;
        charterCreationCodeHash = charterCreationCodeHash_;
    }

    /// @notice Deploy the caller's tokens, oracle and desk, and seed the venue pool the curator may trade on.
    function create() external returns (uint256 id) {
        MockERC20 token0 = new MockERC20("Charter Sandbox A (worthless)", "cSBX-A", 18);
        MockERC20 token1 = new MockERC20("Charter Sandbox B (worthless)", "cSBX-B", 18);
        if (address(token0) > address(token1)) (token0, token1) = (token1, token0);
        SandboxOracle oracle = new SandboxOracle(SQRT_PRICE_1_1, msg.sender);
        SandboxDesk desk = new SandboxDesk(manager, msg.sender, address(this));

        id = _sandboxes.length;
        _sandboxes.push(
            Sandbox({
                owner: msg.sender,
                token0: token0,
                token1: token1,
                oracle: oracle,
                desk: desk,
                charter: address(0),
                createdAt: uint48(block.timestamp)
            })
        );
        _sandboxesOf[msg.sender].push(id);

        _fund(token0, address(desk));
        _fund(token1, address(desk));
        _seedVenue(token0, token1);
        emit SandboxCreated(id, msg.sender, token0, token1, oracle, desk);
    }

    /// @notice Deploy the sandbox's Charter at the address `salt` gives, wire the desk and make the first
    /// deposit for the owner.
    /// @param initCode Charter's linked creation code followed by `constructorArgs(id)`, and nothing else
    function launch(uint256 id, bytes32 salt, bytes calldata initCode) external returns (address charter) {
        if (id >= _sandboxes.length) revert NotCreated();
        Sandbox storage s = _sandboxes[id];
        if (msg.sender != s.owner) revert NotSandboxOwner();
        if (s.charter != address(0)) revert AlreadyLaunched();

        bytes memory args = constructorArgs(id);
        if (initCode.length < args.length) revert ForeignInitCode();
        uint256 codeLength = initCode.length - args.length;
        if (
            keccak256(initCode[codeLength:]) != keccak256(args)
                || keccak256(initCode[:codeLength]) != charterCreationCodeHash
        ) revert ForeignInitCode();

        // A salt whose address lacks Charter's hook flags fails here: its constructor initializes its pool.
        (bool ok, bytes memory deployed) = CREATE2_DEPLOYER.call(abi.encodePacked(salt, initCode));
        if (!ok || deployed.length != 20) revert DeployFailed();
        charter = address(bytes20(deployed));
        if (charter.code.length == 0) revert DeployFailed();

        s.charter = charter;
        s.desk.setCharter(ICharter(charter));
        s.token0.approve(charter, FIRST_DEPOSIT);
        s.token1.approve(charter, FIRST_DEPOSIT);
        ICharter(charter).deposit(FIRST_DEPOSIT, FIRST_DEPOSIT, 0, msg.sender);
        emit SandboxLaunched(id, msg.sender, charter);
    }

    /// @notice What `launch` requires the creation code to be followed by.
    function constructorArgs(uint256 id) public view returns (bytes memory) {
        return abi.encode(manager, bindingsOf(id), sandboxMandate(address(_get(id).desk)));
    }

    /// @notice The sandbox owner is the vault's owner and its guardian. The minimum timelock, so a mandate
    /// change can be watched through in a live session.
    function bindingsOf(uint256 id) public view returns (Bindings memory) {
        Sandbox storage s = _get(id);
        return Bindings({
            oracle: s.oracle,
            owner: s.owner,
            guardian: s.owner,
            timelock: 60,
            currency0: Currency.wrap(address(s.token0)),
            currency1: Currency.wrap(address(s.token1)),
            fee: 3000,
            tickSpacing: 60
        });
    }

    /// @notice The mandate every sandbox launches with. Price gates as in `DeployDemo`; time terms cut down so
    /// a visitor sees a cooldown, a spent budget, a stale feed and a settlement inside one three-minute epoch.
    function sandboxMandate(address desk) public pure returns (Mandate memory) {
        return Mandate({
            curator: desk,
            pay: PayTerms({
                perfFeeBps: 2000, aumCapBase: 1_000e18, aumCapStep: 500e18, vestEpochs: 2, settlementGrace: 5 minutes
            }),
            epochLength: 3 minutes,
            rebalanceBudget: 3,
            cooldown: 10,
            maxDeviation: 100,
            intraBlockDelta: 20,
            minWidth: 120,
            maxWidth: 12_000,
            maxLossBps: 50,
            maxSkewBps: 0,
            oracleMaxAge: 60,
            venue: SwapVenue({fee: VENUE_FEE, tickSpacing: VENUE_TICK_SPACING, hooks: IHooks(address(0))})
        });
    }

    /// @notice A mandate for the owner to propose: the sandbox mandate with both price gates thrown open. The
    /// guardian can `tighten` from it straight back to `sandboxMandate`.
    function looseMandate(address desk) external pure returns (Mandate memory m) {
        m = sandboxMandate(desk);
        m.maxLossBps = 5_000;
        m.maxDeviation = 5_000;
    }

    function sandboxesOf(address owner) external view returns (uint256[] memory) {
        return _sandboxesOf[owner];
    }

    function count() external view returns (uint256) {
        return _sandboxes.length;
    }

    function get(uint256 id) external view returns (Sandbox memory) {
        return _get(id);
    }

    function _get(uint256 id) internal view returns (Sandbox storage) {
        if (id >= _sandboxes.length) revert NotCreated();
        return _sandboxes[id];
    }

    /// @dev The desk's trading float, the caller's own float, and what this factory spends on the venue pool
    /// now and on the first deposit at `launch`.
    function _fund(MockERC20 token, address desk) private {
        token.mint(desk, DESK_FLOAT);
        token.mint(msg.sender, OWNER_FLOAT);
        token.mint(address(this), uint256(VENUE_LIQUIDITY) + FIRST_DEPOSIT);
        token.approve(address(liquidityRouter), VENUE_LIQUIDITY);
    }

    /// @dev Full range at 1:1 takes just under `VENUE_LIQUIDITY` of each token.
    function _seedVenue(MockERC20 token0, MockERC20 token1) private {
        PoolKey memory venue = PoolKey(
            Currency.wrap(address(token0)),
            Currency.wrap(address(token1)),
            VENUE_FEE,
            VENUE_TICK_SPACING,
            IHooks(address(0))
        );
        manager.initialize(venue, SQRT_PRICE_1_1);
        liquidityRouter.modifyLiquidity(
            venue,
            ModifyLiquidityParams({
                tickLower: TickMath.minUsableTick(VENUE_TICK_SPACING),
                tickUpper: TickMath.maxUsableTick(VENUE_TICK_SPACING),
                liquidityDelta: int256(uint256(VENUE_LIQUIDITY)),
                salt: 0
            }),
            ""
        );
    }
}
