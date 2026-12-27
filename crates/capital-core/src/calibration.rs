//! The tables the ranges are drawn from, measured on a house's own stored
//! prices and kept in the store's `calibration` table with their date and
//! number of cases (`capital calibrate`, and once a day by the app).
//!
//! * [`PriceBands`]: how far the price an item fetched one or three days
//!   later stood from the expected sale price ([`crate::pricing::expected_sale`]),
//!   by class: the horizon, the tier of its sales a day, and where today's
//!   price stands from its usual one (seven classes of `ln(today / usual)`).
//!   Bands from the errors of every item are honest on average and too
//!   narrow on the dear rows a plan picks; conditioned on that position
//!   they held 80 to 81 % on both, out of sample, on two houses. A class
//!   that fails its test on the house (more than 1 000 cases under 72 %)
//!   is "cannot be estimated"; a table whose coverage leaves 77 to 83 %,
//!   overall or on the dear rows, is not used at all. A week ahead is
//!   measured too and put through the same test, with a flag of its own
//!   that the table's does not ask ([`PriceBands::week_ships`]); two weeks
//!   ahead the same again, on a longer history and its own days
//!   ([`PriceBands::two_weeks_ships`]): only the stock for a raid week
//!   draws from them.
//! * [`PickBands`]: the price the plan's own past picks fetched over the
//!   price it counted on them, by size of the batch. Bands built from the
//!   errors of every item of a class were too wide on the batches a plan
//!   picks (86 to 94 % inside); built from the plan's own past choices they
//!   held 80 to 82 %. Used only when they hold 75 to 85 % on 200 picks or
//!   more of this house, tested day by day on the picks before.
//! * [`MarginPersistence`]: what a recipe that pays today still pays 1, 3,
//!   7 and 14 days later, as a share of today's profit (the recipes to buy:
//!   when they pay for themselves).
//!
//! Every threshold here is a convention fixed before looking at results
//! (the gates of the design), not an estimate.

use std::collections::{BTreeMap, HashMap};

pub mod own;
pub mod reliability;

use serde::{Deserialize, Serialize};

use crate::money::Copper;
use crate::outcome::{Evidence, Quantiles3};
use crate::ItemId;

/// Horizons of the price bands, in days: the ones every page draws from,
/// all of which must pass for the table to be used ([`PriceBands::ships`]).
pub const BAND_HORIZONS: [u32; 2] = [1, 3];
/// The week's horizon: measured with the others and put through the same
/// test, with a pass flag of its own ([`PriceBands::week_ships`]) that the
/// table's does not ask; only the stock for a raid week (sold five to
/// thirteen days on) draws from it.
pub const WEEK_HORIZON: u32 = 7;
/// Every horizon the price errors are measured at on the days of the
/// tables ([`crate::backtest::decisions::price_errors`]).
pub const MEASURED_HORIZONS: [u32; 3] = [1, 3, WEEK_HORIZON];
/// Two weeks ahead: the stock for a raid week sells from the reset to a
/// week after it, one to fourteen days from now. Measured as the week's,
/// with a pass flag of its own ([`PriceBands::two_weeks_ships`]), on errors
/// of its own taken from a longer history (a split of thirty days has no
/// decision day with two weeks after it in both halves): its out-of-sample
/// split is the same rule on its own decision days.
pub const TWO_WEEK_HORIZON: u32 = 14;
/// The horizons that are not the table's, each with its own flag.
pub const AHEAD_HORIZONS: [u32; 2] = [WEEK_HORIZON, TWO_WEEK_HORIZON];

/// Days of daily prices the band two weeks ahead needs before its own
/// split has a decision day to fit on, with `warmup` days before the first
/// decision day: its decision days run from `warmup` to `n - 15`, and the
/// first half needs one whose two weeks end where the second half starts,
/// so `n` at least three times the horizon plus the warmup (48 after a
/// warmup of 6).
pub const fn two_weeks_min_days(warmup: usize) -> usize {
    3 * TWO_WEEK_HORIZON as usize + warmup
}
/// Edges of the classes of `ln(today / usual)`: seven classes, and an
/// eighth for items without a usual price.
pub const REL_EDGES: [f64; 6] = [-0.5, -0.2, -0.05, 0.05, 0.2, 0.5];
/// The class of items with no usual price.
pub const REL_NONE: u8 = 7;
/// Any tier, any class: the pooled rows a sparse class falls back to.
pub const ANY: u8 = 255;
/// Cases a class needs before it is used on its own (else the pooled one).
pub const MIN_CLASS: u32 = 200;
/// Cases a whole table needs, per horizon.
pub const MIN_TABLE: u32 = 1_000;
/// The coverage of an 80 % band a price table must keep, overall and on
/// the dear rows, out of sample.
pub const PRICE_COVER: (f64, f64) = (0.77, 0.83);
/// A class with more than this many tested cases under [`CLASS_FLOOR`] is
/// "cannot be estimated".
pub const CLASS_FLOOR_CASES: u32 = 1_000;
pub const CLASS_FLOOR: f64 = 0.72;
/// Today's price this far over the usual one: what a plan's choice picks.
pub const DEAR: f64 = 1.25;
/// The coverage of the profit bands, tested on the plan's picks.
pub const PICK_COVER: (f64, f64) = (0.75, 0.85);
/// Picks a profit band needs.
pub const MIN_PICKS: u32 = 200;
/// Picks of a size class before it is used on its own.
pub const MIN_SIZE_CLASS: u32 = 60;
/// Edges of the size classes of a batch (its counted revenue): under 10 g,
/// 10 to 50 g, 50 g and more.
pub const SIZE_EDGES: [Copper; 2] = [100_000, 500_000];
/// Days after which a recipe's profit is compared with today's.
pub const PERSIST_DAYS: [u32; 4] = [1, 3, 7, 14];
/// Recipe-days a horizon of the persistence needs.
pub const MIN_PERSIST: u32 = 200;

/// The tier of an item's sales a day: 0 unknown, 1 under 1, 2 from 1 to
/// 10, 3 from 10 to 100, 4 over 100 ([`crate::backtest::liquidity_tier`]).
pub fn tier(sold_per_day: Option<f64>) -> u8 {
    match sold_per_day.filter(|s| s.is_finite() && *s >= 0.0) {
        None => 0,
        Some(s) if s < 1.0 => 1,
        Some(s) if s < 10.0 => 2,
        Some(s) if s < 100.0 => 3,
        Some(_) => 4,
    }
}

pub fn tier_name(t: u8) -> &'static str {
    match t {
        0 => "unknown",
        1 => "under 1/day",
        2 => "1-10/day",
        3 => "10-100/day",
        4 => "100+/day",
        _ => "any",
    }
}

/// The class of where today's price stands from the usual one.
pub fn rel_class(today: Copper, usual: Option<Copper>) -> u8 {
    match usual.filter(|u| *u > 0) {
        Some(u) if today > 0 => {
            let rel = (today as f64 / u as f64).ln();
            REL_EDGES.iter().filter(|e| rel > **e).count() as u8
        }
        _ => REL_NONE,
    }
}

pub fn rel_name(r: u8) -> String {
    match r {
        REL_NONE => "no usual price".into(),
        ANY => "any".into(),
        _ => {
            let lo = if r == 0 { "-inf".to_string() } else { format!("{:+.2}", REL_EDGES[r as usize - 1]) };
            let hi = if r as usize >= REL_EDGES.len() { "+inf".to_string() } else { format!("{:+.2}", REL_EDGES[r as usize]) };
            format!("({lo},{hi}]")
        }
    }
}

/// The horizon a sale `days` away is drawn at.
pub fn band_horizon(days: f64) -> u32 {
    if days.is_finite() && days > 2.0 { 3 } else { 1 }
}

/// Draws an item's own value toward a pooled one: `(n · own + n0 ·
/// prior) / (n + n0)`.
pub fn shrink_mean(own: f64, n: f64, prior: f64, n0: f64) -> f64 {
    let (n, n0) = (n.max(0.0), n0.max(0.0));
    if n + n0 <= 0.0 { prior } else { (n * own + n0 * prior) / (n + n0) }
}

/// A rate (events over exposure) drawn toward a prior rate worth `n0` of
/// exposure.
pub fn shrink_rate(events: f64, exposure: f64, prior: f64, n0: f64) -> f64 {
    let d = exposure.max(0.0) + n0.max(0.0);
    if d <= 0.0 { prior } else { (events.max(0.0) + n0.max(0.0) * prior) / d }
}

/// A chance (successes over trials) drawn toward a prior chance worth `n0`
/// trials, within 0 and 1.
pub fn shrink_prob(successes: f64, trials: f64, prior: f64, n0: f64) -> f64 {
    shrink_rate(successes, trials, prior.clamp(0.0, 1.0), n0).clamp(0.0, 1.0)
}

/// The `q` quantile of `v` (linear), sorting it.
pub fn quantile(v: &mut [f64], q: f64) -> f64 {
    v.sort_by(|a, b| a.total_cmp(b));
    match v.len() {
        0 => 0.0,
        1 => v[0],
        n => {
            let x = q.clamp(0.0, 1.0) * (n - 1) as f64;
            let i = x.floor() as usize;
            let j = (i + 1).min(n - 1);
            v[i] + (v[j] - v[i]) * (x - i as f64)
        }
    }
}

