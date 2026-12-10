//! The raid week's rhythm: whether the price of an item keeps to a day of
//! the week that starts at the weekly reset, measured on the house's own
//! history before any day is advised.
//!
//! A raid week runs from one reset of the region to the next (raid
//! lockouts), day 0 being the 24 hours after the reset. Each day of a week
//! is worth the median of the item's stored points in it: the hourly ones
//! of the last two weeks, the single point a day of the days thinned
//! before them (taken where it falls). A week is used when its seven days
//! all have a value; each day is then its log ratio to that week's median.
//!
//! * An item's **profile** is the median over its weeks of each day's
//!   ratio; the **group** profile the same over every week of every item
//!   measured (more cases); an item's own profile is drawn toward the
//!   group by its number of weeks: `(n · own + k · group) / (n + k)`, with
//!   `k` = [`SHRINK_WEEKS`] (a convention, not an estimate).
//! * The **gate**, in time order: each week of an item with at least two
//!   of its weeks before it, and that started after the latest raid
//!   opening, is a case. The best day of the profile made from the earlier
//!   weeks only (all of them, before the opening too: the item's own,
//!   drawn toward the group of the same earlier weeks) is scored in that
//!   week by its log ratio less the week's mean log ratio: what posting on
//!   the day the profile picks gains over posting on any day. The weeks
//!   before the raids opened may follow another rhythm: they train, they
//!   are never tested on. The rhythm is used ([`RhythmState::On`]) with
//!   [`MIN_CASES`] cases over [`MIN_TESTED_WEEKS`] weeks at least, all
//!   after the opening, a mean gain of [`MIN_GAIN`] at least (less is not
//!   worth waiting for: a convention), and the 80 % lower bound of that
//!   mean above zero, by a bootstrap that draws whole weeks (the items of
//!   one week move together).
//! * **Price is not volume**: a day can be dear because few buy. Where the
//!   house's own sales are measured (the hourly scans: [`SalesShares`]),
//!   a day is named only when it sells at least as much as the average day
//!   of its week.
//!
//! Weekly seasonal models lost to "back toward the week's median" on this
//! market ([`crate::forecast`]): a rhythm that fails its gate is the
//! expected, honest result, and then no day is ever advised.

use std::collections::{BTreeMap, BTreeSet};

use serde::{Deserialize, Serialize};

use crate::calibration::CalRow;
use crate::{Timestamp, DAY};

/// Seconds in a raid week.
pub const WEEK: Timestamp = 7 * DAY;
/// Days of a raid week.
pub const DAYS: usize = 7;
/// Weeks of the group an item's own profile is weighed against (a
/// convention).
pub const SHRINK_WEEKS: f64 = 3.0;
/// Item-weeks the gate needs.
pub const MIN_CASES: u32 = 30;
/// Weeks tested the gate needs.
pub const MIN_TESTED_WEEKS: u32 = 2;
/// An item's weeks before a week it is tested on.
pub const MIN_WEEKS_BEFORE: usize = 2;
/// The mean gain the gate asks of the day picked (2 %): less is not worth
/// waiting for (a convention).
pub const MIN_GAIN: f64 = 0.02;
/// The lower bound of the gain's interval: 80 % two-sided.
pub const LOWER_QUANTILE: f64 = 0.10;
/// Resamples of the bootstrap by whole weeks.
pub const BOOTSTRAP: usize = 2_000;
/// Hours of compared scans a day of a raid week needs for its sales to
/// count: half of it (a convention).
pub const MIN_SALES_HOURS: f64 = 12.0;
/// Complete raid weeks of measured sales a day's share needs, the item's
/// own or else its group's.
pub const MIN_SALES_WEEKS: u32 = 2;

/// An item's complete raid weeks: the week, counted from a reset (`anchor`:
/// week 0 starts there, the weeks before it are negative), and each day's
/// log ratio to that week's median.
pub type Weeks = BTreeMap<i64, [f64; DAYS]>;

