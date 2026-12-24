//! The walk-forward check of the partial pooling ([`crate::pool`]): the
//! 7-day forecast's one-step spread drawn toward its category's, against
//! the item's own, on the same forecasts; and the sales a day of an item
//! seen for a few hours drawn toward its category's, against its own.
//!
//! **The spread.** At every origin each item gets the forecast of the
//! walk-forward test (only the prices before it; with `history`, only its
//! last days of them, as an item new at the house would have), and the
//! spreads of every item forecast at that origin, at every house given,
//! make the levels the item's is drawn toward ([`crate::pool::Hierarchy`]:
//! nothing after the origin). The paths are the same, so the errors of
//! the price are too; the bands differ. Scored on each horizon:
//!
//! * the share of actual prices inside the 80 % and 95 % bands, with the
//!   widths in use ([`crate::forecast::DAILY_BANDS`]);
//! * the **interval score** of each band, `2 k s + (2 / α) · max(0, |e| −
//!   k s)` in log price (`e` the error, `k s` the half-width, `α` 0.2 or
//!   0.05): narrow bands score well, prices outside them badly, so a
//!   method cannot win by widening or by narrowing alone (a proper score
//!   for intervals, Gneiting and Raftery 2007);
//! * **out of sample**: each method's widths fitted on the first half of
//!   the origins (the quantile of `|e| / s` that held 80 % and 95 % there),
//!   scored on the second half.
//!
//! **The gate, fixed before looking at any result** ([`SpreadGate::passes`]):
//! on the second half, the 80 % interval score summed over 1, 3 and 7 days
//! ahead is lower with pooling and the 95 % interval of that ratio,
//! resampling the items, is wholly under 1; and at every horizon the
//! pooled bands' coverage of 80 % and 95 % strays from the nominal by no
//! more than 2 points beyond the own bands' (the interval score already
//! weighs coverage; this only bars a pooled band clearly worse placed).
//!
//! **Sales a day** ([`sales_gate`]): from an item's hourly sales, its rate
//! over its first `k` hours (6, 12, 24, 48), own and drawn toward its
//! category's over the same hours ([`crate::pool::RatePriors`]), against
//! its units over the 7 days that follow; scored by the mean absolute
//! error of `ln(1 + units a day)`. The same rule: lower with pooling, the
//! 95 % interval of the ratio under 1.

use std::collections::{BTreeMap, HashMap};

use serde::{Deserialize, Serialize};

use super::{median, quantile, BacktestSpec};
use crate::forecast::{forecast, spread_df, widths_at, DAILY_BANDS};
use crate::pool::{log_var_variance, Hierarchy, RatePriors, Row};
use crate::stats::PricePoint;
use crate::{ItemId, Timestamp, DAY};

/// The horizons the gate sums.
pub const GATE_HORIZONS: [usize; 3] = [1, 3, 7];
/// Grid points under which a forecast counts as short of history (three
/// weeks of days).
pub const SHORT: usize = 21;
/// The most a pooled band's coverage may stray from the nominal beyond the
/// own band's (2 points): about twice the chance spread of a coverage on
/// 2,500 forecasts, a convention.
pub const COVER_SLACK: f64 = 0.02;
/// Resamples of the items for the interval of the ratio.
const RESAMPLES: usize = 1_000;

/// One forecast's error at one horizon, with both spreads.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct SpreadCell {
    pub house: usize,
    pub item: ItemId,
    /// The origin (grid periods since the epoch).
    pub origin: i64,
    pub h: usize,
    /// `ln(actual) − ln(forecast)`.
    pub err: f64,
    pub own: f64,
    pub pooled: f64,
    /// The forecast's grid points.
    pub points: usize,
}