fn q3(v: &mut [f64]) -> Quantiles3 {
    let p10 = quantile(v, 0.10);
    let p50 = quantile(v, 0.50);
    let p90 = quantile(v, 0.90);
    Quantiles3::new(p10, p50, p90)
}

/// A row of the store's `calibration` table: key, value, cases.
#[derive(Clone, Debug, PartialEq)]
pub struct CalRow {
    pub key: String,
    pub value: f64,
    pub cases: i64,
}

fn row(key: String, value: f64, cases: u32) -> CalRow {
    CalRow { key, value, cases: i64::from(cases) }
}

fn rows_map<'a>(rows: &'a [CalRow], prefix: &str) -> HashMap<&'a str, (f64, i64)> {
    rows.iter().filter_map(|r| Some((r.key.strip_prefix(prefix)?, (r.value, r.cases)))).collect()
}

// --------------------------------------------------------------- price bands

/// One price error: an item on decision day `t`, `h` days ahead.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PriceError {
    pub t: usize,
    pub h: u32,
    pub tier: u8,
    pub rel: u8,
    /// The units on sale that day against the usual ones ([`offer_class`]).
    pub offer: u8,
    pub dear: bool,
    /// `ln(actual / expected sale)`.
    pub r: f64,
}

impl PriceError {
    pub fn class(&self) -> Class {
        Class { tier: self.tier, rel: self.rel, offer: self.offer }
    }
}

/// The classes a row counts in: its own, its position's over every tier,
/// the horizon's; the first two also with its units on sale.
fn pooled(r: &PriceError) -> [Option<ClassKey>; 5] {
    let of = |tier, rel, offer| ClassKey { h: r.h, tier, rel, offer };
    let known = r.offer != ANY;
    [
        Some(of(r.tier, r.rel, ANY)),
        Some(of(ANY, r.rel, ANY)),
        Some(of(ANY, ANY, ANY)),
        known.then(|| of(r.tier, r.rel, r.offer)),
        known.then(|| of(ANY, r.rel, r.offer)),
    ]
}

/// The class of a band. `offer`: the units on sale against the usual ones
/// ([`offer_class`]), kept only where it has [`MIN_CLASS`] cases of its own.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
pub struct ClassKey {
    pub h: u32,
    pub tier: u8,
    pub rel: u8,
    #[serde(default = "any")]
    pub offer: u8,
}

fn any() -> u8 {
    ANY
}

/// What an item's price is drawn from: the tier of its sales a day
/// ([`tier`]), where its price stands ([`rel_class`]) and what is on sale
/// ([`offer_class`]).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Class {
    pub tier: u8,
    pub rel: u8,
    pub offer: u8,
}

/// The class of the units on sale: fewer than usual, as many, more
/// ([`crate::moves::Offer`]); [`ANY`] when the usual ones are not known.
pub fn offer_class(offer: Option<crate::moves::Offer>) -> u8 {
    offer.map_or(ANY, |o| o as u8)
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct BandClass {
    /// P10, P50, P90 of `ln(actual / expected sale)`.
    pub q: Quantiles3,
    pub cases: u32,
    /// Coverage of its 80 % band out of sample, and the cases tested.
    pub coverage: Option<f64>,
    pub tested: u32,
}

impl BandClass {
    /// Whether the class passed its test (or was not tested on enough
    /// cases to fail it).
    pub fn estimable(&self) -> bool {
        !(self.tested > CLASS_FLOOR_CASES && self.coverage.is_some_and(|c| c < CLASS_FLOOR))
    }
}

/// How an 80 % price band held out of sample, at one horizon.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct BandCoverage {
    pub h: u32,
    pub cases: u32,
    pub coverage: f64,
    pub below: f64,
    pub dear_cases: u32,
    pub dear_coverage: f64,
    pub dear_below: f64,
    /// Median width of the band, as a factor (P90 over P10 of the price).
    pub width: f64,
    pub dear_width: f64,
    /// 95 % intervals of the two coverages, resampling the test days.
    #[serde(default)]
    pub ci: (f64, f64),
    #[serde(default)]
    pub dear_ci: (f64, f64),
}

/// The price bands of a house ([module docs](self)).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct PriceBands {
    pub classes: BTreeMap<ClassKey, BandClass>,
    /// The out-of-sample test, per horizon.
    pub test: Vec<BandCoverage>,
    /// Per class tested: (class, cases, coverage), the weakest first.
    pub class_test: Vec<(ClassKey, u32, f64)>,
    /// Whether the table passed its test on this house at one and three
    /// days: only then are its ranges shown.
    pub ships: bool,
    /// Whether the week's horizon passed the same test, on its own
    /// ([`WEEK_HORIZON`]): only the stock for a raid week reads it.
    #[serde(default)]
    pub week_ships: bool,
    /// The same two weeks ahead ([`TWO_WEEK_HORIZON`]).
    #[serde(default)]
    pub two_weeks_ships: bool,
    /// Share of an error's variance common to every item of the same day.
    pub rho: f64,
    pub cases: u32,
}

impl PriceBands {
    /// Quantiles per class from `rows` (each row also counts in its pooled
    /// classes).
    pub fn fit(rows: &[PriceError]) -> PriceBands {
        let mut by: BTreeMap<ClassKey, Vec<f64>> = BTreeMap::new();
        for r in rows {
            for k in pooled(r).into_iter().flatten() {
                by.entry(k).or_default().push(r.r);
            }
        }
        by.retain(|k, v| k.offer == ANY || v.len() >= MIN_CLASS as usize);
        let classes = by.into_iter().map(|(k, mut v)| (k, BandClass { q: q3(&mut v), cases: v.len() as u32, coverage: None, tested: 0 })).collect();
        // The table's cases are those of the horizons it ships on.
        let cases = rows.iter().filter(|r| BAND_HORIZONS.contains(&r.h)).count() as u32;
        PriceBands { classes, rho: common_share(rows), cases, ..Default::default() }
    }

    /// The class a row falls in: its own when it has the cases, else its
    /// position's over every tier, else the horizon's; each first with the
    /// units on sale, when they are known.
    pub fn class_for(&self, h: u32, class: Class) -> Option<(ClassKey, &BandClass)> {
        let Class { tier, rel, offer } = class;
        if offer != ANY {
            let own = [ClassKey { h, tier, rel, offer }, ClassKey { h, tier: ANY, rel, offer }];
            if let Some(found) = own.iter().find_map(|k| self.classes.get(k).filter(|c| c.cases >= MIN_CLASS && c.estimable()).map(|c| (*k, c))) {
                return Some(found);
            }
        }
        let keys = [ClassKey { h, tier, rel, offer: ANY }, ClassKey { h, tier: ANY, rel, offer: ANY }, ClassKey { h, tier: ANY, rel: ANY, offer: ANY }];
        keys.iter().find_map(|k| self.classes.get(k).filter(|c| c.cases >= MIN_CLASS || k.rel == ANY && c.cases >= MIN_TABLE).map(|c| (*k, c)))
    }

    /// The band a sale is drawn from, or why there is none: the table did
    /// not pass ("first estimate"), the class failed its own test ("cannot
    /// be estimated").
    pub fn band(&self, days: f64, class: Class) -> Result<(Quantiles3, u32), Evidence> {
        if !self.ships {
            return Err(Evidence::FirstEstimate);
        }
        self.band_at(band_horizon(days), class)
    }

    /// The band of a sale a week away ([`WEEK_HORIZON`]), or why there is
    /// none: the week's test not passed (or not made), the class failed.
    pub fn week_band(&self, class: Class) -> Result<(Quantiles3, u32), Evidence> {
        self.ahead_band(WEEK_HORIZON, class)
    }

    /// The same two weeks away ([`TWO_WEEK_HORIZON`]).
    pub fn two_weeks_band(&self, class: Class) -> Result<(Quantiles3, u32), Evidence> {
        self.ahead_band(TWO_WEEK_HORIZON, class)
    }

    /// The band at one of [`AHEAD_HORIZONS`], on its own flag; at any
    /// other horizon, none.
    pub fn ahead_band(&self, h: u32, class: Class) -> Result<(Quantiles3, u32), Evidence> {
        if !self.ahead_ships(h) {
            return Err(Evidence::FirstEstimate);
        }
        self.band_at(h, class)
    }

    /// Whether one of [`AHEAD_HORIZONS`] passed its own test.
    pub fn ahead_ships(&self, h: u32) -> bool {
        match h {
            WEEK_HORIZON => self.week_ships,
            TWO_WEEK_HORIZON => self.two_weeks_ships,
            _ => false,
        }
    }

    /// The test at a horizon, when it was made.
    pub fn test_at(&self, h: u32) -> Option<&BandCoverage> {
        self.test.iter().find(|t| t.h == h)
    }

    /// The week's test, when it was made.
    pub fn week_test(&self) -> Option<&BandCoverage> {
        self.test_at(WEEK_HORIZON)
    }

    /// The two weeks' test, when it was made.
    pub fn two_weeks_test(&self) -> Option<&BandCoverage> {
        self.test_at(TWO_WEEK_HORIZON)
    }