/// The raid week and the day of it a moment falls in, counted from a reset.
pub fn day_of(at: Timestamp, anchor: Timestamp) -> (i64, usize) {
    let off = at - anchor;
    (off.div_euclid(WEEK), (off.rem_euclid(WEEK) / DAY) as usize)
}

fn median(v: &mut [f64]) -> Option<f64> {
    if v.is_empty() {
        return None;
    }
    v.sort_by(|a, b| a.total_cmp(b));
    let n = v.len();
    Some(if n % 2 == 1 { v[n / 2] } else { (v[n / 2 - 1] + v[n / 2]) / 2.0 })
}

/// The complete raid weeks of one item from its stored points (time,
/// market value), the weeks ended by `now` only.
pub fn weeks(points: &[(Timestamp, i64)], anchor: Timestamp, now: Timestamp) -> Weeks {
    let mut cells: BTreeMap<(i64, usize), Vec<f64>> = BTreeMap::new();
    for (at, v) in points.iter().filter(|(at, v)| *v > 0 && *at < now) {
        cells.entry(day_of(*at, anchor)).or_default().push(*v as f64);
    }
    let mut days: BTreeMap<i64, [Option<f64>; DAYS]> = BTreeMap::new();
    for ((week, day), mut values) in cells {
        days.entry(week).or_insert([None; DAYS])[day] = median(&mut values);
    }
    let mut out = Weeks::new();
    for (week, values) in days {
        if anchor + (week + 1) * WEEK > now || values.iter().any(Option::is_none) {
            continue;
        }
        let v: Vec<f64> = values.iter().map(|x| x.unwrap_or(0.0)).collect();
        let Some(m) = median(&mut v.clone()).filter(|m| *m > 0.0) else { continue };
        let mut ratios = [0.0; DAYS];
        for (r, x) in ratios.iter_mut().zip(&v) {
            *r = (x / m).ln();
        }
        out.insert(week, ratios);
    }
    out
}

/// Each day's median log ratio over some weeks, and the weeks behind it.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Profile {
    pub days: [f64; DAYS],
    pub weeks: u32,
}

impl Profile {
    /// The profile of the weeks given; `None` without one.
    pub fn of<'a>(weeks: impl IntoIterator<Item = &'a [f64; DAYS]>) -> Option<Profile> {
        let mut per_day: [Vec<f64>; DAYS] = Default::default();
        let mut n = 0u32;
        for w in weeks {
            n += 1;
            for (d, v) in per_day.iter_mut().zip(w) {
                d.push(*v);
            }
        }
        if n == 0 {
            return None;
        }
        let mut days = [0.0; DAYS];
        for (out, v) in days.iter_mut().zip(per_day.iter_mut()) {
            *out = median(v).unwrap_or(0.0);
        }
        Some(Profile { days, weeks: n })
    }

    /// The day standing highest (the first of equals).
    pub fn best_day(&self) -> usize {
        best_day(&self.days)
    }
}

/// The day of a profile standing highest (the first of equals).
pub fn best_day(days: &[f64; DAYS]) -> usize {
    let mut best = 0;
    for (d, v) in days.iter().enumerate().skip(1) {
        if *v > days[best] {
            best = d;
        }
    }
    best
}

/// An item's own profile drawn toward the group's by its weeks:
/// `(n · own + k · group) / (n + k)`; the group's without one.
pub fn shrunk(own: Option<&Profile>, group: &Profile, k: f64) -> [f64; DAYS] {
    let Some(own) = own.filter(|o| o.weeks > 0) else { return group.days };
    let n = f64::from(own.weeks);
    let k = k.max(0.0);
    std::array::from_fn(|d| (n * own.days[d] + k * group.days[d]) / (n + k))
}

/// What the gate concluded ([module docs](self)).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RhythmState {
    /// Not enough weeks or cases to say anything.
    #[default]
    Few,
    /// Measured: the day picked does not gain enough.
    Worse,
    /// Measured: the day picked gains, and the advice may name it.
    On,
}

