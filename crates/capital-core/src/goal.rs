//! The gold goal as odds: "7 in 10. You reach 1,000g by 24 December in
//! about 7 cases in 10, if you make no extraordinary purchase."
//!
//! The chance comes from simulating the days left ([`PATHS`] paths) on the
//! account's own daily flows of gold, as the ledger and the gold record
//! give them:
//!
//! 1. **The flows.** Each day of the last weeks: what trade brought (net
//!    sales less purchases and deposits lost) plus the rest of the change
//!    of the gold (quests, repairs). Days without play are true zeros and
//!    stay in the sample: breaks count.
//! 2. **One-off spending out** ([`split_one_offs`]): an outflow that is no
//!    auction trade and goes beyond three times the typical deviation of
//!    the other days does not enter the pace; it is shown apart. Gold spent
//!    on goods to resell is trade, not a loss.
//! 3. **A resampling that does not trust a short history**: each path first
//!    resamples the history itself, then draws the days in blocks of three
//!    (good days come in a row), then takes a factor for the market's
//!    regime ([`regime_sd`]).
//! 4. **The trend of the plan's value** ([`plan_trend`]), with its
//!    uncertainty, once ten days of it are saved; until then the spread
//!    alone, and the sentence says so.
//! 5. **The anchor of today's plan**: with fewer than seven days played,
//!    a played day is drawn from today's plan (its band, times what the
//!    player realises of it) with weight `7 / (n + 7)`, from the history
//!    with weight `n / (n + 7)`. Seven is a starting value (a week, one
//!    reset cycle), not an estimate.
//! 6. **The gold that limits** ([`BudgetCurve`]): the plan's value at four
//!    budgets, interpolated along each path's gold.
//!
//! What the simulation cannot see is a large purchase to come: the chance
//! is "if you make no extraordinary purchase", always.
//!
//! It is tested on a simulator whose truth is known (players with two
//! weeks of history, a market regime that drifts, days off, big purchases:
//! [`sim`], `capital backtest --goal`).

use serde::{Deserialize, Serialize};

use crate::outcome::{inverse_normal, Quantiles3};

pub mod sim;

/// Paths simulated.
pub const PATHS: usize = 2_000;
/// The weight of the player's own days against today's plan: `n / (n +
/// ANCHOR_DAYS)`, under [`ANCHOR_DAYS`] days played.
pub const ANCHOR_DAYS: f64 = 7.0;
/// Days of the gold record the odds need ("not measurable yet" before).
pub const MIN_HISTORY_DAYS: usize = 3;
/// Days of the plan's value before its trend is used.
pub const TREND_MIN_DAYS: usize = 10;
/// Days drawn together.
pub const BLOCK: usize = 3;
/// An outflow beyond this many typical deviations of the other days is a
/// one-off.
pub const ONE_OFF_TIMES: f64 = 3.0;
/// ... and never one under this share of the gold.
pub const ONE_OFF_FLOOR: f64 = 0.01;
/// The longest a path is followed (days), for the dates of arrival.
pub const MAX_HORIZON: usize = 120;
/// The steepest trend of the plan's value a path may take, a day (in
/// logs): a halving in under a week at most.
pub const MAX_SLOPE: f64 = 0.12;

/// One day of the account's gold record.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct GoalDay {
    /// What trade brought (copper): net sales less purchases and deposits.
    pub trade: f64,
    /// The rest of the change of the gold that day.
    pub rest: f64,
    pub played: bool,
}

/// The daily flows that make the pace, and what was left out.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Flows {
    /// Per day (oldest first): trade plus the rest, the one-offs out.
    pub days: Vec<f64>,
    pub played: Vec<bool>,
    /// Gold of the one-off outflows beyond the usual day, and their days.
    pub one_off: f64,
    pub one_off_days: u32,
}

impl Flows {
    pub fn played_days(&self) -> usize {
        self.played.iter().filter(|p| **p).count()
    }
}

fn median(v: &[f64]) -> f64 {
    if v.is_empty() {
        return 0.0;
    }
    let mut s = v.to_vec();
    s.sort_by(|a, b| a.total_cmp(b));
    let n = s.len();
    if n % 2 == 1 { s[n / 2] } else { (s[n / 2 - 1] + s[n / 2]) / 2.0 }
}