    /// Where the week's band stands: `passed`; `failed` (tested on enough
    /// cases, outside the coverage asked); `not_measured` (no test, or too
    /// few cases for one).
    pub fn week_state(&self) -> &'static str {
        self.ahead_state(WEEK_HORIZON)
    }

    /// The same two weeks ahead.
    pub fn two_weeks_state(&self) -> &'static str {
        self.ahead_state(TWO_WEEK_HORIZON)
    }

    /// [`PriceBands::week_state`] at one of [`AHEAD_HORIZONS`].
    pub fn ahead_state(&self, h: u32) -> &'static str {
        if self.ahead_ships(h) {
            "passed"
        } else if self.test_at(h).is_some_and(|t| t.cases >= MIN_TABLE) {
            "failed"
        } else {
            "not_measured"
        }
    }

    fn band_at(&self, h: u32, class: Class) -> Result<(Quantiles3, u32), Evidence> {
        let Class { tier, rel, .. } = class;
        let Some((_, found)) = self.class_for(h, class) else { return Err(Evidence::FirstEstimate) };
        // A class whose own rows failed is not rescued by its pool.
        let own = ClassKey { h, tier, rel, offer: ANY };
        let pooled = ClassKey { h, tier: ANY, rel, offer: ANY };
        if !found.estimable() || [own, pooled].iter().any(|k| self.classes.get(k).is_some_and(|c| !c.estimable())) {
            return Err(Evidence::CannotEstimate);
        }
        Ok((found.q, found.cases))
    }

    /// The out-of-sample test: classes fitted on the decision days of the
    /// first half (whose targets fall before the second half starts),
    /// scored on the second. Fills [`PriceBands::test`], each class's
    /// coverage and whether the table ships. The two weeks' errors have
    /// decision days of their own ([`TWO_WEEK_HORIZON`]): the same split
    /// on those days.
    pub fn test_split(rows: &[PriceError]) -> PriceBands {
        let mut out = PriceBands::fit(rows);
        if rows.is_empty() {
            return out;
        }
        let own_days = |h: u32| h == TWO_WEEK_HORIZON;
        let cut_of = |long: bool| {
            let days = || rows.iter().filter(|r| own_days(r.h) == long).map(|r| r.t);
            let (first, last) = (days().min().unwrap_or(0), days().max().unwrap_or(0));
            first + (last - first).div_ceil(2)
        };
        let cuts = [cut_of(false), cut_of(true)];
        let cut = |r: &PriceError| cuts[usize::from(own_days(r.h))];
        let train: Vec<PriceError> = rows.iter().copied().filter(|r| r.t + r.h as usize <= cut(r)).collect();
        let test: Vec<&PriceError> = rows.iter().filter(|r| r.t >= cut(r)).collect();
        let fitted = PriceBands::fit(&train);
        let mut per_class: BTreeMap<ClassKey, (u32, u32)> = BTreeMap::new();
        let mut per_h: BTreeMap<u32, (BandCoverage, Vec<f64>, Vec<f64>)> = BTreeMap::new();
        // Per horizon and day: (cases, inside) of all rows and of the dear.
        let mut by_day: BTreeMap<(u32, usize), [(u32, u32); 2]> = BTreeMap::new();
        for r in test {
            let Some((_, c)) = fitted.class_for(r.h, r.class()) else { continue };
            let inside = c.q.p10 <= r.r && r.r <= c.q.p90;
            let below = r.r < c.q.p10;
            let d = by_day.entry((r.h, r.t)).or_default();
            d[0].0 += 1;
            d[0].1 += u32::from(inside);
            if r.dear {
                d[1].0 += 1;
                d[1].1 += u32::from(inside);
            }
            for k in pooled(r).into_iter().flatten() {
                let e = per_class.entry(k).or_default();
                e.0 += 1;
                e.1 += u32::from(inside);
            }
            let e = per_h.entry(r.h).or_insert_with(|| (BandCoverage { h: r.h, ..Default::default() }, Vec::new(), Vec::new()));
            e.0.cases += 1;
            e.0.coverage += f64::from(u8::from(inside));
            e.0.below += f64::from(u8::from(below));
            e.1.push((c.q.p90 - c.q.p10).exp());
            if r.dear {
                e.0.dear_cases += 1;
                e.0.dear_coverage += f64::from(u8::from(inside));
                e.0.dear_below += f64::from(u8::from(below));
                e.2.push((c.q.p90 - c.q.p10).exp());
            }
        }
        for (k, (n, inside)) in &per_class {
            if let Some(c) = out.classes.get_mut(k) {
                c.tested = *n;
                c.coverage = Some(f64::from(*inside) / f64::from((*n).max(1)));
            }
        }
        // (The classes of the horizons the table ships on: the week's have
        // their coverage, read by its own band.)
        out.class_test = per_class.iter().filter(|(k, _)| BAND_HORIZONS.contains(&k.h)).map(|(k, (n, i))| (*k, *n, f64::from(*i) / f64::from((*n).max(1)))).collect();
        out.class_test.sort_by(|a, b| a.2.total_cmp(&b.2).then(a.0.cmp(&b.0)));
        out.test = per_h
            .into_values()
            .map(|(mut c, mut w, mut dw)| {
                let n = f64::from(c.cases.max(1));
                let nd = f64::from(c.dear_cases.max(1));
                c.coverage /= n;
                c.below /= n;
                c.dear_coverage /= nd;
                c.dear_below /= nd;
                c.width = quantile(&mut w, 0.5);
                c.dear_width = quantile(&mut dw, 0.5);
                let days: Vec<&[(u32, u32); 2]> = by_day.range((c.h, 0)..=(c.h, usize::MAX)).map(|(_, v)| v).collect();
                c.ci = day_block_ci(&days.iter().map(|d| d[0]).collect::<Vec<_>>());
                c.dear_ci = day_block_ci(&days.iter().map(|d| d[1]).collect::<Vec<_>>());
                c
            })
            .collect();
        out.ships = out.passes();
        out.week_ships = out.passes_at(WEEK_HORIZON);
        out.two_weeks_ships = out.passes_at(TWO_WEEK_HORIZON);
        out
    }

    /// The gate: at one and three days, 80 % bands holding 77 to 83 % of
    /// the prices out of sample, overall and on the dear rows, on enough
    /// cases. (The week's and the two weeks' horizons have the same gate,
    /// each on its own.)
    pub fn passes(&self) -> bool {
        BAND_HORIZONS.iter().all(|h| self.passes_at(*h))
    }

    /// The gate at one horizon.
    pub fn passes_at(&self, h: u32) -> bool {
        let ok = |c: f64| (PRICE_COVER.0..=PRICE_COVER.1).contains(&c);
        self.test.iter().any(|t| t.h == h && t.cases >= MIN_TABLE && ok(t.coverage) && (t.dear_cases < MIN_CLASS || ok(t.dear_coverage)))
    }

    /// The table as `calibration` rows under `prefix`.
    pub fn to_rows(&self, prefix: &str) -> Vec<CalRow> {
        let mut out = vec![row(format!("{prefix}ships"), f64::from(u8::from(self.ships)), self.cases), row(format!("{prefix}rho"), self.rho, self.cases)];
        if let Some(t) = self.week_test() {
            out.push(row(format!("{prefix}week_ships"), f64::from(u8::from(self.week_ships)), t.cases));
        }
        if let Some(t) = self.two_weeks_test() {
            out.push(row(format!("{prefix}two_weeks_ships"), f64::from(u8::from(self.two_weeks_ships)), t.cases));
        }
        for t in &self.test {
            out.push(row(format!("{prefix}cover:{}", t.h), t.coverage, t.cases));
            out.push(row(format!("{prefix}dear:{}", t.h), t.dear_coverage, t.dear_cases));
        }
        for (k, c) in &self.classes {
            let base = if k.offer == ANY { format!("{prefix}{}:{}:{}:", k.h, k.tier, k.rel) } else { format!("{prefix}{}:{}:{}:{}:", k.h, k.tier, k.rel, k.offer) };
            out.push(row(format!("{base}p10"), c.q.p10, c.cases));
            out.push(row(format!("{base}p50"), c.q.p50, c.cases));
            out.push(row(format!("{base}p90"), c.q.p90, c.cases));
            if let Some(cov) = c.coverage {
                out.push(row(format!("{base}cov"), cov, c.tested));
            }
        }
        out
    }

    /// The table back from its `calibration` rows (those of one run).
    pub fn from_rows(rows: &[CalRow], prefix: &str) -> Option<PriceBands> {
        let m = rows_map(rows, prefix);
        let (ships, cases) = *m.get("ships")?;
        let mut out = PriceBands {
            ships: ships > 0.5,
            week_ships: m.get("week_ships").is_some_and(|w| w.0 > 0.5),
            two_weeks_ships: m.get("two_weeks_ships").is_some_and(|w| w.0 > 0.5),
            cases: cases.max(0) as u32,
            rho: m.get("rho").map_or(0.0, |r| r.0),
            ..Default::default()
        };
        for h in MEASURED_HORIZONS.into_iter().chain([TWO_WEEK_HORIZON]) {
            if let (Some(c), Some(d)) = (m.get(format!("cover:{h}").as_str()), m.get(format!("dear:{h}").as_str())) {
                out.test.push(BandCoverage { h, cases: c.1.max(0) as u32, coverage: c.0, dear_cases: d.1.max(0) as u32, dear_coverage: d.0, ..Default::default() });
            }
        }
        for (k, (v, n)) in &m {
            let parts: Vec<&str> = k.split(':').collect();
            // (Four parts: any units on sale, as every table had it before.)
            if !matches!(parts.len(), 4 | 5) || parts[parts.len() - 1] != "p50" {
                continue;
            }
            let (Ok(h), Ok(tier), Ok(rel)) = (parts[0].parse::<u32>(), parts[1].parse::<u8>(), parts[2].parse::<u8>()) else { continue };
            let Some(offer) = (if parts.len() == 5 { parts[3].parse::<u8>().ok() } else { Some(ANY) }) else { continue };
            let base = k.strip_suffix("p50").unwrap_or(k);
            let (Some(p10), Some(p90)) = (m.get(format!("{base}p10").as_str()), m.get(format!("{base}p90").as_str())) else { continue };
            let cov = m.get(format!("{base}cov").as_str());
            out.classes.insert(
                ClassKey { h, tier, rel, offer },
                BandClass { q: Quantiles3::new(p10.0, *v, p90.0), cases: (*n).max(0) as u32, coverage: cov.map(|c| c.0), tested: cov.map_or(0, |c| c.1.max(0) as u32) },
            );
        }
        Some(out)
    }
}