/// Every forecast of the walk-forward test of `houses` (name, raw price
/// points by item), its spread pooled per origin over the houses
/// ([module docs](self)). `category` names each item's category;
/// `history`, when given, the most days of prices a forecast is given.
pub fn spread_cells(houses: &[(String, BTreeMap<ItemId, Vec<PricePoint>>)], category: &dyn Fn(ItemId) -> String, spec: &BacktestSpec, history: Option<i64>) -> Vec<SpreadCell> {
    let step = spec.forecast.step_secs.max(1);
    let horizons: Vec<usize> = spec.horizons.iter().copied().filter(|h| *h >= 1 && *h <= spec.forecast.horizon).collect();
    // (origin) -> forecasts made there: (house, item, spread, points,
    // [(h, err)]).
    let mut by_origin: BTreeMap<i64, Vec<(usize, ItemId, f64, usize, Vec<(usize, f64)>)>> = BTreeMap::new();
    for (hi, (_, series)) in houses.iter().enumerate() {
        let mut periods: BTreeMap<ItemId, BTreeMap<i64, f64>> = BTreeMap::new();
        for (item, pts) in series {
            let mut by: BTreeMap<i64, Vec<f64>> = BTreeMap::new();
            for p in pts.iter().filter(|p| p.price > 0) {
                by.entry(p.at.div_euclid(step)).or_default().push((p.price as f64).ln());
            }
            if !by.is_empty() {
                periods.insert(*item, by.into_iter().map(|(b, mut v)| (b, median(&mut v))).collect());
            }
        }
        let Some(partial) = periods.values().filter_map(|p| p.keys().next_back().copied()).max() else { continue };
        for (item, by) in &periods {
            let keys: Vec<i64> = by.keys().copied().collect();
            if keys.len() <= spec.min_history.max(1) {
                continue;
            }
            let raw = &series[item];
            let mut origin = keys[spec.min_history.max(1) - 1] + 1;
            while origin <= partial {
                let o = origin;
                origin += spec.origin_every.max(1) as i64;
                if !by.contains_key(&(o - 1)) {
                    continue;
                }
                let targets: Vec<(usize, f64)> = horizons
                    .iter()
                    .filter_map(|&h| {
                        let t = o + h as i64 - 1;
                        (t < partial).then(|| by.get(&t).map(|a| (h, *a))).flatten()
                    })
                    .collect();
                if targets.is_empty() {
                    continue;
                }
                let start = o * step;
                let from = history.map_or(i64::MIN, |d| start - d * DAY);
                let known: Vec<PricePoint> = raw.iter().copied().filter(|p| p.at < start && p.at >= from).collect();
                let Some(f) = forecast(&known, spec.forecast) else { continue };
                if !(f.spread.is_finite() && f.spread > 0.0) {
                    continue;
                }
                let errs: Vec<(usize, f64)> = targets.iter().filter_map(|(h, a)| f.points.get(h - 1).map(|p| (*h, a - (p.mean.max(1) as f64).ln()))).collect();
                by_origin.entry(o).or_default().push((hi, *item, f.spread, f.observations, errs));
            }
        }
    }
    let mut cells = Vec::new();
    for (o, list) in by_origin {
        let rows: Vec<Row> = list
            .iter()
            .map(|(hi, item, s, n, _)| Row { house: houses[*hi].0.clone(), category: category(*item), item: *item, y: (s * s).ln(), v: log_var_variance(spread_df(*n)) })
            .collect();
        let levels = Hierarchy::fit(&rows);
        for ((hi, item, s, n, errs), row) in list.into_iter().zip(rows) {
            let pooled = (levels.pooled(&row.house, &row.category, row.y, row.v) / 2.0).exp();
            for (h, err) in errs {
                cells.push(SpreadCell { house: hi, item, origin: o, h, err, own: s, pooled, points: n });
            }
        }
    }
    cells
}

/// The interval score of a band of half-width `half` for an error `err`,
/// at level `1 − alpha`.
pub fn interval_score(err: f64, half: f64, alpha: f64) -> f64 {
    2.0 * half + 2.0 / alpha * (err.abs() - half).max(0.0)
}

/// Own and pooled, side by side.
pub type Pair = [f64; 2];