/// Separates the one-off spending from the days: a day whose rest (the
/// change that is not trade) falls below the other days' median by more
/// than [`ONE_OFF_TIMES`] their typical (mean absolute) deviation, and by
/// [`ONE_OFF_FLOOR`] of the gold at least, keeps the usual rest; what it
/// spent beyond is the one-off.
pub fn split_one_offs(days: &[GoalDay], gold: f64) -> Flows {
    let rest: Vec<f64> = days.iter().map(|d| d.rest).collect();
    let mut out = Flows { days: Vec::with_capacity(days.len()), played: days.iter().map(|d| d.played).collect(), ..Default::default() };
    for (i, d) in days.iter().enumerate() {
        let others: Vec<f64> = rest.iter().enumerate().filter(|(j, _)| *j != i).map(|(_, r)| *r).collect();
        let med = median(&others);
        let dev = if others.is_empty() { 0.0 } else { others.iter().map(|r| (r - med).abs()).sum::<f64>() / others.len() as f64 };
        let limit = (ONE_OFF_TIMES * dev).max(ONE_OFF_FLOOR * gold.abs());
        if d.rest < 0.0 && d.rest < med - limit {
            out.one_off += med - d.rest;
            out.one_off_days += 1;
            out.days.push(d.trade + med);
        } else {
            out.days.push(d.trade + d.rest);
        }
    }
    out
}

/// The trend of the plan's value: the slope of its logarithm a day, with
/// its standard error.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Trend {
    pub slope: f64,
    pub se: f64,
    pub days: u32,
}

/// The trend of a series of the plan's value `(day, value)`, from
/// [`TREND_MIN_DAYS`] days with a positive value (least squares on the
/// logarithm); `None` before.
pub fn plan_trend(values: &[(i64, f64)]) -> Option<Trend> {
    let pts: Vec<(f64, f64)> = values.iter().filter(|(_, v)| *v > 0.0 && v.is_finite()).map(|(d, v)| (*d as f64, v.ln())).collect();
    if pts.len() < TREND_MIN_DAYS {
        return None;
    }
    let n = pts.len() as f64;
    let mx = pts.iter().map(|p| p.0).sum::<f64>() / n;
    let my = pts.iter().map(|p| p.1).sum::<f64>() / n;
    let sxx: f64 = pts.iter().map(|p| (p.0 - mx).powi(2)).sum();
    if sxx <= 0.0 {
        return None;
    }
    let slope = pts.iter().map(|p| (p.0 - mx) * (p.1 - my)).sum::<f64>() / sxx;
    let resid: f64 = pts.iter().map(|p| (p.1 - my - slope * (p.0 - mx)).powi(2)).sum();
    let se = (resid / (n - 2.0) / sxx).sqrt();
    Some(Trend { slope, se, days: pts.len() as u32 })
}

/// The spread of the market's regime over `k` days: the standard
/// deviation of `ln(V[t + k] / V[t])` of the plan's value on a real month
/// of a European house (0.22 at one day, 0.33 at three, about 0.6 from a
/// week on), interpolated.
pub fn regime_sd(k: f64) -> f64 {
    const PTS: [(f64, f64); 5] = [(0.0, 0.0), (1.0, 0.22), (3.0, 0.33), (7.0, 0.59), (14.0, 0.62)];
    if k >= PTS[4].0 {
        return PTS[4].1;
    }
    for w in PTS.windows(2) {
        if k <= w[1].0 {
            let t = (k - w[0].0) / (w[1].0 - w[0].0);
            return w[0].1 + t * (w[1].1 - w[0].1);
        }
    }
    PTS[4].1
}

/// Today's plan as the anchor of a played day: its band (copper, P10,
/// median, P90; a point when it has none), times what the player realises
/// of the plan's figures (1 until measured).
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct PlanAnchor {
    pub band: Quantiles3,
    pub realised: f64,
}

impl PlanAnchor {
    pub fn point(v: f64) -> PlanAnchor {
        PlanAnchor { band: Quantiles3::new(v, v, v), realised: 1.0 }
    }
}

/// The plan's value at budgets around today's: `(budget, value)`, the gold
/// that limits a player who has little.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct BudgetCurve {
    /// Today's gold to spend.
    pub cash: f64,
    /// Sorted by budget; today's among them.
    pub points: Vec<(f64, f64)>,
}

