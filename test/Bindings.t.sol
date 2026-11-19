// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {LPFeeLibrary} from "@uniswap/v4-core/src/libraries/LPFeeLibrary.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";

import {Bindings, CHARTER_HOOK_FLAGS} from "../src/Charter.sol";
import {IPriceOracle} from "../src/interfaces/IPriceOracle.sol";
import {ICharter} from "../src/interfaces/ICharter.sol";
import {Mandate, MandateLib, SwapVenue} from "../src/libraries/MandateLib.sol";

import {CharterFixture} from "./utils/CharterFixture.sol";

/// @notice What a Charter refuses to be deployed with, and what the owner cannot propose.
contract BindingsTest is CharterFixture {
    address internal constant AT = address(CHARTER_HOOK_FLAGS ^ (uint160(0x6666) << 144));

    /// @dev `deployCodeTo` runs the constructor the same way but swallows the revert data.
    function _deploy(Bindings memory b, Mandate memory m) internal returns (bool ok, bytes memory reason) {
        vm.etch(AT, abi.encodePacked(vm.getCode("Charter.sol:Charter"), abi.encode(poolManager, b, m)));
        (ok, reason) = AT.call("");
    }

    function _expectDeployReverts(Bindings memory b, Mandate memory m, bytes4 selector, string memory why) internal {
        (bool ok, bytes memory reason) = _deploy(b, m);
        assertFalse(ok, why);
        assertEq(reason, abi.encodeWithSelector(selector), why);
    }

    function test_constructor_deploysTheDefault() public {
        (bool ok,) = _deploy(_bindings(), _defaultMandate());
        assertTrue(ok, "the fixture's bindings and mandate deploy, so the refusals below are the checks");
    }

    function test_constructor_rejectsAZeroTickSpacingAsAnInvalidMandate() public {
        Bindings memory b = _bindings();
        b.tickSpacing = 0;
        _expectDeployReverts(b, _defaultMandate(), MandateLib.InvalidMandate.selector, "not a division panic");
    }

    function test_constructor_rejectsNativeCurrency0() public {
        Bindings memory b = _bindings();
        b.currency0 = Currency.wrap(address(0));
        _expectDeployReverts(b, _defaultMandate(), ICharter.InvalidBindings.selector, "the MVP moves ERC-20s only");
    }

    function test_constructor_rejectsADynamicFee() public {
        Bindings memory b = _bindings();
        b.fee = LPFeeLibrary.DYNAMIC_FEE_FLAG;
        _expectDeployReverts(b, _defaultMandate(), ICharter.InvalidBindings.selector, "nobody would set the fee");
    }

    function test_constructor_rejectsATimelockBelowTheMinimum() public {
        uint32 minimum = charter.MIN_TIMELOCK();
        assertEq(minimum, 60, "a minute: enough for a demo, and no exit window is ever zero");
        Bindings memory b = _bindings();
        b.timelock = 0;
        _expectDeployReverts(b, _defaultMandate(), ICharter.InvalidBindings.selector, "no exit window at all");
        b.timelock = minimum - 1;
        _expectDeployReverts(b, _defaultMandate(), ICharter.InvalidBindings.selector, "one second short of it");
        b.timelock = minimum;
        (bool ok,) = _deploy(b, _defaultMandate());
        assertTrue(ok, "the minimum itself deploys");
    }

    function test_constructor_rejectsAZeroOwnerGuardianOrOracle() public {
        Bindings memory b = _bindings();
        b.owner = address(0);
        _expectDeployReverts(b, _defaultMandate(), ICharter.InvalidBindings.selector, "nobody could propose");

        b = _bindings();
        b.guardian = address(0);
        _expectDeployReverts(b, _defaultMandate(), ICharter.InvalidBindings.selector, "nobody could pause or pull");

        b = _bindings();
        b.oracle = IPriceOracle(address(0));
        _expectDeployReverts(b, _defaultMandate(), ICharter.InvalidBindings.selector, "no feed, refused by name");
    }

    function test_constructor_rejectsAnInvalidMandate() public {
        Mandate memory m = _defaultMandate();
        m.rebalanceBudget = 0;
        _expectDeployReverts(_bindings(), m, MandateLib.InvalidMandate.selector, "the first mandate is validated too");
    }

    function test_constructor_rejectsAVenueThatIsItsOwnPool() public {
        Mandate memory m = _defaultMandate();
        m.venue = SwapVenue({fee: 3000, tickSpacing: 60, hooks: IHooks(AT)});
        _expectDeployReverts(_bindings(), m, MandateLib.InvalidMandate.selector, "the swap leg cannot trade on itself");
    }

    function test_proposeMandate_rejectsAnInvalidMandate() public {
        Mandate memory deadFeed = charter.mandate();
        deadFeed.oracleMaxAge = 0;
        vm.prank(owner);
        vm.expectRevert(MandateLib.InvalidMandate.selector);
        charter.proposeMandate(deadFeed);
    }

    function test_proposeMandate_rejectsAVenueNamingThisHook() public {
        Mandate memory selfVenue = charter.mandate();
        selfVenue.venue = SwapVenue({fee: 3000, tickSpacing: 60, hooks: IHooks(address(charter))});
        vm.prank(owner);
        vm.expectRevert(MandateLib.InvalidMandate.selector);
        charter.proposeMandate(selfVenue);

        selfVenue.venue.fee = 500;
        vm.prank(owner);
        vm.expectRevert(MandateLib.InvalidMandate.selector);
        charter.proposeMandate(selfVenue);
    }
}