/// The share of the variance of the errors common to the items of a day
/// (between days over the total), winsorised at 1 and 99 %.
fn common_share(rows: &[PriceError]) -> f64 {
    let mut all: Vec<f64> = rows.iter().filter(|r| r.h == 1).map(|r| r.r).collect();
    if all.len() < 100 {
        return 0.0;
    }
    let lo = quantile(&mut all, 0.01);
    let hi = quantile(&mut all, 0.99);
    let mut by: BTreeMap<usize, Vec<f64>> = BTreeMap::new();
    for r in rows.iter().filter(|r| r.h == 1) {
        by.entry(r.t).or_default().push(r.r.clamp(lo, hi));
    }
    icc(&by.into_values().collect::<Vec<_>>())
}

/// 95 % interval of a coverage, resampling whole days (`(cases, inside)`
/// per day): the cases of a day are not independent of each other.
pub fn day_block_ci(days: &[(u32, u32)]) -> (f64, f64) {
    let days: Vec<(u32, u32)> = days.iter().copied().filter(|d| d.0 > 0).collect();
    if days.is_empty() {
        return (0.0, 0.0);
    }
    let mut seed: u64 = 0x2545_f491_4f6c_dd1d;
    let mut next = || {
        seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        ((seed >> 33) as usize) % days.len()
    };
    let mut v: Vec<f64> = (0..2_000)
        .map(|_| {
            let (mut n, mut k) = (0u64, 0u64);
            for _ in 0..days.len() {
                let d = days[next()];
                n += u64::from(d.0);
                k += u64::from(d.1);
            }
            k as f64 / n.max(1) as f64
        })
        .collect();
    (quantile(&mut v, 0.025), quantile(&mut v, 0.975))
}

/// The share of the variance between groups (one-way, method of moments),
/// within 0 and 0.5.
pub fn icc(groups: &[Vec<f64>]) -> f64 {
    let groups: Vec<&Vec<f64>> = groups.iter().filter(|g| g.len() >= 2).collect();
    let n: usize = groups.iter().map(|g| g.len()).sum();
    let k = groups.len();
    if k < 3 || n <= k {
        return 0.0;
    }
    let mean_of = |g: &[f64]| g.iter().sum::<f64>() / g.len() as f64;
    let grand = groups.iter().map(|g| g.iter().sum::<f64>()).sum::<f64>() / n as f64;
    let ssb: f64 = groups.iter().map(|g| g.len() as f64 * (mean_of(g) - grand).powi(2)).sum();
    let ssw: f64 = groups.iter().map(|g| {
        let m = mean_of(g);
        g.iter().map(|x| (x - m).powi(2)).sum::<f64>()
    }).sum();
    let msb = ssb / (k - 1) as f64;
    let msw = ssw / (n - k) as f64;
    let n0 = (n as f64 - groups.iter().map(|g| (g.len() as f64).powi(2)).sum::<f64>() / n as f64) / (k - 1) as f64;
    let denom = msb + (n0 - 1.0) * msw;
    if denom <= 0.0 { 0.0 } else { ((msb - msw) / denom).clamp(0.0, 0.5) }
}

// ---------------------------------------------------------------- pick bands

/// A batch the plan picked on a past day, scored on the day after.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Pick {
    pub day: usize,
    pub budget: Copper,
    pub product: ItemId,
    /// The unit price the plan counted (today's, held to the usual
    /// ceiling) and the units made.
    pub counted: Copper,
    pub units: f64,
    /// Gold the batch cost (materials), and the deposits it expected to
    /// lose; what it expected to earn.
    pub cost: Copper,
    pub deposits: Copper,
    pub expected: Copper,
    /// The market value of the day after (`None`: no price then).
    pub next: Option<Copper>,
    /// The cut of the house (basis points).
    pub cut_bps: u32,
}

impl Pick {
    /// The counted revenue of the batch, before the cut.
    pub fn revenue(&self) -> f64 {
        self.counted as f64 * self.units
    }

    /// What the batch earned with every unit sold at `unit`.
    pub fn profit_at(&self, unit: f64) -> f64 {
        self.units * unit * (1.0 - f64::from(self.cut_bps) / 10_000.0) - self.cost as f64 - self.deposits as f64
    }

    /// What it earned on the day after, in a reading: `market` (the market
    /// value of that day) or `asked` (never over the price asked).
    pub fn realised(&self, asked: bool) -> Option<f64> {
        let next = self.next? as f64;
        Some(self.profit_at(if asked { next.min(self.counted as f64) } else { next }))
    }

    /// `ln(fetched / counted)` in a reading.
    pub fn log_ratio(&self, asked: bool) -> Option<f64> {
        let next = self.next? as f64;
        let got = if asked { next.min(self.counted as f64) } else { next };
        (got > 0.0 && self.counted > 0).then(|| (got / self.counted as f64).ln())
    }
}

/// The size class of a batch by its counted revenue (copper).
pub fn size_class(revenue: f64) -> usize {
    SIZE_EDGES.iter().filter(|e| revenue >= **e as f64).count()
}

/// How the profit bands held, tested day by day on the picks before.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct PickTest {
    pub asked: bool,
    pub tested: u32,
    pub inside: u32,
    pub below: u32,
    pub above: u32,
    /// Whole plans (one a day and budget): inside their range, below it.
    pub plan_days: u32,
    pub plan_inside: u32,
    pub plan_below: u32,
    /// 95 % interval of the coverage, resampling the days.
    #[serde(default)]
    pub ci: (f64, f64),
}

impl PickTest {
    pub fn coverage(&self) -> f64 {
        f64::from(self.inside) / f64::from(self.tested.max(1))
    }

    pub fn passes(&self) -> bool {
        self.tested >= MIN_PICKS && (PICK_COVER.0..=PICK_COVER.1).contains(&self.coverage())
    }
}

/// The profit bands of the crafts ([module docs](self)): `ln(fetched /
/// counted)` of the plan's past picks. A scenario draws one past day for
/// all its batches (that day's median: what the prices of a day had in
/// common, the run-up to a raid included) and each batch its own part
/// within the day, by size class: the plan's range keeps what its batches
/// share (§6.3 of the design: block resampling of days).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct PickBands {
    /// Which reading the ratios are taken in: `false` market, `true`
    /// asked (never over the price asked).
    pub asked: bool,
    /// Per size class: a pick's ratio within its day (the day's median
    /// taken off), and the picks behind it.
    pub classes: Vec<(Quantiles3, u32)>,
    /// The ratio of every pick, the day included (a lot's band at a
    /// glance), and its part within the day over every size.
    pub pooled: Quantiles3,
    pub within: Quantiles3,
    /// The median ratio of the picks of each past day (and budget).
    pub days: Vec<f64>,
    pub cases: u32,
    /// Share of the variance common to the picks of a day.
    pub rho: f64,
    pub test: PickTest,
    pub ships: bool,
}

/// Picks a day needs for its own median.
const DAY_PICKS: usize = 3;

fn median_of(v: &mut [f64]) -> f64 {
    quantile(v, 0.5)
}

impl PickBands {
    pub fn fit(picks: &[&Pick], asked: bool) -> PickBands {
        let mut all = Vec::new();
        let mut by_day: BTreeMap<(usize, Copper), Vec<(f64, usize)>> = BTreeMap::new();
        for p in picks {
            let Some(r) = p.log_ratio(asked) else { continue };
            all.push(r);
            by_day.entry((p.day, p.budget)).or_default().push((r, size_class(p.revenue())));
        }
        let pooled = q3(&mut all.clone());
        let center = median_of(&mut all.clone());
        let n = all.len() as u32;
        // Each pick's part within its day, by size class.
        let mut days = Vec::new();
        let mut by_size: Vec<Vec<f64>> = vec![Vec::new(); SIZE_EDGES.len() + 1];
        let mut within = Vec::new();
        for list in by_day.values() {
            let mut v: Vec<f64> = list.iter().map(|x| x.0).collect();
            let m = if v.len() >= DAY_PICKS { median_of(&mut v) } else { center };
            if v.len() >= DAY_PICKS {
                days.push(m);
            }
            for (r, k) in list {
                by_size[*k].push(r - m);
                within.push(r - m);
            }
        }
        let inner = q3(&mut within);
        // A thin class is drawn toward the pool, by its cases.
        let classes = by_size
            .into_iter()
            .map(|mut v| {
                let k = v.len() as f64;
                if v.is_empty() {
                    return (inner, 0);
                }
                let own = q3(&mut v);
                let w = |a: f64, b: f64| shrink_mean(a, k, b, f64::from(MIN_SIZE_CLASS));
                (Quantiles3::new(w(own.p10, inner.p10), w(own.p50, inner.p50), w(own.p90, inner.p90)), v.len() as u32)
            })
            .collect();
        let groups: Vec<Vec<f64>> = by_day.into_values().map(|l| l.into_iter().map(|x| x.0).collect()).collect();
        PickBands { asked, classes, pooled, within: inner, days, cases: n, rho: icc(&groups), test: PickTest { asked, ..Default::default() }, ships: false }
    }

