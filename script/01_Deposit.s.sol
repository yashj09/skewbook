// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {BaseScript} from "./base/BaseScript.sol";

import {Charter} from "../src/Charter.sol";

/// @notice Makes the first deposit into a deployed Charter. Set `hookContract` in BaseScript first.
/// @dev Replaces the template's PositionManager scripts: nobody but the hook can add liquidity to a
/// Charter pool, so liquidity goes in through `Charter.deposit`.
contract DepositScript is BaseScript {
    uint256 token0Amount = 100e18;
    uint256 token1Amount = 100e18;

    function run() external {
        Charter charter = Charter(address(hookContract));

        vm.startBroadcast();
        token0.approve(address(charter), token0Amount);
        token1.approve(address(charter), token1Amount);
        charter.deposit(token0Amount, token1Amount, 0, deployerAddress);
        vm.stopBroadcast();
    }
}