impl RhythmState {
    pub fn as_str(self) -> &'static str {
        match self {
            RhythmState::Few => "few",
            RhythmState::Worse => "worse",
            RhythmState::On => "on",
        }
    }

    fn code(self) -> f64 {
        match self {
            RhythmState::Few => 0.0,
            RhythmState::Worse => 1.0,
            RhythmState::On => 2.0,
        }
    }

    fn from_code(v: f64) -> RhythmState {
        if v > 1.5 {
            RhythmState::On
        } else if v > 0.5 {
            RhythmState::Worse
        } else {
            RhythmState::Few
        }
    }
}

/// The gate's figures ([module docs](self)).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct RhythmGate {
    pub state: RhythmState,
    /// Item-weeks scored, over how many weeks (all after the raids
    /// opened).
    pub cases: u32,
    pub tested_weeks: u32,
    /// The complete weeks measured (of any item), and how many of them
    /// started after the raids opened.
    pub weeks_used: u32,
    pub after_raid: u32,
    /// Items with a complete week.
    pub items: u32,
    /// The mean gain of the day picked, as a log ratio, and the lower
    /// bound of its 80 % interval (none without cases).
    pub mean_gain: Option<f64>,
    pub low: Option<f64>,
    /// Every week of every item.
    pub group: Profile,
}

impl RhythmGate {
    /// The mean gain in percent ("+3.1 %").
    pub fn gain_pct(&self) -> Option<f64> {
        self.mean_gain.map(|g| g.exp_m1() * 100.0)
    }

    pub fn low_pct(&self) -> Option<f64> {
        self.low.map(|g| g.exp_m1() * 100.0)
    }

    /// The figures as rows of the calibration table.
    pub fn to_rows(&self, prefix: &str) -> Vec<CalRow> {
        let row = |k: &str, value: f64, cases: u32| CalRow { key: format!("{prefix}{k}"), value, cases: i64::from(cases) };
        let mut out = vec![
            row("state", self.state.code(), self.cases),
            row("tested_weeks", f64::from(self.tested_weeks), self.cases),
            row("weeks_used", f64::from(self.weeks_used), self.items),
            row("after_raid", f64::from(self.after_raid), self.items),
            row("items", f64::from(self.items), self.items),
            row("group_weeks", f64::from(self.group.weeks), self.group.weeks),
        ];
        if let Some(g) = self.mean_gain {
            out.push(row("gain", g, self.cases));
        }
        if let Some(l) = self.low {
            out.push(row("low", l, self.cases));
        }
        for (d, v) in self.group.days.iter().enumerate() {
            out.push(row(&format!("group:{d}"), *v, self.group.weeks));
        }
        out
    }

    /// The figures back from the calibration table; `None` when the run
    /// is not one.
    pub fn from_rows(rows: &[CalRow], prefix: &str) -> Option<RhythmGate> {
        let get = |k: &str| rows.iter().find(|r| r.key.strip_prefix(prefix) == Some(k)).map(|r| (r.value, r.cases.max(0) as u32));
        let (state, cases) = get("state")?;
        let count = |k: &str| get(k).map_or(0, |(v, _)| v.max(0.0).round() as u32);
        let mut group = Profile { weeks: count("group_weeks"), ..Default::default() };
        for (d, v) in group.days.iter_mut().enumerate() {
            *v = get(&format!("group:{d}")).map_or(0.0, |x| x.0);
        }
        Some(RhythmGate {
            state: RhythmState::from_code(state),
            cases,
            tested_weeks: count("tested_weeks"),
            weeks_used: count("weeks_used"),
            after_raid: count("after_raid"),
            items: count("items"),
            mean_gain: get("gain").map(|x| x.0),
            low: get("low").map(|x| x.0),
            group,
        })
    }
}

/// splitmix64: the bootstrap's draws, the same every time.
struct Mix(u64);