    /// The bands tuned on the player's own results
    /// ([`own`](self::own)): every ratio moved by `psi` (the price the
    /// player is paid over the one counted, in logs) and the spread around
    /// the median stretched `s` times (the width that brings the player's
    /// closed batches back to eight in ten). `psi = 0, s = 1`: the same.
    pub fn tuned(&self, psi: f64, s: f64) -> PickBands {
        let s = if s.is_finite() && s > 0.0 { s } else { 1.0 };
        let psi = if psi.is_finite() { psi } else { 0.0 };
        if s == 1.0 && psi == 0.0 {
            return self.clone();
        }
        let stretch = |q: Quantiles3| Quantiles3::new(q.p50 + s * (q.p10 - q.p50) + psi, q.p50 + psi, q.p50 + s * (q.p90 - q.p50) + psi);
        // The days' medians: their spread around their own median too
        // (what the batches of a day share).
        let mut days = self.days.clone();
        let center = if days.is_empty() { 0.0 } else { quantile(&mut days.clone(), 0.5) };
        for d in days.iter_mut() {
            *d = center + s * (*d - center);
        }
        // The within-day classes carry no centre of their own (the day's
        // median holds it): stretched only; ψ moves the days.
        let within = |q: Quantiles3| Quantiles3::new(q.p50 + s * (q.p10 - q.p50), q.p50, q.p50 + s * (q.p90 - q.p50));
        let days = if days.is_empty() { days } else { days.into_iter().map(|d| d + psi).collect() };
        PickBands {
            classes: self.classes.iter().map(|(q, n)| (within(*q), *n)).collect(),
            pooled: stretch(self.pooled),
            within: within(self.within),
            days,
            ..self.clone()
        }
    }

    /// The within-day part of a batch's ratio: its size class's (every
    /// size's when the class has no picks).
    pub fn class(&self, revenue: f64) -> Quantiles3 {
        self.classes.get(size_class(revenue)).filter(|c| c.1 > 0).map_or(self.within, |c| c.0)
    }

    /// The log ratio of a batch of `revenue` in scenario `s`, at its own
    /// standard normal draw `z`: the scenario's day, and its part within.
    pub fn draw(&self, s: usize, z: f64, revenue: f64, draws: &crate::outcome::Draws) -> f64 {
        if self.days.is_empty() {
            return self.pooled.at_z(z);
        }
        self.days[draws.pick(s, self.days.len())] + self.class(revenue).at_z(z)
    }

    /// The band of one batch's log ratio (P10, P90), from the draws.
    pub fn lot_band(&self, revenue: f64, key: u64, draws: &crate::outcome::Draws) -> (f64, f64) {
        let mut v: Vec<f64> = (0..draws.scenarios).map(|s| self.draw(s, draws.z(s, key), revenue, draws)).collect();
        (quantile(&mut v, 0.1), quantile(&mut v, 0.9))
    }

    /// The day-by-day test: each day's picks get the bands of the picks of
    /// the days before (four days and 60 picks at least), batch by batch
    /// and as a whole plan per budget.
    pub fn walk_forward(picks: &[Pick], asked: bool) -> PickTest {
        let mut t = PickTest { asked, ..Default::default() };
        let mut per_day: Vec<(u32, u32)> = Vec::new();
        let mut days: Vec<usize> = picks.iter().map(|p| p.day).collect();
        days.sort_unstable();
        days.dedup();
        for &d in &days {
            // A pick is scored on the day after it: known by day `d` when it
            // was made before.
            let past: Vec<&Pick> = picks.iter().filter(|p| p.day < d && p.next.is_some()).collect();
            let past_days = past.iter().map(|p| p.day).collect::<std::collections::BTreeSet<_>>().len();
            if past_days < 4 || past.len() < 60 {
                continue;
            }
            let bands = PickBands::fit(&past, asked);
            let draws = crate::outcome::Draws::new(crate::outcome::SCENARIOS, 0x5eed ^ d as u64, 0.0);
            let mut by_budget: BTreeMap<Copper, (Vec<&Pick>, f64)> = BTreeMap::new();
            let before = (t.tested, t.inside);
            for p in picks.iter().filter(|p| p.day == d) {
                let Some(real) = p.realised(asked) else { continue };
                let (l10, l90) = bands.lot_band(p.revenue(), crate::outcome::key(p.product, 1), &draws);
                let lo = p.profit_at(p.counted as f64 * l10.exp());
                let hi = p.profit_at(p.counted as f64 * l90.exp());
                t.tested += 1;
                if real < lo - 0.5 {
                    t.below += 1;
                } else if real > hi + 0.5 {
                    t.above += 1;
                } else {
                    t.inside += 1;
                }
                let e = by_budget.entry(p.budget).or_default();
                e.0.push(p);
                e.1 += real;
            }
            per_day.push((t.tested - before.0, t.inside - before.1));
            for (list, real) in by_budget.into_values() {
                let s = bands.plan_sample(&list, &draws);
                let lo = s.quantile(0.1);
                let hi = s.quantile(0.9);
                t.plan_days += 1;
                t.plan_inside += u32::from(lo - 0.5 <= real && real <= hi + 0.5);
                t.plan_below += u32::from(real < lo - 0.5);
            }
        }
        t.ci = day_block_ci(&per_day);
        t
    }

    /// The sample of a plan of picks: one day per scenario for all, each
    /// pick its own part within it.
    pub fn plan_sample(&self, picks: &[&Pick], draws: &crate::outcome::Draws) -> crate::outcome::Sample {
        let mut s = crate::outcome::Sample::zeros(draws.scenarios);
        for p in picks {
            let key = crate::outcome::key(p.product, 1);
            for (i, v) in s.0.iter_mut().enumerate() {
                *v += p.profit_at(p.counted as f64 * self.draw(i, draws.z(i, key), p.revenue(), draws).exp());
            }
        }
        s
    }

    /// Fits on every pick and tests day by day, in a reading; ships when
    /// the test passes.
    pub fn measure(picks: &[Pick], asked: bool) -> PickBands {
        let all: Vec<&Pick> = picks.iter().filter(|p| p.next.is_some()).collect();
        let mut b = PickBands::fit(&all, asked);
        b.test = PickBands::walk_forward(picks, asked);
        b.ships = b.test.passes() && b.cases >= MIN_PICKS;
        b
    }

    pub fn to_rows(&self, prefix: &str) -> Vec<CalRow> {
        let t = &self.test;
        let mut out = vec![
            row(format!("{prefix}ships"), f64::from(u8::from(self.ships)), self.cases),
            row(format!("{prefix}asked"), f64::from(u8::from(self.asked)), self.cases),
            row(format!("{prefix}rho"), self.rho, self.cases),
            row(format!("{prefix}cover"), t.coverage(), t.tested),
            row(format!("{prefix}plan_inside"), f64::from(t.plan_inside), t.plan_days),
            row(format!("{prefix}all:p10"), self.pooled.p10, self.cases),
            row(format!("{prefix}all:p50"), self.pooled.p50, self.cases),
            row(format!("{prefix}all:p90"), self.pooled.p90, self.cases),
            row(format!("{prefix}in:p10"), self.within.p10, self.cases),
            row(format!("{prefix}in:p50"), self.within.p50, self.cases),
            row(format!("{prefix}in:p90"), self.within.p90, self.cases),
        ];
        for (i, (q, n)) in self.classes.iter().enumerate() {
            out.push(row(format!("{prefix}{i}:p10"), q.p10, *n));
            out.push(row(format!("{prefix}{i}:p50"), q.p50, *n));
            out.push(row(format!("{prefix}{i}:p90"), q.p90, *n));
        }
        for (i, d) in self.days.iter().enumerate() {
            out.push(row(format!("{prefix}day:{i:03}"), *d, 1));
        }
        out
    }

