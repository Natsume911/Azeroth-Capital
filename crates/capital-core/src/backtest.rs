//! Walk-forward backtest of the price forecast, and of the price the
//! decisions expect to sell at, on a market's own stored history.
//!
//! For every item and every origin the forecast is given only the prices
//! known before the origin, as the app would have had them then, and is
//! scored against the prices that followed. Beside it, on the very same
//! cells, the baselines fixed before looking at any result:
//!
//! * **naive**: the price stays where it is (the last known period's);
//! * **median**: the median of the last week (of the last day, hourly);
//! * **mix**: half-way between the two (in log price).
//!
//! and the **sale** price the trades, the bargains and the value of goods
//! sold off count on ([`crate::pricing::expected_sale`]), from the last
//! price and the usual one as the store works it out. Which price decides
//! better, kind of decision by kind, is the decision test's to say
//! ([`decisions`]).
//!
//! Errors are absolute differences of log prices: 0.10 is about 10 % off,
//! whatever the item costs. Ratios are summed errors over the naive one's
//! on the same cells: under 1 beats "the price stays where it is" (the
//! relative MAE, which is the MASE against that benchmark). The period the
//! data ends in is still going on (a partial day): it is never a target.

use std::collections::{BTreeMap, HashMap};

use serde::{Deserialize, Serialize};

pub mod bands;
pub mod decisions;
pub mod pool;
pub mod supply;

use crate::forecast::{forecast, Confidence, ForecastSpec};
use crate::money::Copper;
use crate::pricing::expected_sale;
use crate::stats::{median_of_days, PricePoint};
use crate::{ItemId, Timestamp, DAY};

/// A forecast is said to call a move when it expects at least this much.
const MOVE: f64 = 0.10;
/// Cells where the last price stands this far above the usual one: what a
/// choice of the dearest items picks (the plan, the trades). The price the
/// decisions count on must hold there above all.
const DEAR: f64 = 1.25;
/// Resamples of the items for the intervals of the ratios.
const RESAMPLES: usize = 200;

/// What is tested, and on which grid.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct BacktestSpec {
    pub forecast: ForecastSpec,
    /// Horizons scored, in grid steps.
    pub horizons: Vec<usize>,
    /// Periods with a price an item needs before its first origin.
    pub min_history: usize,
    /// Grid steps from one origin to the next.
    pub origin_every: usize,
    /// Grid steps of the median baseline.
    pub median_window: usize,
    /// Only targets from this time on are scored (a holdout); the forecasts
    /// still know everything before their origin.
    pub targets_from: Option<Timestamp>,
}

impl BacktestSpec {
    /// The 7-day forecast from daily prices: 1, 3 and 7 days ahead, from
    /// every day after two weeks of history, against the week's median.
    pub fn daily() -> BacktestSpec {
        BacktestSpec { forecast: ForecastSpec::DAILY, horizons: vec![1, 3, 7], min_history: 14, origin_every: 1, median_window: 7, targets_from: None }
    }

    /// The 24-hour forecast from hourly prices: 1, 6, 12 and 24 hours
    /// ahead, from every third hour after three days, against the median of
    /// the last 24 hours.
    pub fn hourly() -> BacktestSpec {
        BacktestSpec { forecast: ForecastSpec::HOURLY, horizons: vec![1, 6, 12, 24], min_history: 72, origin_every: 3, median_window: 24, targets_from: None }
    }
}

/// Summed absolute log errors of the forecast and of each baseline, on the
/// same cells.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Errors {
    pub cells: usize,
    pub forecast: f64,
    pub naive: f64,
    pub median: f64,
    pub mix: f64,
    pub sale: f64,
}

impl Errors {
    fn add(&mut self, e: &[f64; 5]) {
        self.cells += 1;
        self.forecast += e[0];
        self.naive += e[1];
        self.median += e[2];
        self.mix += e[3];
        self.sale += e[4];
    }

    fn ratio(a: f64, b: f64) -> Option<f64> {
        (b > 0.0).then_some(a / b)
    }

    /// Mean absolute log error of "the price stays where it is".
    pub fn naive_mae(&self) -> Option<f64> {
        (self.cells > 0).then_some(self.naive / self.cells as f64)
    }

    pub fn forecast_vs_naive(&self) -> Option<f64> {
        Self::ratio(self.forecast, self.naive)
    }

    pub fn median_vs_naive(&self) -> Option<f64> {
        Self::ratio(self.median, self.naive)
    }

    pub fn mix_vs_naive(&self) -> Option<f64> {
        Self::ratio(self.mix, self.naive)
    }

    pub fn sale_vs_naive(&self) -> Option<f64> {
        Self::ratio(self.sale, self.naive)
    }

    pub fn forecast_vs_mix(&self) -> Option<f64> {
        Self::ratio(self.forecast, self.mix)
    }
}

/// One horizon over every item.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct HorizonScore {
    pub horizon: usize,
    /// Origins with at least one cell scored.
    pub origins: usize,
    pub errors: Errors,
    /// Share of the actual prices inside the forecast's 80 % and 95 % bands.
    pub coverage80: f64,
    pub coverage95: f64,
    /// Median ratio of the 80 % band's top to its bottom.
    pub width80: f64,
    /// How wide the bands would have to be to hold 80 % and 95 % of the
    /// actual prices, in units of the forecast's one-step spread (normal
    /// bands on a random walk: 1.28 √h and 1.96 √h).
    pub needed80: f64,
    pub needed95: f64,
    /// 95 % intervals of the ratios, resampling the items.
    pub forecast_vs_naive_ci: Option<(f64, f64)>,
    pub forecast_vs_mix_ci: Option<(f64, f64)>,
    pub sale_vs_naive_ci: Option<(f64, f64)>,
    /// Cells where the forecast called a move of 10 % or more, and how many
    /// went its way; the same for the mix.
    pub moves_called: usize,
    pub moves_right: usize,
    pub mix_moves_called: usize,
    pub mix_moves_right: usize,
}

