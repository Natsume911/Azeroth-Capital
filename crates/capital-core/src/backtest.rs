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

pub mod decisions;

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
        (b > 0.0).then(|| a / b)
    }

    /// Mean absolute log error of "the price stays where it is".
    pub fn naive_mae(&self) -> Option<f64> {
        (self.cells > 0).then(|| self.naive / self.cells as f64)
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
            let known: Vec<PricePoint> = raw.iter().copied().filter(|p| p.at < start).collect();
            report.forecasts += 1;
            let Some(f) = forecast(&known, spec.forecast) else {
                report.declined += 1;
                continue;
            };
            report.first_origin = Some(report.first_origin.map_or(start, |s| s.min(start)));
            let mut window: Vec<f64> = by.range(o - spec.median_window as i64..o).map(|(_, v)| *v).collect();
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
                let sale = (expected_sale(today, usual, days).max(1) as f64).ln();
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

/// Cells a group of items needs before its check can turn the pull off.
pub const PULL_MIN_CELLS: usize = 300;
/// The last complete days the check scores.
pub const PULL_DAYS: i64 = 7;

/// The house's check of the 7-day forecast's pull back toward the week,
/// group by group of its items by copper traded ([`BUSY_GROUPS`]): the
/// forecast's own walk-forward test ([`walk_forward`]) scored only on the
/// targets of the last [`PULL_DAYS`] complete days, the summed error of the
/// pull at one, three and seven days against that of "the price stays" on
/// the same cells. Where the pull did not do better, on [`PULL_MIN_CELLS`]
/// cells at least, the group's forecasts are the price staying
/// ([`crate::forecast::Forecast::held`]) until the next check, a day later.
/// On the two big EU Normal houses (days held out, 4 to 10 December) it
/// turned the pull off for the 100 busiest items, where it had been 15 to
/// 23 % worse than the price staying, and on some days for the next 200; on
/// the Roleplay and Blackwater houses it left it on (but for a few days on
/// the busiest items of the Roleplay Horde house).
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
    /// Summed absolute log errors of the pull and of the price staying.
    pub pull: f64,
    pub stay: f64,
    /// The price stays for this group's forecasts.
    pub stays: bool,
}

impl PullGroup {
    /// The pull's error over that of the price staying (under 1: better).
    pub fn ratio(&self) -> Option<f64> {
        (self.stay > 0.0).then(|| self.pull / self.stay)
    }
}

impl PullGate {
    /// The check from a walk-forward test scored on the last days (its
    /// `by_turnover` groups, every horizon of 1, 3 and 7 days pooled).
    pub fn measure(r: &BacktestReport) -> PullGate {
        let groups = BUSY_GROUPS
            .iter()
            .filter_map(|(name, _)| {
                let rows: Vec<&GroupScore> = r.by_turnover.iter().filter(|g| g.group == *name && [1, 3, 7].contains(&g.horizon)).collect();
                if rows.is_empty() {
                    return None;
                }
                let cells = rows.iter().map(|g| g.errors.cells).sum::<usize>();
                let pull = rows.iter().map(|g| g.errors.forecast).sum::<f64>();
                let stay = rows.iter().map(|g| g.errors.naive).sum::<f64>();
                Some(PullGroup { group: (*name).to_string(), cells, pull, stay, stays: cells >= PULL_MIN_CELLS && pull >= stay })
            })
            .collect();
        PullGate { groups }
    }

    /// Whether the price stays for the forecasts of `group`.
    pub fn stays(&self, group: &str) -> bool {
        self.groups.iter().any(|g| g.group == group && g.stays)
    }

    /// Its rows for the store's `calibration` table, under `prefix`.
    pub fn to_rows(&self, prefix: &str) -> Vec<crate::calibration::CalRow> {
        let mut out = Vec::new();
        for g in &self.groups {
            let Some(i) = BUSY_GROUPS.iter().position(|b| b.0 == g.group) else { continue };
            let cases = g.cells as i64;
            let row = |k: &str, value: f64| crate::calibration::CalRow { key: format!("{prefix}{i}:{k}"), value, cases };
            out.extend([row("pull", g.pull), row("stay", g.stay), row("stays", f64::from(u8::from(g.stays)))]);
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
                Some(PullGroup { group: (*name).to_string(), cells: pull.cases.max(0) as usize, pull: pull.value, stay: stay.value, stays: stays.value > 0.5 })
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
        let gate = PullGate::measure(&r);
        assert_eq!(gate.groups.iter().map(|g| g.group.as_str()).collect::<Vec<_>>(), ["top 100", "101-300", "rest"]);
        let top = &gate.groups[0];
        assert!(top.cells >= PULL_MIN_CELLS && top.ratio().unwrap() > 1.0 && top.stays, "{top:?}");
        assert!(gate.stays("top 100") && !gate.stays("101-300") && !gate.stays("rest"), "{gate:?}");
        assert!(gate.groups[1].ratio().unwrap() < 1.0);
        // Kept in the store and read back.
        assert_eq!(PullGate::from_rows(&gate.to_rows("band:x:pull:"), "band:x:pull:"), Some(gate.clone()));
        assert_eq!(PullGate::from_rows(&[], "band:x:pull:"), None);
        // Too few cells never turn the pull off, however it did.
        let few = BacktestSpec { targets_from: Some(T0 + 26 * DAY), horizons: vec![1], ..BacktestSpec::daily() };
        let small: BTreeMap<ItemId, Vec<PricePoint>> = series.iter().filter(|(k, _)| **k <= 10).map(|(k, v)| (*k, v.clone())).collect();
        let g = PullGate::measure(&walk_forward(&small, &sold, &few));
        assert!(g.groups[0].cells < PULL_MIN_CELLS && !g.stays("top 100"), "{g:?}");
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
