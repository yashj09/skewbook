// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Permit.sol";

/// @title DemoToken
/// @notice EIP-2612 permit-enabled demo ERC-20 token with configurable decimals for Sepolia testing.
contract DemoToken is ERC20, ERC20Permit {
    error Unauthorized();
    error InvalidDecimals();

    uint8 private immutable _tokenDecimals;
    address public owner;
    mapping(address => bool) public isMinter;

    event OwnerUpdated(address indexed previousOwner, address indexed newOwner);
    event MinterUpdated(address indexed minter, bool allowed);

    constructor(string memory name_, string memory symbol_, uint8 decimals_, address initialOwner)
        ERC20(name_, symbol_)
        ERC20Permit(name_)
    {
        if (decimals_ == 0 || decimals_ > 18) revert InvalidDecimals();
        if (initialOwner == address(0)) revert Unauthorized();
        _tokenDecimals = decimals_;
        owner = initialOwner;
        isMinter[initialOwner] = true;
        emit MinterUpdated(initialOwner, true);
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    modifier onlyMinter() {
        if (!isMinter[msg.sender]) revert Unauthorized();
        _;
    }

    function decimals() public view override returns (uint8) {
        return _tokenDecimals;
    }

    function setOwner(address nextOwner) external onlyOwner {
        if (nextOwner == address(0)) revert Unauthorized();
        emit OwnerUpdated(owner, nextOwner);
        owner = nextOwner;
    }

    function setMinter(address minter, bool allowed) external onlyOwner {
        if (minter == address(0)) revert Unauthorized();
        isMinter[minter] = allowed;
        emit MinterUpdated(minter, allowed);
    }

    function mint(address to, uint256 amount) external onlyMinter {
        _mint(to, amount);
    }
}