/// A horizon over part of the items: a confidence label, a model, a
/// liquidity tier, the dear items.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct GroupScore {
    pub group: String,
    pub horizon: usize,
    /// Forecasts of the group (one per item and origin).
    pub forecasts: usize,
    pub errors: Errors,
    pub coverage80: f64,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct BacktestReport {
    pub step_secs: i64,
    pub items: usize,
    /// Forecasts asked for, and those the forecast declined (too little
    /// history on its grid).
    pub forecasts: usize,
    pub declined: usize,
    pub first_origin: Option<Timestamp>,
    pub last_target: Option<Timestamp>,
    /// The period the data ends in, left out as a target (still going on).
    pub partial_period: Option<Timestamp>,
    pub horizons: Vec<HorizonScore>,
    pub by_confidence: Vec<GroupScore>,
    pub by_model: Vec<GroupScore>,
    pub by_liquidity: Vec<GroupScore>,
    /// Cells where the last price stood at least 25 % above the usual one.
    pub dear: Vec<GroupScore>,
    /// By the item's rank in the house's copper traded a day
    /// ([`BUSY_GROUPS`]): what the house's check of the pull is made of
    /// ([`PullGate`]).
    #[serde(default)]
    pub by_turnover: Vec<GroupScore>,
    /// The same cells item by item and target day by target day, at the
    /// horizons the check pools ([`PULL_HORIZONS`]): what its interval
    /// resamples. Daily runs only.
    #[serde(skip)]
    pub pull_cells: Vec<PullCell>,
}

/// The tier of an item's sales a day.
pub fn liquidity_tier(sold_per_day: Option<f64>) -> &'static str {
    match sold_per_day.filter(|s| s.is_finite() && *s >= 0.0) {
        None => "unknown",
        Some(s) if s < 1.0 => "under 1/day",
        Some(s) if s < 10.0 => "1-10/day",
        Some(s) if s < 100.0 => "10-100/day",
        Some(_) => "100+/day",
    }
}

/// A house's items by copper traded a day (sales a day times price),
/// busiest first: the first 100, the next 200 (to 300), the rest. On the
/// market value of the two big EU Normal houses (the month to 10 December)
/// the forecast lost to "the price stays" on their 100 busiest items by 13
/// to 21 % at one to seven days ahead, while it beat it on the house as a
/// whole by 11 to 16 %: prices that many players trade every day move on
/// news (the raids' run-up), not on one odd listing, and do not come back
/// to their week. On the Roleplay and Blackwater houses it won on those
/// items too. Each group is checked on its own ([`PullGate`]).
pub const BUSY_GROUPS: [(&str, usize); 3] = [("top 100", 100), ("101-300", 300), ("rest", usize::MAX)];

/// Each item's group of [`BUSY_GROUPS`] by its rank in copper traded a day
/// (`turnover`: item and copper a day; ties by id). An item with none
/// traded is in the rest, whatever its rank.
pub fn busy_groups(turnover: impl IntoIterator<Item = (ItemId, f64)>) -> HashMap<ItemId, &'static str> {
    let mut v: Vec<(ItemId, f64)> = turnover.into_iter().map(|(i, t)| (i, if t.is_finite() && t > 0.0 { t } else { 0.0 })).collect();
    v.sort_by(|a, b| b.1.total_cmp(&a.1).then(a.0.cmp(&b.0)));
    v.dedup_by_key(|x| x.0);
    let rest = BUSY_GROUPS[BUSY_GROUPS.len() - 1].0;
    v.into_iter().enumerate().map(|(rank, (item, t))| (item, if t > 0.0 { BUSY_GROUPS.iter().find(|g| rank < g.1).map_or(rest, |g| g.0) } else { rest })).collect()
}

fn confidence_name(c: Confidence) -> &'static str {
    match c {
        Confidence::High => "high",
        Confidence::Medium => "medium",
        Confidence::Low => "low",
    }
}

fn median(v: &mut [f64]) -> f64 {
    v.sort_by(|a, b| a.total_cmp(b));
    let n = v.len();
    if n == 0 {
        0.0
    } else if n % 2 == 1 {
        v[n / 2]
    } else {
        (v[n / 2 - 1] + v[n / 2]) / 2.0
    }
}

/// The `q` quantile of `v` (nearest rank), sorting it.
fn quantile(v: &mut [f64], q: f64) -> f64 {
    if v.is_empty() {
        return 0.0;
    }
    v.sort_by(|a, b| a.total_cmp(b));
    let i = ((q * v.len() as f64).ceil() as usize).clamp(1, v.len()) - 1;
    v[i]
}

/// Running totals of one group.
#[derive(Default)]
struct Tally {
    errors: Errors,
    forecasts: usize,
    covered80: usize,
}

/// Runs the walk-forward test over every item of `series` (its raw price
/// points, as stored). `sold_per_day` groups the items by liquidity.
pub fn walk_forward(series: &BTreeMap<ItemId, Vec<PricePoint>>, sold_per_day: &HashMap<ItemId, f64>, spec: &BacktestSpec) -> BacktestReport {
    walk_forward_with(series, sold_per_day, spec, &crate::hotfix::Regimes::default())
}