/// One horizon of the check, over all forecasts or over those short or
/// long of history.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct SpreadRow {
    pub h: usize,
    /// `all`, `short` (under [`SHORT`] grid points) or `long`.
    pub class: String,
    pub cells: usize,
    pub items: usize,
    /// Mean absolute log error of the price (the same for both: the paths
    /// do not change).
    pub mae: f64,
    /// With the widths in use: the coverage of the 80 % and 95 % bands
    /// and their mean interval scores, own and pooled.
    pub cover80: Pair,
    pub cover95: Pair,
    pub score80: Pair,
    pub score95: Pair,
    /// Out of sample (each method's widths fitted on the first half of the
    /// origins, scored on the second): the same four.
    pub oos_cells: usize,
    pub oos_cover80: Pair,
    pub oos_cover95: Pair,
    pub oos_score80: Pair,
    pub oos_score95: Pair,
    /// The widths that held 80 % and 95 % over every origin, own and
    /// pooled (in one-step spreads).
    pub needed80: Pair,
    pub needed95: Pair,
}

/// The check of the spread's pooling ([module docs](self)).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct SpreadGate {
    pub rows: Vec<SpreadRow>,
    /// Out of sample, the 80 % interval score summed over [`GATE_HORIZONS`]
    /// pooled over own, and its 95 % interval resampling the items.
    pub ratio: Option<f64>,
    pub ratio_ci: Option<(f64, f64)>,
    pub passes: bool,
}

fn row_of(h: usize, class: &str, cells: &[&SpreadCell], split: i64) -> SpreadRow {
    let n = cells.len().max(1) as f64;
    let mut out = SpreadRow { h, class: class.to_string(), cells: cells.len(), ..Default::default() };
    let mut items: Vec<(usize, ItemId)> = cells.iter().map(|c| (c.house, c.item)).collect();
    items.sort_unstable();
    items.dedup();
    out.items = items.len();
    out.mae = cells.iter().map(|c| c.err.abs()).sum::<f64>() / n;
    let (k80, k95) = widths_at(&DAILY_BANDS, h, DAY);
    for (m, s) in [|c: &SpreadCell| c.own, |c: &SpreadCell| c.pooled].iter().enumerate() {
        out.cover80[m] = cells.iter().filter(|c| c.err.abs() <= k80 * s(c)).count() as f64 / n;
        out.cover95[m] = cells.iter().filter(|c| c.err.abs() <= k95 * s(c)).count() as f64 / n;
        out.score80[m] = cells.iter().map(|c| interval_score(c.err, k80 * s(c), 0.2)).sum::<f64>() / n;
        out.score95[m] = cells.iter().map(|c| interval_score(c.err, k95 * s(c), 0.05)).sum::<f64>() / n;
        let mut z: Vec<f64> = cells.iter().map(|c| c.err.abs() / s(c)).collect();
        out.needed80[m] = quantile(&mut z, 0.80);
        out.needed95[m] = quantile(&mut z, 0.95);
        // Out of sample.
        let mut first: Vec<f64> = cells.iter().filter(|c| c.origin < split).map(|c| c.err.abs() / s(c)).collect();
        if first.is_empty() {
            continue;
        }
        let (f80, f95) = (quantile(&mut first.clone(), 0.80), quantile(&mut first, 0.95));
        let second: Vec<&&SpreadCell> = cells.iter().filter(|c| c.origin >= split).collect();
        let m2 = second.len().max(1) as f64;
        out.oos_cells = second.len();
        out.oos_cover80[m] = second.iter().filter(|c| c.err.abs() <= f80 * s(c)).count() as f64 / m2;
        out.oos_cover95[m] = second.iter().filter(|c| c.err.abs() <= f95 * s(c)).count() as f64 / m2;
        out.oos_score80[m] = second.iter().map(|c| interval_score(c.err, f80 * s(c), 0.2)).sum::<f64>() / m2;
        out.oos_score95[m] = second.iter().map(|c| interval_score(c.err, f95 * s(c), 0.05)).sum::<f64>() / m2;
    }
    out
}

