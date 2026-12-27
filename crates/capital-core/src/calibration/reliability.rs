//! Reliability tables: when a figure says 80 %, how often it happened.
//!
//! Each row is a claim the product makes, the share it says (`said`) and
//! the share of the cases that came out as it said (`came`), with how many
//! cases and items it rests on and a 95 % interval of `came` that resamples
//! the items (one item's cases are not independent: the same prices, day
//! after day). A row with fewer than [`MIN_CASES`] cases is kept, but
//! marked as too few to read ([`Row::enough`]); nothing is filled in.
//!
//! * **The 7-day forecast's bands** ([`forecast_bands`]): the share of the
//!   prices that came inside the 80 % and 95 % bands, 1, 3 and 7 days
//!   ahead, on the walk-forward test ([`crate::backtest::pool`]'s cells:
//!   each forecast knows only the prices before it), the bands as the
//!   product builds them (the spread pooled toward its category's, the
//!   widths in use).
//! * **The usual day of sales** ([`sales_range`]): "about 40 a day
//!   (25–60)", the range of [`crate::velocity::daily_sales`]: the lowest
//!   and highest of three or four days, the second-lowest and
//!   second-highest of five to seven. On days that vary at random, a new
//!   day falls between the `i`-th and `j`-th of `n` with chance `(j − i) /
//!   (n + 1)`: 50 % for three days, 60 % for four, 33 %, 43 % and 50 % for
//!   five, six and seven. Scored on the day after the days counted.
//! * **The odds of a gold goal** ([`goal_odds`]): by class of odds said,
//!   on simulated players whose outcome is known (not real players: no
//!   record of real goals is public), from [`crate::goal::sim::gate`].
//! * **The chance of selling** ([`sell_chance`]): by class of chance said,
//!   on real auctions put at the lowest price and followed to their end;
//!   the interval resamples the houses.

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};

use crate::backtest::pool::SpreadCell;
use crate::forecast::{widths_at, POOLED_DAILY_BANDS};
use crate::velocity::{daily_sales, DAY_MIN_SHARE};
use crate::ItemId;

/// Cases a row needs before its share is read. A convention: under it,
/// one share in ten moves it by more than the gaps worth reading.
pub const MIN_CASES: usize = 200;
/// Auctions sold over the days counted before the pages give a range
/// rather than a word (the website's rule: "a few a day", "rarely").
pub const RANGE_MIN_AUCTIONS: u32 = 10;
/// Resamples of the items for a row's interval.
const RESAMPLES: usize = 500;

/// One claim and how often it came true.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Row {
    /// What is said: `1 day ahead, 80 % band`.
    pub label: String,
    /// The horizon in days, or the days counted (sales), or 0.
    pub group: u32,
    /// The share said (0 to 1).
    pub said: f64,
    pub cases: usize,
    pub items: usize,
    /// The share that came out as said, and its 95 % interval.
    pub came: f64,
    pub ci: Option<(f64, f64)>,
}

impl Row {
    /// Whether the row has the cases to be read ([`MIN_CASES`]).
    pub fn enough(&self) -> bool {
        self.cases >= MIN_CASES
    }
}

/// The real auctions of one house whose chance of selling said fell in one
/// place: the hours, the chance said on average, the auctions, those sold.
pub type SellCount = (u32, f64, usize, usize);

/// The table of the chance of selling within 2, 8 and 24 hours, by tenths
/// of the chance said taken two by two, from each house's counts.
pub fn sell_chance(houses: &[Vec<SellCount>]) -> Vec<Row> {
    let mut out = Vec::new();
    for hours in crate::lives::HORIZONS {
        for k in 0..5u32 {
            let class = |p: f64| ((p * 5.0) as u32).min(4) == k;
            let mut per_house: Vec<(usize, usize)> = Vec::new();
            let mut said = 0.0;
            for h in houses {
                let of: Vec<&SellCount> = h.iter().filter(|c| c.0 == hours && class(c.1)).collect();
                said += of.iter().map(|c| c.1 * c.2 as f64).sum::<f64>();
                per_house.push(of.iter().fold((0, 0), |a, c| (a.0 + c.3, a.1 + c.2)));
            }
            per_house.retain(|h| h.1 > 0);
            let (sold, cases) = per_house.iter().fold((0, 0), |a, h| (a.0 + h.0, a.1 + h.1));
            if cases == 0 {
                continue;
            }
            out.push(Row {
                label: format!("sold within {hours} h, said {}-{} %", k * 20, k * 20 + 20),
                group: hours,
                said: said / cases as f64,
                cases,
                items: per_house.len(),
                came: sold as f64 / cases as f64,
                ci: interval(&per_house),
            });
        }
    }
    out
}