/// [`walk_forward`] under the price regime rule ([`crate::hotfix`]): at
/// each origin, an item a hotfix moved knows only its prices since its new
/// level started (its forecast, its week's median and its usual price), as
/// the app would have then.
pub fn walk_forward_with(series: &BTreeMap<ItemId, Vec<PricePoint>>, sold_per_day: &HashMap<ItemId, f64>, spec: &BacktestSpec, regimes: &crate::hotfix::Regimes) -> BacktestReport {
    let step = spec.forecast.step_secs.max(1);
    let horizons: Vec<usize> = spec.horizons.iter().copied().filter(|h| *h >= 1 && *h <= spec.forecast.horizon).collect();
    // Each item's price per period (the median of its points there), in
    // log price.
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
    let mut report = BacktestReport { step_secs: step, items: periods.len(), ..Default::default() };
    // The busiest items by copper traded a day: sales a day at the latest
    // price.
    let busy = busy_groups(periods.iter().map(|(item, by)| (*item, sold_per_day.get(item).copied().unwrap_or(0.0) * by.values().next_back().map_or(0.0, |v| v.exp()))));
    let Some(partial) = periods.values().filter_map(|p| p.keys().next_back().copied()).max() else { return report };
    report.partial_period = Some(partial * step);
    let from = spec.targets_from.map(|t| t.div_euclid(step));

    let mut all: BTreeMap<usize, Tally> = BTreeMap::new();
    let mut origins: BTreeMap<usize, std::collections::BTreeSet<i64>> = BTreeMap::new();
    let mut covered95: BTreeMap<usize, usize> = BTreeMap::new();
    let mut widths: BTreeMap<usize, Vec<f64>> = BTreeMap::new();
    let mut scaled: BTreeMap<usize, Vec<f64>> = BTreeMap::new();
    let mut moves: BTreeMap<usize, [usize; 4]> = BTreeMap::new();
    let mut groups: BTreeMap<(u8, String, usize), Tally> = BTreeMap::new();
    let mut per_item: BTreeMap<(usize, ItemId), [f64; 5]> = BTreeMap::new();
    let mut pull_cells: BTreeMap<(ItemId, i64), PullCell> = BTreeMap::new();

    for (item, by) in &periods {
        let keys: Vec<i64> = by.keys().copied().collect();
        if keys.len() <= spec.min_history.max(1) {
            continue;
        }
        let raw = &series[item];
        let tier = liquidity_tier(sold_per_day.get(item).copied());
        let mut origin = keys[spec.min_history.max(1) - 1] + 1;
        while origin <= partial {
            let o = origin;
            origin += spec.origin_every.max(1) as i64;
            // The app forecasts an item whose price it has for the period
            // just before; not one whose last price is days old.
            let Some(&last) = by.get(&(o - 1)) else { continue };
            // Scored only where a target is: no forecast is asked for
            // otherwise.
            let targets: Vec<(usize, f64)> = horizons
                .iter()
                .filter_map(|&h| {
                    let t = o + h as i64 - 1;
                    (t < partial && from.map_or(true, |f| t >= f)).then(|| by.get(&t).map(|a| (h, *a))).flatten()
                })
                .collect();
            if targets.is_empty() {
                continue;
            }
            let start = o * step;
            let level = regimes.start(*item, start);
            let known: Vec<PricePoint> = raw.iter().copied().filter(|p| p.at < start && level.map_or(true, |l| p.at >= l)).collect();
            report.forecasts += 1;
            let Some(f) = forecast(&known, spec.forecast) else {
                report.declined += 1;
                continue;
            };
            report.first_origin = Some(report.first_origin.map_or(start, |s| s.min(start)));
            // The first period wholly at the item's new level, if a hotfix
            // moved it.
            let first = level.map_or(i64::MIN, |l| l.div_euclid(step) + i64::from(l.rem_euclid(step) > 0));
            let mut window: Vec<f64> = by.range((o - spec.median_window as i64).max(first).min(o)..o).map(|(_, v)| *v).collect();
            let med = median(&mut window);
            let mix = 0.5 * last + 0.5 * med;
            // The usual price as the store has it at that moment: the median
            // of the last week's daily medians, with three days at least.
            let usual = median_of_days(&known, start - 7 * DAY, start, 3);
            let today = last.exp().round() as Copper;
            let dear = usual.is_some_and(|u| last.exp() >= u as f64 * DEAR);
            let conf = confidence_name(f.confidence).to_string();
            let model = f.model.label().to_string();
            let mut counted: Vec<(u8, String)> = vec![(0, conf), (1, model), (2, tier.to_string()), (4, busy.get(item).copied().unwrap_or("rest").to_string())];
            if dear {
                counted.push((3, "dear".into()));
            }
            for (key_kind, key) in &counted {
                for &h in &horizons {
                    if targets.iter().any(|(t, _)| *t == h) {
                        groups.entry((*key_kind, key.clone(), h)).or_default().forecasts += 1;
                    }
                }
            }
            for (h, actual) in targets {
                let Some(p) = f.points.get(h - 1) else { continue };
                let mean = (p.mean.max(1) as f64).ln();
                // Sold within the horizon, a day at least (one auction).
                let days = (h as f64 * step as f64 / DAY as f64).max(1.0);
                let sale = (expected_sale(today, usual, days, sold_per_day.get(item).copied()).max(1) as f64).ln();
                let e = [(actual - mean).abs(), (actual - last).abs(), (actual - med).abs(), (actual - mix).abs(), (actual - sale).abs()];
                let (lo80, hi80) = ((p.lo80.max(1) as f64).ln(), (p.hi80.max(1) as f64).ln());
                let (lo95, hi95) = ((p.lo95.max(1) as f64).ln(), (p.hi95.max(1) as f64).ln());
                let in80 = lo80 <= actual && actual <= hi80;
                let t = all.entry(h).or_default();
                t.errors.add(&e);
                t.covered80 += usize::from(in80);
                *covered95.entry(h).or_default() += usize::from(lo95 <= actual && actual <= hi95);
                origins.entry(h).or_default().insert(o);
                widths.entry(h).or_default().push((hi80 - lo80).exp());
                if f.spread > 0.0 {
                    scaled.entry(h).or_default().push((actual - mean).abs() / f.spread);
                }
                let m = moves.entry(h).or_default();
                if (mean - last).abs() >= (1.0 + MOVE).ln() {
                    m[0] += 1;
                    m[1] += usize::from((mean - last) * (actual - last) > 0.0);
                }
                if (mix - last).abs() >= (1.0 + MOVE).ln() {
                    m[2] += 1;
                    m[3] += usize::from((mix - last) * (actual - last) > 0.0);
                }
                let s = per_item.entry((h, *item)).or_default();
                for (a, b) in s.iter_mut().zip(e) {
                    *a += b;
                }
                for (key_kind, key) in &counted {
                    let g = groups.entry((*key_kind, key.clone(), h)).or_default();
                    g.errors.add(&e);
                    g.covered80 += usize::from(in80);
                }
                if step == DAY && PULL_HORIZONS.contains(&h) {
                    let day = o + h as i64 - 1;
                    let group = busy.get(item).copied().unwrap_or("rest");
                    let c = pull_cells.entry((*item, day)).or_insert(PullCell { group, item: *item, day, cells: 0, pull: 0.0, stay: 0.0 });
                    c.cells += 1;
                    c.pull += e[0];
                    c.stay += e[1];
                }
                let target = (o + h as i64 - 1) * step;
                report.last_target = Some(report.last_target.map_or(target, |l| l.max(target)));
            }
        }
    }

    for (h, t) in all {
        let n = t.errors.cells.max(1) as f64;
        let items: Vec<[f64; 5]> = per_item.range((h, 0)..=(h, ItemId::MAX)).map(|(_, v)| *v).collect();
        let mut s = scaled.remove(&h).unwrap_or_default();
        let m = moves.get(&h).copied().unwrap_or_default();
        report.horizons.push(HorizonScore {
            horizon: h,
            origins: origins.get(&h).map_or(0, |o| o.len()),
            coverage80: t.covered80 as f64 / n,
            coverage95: covered95.get(&h).copied().unwrap_or(0) as f64 / n,
            width80: median(widths.get_mut(&h).map(|w| w.as_mut_slice()).unwrap_or(&mut [])),
            needed80: quantile(&mut s, 0.80),
            needed95: quantile(&mut s, 0.95),
            forecast_vs_naive_ci: resampled(&items, 0, 1),
            forecast_vs_mix_ci: resampled(&items, 0, 3),
            sale_vs_naive_ci: resampled(&items, 4, 1),
            moves_called: m[0],
            moves_right: m[1],
            mix_moves_called: m[2],
            mix_moves_right: m[3],
            errors: t.errors,
        });
    }
    for ((kind, group, horizon), t) in groups {
        let g = GroupScore { group, horizon, forecasts: t.forecasts, coverage80: t.covered80 as f64 / t.errors.cells.max(1) as f64, errors: t.errors };
        match kind {
            0 => report.by_confidence.push(g),
            1 => report.by_model.push(g),
            2 => report.by_liquidity.push(g),
            3 => report.dear.push(g),
            _ => report.by_turnover.push(g),
        }
    }
    report.pull_cells = pull_cells.into_values().collect();
    report
}