/// The check on the cells of [`spread_cells`].
pub fn spread_gate(cells: &[SpreadCell]) -> SpreadGate {
    let mut out = SpreadGate::default();
    let mut origins: Vec<i64> = cells.iter().map(|c| c.origin).collect();
    origins.sort_unstable();
    origins.dedup();
    if origins.len() < 2 {
        return out;
    }
    let split = origins[origins.len() / 2];
    let mut hs: Vec<usize> = cells.iter().map(|c| c.h).collect();
    hs.sort_unstable();
    hs.dedup();
    for &h in &hs {
        let at: Vec<&SpreadCell> = cells.iter().filter(|c| c.h == h).collect();
        out.rows.push(row_of(h, "all", &at, split));
        let short: Vec<&SpreadCell> = at.iter().copied().filter(|c| c.points < SHORT).collect();
        let long: Vec<&SpreadCell> = at.iter().copied().filter(|c| c.points >= SHORT).collect();
        if !short.is_empty() {
            out.rows.push(row_of(h, "short", &short, split));
        }
        if !long.is_empty() {
            out.rows.push(row_of(h, "long", &long, split));
        }
    }
    // The ratio, item by item, with each method's widths fitted on the
    // first half at each horizon.
    let mut per_item: BTreeMap<(usize, ItemId), [f64; 2]> = BTreeMap::new();
    for &h in GATE_HORIZONS.iter().filter(|h| hs.contains(h)) {
        let at: Vec<&SpreadCell> = cells.iter().filter(|c| c.h == h).collect();
        for (m, s) in [|c: &SpreadCell| c.own, |c: &SpreadCell| c.pooled].iter().enumerate() {
            let mut first: Vec<f64> = at.iter().filter(|c| c.origin < split).map(|c| c.err.abs() / s(c)).collect();
            if first.is_empty() {
                continue;
            }
            let f80 = quantile(&mut first, 0.80);
            for c in at.iter().filter(|c| c.origin >= split) {
                per_item.entry((c.house, c.item)).or_default()[m] += interval_score(c.err, f80 * s(c), 0.2);
            }
        }
    }
    let items: Vec<[f64; 2]> = per_item.into_values().collect();
    let (own, pooled) = items.iter().fold((0.0, 0.0), |a, x| (a.0 + x[0], a.1 + x[1]));
    out.ratio = (own > 0.0).then_some(pooled / own);
    out.ratio_ci = ratio_interval(&items);
    let covers = out.rows.iter().filter(|r| r.class == "all" && GATE_HORIZONS.contains(&r.h)).all(|r| {
        let off = |c: Pair, nominal: f64| ((c[1] - nominal).abs(), (c[0] - nominal).abs());
        let (p80, o80) = off(r.oos_cover80, 0.80);
        let (p95, o95) = off(r.oos_cover95, 0.95);
        p80 <= o80 + COVER_SLACK && p95 <= o95 + COVER_SLACK
    });
    out.passes = covers && out.ratio_ci.is_some_and(|(_, hi)| hi < 1.0);
    out
}

/// 95 % interval of `Σ x[1] / Σ x[0]` resampling the items (deterministic).
pub fn ratio_interval(items: &[[f64; 2]]) -> Option<(f64, f64)> {
    if items.len() < 20 {
        return None;
    }
    let mut seed: u64 = 0x2545_f491_4f6c_dd1d;
    let mut next = || {
        seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        ((seed >> 33) as usize) % items.len()
    };
    let mut ratios = Vec::with_capacity(RESAMPLES);
    for _ in 0..RESAMPLES {
        let (mut a, mut b) = (0.0, 0.0);
        for _ in 0..items.len() {
            let x = items[next()];
            a += x[0];
            b += x[1];
        }
        if a > 0.0 {
            ratios.push(b / a);
        }
    }
    if ratios.is_empty() {
        return None;
    }
    let lo = quantile(&mut ratios.clone(), 0.025);
    Some((lo, quantile(&mut ratios, 0.975)))
}

