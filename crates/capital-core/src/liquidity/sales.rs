//! The chance of selling out from the hours of sale measured at a house.
//!
//! [`super::sell_chance`] counts the units that reach a listing as its
//! hours at the front times a steady rate of sales. Real hourly sales are
//! lumpy: on 30 days of two European houses measured hour by hour
//! (auctionhouse.tk.gg, the 300 most traded items of each), most hours of
//! a slow item sell nothing and a few sell many. Against replays that sell
//! what each hour really sold, the steady rate lost its edge over the base
//! rate (Brier 0.246 against 0.235 on one house, 0.210 against 0.212 on
//! the other) and was off by 36 points where it said a lot could not sell
//! at all.
//!
//! Here the units that reach a listing are read off the item's own hours.
//! Every hour of its history starts a listing one copper under that hour's
//! lowest price, for 2, 8 and 24 hours; the units the house sold in the
//! hours that listing stood at the front, over the sales the window was
//! expected to have (the item's sales a day as known then, times the day's
//! rhythm), are its *coverage* ([`coverage`]). Whole windows of the item's
//! hours are kept, as blocks, so runs of hours with no sale stay together,
//! and so does the link between undercuts and sales. With steady sales the
//! coverage is the share of hours at the front; with lumpy ones it is 0
//! more often and above 1 at times. A lot sells out when the coverage
//! reaches (units ahead + the lot) / the sales expected: the rule's own
//! threshold, on a measured curve ([`SalesCurve`], [`sales_chance`]). An
//! item's curve is drawn toward that of the items that sell about as much
//! (tenfold tiers of sales a day) by its days, as the front curve is, and
//! the chance is recalibrated (isotonic, [`Recalibration`]) on days held
//! out.
//!
//! [`sales_odds_test`] is the product's gate. The app works its curves out
//! again every few hours and its sales a day over the last 7 days, so the
//! test does the same, day by day: each day's listings are predicted from
//! the days before it only (the rule's curves, the new curves and the base
//! rate fitted again), with the sales a day known at each hour; the
//! recalibration of a day is fitted on the days held out before it, and
//! days are scored once three of them have been predicted. The new chance
//! is used only when, on the days scored, it beats both the base rate and
//! the rule on Brier and its reliability gap is under [`GAP_MAX`] (10
//! points: a convention, not a measure); otherwise the rule stays, or the
//! base rate when the rule loses to it too.

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};

use super::{front_share, halves_weight, reliability_gap, replay_measured, rhythm_over, sell_chance, DurationRegret, FrontCurve, DURATIONS, RHYTHM};
use crate::duration::{pick_duration, pick_duration_with, session_hours, LotToSell, FACTION_RATES};
use crate::money::Copper;
use crate::ItemId;

/// The coverages a [`SalesCurve`] keeps the chance of reaching (a share of
/// the sales a window was expected to have).
pub const COVER: [f64; 24] = [0.01, 0.02, 0.05, 0.1, 0.15, 0.2, 0.3, 0.4, 0.5, 0.65, 0.8, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0, 4.0, 5.0, 7.0, 10.0, 15.0, 20.0, 30.0];
/// The hours of sales behind the sales a day known at an hour (the app
/// measures them over 7 days), and the observed hours they need.
pub const TRAIL_HOURS: usize = 168;
pub const TRAIL_MIN_HOURS: usize = 24;
/// Tiers of sales a day an item's curve is drawn toward: under 1, 1 to 10,
/// 10 to 100, 100 and more.
pub const TIERS: usize = 4;
/// Days of windows before the first day predicted, and days predicted
/// before the first scored (the recalibration learns on them).
pub const WARM_DAYS: i64 = 7;
pub const CALIBRATION_DAYS: i64 = 3;
/// The gate: the largest reliability gap allowed (a convention), and the
/// listings and days scored it needs.
pub const GAP_MAX: f64 = 0.10;
pub const GATE_MIN_CASES: usize = 1_000;
pub const GATE_MIN_DAYS: usize = 3;
/// Held-out predictions a recalibration needs.
const MAP_MIN_CASES: usize = 500;

/// The tier of an item that sells `sold_per_day` units a day.
pub fn tier(sold_per_day: f64) -> usize {
    match sold_per_day {
        s if !s.is_finite() || s < 1.0 => 0,
        s if s < 10.0 => 1,
        s if s < 100.0 => 2,
        _ => 3,
    }
}

/// The units sold a day as known at each hour: the mean of the hours
/// observed among the [`TRAIL_HOURS`] before it (at least
/// [`TRAIL_MIN_HOURS`] of them), times 24. `None` without them, or when it
/// is 0.
pub fn trailing_rates(sales: &[Option<f64>]) -> Vec<Option<f64>> {
    let n = sales.len();
    let (mut sum, mut seen) = (vec![0.0f64; n + 1], vec![0usize; n + 1]);
    for (i, s) in sales.iter().enumerate() {
        sum[i + 1] = sum[i] + s.filter(|u| u.is_finite()).unwrap_or(0.0).max(0.0);
        seen[i + 1] = seen[i] + usize::from(s.is_some());
    }
    (0..n)
        .map(|i| {
            let from = i.saturating_sub(TRAIL_HOURS);
            let hours = seen[i] - seen[from];
            (hours >= TRAIL_MIN_HOURS).then(|| (sum[i] - sum[from]).max(0.0) / hours as f64 * 24.0).filter(|r| *r > 1e-9)
        })
        .collect()
}

