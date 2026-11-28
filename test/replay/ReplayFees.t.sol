// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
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
    TrackRecordLib,
    Tranche
} from "../../src/libraries/ParLite.sol";
import {Holdings, ShareMath} from "../../src/libraries/ShareMath.sol";
import {Valuation} from "../../src/libraries/Valuation.sol";
import {MockOracle} from "../../src/oracles/MockOracle.sol";

/// @notice Feeds the epochs `replay/backtest.py` modelled on a real Unichain week through Charter's own
/// `ParLite.settle` and `TrackRecordLib`, with its escrow and clawback and without them, next to two fee
/// schemes Charter is pitched against and the per-epoch settlement Charter used before its relative
/// high-water mark, and writes the five fee series to `replay/out/fees.json`. Run
/// `python3 -I replay/backtest.py` first.
/// @dev Every scheme pays by minting shares worth its fee at the closing price, so the vault's assets (and
/// NAV) are the same under all five and only who owns them differs. A clawback burns shares, which leaves
/// NAV alone too.
contract ReplayFeesTest is Test {
    using TrackRecordLib for TrackRecord;
    using TrackRecordLib for Tenure;

    string internal constant IN = "replay/out/epochs.json";
    string internal constant OUT = "replay/out/fees.json";
    string internal constant RISING_IN = "replay/out/rising/epochs.json";
    string internal constant RISING_OUT = "replay/out/rising/fees.json";
    uint256 internal constant WAD = 1e18;
    /// What `CharterFixture` and the deploy script set; the share-price HWM uses the same rate.
    uint16 internal constant PERF_FEE_BPS = 2000;
    /// Charm-style cut of gross fee income.
    uint256 internal constant GROSS_FEE_BPS = 500;
    /// What `CharterFixture` and the deploy script set: a week of daily epochs, the whole replay.
    uint8 internal constant VEST_EPOCHS = 7;
    /// Escrow keys for the vesting-term sensitivity runs sit above the headline's, one block per strategy.
    uint256 internal constant SENSITIVITY_KEY = 1_000;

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
        /// What the curator holds at each close: every fee paid so far, less the part clawed back.
        uint256[] cumulative;
        uint256[] supplyAfter;
        int256[] lpNetMinusHodl;
    }

    /// Where Charter's escrow stands at each close.
    struct Escrow {
        /// Fee value the clawback took back at this close: each burned share at its tranche's fee per share.
        uint256[] clawedBack;
        uint256[] burnedShares;
        /// Fee value released to the curator at this close.
        uint256[] released;
        /// Fee value still held in escrow after this close.
        uint256[] held;
        /// Charter's relative mark after this close.
        uint256[] mark;
    }

    /// One strategy's replay: the vault's numbers, which are the same under every scheme, and the four
    /// schemes run over them.
    struct Run {
        uint256[] nav;
        uint256[] hodlWeek;
        int256[] lpMinusHodl;
        /// Charter's, against the week's basket: cumulative.
        int256[] alpha;
        uint256[] ratio;
        int256[] ratioChange;
        /// NAV minus the basket the epoch opened with, the old scheme's benchmark.
        int256[] perEpochAlpha;
        uint256[] grossFees;
        /// Charter net of clawback.
        Scheme charter;
        /// Charter's relative mark with nothing escrowed: every fee is the curator's at once.
        Scheme charterGross;
        Escrow escrow;
        Scheme perEpoch;
        Scheme gross;
        Scheme hwm;
        Counts counts;
    }

    /// Epochs where the vault lost ground on the week's basket, or closed behind it, and which schemes paid
    /// in them.
    struct Counts {
        uint256 ratioFell;
        uint256 charterPaidRatioFell;
        uint256 perEpochPaidRatioFell;
        uint256 grossPaidRatioFell;
        uint256 hwmPaidRatioFell;
        uint256 behindWeek;
        uint256 charterPaidBehindWeek;
        uint256 perEpochPaidBehindWeek;
        uint256 grossPaidBehindWeek;
        uint256 hwmPaidBehindWeek;
    }

    MockOracle internal feed;
    /// Keyed by strategy for the headline run (with escrow), by `strategies + strategy` for the run with
    /// nothing escrowed, and from `SENSITIVITY_KEY` up for the vesting-term runs.
    mapping(uint256 => TrackRecord) internal records;
    /// One curator runs each strategy all week: one tenure, struck on the opening basket.
    mapping(uint256 => Tenure) internal tenures;
    mapping(uint256 => Tranche[]) internal escrows;
    /// Per key and epoch: shares the epoch's fee minted, its value, and the shares released from it.
    mapping(uint256 => mapping(uint256 => uint256)) internal minted;
    mapping(uint256 => mapping(uint256 => uint256)) internal feeOf;
    mapping(uint256 => mapping(uint256 => uint256)) internal releasedOf;
    string internal json;
    uint256 internal open0;
    uint256 internal open1;
    uint256 internal seed;

    function setUp() public {
        feed = new MockOracle(uint160(1 << 96));
    }

    function test_replay_feeSchemes() public {
        _run(IN, OUT, "fees");
    }

    function test_replay_risingWeek() public {
        _run(RISING_IN, RISING_OUT, "rising-fees");
    }

    function _run(string memory inPath, string memory outPath, string memory root) internal {
        json = vm.readFile(inPath);
        open0 = vm.parseJsonUint(json, ".open0");
        open1 = vm.parseJsonUint(json, ".open1");
        seed = ShareMath.seedShares(open0, open1);

        uint256 strategies = vm.parseJsonUint(json, ".strategyCount");
        string[] memory names = new string[](strategies);
        vm.serializeUint(root, "perfFeeBps", PERF_FEE_BPS);
        vm.serializeUint(root, "grossFeeBps", GROSS_FEE_BPS);
        vm.serializeUint(root, "capitalUsdc", vm.parseJsonUint(json, ".params.capitalUsdc"));
        string memory body;
        for (uint256 i; i < strategies; i++) {
            names[i] = vm.parseJsonString(json, string.concat(_strategy(i), ".name"));
            body = vm.serializeString(root, names[i], _replay(i, names[i]));
        }
        vm.serializeUint(root, "vestEpochs", VEST_EPOCHS);
        body = vm.serializeString(root, "order", names);
        vm.writeFile(outPath, string.concat(body, "\n"));
    }

    function _replay(uint256 i, string memory name) internal returns (string memory) {
        uint256 epochs = vm.parseJsonUint(json, ".epochCount");
        Run memory r;
        r.nav = new uint256[](epochs);
        r.hodlWeek = new uint256[](epochs);
        r.lpMinusHodl = new int256[](epochs);
        r.alpha = new int256[](epochs);
        r.ratio = new uint256[](epochs);
        r.ratioChange = new int256[](epochs);
        r.perEpochAlpha = new int256[](epochs);
        r.grossFees = new uint256[](epochs);
        r.charter = _scheme(epochs);
        r.charterGross = _scheme(epochs);
        r.escrow = Escrow({
            clawedBack: new uint256[](epochs),
            burnedShares: new uint256[](epochs),
            released: new uint256[](epochs),
            held: new uint256[](epochs),
            mark: new uint256[](epochs)
        });
        r.perEpoch = _scheme(epochs);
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
            HodlBasket memory week = HodlBasket({amount0: open0, amount1: open1, shares: seed});
            tenures[i].begin(escrows[i], week);
            tenures[_grossKey(i)].begin(escrows[_grossKey(i)], week);
            uint256 openNavPerShare = FullMath.mulDiv(Valuation.quote(open0, open1, e.open), WAD, seed);
            r.hwm.mark = openNavPerShare;
            r.perEpoch.mark = openNavPerShare;
        }

        uint256 nav = Valuation.nav(e.holdings, e.close);
        assertEq(nav, _jsonUint(i, k, "nav"), "Valuation.nav disagrees with the Python port");
        uint256 feesValue = Valuation.quote(e.fees0, e.fees1, e.close);
        assertEq(feesValue, _jsonUint(i, k, "feesValue"), "fee value disagrees with the Python port");
        uint256 epochBasket = Valuation.quote(e.hodl0, e.hodl1, e.close);
        assertEq(epochBasket, _jsonUint(i, k, "hodlValue"), "HODL disagrees with the Python port");
        r.nav[k] = nav;
        r.hodlWeek[k] = Valuation.quote(open0, open1, e.close);
        r.lpMinusHodl[k] = int256(nav) - int256(r.hodlWeek[k]);
        r.perEpochAlpha[k] = int256(nav) - int256(epochBasket);
        r.grossFees[k] = feesValue;

        _settleCharter(i, k, e, nav, r);
        _settleCharterGross(i, k, e, nav, r);
        _payPerEpoch(r.perEpoch, k, epochBasket, nav);
        _pay(r.gross, k, feesValue * GROSS_FEE_BPS / 10_000, nav);
        _payHwm(r.hwm, k, nav);
        _lpNet(r.charter, k, nav, r.hodlWeek[k]);
        _lpNet(r.charterGross, k, nav, r.hodlWeek[k]);
        _lpNet(r.perEpoch, k, nav, r.hodlWeek[k]);
        _lpNet(r.gross, k, nav, r.hodlWeek[k]);
        _lpNet(r.hwm, k, nav, r.hodlWeek[k]);
        _count(r, k);
    }

    function _count(Run memory r, uint256 k) internal pure {
        Counts memory c = r.counts;
        if (r.ratioChange[k] < 0) {
            c.ratioFell++;
            if (r.charter.paid[k] > 0) c.charterPaidRatioFell++;
            if (r.perEpoch.paid[k] > 0) c.perEpochPaidRatioFell++;
            if (r.gross.paid[k] > 0) c.grossPaidRatioFell++;
            if (r.hwm.paid[k] > 0) c.hwmPaidRatioFell++;
        }
        if (r.lpMinusHodl[k] < 0) {
            c.behindWeek++;
            if (r.charter.paid[k] > 0) c.charterPaidBehindWeek++;
            if (r.perEpoch.paid[k] > 0) c.perEpochPaidBehindWeek++;
            if (r.gross.paid[k] > 0) c.grossPaidBehindWeek++;
            if (r.hwm.paid[k] > 0) c.hwmPaidBehindWeek++;
        }
    }

    function _serialize(uint256 i, string memory name, Run memory r) internal returns (string memory) {
        string memory key = string.concat("strategy-", name);
        vm.serializeString(key, "label", vm.parseJsonString(json, string.concat(_strategy(i), ".label")));
        vm.serializeUint(key, "nav", r.nav);
        vm.serializeUint(key, "hodlWeek", r.hodlWeek);
        vm.serializeInt(key, "lpMinusHodl", r.lpMinusHodl);
        vm.serializeInt(key, "charterAlpha", r.alpha);
        vm.serializeUint(key, "charterRatio", r.ratio);
        vm.serializeInt(key, "charterRatioChange", r.ratioChange);
        vm.serializeInt(key, "perEpochAlpha", r.perEpochAlpha);
        vm.serializeUint(key, "grossFeeIncome", r.grossFees);
        vm.serializeUint(key, "charterRelativeHighWaterMark", tenures[i].relativeHighWaterMark);
        vm.serializeUint(key, "charterGrossRelativeHighWaterMark", tenures[_grossKey(i)].relativeHighWaterMark);
        vm.serializeString(key, "escrow", _serialize(string.concat(key, "-escrow"), r.escrow));
        vm.serializeString(key, "charterNetByVestEpochs", _sensitivity(i));
        vm.serializeString(key, "charterGross", _serialize(string.concat(key, "-charterGross"), r.charterGross));
        vm.serializeUint(key, "charterPositiveEpochs", records[i].positiveEpochs);
        vm.serializeString(key, "counts", _serialize(string.concat(key, "-counts"), r.counts));
        vm.serializeString(key, "charter", _serialize(string.concat(key, "-charter"), r.charter));
        vm.serializeString(key, "charterPerEpoch", _serialize(string.concat(key, "-perEpoch"), r.perEpoch));
        vm.serializeString(key, "gross5pct", _serialize(string.concat(key, "-gross"), r.gross));
        return vm.serializeString(key, "shareHwm", _serialize(string.concat(key, "-hwm"), r.hwm));
    }

    function _serialize(string memory key, Counts memory c) internal returns (string memory) {
        vm.serializeUint(key, "epochsRatioFell", c.ratioFell);
        vm.serializeUint(key, "charterPaidWhileRatioFell", c.charterPaidRatioFell);
        vm.serializeUint(key, "perEpochPaidWhileRatioFell", c.perEpochPaidRatioFell);
        vm.serializeUint(key, "grossPaidWhileRatioFell", c.grossPaidRatioFell);
        vm.serializeUint(key, "hwmPaidWhileRatioFell", c.hwmPaidRatioFell);
        vm.serializeUint(key, "epochsBehindWeekHodl", c.behindWeek);
        vm.serializeUint(key, "charterPaidWhileBehindWeekHodl", c.charterPaidBehindWeek);
        vm.serializeUint(key, "perEpochPaidWhileBehindWeekHodl", c.perEpochPaidBehindWeek);
        vm.serializeUint(key, "grossPaidWhileBehindWeekHodl", c.grossPaidBehindWeek);
        return vm.serializeUint(key, "hwmPaidWhileBehindWeekHodl", c.hwmPaidBehindWeek);
    }

    /// One curator runs the whole week: one tenure, struck on the opening basket. No deposits or
    /// withdrawals happen in the replay, so the supply at close is the supply at open less what a clawback
    /// burned. Fees go into escrow for `VEST_EPOCHS` settlements, as in Charter.
    function _settleCharter(uint256 i, uint256 k, Epoch memory e, uint256 nav, Run memory r) internal {
        uint256 supply = r.charter.supply;
        uint256 markBefore = tenures[i].relativeHighWaterMark;
        Settlement memory st = _settleEscrowed(i, k, e, nav, supply, VEST_EPOCHS);
        assertEq(st.record.hodlEnd, FullMath.mulDivRoundingUp(r.hodlWeek[k], supply, seed), "the week's basket");
        uint256 ratio = ParLite.ratio(nav, st.record.hodlEnd);
        _assertCharterClaims(st, ratio, markBefore, r.lpMinusHodl[k]);

        r.charter.paid[k] = st.record.feePaid;
        r.charter.cumulative[k] = _held(i, k) + _releasedValue(i, k);
        r.charter.supply = supply + st.feeShares - st.burned;
        r.charter.supplyAfter[k] = r.charter.supply;
        r.escrow.burnedShares[k] = st.burned;
        r.escrow.clawedBack[k] = _clawedBack(i, k, r.escrow);
        r.escrow.released[k] = _releasedAt(i, st);
        r.escrow.held[k] = _held(i, k);
        r.escrow.mark[k] = tenures[i].relativeHighWaterMark;
        r.alpha[k] = st.record.alpha;
        r.ratio[k] = ratio;
        r.ratioChange[k] = st.record.ratioChange;
    }

    /// Charter's relative mark with no escrow: every fee is the curator's when it is paid and nothing is
    /// clawed back. This is the Charter fee before this change.
    function _settleCharterGross(uint256 i, uint256 k, Epoch memory e, uint256 nav, Run memory r) internal {
        uint256 key = _grossKey(i);
        uint256 supply = r.charterGross.supply;
        uint256 markBefore = tenures[key].relativeHighWaterMark;
        Settlement memory st = ParLite.settle(
            _epochState(k, e, VEST_EPOCHS),
            tenures[key],
            new Tranche[](0),
            EpochClose({nav: nav, supply: supply, price: e.close, at: 0})
        );
        records[key].append(tenures[key], escrows[key], st);
        _assertCharterClaims(st, ParLite.ratio(nav, st.record.hodlEnd), markBefore, r.lpMinusHodl[k]);
        _record(r.charterGross, k, st.record.feePaid, st.feeShares);
    }

    /// Charter's claims, checked on every epoch of real data: no fee unless the ratio beat the mark it
    /// closed against, so none behind the week's HODL, and never more than the fee rate on alpha.
    function _assertCharterClaims(Settlement memory st, uint256 ratio, uint256 markBefore, int256 lpMinusHodl)
        internal
        pure
    {
        if (ratio <= markBefore) assertEq(st.record.feePaid, 0, "Charter paid at or below its mark");
        if (lpMinusHodl <= 0) assertEq(st.record.feePaid, 0, "Charter paid behind the week's HODL");
        if (st.record.alpha > 0) assertLe(st.record.feePaid * 10_000, uint256(st.record.alpha) * PERF_FEE_BPS);
        if (st.feeShares > 0) assertEq(st.burned, 0, "a settlement burns or mints, never both");
    }

    /// One settlement of the escrowed scheme under `key`, with its bookkeeping for the net-of-clawback value.
    function _settleEscrowed(uint256 key, uint256 k, Epoch memory e, uint256 nav, uint256 supply, uint8 vestEpochs)
        internal
        returns (Settlement memory st)
    {
        st = ParLite.settle(
            _epochState(k, e, vestEpochs),
            tenures[key],
            escrows[key],
            EpochClose({nav: nav, supply: supply, price: e.close, at: 0})
        );
        records[key].append(tenures[key], escrows[key], st);
        assertLe(st.escrow.length, ParLite.MAX_VEST_EPOCHS, "the escrow stays bounded");
        if (st.feeShares > 0) {
            minted[key][k] = st.feeShares;
            feeOf[key][k] = st.record.feePaid;
        }
        for (uint256 j; j < st.released.length; j++) {
            releasedOf[key][st.released[j].epoch] = st.released[j].shares;
        }
    }

    /// @dev Every replayed epoch settles on time: `endsAt` and every close's `at` are 0, inside any grace.
    function _epochState(uint256 k, Epoch memory e, uint8 vestEpochs) internal pure returns (EpochState memory) {
        return EpochState({
            index: uint32(k),
            startedAt: 0,
            endsAt: 0,
            rebalances: 0,
            curator: address(0xC0),
            pay: PayTerms({
                perfFeeBps: PERF_FEE_BPS, aumCapBase: 0, aumCapStep: 0, vestEpochs: vestEpochs, settlementGrace: 1 hours
            }),
            fees0: e.fees0,
            fees1: e.fees1
        });
    }

    /// Fee value still in escrow under `key` after epoch `k`: each tranche's fee times the share of it
    /// that survives.
    function _held(uint256 key, uint256 k) internal view returns (uint256 value) {
        Tranche[] storage live = escrows[key];
        for (uint256 j; j < live.length; j++) {
            if (live[j].epoch <= k) value += _feeFor(key, live[j].epoch, live[j].shares);
        }
    }

    /// Fee value released to the curator under `key` by the close of epoch `k`.
    function _releasedValue(uint256 key, uint256 k) internal view returns (uint256 value) {
        for (uint256 j; j <= k; j++) {
            value += _feeFor(key, j, releasedOf[key][j]);
        }
    }

    function _releasedAt(uint256 key, Settlement memory st) internal view returns (uint256 value) {
        for (uint256 j; j < st.released.length; j++) {
            value += _feeFor(key, st.released[j].epoch, st.released[j].shares);
        }
    }

    /// What the clawback took at close `k`: the fee paid so far, less what is held, released earlier or
    /// clawed back earlier.
    function _clawedBack(uint256 key, uint256 k, Escrow memory x) internal view returns (uint256 value) {
        uint256 paid;
        uint256 taken;
        for (uint256 j; j <= k; j++) {
            paid += feeOf[key][j];
            if (j < k) taken += x.clawedBack[j];
        }
        return paid - taken - _held(key, k) - _releasedValue(key, k);
    }

    /// `shares` of epoch `j`'s tranche at the fee per share it was paid at.
    function _feeFor(uint256 key, uint256 j, uint256 shares) internal view returns (uint256) {
        return minted[key][j] == 0 ? 0 : FullMath.mulDiv(feeOf[key][j], shares, minted[key][j]);
    }

    function _grossKey(uint256 i) internal view returns (uint256) {
        return vm.parseJsonUint(json, ".strategyCount") + i;
    }

    /// The week again under each vesting term: what the curator was paid, what they hold at the end
    /// (released or still in escrow) and what the clawback took, all in fee value at payment.
    function _sensitivity(uint256 i) internal returns (string memory out) {
        uint8[4] memory terms = [uint8(1), 2, 3, 7];
        string memory obj = string.concat("sensitivity-", vm.toString(i));
        for (uint256 t; t < terms.length; t++) {
            uint256 key = SENSITIVITY_KEY + i * 16 + terms[t];
            (uint256 paid, uint256 last) = _runTerm(i, key, terms[t]);
            string memory row = string.concat(obj, "-", vm.toString(terms[t]));
            uint256 kept = _held(key, last) + _releasedValue(key, last);
            vm.serializeUint(row, "paid", paid);
            vm.serializeUint(row, "kept", kept);
            vm.serializeUint(row, "released", _releasedValue(key, last));
            vm.serializeUint(row, "stillEscrowed", _held(key, last));
            out = vm.serializeString(obj, vm.toString(terms[t]), vm.serializeUint(row, "clawedBack", paid - kept));
        }
    }

    function _runTerm(uint256 i, uint256 key, uint8 term) internal returns (uint256 paid, uint256 last) {
        uint256 epochs = vm.parseJsonUint(json, ".epochCount");
        uint256 supply = seed;
        tenures[key].begin(escrows[key], HodlBasket({amount0: open0, amount1: open1, shares: seed}));
        for (uint256 k; k < epochs; k++) {
            Epoch memory e = _epoch(i, k);
            Settlement memory st = _settleEscrowed(key, k, e, Valuation.nav(e.holdings, e.close), supply, term);
            supply = supply + st.feeShares - st.burned;
            paid += st.record.feePaid;
        }
        return (paid, epochs - 1);
    }

    /// Charter's settlement before the relative high-water mark (7dd456f), restated for comparison. The
    /// basket re-bases to the vault's holdings at each epoch's open, the hurdle is the higher of a
    /// share-price high-water mark and that basket per share, and the mark moves to post-fee NAV per
    /// share on a payout. Roundings are the old `ParLite.settle`'s.
    function _payPerEpoch(Scheme memory x, uint256 k, uint256 epochBasket, uint256 nav) internal pure {
        uint256 navPerShare = FullMath.mulDiv(nav, WAD, x.supply);
        uint256 hurdle = Math.max(x.mark, FullMath.mulDivRoundingUp(epochBasket, WAD, x.supply));
        uint256 feePerShare = navPerShare > hurdle ? (navPerShare - hurdle) * PERF_FEE_BPS / 10_000 : 0;
        uint256 fee = FullMath.mulDiv(feePerShare, x.supply, WAD);
        uint256 shares;
        if (fee > 0 && feePerShare < navPerShare) shares = FullMath.mulDiv(fee, x.supply, nav - fee);
        if (shares > 0) x.mark = navPerShare - feePerShare;
        else fee = 0;
        _record(x, k, fee, shares);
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
    /// post-fee NAV per share, the rule the old per-epoch scheme's mark followed.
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

    function _serialize(string memory key, Escrow memory x) internal returns (string memory) {
        vm.serializeUint(key, "clawedBack", x.clawedBack);
        vm.serializeUint(key, "burnedShares", x.burnedShares);
        vm.serializeUint(key, "released", x.released);
        vm.serializeUint(key, "held", x.held);
        return vm.serializeUint(key, "mark", x.mark);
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