// ------------------------------------------------------------ sales a day

/// Hours of an item's own sales the sales check gives it.
pub const SALES_HOURS: [usize; 4] = [6, 12, 24, 48];
/// Days that follow, the rate scored against.
pub const SALES_AHEAD_DAYS: usize = 7;

/// One length of the sales check.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct SalesRow {
    pub hours: usize,
    pub items: usize,
    /// Item and origin pairs scored.
    pub cases: usize,
    /// Mean absolute error of `ln(1 + units a day)`, own and pooled.
    pub mae: Pair,
    pub ratio: Option<f64>,
    pub ratio_ci: Option<(f64, f64)>,
    /// Cases with no sale in their hours, and their error own and pooled.
    pub zero_items: usize,
    pub zero_mae: Pair,
}

/// The sales check ([module docs](self)).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct SalesGate {
    pub rows: Vec<SalesRow>,
    pub passes: bool,
}

/// The sales check on hourly sales: `sales` per item, one slot per hour
/// (`None` where the hour was not observed), all from the same first hour.
/// From every origin a week apart, each item's next `k` hours (half of
/// them observed at least) give its own rate, and the priors are fitted
/// on every item's same hours (nothing after them); the rate is scored
/// against the item's units a day over the week after them. The interval
/// resamples the items (an item's origins together).
pub fn sales_gate(sales: &BTreeMap<ItemId, Vec<Option<u64>>>, category: &dyn Fn(ItemId) -> String) -> SalesGate {
    sales_gate_with(sales, category, &SALES_HOURS, SALES_AHEAD_DAYS * 24)
}

/// [`sales_gate`] with other lengths of an item's own hours, and `ahead`
/// hours scored after them.
pub fn sales_gate_with(sales: &BTreeMap<ItemId, Vec<Option<u64>>>, category: &dyn Fn(ItemId) -> String, lengths: &[usize], ahead: usize) -> SalesGate {
    let mut out = SalesGate::default();
    let ahead = ahead.max(1);
    let len = sales.values().map(|v| v.len()).max().unwrap_or(0);
    for &k in lengths {
        let mut per_item: BTreeMap<ItemId, [f64; 2]> = BTreeMap::new();
        let (mut cases, mut zero) = (0usize, (0usize, [0.0f64; 2]));
        let mut o = 0;
        while o + k + ahead <= len {
            let mut rows: Vec<(ItemId, String, f64, f64, f64)> = Vec::new();
            for (item, hours) in sales {
                let first: Vec<u64> = hours.iter().skip(o).take(k).flatten().copied().collect();
                let after: Vec<u64> = hours.iter().skip(o + k).take(ahead).flatten().copied().collect();
                if first.len() * 2 < k || after.len() * 2 < ahead {
                    continue;
                }
                let units = first.iter().sum::<u64>() as f64;
                let days = first.len() as f64 / 24.0;
                let truth = after.iter().sum::<u64>() as f64 / (after.len() as f64 / 24.0);
                rows.push((*item, category(*item), units, days, truth));
            }
            o += ahead;
            if rows.len() < 20 {
                continue;
            }
            let priors = RatePriors::fit(&rows.iter().map(|(_, c, u, d, _)| (c.clone(), *u, *d)).collect::<Vec<_>>());
            for (item, c, u, d, truth) in &rows {
                let own = u / d;
                let pooled = priors.pooled(c, *u, *d).unwrap_or(own);
                let e = [(own.ln_1p() - truth.ln_1p()).abs(), (pooled.ln_1p() - truth.ln_1p()).abs()];
                if *u == 0.0 {
                    zero.0 += 1;
                    zero.1[0] += e[0];
                    zero.1[1] += e[1];
                }
                let x = per_item.entry(*item).or_default();
                x[0] += e[0];
                x[1] += e[1];
                cases += 1;
            }
        }
        if cases == 0 {
            continue;
        }
        let errs: Vec<[f64; 2]> = per_item.into_values().collect();
        let n = cases as f64;
        let (a, b) = errs.iter().fold((0.0, 0.0), |s, e| (s.0 + e[0], s.1 + e[1]));
        out.rows.push(SalesRow {
            hours: k,
            items: errs.len(),
            cases,
            mae: [a / n, b / n],
            ratio: (a > 0.0).then_some(b / a),
            ratio_ci: ratio_interval(&errs),
            zero_items: zero.0,
            zero_mae: if zero.0 > 0 { [zero.1[0] / zero.0 as f64, zero.1[1] / zero.0 as f64] } else { [0.0; 2] },
        });
    }
    out.passes = !out.rows.is_empty() && out.rows.iter().all(|r| r.ratio_ci.is_some_and(|(_, hi)| hi < 1.0));
    out
}

