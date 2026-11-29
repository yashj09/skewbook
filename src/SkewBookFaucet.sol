// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {DemoToken} from "./DemoToken.sol";

/// @title SkewBookFaucet
/// @notice Single-transaction faucet minting demo collateral pairs for testnet LP deposits and swaps.
contract SkewBookFaucet {
    error Unauthorized();
    error CooldownActive(uint48 nextClaimAt);

    DemoToken public immutable token0;
    DemoToken public immutable token1;
    uint256 public immutable amount0PerClaim;
    uint256 public immutable amount1PerClaim;
    uint48 public immutable cooldown;

    mapping(address => uint48) public lastClaimAt;

    event FaucetClaimed(address indexed recipient, uint256 amount0, uint256 amount1);

    constructor(
        DemoToken _token0,
        DemoToken _token1,
        uint256 _amount0PerClaim,
        uint256 _amount1PerClaim,
        uint48 _cooldown
    ) {
        if (address(_token0) == address(0) || address(_token1) == address(0)) revert Unauthorized();
        token0 = _token0;
        token1 = _token1;
        amount0PerClaim = _amount0PerClaim;
        amount1PerClaim = _amount1PerClaim;
        cooldown = _cooldown;
    }

    /// @notice Mint demo tokens to `msg.sender`.
    function claim() external {
        claimTo(msg.sender);
    }

    /// @notice Mint demo tokens directly to `recipient`.
    function claimTo(address recipient) public {
        if (recipient == address(0)) revert Unauthorized();
        uint48 last = lastClaimAt[recipient];
        if (cooldown > 0 && last > 0 && block.timestamp < uint256(last) + cooldown) {
            revert CooldownActive(uint48(uint256(last) + cooldown));
        }

        lastClaimAt[recipient] = uint48(block.timestamp);
        if (amount0PerClaim > 0) token0.mint(recipient, amount0PerClaim);
        if (amount1PerClaim > 0) token1.mint(recipient, amount1PerClaim);

        emit FaucetClaimed(recipient, amount0PerClaim, amount1PerClaim);
    }
}