    pub fn from_rows(rows: &[CalRow], prefix: &str) -> Option<PickBands> {
        let m = rows_map(rows, prefix);
        let (ships, cases) = *m.get("ships")?;
        let get = |k: &str| m.get(k).copied();
        let q = |k: &str| Some(Quantiles3::new(get(&format!("{k}:p10"))?.0, get(&format!("{k}:p50"))?.0, get(&format!("{k}:p90"))?.0));
        let pooled = q("all")?;
        let within = q("in").unwrap_or(pooled);
        let classes = (0..=SIZE_EDGES.len()).map(|i| (q(&i.to_string()).unwrap_or(within), get(&format!("{i}:p50")).map_or(0, |c| c.1.max(0) as u32))).collect();
        let mut days: Vec<(&str, f64)> = m.iter().filter_map(|(k, v)| Some((k.strip_prefix("day:")?, v.0))).collect();
        days.sort_by(|a, b| a.0.cmp(b.0));
        let cover = get("cover").unwrap_or((0.0, 0));
        let plan = get("plan_inside").unwrap_or((0.0, 0));
        let asked = get("asked").is_some_and(|a| a.0 > 0.5);
        let tested = cover.1.max(0) as u32;
        Some(PickBands {
            asked,
            classes,
            pooled,
            within,
            days: days.into_iter().map(|d| d.1).collect(),
            cases: cases.max(0) as u32,
            rho: get("rho").map_or(0.0, |r| r.0),
            test: PickTest {
                asked,
                tested,
                inside: (cover.0 * f64::from(tested)).round() as u32,
                plan_days: plan.1.max(0) as u32,
                plan_inside: plan.0.round() as u32,
                ..Default::default()
            },
            ships: ships > 0.5,
        })
    }
}

// ------------------------------------------------------- margin persistence

/// What a recipe that paid on one day paid `h` days later, as a share of
/// that day's profit.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PersistPair {
    pub h: u32,
    pub ratio: f64,
}

/// The persistence of the margins of a house ([module docs](self)).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct MarginPersistence {
    /// Per horizon of [`PERSIST_DAYS`]: the ratio's quantiles and cases.
    pub at: Vec<(u32, Quantiles3, u32)>,
}

impl MarginPersistence {
    pub fn fit(pairs: &[PersistPair]) -> MarginPersistence {
        let at = PERSIST_DAYS
            .iter()
            .filter_map(|h| {
                let mut v: Vec<f64> = pairs.iter().filter(|p| p.h == *h && p.ratio.is_finite()).map(|p| p.ratio.clamp(-5.0, 5.0)).collect();
                (!v.is_empty()).then(|| (*h, q3(&mut v), v.len() as u32))
            })
            .collect();
        MarginPersistence { at }
    }

    /// Whether every horizon has its cases.
    pub fn ready(&self) -> bool {
        PERSIST_DAYS.iter().all(|h| self.at.iter().any(|(x, _, n)| x == h && *n >= MIN_PERSIST))
    }

    pub fn cases(&self) -> u32 {
        self.at.iter().map(|a| a.2).min().unwrap_or(0)
    }

    /// The share of today's profit still earned `t` days on, at the
    /// probability `u` of a path (the same `u` at every horizon: a margin
    /// that lasts lasts). Straight between the horizons in log time; past
    /// the last one, the trend of the last two goes on.
    pub fn ratio(&self, t: f64, u: f64) -> f64 {
        let pts: Vec<(f64, f64)> = self.at.iter().map(|(h, q, _)| (f64::from(*h), q.at(u))).collect();
        if pts.is_empty() {
            return 1.0;
        }
        let t = t.max(0.0);
        if t <= pts[0].0 {
            return 1.0 + (pts[0].1 - 1.0) * t / pts[0].0;
        }
        for w in pts.windows(2) {
            if t <= w[1].0 {
                let x = (t.ln() - w[0].0.ln()) / (w[1].0.ln() - w[0].0.ln());
                return w[0].1 + (w[1].1 - w[0].1) * x;
            }
        }
        let n = pts.len();
        if n < 2 {
            return pts[0].1;
        }
        let (a, b) = (pts[n - 2], pts[n - 1]);
        b.1 + (b.1 - a.1) * (t.ln() - b.0.ln()) / (b.0.ln() - a.0.ln())
    }

    pub fn to_rows(&self, prefix: &str) -> Vec<CalRow> {
        let mut out = Vec::new();
        for (h, q, n) in &self.at {
            out.push(row(format!("{prefix}{h}:p10"), q.p10, *n));
            out.push(row(format!("{prefix}{h}:p50"), q.p50, *n));
            out.push(row(format!("{prefix}{h}:p90"), q.p90, *n));
        }
        out
    }

    pub fn from_rows(rows: &[CalRow], prefix: &str) -> Option<MarginPersistence> {
        let m = rows_map(rows, prefix);
        let at: Vec<(u32, Quantiles3, u32)> = PERSIST_DAYS
            .iter()
            .filter_map(|h| {
                let g = |k: &str| m.get(format!("{h}:{k}").as_str()).copied();
                let (p10, p50, p90) = (g("p10")?, g("p50")?, g("p90")?);
                Some((*h, Quantiles3::new(p10.0, p50.0, p90.0), p50.1.max(0) as u32))
            })
            .collect();
        (!at.is_empty()).then_some(MarginPersistence { at })
    }
}