/// 95 % interval of `sum(a) / sum(b)` over the items, resampling them
/// (deterministic: the same data gives the same interval).
fn resampled(items: &[[f64; 5]], a: usize, b: usize) -> Option<(f64, f64)> {
    if items.len() < 20 {
        return None;
    }
    let mut seed: u64 = 0x2545_f491_4f6c_dd1d;
    let mut next = || {
        seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        ((seed >> 33) as usize) % items.len()
    };
    let mut ratios: Vec<f64> = Vec::with_capacity(RESAMPLES);
    for _ in 0..RESAMPLES {
        let (mut sa, mut sb) = (0.0, 0.0);
        for _ in 0..items.len() {
            let i = &items[next()];
            sa += i[a];
            sb += i[b];
        }
        if sb > 0.0 {
            ratios.push(sa / sb);
        }
    }
    let lo = quantile(&mut ratios.clone(), 0.025);
    Some((lo, quantile(&mut ratios, 0.975)))
}

/// The horizons the check of the pull pools, in days.
pub const PULL_HORIZONS: [usize; 3] = [1, 3, 7];
/// The last complete days the check scores.
pub const PULL_DAYS: i64 = 7;
/// Distinct items a group needs before the check works out its interval.
/// A convention, not a measure: with fewer units to resample, the interval
/// is too ragged to act on. Under it, or under [`PULL_MIN_DAYS`], the group
/// keeps its choice.
pub const PULL_MIN_ITEMS: usize = 30;
/// Distinct target days (of the [`PULL_DAYS`]) a group needs, likewise.
pub const PULL_MIN_DAYS: usize = 5;
/// Resamples of the check's interval.
pub const PULL_RESAMPLES: usize = 1_000;

/// One item's forecasts scored on one target day by the check of the pull,
/// at the horizons it pools ([`PULL_HORIZONS`]).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PullCell {
    /// The item's group in [`BUSY_GROUPS`].
    pub group: &'static str,
    pub item: ItemId,
    /// The target day (days since the epoch).
    pub day: i64,
    /// Forecasts scored (one per horizon at most).
    pub cells: u32,
    /// Summed absolute log errors of the pull and of the price staying.
    pub pull: f64,
    pub stay: f64,
}

/// The distinct values, sorted.
fn distinct<T: Ord>(v: impl Iterator<Item = T>) -> Vec<T> {
    let mut v: Vec<T> = v.collect();
    v.sort_unstable();
    v.dedup();
    v
}

/// 95 % interval of the pull's summed error over the price staying's on
/// `cells`, resampling whole items and whole target days at once: each
/// resample draws the items with replacement and, independently, the days,
/// and counts a cell as many times as its item was drawn times its day was
/// (the two-way, or "pigeonhole", bootstrap). Items, because the forecasts
/// of one item on overlapping horizons score the same prices from nearly
/// the same past: a 7-day forecast from Monday and a 3-day one from
/// Thursday land on the same Sunday. Days, because a day's move across the
/// house (a patch, the raids' run-up) hits its busiest items together. On
/// the market value of four EU houses (the month to 10 December, every
/// daily check), the median width of the interval on the 100 busiest items
/// was 0.06 to 0.08 resampling single forecasts, 0.08 to 0.13 resampling
/// the items alone and 0.13 to 0.16 resampling both; on the rest of a house
/// the days alone doubled it (0.012 to 0.025 on a Normal one). Both at once
/// errs on the wide side, the safe one for a switch. Deterministic: the same
/// cells give the same interval. None without an error of the price
/// staying.
pub fn pull_interval(cells: &[PullCell]) -> Option<(f64, f64)> {
    if cells.iter().map(|c| c.stay).sum::<f64>() <= 0.0 {
        return None;
    }
    let items = distinct(cells.iter().map(|c| c.item));
    let days = distinct(cells.iter().map(|c| c.day));
    let at: Vec<(usize, usize)> = cells.iter().map(|c| (items.binary_search(&c.item).unwrap_or(0), days.binary_search(&c.day).unwrap_or(0))).collect();
    let mut seed: u64 = 0x2545_f491_4f6c_dd1d;
    let mut draw = |n: usize| {
        seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        ((seed >> 33) as usize) % n
    };
    let (mut by_item, mut by_day) = (vec![0u32; items.len()], vec![0u32; days.len()]);
    let mut ratios: Vec<f64> = Vec::with_capacity(PULL_RESAMPLES);
    for _ in 0..PULL_RESAMPLES {
        by_item.fill(0);
        by_day.fill(0);
        for _ in 0..items.len() {
            by_item[draw(items.len())] += 1;
        }
        for _ in 0..days.len() {
            by_day[draw(days.len())] += 1;
        }
        let (mut pull, mut stay) = (0.0, 0.0);
        for (c, &(i, d)) in cells.iter().zip(&at) {
            let w = f64::from(by_item[i] * by_day[d]);
            pull += w * c.pull;
            stay += w * c.stay;
        }
        if stay > 0.0 {
            ratios.push(pull / stay);
        }
    }
    if ratios.is_empty() {
        return None;
    }
    let lo = quantile(&mut ratios, 0.025);
    Some((lo, quantile(&mut ratios, 0.975)))
}