impl BudgetCurve {
    /// The plan's value at `budget`, linear in the logarithm of the budget
    /// between the points, flat beyond them.
    pub fn value(&self, budget: f64) -> Option<f64> {
        let pts: Vec<(f64, f64)> = self.points.iter().copied().filter(|(b, v)| *b > 0.0 && v.is_finite()).collect();
        let (first, last) = (pts.first()?, pts.last()?);
        if budget <= first.0 {
            return Some(first.1);
        }
        if budget >= last.0 {
            return Some(last.1);
        }
        for w in pts.windows(2) {
            if budget <= w[1].0 {
                let t = (budget.ln() - w[0].0.ln()) / (w[1].0.ln() - w[0].0.ln()).max(1e-12);
                return Some(w[0].1 + t * (w[1].1 - w[0].1));
            }
        }
        Some(last.1)
    }

    /// The plan's value at `budget` over today's (1 where unknown or where
    /// today's plan is worth nothing).
    pub fn factor(&self, budget: f64) -> f64 {
        match (self.value(budget), self.value(self.cash)) {
            (Some(v), Some(today)) if today > 0.0 => (v / today).clamp(0.0, 8.0),
            _ => 1.0,
        }
    }
}

/// What the simulation is asked.
#[derive(Clone, Debug, PartialEq)]
pub struct GoalSpec {
    pub flows: Flows,
    /// Gold still needed (copper).
    pub remaining: f64,
    /// Days until the deadline.
    pub days_left: f64,
    /// Gold of the account now, and the share of it the plan may spend
    /// (the reserve set aside).
    pub gold: f64,
    pub anchor: Option<PlanAnchor>,
    /// The trend of the plan's value, used when `use_trend`.
    pub trend: Option<Trend>,
    pub use_trend: bool,
    pub curve: Option<BudgetCurve>,
    /// The share of the gold the plan spends (1 − the reserve).
    pub spend_share: f64,
    /// Days followed past the deadline, for the dates of arrival.
    pub horizon: usize,
    pub paths: usize,
    pub seed: u64,
    /// One more day of play a week (lever), the plan worth this much more
    /// on a played day (the time "long"), the reserve not touched, more
    /// days to the deadline.
    pub extra_play: bool,
    pub plan_scale: f64,
    pub no_reserve: bool,
    pub extra_days: f64,
}

impl GoalSpec {
    pub fn new(flows: Flows, remaining: f64, days_left: f64, gold: f64) -> GoalSpec {
        GoalSpec {
            flows,
            remaining,
            days_left,
            gold,
            anchor: None,
            trend: None,
            use_trend: false,
            curve: None,
            spend_share: 1.0,
            horizon: days_left.ceil().max(1.0) as usize,
            paths: PATHS,
            seed: 0x60A1_0DD5,
            extra_play: false,
            plan_scale: 1.0,
            no_reserve: false,
            extra_days: 0.0,
        }
    }
}

/// The word beside the tenths.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum GoalWord {
    AlmostSure,
    Likely,
    InTheBalance,
    Hard,
    VeryHard,
}

impl GoalWord {
    /// Fixed thresholds: 9–10 almost sure, 7–8 likely, 4–6 in the balance,
    /// 2–3 hard, 0–1 very hard.
    pub fn of(tenths: u8) -> GoalWord {
        match tenths {
            9.. => GoalWord::AlmostSure,
            7 | 8 => GoalWord::Likely,
            4..=6 => GoalWord::InTheBalance,
            2 | 3 => GoalWord::Hard,
            _ => GoalWord::VeryHard,
        }
    }

    pub fn as_str(self) -> &'static str {
        match self {
            GoalWord::AlmostSure => "almost_sure",
            GoalWord::Likely => "likely",
            GoalWord::InTheBalance => "in_the_balance",
            GoalWord::Hard => "hard",
            GoalWord::VeryHard => "very_hard",
        }
    }

    pub fn text(self, it: bool) -> &'static str {
        match (self, it) {
            (GoalWord::AlmostSure, true) => "quasi certo",
            (GoalWord::Likely, true) => "probabile",
            (GoalWord::InTheBalance, true) => "in bilico",
            (GoalWord::Hard, true) => "difficile",
            (GoalWord::VeryHard, true) => "molto difficile",
            (GoalWord::AlmostSure, false) => "almost sure",
            (GoalWord::Likely, false) => "likely",
            (GoalWord::InTheBalance, false) => "in the balance",
            (GoalWord::Hard, false) => "hard",
            (GoalWord::VeryHard, false) => "very hard",
        }
    }
}