impl Mix {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut x = self.0;
        x = (x ^ (x >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        x = (x ^ (x >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        x ^ (x >> 31)
    }
}

/// Whether a raid week (counted from `anchor`) started after the raids
/// opened; none did before they have.
pub fn after_opening(week: i64, anchor: Timestamp, raid_opened: Option<Timestamp>) -> bool {
    raid_opened.is_some_and(|at| anchor + week * WEEK >= at)
}

/// The gate on the weeks of every item measured ([module docs](self)).
/// `anchor` is the reset the weeks are counted from; `raid_opened` the
/// moment the latest raids opened, when they have: only the weeks after it
/// are tested (every week trains).
pub fn measure(items: &[Weeks], anchor: Timestamp, raid_opened: Option<Timestamp>) -> RhythmGate {
    let all: BTreeSet<i64> = items.iter().flat_map(|w| w.keys().copied()).collect();
    let group = Profile::of(items.iter().flat_map(|w| w.values())).unwrap_or_default();
    // The group of the weeks before each week, for the cases of that week.
    let group_before: BTreeMap<i64, Profile> = all.iter().filter_map(|&week| Some((week, Profile::of(items.iter().flat_map(|w| w.range(..week).map(|(_, r)| r)))?))).collect();
    let mut by_week: BTreeMap<i64, Vec<f64>> = BTreeMap::new();
    for item in items {
        for (i, (&week, ratios)) in item.iter().enumerate() {
            if i < MIN_WEEKS_BEFORE || !after_opening(week, anchor, raid_opened) {
                continue;
            }
            let Some(group) = group_before.get(&week) else { continue };
            let own = Profile::of(item.range(..week).map(|(_, r)| r));
            let day = best_day(&shrunk(own.as_ref(), group, SHRINK_WEEKS));
            let mean = ratios.iter().sum::<f64>() / DAYS as f64;
            by_week.entry(week).or_default().push(ratios[day] - mean);
        }
    }
    let cases: u32 = by_week.values().map(|v| v.len() as u32).sum();
    let tested_weeks = by_week.len() as u32;
    let gains: Vec<(f64, f64)> = by_week.values().map(|v| (v.iter().sum::<f64>(), v.len() as f64)).collect();
    let mean_gain = (cases > 0).then(|| gains.iter().map(|g| g.0).sum::<f64>() / f64::from(cases));
    // The bootstrap draws whole weeks, with every item of the week.
    let low = (cases > 0).then(|| {
        let mut rng = Mix(0x7EE6_1C5E_ED00_0001);
        let mut means: Vec<f64> = (0..BOOTSTRAP)
            .map(|_| {
                let (mut sum, mut n) = (0.0, 0.0);
                for _ in 0..gains.len() {
                    let g = gains[(rng.next() % gains.len() as u64) as usize];
                    sum += g.0;
                    n += g.1;
                }
                if n > 0.0 { sum / n } else { 0.0 }
            })
            .collect();
        crate::calibration::quantile(&mut means, LOWER_QUANTILE)
    });
    let state = if cases < MIN_CASES || tested_weeks < MIN_TESTED_WEEKS {
        RhythmState::Few
    } else if mean_gain.is_some_and(|g| g.exp_m1() >= MIN_GAIN) && low.is_some_and(|l| l > 0.0) {
        RhythmState::On
    } else {
        RhythmState::Worse
    };
    let after_raid = all.iter().filter(|w| after_opening(**w, anchor, raid_opened)).count() as u32;
    RhythmGate {
        state,
        cases,
        tested_weeks,
        weeks_used: all.len() as u32,
        after_raid,
        items: items.iter().filter(|w| !w.is_empty()).count() as u32,
        mean_gain,
        low,
        group,
    }
}

// ---------------------------------------------------------- sales by day

/// Each day's share of a raid week's sales, measured on the house's own
/// scans: over the complete weeks (every day scanned [`MIN_SALES_HOURS`]
/// at least) in which it sold, each day's units over the hours scanned,
/// as a share of the week's; the mean over those weeks.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct SalesShares {
    pub days: [f64; DAYS],
    pub weeks: u32,
}

impl SalesShares {
    /// Whether a day sells at least as much as the average day of its week
    /// (a seventh of it).
    pub fn at_least_average(&self, day: usize) -> bool {
        self.days[day % DAYS] * DAYS as f64 >= 1.0 - 1e-9
    }
}

/// The raid weeks ended by `now` whose seven days were all scanned
/// [`MIN_SALES_HOURS`] at least: each day's seconds of compared scans.
/// `scanned`: (start of a day of 24 hours aligned to the reset, seconds
/// scanned in it).
pub fn scanned_weeks(scanned: &[(Timestamp, i64)], anchor: Timestamp, now: Timestamp) -> BTreeMap<i64, [f64; DAYS]> {
    let mut days: BTreeMap<i64, [f64; DAYS]> = BTreeMap::new();
    for (at, secs) in scanned {
        let (week, day) = day_of(*at, anchor);
        days.entry(week).or_insert([0.0; DAYS])[day] += (*secs).max(0) as f64;
    }
    days.retain(|week, d| anchor + (week + 1) * WEEK <= now && d.iter().all(|s| *s >= MIN_SALES_HOURS * 3_600.0));
    days
}

/// An item's (or a group's) [`SalesShares`] from its units sold per day
/// (start of the day, units) over the weeks [`scanned_weeks`] kept; none
/// under [`MIN_SALES_WEEKS`] weeks with a sale.
pub fn sales_shares(sold: &[(Timestamp, u64)], scanned: &BTreeMap<i64, [f64; DAYS]>, anchor: Timestamp) -> Option<SalesShares> {
    let mut units: BTreeMap<i64, [f64; DAYS]> = BTreeMap::new();
    for (at, n) in sold {
        let (week, day) = day_of(*at, anchor);
        if scanned.contains_key(&week) {
            units.entry(week).or_insert([0.0; DAYS])[day] += *n as f64;
        }
    }
    let mut sum = [0.0; DAYS];
    let mut weeks = 0u32;
    for (week, u) in &units {
        let hours = &scanned[week];
        let rates: [f64; DAYS] = std::array::from_fn(|d| u[d] / hours[d]);
        let total: f64 = rates.iter().sum();
        if total <= 0.0 {
            continue;
        }
        weeks += 1;
        for (s, r) in sum.iter_mut().zip(rates) {
            *s += r / total;
        }
    }
    (weeks >= MIN_SALES_WEEKS).then(|| SalesShares { days: sum.map(|s| s / f64::from(weeks)), weeks })
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A reset: Wednesday 2026-12-16 04:00 UTC.
    const ANCHOR: Timestamp = 1_797_393_600;

    /// splitmix's normal draws for the synthetic histories.
    struct Rng(Mix);
    impl Rng {
        fn unit(&mut self) -> f64 {
            ((self.0.next() >> 11) as f64 + 0.5) / (1u64 << 53) as f64
        }
        fn normal(&mut self) -> f64 {
            let (a, b) = (self.unit(), self.unit());
            (-2.0 * a.ln()).sqrt() * (2.0 * std::f64::consts::PI * b).cos()
        }
    }

    /// `items` items over the `weeks` raid weeks before `ANCHOR`, four
    /// points a day for the last two weeks and one a day before them (as
    /// the store thins them): each item at its own level, a day's move
    /// `noise` (log) and, on day `peak`, `lift` more.
    fn market(items: usize, weeks: i64, peak: usize, lift: f64, noise: f64, seed: u64) -> Vec<Weeks> {
        market_changing(items, weeks, (peak, lift), 0, (peak, lift), noise, seed)
    }

    /// [`market`] with one rhythm before the week `change` (counted from
    /// `ANCHOR`: -1 is the last) and another from it on.
    fn market_changing(items: usize, weeks: i64, before: (usize, f64), change: i64, after: (usize, f64), noise: f64, seed: u64) -> Vec<Weeks> {
        let mut rng = Rng(Mix(seed));
        let start = ANCHOR - weeks * WEEK;
        (0..items)
            .map(|i| {
                let level = 1_000.0 * (1.0 + i as f64 / 10.0);
                let mut points = Vec::new();
                for day in 0..weeks * 7 {
                    let (w, d) = day_of(start + day * DAY, ANCHOR);
                    let (peak, lift) = if w < change { before } else { after };
                    let base = level * ((if d == peak { lift } else { 0.0 }) + noise * rng.normal()).exp();
                    let per_day = if day >= (weeks - 2) * 7 { 4 } else { 1 };
                    for h in 0..per_day {
                        let at = start + day * DAY + 3_600 + h * 6 * 3_600;
                        points.push((at, (base * (1.0 + 0.005 * rng.normal())).round() as i64));
                    }
                }
                weeks_of(&points)
            })
            .collect()
    }

    /// The weeks ended by the anchor (the test's "now").
    fn weeks_of(points: &[(Timestamp, i64)]) -> Weeks {
        weeks(points, ANCHOR, ANCHOR)
    }

    #[test]
    fn a_week_counts_once_all_its_days_have_a_value() {
        // Seven days of one point each, the day after the reset dearest.
        let start = ANCHOR - WEEK;
        let points: Vec<(Timestamp, i64)> = (0..7).map(|d| (start + d * DAY + 7_200, if d == 0 { 120 } else { 100 })).collect();
        let w = weeks(&points, ANCHOR, ANCHOR + 1);
        assert_eq!(w.len(), 1);
        let r = w[&-1];
        assert!((r[0] - (1.2f64).ln()).abs() < 1e-12 && r[1].abs() < 1e-12, "{r:?}");
        // The week not ended yet is not a week; nor one with a day missing.
        assert!(weeks(&points, ANCHOR, ANCHOR - 1).is_empty());
        assert!(weeks(&points[1..], ANCHOR, ANCHOR + 1).is_empty());
        // A day is the median of its points: one odd hour does not move it.
        let mut many = points.clone();
        many.push((start + 3 * DAY + 9_000, 900));
        many.push((start + 3 * DAY + 9_500, 101));
        assert!((weeks(&many, ANCHOR, ANCHOR + 1)[&-1][3] - (1.01f64).ln()).abs() < 1e-9);
        assert_eq!(day_of(ANCHOR - 1, ANCHOR), (-1, 6));
        assert_eq!(day_of(ANCHOR, ANCHOR), (0, 0));
    }

    #[test]
    fn an_items_profile_leans_on_the_group_by_its_weeks() {
        let group = Profile { days: [0.0, 0.1, 0.0, 0.0, 0.0, 0.0, 0.0], weeks: 30 };
        let own = Profile { days: [0.3, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], weeks: 1 };
        let s = shrunk(Some(&own), &group, SHRINK_WEEKS);
        assert!((s[0] - 0.075).abs() < 1e-12 && (s[1] - 0.075).abs() < 1e-12, "one week weighs a quarter: {s:?}");
        assert_eq!(shrunk(None, &group, SHRINK_WEEKS), group.days);
        let strong = Profile { weeks: 9, ..own };
        assert_eq!(best_day(&shrunk(Some(&strong), &group, SHRINK_WEEKS)), 0, "nine weeks of its own outweigh the group");
        let p = Profile::of([[0.1, 0.0, 0.0, 0.0, 0.0, 0.0, -0.1], [0.3, 0.0, 0.0, 0.0, 0.0, 0.0, -0.3], [0.2, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]].iter()).unwrap();
        assert_eq!((p.weeks, p.days[0], p.days[6], p.best_day()), (3, 0.2, -0.1, 0));
    }

    /// The raids opened before every week of [`market`]'s six.
    const OPENED: Option<Timestamp> = Some(ANCHOR - 8 * WEEK);

    #[test]
    fn a_real_weekly_pattern_passes_the_gate() {
        // 40 items, 6 weeks after the raids opened, day 2 about 8 % dearer,
        // days moving 3 %.
        let items = market(40, 6, 2, 0.08, 0.03, 1);
        let g = measure(&items, ANCHOR, OPENED);
        assert_eq!(g.state, RhythmState::On, "{g:?}");
        assert_eq!((g.tested_weeks, g.cases, g.weeks_used, g.items, g.after_raid), (4, 160, 6, 40, 6));
        assert!(g.gain_pct().unwrap() > 5.0 && g.low.unwrap() > 0.0, "{g:?}");
        assert_eq!(g.group.best_day(), 2);
        // The raids opened two weeks before the anchor: tested on those two
        // only, still enough cases.
        let two = measure(&items, ANCHOR, Some(ANCHOR - 2 * WEEK));
        assert_eq!((two.state, two.tested_weeks, two.cases, two.after_raid, two.weeks_used), (RhythmState::On, 2, 80, 2, 6), "{two:?}");
        // A week after the opening: one week tested, not yet; none before
        // the raids open. Every week still trains the group.
        let one = measure(&items, ANCHOR, Some(ANCHOR - WEEK));
        assert_eq!((one.state, one.tested_weeks, one.cases, one.after_raid), (RhythmState::Few, 1, 40, 1), "{one:?}");
        let none = measure(&items, ANCHOR, None);
        assert_eq!((none.state, none.tested_weeks, none.cases, none.after_raid, none.mean_gain), (RhythmState::Few, 0, 0, 0, None), "{none:?}");
        assert_eq!(none.group, g.group);
        // Kept in the calibration table and read back.
        let rows = g.to_rows("weekly:m:");
        let back = RhythmGate::from_rows(&rows, "weekly:m:").unwrap();
        assert_eq!((back.state, back.cases, back.tested_weeks, back.weeks_used, back.items), (g.state, g.cases, g.tested_weeks, g.weeks_used, g.items));
        assert!((back.mean_gain.unwrap() - g.mean_gain.unwrap()).abs() < 1e-12 && back.group == g.group);
        assert!(RhythmGate::from_rows(&rows, "weekly:other:").is_none());
    }

    #[test]
    fn a_pattern_that_held_only_before_the_raids_opened_does_not_pass() {
        // Eight weeks: day 2 about 8 % dearer in the five before the raids
        // opened, no rhythm in the three after.
        let items = market_changing(40, 8, (2, 0.08), -3, (2, 0.0), 0.03, 6);
        let g = measure(&items, ANCHOR, Some(ANCHOR - 3 * WEEK));
        assert_eq!(g.state, RhythmState::Worse, "{g:?}");
        assert_eq!((g.tested_weeks, g.cases, g.after_raid, g.weeks_used), (3, 120, 3, 8));
        assert!(g.gain_pct().unwrap() < 2.0, "{g:?}");
        // Tested on every week instead, the old rhythm would have passed.
        let all = measure(&items, ANCHOR, OPENED);
        assert_eq!((all.state, all.tested_weeks), (RhythmState::On, 6), "{all:?}");
    }

    #[test]
    fn no_pattern_is_measured_and_gains_nothing() {
        let items = market(40, 6, 2, 0.0, 0.03, 2);
        let g = measure(&items, ANCHOR, OPENED);
        assert_eq!(g.state, RhythmState::Worse, "{g:?}");
        assert_eq!((g.tested_weeks, g.cases), (4, 160));
        assert!(g.gain_pct().unwrap() < 2.0, "{g:?}");
    }

    #[test]
    fn a_small_pattern_is_not_worth_waiting_for() {
        // About 1 %, steady: real, but under the 2 % asked.
        let g = measure(&market(40, 6, 4, 0.01, 0.003, 3), ANCHOR, OPENED);
        assert_eq!(g.state, RhythmState::Worse, "{g:?}");
        assert!(g.low.unwrap() > 0.0 && g.gain_pct().unwrap() < 2.0, "{g:?}");
    }

    #[test]
    fn too_few_weeks_say_nothing() {
        // Three weeks: one week tested, whatever the pattern.
        let g = measure(&market(40, 3, 2, 0.08, 0.03, 4), ANCHOR, OPENED);
        assert_eq!(g.state, RhythmState::Few, "{g:?}");
        assert_eq!((g.tested_weeks, g.cases), (1, 40));
        // Four weeks of too few items: under 30 cases.
        let g = measure(&market(10, 4, 2, 0.08, 0.03, 5), ANCHOR, OPENED);
        assert_eq!((g.state, g.tested_weeks, g.cases), (RhythmState::Few, 2, 20), "{g:?}");
        // Nothing at all.
        let g = measure(&[], ANCHOR, OPENED);
        assert_eq!((g.state, g.cases, g.mean_gain, g.low), (RhythmState::Few, 0, None, None));
    }

    #[test]
    fn a_days_share_of_the_sales_is_measured_on_complete_scanned_weeks() {
        // Three weeks before the anchor scanned 20 hours a day; the last
        // one with a day scanned 6 hours only.
        let hours = |w: i64, d: i64| if w == -1 && d == 4 { 6 } else { 20 };
        let scanned: Vec<(Timestamp, i64)> = (-3..0).flat_map(|w| (0..7).map(move |d| (ANCHOR + w * WEEK + d * DAY, hours(w, d) * 3_600))).collect();
        let weeks = scanned_weeks(&scanned, ANCHOR, ANCHOR);
        assert_eq!(weeks.keys().copied().collect::<Vec<_>>(), vec![-3, -2], "a day scanned under 12 hours leaves its week out");
        assert_eq!(scanned_weeks(&scanned, ANCHOR, ANCHOR - WEEK - 1).len(), 1, "a week not ended is no week");
        // Day 2 sells twice the others, day 5 half: over hours scanned.
        let units = |d: i64| match d {
            2 => 20,
            5 => 5,
            _ => 10,
        };
        let sold: Vec<(Timestamp, u64)> = (-3..0).flat_map(|w| (0..7).map(move |d| (ANCHOR + w * WEEK + d * DAY, units(d)))).collect();
        let s = sales_shares(&sold, &weeks, ANCHOR).unwrap();
        assert_eq!(s.weeks, 2);
        assert!((s.days[2] - 20.0 / 75.0).abs() < 1e-12 && (s.days.iter().sum::<f64>() - 1.0).abs() < 1e-12, "{s:?}");
        // A seventh is the average day: day 2 sells more, the others less.
        assert!(s.at_least_average(2) && !s.at_least_average(0) && !s.at_least_average(5), "{s:?}");
        assert!(SalesShares { days: [1.0 / 7.0; DAYS], weeks: 2 }.at_least_average(6), "the average day itself");
        // A day scanned half as long with half the units sells as much.
        let mut half = weeks.clone();
        half.get_mut(&-3).unwrap()[3] /= 2.0;
        let mut fewer = sold.clone();
        for x in fewer.iter_mut().filter(|x| x.0 == ANCHOR - 3 * WEEK + 3 * DAY) {
            x.1 = 5;
        }
        assert!((sales_shares(&fewer, &half, ANCHOR).unwrap().days[3] - s.days[3]).abs() < 1e-12);
        // One week with sales is not enough; nothing scanned, nothing.
        let once: Vec<(Timestamp, u64)> = sold.iter().copied().filter(|x| x.0 < ANCHOR - 2 * WEEK).collect();
        assert!(sales_shares(&once, &weeks, ANCHOR).is_none());
        assert!(sales_shares(&sold, &BTreeMap::new(), ANCHOR).is_none());
    }
}