/// The units sold in the hours a listing put one copper under the lowest
/// price of hour `start` stood at the front, over the `hours` after it, as
/// a share of the sales expected in them at `per_day` a day (times the
/// day's [`RHYTHM`], as the chance is asked). An hour whose sales were not
/// observed counts at that pace. `None` when the window leaves the
/// history, the start hour has no price, or a quarter of the window has
/// none (as [`front_share`]).
pub fn coverage(minimums: &[Option<Copper>], sales: &[Option<f64>], hour0: u32, start: usize, hours: usize, per_day: f64) -> Option<f64> {
    let lowest = (*minimums.get(start)?)?;
    if hours == 0 || start + hours >= minimums.len() || !per_day.is_finite() || per_day <= 0.0 {
        return None;
    }
    let ask = lowest - 1;
    let per_hour = per_day / 24.0;
    let (mut seen, mut got) = (0usize, 0.0f64);
    for h in start + 1..=start + hours {
        let Some(m) = minimums[h] else { continue };
        seen += 1;
        if m >= ask {
            got += sales.get(h).copied().flatten().map_or(per_hour * RHYTHM[(hour0 as usize + h) % 24], |u| u.max(0.0));
        }
    }
    let expected = per_hour * hours as f64 * rhythm_over((hour0 as usize + start) as u32 % 24, hours as u32);
    (seen * 4 >= hours * 3 && expected > 0.0).then_some(got / expected)
}

/// Whether the first listing alone sells a lot out (what the chance
/// predicts): `quantity` units put one copper under the lowest price of
/// hour `start` for `hours` hours sell what the house sold in the hours
/// they stood at the front (an hour not observed at `per_day` a day times
/// [`RHYTHM`]). `None` when the listing leaves the history or the start
/// hour has no price. Unlike [`super::replay`], a lot whose later listings
/// would run past the history still counts.
pub fn sells_out(minimums: &[Option<Copper>], sales: &[Option<f64>], hour0: u32, start: usize, quantity: f64, per_day: f64, hours: usize) -> Option<bool> {
    let lowest = (*minimums.get(start)?)?;
    if start + hours >= minimums.len() {
        return None;
    }
    let ask = lowest - 1;
    let mut left = quantity.max(0.0);
    for h in start + 1..=start + hours {
        if left <= 1e-9 {
            break;
        }
        if minimums[h].is_some_and(|m| m >= ask) {
            let units = sales.get(h).copied().flatten().map_or(per_day / 24.0 * RHYTHM[(hour0 as usize + h) % 24], |u| u.max(0.0));
            left -= units.min(left);
        }
    }
    Some(left <= 1e-9)
}

/// The chance that a listing's coverage reaches each point of [`COVER`],
/// by length of the auction: measured on an item's own windows, or pooled
/// over the items of a tier.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct SalesCurve {
    /// Per duration of [`DURATIONS`]: the chance of reaching each coverage.
    pub at_least: [[f64; 24]; 3],
    /// The windows behind each duration.
    pub windows: [u32; 3],
}

impl SalesCurve {
    /// The curve of the coverages of the windows of each length. `None`
    /// with fewer than a day of 24-hour windows.
    pub fn from_coverages(coverages: &[Vec<f64>; 3]) -> Option<SalesCurve> {
        if coverages[2].len() < 24 {
            return None;
        }
        let mut at_least = [[0.0; 24]; 3];
        let mut windows = [0u32; 3];
        for (k, v) in coverages.iter().enumerate() {
            windows[k] = v.len().min(u32::MAX as usize) as u32;
            if v.is_empty() {
                continue;
            }
            // Sorted once, each point is a search.
            let mut sorted: Vec<f64> = v.iter().copied().filter(|c| !c.is_nan()).collect();
            sorted.sort_by(|a, b| a.total_cmp(b));
            for (j, x) in COVER.iter().enumerate() {
                let below = sorted.partition_point(|c| *c < *x - 1e-12);
                at_least[k][j] = (sorted.len() - below) as f64 / v.len() as f64;
            }
        }
        Some(SalesCurve { at_least, windows })
    }

    /// The same curve with its chances to four decimals (what is kept).
    pub fn rounded(&self) -> SalesCurve {
        let mut c = self.clone();
        for v in c.at_least.iter_mut().flatten() {
            *v = (*v * 1e4).round() / 1e4;
        }
        c
    }

    /// An item's curve from its hourly lowest prices, the units it sold
    /// hour by hour (`None`: not observed) and its sales a day known at
    /// each hour ([`trailing_rates`]), all aligned, hour 0 at hour of the
    /// day `hour0` (UTC): every window that fits.
    pub fn from_history(minimums: &[Option<Copper>], sales: &[Option<f64>], rates: &[Option<f64>], hour0: u32) -> Option<SalesCurve> {
        let mut c: [Vec<f64>; 3] = [Vec::new(), Vec::new(), Vec::new()];
        for start in 0..minimums.len() {
            let Some(rate) = rates.get(start).copied().flatten() else { continue };
            for (k, d) in DURATIONS.iter().enumerate() {
                if let Some(x) = coverage(minimums, sales, hour0, start, *d as usize, rate) {
                    c[k].push(x);
                }
            }
        }
        SalesCurve::from_coverages(&c)
    }

    /// Days of 24-hour windows behind it.
    pub fn days(&self) -> f64 {
        f64::from(self.windows[2]) / 24.0
    }