/// What the simulation says.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct GoalOdds {
    /// The chance of reaching the goal by the deadline.
    pub p: f64,
    pub tenths: u8,
    /// Days from now to the arrival: P10, median, P90 (`None`: later than
    /// the days followed).
    pub eta_p10: Option<f64>,
    pub eta_p50: Option<f64>,
    pub eta_p90: Option<f64>,
    pub paths: usize,
    /// Days played in the history and the weight of the history against
    /// today's plan.
    pub played_days: u32,
    pub own_weight: f64,
    pub trend_used: bool,
}

/// A small deterministic generator (the same history and seed give the
/// same odds).
pub(crate) struct Rng(u64);

impl Rng {
    pub(crate) fn new(seed: u64) -> Rng {
        Rng(seed ^ 0x9E37_79B9_7F4A_7C15)
    }
    pub(crate) fn next_u64(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    }
    pub(crate) fn unit(&mut self) -> f64 {
        ((self.next_u64() >> 11) as f64 + 0.5) / (1u64 << 53) as f64
    }
    pub(crate) fn below(&mut self, n: usize) -> usize {
        if n == 0 {
            0
        } else {
            (self.next_u64() % n as u64) as usize
        }
    }
    pub(crate) fn normal(&mut self) -> f64 {
        inverse_normal(self.unit())
    }
    pub(crate) fn uniform(&mut self, a: f64, b: f64) -> f64 {
        a + (b - a) * self.unit()
    }
}

