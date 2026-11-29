// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {CurveParams} from "./ASMath.sol";
import {ISkewBook} from "../interfaces/ISkewBook.sol";

/// @title CuratorMandateLib
/// @notice Pure validation helpers enforcing LP-approved bounds on curator parameters and guardian tightening.
library CuratorMandateLib {
    uint32 internal constant MAX_GAMMA_BPS = 100_000;
    uint16 internal constant MAX_BASE_SPREAD_BPS = 2_500;
    uint16 internal constant MAX_KAPPA_BPS = 2_500;
    int16 internal constant MIN_TARGET_SKEW_BPS = -5_000;
    int16 internal constant MAX_TARGET_SKEW_BPS = 5_000;
    uint16 internal constant MAX_SHIFT_CAP_BPS = 5_000;
    uint16 internal constant MIN_SWAP_FRACTION_CAP_BPS = 100;
    uint16 internal constant MAX_SWAP_FRACTION_CAP_BPS = 5_000;
    uint32 internal constant MIN_ORACLE_MAX_AGE = 5;
    uint32 internal constant MAX_ORACLE_MAX_AGE = 86_400;

    error InvalidMandateBounds();
    error GammaOutOfBounds(uint32 value, uint32 minBps, uint32 maxBps);
    error BaseSpreadOutOfBounds(uint16 value, uint16 minBps, uint16 maxBps);
    error KappaOutOfBounds(uint16 value, uint16 minBps, uint16 maxBps);
    error TargetSkewOutOfBounds(int16 value, int16 minBps, int16 maxBps);
    error MaxShiftExceedsCap(uint16 value, uint16 capBps);
    error SwapFractionExceedsCap(uint16 value, uint16 capBps);
    error NotStrictlyDefensive();

    /// @notice Validate structural sanity of a CuratorMandate envelope.
    function validate(ISkewBook.CuratorMandate memory m) internal pure {
        if (m.gammaMinBps > m.gammaMaxBps || m.gammaMaxBps > MAX_GAMMA_BPS) revert InvalidMandateBounds();
        if (m.baseSpreadMinBps == 0 || m.baseSpreadMinBps > m.baseSpreadMaxBps || m.baseSpreadMaxBps > MAX_BASE_SPREAD_BPS)
        {
            revert InvalidMandateBounds();
        }
        if (m.kappaMinBps > m.kappaMaxBps || m.kappaMaxBps > MAX_KAPPA_BPS) revert InvalidMandateBounds();
        if (
            m.targetSkewMinBps < MIN_TARGET_SKEW_BPS || m.targetSkewMinBps > m.targetSkewMaxBps
                || m.targetSkewMaxBps > MAX_TARGET_SKEW_BPS
        ) {
            revert InvalidMandateBounds();
        }
        if (m.maxShiftCapBps > MAX_SHIFT_CAP_BPS) revert InvalidMandateBounds();
        if (m.maxSwapFractionCapBps < MIN_SWAP_FRACTION_CAP_BPS || m.maxSwapFractionCapBps > MAX_SWAP_FRACTION_CAP_BPS) {
            revert InvalidMandateBounds();
        }
        if (m.oracleMaxAge < MIN_ORACLE_MAX_AGE || m.oracleMaxAge > MAX_ORACLE_MAX_AGE) revert InvalidMandateBounds();
    }

    /// @notice Enforce that `p` lies strictly within `m`.
    function checkParams(ISkewBook.CuratorMandate memory m, CurveParams memory p) internal pure {
        if (p.gammaBps < m.gammaMinBps || p.gammaBps > m.gammaMaxBps) {
            revert GammaOutOfBounds(p.gammaBps, m.gammaMinBps, m.gammaMaxBps);
        }
        if (p.baseSpreadBps < m.baseSpreadMinBps || p.baseSpreadBps > m.baseSpreadMaxBps) {
            revert BaseSpreadOutOfBounds(p.baseSpreadBps, m.baseSpreadMinBps, m.baseSpreadMaxBps);
        }
        if (p.kappaBps < m.kappaMinBps || p.kappaBps > m.kappaMaxBps) {
            revert KappaOutOfBounds(p.kappaBps, m.kappaMinBps, m.kappaMaxBps);
        }
        if (p.targetSkewBps < m.targetSkewMinBps || p.targetSkewBps > m.targetSkewMaxBps) {
            revert TargetSkewOutOfBounds(p.targetSkewBps, m.targetSkewMinBps, m.targetSkewMaxBps);
        }
        if (p.maxShiftBps > m.maxShiftCapBps) {
            revert MaxShiftExceedsCap(p.maxShiftBps, m.maxShiftCapBps);
        }
        if (p.maxSwapFractionBps == 0 || p.maxSwapFractionBps > m.maxSwapFractionCapBps) {
            revert SwapFractionExceedsCap(p.maxSwapFractionBps, m.maxSwapFractionCapBps);
        }
    }

    /// @notice Return true iff every permissible set inside `next` is a subset of `current` (tighten-only envelope).
    function tightens(ISkewBook.CuratorMandate memory current, ISkewBook.CuratorMandate memory next)
        internal
        pure
        returns (bool)
    {
        return next.gammaMinBps >= current.gammaMinBps && next.gammaMaxBps <= current.gammaMaxBps
            && next.baseSpreadMinBps >= current.baseSpreadMinBps && next.baseSpreadMaxBps <= current.baseSpreadMaxBps
            && next.kappaMinBps >= current.kappaMinBps && next.kappaMaxBps <= current.kappaMaxBps
            && next.targetSkewMinBps >= current.targetSkewMinBps && next.targetSkewMaxBps <= current.targetSkewMaxBps
            && next.maxShiftCapBps <= current.maxShiftCapBps
            && next.maxSwapFractionCapBps <= current.maxSwapFractionCapBps
            && next.oracleMaxAge <= current.oracleMaxAge;
    }

    /// @notice Check that a guardian's emergency update stays inside `m` and only raises defense / lowers caps.
    function enforceDefensiveStep(
        ISkewBook.CuratorMandate memory m,
        CurveParams memory prev,
        CurveParams memory next
    ) internal pure {
        checkParams(m, next);
        bool defensive = next.gammaBps >= prev.gammaBps && next.baseSpreadBps >= prev.baseSpreadBps
            && next.kappaBps >= prev.kappaBps && next.targetSkewBps == prev.targetSkewBps
            && next.maxShiftBps <= prev.maxShiftBps && next.maxSwapFractionBps <= prev.maxSwapFractionBps;
        if (!defensive) revert NotStrictlyDefensive();
    }
}