    /// Curves together, each length weighing its windows. `None` without
    /// any.
    pub fn pooled<'a>(curves: impl IntoIterator<Item = &'a SalesCurve>) -> Option<SalesCurve> {
        let mut at_least = [[0.0; 24]; 3];
        let mut windows = [0u64; 3];
        for c in curves {
            for k in 0..3 {
                let w = f64::from(c.windows[k]);
                for (v, x) in at_least[k].iter_mut().zip(&c.at_least[k]) {
                    *v += x * w;
                }
                windows[k] += u64::from(c.windows[k]);
            }
        }
        if windows[2] == 0 {
            return None;
        }
        for k in 0..3 {
            for v in at_least[k].iter_mut() {
                *v /= windows[k].max(1) as f64;
            }
        }
        Some(SalesCurve { at_least, windows: windows.map(|w| w.min(u64::from(u32::MAX)) as u32) })
    }

    /// The curve drawn toward another (its tier's): its own days weigh
    /// `days / (days + n0)`.
    pub fn shrunk_toward(&self, target: &SalesCurve, n0: f64) -> SalesCurve {
        let days = self.days();
        let w = if days > 0.0 { days / (days + n0.max(0.0)) } else { 0.0 };
        let mut at_least = [[0.0; 24]; 3];
        for (k, row) in at_least.iter_mut().enumerate() {
            for (j, v) in row.iter_mut().enumerate() {
                *v = w * self.at_least[k][j] + (1.0 - w) * target.at_least[k][j];
            }
        }
        SalesCurve { at_least, windows: self.windows }
    }

    fn row(&self, duration_hours: f64) -> [f64; 24] {
        let d = if duration_hours.is_finite() { duration_hours } else { 24.0 };
        let lerp = |a: &[f64; 24], b: &[f64; 24], w: f64| {
            let mut out = [0.0; 24];
            for j in 0..24 {
                out[j] = a[j] + (b[j] - a[j]) * w;
            }
            out
        };
        if d <= 2.0 {
            self.at_least[0]
        } else if d <= 8.0 {
            lerp(&self.at_least[0], &self.at_least[1], (d - 2.0) / 6.0)
        } else if d < 24.0 {
            lerp(&self.at_least[1], &self.at_least[2], (d - 8.0) / 16.0)
        } else {
            self.at_least[2]
        }
    }

    /// The chance that a listing `duration_hours` long reaches a coverage
    /// of `cover` (straight between the points kept on a log scale; below
    /// the first, its chance; past the last, falling as `1 / cover`).
    pub fn survival(&self, duration_hours: f64, cover: f64) -> f64 {
        if !cover.is_finite() {
            return 0.0;
        }
        if cover <= 0.0 {
            return 1.0;
        }
        let row = self.row(duration_hours);
        if cover <= COVER[0] {
            return row[0].clamp(0.0, 1.0);
        }
        let last = COVER.len() - 1;
        if cover >= COVER[last] {
            return (row[last] * COVER[last] / cover).clamp(0.0, 1.0);
        }
        let j = COVER.iter().position(|c| cover <= *c).unwrap_or(last).max(1);
        let w = (cover.ln() - COVER[j - 1].ln()) / (COVER[j].ln() - COVER[j - 1].ln());
        (row[j - 1] + (row[j] - row[j - 1]) * w).clamp(0.0, 1.0)
    }
}

/// The chance that `quantity` units listed after `ahead` cheaper ones sell
/// out from one listing of `duration_hours` at `per_hour` sold an hour (the
/// day's rhythm in it), by the sales that reached the front of the item's
/// windows: [`super::sell_chance`]'s threshold on a [`SalesCurve`].
pub fn sales_chance(quantity: u64, ahead: f64, per_hour: f64, curve: &SalesCurve, duration_hours: f64) -> f64 {
    let q = quantity as f64;
    if q <= 0.0 {
        return 1.0;
    }
    let ahead = if ahead.is_finite() { ahead.max(0.0) } else { 0.0 };
    let rate = if per_hour.is_finite() { per_hour.max(0.0) } else { 0.0 };
    let hours = if duration_hours.is_finite() { duration_hours.max(0.0) } else { 0.0 };
    let expected = rate * hours;
    if expected <= 0.0 {
        return 0.0;
    }
    curve.survival(hours, (ahead + q) / expected)
}

/// A chance recalibrated on outcomes held out: the share that sold out,
/// non-decreasing in the chance (pool-adjacent-violators over the
/// hundredths of the chance), straight between the knots and flat past
/// them. Empty: the chance as it is.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Recalibration {
    /// (mean chance, share sold out) of each block, in order.
    pub knots: Vec<[f64; 2]>,
}

impl Recalibration {
    /// Fits the map on `(chance, outcome)` pairs, the outcome 0 or 1.
    pub fn fit(cases: impl IntoIterator<Item = (f64, f64)>) -> Recalibration {
        let mut cells = [(0.0f64, 0.0f64, 0.0f64); 100]; // (cases, outcomes, chances)
        for (p, y) in cases {
            if !p.is_finite() || !y.is_finite() {
                continue;
            }
            let b = &mut cells[((p.clamp(0.0, 1.0) * 100.0) as usize).min(99)];
            b.0 += 1.0;
            b.1 += y;
            b.2 += p;
        }
        let mut blocks: Vec<(f64, f64, f64)> = Vec::new();
        for b in cells.into_iter().filter(|b| b.0 > 0.0) {
            blocks.push(b);
            while blocks.len() > 1 {
                let (a, c) = (blocks[blocks.len() - 2], blocks[blocks.len() - 1]);
                if a.1 / a.0 < c.1 / c.0 {
                    break;
                }
                blocks.pop();
                let last = blocks.len() - 1;
                blocks[last] = (a.0 + c.0, a.1 + c.1, a.2 + c.2);
            }
        }
        Recalibration { knots: blocks.into_iter().map(|b| [b.2 / b.0, b.1 / b.0]).collect() }
    }

    pub fn apply(&self, p: f64) -> f64 {
        let k = &self.knots;
        let (Some(first), Some(last)) = (k.first(), k.last()) else { return p };
        if !p.is_finite() || p <= first[0] {
            return first[1];
        }
        if p >= last[0] {
            return last[1];
        }
        let j = k.iter().position(|x| p <= x[0]).unwrap_or(k.len() - 1).max(1);
        let (a, b) = (k[j - 1], k[j]);
        let w = if b[0] > a[0] { (p - a[0]) / (b[0] - a[0]) } else { 1.0 };
        a[1] + (b[1] - a[1]) * w
    }
}

/// Brier score and reliability gap of a chance on the listings scored.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct OddsScore {
    pub brier: f64,
    pub gap: Option<f64>,
}

impl OddsScore {
    fn of(cases: &[(f64, f64)]) -> OddsScore {
        if cases.is_empty() {
            return OddsScore::default();
        }
        OddsScore { brier: cases.iter().map(|(p, y)| (p - y).powi(2)).sum::<f64>() / cases.len() as f64, gap: reliability_gap(cases) }
    }
}

/// The scores of one length of auction.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct LengthScore {
    pub hours: u32,
    pub cases: usize,
    pub sold_out: f64,
    pub base: OddsScore,
    pub rule: OddsScore,
    pub sales: OddsScore,
}