/// When a recipe bought at `price` pays for itself, earning `profit` a
/// craft today and `crafts_per_day`: the chance it does within `horizon`
/// days (over paths of the margin's persistence, each crafting only while
/// a craft still pays) and the median day among the paths that do.
pub fn payback_odds(price: Copper, profit: Copper, crafts_per_day: f64, horizon: u32, persistence: &MarginPersistence, scenarios: usize) -> Option<(f64, Option<f64>)> {
    if profit <= 0 || !crafts_per_day.is_finite() || crafts_per_day <= 0.0 || !persistence.ready() {
        return None;
    }
    if price <= 0 {
        return Some((1.0, Some(0.0)));
    }
    let n = scenarios.max(20);
    let mut paid = Vec::new();
    for s in 0..n {
        let u = (s as f64 + 0.5) / n as f64;
        let mut sum = 0.0;
        for d in 1..=horizon {
            let r = persistence.ratio(f64::from(d) - 0.5, u).max(0.0);
            sum += profit as f64 * r * crafts_per_day;
            if sum >= price as f64 {
                paid.push(f64::from(d));
                break;
            }
        }
    }
    let share = paid.len() as f64 / n as f64;
    let median = (!paid.is_empty()).then(|| quantile(&mut paid, 0.5));
    Some((share, median))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::outcome::Draws;

    fn at(tier: u8, rel: u8) -> Class {
        Class { tier, rel, offer: ANY }
    }

    /// Errors with known quantiles: a split normal through (−0.3, 0, +0.5)
    /// in every class, the dear rows with a wider upper tail; one row in
    /// `rel0_every` in the cheapest class.
    fn known(n: usize, seed: u64, rel0_every: usize) -> Vec<PriceError> {
        let d = Draws::new(n, seed, 0.0);
        let mut x = seed;
        let mut next = move || {
            x = x.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
            (x >> 33) as usize
        };
        (0..n)
            .map(|i| {
                let rel = if i % rel0_every == 0 { 0 } else { 1 + (next() % 7) as u8 };
                let tier = (next() % 5) as u8;
                let h = if next() % 2 == 0 { 1 } else { 3 };
                let t = next() % 30;
                let dear = rel == 5 || rel == 6;
                let q = if dear { Quantiles3::new(-0.4, 0.0, 0.8) } else { Quantiles3::new(-0.3, 0.0, 0.5) };
                PriceError { t, h, tier, rel, offer: ANY, dear, r: q.at_z(d.z(i, 1)) }
            })
            .collect()
    }

    #[test]
    fn bands_on_series_with_known_quantiles_cover_eight_in_ten() {
        let rows = known(40_000, 11, 8);
        let b = PriceBands::test_split(&rows);
        for t in &b.test {
            assert!((t.coverage - 0.8).abs() < 0.03, "{t:?}");
            assert!((t.dear_coverage - 0.8).abs() < 0.04, "dear rows too: {t:?}");
            assert!((t.below - 0.1).abs() < 0.03, "{t:?}");
        }
        assert!(b.ships, "{:?}", b.test);
        // Every class keeps its own band: the dear ones wider.
        let (q, _) = b.band(1.0, at(3, 6)).unwrap();
        assert!((q.p90 - 0.8).abs() < 0.08 && (q.p10 + 0.4).abs() < 0.06, "{q:?}");
        let (q, _) = b.band(1.0, at(3, 3)).unwrap();
        assert!((q.p90 - 0.5).abs() < 0.06, "{q:?}");
        // Stored and read back, the same table.
        let rows_out = b.to_rows("band:x:price:");
        let back = PriceBands::from_rows(&rows_out, "band:x:price:").unwrap();
        assert_eq!(back.band(3.0, at(3, 6)).unwrap(), b.band(3.0, at(3, 6)).unwrap());
        assert_eq!(back.ships, b.ships);
        // Without a week's horizon measured: no week's band, and it says so.
        assert!(!b.week_ships && b.week_test().is_none() && b.week_state() == "not_measured");
        assert_eq!(b.week_band(at(3, 3)).unwrap_err(), Evidence::FirstEstimate);
        // Three days is not a week: no week's band from it.
        assert!(back.week_band(at(3, 6)).is_err());
    }

    /// [`known`] at a week too: the same rows again at seven days, wider
    /// by `spread` from the decision days `from` on.
    fn with_week(rows: &[PriceError], spread: f64, from: usize) -> Vec<PriceError> {
        let mut out = rows.to_vec();
        out.extend(rows.iter().filter(|r| r.h == 1).map(|r| PriceError { h: WEEK_HORIZON, r: r.r * if r.t >= from { spread } else { 1.6 }, ..*r }));
        out
    }

    #[test]
    fn a_weeks_band_is_measured_and_passes_on_its_own() {
        let short = PriceBands::test_split(&known(40_000, 11, 8));
        let rows = with_week(&known(40_000, 11, 8), 1.6, 0);
        let b = PriceBands::test_split(&rows);
        // The tables of one and three days are the same as without it.
        assert_eq!((b.ships, b.cases, b.rho, &b.class_test), (short.ships, short.cases, short.rho, &short.class_test));
        assert_eq!(b.band(3.0, at(2, 3)).unwrap(), short.band(3.0, at(2, 3)).unwrap());
        assert_eq!(b.band(9.0, at(2, 3)).unwrap(), short.band(9.0, at(2, 3)).unwrap(), "a week away still reads three days where it did");
        // The week's: its own test, its own flag, its own (wider) band.
        let t = b.week_test().expect("the week's test");
        assert!(t.cases >= MIN_TABLE && (t.coverage - 0.8).abs() < 0.03, "{t:?}");
        assert!(b.week_ships && b.week_state() == "passed");
        let (q, _) = b.week_band(at(2, 3)).unwrap();
        let (q3, _) = b.band(3.0, at(2, 3)).unwrap();
        assert!(q.p90 - q.p10 > 1.4 * (q3.p90 - q3.p10), "{q:?} {q3:?}");
        // Kept and read back with its flag.
        let back = PriceBands::from_rows(&b.to_rows("band:x:price:"), "band:x:price:").unwrap();
        assert_eq!((back.week_ships, back.week_band(at(2, 3)).unwrap()), (true, b.week_band(at(2, 3)).unwrap()));
        // A week that widens halfway fails its test: no week's band, and
        // the table of one and three days still ships.
        let b = PriceBands::test_split(&with_week(&known(40_000, 11, 8), 4.0, 15));
        assert!(b.ships && !b.week_ships && b.week_state() == "failed", "{:?}", b.week_test());
        assert_eq!(b.week_band(at(2, 3)).unwrap_err(), Evidence::FirstEstimate);
        let back = PriceBands::from_rows(&b.to_rows("band:x:price:"), "band:x:price:").unwrap();
        assert_eq!((back.ships, back.week_ships, back.week_state()), (true, false, "failed"));
    }

    /// [`known`] two weeks ahead: the rows at one day again at fourteen,
    /// wider by `spread` from the decision day `from` on, on decision days
    /// of their own (a history twice as long: day `t` is `2 t`).
    fn with_two_weeks(rows: &[PriceError], spread: f64, from: usize) -> Vec<PriceError> {
        let mut out = rows.to_vec();
        out.extend(rows.iter().filter(|r| r.h == 1).map(|r| PriceError { t: 2 * r.t, h: TWO_WEEK_HORIZON, r: r.r * if 2 * r.t >= from { spread } else { 2.0 }, ..*r }));
        out
    }

    /// A table without its two weeks' rows, for comparing.
    fn without_two_weeks(b: &PriceBands) -> PriceBands {
        let mut b = b.clone();
        b.classes.retain(|k, _| k.h != TWO_WEEK_HORIZON);
        b.test.retain(|t| t.h != TWO_WEEK_HORIZON);
        b.two_weeks_ships = false;
        b
    }

    #[test]
    fn two_weeks_band_is_measured_on_its_own_days_and_leaves_the_others_alone() {
        let rows = with_week(&known(40_000, 11, 8), 1.6, 0);
        let short = PriceBands::test_split(&rows);
        let b = PriceBands::test_split(&with_two_weeks(&rows, 2.0, 0));
        // The tables of one, three and seven days are the same as without
        // the new rows: classes, tests, flags, cases, common share.
        assert_eq!(without_two_weeks(&b), short);
        assert!(b.ships && b.week_ships);
        assert_eq!((b.band(3.0, at(2, 3)).unwrap(), b.week_band(at(2, 3)).unwrap()), (short.band(3.0, at(2, 3)).unwrap(), short.week_band(at(2, 3)).unwrap()));
        // Its own test, its own flag, its own (wider) band.
        let t = b.two_weeks_test().expect("the two weeks' test");
        assert!(t.cases >= MIN_TABLE && (t.coverage - 0.8).abs() < 0.03, "{t:?}");
        assert!(b.two_weeks_ships && b.two_weeks_state() == "passed" && b.ahead_state(TWO_WEEK_HORIZON) == "passed");
        let (q, _) = b.two_weeks_band(at(2, 3)).unwrap();
        let (q7, _) = b.week_band(at(2, 3)).unwrap();
        assert!(q.p90 - q.p10 > 1.1 * (q7.p90 - q7.p10), "{q:?} {q7:?}");
        assert_eq!(b.ahead_band(TWO_WEEK_HORIZON, at(2, 3)), b.two_weeks_band(at(2, 3)));
        assert!(b.ahead_band(3, at(2, 3)).is_err(), "three days is not a horizon ahead");
        // Its split is on its own days: fitted on the first half of them,
        // scored on the second (the targets of the first before the cut).
        assert_eq!(t.cases as usize, rows.iter().filter(|r| r.h == 1 && 2 * r.t >= 29).count(), "scored from its own middle day (29 of 0 to 58) on");
        // Kept and read back with its flag.
        let back = PriceBands::from_rows(&b.to_rows("band:x:price:"), "band:x:price:").unwrap();
        assert_eq!((back.two_weeks_ships, back.two_weeks_band(at(2, 3)).unwrap()), (true, b.two_weeks_band(at(2, 3)).unwrap()));
        assert_eq!(back.two_weeks_test().map(|t| t.cases), Some(t.cases));
        // Two weeks that widen halfway fail their test: no band two weeks
        // ahead; the week's and the table still pass.
        let b = PriceBands::test_split(&with_two_weeks(&rows, 5.0, 30));
        assert!(b.ships && b.week_ships && !b.two_weeks_ships && b.two_weeks_state() == "failed", "{:?}", b.two_weeks_test());
        assert_eq!(b.two_weeks_band(at(2, 3)).unwrap_err(), Evidence::FirstEstimate);
        let back = PriceBands::from_rows(&b.to_rows("band:x:price:"), "band:x:price:").unwrap();
        assert_eq!((back.ships, back.week_ships, back.two_weeks_ships, back.two_weeks_state()), (true, true, false, "failed"));
        // Two weeks measured on the table's own thirty days only: no
        // decision day has two weeks after it in both halves, no test.
        let mut cramped = rows.clone();
        cramped.extend(rows.iter().filter(|r| r.h == 1 && r.t + 14 < 30).map(|r| PriceError { h: TWO_WEEK_HORIZON, ..*r }));
        let b = PriceBands::test_split(&cramped);
        assert_eq!(without_two_weeks(&b), short);
        assert!(!b.two_weeks_ships && b.two_weeks_state() == "not_measured", "{:?}", b.two_weeks_test());
        assert_eq!(short.two_weeks_state(), "not_measured");
    }

    #[test]
    fn two_weeks_need_forty_eight_days_of_prices() {
        // A house of `n` days, 1 200 items priced each: the decision days
        // two weeks ahead after a warmup of 6, as a measurement takes them.
        let rows = |n: usize| -> Vec<PriceError> {
            let d = Draws::new(n * 1_200, 5, 0.0);
            (6..n - TWO_WEEK_HORIZON as usize).flat_map(|t| (0..1_200usize).map(move |i| (t, i))).map(|(t, i)| PriceError { t, h: TWO_WEEK_HORIZON, tier: (i % 5) as u8, rel: (i % 8) as u8, offer: ANY, dear: false, r: 0.4 * d.z(t * 1_200 + i, 1) }).collect()
        };
        assert_eq!(two_weeks_min_days(6), 48);
        let enough = PriceBands::test_split(&rows(48));
        assert!(enough.two_weeks_test().is_some_and(|t| t.cases >= MIN_TABLE), "{:?}", enough.two_weeks_test());
        let short = PriceBands::test_split(&rows(47));
        assert!(short.two_weeks_test().is_none() && short.two_weeks_state() == "not_measured");
    }

    #[test]
    fn a_class_that_fails_its_test_cannot_be_estimated_and_a_table_that_fails_is_not_used() {
        // The cheapest class changes its spread halfway: its band, built on
        // the first half, holds far fewer than eight in ten on the second.
        let mut rows = known(100_000, 5, 20);
        for r in rows.iter_mut().filter(|r| r.rel == 0 && r.t >= 15) {
            r.r *= 3.0;
        }
        let b = PriceBands::test_split(&rows);
        assert!(b.ships, "{:?}", b.test);
        assert_eq!(b.band(1.0, at(2, 0)).unwrap_err(), Evidence::CannotEstimate);
        assert!(b.band(1.0, at(2, 3)).is_ok(), "the other classes stay");
        // A table that fails overall is not used at all: "first estimate".
        let mut rows = known(40_000, 6, 8);
        for r in rows.iter_mut().filter(|r| r.t >= 15) {
            r.r *= 3.0;
        }
        let b = PriceBands::test_split(&rows);
        assert!(!b.ships);
        assert_eq!(b.band(1.0, at(2, 3)).unwrap_err(), Evidence::FirstEstimate);
        // And no table at all is a first estimate too.
        assert_eq!(PriceBands::default().band(1.0, at(2, 3)).unwrap_err(), Evidence::FirstEstimate);
    }

    fn picks(days: usize, per_day: usize, spread: f64, seed: u64) -> Vec<Pick> {
        let d = Draws::new(days * per_day, seed, 0.0);
        let mut out = Vec::new();
        for day in 0..days {
            for i in 0..per_day {
                let z = d.z(day * per_day + i, 3);
                let counted = 1_000;
                let next = (counted as f64 * (-0.03 + spread * z).exp()).round() as Copper;
                out.push(Pick { day, budget: 1, product: i as u32, counted, units: 20.0, cost: 15_000, deposits: 0, expected: 4_000, next: Some(next), cut_bps: 500 });
            }
        }
        out
    }

    #[test]
    fn profit_bands_from_past_picks_hold_eight_in_ten() {
        let p = picks(20, 30, 0.15, 3);
        let b = PickBands::measure(&p, false);
        assert!(b.test.tested >= 400, "{:?}", b.test);
        assert!((b.test.coverage() - 0.8).abs() < 0.05, "{:?}", b.test);
        assert!(b.ships);
        // Too few picks: no band, whatever they say.
        let few = PickBands::measure(&picks(6, 20, 0.15, 4), false);
        assert!(!few.ships, "{:?}", few.test);
        let rows = b.to_rows("band:x:pick:");
        let back = PickBands::from_rows(&rows, "band:x:pick:").unwrap();
        assert_eq!((back.pooled, back.within, &back.days), (b.pooled, b.within, &b.days));
        assert_eq!((back.ships, back.cases), (b.ships, b.cases));
    }

    #[test]
    fn bands_tuned_on_own_results_move_and_stretch() {
        let b = PickBands::measure(&picks(20, 30, 0.15, 3), false);
        let same = b.tuned(0.0, 1.0);
        assert_eq!((same.pooled, same.within, &same.days), (b.pooled, b.within, &b.days));
        let draws = Draws::new(2_000, 3, b.rho);
        let lot = Pick { day: 0, budget: 1, product: 1, counted: 1_000, units: 20.0, cost: 15_000, deposits: 0, expected: 4_000, next: None, cut_bps: 500 };
        let s0 = b.plan_sample(&[&lot], &draws);
        let s1 = b.tuned(-0.1, 1.5).plan_sample(&[&lot], &draws);
        let width = |s: &crate::outcome::Sample| s.quantile(0.9) - s.quantile(0.1);
        assert!(s1.quantile(0.5) < s0.quantile(0.5), "paid less: a lower median");
        assert!(width(&s1) > 1.3 * width(&s0), "{} {}", width(&s1), width(&s0));
    }

    #[test]
    fn a_plan_with_one_dominant_batch_has_a_wider_band_than_ten_equal_ones() {
        let bands = PickBands::fit(&picks(10, 30, 0.2, 9).iter().collect::<Vec<_>>(), false);
        let draws = Draws::new(2_000, 1, bands.rho);
        let one = Pick { day: 0, budget: 1, product: 1, counted: 1_000, units: 200.0, cost: 150_000, deposits: 0, expected: 40_000, next: None, cut_bps: 500 };
        let ten: Vec<Pick> = (0..10).map(|i| Pick { product: 100 + i, units: 20.0, cost: 15_000, ..one.clone() }).collect();
        let s1 = bands.plan_sample(&[&one], &draws);
        let s10 = bands.plan_sample(&ten.iter().collect::<Vec<_>>(), &draws);
        let w1 = s1.quantile(0.9) - s1.quantile(0.1);
        let w10 = s10.quantile(0.9) - s10.quantile(0.1);
        assert!((s1.mean() - s10.mean()).abs() < 0.08 * s1.mean().abs().max(1_000.0), "same expected gold: {} {}", s1.mean(), s10.mean());
        assert!(w1 > 2.0 * w10, "one batch {w1}, ten {w10}");
    }

    #[test]
    fn shrinking_and_the_common_share() {
        assert_eq!(shrink_mean(1.0, 0.0, 0.5, 8.0), 0.5);
        assert!((shrink_mean(1.0, 8.0, 0.5, 8.0) - 0.75).abs() < 1e-12);
        assert!((shrink_rate(3.0, 10.0, 0.5, 10.0) - 0.4).abs() < 1e-12);
        assert_eq!(shrink_prob(20.0, 10.0, 0.9, 0.0), 1.0);
        // Groups that differ only by noise share nothing; groups apart do.
        let d = Draws::new(3_000, 2, 0.0);
        let noise: Vec<Vec<f64>> = (0..30).map(|g| (0..100).map(|i| d.z(g * 100 + i, 1)).collect()).collect();
        assert!(icc(&noise) < 0.03);
        let apart: Vec<Vec<f64>> = (0..30).map(|g| (0..100).map(|i| g as f64 + 0.1 * d.z(g * 100 + i, 1)).collect()).collect();
        assert!(icc(&apart) > 0.45);
    }

    #[test]
    fn a_recipe_pays_for_itself_over_paths_of_its_margin() {
        // Margins that keep half of today's profit a week on.
        let pairs: Vec<PersistPair> = PERSIST_DAYS
            .iter()
            .flat_map(|h| {
                let mid = match h {
                    1 => 0.74,
                    3 => 0.66,
                    7 => 0.51,
                    _ => 0.36,
                };
                (0..300).map(move |i| PersistPair { h: *h, ratio: mid + (i as f64 / 300.0 - 0.5) * 0.8 })
            })
            .collect();
        let m = MarginPersistence::fit(&pairs);
        assert!(m.ready());
        assert!((m.ratio(7.0, 0.5) - 0.51).abs() < 0.01);
        assert!(m.ratio(30.0, 0.5) < m.ratio(14.0, 0.5), "the trend goes on");
        // 20 g for a recipe that earns 1 g a craft, two crafts a day: about
        // ten days at a fixed profit; the margins fade, so later, and not
        // on every path.
        let (share, days) = payback_odds(200_000, 10_000, 2.0, 30, &m, 400).unwrap();
        assert!(share > 0.3 && share < 1.0, "{share}");
        assert!(days.unwrap() > 10.0, "{days:?}");
        // A cheap one pays on nearly every path, within days.
        let (share, days) = payback_odds(20_000, 10_000, 2.0, 30, &m, 400).unwrap();
        assert!(share > 0.85 && days.unwrap() <= 2.0, "{share} {days:?}");
        // Without the table: no figure.
        assert!(payback_odds(200_000, 10_000, 2.0, 30, &MarginPersistence::default(), 400).is_none());
        let back = MarginPersistence::from_rows(&m.to_rows("p:"), "p:").unwrap();
        assert_eq!(back.at.len(), 4);
    }

    #[test]
    fn classes_by_position_and_tier() {
        assert_eq!(rel_class(100, Some(100)), 3);
        assert_eq!(rel_class(50, Some(100)), 0);
        assert_eq!(rel_class(200, Some(100)), 6);
        assert_eq!(rel_class(100, None), REL_NONE);
        assert_eq!(tier(Some(0.5)), 1);
        assert_eq!(tier(Some(500.0)), 4);
        assert_eq!(band_horizon(1.0), 1);
        assert_eq!(band_horizon(3.0), 3);
        assert_eq!(size_class(50_000.0), 0);
        assert_eq!(size_class(600_000.0), 2);
        assert_eq!(rel_name(0), "(-inf,-0.50]");
    }

    #[test]
    fn a_range_looks_at_the_units_on_sale_where_it_has_the_cases() {
        // The same item class: beside fewer units than usual the price rises
        // by a tenth, beside more it falls by one; as many, too few cases.
        let d = Draws::new(9_000, 5, 0.0);
        let spread = Quantiles3::new(-0.2, 0.0, 0.2);
        let rows: Vec<PriceError> = (0..9_000)
            .map(|i| {
                let offer = [0, 2, ANY, ANY, ANY][i % 5];
                let move_by = [0.1, -0.1, 0.0, 0.0, 0.0][i % 5];
                PriceError { t: i % 20, h: 1, tier: 2, rel: 3, offer: if i % 500 == 2 { 1 } else { offer }, dear: false, r: move_by + spread.at_z(d.z(i, 1)) }
            })
            .collect();
        let mut b = PriceBands::fit(&rows);
        b.ships = true;
        let p50 = |offer| b.band(1.0, Class { offer, ..at(2, 3) }).unwrap().0.p50;
        assert!((p50(0) - 0.1).abs() < 0.02 && (p50(2) + 0.1).abs() < 0.02 && p50(ANY).abs() < 0.02, "{} {} {}", p50(0), p50(2), p50(ANY));
        assert_eq!(p50(1), p50(ANY), "too few cases of its own: the class whatever is on sale");
        assert!(b.classes.keys().all(|k| k.offer != 1));
        // Another tier without cases takes the position's, still by the offer.
        assert!(b.band(1.0, Class { offer: 2, ..at(4, 3) }).unwrap().0.p50 < -0.05);
        // Kept and read back; a table from before has no offers in it.
        let back = PriceBands::from_rows(&b.to_rows("price:"), "price:").unwrap();
        assert_eq!(back.classes, b.classes);
        let old: Vec<CalRow> = b.to_rows("price:").into_iter().filter(|r| r.key.matches(':').count() <= 4).collect();
        let old = PriceBands::from_rows(&old, "price:").unwrap();
        assert!(old.classes.keys().all(|k| k.offer == ANY));
        assert_eq!(old.band(1.0, Class { offer: 2, ..at(2, 3) }).unwrap().0.p50, p50(ANY));
    }
}