/// The chance of reaching the goal ([module docs](self)). `None` without
/// [`MIN_HISTORY_DAYS`] days of record: "not measurable yet".
pub fn goal_odds(spec: &GoalSpec) -> Option<GoalOdds> {
    let h = spec.flows.days.len();
    if h < MIN_HISTORY_DAYS {
        return None;
    }
    let played_n = spec.flows.played_days();
    let own_weight = if spec.anchor.is_some() && (played_n as f64) < ANCHOR_DAYS { played_n as f64 / (played_n as f64 + ANCHOR_DAYS) } else { 1.0 };
    let days_left = (spec.days_left + spec.extra_days).max(0.0);
    if spec.remaining <= 0.0 {
        return Some(GoalOdds { p: 1.0, tenths: 10, eta_p10: Some(0.0), eta_p50: Some(0.0), eta_p90: Some(0.0), paths: 0, played_days: played_n as u32, own_weight, trend_used: false });
    }
    let horizon = spec.horizon.max(days_left.ceil() as usize).clamp(1, MAX_HORIZON);
    let whole = days_left.floor() as usize;
    let frac = days_left - whole as f64;
    let paths = spec.paths.max(1);
    let sd = regime_sd((horizon as f64 / 2.0).max(1.0));
    let trend = spec.trend.filter(|_| spec.use_trend);
    let played_share = played_n as f64 / h as f64;
    // One more day a week: a day off becomes a day played this often.
    let extra = if spec.extra_play && played_share < 1.0 { ((1.0 / 7.0) / (1.0 - played_share)).min(1.0) } else { 0.0 };
    let played_idx: Vec<usize> = (0..h).filter(|i| spec.flows.played[*i]).collect();
    // The reserve put to work (lever): the plan's budget grows by it.
    let reserve_factor = if spec.no_reserve && spec.spend_share > 0.0 { 1.0 / spec.spend_share.clamp(0.05, 1.0) } else { 1.0 };
    let mut rng = Rng::new(spec.seed);
    let mut lever_rng = Rng::new(spec.seed ^ 0x1E7E_8000);
    let mut reached = 0usize;
    let mut etas: Vec<f64> = Vec::with_capacity(paths);
    // Each resampled day keeps how many days before now it was: with a
    // trend, a past day is brought to today's level first.
    let mut hist: Vec<(f64, bool, f64)> = vec![(0.0, false, 0.0); h];
    for _ in 0..paths {
        // (a) the history itself resampled
        for slot in hist.iter_mut() {
            let i = rng.below(h);
            *slot = (spec.flows.days[i], spec.flows.played[i], (h - i) as f64);
        }
        // (c) the regime of this path, and its trend
        let scale = (sd * rng.normal()).exp();
        let slope = trend.map(|t| (t.slope + t.se * rng.normal()).clamp(-MAX_SLOPE, MAX_SLOPE));
        let mut cum = 0.0;
        let mut at_deadline: Option<f64> = None;
        let mut eta: Option<f64> = None;
        let mut day = 0usize;
        while day < horizon {
            // (b) a block of three days
            let start = rng.below(h);
            for j in 0..BLOCK {
                if day >= horizon {
                    break;
                }
                let (mut v, mut played, mut ago) = hist[(start + j) % h];
                // A day off played instead (lever), drawn among the days played.
                let u = lever_rng.unit();
                let pick = lever_rng.below(played_idx.len().max(1));
                if !played && extra > 0.0 && u < extra && !played_idx.is_empty() {
                    v = spec.flows.days[played_idx[pick]];
                    ago = (h - played_idx[pick]) as f64;
                    played = true;
                }
                // Today's plan in place of the player's own day, with
                // little history.
                let a = rng.unit();
                let z = rng.normal();
                if played && own_weight < 1.0 {
                    if let Some(anchor) = &spec.anchor {
                        if a >= own_weight {
                            v = anchor.band.at_z(z) * anchor.realised;
                            ago = 0.0;
                        }
                    }
                }
                if v > 0.0 {
                    let mut f = scale * spec.plan_scale.max(0.0);
                    // The trend: the day brought to today's level, then on
                    // to the day ahead.
                    if let Some(s) = slope {
                        f *= (s * (ago + day as f64)).exp();
                    }
                    if let Some(curve) = &spec.curve {
                        // The plan of a richer (or poorer) day: its value at
                        // the budget the path's gold gives, over today's.
                        let growth = if spec.gold > 0.0 { (spec.gold + cum).max(0.0) / spec.gold } else { 1.0 };
                        f *= curve.factor((curve.cash * growth * reserve_factor).max(1.0));
                    }
                    v *= f;
                }
                let before = cum;
                cum += v;
                if day == whole && at_deadline.is_none() {
                    at_deadline = Some(before + frac * v);
                }
                if eta.is_none() && cum >= spec.remaining {
                    let need = spec.remaining - before;
                    let part = if v > 0.0 { (need / v).clamp(0.0, 1.0) } else { 1.0 };
                    eta = Some(day as f64 + part);
                }
                day += 1;
            }
        }
        let at_deadline = at_deadline.unwrap_or(cum);
        if at_deadline >= spec.remaining {
            reached += 1;
        }
        etas.push(eta.unwrap_or(f64::INFINITY));
    }
    let p = reached as f64 / paths as f64;
    etas.sort_by(|a, b| a.total_cmp(b));
    let q = |x: f64| {
        let v = etas[((x * (paths - 1) as f64).round() as usize).min(paths - 1)];
        v.is_finite().then_some(v)
    };
    Some(GoalOdds {
        p,
        tenths: crate::outcome::tenths(p),
        eta_p10: q(0.1),
        eta_p50: q(0.5),
        eta_p90: q(0.9),
        paths,
        played_days: played_n as u32,
        own_weight,
        trend_used: trend.is_some(),
    })
}

/// What could move the odds, one thing at a time.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Lever {
    /// Playing one more day a week.
    OneMoreDay,
    /// "A lot of time" today instead of "the usual".
    LongTime,
    /// Not keeping the reserve aside.
    NoReserve,
    /// Three more days to the deadline.
    ThreeMoreDays,
}

impl Lever {
    pub const ALL: [Lever; 4] = [Lever::OneMoreDay, Lever::LongTime, Lever::NoReserve, Lever::ThreeMoreDays];

