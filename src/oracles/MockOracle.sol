// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

import {IPriceOracle} from "../interfaces/IPriceOracle.sol";

/// @notice Controllable feed for the attack gallery, the replay and a labelled demo. Not a production
/// oracle: whoever deployed it sets the price every Charter bound to it values the vault at.
/// @dev Reports `block.timestamp` as its update time until `freeze()` pins it, so tests only see a stale
/// feed when they ask for one. Only the deployer can move it.
contract MockOracle is IPriceOracle {
    error NotOwner();

    address public immutable owner;
    uint160 public sqrtPriceX96;
    uint48 public frozenAt;

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    constructor(uint160 initialSqrtPriceX96) {
        owner = msg.sender;
        sqrtPriceX96 = initialSqrtPriceX96;
    }

    function latestPrice() external view returns (uint160, uint48) {
        return (sqrtPriceX96, frozenAt == 0 ? uint48(block.timestamp) : frozenAt);
    }

    function setSqrtPriceX96(uint160 newSqrtPriceX96) external onlyOwner {
        sqrtPriceX96 = newSqrtPriceX96;
    }

    function setTick(int24 tick) external onlyOwner {
        sqrtPriceX96 = TickMath.getSqrtPriceAtTick(tick);
    }

    /// @notice Stop reporting fresh timestamps: the feed ages from now on.
    function freeze() external onlyOwner {
        frozenAt = uint48(block.timestamp);
    }

    function unfreeze() external onlyOwner {
        frozenAt = 0;
    }
}