/// A fifth of the chance: the listings predicted in it, the mean chance
/// and the share that sold out.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Bin {
    pub from: f64,
    pub cases: usize,
    pub predicted: f64,
    pub sold_out: f64,
}

fn bins(cases: &[(f64, f64)]) -> Vec<Bin> {
    (0..5)
        .filter_map(|b| {
            let lo = b as f64 * 0.2;
            let hi = if b == 4 { 1.01 } else { lo + 0.2 };
            let v: Vec<&(f64, f64)> = cases.iter().filter(|c| c.0 >= lo && c.0 < hi).collect();
            (!v.is_empty()).then(|| Bin {
                from: lo,
                cases: v.len(),
                predicted: v.iter().map(|c| c.0).sum::<f64>() / v.len() as f64,
                sold_out: v.iter().map(|c| c.1).sum::<f64>() / v.len() as f64,
            })
        })
        .collect()
}

/// Which chance of selling a house uses.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum OddsInUse {
    /// From the hours of sale measured ([`sales_chance`], recalibrated).
    Sales,
    /// The reconstruction from the hourly lowest price
    /// ([`super::sell_chance`]).
    #[default]
    Rule,
    /// The house's share of lots that sold out, by length.
    Base,
}

impl OddsInUse {
    pub fn as_str(self) -> &'static str {
        match self {
            OddsInUse::Sales => "sales",
            OddsInUse::Rule => "rule",
            OddsInUse::Base => "base",
        }
    }
}

/// What [`sales_odds_test`] found.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct SalesOddsTest {
    /// Items with hourly prices and sales, hours, first and last hour.
    pub items: usize,
    pub hours: usize,
    pub first: Option<i64>,
    pub last: Option<i64>,
    /// Days predicted (each from the days before it) and those scored
    /// (after the first [`CALIBRATION_DAYS`]), from `first_scored`.
    pub days_predicted: usize,
    pub days_scored: usize,
    pub first_scored: Option<i64>,
    /// Listings scored (2, 8 and 24 hours, a tenth of the sales a day known
    /// then, one copper under the lowest price, every hour of the days
    /// scored) and the share that sold out.
    pub cases: usize,
    pub sold_out: f64,
    /// The weight of the tier's (and house's) curve, days.
    pub n0_days: f64,
    /// The base rate, the rule, the new chance before and after its
    /// recalibration.
    pub base: OddsScore,
    pub rule: OddsScore,
    pub raw: OddsScore,
    pub sales: OddsScore,
    pub lengths: Vec<LengthScore>,
    pub bins_rule: Vec<Bin>,
    pub bins_sales: Vec<Bin>,
    /// The verdict, and whether there were listings and days enough to
    /// give one ([`GATE_MIN_CASES`], [`GATE_MIN_DAYS`]).
    pub in_use: OddsInUse,
    pub enough: bool,
    /// What the product uses: the recalibration fitted on every day
    /// predicted, the base rate of each length over the whole period.
    pub map: Recalibration,
    pub base_rates: [f64; 3],
    /// The duration rule against the best fixed length on the days scored,
    /// with each chance (1 and 3 sessions a day, three merchant prices, a
    /// 10 s margin).
    pub regret_rule: Vec<DurationRegret>,
    pub regret_sales: Vec<DurationRegret>,
    pub regret_base: Vec<DurationRegret>,
}

impl SalesOddsTest {
    /// The verdict on the scores: the new chance when it beats both others
    /// and keeps within [`GAP_MAX`]; else the rule, or the base rate when
    /// the rule loses to it.
    pub fn verdict(&self) -> OddsInUse {
        if !self.enough {
            return OddsInUse::Rule;
        }
        if self.sales.brier < self.rule.brier && self.sales.brier < self.base.brier && self.sales.gap.is_some_and(|g| g < GAP_MAX) {
            OddsInUse::Sales
        } else if self.rule.brier > self.base.brier {
            OddsInUse::Base
        } else {
            OddsInUse::Rule
        }
    }
}

/// One item's hours, worked out once.
struct ItemHours<'a> {
    minimums: &'a [Option<Copper>],
    sales: Vec<Option<f64>>,
    rates: Vec<Option<f64>>,
    /// Hours with a price before each hour.
    seen: Vec<usize>,
    /// Per length, per start hour: the share of hours at the front, the
    /// coverage, and whether a tenth of a day's sales sold out.
    shares: [Vec<Option<f64>>; 3],
    cover: [Vec<Option<f64>>; 3],
    sold: [Vec<Option<bool>>; 3],
}

struct Case {
    day: i64,
    k: usize,
    end: usize,
    y: f64,
    base: f64,
    rule: f64,
    raw: f64,
    sales: Option<f64>,
}

/// The configurations of the regret table: (sessions a day, merchant
/// price).
const REGRET: [(u32, Copper); 6] = [(1, 100), (1, 500), (1, 2_000), (3, 100), (3, 500), (3, 2_000)];
const MARGIN: f64 = 1_000.0;

#[derive(Clone, Default)]
struct RegretSums {
    /// Per item: fixed lengths, the rule, the sales, the base; starts.
    items: BTreeMap<usize, ([f64; 3], [f64; 3], usize)>,
    picks: [[usize; 3]; 3],
}

impl RegretSums {
    fn table(&self, sessions: u32, vendor: Copper, which: usize) -> Option<DurationRegret> {
        let (mut fixed, mut rule, mut counted) = ([0.0f64; 3], 0.0f64, 0usize);
        for (f, chosen, n) in self.items.values().filter(|v| v.2 > 0) {
            for j in 0..3 {
                fixed[j] += f[j] / *n as f64;
            }
            rule += chosen[which] / *n as f64;
            counted += 1;
        }
        if counted == 0 {
            return None;
        }
        let c = counted as f64;
        let fixed_net = [fixed[0] / c, fixed[1] / c, fixed[2] / c];
        let bk = (0..3).max_by(|x, y| fixed_net[*x].total_cmp(&fixed_net[*y])).unwrap_or(2);
        Some(DurationRegret { sessions, vendor, rule_net: rule / c, fixed_net, best_fixed: DURATIONS[bk], regret: (fixed_net[bk] - rule / c) / MARGIN, picks: self.picks[which] })
    }
}