/// A row from each item's (cases inside, cases), the interval resampling
/// the items.
fn row(label: String, group: u32, said: f64, per_item: &BTreeMap<(usize, ItemId), (usize, usize)>) -> Row {
    let v: Vec<(usize, usize)> = per_item.values().copied().filter(|x| x.1 > 0).collect();
    let (hits, cases) = v.iter().fold((0, 0), |a, x| (a.0 + x.0, a.1 + x.1));
    Row { label, group, said, cases, items: v.len(), came: if cases > 0 { hits as f64 / cases as f64 } else { 0.0 }, ci: interval(&v) }
}

/// 95 % interval of `Σ hits / Σ cases` resampling the items
/// (deterministic); none under 20 items.
fn interval(v: &[(usize, usize)]) -> Option<(f64, f64)> {
    if v.len() < 20 {
        return None;
    }
    let mut seed: u64 = 0x9e37_79b9_7f4a_7c15;
    let mut shares = Vec::with_capacity(RESAMPLES);
    for _ in 0..RESAMPLES {
        let (mut h, mut n) = (0usize, 0usize);
        for _ in 0..v.len() {
            seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
            let x = v[((seed >> 33) as usize) % v.len()];
            h += x.0;
            n += x.1;
        }
        if n > 0 {
            shares.push(h as f64 / n as f64);
        }
    }
    if shares.is_empty() {
        return None;
    }
    let lo = super::quantile(&mut shares.clone(), 0.025);
    Some((lo, super::quantile(&mut shares, 0.975)))
}

/// The forecast's bands on the walk-forward cells ([module docs](self)),
/// with the pooled spread: per horizon, the 80 % and 95 % bands.
pub fn forecast_bands(cells: &[SpreadCell]) -> Vec<Row> {
    let mut out = Vec::new();
    for h in [1usize, 3, 7] {
        let (k80, k95) = widths_at(&POOLED_DAILY_BANDS, h, crate::DAY);
        for (said, k) in [(0.80, k80), (0.95, k95)] {
            let mut per_item: BTreeMap<(usize, ItemId), (usize, usize)> = BTreeMap::new();
            for c in cells.iter().filter(|c| c.h == h) {
                let e = per_item.entry((c.house, c.item)).or_default();
                e.0 += usize::from(c.err.abs() <= k * c.pooled);
                e.1 += 1;
            }
            let days = if h == 1 { "1 day".to_string() } else { format!("{h} days") };
            out.push(row(format!("{days} ahead, {:.0} % band", said * 100.0), h as u32, said, &per_item));
        }
    }
    out
}

/// The share of new days the range of `n` days holds on days that vary at
/// random ([module docs](self)).
pub fn range_nominal(n: usize) -> Option<f64> {
    match n {
        3 | 4 => Some((n as f64 - 1.0) / (n as f64 + 1.0)),
        5..=7 => Some((n as f64 - 3.0) / (n as f64 + 1.0)),
        _ => None,
    }
}

/// One house's days of sales, oldest first: per day, the share of the
/// day's sales its scans covered and, by item, the units and auctions sold
/// (the collector's `days`, [`crate::velocity::rhythm_share`]).
pub type SalesDays = Vec<(f64, BTreeMap<ItemId, (u64, u32)>)>;

/// The usual day of sales on each house's days ([module docs](self)): for
/// each complete day after three that count, every item with a range (at
/// least [`RANGE_MIN_AUCTIONS`] auctions over the days before) scored on
/// whether that day's total fell inside it. The last day (still going on)
/// is never a target. Rows by days counted (3 to 7).
pub fn sales_range(houses: &[SalesDays]) -> Vec<Row> {
    let mut by_n: BTreeMap<usize, BTreeMap<(usize, ItemId), (usize, usize)>> = BTreeMap::new();
    for (house, days) in houses.iter().enumerate() {
        let n = days.len();
        for t in 1..n.saturating_sub(1) {
            let (share, sold) = &days[t];
            if *share < DAY_MIN_SHARE {
                continue;
            }
            let before = &days[..t];
            let items: std::collections::BTreeSet<ItemId> = before.iter().flat_map(|(_, m)| m.keys().copied()).collect();
            for item in items {
                let window: Vec<(f64, u64, u32)> = before.iter().map(|(s, m)| m.get(&item).map_or((*s, 0, 0), |(u, a)| (*s, *u, *a))).collect();
                let Some(d) = daily_sales(&window) else { continue };
                let (Some(lo), Some(hi)) = (d.low, d.high) else { continue };
                if d.auctions < RANGE_MIN_AUCTIONS {
                    continue;
                }
                let total = sold.get(&item).map_or(0, |x| x.0) as f64 / share;
                let e = by_n.entry(d.days as usize).or_default().entry((house, item)).or_default();
                e.0 += usize::from(lo <= total && total <= hi);
                e.1 += 1;
            }
        }
    }
    by_n.into_iter()
        .filter_map(|(n, per_item)| Some(row(format!("{n} days counted"), n as u32, range_nominal(n)?, &per_item)))
        .collect()
}