    pub fn as_str(self) -> &'static str {
        match self {
            Lever::OneMoreDay => "one_more_day",
            Lever::LongTime => "long_time",
            Lever::NoReserve => "no_reserve",
            Lever::ThreeMoreDays => "three_more_days",
        }
    }

    pub fn text(self, it: bool) -> &'static str {
        match (self, it) {
            (Lever::OneMoreDay, true) => "giocare un giorno in più a settimana",
            (Lever::LongTime, true) => "scegliere «tanto tempo» invece del solito",
            (Lever::NoReserve, true) => "non tenere da parte la riserva",
            (Lever::ThreeMoreDays, true) => "tre giorni in più di scadenza",
            (Lever::OneMoreDay, false) => "playing one more day a week",
            (Lever::LongTime, false) => "choosing \"a lot of time\" instead of the usual",
            (Lever::NoReserve, false) => "not keeping the reserve aside",
            (Lever::ThreeMoreDays, false) => "three more days to the deadline",
        }
    }
}

/// The lever that moves the odds most, with the odds it gives, when it
/// moves them by a tenth at least. `long_ratio`: the plan with a lot of
/// time over the usual one (1 when the time does not bind or is not
/// measured).
pub fn best_lever(spec: &GoalSpec, base: &GoalOdds, long_ratio: f64) -> Option<(Lever, GoalOdds)> {
    if base.tenths >= 10 {
        return None;
    }
    let mut best: Option<(Lever, GoalOdds)> = None;
    for lever in Lever::ALL {
        let mut s = spec.clone();
        match lever {
            Lever::OneMoreDay => {
                if s.flows.played_days() >= s.flows.days.len() {
                    continue;
                }
                s.extra_play = true;
            }
            Lever::LongTime => {
                if long_ratio <= 1.01 {
                    continue;
                }
                s.plan_scale = long_ratio;
            }
            Lever::NoReserve => {
                if s.curve.is_none() || s.spend_share >= 0.999 {
                    continue;
                }
                s.no_reserve = true;
            }
            Lever::ThreeMoreDays => s.extra_days = 3.0,
        }
        let Some(o) = goal_odds(&s) else { continue };
        if o.tenths > base.tenths && best.as_ref().map_or(true, |b| o.p > b.1.p) {
            best = Some((lever, o));
        }
    }
    best
}

#[cfg(test)]
mod tests {
    use super::*;

    fn flows(v: &[f64]) -> Flows {
        Flows { days: v.to_vec(), played: v.iter().map(|x| *x != 0.0).collect(), ..Default::default() }
    }

    #[test]
    fn a_big_purchase_outside_trade_is_left_out_and_shown_apart() {
        // Two weeks earning 50 g a day of trade, small repairs, a 2 000 g
        // mount on day 9; gold spent on goods to resell (trade) stays.
        let g = 10_000.0;
        let mut days: Vec<GoalDay> = (0..14).map(|i| GoalDay { trade: 50.0 * g, rest: if i % 3 == 0 { -2.0 * g } else { 0.5 * g }, played: true }).collect();
        days[9].rest = -2_000.0 * g;
        days[4].trade = -400.0 * g;
        let f = split_one_offs(&days, 5_000.0 * g);
        assert_eq!(f.one_off_days, 1);
        assert!((f.one_off - 2_000.5 * g).abs() < g, "{}", f.one_off / g);
        assert_eq!(f.days[4], -400.0 * g + 0.5 * g, "a purchase to resell is trade");
        // Small days of play are not one-offs.
        let calm: Vec<GoalDay> = (0..10).map(|i| GoalDay { trade: 0.0, rest: [-1.0, 2.0, -3.0, 0.5][i % 4] * g, played: true }).collect();
        assert_eq!(split_one_offs(&calm, 1_000.0 * g).one_off_days, 0);
    }

    #[test]
    fn words_follow_the_tenths() {
        assert_eq!(GoalWord::of(10), GoalWord::AlmostSure);
        assert_eq!(GoalWord::of(9), GoalWord::AlmostSure);
        assert_eq!(GoalWord::of(7), GoalWord::Likely);
        assert_eq!(GoalWord::of(4), GoalWord::InTheBalance);
        assert_eq!(GoalWord::of(6), GoalWord::InTheBalance);
        assert_eq!(GoalWord::of(3), GoalWord::Hard);
        assert_eq!(GoalWord::of(1), GoalWord::VeryHard);
        assert_eq!(GoalWord::of(0), GoalWord::VeryHard);
    }