/// The test of the chance of selling out on a house's hours ([module
/// docs](self)): hourly lowest prices `series` and units sold `sales`
/// (aligned with them; `None` where an hour was not observed) per item,
/// one slot per hour from `first_at` (hour of the day `hour0`, UTC); a lot
/// is `share` of the sales a day known at its hour. With `regret`, the
/// duration rule's table with each chance too.
pub fn sales_odds_test(
    series: &BTreeMap<ItemId, Vec<Option<Copper>>>,
    hour0: u32,
    first_at: i64,
    sales: &BTreeMap<ItemId, Vec<Option<f64>>>,
    share: f64,
    regret: bool,
) -> SalesOddsTest {
    let hours = series.values().map(Vec::len).max().unwrap_or(0);
    let share = if share.is_finite() && share > 0.0 { share } else { 0.1 };
    let mut out = SalesOddsTest { hours, ..Default::default() };
    let items: Vec<ItemHours> = series
        .iter()
        .filter(|(_, v)| v.iter().filter(|m| m.is_some()).count() >= 72)
        .filter_map(|(item, v)| {
            let mut s = sales.get(item)?.clone();
            s.resize(v.len(), None);
            let rates = trailing_rates(&s);
            if rates.iter().all(Option::is_none) {
                return None;
            }
            let mut seen = vec![0usize; v.len() + 1];
            for (i, m) in v.iter().enumerate() {
                seen[i + 1] = seen[i] + usize::from(m.is_some());
            }
            let n = v.len();
            let mut shares: [Vec<Option<f64>>; 3] = [vec![None; n], vec![None; n], vec![None; n]];
            let mut cover: [Vec<Option<f64>>; 3] = [vec![None; n], vec![None; n], vec![None; n]];
            let mut sold: [Vec<Option<bool>>; 3] = [vec![None; n], vec![None; n], vec![None; n]];
            for (k, d) in DURATIONS.iter().enumerate() {
                let d = *d as usize;
                for start in 0..n {
                    shares[k][start] = front_share(v, start, d);
                    if let Some(rate) = rates[start] {
                        cover[k][start] = coverage(v, &s, hour0, start, d, rate);
                        sold[k][start] = sells_out(v, &s, hour0, start, (rate * share).round().max(1.0), rate, d);
                    }
                }
            }
            Some(ItemHours { minimums: v, sales: s, rates, seen, shares, cover, sold })
        })
        .collect();
    out.items = items.len();
    if items.is_empty() || hours == 0 {
        return out;
    }
    out.first = Some(first_at);
    out.last = Some(first_at + (hours as i64 - 1) * 3_600);
    out.n0_days = halves_weight(items.iter().map(|i| i.minimums), hours).2;
    let day_of = |i: usize| (i64::from(hour0) + i as i64).div_euclid(24);
    let start_of = |t: i64| (t * 24 - i64::from(hour0)).max(0) as usize;
    let Some(first_window) = items.iter().filter_map(|it| it.cover[2].iter().position(Option::is_some)).min() else { return out };
    let t0 = day_of(first_window) + WARM_DAYS;
    let last_day = day_of(hours - 1);

    let mut cases: Vec<Case> = Vec::new();
    let mut scored_days = Vec::new();
    let mut regret_sums: Vec<RegretSums> = vec![RegretSums::default(); REGRET.len()];
    let mut predicted_days = 0usize;
    for t in t0..=last_day {
        let at_day = start_of(t);
        if at_day >= hours {
            break;
        }
        let day_end = (at_day + 24).min(hours);
        // The rule's curves from the hours before the day, drawn toward the
        // house's.
        let own_front: Vec<Option<FrontCurve>> = items
            .iter()
            .map(|it| {
                let upto = at_day.saturating_sub(24);
                let shares: [Vec<f64>; 3] = std::array::from_fn(|k| it.shares[k][..upto.min(it.shares[k].len())].iter().flatten().copied().collect());
                FrontCurve::from_shares(&shares, it.seen[at_day.min(it.minimums.len())])
            })
            .collect();
        let house = FrontCurve::pooled(own_front.iter().flatten()).unwrap_or(FrontCurve::CLASS);
        let rule_curves: Vec<FrontCurve> = own_front.iter().map(|c| c.as_ref().map(|c| c.shrunk_toward(&house, out.n0_days)).unwrap_or_else(|| house.clone())).collect();
        // The new curves from the windows over before the day, drawn toward
        // their tier's (by the sales a day known as the day starts).
        let own_sales: Vec<Option<SalesCurve>> = items
            .iter()
            .map(|it| {
                let c: [Vec<f64>; 3] = std::array::from_fn(|k| {
                    let d = DURATIONS[k] as usize;
                    it.cover[k].iter().take(at_day.saturating_sub(d)).flatten().copied().collect()
                });
                SalesCurve::from_coverages(&c)
            })
            .collect();
        let tiers: Vec<Option<usize>> = items.iter().map(|it| it.rates[..(at_day + 1).min(it.rates.len())].iter().rev().flatten().next().map(|r| tier(*r))).collect();
        let groups: Vec<Option<SalesCurve>> = (0..TIERS).map(|t| SalesCurve::pooled(own_sales.iter().zip(&tiers).filter(|(_, x)| **x == Some(t)).filter_map(|(c, _)| c.as_ref()))).collect();
        let sales_curves: Vec<Option<SalesCurve>> = own_sales
            .iter()
            .zip(&tiers)
            .map(|(own, t)| {
                let group = t.and_then(|t| groups[t].as_ref());
                match (own, group) {
                    (Some(o), Some(g)) => Some(o.shrunk_toward(g, out.n0_days)),
                    (Some(o), None) => Some(o.clone()),
                    (None, Some(g)) => Some(g.clone()),
                    (None, None) => None,
                }
            })
            .collect();
        // The base rate of each length on the windows over before the day.
        let base: [f64; 3] = std::array::from_fn(|k| {
            let d = DURATIONS[k] as usize;
            let (mut n, mut y) = (0usize, 0usize);
            for it in &items {
                for s in it.sold[k].iter().take(at_day.saturating_sub(d)).flatten() {
                    n += 1;
                    y += usize::from(*s);
                }
            }
            if n == 0 {
                0.5
            } else {
                y as f64 / n as f64
            }
        });
        // The day's listings.
        let before = cases.len();
        for (i, it) in items.iter().enumerate() {
            let Some(curve) = sales_curves[i].as_ref() else { continue };
            for (k, d) in DURATIONS.iter().enumerate() {
                for s in at_day..day_end.min(it.minimums.len()) {
                    let (Some(rate), Some(y)) = (it.rates[s], it.sold[k][s]) else { continue };
                    let q = (rate * share).round().max(1.0);
                    let at = (hour0 as usize + s) as u32 % 24;
                    let per_hour = rate / 24.0 * rhythm_over(at, *d);
                    cases.push(Case {
                        day: t,
                        k,
                        end: s + *d as usize,
                        y: f64::from(u8::from(y)),
                        base: base[k],
                        rule: sell_chance(q as u64, 0.0, per_hour, &rule_curves[i], f64::from(*d)),
                        raw: sales_chance(q as u64, 0.0, per_hour, curve, f64::from(*d)),
                        sales: None,
                    });
                }
            }
        }
        if cases.len() > before {
            predicted_days += 1;
        }
        // The day's recalibration: on the days predicted before it, their
        // listings over before it starts.
        let held: Vec<(f64, f64)> = cases[..before].iter().filter(|c| c.day < t && c.end < at_day).map(|c| (c.raw, c.y)).collect();
        if t < t0 + CALIBRATION_DAYS || held.len() < MAP_MIN_CASES || cases.len() == before {
            continue;
        }
        let map = Recalibration::fit(held);
        for c in &mut cases[before..] {
            c.sales = Some(map.apply(c.raw));
        }
        scored_days.push(t);
        if !regret {
            continue;
        }
        // The duration rule on the day's sessions, with each chance.
        for (ci, (sessions, vendor)) in REGRET.iter().enumerate() {
            let hours_of = session_hours(*sessions);
            let sums = &mut regret_sums[ci];
            for (i, it) in items.iter().enumerate() {
                let Some(scurve) = sales_curves[i].as_ref() else { continue };
                for s in at_day..day_end.min(it.minimums.len()) {
                    let at = (hour0 as usize + s) as u32 % 24;
                    if !hours_of.contains(&at) {
                        continue;
                    }
                    let Some(rate) = it.rates[s] else { continue };
                    let q = (rate * share).round().max(1.0);
                    let nets: Vec<Option<f64>> = DURATIONS
                        .iter()
                        .enumerate()
                        .map(|(k, d)| {
                            replay_measured(it.minimums, Some(&it.sales), hour0, s, q, rate / 24.0, *d, &hours_of)
                                .map(|rp| (MARGIN * rp.sold - FACTION_RATES[k] * *vendor as f64 * rp.expired_units) / q)
                        })
                        .collect();
                    if nets.iter().any(Option::is_none) {
                        continue;
                    }
                    let lot = LotToSell {
                        margin: MARGIN,
                        vendor: *vendor as f64,
                        rates: FACTION_RATES,
                        quantity: q as u64,
                        ahead: 0.0,
                        sold_per_day: rate,
                        curve: &rule_curves[i],
                        sessions: &hours_of,
                        now_hour: at,
                        correction: 1.0,
                    };
                    let picks = [
                        pick_duration(&lot).best,
                        pick_duration_with(&lot, &|d, a| map.apply(sales_chance(q as u64, 0.0, rate / 24.0 * rhythm_over(a, d), scurve, f64::from(d)))).best,
                        pick_duration_with(&lot, &|d, _| DURATIONS.iter().position(|x| *x == d).map_or(0.0, |k| base[k])).best,
                    ];
                    let e = sums.items.entry(i).or_default();
                    for (sum, net) in e.0.iter_mut().zip(&nets) {
                        *sum += net.unwrap_or(0.0);
                    }
                    for (w, best) in picks.iter().enumerate() {
                        let k = DURATIONS.iter().position(|d| d == best).unwrap_or(2);
                        e.1[w] += nets[k].unwrap_or(0.0);
                        sums.picks[w][k] += 1;
                    }
                    e.2 += 1;
                }
            }
        }
    }
    out.days_predicted = predicted_days;
    out.days_scored = scored_days.len();
    out.first_scored = scored_days.first().map(|t| first_at + start_of(*t) as i64 * 3_600);

    // The scores on the days scored.
    let scored: Vec<&Case> = cases.iter().filter(|c| c.sales.is_some()).collect();
    let pairs = |f: &dyn Fn(&Case) -> f64, k: Option<usize>| -> Vec<(f64, f64)> { scored.iter().filter(|c| k.map_or(true, |k| c.k == k)).map(|c| (f(c), c.y)).collect() };
    out.cases = scored.len();
    out.sold_out = if scored.is_empty() { 0.0 } else { scored.iter().map(|c| c.y).sum::<f64>() / scored.len() as f64 };
    out.base = OddsScore::of(&pairs(&|c| c.base, None));
    out.rule = OddsScore::of(&pairs(&|c| c.rule, None));
    out.raw = OddsScore::of(&pairs(&|c| c.raw, None));
    out.sales = OddsScore::of(&pairs(&|c| c.sales.unwrap_or(c.raw), None));
    out.bins_rule = bins(&pairs(&|c| c.rule, None));
    out.bins_sales = bins(&pairs(&|c| c.sales.unwrap_or(c.raw), None));
    out.lengths = DURATIONS
        .iter()
        .enumerate()
        .map(|(k, d)| {
            let y = pairs(&|c| c.y, Some(k));
            LengthScore {
                hours: *d,
                cases: y.len(),
                sold_out: if y.is_empty() { 0.0 } else { y.iter().map(|c| c.0).sum::<f64>() / y.len() as f64 },
                base: OddsScore::of(&pairs(&|c| c.base, Some(k))),
                rule: OddsScore::of(&pairs(&|c| c.rule, Some(k))),
                sales: OddsScore::of(&pairs(&|c| c.sales.unwrap_or(c.raw), Some(k))),
            }
        })
        .collect();
    out.enough = out.cases >= GATE_MIN_CASES && out.days_scored >= GATE_MIN_DAYS;
    out.in_use = out.verdict();
    // What the product uses: the recalibration on every day predicted, the
    // base rates over the whole period.
    out.map = Recalibration::fit(cases.iter().map(|c| (c.raw, c.y)));
    out.base_rates = std::array::from_fn(|k| {
        let (mut n, mut y) = (0usize, 0usize);
        for s in items.iter().flat_map(|it| it.sold[k].iter().flatten()) {
            n += 1;
            y += usize::from(*s);
        }
        if n == 0 {
            0.5
        } else {
            y as f64 / n as f64
        }
    });
    if regret {
        for (ci, (sessions, vendor)) in REGRET.iter().enumerate() {
            let sums = &regret_sums[ci];
            out.regret_rule.extend(sums.table(*sessions, *vendor, 0));
            out.regret_sales.extend(sums.table(*sessions, *vendor, 1));
            out.regret_base.extend(sums.table(*sessions, *vendor, 2));
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::liquidity::sim::Rng;

    #[test]
    fn steady_sales_cover_what_the_hours_at_the_front_say() {
        // Always at the front, the house selling at the rhythm's pace: a
        // day's window covers its expected sales exactly; never at the
        // front, nothing; at the front every other hour, about half.
        let always: Vec<Option<Copper>> = vec![Some(10_000); 96];
        let never: Vec<Option<Copper>> = (0..96).map(|h| Some(10_000 - h * 10)).collect();
        let half: Vec<Option<Copper>> = (0..96).map(|h| Some(if h % 2 == 1 { 9_000 } else { 10_000 })).collect();
        let pace: Vec<Option<f64>> = (0..96).map(|h| Some(48.0 / 24.0 * RHYTHM[(5 + h) % 24])).collect();
        assert!((coverage(&always, &pace, 5, 10, 24, 48.0).unwrap() - 1.0).abs() < 1e-9);
        assert_eq!(coverage(&never, &pace, 5, 10, 24, 48.0), Some(0.0));
        assert!((coverage(&half, &pace, 5, 10, 24, 48.0).unwrap() - 0.5).abs() < 0.05);
        // Lumpy: the day's 48 units in one hour at the front cover it too;
        // in an hour behind someone cheaper, nothing.
        let mut lump: Vec<Option<f64>> = vec![Some(0.0); 96];
        lump[20] = Some(48.0);
        assert!((coverage(&always, &lump, 5, 10, 24, 48.0).unwrap() - 1.0).abs() < 0.01);
        let mut behind = always.clone();
        behind[20] = Some(9_000);
        assert_eq!(coverage(&behind, &lump, 5, 10, 24, 48.0), Some(0.0));
        // An hour not observed counts at the pace; a window leaving the
        // history, or with a quarter of its hours unpriced, is none.
        let unseen: Vec<Option<f64>> = vec![None; 96];
        assert!((coverage(&always, &unseen, 5, 10, 24, 48.0).unwrap() - 1.0).abs() < 1e-9);
        assert_eq!(coverage(&always, &pace, 5, 80, 24, 48.0), None);
        let mut gaps = always.clone();
        for m in gaps.iter_mut().skip(11).take(7) {
            *m = None;
        }
        assert_eq!(coverage(&gaps, &pace, 5, 10, 24, 48.0), None);
        // The first listing alone: 10 units sell out at 2 an hour, 60 do not.
        let two: Vec<Option<f64>> = vec![Some(2.0); 96];
        assert_eq!(sells_out(&always, &two, 0, 0, 10.0, 48.0, 8), Some(true));
        assert_eq!(sells_out(&always, &two, 0, 0, 60.0, 48.0, 8), Some(false));
        assert_eq!(sells_out(&always, &two, 0, 90, 10.0, 48.0, 8), None);
        // The sales a day known at an hour: the week before it.
        let rates = trailing_rates(&two);
        assert_eq!(rates[10], None, "fewer than 24 hours observed");
        assert!((rates[30].unwrap() - 48.0).abs() < 1e-9);
        assert_eq!(trailing_rates(&vec![Some(0.0); 48])[40], None, "nothing sold: no rate");
        assert_eq!((tier(0.5), tier(5.0), tier(50.0), tier(500.0)), (0, 1, 2, 3));
    }

    #[test]
    fn the_curve_reads_its_points_and_draws_toward_its_tier() {
        // Coverage 0 half the time and 2 the other half.
        let c: Vec<f64> = (0..48).map(|i| if i % 2 == 0 { 0.0 } else { 2.0 }).collect();
        let curve = SalesCurve::from_coverages(&[c.clone(), c.clone(), c.clone()]).unwrap();
        assert!((curve.survival(24.0, 0.1) - 0.5).abs() < 1e-9);
        assert!((curve.survival(24.0, 2.0) - 0.5).abs() < 1e-9);
        assert!(curve.survival(24.0, 2.2) < 0.5 && curve.survival(24.0, 2.2) > 0.0);
        assert_eq!(curve.survival(24.0, 0.0), 1.0);
        assert!(curve.survival(24.0, 300.0) < 0.01);
        assert_eq!(SalesCurve::from_coverages(&[c.clone(), c.clone(), c[..20].to_vec()]), None, "under a day of 24-hour windows");
        // A lot of a tenth of the expected sales: the chance that the
        // coverage reaches 0.1.
        assert!((sales_chance(10, 0.0, 100.0 / 24.0, &curve, 24.0) - 0.5).abs() < 1e-9);
        assert_eq!(sales_chance(10, 0.0, 0.0, &curve, 24.0), 0.0);
        assert_eq!(sales_chance(0, 0.0, 1.0, &curve, 24.0), 1.0);
        // Drawn toward another by its days (two of 24-hour windows).
        let all = SalesCurve::from_coverages(&[vec![5.0; 48], vec![5.0; 48], vec![5.0; 48]]).unwrap();
        let s = curve.shrunk_toward(&all, 2.0);
        assert!((s.survival(24.0, 1.0) - (0.5 * 0.5 + 0.5 * 1.0)).abs() < 1e-9);
        let p = SalesCurve::pooled([&curve, &all]).unwrap();
        assert!((p.survival(24.0, 1.0) - 0.75).abs() < 1e-9 && p.windows[2] == 96);
    }

    #[test]
    fn the_recalibration_is_monotone_and_follows_the_outcomes() {
        // Said 0.8, sold half the time; said 0.2, sold half the time too.
        let mut cases = Vec::new();
        for i in 0..1_000 {
            cases.push((0.8, f64::from(u8::from(i % 2 == 0))));
            cases.push((0.2, f64::from(u8::from(i % 2 == 1))));
            cases.push((0.5, f64::from(u8::from(i % 10 < 7))));
        }
        let map = Recalibration::fit(cases);
        assert!((map.apply(0.2) - 0.5).abs() < 1e-9, "{map:?}");
        assert!(map.apply(0.5) >= map.apply(0.2) && map.apply(0.8) >= map.apply(0.5));
        assert!((map.apply(0.8) - 0.6).abs() < 1e-9, "the 0.5 and 0.8 blocks pooled: {map:?}");
        assert_eq!(Recalibration::default().apply(0.37), 0.37);
    }

    #[test]
    fn the_verdict_needs_both_wins_and_a_small_gap() {
        let score = |brier: f64, gap: f64| OddsScore { brier, gap: Some(gap) };
        let mut t = SalesOddsTest { enough: true, base: score(0.22, 0.02), rule: score(0.24, 0.30), sales: score(0.20, 0.06), ..Default::default() };
        assert_eq!(t.verdict(), OddsInUse::Sales);
        t.sales.gap = Some(0.12);
        assert_eq!(t.verdict(), OddsInUse::Base, "off by 12 points, and the rule loses to the base rate");
        t.rule.brier = 0.21;
        assert_eq!(t.verdict(), OddsInUse::Rule);
        t.sales = score(0.215, 0.05);
        assert_eq!(t.verdict(), OddsInUse::Rule, "better than the base rate, not than the rule");
        t.enough = false;
        t.sales = score(0.10, 0.01);
        assert_eq!(t.verdict(), OddsInUse::Rule, "too few listings: the rule stays");
    }

    /// A house whose truth is known: `items` items over `days` days, hour
    /// by hour. Each item sells `per_day` units a day on average (2 to 200),
    /// at the rhythm of the day; its lowest price is undercut at a pace of
    /// its own and comes back when the cheaper units are gone. `lumpy`: the
    /// units come with 1 to 24 buyers a day (each item its own), each
    /// taking several at once, so most hours of most items sell nothing;
    /// else every hour sells its share exactly.
    fn house(seed: u64, items: u32, days: usize, lumpy: bool) -> (BTreeMap<ItemId, Vec<Option<Copper>>>, BTreeMap<ItemId, Vec<Option<f64>>>) {
        let mut rng = Rng(seed);
        let hours = days * 24;
        let (mut series, mut sales) = (BTreeMap::new(), BTreeMap::new());
        for item in 0..items {
            let per_day = (2f64.ln() + rng.unit() * (200f64.ln() - 2f64.ln())).exp();
            let undercut = 0.05 + 0.75 * rng.unit();
            let back = 0.2 + 0.6 * rng.unit();
            let buyers = (24f64.ln() * rng.unit()).exp();
            let buyer = (per_day / buyers).max(1.0);
            let (mut price, base) = (10_000i64, 10_000i64);
            let (mut m, mut s) = (Vec::with_capacity(hours), Vec::with_capacity(hours));
            for h in 0..hours {
                let pace = per_day / 24.0 * RHYTHM[h % 24];
                let units = if lumpy {
                    if rng.unit() < (pace / buyer).min(1.0) {
                        (2.0 * buyer * rng.unit()).round().max(1.0)
                    } else {
                        0.0
                    }
                } else {
                    pace
                };
                if rng.unit() < undercut {
                    price -= 1 + (rng.unit() * 50.0) as i64;
                } else if price < base && rng.unit() < back {
                    price = base;
                }
                m.push(Some(price));
                s.push(Some(units));
            }
            series.insert(item, m);
            sales.insert(item, s);
        }
        (series, sales)
    }

    #[test]
    fn on_lumpy_sales_the_chance_from_the_hours_is_calibrated_and_beats_the_rule() {
        let (series, sales) = house(7, 40, 21, true);
        let t = sales_odds_test(&series, 0, 0, &sales, 0.1, true);
        assert!(t.enough && t.days_scored >= 8, "{} days scored, {} listings", t.days_scored, t.cases);
        let gap = t.sales.gap.unwrap();
        assert!(gap < 0.05, "calibrated where the truth is known: off by {gap:.3}; {t:?}");
        assert!(t.sales.brier < t.rule.brier - 0.01 && t.sales.brier < t.base.brier, "sales {:?} rule {:?} base {:?}", t.sales, t.rule, t.base);
        assert!(t.rule.gap.unwrap() > gap, "the steady rate is off where sales come in bursts: {:?}", t.rule);
        assert_eq!(t.in_use, OddsInUse::Sales);
        // The duration rule picks with it on the same days.
        assert_eq!((t.regret_rule.len(), t.regret_sales.len()), (6, 6));
    }

    #[test]
    fn on_steady_sales_the_chance_from_the_hours_is_no_worse() {
        let (series, sales) = house(11, 40, 21, false);
        let t = sales_odds_test(&series, 0, 0, &sales, 0.1, false);
        assert!(t.enough, "{} listings", t.cases);
        assert!(t.sales.brier <= t.rule.brier + 0.005, "sales {:?} rule {:?}", t.sales, t.rule);
        assert!(t.sales.gap.unwrap() < GAP_MAX, "{:?}", t.sales);
    }
}
