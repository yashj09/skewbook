// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {HookMiner} from "@uniswap/v4-periphery/src/utils/HookMiner.sol";
import {console2} from "forge-std/console2.sol";

import {BaseScript} from "./base/BaseScript.sol";

import {Bindings, Charter, CHARTER_HOOK_FLAGS} from "../src/Charter.sol";
import {IPriceOracle} from "../src/interfaces/IPriceOracle.sol";
import {Mandate, SwapVenue} from "../src/libraries/MandateLib.sol";
import {PayTerms} from "../src/libraries/ParLite.sol";
import {MockOracle} from "../src/oracles/MockOracle.sol";

/// @notice Mines the hook address and deploys Charter for the pair configured in BaseScript. The
/// constructor opens Charter's pool at the oracle price, so there is no separate initialize step.
/// @dev Roles and the oracle come from the environment and default to the deployer. The oracle defaults to
/// a fresh MockOracle only on a local anvil (chain 31337). On any other chain the script refuses to deploy
/// without `CHARTER_ORACLE`, unless `CHARTER_ALLOW_MOCK_ORACLE=1` asks for a mock on purpose (a labelled
/// demo): a MockOracle's price is whatever its deployer sets. The constructor arguments are part of the
/// mined address: change one, re-mine.
contract DeployHookScript is BaseScript {
    uint256 internal constant ANVIL_CHAIN_ID = 31337;

    function run() public {
        address oracle = vm.envOr("CHARTER_ORACLE", address(0));
        if (oracle == address(0)) {
            bool allowMock = block.chainid == ANVIL_CHAIN_ID || vm.envOr("CHARTER_ALLOW_MOCK_ORACLE", uint256(0)) == 1;
            require(allowMock, "DeployHookScript: set CHARTER_ORACLE (or CHARTER_ALLOW_MOCK_ORACLE=1 for a demo)");
            vm.broadcast();
            oracle = address(new MockOracle(2 ** 96));
            console2.log("DEMO ONLY: Charter is bound to a MockOracle whose price its deployer sets:", oracle);
        }

        uint256 timelock = vm.envOr("CHARTER_TIMELOCK", uint256(24 hours));
        require(timelock <= type(uint32).max, "DeployHookScript: CHARTER_TIMELOCK does not fit uint32");

        Bindings memory bindings = Bindings({
            oracle: IPriceOracle(oracle),
            owner: vm.envOr("CHARTER_OWNER", deployerAddress),
            guardian: vm.envOr("CHARTER_GUARDIAN", deployerAddress),
            timelock: uint32(timelock),
            currency0: currency0,
            currency1: currency1,
            fee: 3000,
            tickSpacing: 60
        });

        Mandate memory mandate = Mandate({
            curator: vm.envOr("CHARTER_CURATOR", deployerAddress),
            pay: PayTerms({
                perfFeeBps: 2000, aumCapBase: 1_000e18, aumCapStep: 500e18, vestEpochs: 7, settlementGrace: 1 hours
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
            venue: SwapVenue({fee: 500, tickSpacing: 10, hooks: IHooks(address(0))})
        });

        bytes memory constructorArgs = abi.encode(poolManager, bindings, mandate);
        (address hookAddress, bytes32 salt) =
            HookMiner.find(CREATE2_FACTORY, CHARTER_HOOK_FLAGS, type(Charter).creationCode, constructorArgs);

        vm.broadcast();
        Charter charter = new Charter{salt: salt}(poolManager, bindings, mandate);

        require(address(charter) == hookAddress, "DeployHookScript: Hook Address Mismatch");
    }
}