    #[test]
    fn no_history_no_number() {
        let s = GoalSpec::new(flows(&[10.0, 0.0]), 100.0, 10.0, 1_000.0);
        assert!(goal_odds(&s).is_none());
    }

    #[test]
    fn odds_rise_with_the_pace_and_the_days() {
        let f = flows(&[100.0, 0.0, 120.0, 80.0, 0.0, 110.0, 90.0, 100.0, 0.0, 130.0, 70.0, 100.0, 0.0, 95.0]);
        let mean = f.days.iter().sum::<f64>() / f.days.len() as f64;
        let at = |remaining: f64, days: f64| goal_odds(&GoalSpec::new(f.clone(), remaining, days, 10_000.0)).unwrap();
        let easy = at(mean * 10.0 * 0.5, 10.0);
        let even = at(mean * 10.0, 10.0);
        let hard = at(mean * 10.0 * 2.0, 10.0);
        assert!(easy.p > even.p && even.p > hard.p, "{} {} {}", easy.p, even.p, hard.p);
        assert!(easy.tenths >= 8 && hard.tenths <= 2, "{} {}", easy.tenths, hard.tenths);
        assert!((3..=7).contains(&even.tenths), "{}", even.tenths);
        // The dates of arrival are ordered.
        let (a, b, c) = (even.eta_p10.unwrap(), even.eta_p50.unwrap(), even.eta_p90.unwrap_or(f64::INFINITY));
        assert!(a <= b && b <= c, "{a} {b} {c}");
        // Three more days help; a goal already reached is reached.
        let mut s = GoalSpec::new(f.clone(), mean * 10.0, 10.0, 10_000.0);
        let (lever, more) = best_lever(&s, &even, 1.0).expect("a lever");
        assert!(more.p > even.p, "{lever:?}");
        s.remaining = 0.0;
        assert_eq!(goal_odds(&s).unwrap().tenths, 10);
        // The same history, the same odds.
        assert_eq!(at(mean * 10.0, 10.0), even);
    }

    #[test]
    fn little_history_leans_on_todays_plan() {
        // Two days played out of five: the plan says 100 a played day.
        let f = flows(&[0.0, 40.0, 0.0, 0.0, 30.0]);
        let mut s = GoalSpec::new(f, 300.0, 6.0, 10_000.0);
        let alone = goal_odds(&s).unwrap();
        s.anchor = Some(PlanAnchor { band: Quantiles3::new(60.0, 100.0, 140.0), realised: 1.0 });
        let anchored = goal_odds(&s).unwrap();
        assert!((anchored.own_weight - 2.0 / 9.0).abs() < 1e-9);
        assert!(anchored.p > alone.p, "{} {}", anchored.p, alone.p);
    }

    #[test]
    fn the_trend_of_the_plan_and_the_gold_that_limits() {
        // A value halving every week: slope ln(0.5)/7.
        let series: Vec<(i64, f64)> = (0..12).map(|d| (d, 1_000.0 * (0.5f64).powf(d as f64 / 7.0))).collect();
        let t = plan_trend(&series).unwrap();
        assert!((t.slope - 0.5f64.ln() / 7.0).abs() < 1e-9 && t.se < 1e-9, "{t:?}");
        assert!(plan_trend(&series[..9]).is_none(), "fewer than ten days: no trend");
        let f = flows(&[100.0; 14]);
        let mut s = GoalSpec::new(f, 1_000.0, 14.0, 10_000.0);
        let flat = goal_odds(&s).unwrap();
        s.trend = Some(t);
        s.use_trend = true;
        let falling = goal_odds(&s).unwrap();
        assert!(falling.trend_used && falling.p < flat.p, "{} {}", falling.p, flat.p);
        // The plan worth twice as much with twice the gold.
        let c = BudgetCurve { cash: 1_000.0, points: vec![(500.0, 50.0), (1_000.0, 100.0), (2_000.0, 200.0), (4_000.0, 300.0)] };
        assert_eq!(c.factor(1_000.0), 1.0);
        assert!((c.factor(2_000.0) - 2.0).abs() < 1e-9);
        assert!((c.factor(1_414.213_562_373_095) - 1.5).abs() < 1e-6, "linear in the log of the budget");
        assert_eq!(c.factor(10_000.0), 3.0);
    }
}
