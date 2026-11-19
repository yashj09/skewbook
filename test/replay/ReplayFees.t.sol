// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {FullMath} from "@uniswap/v4-core/src/libraries/FullMath.sol";

import {OraclePrice, OraclePriceLib} from "../../src/libraries/OraclePrice.sol";
import {
    EpochClose,
    EpochState,
    HodlBasket,
    ParLite,
    PayTerms,
    Settlement,
    Tenure,
    TrackRecord,
    TrackRecordLib
} from "../../src/libraries/ParLite.sol";
import {Holdings, ShareMath} from "../../src/libraries/ShareMath.sol";
import {Valuation} from "../../src/libraries/Valuation.sol";
import {MockOracle} from "../../src/oracles/MockOracle.sol";

/// @notice Feeds the epochs `replay/backtest.py` modelled on a real Unichain week through Charter's own
/// `ParLite.settle` and `TrackRecordLib`, next to two fee schemes Charter is pitched against, and writes
/// the three fee series to `replay/out/fees.json`. Run `python3 -I replay/backtest.py` first.
/// @dev Every scheme pays by minting shares worth its fee at the closing price, so the vault's assets (and
/// NAV) are the same under all three and only who owns them differs.
contract ReplayFeesTest is Test {
    using TrackRecordLib for TrackRecord;
    using TrackRecordLib for Tenure;

    string internal constant IN = "replay/out/epochs.json";
    string internal constant OUT = "replay/out/fees.json";
    uint256 internal constant WAD = 1e18;
    /// What `CharterFixture` and the deploy script set; the share-price HWM uses the same rate.
    uint16 internal constant PERF_FEE_BPS = 2000;
    /// Charm-style cut of gross fee income.
    uint256 internal constant GROSS_FEE_BPS = 500;

    struct Epoch {
        OraclePrice open;
        OraclePrice close;
        uint256 hodl0;
        uint256 hodl1;
        Holdings holdings;
        uint256 fees0;
        uint256 fees1;
    }

    /// One fee scheme's running state for one strategy.
    struct Scheme {
        uint256 supply;
        uint256 mark;
        uint256[] paid;
        uint256[] cumulative;
        uint256[] supplyAfter;
        int256[] lpNetMinusHodl;
    }

    /// One strategy's replay: the vault's numbers, which are the same under every scheme, and the three
    /// schemes run over them.
    struct Run {
        uint256[] nav;
        uint256[] hodlWeek;
        int256[] lpMinusHodl;
        int256[] alpha;
        uint256[] grossFees;
        Scheme charter;
        Scheme gross;
        Scheme hwm;
        uint256 trailing;
        uint256 grossPaidTrailing;
        uint256 hwmPaidTrailing;
        uint256 charterPaidBehindWeek;
    }

    MockOracle internal feed;
    mapping(uint256 => TrackRecord) internal records;
    /// One curator runs each strategy all week: one tenure, struck on the opening basket.
    mapping(uint256 => Tenure) internal tenures;
    string internal json;
    uint256 internal open0;
    uint256 internal open1;
    uint256 internal seed;

    function setUp() public {
        feed = new MockOracle(uint160(1 << 96));
        json = vm.readFile(IN);
        open0 = vm.parseJsonUint(json, ".open0");
        open1 = vm.parseJsonUint(json, ".open1");
        seed = ShareMath.seedShares(open0, open1);
    }

    function test_replay_feeSchemes() public {
        uint256 strategies = vm.parseJsonUint(json, ".strategyCount");
        string memory root = "fees";
        string[] memory names = new string[](strategies);
        vm.serializeUint(root, "perfFeeBps", PERF_FEE_BPS);
        vm.serializeUint(root, "grossFeeBps", GROSS_FEE_BPS);
        vm.serializeUint(root, "capitalUsdc", vm.parseJsonUint(json, ".params.capitalUsdc"));
        string memory body;
        for (uint256 i; i < strategies; i++) {
            names[i] = vm.parseJsonString(json, string.concat(_strategy(i), ".name"));
            body = vm.serializeString(root, names[i], _replay(i, names[i]));
        }
        body = vm.serializeString(root, "order", names);
        vm.writeFile(OUT, string.concat(body, "\n"));
    }

    function _replay(uint256 i, string memory name) internal returns (string memory) {
        uint256 epochs = vm.parseJsonUint(json, ".epochCount");
        Run memory r;
        r.nav = new uint256[](epochs);
        r.hodlWeek = new uint256[](epochs);
        r.lpMinusHodl = new int256[](epochs);
        r.alpha = new int256[](epochs);
        r.grossFees = new uint256[](epochs);
        r.charter = _scheme(epochs);
        r.gross = _scheme(epochs);
        r.hwm = _scheme(epochs);
        for (uint256 k; k < epochs; k++) {
            _step(i, k, r);
        }
        return _serialize(i, name, r);
    }

    function _step(uint256 i, uint256 k, Run memory r) internal {
        Epoch memory e = _epoch(i, k);
        if (k == 0) {
            tenures[i].begin(HodlBasket({amount0: open0, amount1: open1, shares: seed}));
            r.hwm.mark = FullMath.mulDiv(Valuation.quote(open0, open1, e.open), WAD, seed);
        }

        uint256 nav = Valuation.nav(e.holdings, e.close);
        assertEq(nav, _jsonUint(i, k, "nav"), "Valuation.nav disagrees with the Python port");
        uint256 feesValue = Valuation.quote(e.fees0, e.fees1, e.close);
        assertEq(feesValue, _jsonUint(i, k, "feesValue"), "fee value disagrees with the Python port");

        assertEq(
            Valuation.quote(e.hodl0, e.hodl1, e.close),
            _jsonUint(i, k, "hodlValue"),
            "HODL disagrees with the Python port"
        );
        uint256 hodlWeek = Valuation.quote(open0, open1, e.close);
        Settlement memory st = _settleCharter(i, e, nav, r.charter.supply);
        assertEq(st.record.hodlEnd, FullMath.mulDivRoundingUp(hodlWeek, r.charter.supply, seed), "the week's basket");
        _record(r.charter, k, st.record.feePaid, st.feeShares);

        // Charter's claim, checked on every epoch of real data: no fee unless NAV beat the tenure's HODL,
        // and never more than the fee rate on the outperformance.
        if (st.record.alpha <= 0) assertEq(st.record.feePaid, 0, "Charter paid without beating HODL");
        else assertLe(st.record.feePaid * 10_000, uint256(st.record.alpha) * PERF_FEE_BPS);

        _pay(r.gross, k, feesValue * GROSS_FEE_BPS / 10_000, nav);
        _payHwm(r.hwm, k, nav);

        r.nav[k] = nav;
        r.hodlWeek[k] = hodlWeek;
        r.lpMinusHodl[k] = int256(nav) - int256(r.hodlWeek[k]);
        r.alpha[k] = st.record.alpha;
        r.grossFees[k] = feesValue;
        _lpNet(r.charter, k, nav, r.hodlWeek[k]);
        _lpNet(r.gross, k, nav, r.hodlWeek[k]);
        _lpNet(r.hwm, k, nav, r.hodlWeek[k]);

        if (st.record.alpha < 0) {
            r.trailing++;
            if (r.gross.paid[k] > 0) r.grossPaidTrailing++;
            if (r.hwm.paid[k] > 0) r.hwmPaidTrailing++;
        }
        if (st.record.feePaid > 0 && r.lpMinusHodl[k] < 0) r.charterPaidBehindWeek++;
    }

    function _serialize(uint256 i, string memory name, Run memory r) internal returns (string memory) {
        string memory key = string.concat("strategy-", name);
        vm.serializeString(key, "label", vm.parseJsonString(json, string.concat(_strategy(i), ".label")));
        vm.serializeUint(key, "nav", r.nav);
        vm.serializeUint(key, "hodlWeek", r.hodlWeek);
        vm.serializeInt(key, "lpMinusHodl", r.lpMinusHodl);
        vm.serializeInt(key, "charterAlpha", r.alpha);
        vm.serializeUint(key, "grossFeeIncome", r.grossFees);
        vm.serializeUint(key, "epochsTrailingHodl", r.trailing);
        vm.serializeUint(key, "epochsGrossPaidWhileTrailing", r.grossPaidTrailing);
        vm.serializeUint(key, "epochsHwmPaidWhileTrailing", r.hwmPaidTrailing);
        vm.serializeUint(key, "epochsCharterPaidWhileBehindWeekHodl", r.charterPaidBehindWeek);
        vm.serializeUint(key, "charterHighWaterMark", tenures[i].relativeHighWaterMark);
        vm.serializeUint(key, "charterNonNegativeEpochs", records[i].nonNegativeEpochs);
        vm.serializeString(key, "charter", _serialize(string.concat(key, "-charter"), r.charter));
        vm.serializeString(key, "gross5pct", _serialize(string.concat(key, "-gross"), r.gross));
        return vm.serializeString(key, "shareHwm", _serialize(string.concat(key, "-hwm"), r.hwm));
    }

    /// No deposits or withdrawals happen in the replay, so the supply at close is the supply at open.
    function _settleCharter(uint256 i, Epoch memory e, uint256 nav, uint256 supply)
        internal
        returns (Settlement memory st)
    {
        st = ParLite.settle(
            EpochState({
                startedAt: 0,
                endsAt: 0,
                rebalances: 0,
                curator: address(0xC0),
                pay: PayTerms({perfFeeBps: PERF_FEE_BPS, aumCapBase: 0, aumCapStep: 0}),
                fees0: e.fees0,
                fees1: e.fees1
            }),
            tenures[i],
            EpochClose({nav: nav, supply: supply, price: e.close})
        );
        records[i].append(tenures[i], st);
    }

    /// Mint shares worth `fee` at the close, sized as `ParLite.settle` sizes Charter's.
    function _pay(Scheme memory x, uint256 k, uint256 fee, uint256 nav) internal pure {
        _record(x, k, fee, fee > 0 ? FullMath.mulDiv(fee, x.supply, nav - fee) : 0);
    }

    function _record(Scheme memory x, uint256 k, uint256 fee, uint256 shares) internal pure {
        x.paid[k] = fee;
        x.cumulative[k] = (k == 0 ? 0 : x.cumulative[k - 1]) + fee;
        x.supply += shares;
        x.supplyAfter[k] = x.supply;
    }

    /// Performance fee on NAV per share above its previous peak, with no HODL benchmark. The mark moves to
    /// post-fee NAV per share, the same rule Charter's mark follows.
    function _payHwm(Scheme memory x, uint256 k, uint256 nav) internal pure {
        uint256 navPerShare = FullMath.mulDiv(nav, WAD, x.supply);
        uint256 fee;
        if (navPerShare > x.mark) {
            uint256 feePerShare = (navPerShare - x.mark) * PERF_FEE_BPS / 10_000;
            fee = FullMath.mulDiv(feePerShare, x.supply, WAD);
            x.mark = navPerShare - feePerShare;
        }
        _pay(x, k, fee, nav);
    }

    /// What the LPs' own shares (everything but the curator's fee shares) are worth, minus holding the
    /// opening basket.
    function _lpNet(Scheme memory x, uint256 k, uint256 nav, uint256 hodlWeek) internal view {
        x.lpNetMinusHodl[k] = int256(FullMath.mulDiv(nav, seed, x.supply)) - int256(hodlWeek);
    }

    function _scheme(uint256 epochs) internal view returns (Scheme memory) {
        return Scheme({
            supply: seed,
            mark: 0,
            paid: new uint256[](epochs),
            cumulative: new uint256[](epochs),
            supplyAfter: new uint256[](epochs),
            lpNetMinusHodl: new int256[](epochs)
        });
    }

    function _serialize(string memory key, Scheme memory x) internal returns (string memory) {
        vm.serializeUint(key, "paid", x.paid);
        vm.serializeUint(key, "cumulative", x.cumulative);
        vm.serializeUint(key, "supplyAfter", x.supplyAfter);
        return vm.serializeInt(key, "lpNetMinusHodl", x.lpNetMinusHodl);
    }

    function _epoch(uint256 i, uint256 k) internal returns (Epoch memory e) {
        e.open = _price(_jsonUint(i, k, "openSqrtPriceX96"));
        e.close = _price(_jsonUint(i, k, "closeSqrtPriceX96"));
        e.hodl0 = _jsonUint(i, k, "hodl0");
        e.hodl1 = _jsonUint(i, k, "hodl1");
        e.fees0 = _jsonUint(i, k, "fees0");
        e.fees1 = _jsonUint(i, k, "fees1");
        e.holdings = Holdings({
            idle0: _jsonUint(i, k, "idle0"),
            idle1: _jsonUint(i, k, "idle1"),
            liquidity: uint128(_jsonUint(i, k, "liquidity")),
            tickLower: int24(vm.parseJsonInt(json, _field(i, k, "tickLower"))),
            tickUpper: int24(vm.parseJsonInt(json, _field(i, k, "tickUpper")))
        });
    }

    /// Prices reach `ParLite` only as an `OraclePrice`, which only an oracle read produces.
    function _price(uint256 sqrtPriceX96) internal returns (OraclePrice) {
        feed.setSqrtPriceX96(uint160(sqrtPriceX96));
        return OraclePriceLib.read(feed, 1 hours);
    }

    function _jsonUint(uint256 i, uint256 k, string memory field) internal view returns (uint256) {
        return vm.parseJsonUint(json, _field(i, k, field));
    }

    function _field(uint256 i, uint256 k, string memory field) internal pure returns (string memory) {
        return string.concat(_strategy(i), ".epochs[", vm.toString(k), "].", field);
    }

    function _strategy(uint256 i) internal pure returns (string memory) {
        return string.concat(".strategies[", vm.toString(i), "]");
    }
}