/// The house's check of the 7-day forecast's pull back toward the week,
/// group by group of its items by copper traded ([`BUSY_GROUPS`]): the
/// forecast's own walk-forward test ([`walk_forward`]) scored only on the
/// targets of the last [`PULL_DAYS`] complete days, the summed error of the
/// pull at one, three and seven days over that of "the price stays" on the
/// same cells, with its 95 % interval ([`pull_interval`]). A group's
/// forecasts switch to the price staying
/// ([`crate::forecast::Forecast::held`]) only when the whole interval is
/// above 1 (the pull significantly worse), and back to the pull only when
/// the whole interval is below 1 (significantly better). Otherwise, and
/// under [`PULL_MIN_ITEMS`] items or [`PULL_MIN_DAYS`] days, the group
/// keeps the last check's choice, the pull on a first check. Checked once
/// a day, each check sharing six of its seven days with the one before:
/// the 2,000-odd forecasts of a group are a hundred items on a week, not
/// as many independent cases, and a group whose pull does about as well
/// as the price staying no longer changes from one day to the next.
///
/// Day by day over the month to 10 December, on the market value of the
/// Normal and Roleplay houses of both factions: the 100 busiest items of
/// the two Normal houses switched to the price staying on 3 and 5 December
/// and kept it, where the old rule (the pull off wherever it did no
/// better, on 300 forecasts) had switched them on 23 November and, on the
/// Horde house, back and forth three times. No other group switched; the
/// old rule had also switched the next 200 of both Normal houses for their
/// last 9 and 3 days, and the Roleplay Horde house's busiest items for 6
/// days, whose forecasts the pull did better. The price of waiting for the
/// evidence, on the days held out (4 to 10 December): the Normal houses'
/// 100 busiest items were up to 15 % less accurate than with the old rule
/// at three and seven days (2 % at most a day ahead), their next 200 up to
/// 5 %; the houses as a whole, 0.2 % at most.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct PullGate {
    pub groups: Vec<PullGroup>,
}

/// One group of the check.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct PullGroup {
    /// Its name in [`BUSY_GROUPS`].
    pub group: String,
    /// Cells scored (an item, an origin, a horizon).
    pub cells: usize,
    /// The distinct items and target days they come from.
    #[serde(default)]
    pub items: usize,
    #[serde(default)]
    pub days: usize,
    /// Summed absolute log errors of the pull and of the price staying.
    pub pull: f64,
    pub stay: f64,
    /// 95 % interval of [`PullGroup::ratio`] ([`pull_interval`]); none
    /// under [`PULL_MIN_ITEMS`] items or [`PULL_MIN_DAYS`] days.
    #[serde(default)]
    pub ci: Option<(f64, f64)>,
    /// The price stays for this group's forecasts.
    pub stays: bool,
    /// The interval did not settle the choice (it holds 1, or there is
    /// none): it is the last check's, or the pull on a first check.
    #[serde(default)]
    pub kept: bool,
}

impl PullGroup {
    /// The pull's error over that of the price staying (under 1: better).
    pub fn ratio(&self) -> Option<f64> {
        (self.stay > 0.0).then_some(self.pull / self.stay)
    }

    /// The check of `group` on its cells, `before` the choice the last
    /// check left it (true: the price stays; none: the pull).
    pub fn check(group: &str, cells: &[PullCell], before: Option<bool>) -> PullGroup {
        let items = distinct(cells.iter().map(|c| c.item)).len();
        let days = distinct(cells.iter().map(|c| c.day)).len();
        let ci = if items >= PULL_MIN_ITEMS && days >= PULL_MIN_DAYS { pull_interval(cells) } else { None };
        let settled = ci.and_then(|(lo, hi)| if lo > 1.0 { Some(true) } else if hi < 1.0 { Some(false) } else { None });
        PullGroup {
            group: group.to_string(),
            cells: cells.iter().map(|c| c.cells as usize).sum(),
            items,
            days,
            pull: cells.iter().map(|c| c.pull).sum(),
            stay: cells.iter().map(|c| c.stay).sum(),
            ci,
            stays: settled.or(before).unwrap_or(false),
            kept: settled.is_none(),
        }
    }
}

impl PullGate {
    /// The check from a walk-forward test scored on the last days (its
    /// [`BacktestReport::pull_cells`]), each group's choice carried over
    /// from `before`, the last check, where the interval does not settle
    /// it. A group with no cell is left out, unless it has a choice to
    /// keep.
    pub fn measure(r: &BacktestReport, before: Option<&PullGate>) -> PullGate {
        let groups = BUSY_GROUPS
            .iter()
            .filter_map(|(name, _)| {
                let cells: Vec<PullCell> = r.pull_cells.iter().filter(|c| c.group == *name).copied().collect();
                let was = before.and_then(|b| b.choice(name));
                (!cells.is_empty() || was.is_some()).then(|| PullGroup::check(name, &cells, was))
            })
            .collect();
        PullGate { groups }
    }

    /// Whether the price stays for the forecasts of `group`.
    pub fn stays(&self, group: &str) -> bool {
        self.groups.iter().any(|g| g.group == group && g.stays)
    }

    /// The choice in force for `group`, as the next check carries it over:
    /// none when the group was not checked, or when its choice was made
    /// without an interval (by the check of an earlier version, which had
    /// none: the next check starts again from the pull).
    pub fn choice(&self, group: &str) -> Option<bool> {
        self.groups.iter().find(|g| g.group == group && (g.ci.is_some() || g.kept)).map(|g| g.stays)
    }

    /// Its rows for the store's `calibration` table, under `prefix`.
    pub fn to_rows(&self, prefix: &str) -> Vec<crate::calibration::CalRow> {
        let mut out = Vec::new();
        for g in &self.groups {
            let Some(i) = BUSY_GROUPS.iter().position(|b| b.0 == g.group) else { continue };
            let cases = g.cells as i64;
            let row = |k: &str, value: f64| crate::calibration::CalRow { key: format!("{prefix}{i}:{k}"), value, cases };
            let flag = |b: bool| f64::from(u8::from(b));
            out.extend([row("pull", g.pull), row("stay", g.stay), row("stays", flag(g.stays)), row("kept", flag(g.kept)), row("items", g.items as f64), row("days", g.days as f64)]);
            if let Some((lo, hi)) = g.ci {
                out.extend([row("lo", lo), row("hi", hi)]);
            }
        }
        out
    }

