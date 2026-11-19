// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {CharterFixture} from "./utils/CharterFixture.sol";

/// @notice Pins the code of the two libraries Charter links. Charter's bytecode fixes only their addresses;
/// what runs there is whatever was deployed at them. A library's runtime code holds its own address at bytes
/// 1 to 20 (written by its constructor, for the call guard) and `PositionLib`'s also holds `MandateLib`'s at
/// its two link sites. With those addresses zeroed, the code hashes to the constants below, which DESIGN.md
/// publishes. Check a deployment the same way: read the code at each address Charter links, zero the same
/// bytes, hash.
/// @dev A change to either library, the compiler or its settings changes these hashes; update DESIGN.md with
/// them (`forge test --mt test_linkedLibraries -vv` prints them).
contract LibraryCodeTest is CharterFixture {
    bytes32 internal constant MANDATE_LIB_CODE_HASH =
        0x67bd9446e13928e506022aa2830ac586b130600c3c6639ae45258fa08dba5230;
    bytes32 internal constant POSITION_LIB_CODE_HASH =
        0x39938cda906306e8e515e21cc0c7ee198d6c6189457b085028dac96ae53ee0c6;

    function test_linkedLibraries_matchThePublishedCodeHashes() public {
        address[] memory libs = _linkedLibraries(address(charter).code);
        assertEq(libs.length, 2, "Charter links exactly two libraries");

        (address mandateLib, address positionLib) = _isMandateLib(libs[0]) ? (libs[0], libs[1]) : (libs[1], libs[0]);
        bytes32 mandateHash = keccak256(_normalized(mandateLib.code, mandateLib, address(0)));
        bytes32 positionHash = keccak256(_normalized(positionLib.code, positionLib, mandateLib));
        emit log_named_bytes32("MandateLib runtime code hash, addresses zeroed", mandateHash);
        emit log_named_bytes32("PositionLib runtime code hash, addresses zeroed", positionHash);

        assertEq(
            mandateHash,
            keccak256(vm.getDeployedCode("MandateLib.sol:MandateLib")),
            "the deployed MandateLib is the compiled one"
        );
        assertEq(mandateHash, MANDATE_LIB_CODE_HASH, "MandateLib matches the hash DESIGN.md publishes");
        assertEq(positionHash, POSITION_LIB_CODE_HASH, "PositionLib matches the hash DESIGN.md publishes");
    }

    /// @dev `MandateLib` links nothing, so its code with its own address zeroed is the compiled artifact.
    function _isMandateLib(address lib) internal view returns (bool) {
        return
            keccak256(_normalized(lib.code, lib, address(0)))
                == keccak256(vm.getDeployedCode("MandateLib.sol:MandateLib"));
    }

    /// @dev Every PUSH20 immediate in `code` naming a contract whose own code opens with `PUSH20 <itself>`,
    /// which is how a deployed Solidity library starts.
    function _linkedLibraries(bytes memory code) internal view returns (address[] memory found) {
        found = new address[](code.length / 21);
        uint256 n;
        for (uint256 i; i < code.length; i++) {
            uint8 op = uint8(code[i]);
            if (op == 0x73 && i + 20 < code.length) {
                address a = address(bytes20(_slice(code, i + 1)));
                if (_isLibrary(a) && !_contains(found, n, a)) found[n++] = a;
            }
            if (op >= 0x60 && op <= 0x7f) i += op - 0x5f;
        }
        assembly {
            mstore(found, n)
        }
    }

    function _isLibrary(address a) internal view returns (bool) {
        bytes memory code = a.code;
        return code.length > 21 && uint8(code[0]) == 0x73 && address(bytes20(_slice(code, 1))) == a;
    }

    /// @dev `code` with its own address (bytes 1 to 20) and every PUSH20 of `linked` zeroed.
    function _normalized(bytes memory code, address self, address linked) internal pure returns (bytes memory out) {
        out = bytes.concat(code);
        for (uint256 i; i < out.length; i++) {
            uint8 op = uint8(out[i]);
            if (op == 0x73 && i + 20 < out.length) {
                address a = address(bytes20(_slice(out, i + 1)));
                if ((i == 0 && a == self) || (linked != address(0) && a == linked)) {
                    for (uint256 j = 1; j <= 20; j++) {
                        out[i + j] = 0;
                    }
                }
            }
            if (op >= 0x60 && op <= 0x7f) i += op - 0x5f;
        }
    }

    function _slice(bytes memory b, uint256 at) internal pure returns (bytes32 word) {
        assembly {
            word := mload(add(add(b, 0x20), at))
        }
    }

    function _contains(address[] memory list, uint256 n, address a) internal pure returns (bool) {
        for (uint256 i; i < n; i++) {
            if (list[i] == a) return true;
        }
        return false;
    }
}