/// The odds of a gold goal by class of odds said, on simulated players
/// ([module docs](self)): the odds the product gives, on the players with
/// no big purchase ahead.
pub fn goal_odds(report: &crate::goal::sim::GateReport) -> Vec<Row> {
    let Some((_, scores)) = report.groups.first() else { return Vec::new() };
    let Some(odds) = scores.iter().find(|m| m.method == crate::goal::sim::Method::Odds.label()) else { return Vec::new() };
    odds.words
        .iter()
        .map(|c| Row { label: c.label.clone(), group: 0, said: c.said, cases: c.cases, items: c.cases, came: c.came, ci: wilson(c.came, c.cases) })
        .collect()
}

/// The 95 % Wilson interval of a share of `n` independent cases (each
/// simulated player is one).
pub fn wilson(p: f64, n: usize) -> Option<(f64, f64)> {
    if n == 0 {
        return None;
    }
    let (n, z) = (n as f64, 1.959_964);
    let d = 1.0 + z * z / n;
    let c = (p + z * z / (2.0 * n)) / d;
    let h = z * (p * (1.0 - p) / n + z * z / (4.0 * n * n)).sqrt() / d;
    Some(((c - h).max(0.0), (c + h).min(1.0)))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn cell(item: ItemId, h: usize, err: f64, s: f64) -> SpreadCell {
        SpreadCell { house: 0, item, origin: 0, h, err, own: s, pooled: s, points: 30 }
    }

    #[test]
    fn a_band_that_holds_eight_in_ten_reads_so() {
        // 300 items, each with ten forecasts a day ahead: 8 of 10 errors
        // inside the 80 % band (half-width 1.19 spreads), 2 far outside.
        let mut cells = Vec::new();
        for i in 0..300 {
            for k in 0..10 {
                cells.push(cell(i, 1, if k < 8 { 0.5 } else { 5.0 }, 1.0));
            }
        }
        let rows = forecast_bands(&cells);
        let r80 = rows.iter().find(|r| r.group == 1 && r.said == 0.80).unwrap();
        assert_eq!((r80.cases, r80.items), (3_000, 300));
        assert!((r80.came - 0.8).abs() < 1e-12);
        let (lo, hi) = r80.ci.unwrap();
        assert!(lo <= 0.8 && 0.8 <= hi);
        assert!(r80.enough());
        // No cell three days ahead: a row of no cases, never a share made up.
        let r3 = rows.iter().find(|r| r.group == 3 && r.said == 0.80).unwrap();
        assert_eq!((r3.cases, r3.came, r3.ci), (0, 0.0, None));
        assert!(!r3.enough());
    }

    #[test]
    fn the_chance_of_selling_is_read_by_what_was_said() {
        // Two houses: at 0.6 the first sells 50 of 100, the second 70 of
        // 100; at 0.1 one house sells 30 of 100.
        let rows = sell_chance(&[vec![(2, 0.6, 100, 50), (2, 0.1, 100, 30)], vec![(2, 0.7, 100, 70)]]);
        assert_eq!(rows.len(), 2, "{rows:?}");
        assert_eq!((rows[0].group, rows[0].cases, rows[0].items), (2, 100, 1));
        assert!((rows[0].came - 0.30).abs() < 1e-9 && rows[0].ci.is_none());
        assert!((rows[1].said - 0.65).abs() < 1e-9 && (rows[1].came - 0.60).abs() < 1e-9 && rows[1].enough());
    }

    #[test]
    fn the_usual_day_is_scored_on_the_day_after() {
        assert_eq!(range_nominal(3), Some(0.5));
        assert_eq!(range_nominal(4), Some(0.6));
        assert_eq!(range_nominal(7), Some(0.5));
        assert_eq!(range_nominal(2), None);
        // Five days: 10, 20, 30 (range 10 to 30 on three days), then 25
        // (inside), then 100 (outside the range of four days, 10 to 30),
        // then today (never a target).
        let day = |u: u64| (1.0, BTreeMap::from([(7u32, (u, 5u32))]));
        let days: SalesDays = vec![day(10), day(20), day(30), day(25), day(100), day(1)];
        let rows = sales_range(&[days]);
        let three = rows.iter().find(|r| r.group == 3).unwrap();
        assert_eq!((three.cases, three.came), (1, 1.0));
        let four = rows.iter().find(|r| r.group == 4).unwrap();
        assert_eq!((four.cases, four.came), (1, 0.0));
        assert!(!four.enough());
        // Too few auctions for a range: no case.
        let thin = |u: u64| (1.0, BTreeMap::from([(7u32, (u, 1u32))]));
        assert!(sales_range(&[vec![thin(1), thin(2), thin(3), thin(2), thin(9)]]).is_empty());
    }

    #[test]
    fn wilson_by_hand() {
        let (lo, hi) = wilson(0.5, 100).unwrap();
        assert!((lo - 0.4038).abs() < 1e-3 && (hi - 0.5962).abs() < 1e-3, "{lo} {hi}");
        assert_eq!(wilson(0.5, 0), None);
    }
}