    /// The check back from its rows (those of one run); `None` without any.
    pub fn from_rows(rows: &[crate::calibration::CalRow], prefix: &str) -> Option<PullGate> {
        let get = |i: usize, k: &str| rows.iter().find(|r| r.key == format!("{prefix}{i}:{k}"));
        let groups: Vec<PullGroup> = BUSY_GROUPS
            .iter()
            .enumerate()
            .filter_map(|(i, (name, _))| {
                let (pull, stay, stays) = (get(i, "pull")?, get(i, "stay")?, get(i, "stays")?);
                let value = |k: &str| get(i, k).map(|r| r.value);
                let count = |k: &str| value(k).map_or(0, |v| v.max(0.0).round() as usize);
                Some(PullGroup {
                    group: (*name).to_string(),
                    cells: pull.cases.max(0) as usize,
                    items: count("items"),
                    days: count("days"),
                    pull: pull.value,
                    stay: stay.value,
                    ci: value("lo").zip(value("hi")),
                    stays: stays.value > 0.5,
                    kept: value("kept").is_some_and(|v| v > 0.5),
                })
            })
            .collect();
        (!groups.is_empty()).then_some(PullGate { groups })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Lcg(u64);
    impl Lcg {
        fn next(&mut self) -> f64 {
            self.0 = self.0.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            ((self.0 >> 11) as f64) / ((1u64 << 53) as f64)
        }
        fn normal(&mut self) -> f64 {
            let (u1, u2) = (self.next().max(1e-12), self.next());
            (-2.0 * u1.ln()).sqrt() * (2.0 * std::f64::consts::PI * u2).cos()
        }
    }

    const T0: i64 = 1_700_006_400; // a midnight, UTC

    /// Daily prices of `items` items around a level each, with one-day
    /// spikes that come back (the asking prices of a thin book).
    fn market(items: u32, days: i64, seed: u64) -> BTreeMap<ItemId, Vec<PricePoint>> {
        let mut rng = Lcg(seed);
        (1..=items)
            .map(|item| {
                let level = 1_000.0 * (1.0 + item as f64);
                let pts = (0..days)
                    .map(|d| {
                        let spike = if rng.next() < 0.15 { 0.6 } else { 0.0 };
                        PricePoint { at: T0 + d * DAY, price: (level * (spike + 0.05 * rng.normal()).exp()).round() as Copper }
                    })
                    .collect();
                (item, pts)
            })
            .collect()
    }

    /// At each origin, an item a hotfix moved knows only its prices since
    /// its new level started: no forecast until eight days of them.
    #[test]
    fn an_origin_after_a_hotfix_knows_only_the_new_level() {
        let series = market(4, 29, 7);
        let without = walk_forward(&series, &HashMap::new(), &BacktestSpec::daily());
        let day = T0 + 17 * DAY;
        let date = {
            // The civil date of `day` (T0 is a midnight UTC).
            let z = day.div_euclid(DAY) + 719_468;
            let era = z.div_euclid(146_097);
            let doe = z - era * 146_097;
            let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365;
            let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
            let mp = (5 * doy + 2) / 153;
            let (d, m) = (doy - (153 * mp + 2) / 5 + 1, if mp < 10 { mp + 3 } else { mp - 9 });
            format!("{:04}-{m:02}-{d:02}", yoe + era * 400 + i64::from(m <= 2))
        };
        let cal: crate::hotfix::HotfixCalendar = serde_json::from_str(&format!(
            r#"{{"version":1,"hotfixes":[{{"id":"x","date":"{date}","regions":["eu"],"title":"t","source":"https://x","affects":[{{"note":{{"en":"a","it":"b"}},"items":[{{"id":1}},{{"id":2}}]}}]}}]}}"#
        ))
        .unwrap();
        let regimes = crate::hotfix::Regimes::resolve(&cal, None, &[]);
        assert_eq!(regimes.start(1, day + 1), Some(day + DAY));
        let with = walk_forward_with(&series, &HashMap::new(), &BacktestSpec::daily(), &regimes);
        assert_eq!(with.forecasts, without.forecasts);
        assert!(with.declined > without.declined, "{} declined, {} without the calendar", with.declined, without.declined);
    }

    #[test]
    fn spikes_that_come_back_are_scored_against_the_naive_forecast() {
        let series = market(30, 29, 3);
        let r = walk_forward(&series, &HashMap::new(), &BacktestSpec::daily());
        assert_eq!(r.items, 30);
        // The last day is still going on: never a target. Origins run from
        // the day after the 14th; a 7-day horizon has 8 of them left.
        assert_eq!(r.partial_period, Some(T0 + 28 * DAY));
        assert!(r.last_target.unwrap() < T0 + 28 * DAY);
        let h1 = r.horizons.iter().find(|h| h.horizon == 1).unwrap();
        let h7 = r.horizons.iter().find(|h| h.horizon == 7).unwrap();
        assert_eq!(h1.origins, 14);
        assert_eq!(h7.origins, 8);
        assert_eq!(h1.errors.cells, 30 * 14);
        // On a market that comes back to its level, the week's median and
        // the mix beat "the price stays", and so does the sale price held
        // to the usual one.
        assert!(h1.errors.median_vs_naive().unwrap() < 0.9, "{h1:?}");
        assert!(h1.errors.mix_vs_naive().unwrap() < 0.9, "{h1:?}");
        assert!(h1.errors.sale_vs_naive().unwrap() < 1.0, "{h1:?}");
        let (lo, hi) = h1.forecast_vs_naive_ci.unwrap();
        assert!(lo <= h1.errors.forecast_vs_naive().unwrap() && h1.errors.forecast_vs_naive().unwrap() <= hi, "{h1:?}");
        assert!(h1.coverage80 > 0.0 && h1.coverage80 <= 1.0 && h1.coverage95 >= h1.coverage80);
        assert!(h1.needed80 > 0.0 && h1.needed95 >= h1.needed80);
        // Every forecast is counted once in each grouping.
        let calls: usize = r.by_confidence.iter().filter(|g| g.horizon == 1).map(|g| g.forecasts).sum();
        assert_eq!(calls, 30 * 14);
        assert_eq!(r.by_liquidity.iter().filter(|g| g.horizon == 1).map(|g| g.errors.cells).sum::<usize>(), h1.errors.cells);
        assert!(r.by_liquidity.iter().all(|g| g.group == "unknown"));
    }

    #[test]
    fn a_forecast_never_sees_the_prices_it_is_scored_on() {
        // A flat market that jumps tenfold on its last complete day: a
        // forecast that saw it would not be "the price stays" the day
        // before. Every model is flat on a flat history, so the error of
        // the jump day is the whole jump, for the forecast as for naive.
        let mut series = BTreeMap::new();
        let mut pts: Vec<PricePoint> = (0..20).map(|d| PricePoint { at: T0 + d * DAY, price: 1_000 }).collect();
        pts[18].price = 10_000;
        series.insert(7, pts);
        let r = walk_forward(&series, &HashMap::new(), &BacktestSpec { horizons: vec![1], ..BacktestSpec::daily() });
        let h1 = &r.horizons[0];
        // Origins from day 14 (after 14 days) to day 18 (day 19 is the
        // partial one).
        assert_eq!(h1.errors.cells, 5);
        let jump = (10f64).ln();
        assert!((h1.errors.forecast - jump).abs() < 1e-6, "{h1:?}");
        assert!((h1.errors.naive - jump).abs() < 1e-9);
    }

    #[test]
    fn a_holdout_scores_only_its_own_days_and_hourly_runs_the_same_way() {
        let series = market(25, 29, 9);
        let spec = BacktestSpec { targets_from: Some(T0 + 25 * DAY), ..BacktestSpec::daily() };
        let r = walk_forward(&series, &HashMap::from([(1, 0.5), (2, 50.0)]), &spec);
        let h1 = r.horizons.iter().find(|h| h.horizon == 1).unwrap();
        assert_eq!(h1.origins, 3, "days 25, 26 and 27");
        assert!(r.by_liquidity.iter().any(|g| g.group == "under 1/day") && r.by_liquidity.iter().any(|g| g.group == "10-100/day"));
        // Hourly: a week of hours, three days before the first origin.
        let hourly: BTreeMap<ItemId, Vec<PricePoint>> =
            series.iter().map(|(k, v)| (*k, v.iter().enumerate().map(|(i, p)| PricePoint { at: T0 + i as i64 * 3_600, price: p.price }).collect())).collect();
        let r = walk_forward(&hourly, &HashMap::new(), &BacktestSpec { min_history: 12, ..BacktestSpec::hourly() });
        assert_eq!(r.step_secs, 3_600);
        assert!(r.horizons.iter().any(|h| h.horizon == 1 && h.errors.cells > 0), "{:?}", r.horizons);
    }

    #[test]
    fn the_busiest_items_that_move_on_keep_their_price_and_the_rest_are_drawn_back() {
        // 330 items, 28 days. The 100 with the most copper traded climb day
        // after day (a market many players trade moves on news and does not
        // come back to its week); the others' prices spike and come back.
        let mut rng = Lcg(31);
        let mut series = market(330, 28, 17);
        let mut sold = HashMap::new();
        for item in 1..=330u32 {
            if item <= 100 {
                let mut v = 50_000.0f64;
                let pts = (0..28)
                    .map(|d| {
                        v *= (0.03 + 0.03 * rng.normal()).exp();
                        PricePoint { at: T0 + d * DAY, price: v.round() as Copper }
                    })
                    .collect();
                series.insert(item, pts);
            }
            sold.insert(item, if item <= 100 { 400.0 } else { 3.0 });
        }
        let spec = BacktestSpec { targets_from: Some(T0 + 21 * DAY), ..BacktestSpec::daily() };
        let r = walk_forward(&series, &sold, &spec);
        // Every cell is in one group of copper traded.
        for h in &r.horizons {
            assert_eq!(r.by_turnover.iter().filter(|g| g.horizon == h.horizon).map(|g| g.errors.cells).sum::<usize>(), h.errors.cells);
        }
        // The check's cells are the same, item by item and day by day.
        assert_eq!(r.pull_cells.iter().map(|c| c.cells as usize).sum::<usize>(), r.by_turnover.iter().map(|g| g.errors.cells).sum::<usize>());
        let gate = PullGate::measure(&r, None);
        assert_eq!(gate.groups.iter().map(|g| g.group.as_str()).collect::<Vec<_>>(), ["top 100", "101-300", "rest"]);
        let top = &gate.groups[0];
        let (lo, hi) = top.ci.unwrap();
        assert!(top.items == 100 && top.days == 6 && 1.0 < lo && lo <= top.ratio().unwrap() && top.ratio().unwrap() <= hi, "{top:?}");
        assert!(top.stays && !top.kept, "{top:?}");
        assert!(gate.stays("top 100") && !gate.stays("101-300") && !gate.stays("rest"), "{gate:?}");
        assert!(gate.groups[1].ci.unwrap().1 < 1.0 && !gate.groups[1].kept, "{gate:?}");
        // Kept in the store and read back; the next check carries its choices.
        let p = "band:x:pull:";
        assert_eq!(PullGate::from_rows(&gate.to_rows(p), p), Some(gate.clone()));
        assert_eq!(PullGate::from_rows(&[], p), None);
        assert_eq!((gate.choice("top 100"), gate.choice("101-300")), (Some(true), Some(false)));
        // A check of an earlier version, without an interval, still holds
        // until the next one, which starts again from the pull.
        let old: Vec<_> = gate.to_rows(p).into_iter().filter(|r| [":pull", ":stay", ":stays"].iter().any(|k| r.key.ends_with(k))).collect();
        let old = PullGate::from_rows(&old, p).unwrap();
        assert!(old.stays("top 100") && old.choice("top 100").is_none() && old.groups[0].ci.is_none(), "{old:?}");
        // Too few items and days: no interval, and the choice is kept,
        // however the pull did; a group with no cell keeps its choice too.
        let few = BacktestSpec { targets_from: Some(T0 + 26 * DAY), horizons: vec![1], ..BacktestSpec::daily() };
        let small: BTreeMap<ItemId, Vec<PricePoint>> = series.iter().filter(|(k, _)| **k <= 10).map(|(k, v)| (*k, v.clone())).collect();
        let r = walk_forward(&small, &sold, &few);
        let g = PullGate::measure(&r, None);
        assert!(g.groups.len() == 1 && g.groups[0].items == 10 && g.groups[0].days == 1 && g.groups[0].ci.is_none(), "{g:?}");
        assert!(g.groups[0].ratio().unwrap() > 1.0 && !g.stays("top 100") && g.groups[0].kept, "{g:?}");
        let g = PullGate::measure(&r, Some(&gate));
        let said: Vec<(&str, bool, bool)> = g.groups.iter().map(|x| (x.group.as_str(), x.stays, x.kept)).collect();
        assert_eq!(said, [("top 100", true, true), ("101-300", false, true), ("rest", false, true)]);
    }

    /// The check's cells of `items` items on the target days `days`: the
    /// price staying off by about 10 %, the pull by `ratio(item, day)` times
    /// that, each cell with noise of its own.
    fn pull_cells(items: u32, days: std::ops::Range<i64>, rng: &mut Lcg, ratio: impl Fn(ItemId, i64) -> f64) -> Vec<PullCell> {
        let mut out = Vec::new();
        for day in days {
            for item in 1..=items {
                let stay = 0.1 * (0.5 * rng.normal()).exp();
                let pull = stay * ratio(item, day) * (0.3 * rng.normal() - 0.045).exp();
                out.push(PullCell { group: "top 100", item, day, cells: 3, pull, stay });
            }
        }
        out
    }

    /// Fixed effects of each item and each day (normal, sd 1).
    fn effects(n: usize, rng: &mut Lcg) -> Vec<f64> {
        (0..n).map(|_| rng.normal()).collect()
    }

    #[test]
    fn a_group_clearly_worse_switches_to_the_price_staying_and_back_when_clearly_better() {
        let mut rng = Lcg(5);
        let (fi, fd) = (effects(101, &mut rng), effects(8, &mut rng));
        let (fi, fd) = (&fi, &fd);
        let around = |r: f64| move |i: ItemId, d: i64| r * (0.1 * fi[i as usize] + 0.05 * fd[d as usize]).exp();
        let worse = pull_cells(100, 0..7, &mut rng, around(1.15));
        let g = PullGroup::check("top 100", &worse, None);
        let (lo, hi) = g.ci.unwrap();
        assert!((g.items, g.days, g.cells) == (100, 7, 2_100) && 1.0 < lo && lo < g.ratio().unwrap() && g.ratio().unwrap() < hi, "{g:?}");
        assert!(g.stays && !g.kept, "{g:?}");
        // The same interval again: the same cells give the same answer.
        assert_eq!(pull_interval(&worse), g.ci);
        let better = pull_cells(100, 0..7, &mut rng, around(0.85));
        let g = PullGroup::check("top 100", &better, Some(true));
        assert!(g.ci.unwrap().1 < 1.0 && !g.stays && !g.kept, "{g:?}");
        // Too few items, or too few days: no interval, nothing switches.
        let thin = pull_cells(20, 0..7, &mut rng, around(1.15));
        let short = pull_cells(100, 0..4, &mut rng, around(1.15));
        for c in [&thin, &short] {
            let g = PullGroup::check("top 100", c, None);
            assert!(g.ratio().unwrap() > 1.0 && g.ci.is_none() && !g.stays && g.kept, "{g:?}");
        }
    }

    #[test]
    fn a_noisy_group_does_not_flip_from_one_day_to_the_next() {
        // A month of a group where the pull does as well as the price
        // staying, give or take each item's and each day's luck, checked
        // every day on the week before. The old rule (the pull off
        // whenever it did no better) changed its mind again and again; the
        // interval keeps the pull, and never goes back and forth.
        let mut rng = Lcg(11);
        let (fi, fd) = (effects(101, &mut rng), effects(31, &mut rng));
        let cells = pull_cells(100, 0..30, &mut rng, |i, d| (0.1 * fi[i as usize] + 0.02 * fd[d as usize]).exp());
        let (mut old, mut new) = (Vec::new(), Vec::new());
        let mut before = None;
        for today in 7..=30 {
            let week: Vec<PullCell> = cells.iter().filter(|c| (today - PULL_DAYS..today).contains(&c.day)).copied().collect();
            let g = PullGroup::check("top 100", &week, before);
            assert!(g.ci.is_some() && g.items == 100 && g.days == 7, "day {today}: {g:?}");
            old.push(g.pull >= g.stay);
            new.push(g.stays);
            before = Some(g.stays);
        }
        // Changes of mind, from the pull at first.
        let changes = |v: &[bool]| usize::from(v[0]) + v.windows(2).filter(|w| w[0] != w[1]).count();
        assert!(changes(&old) >= 3, "{old:?}");
        assert!(changes(&new) == 0, "{new:?}");
    }

    #[test]
    fn hysteresis_keeps_the_last_choice_until_the_interval_settles_it() {
        let mut rng = Lcg(23);
        let (fi, fd) = (effects(101, &mut rng), effects(8, &mut rng));
        let (fi, fd) = (&fi, &fd);
        let around = |r: f64| move |i: ItemId, d: i64| r * (0.1 * fi[i as usize] + 0.05 * fd[d as usize]).exp();
        let (worse, even, better) = (pull_cells(100, 0..7, &mut rng, around(1.15)), pull_cells(100, 0..7, &mut rng, around(1.0)), pull_cells(100, 0..7, &mut rng, around(0.85)));
        let g = PullGroup::check("top 100", &even, None);
        let (lo, hi) = g.ci.unwrap();
        assert!(lo < 1.0 && 1.0 < hi, "{g:?}");
        // An open interval keeps whatever was chosen, the pull at first.
        assert_eq!([None, Some(false), Some(true)].map(|b| PullGroup::check("top 100", &even, b)).map(|g| (g.stays, g.kept)), [(false, true), (false, true), (true, true)]);
        // Day after day: the price stays from the first clearly worse
        // week, through the open ones, to the first clearly better one.
        let mut before = None;
        let mut said = Vec::new();
        for week in [&even, &worse, &even, &even, &better, &even] {
            let g = PullGroup::check("top 100", week, before);
            said.push((g.stays, g.kept));
            before = Some(g.stays);
        }
        assert_eq!(said, [(false, true), (true, false), (true, true), (true, true), (false, false), (false, true)]);
    }

    #[test]
    fn one_bad_day_for_the_whole_house_does_not_switch_a_group() {
        // Every item does the same: the pull a little better than the price
        // staying on six days, far worse on the seventh (a move across the
        // house). Summed, the pull is worse; resampling the items alone
        // would call it settled, as all of them agree. The days are what
        // the evidence is short of, and the interval holds 1.
        let mut rng = Lcg(41);
        let cells: Vec<PullCell> = pull_cells(100, 0..7, &mut rng, |_, d| if d == 3 { 1.8 } else { 0.97 })
            .into_iter()
            .map(|c| if c.day == 3 { PullCell { pull: c.pull * 3.0, stay: c.stay * 3.0, ..c } } else { c })
            .collect();
        let g = PullGroup::check("top 100", &cells, None);
        let (lo, hi) = g.ci.unwrap();
        assert!(g.ratio().unwrap() > 1.1 && lo < 1.0 && 1.0 < hi && !g.stays && g.kept, "{g:?}");
    }

    #[test]
    fn items_are_ranked_by_copper_traded() {
        let mut turnover: Vec<(ItemId, f64)> = (1..=400).map(|i| (i, f64::from(i))).collect();
        turnover.push((401, f64::NAN));
        let g = busy_groups(turnover);
        assert_eq!((g[&400], g[&301], g[&300], g[&101], g[&100], g[&1], g[&401]), ("top 100", "top 100", "101-300", "101-300", "rest", "rest", "rest"));
        // Ties by id: the lower first. None traded: the rest, whatever its rank.
        let g = busy_groups((1..=150).map(|i| (i, 1.0)).chain([(151, 0.0)]));
        assert_eq!((g[&100], g[&101], g[&151]), ("top 100", "101-300", "rest"));
    }

    #[test]
    fn tiers_and_labels() {
        assert_eq!(liquidity_tier(None), "unknown");
        assert_eq!(liquidity_tier(Some(0.5)), "under 1/day");
        assert_eq!(liquidity_tier(Some(10.0)), "10-100/day");
        assert_eq!(liquidity_tier(Some(500.0)), "100+/day");
        let mut v = vec![3.0, 1.0, 2.0, 4.0];
        assert_eq!(quantile(&mut v, 0.5), 2.0);
        assert_eq!(quantile(&mut v, 1.0), 4.0);
    }
}
