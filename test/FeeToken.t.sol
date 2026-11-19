// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {MockERC20} from "solmate/src/test/utils/mocks/MockERC20.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";

import {PositionLib} from "../src/libraries/PositionLib.sol";
import {Holdings} from "../src/libraries/ShareMath.sol";

import {CharterFixture} from "./utils/CharterFixture.sol";

/// @notice Takes 10% of every transfer Charter pulls, once switched on: a fee-on-transfer token.
contract FeeOnTransferToken is MockERC20 {
    address public taxed;

    constructor() MockERC20("Fee", "FEE", 18) {}

    function tax(address spender) external {
        taxed = spender;
    }

    function transferFrom(address from, address to, uint256 amount) public override returns (bool ok) {
        ok = super.transferFrom(from, to, amount);
        if (msg.sender == taxed) _burn(to, amount / 10);
    }
}

/// @notice Charter supports plain ERC-20s only. A deposit whose token delivers less than it was asked to
/// reverts, so no shortfall is spread over the LPs already in.
/// @dev Regression test for the review's fee-on-transfer finding (reviewer C): the deposit used to mint
/// shares against tokens that never arrived, and the existing LPs paid the difference.
contract FeeTokenTest is CharterFixture {
    address internal bob = makeAddr("bob");
    FeeOnTransferToken internal feeToken;

    function deployCurrencyPair() internal override returns (Currency c0, Currency c1) {
        feeToken = new FeeOnTransferToken();
        MockERC20 plain = deployToken();
        feeToken.mint(address(this), 10_000_000 ether);
        feeToken.approve(address(permit2), type(uint256).max);
        feeToken.approve(address(swapRouter), type(uint256).max);
        permit2.approve(address(feeToken), address(positionManager), type(uint160).max, type(uint48).max);
        permit2.approve(address(feeToken), address(poolManager), type(uint160).max, type(uint48).max);
        (c0, c1) = address(feeToken) < address(plain)
            ? (Currency.wrap(address(feeToken)), Currency.wrap(address(plain)))
            : (Currency.wrap(address(plain)), Currency.wrap(address(feeToken)));
    }

    function _depositRevertsAndNobodyPays() internal {
        uint256 aliceShares = charter.balanceOf(alice, SHARES);
        uint256 navBefore = charter.nav();
        uint256 supplyBefore = charter.totalShares();
        feeToken.tax(address(charter));
        _fund(bob, 1_000e18);

        vm.prank(bob);
        vm.expectPartialRevert(PositionLib.NotPlainErc20.selector);
        charter.deposit(50e18, 50e18, 0, bob);

        assertEq(charter.nav(), navBefore, "the vault is worth what it was");
        assertEq(charter.totalShares(), supplyBefore, "and no shares were minted against missing tokens");
        assertEq(charter.balanceOf(bob, SHARES), 0, "bob holds none");

        feeToken.tax(address(0));
        vm.prank(alice);
        (uint256 out0, uint256 out1) = charter.withdraw(aliceShares, 0, 0, alice);
        assertApproxEqAbs(out0, SEED, SEED / 1e6, "the existing LP leaves with her currency0");
        assertApproxEqAbs(out1, SEED, SEED / 1e6, "and her currency1");
    }

    /// Reviewer C's case: the vault is idle, so the deposit is all claims.
    function test_feeOnTransferDeposit_intoAnIdleVault_reverts() public {
        _fundVault();
        vm.prank(guardian);
        charter.pullToIdle();
        _depositRevertsAndNobodyPays();
    }

    function test_feeOnTransferDeposit_intoALivePosition_reverts() public {
        _fundVault();
        Holdings memory h = charter.holdings();
        assertGt(h.liquidity, 0, "the vault is in range");
        _depositRevertsAndNobodyPays();
    }

    /// The first deposit too: no shares for tokens that never arrived.
    function test_feeOnTransferDeposit_asTheFirstDeposit_reverts() public {
        feeToken.tax(address(charter));
        vm.prank(alice);
        vm.expectPartialRevert(PositionLib.NotPlainErc20.selector);
        charter.deposit(SEED, SEED, 0, alice);
        assertEq(charter.totalShares(), 0, "the vault stays unopened");
    }
}