/// The hours of `points` (an item's hourly sales: hour start, units), one
/// slot per hour from `from` for `hours` hours.
pub fn hourly_slots(points: &[(Timestamp, Option<u64>)], from: Timestamp, hours: usize) -> Vec<Option<u64>> {
    let mut v = vec![None; hours];
    let idx: HashMap<i64, Option<u64>> = points.iter().map(|(at, u)| ((at - from).div_euclid(3_600), *u)).collect();
    for (i, slot) in v.iter_mut().enumerate() {
        if let Some(u) = idx.get(&(i as i64)) {
            *slot = *u;
        }
    }
    v
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::forecast::ForecastSpec;

    struct Lcg(u64);
    impl Lcg {
        fn next(&mut self) -> f64 {
            self.0 = self.0.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
            (self.0 >> 11) as f64 / (1u64 << 53) as f64
        }
        fn normal(&mut self) -> f64 {
            let (u, v) = (self.next().max(1e-12), self.next());
            (-2.0 * u.ln()).sqrt() * (2.0 * std::f64::consts::PI * v).cos()
        }
    }

    /// Items whose daily prices wander around a level with a spread that is
    /// the same for every item of a category (herbs calm, gear wild): an
    /// item's own spread on a few weeks is noisy, its category's is not.
    fn market(rng: &mut Lcg, items: u32, days: i64) -> BTreeMap<ItemId, Vec<PricePoint>> {
        let mut out = BTreeMap::new();
        for i in 0..items {
            let sd = if i % 2 == 0 { 0.05 } else { 0.25 };
            let level = (1_000.0 + 50.0 * i as f64).ln();
            let mut x = 0.0f64;
            let pts = (0..days)
                .map(|d| {
                    x = 0.5 * x + sd * rng.normal();
                    PricePoint { at: d * DAY + 3_600, price: (level + x).exp().round() as i64 }
                })
                .collect();
            out.insert(i, pts);
        }
        out
    }

    #[test]
    fn pooling_the_spread_toward_the_category_wins_where_it_is_true() {
        let mut rng = Lcg(11);
        let houses = vec![("a".to_string(), market(&mut rng, 150, 40)), ("b".to_string(), market(&mut rng, 150, 40))];
        let spec = BacktestSpec { forecast: ForecastSpec::DAILY, horizons: vec![1, 3, 7], min_history: 10, origin_every: 1, median_window: 7, targets_from: None };
        let cat = |i: ItemId| if i % 2 == 0 { "calm".to_string() } else { "wild".to_string() };
        let cells = spread_cells(&houses, &cat, &spec, Some(12));
        assert!(!cells.is_empty());
        // The paths are the same: only the bands differ.
        let g = spread_gate(&cells);
        let r1 = g.rows.iter().find(|r| r.h == 1 && r.class == "all").unwrap();
        assert!(r1.oos_score80[1] < r1.oos_score80[0], "{r1:?}");
        assert!(g.ratio.unwrap() < 1.0 && g.ratio_ci.unwrap().1 < 1.0, "{:?} {:?}", g.ratio, g.ratio_ci);
        assert!(g.passes, "{:?}", g.rows);
        // No look-ahead: a forecast's spread uses only the prices before
        // its origin (moving a later price changes no earlier cell).
        let mut later = houses.clone();
        for pts in later[0].1.values_mut() {
            if let Some(p) = pts.last_mut() {
                p.price *= 3;
            }
        }
        let again = spread_cells(&later, &cat, &spec, Some(12));
        let last = cells.iter().map(|c| c.origin).max().unwrap();
        let keep = |v: &[SpreadCell]| v.iter().filter(|c| c.origin < last - 7).map(|c| (c.item, c.origin, c.h, c.own.to_bits())).collect::<Vec<_>>();
        assert_eq!(keep(&cells), keep(&again));
    }

    #[test]
    fn categories_that_mean_nothing_do_not_pass() {
        // Every item its own spread, drawn from a wide range: the category
        // says nothing, so pooling cannot clearly win.
        let mut rng = Lcg(5);
        let mut series = BTreeMap::new();
        for i in 0..80u32 {
            let sd = 0.02 + 0.4 * rng.next();
            let mut x = 0.0f64;
            let pts = (0..45)
                .map(|d| {
                    x = 0.5 * x + sd * rng.normal();
                    PricePoint { at: d * DAY + 3_600, price: (1_000.0f64.ln() + x).exp().round() as i64 }
                })
                .collect();
            series.insert(i, pts);
        }
        let spec = BacktestSpec { forecast: ForecastSpec::DAILY, horizons: vec![1, 3, 7], min_history: 30, origin_every: 1, median_window: 7, targets_from: None };
        let cells = spread_cells(&[("a".to_string(), series)], &|_| "one".to_string(), &spec, None);
        let g = spread_gate(&cells);
        assert!(!g.passes || g.ratio.unwrap() > 0.97, "{:?} {:?}", g.ratio, g.ratio_ci);
    }

    #[test]
    fn interval_scores_by_hand() {
        assert_eq!(interval_score(0.1, 0.2, 0.2), 0.4);
        assert!((interval_score(0.3, 0.2, 0.2) - (0.4 + 10.0 * 0.1)).abs() < 1e-12);
        assert!((interval_score(-0.3, 0.2, 0.05) - (0.4 + 40.0 * 0.1)).abs() < 1e-12);
    }

    #[test]
    fn a_rate_seen_for_hours_is_better_pooled() {
        // Items selling 0.5 to 20 an hour by category, Poisson: a few hours
        // of an item's own are noisy; its category says more.
        let mut rng = Lcg(3);
        let mut sales = BTreeMap::new();
        for i in 0..200u32 {
            let base = if i % 2 == 0 { 0.3 } else { 4.0 };
            let lambda = base * (0.7 + 0.6 * rng.next());
            let hours: Vec<Option<u64>> = (0..(48 + 7 * 24))
                .map(|_| {
                    // Poisson by inversion.
                    let (mut k, mut p, u) = (0u64, (-lambda).exp(), rng.next());
                    let mut cdf = p;
                    while u > cdf && k < 200 {
                        k += 1;
                        p *= lambda / k as f64;
                        cdf += p;
                    }
                    Some(k)
                })
                .collect();
            sales.insert(i, hours);
        }
        let g = sales_gate(&sales, &|i| if i % 2 == 0 { "slow".into() } else { "fast".into() });
        let six = g.rows.iter().find(|r| r.hours == 6).unwrap();
        assert!(six.mae[1] < six.mae[0], "{six:?}");
        assert!(six.zero_items > 0 && six.zero_mae[1] < six.zero_mae[0], "{six:?}");
        assert!(g.passes, "{:?}", g.rows);
        assert_eq!(hourly_slots(&[(3_600, Some(2)), (10_800, Some(1))], 0, 4), vec![None, Some(2), None, Some(1)]);
    }
}
