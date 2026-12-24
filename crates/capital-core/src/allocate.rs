//! What to do today with the gold and the time the player has: crafts,
//! bargains, trades between houses and sales from stock in one plan.
//!
//! Every action comes as a list of steps (one craft, one unit bought to
//! sell again, one lot posted), each with the gold it ties up, the minutes
//! it takes when they are measured, and its outcome scenario by scenario
//! ([`crate::outcome::Sample`]). A step is worth its *prudent* value:
//!
//! ```text
//! W = (1 − ρ) · E[G] + ρ · E[G | the worst fifth of the scenarios]      ρ = 0, ¼, ½
//! ```
//!
//! for the bold, balanced and prudent profiles ([`Risk`]): definitions of
//! what prudent means, like a confidence level, not estimates. The worst
//! fifth is the plan's own, so a second lot of the same item adds risk and
//! another item adds less.
//!
//! Steps are taken one at a time, the best value per unit of what binds:
//! per gold when time does not bind (the return on gold), per minute when
//! gold does not (gold per minute), and on a mix of the two when both do.
//! What the last step was worth per copper and per minute are the shadow
//! prices of gold and time ("an hour of your time is worth 22 g today").
//! An action stops when its next step is worth nothing (the unit that would
//! not sell), does not fit the gold or the time left, or would put more of
//! the player's gold on one item than a fraction of the Kelly stake of its
//! outcome (a half, a quarter for the prudent profile: probabilities that
//! are estimated bet too much at full Kelly).
//!
//! **Exact where the plan is small** ([`exact`]): taking the best step at a
//! time is not always the best plan (a dear step that fits the gold
//! exactly can be worth more than the two cheap ones that leave it out).
//! When the choices are few ([`EXACT_OPTIONS`]), a branch and bound over
//! each action's number of steps finds the plan worth most under the same
//! limits, the same prudent value and the same cap per item; it starts
//! from the greedy plan, so it is never worth less, and it is called exact
//! only when the search ended within [`EXACT_NODES`] partial plans. Its
//! bound: a plan `P` with more steps `R` added is worth at most `W(P) +
//! Σ ((1 − ρ) · E[R_a] + ρ · the mean of R_a's best fifth)` (the worst
//! fifth of `P + R` is at most `P`'s worst fifth plus `R` on the same
//! scenarios), each action at its best, or filled in by return on the gold
//! (and on the minutes) left as a fractional knapsack, the smallest of the
//! three. On 2,000 generated plans of 2 to 12 actions ([`exact_study`],
//! every profile, limits from a tenth of what every step would take to all
//! of it) the exact plan was never worth less than the greedy one, and
//! worth more on 693 (35 %): by 3.7 % of the greedy plan's value on
//! average there, by 3.6 times at the most (a greedy plan worth a few
//! copper). The search ended on 1,774 of them (89 %); the rest keep the
//! best plan it found, never under the greedy one.

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};

use crate::money::Copper;
use crate::outcome::{Evidence, Outcome, Sample, WORST_SHARE};
use crate::ItemId;

/// How much of the worst cases the plan weighs.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Risk {
    /// The mean only.
    #[default]
    Bold,
    /// A quarter on the worst fifth.
    Balanced,
    /// Half on the worst fifth, and a quarter of the Kelly stake.
    Prudent,
}

impl Risk {
    pub fn rho(self) -> f64 {
        match self {
            Risk::Bold => 0.0,
            Risk::Balanced => 0.25,
            Risk::Prudent => 0.5,
        }
    }

    /// The share of the Kelly stake an item may take.
    pub fn kelly_share(self) -> f64 {
        match self {
            Risk::Prudent => 0.25,
            _ => 0.5,
        }
    }

    pub fn as_str(self) -> &'static str {
        match self {
            Risk::Bold => "bold",
            Risk::Balanced => "balanced",
            Risk::Prudent => "prudent",
        }
    }

    pub fn parse(s: &str) -> Option<Risk> {
        Some(match s {
            "bold" => Risk::Bold,
            "balanced" => Risk::Balanced,
            "prudent" => Risk::Prudent,
            _ => return None,
        })
    }
}

/// What the plan may use.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Limits {
    /// Gold to spend (the reserve already set aside).
    pub cash: Copper,
    /// Minutes of play, when the player's times are measured; `None`: time
    /// is not a limit (and not shown).
    pub minutes: Option<f64>,
    /// All the gold of the player, the base of the cap per item.
    pub wealth: Copper,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ActionKind {
    Craft,
    Flip,
    Carry,
    Sell,
}

impl ActionKind {
    pub fn as_str(self) -> &'static str {
        match self {
            ActionKind::Craft => "craft",
            ActionKind::Flip => "flip",
            ActionKind::Carry => "carry",
            ActionKind::Sell => "sell",
        }
    }
}

/// One step of an action.
#[derive(Clone, Debug, PartialEq)]
pub struct Step {
    /// Gold it ties up (copper).
    pub gold: Copper,
    /// Minutes it takes (0 when not measured).
    pub minutes: f64,
    /// What it brings, scenario by scenario (copper).
    pub value: Sample,
}

/// A candidate action: a recipe's batch, a bargain, a trade, a sale.
#[derive(Clone, Debug, PartialEq)]
pub struct Action {
    pub kind: ActionKind,
    pub item_id: ItemId,
    /// Stable across refreshes: what a line was, to keep the plan steady.
    pub key: String,
    pub name: String,
    pub steps: Vec<Step>,
    /// Where its figures come from, and their cases.
    pub evidence: Evidence,
    pub cases: u32,
}

/// Why an action took the steps it took.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Stop {
    /// Every step it had.
    Whole,
    /// The next step is worth nothing (it would not sell, or not cover
    /// its cost).
    Value,
    /// No gold left for the next step.
    Cash,
    /// No time left for the next step.
    Time,
    /// More of the player's gold on one item than the plan allows.
    ItemCap,
}

impl Stop {
    pub fn as_str(self) -> &'static str {
        match self {
            Stop::Whole => "whole",
            Stop::Value => "value",
            Stop::Cash => "cash",
            Stop::Time => "time",
            Stop::ItemCap => "item_cap",
        }
    }
}

/// A line of the plan.
#[derive(Clone, Debug, PartialEq)]
pub struct Line {
    pub action: usize,
    pub steps: usize,
    pub gold: Copper,
    pub minutes: f64,
    pub sample: Sample,
    pub stop: Stop,
}

/// What constraint the plan ran into.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Binding {
    /// Neither: every action stopped on its own value.
    #[default]
    None,
    Gold,
    Time,
    Both,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Allocation {
    pub lines: Vec<Line>,
    /// Actions left out entirely, and why.
    pub left_out: Vec<(usize, Stop)>,
    pub sample: Sample,
    pub gold: Copper,
    pub minutes: f64,
    /// What one more copper and one more minute would have been worth
    /// (copper of prudent value): the last step's value per unit of what
    /// bound it; 0 for what did not bind.
    pub shadow_gold: f64,
    pub shadow_minute: f64,
    pub binding: Binding,
    /// Whether the previous plan was kept (the new one was not worth the
    /// change).
    pub kept_previous: bool,
    /// Whether the plan is the best under its limits, proven by the exact
    /// search ([`exact`]); false where the problem was too large for it
    /// (the greedy plan, or the best the search found in its time).
    pub exact: bool,
}

impl Allocation {
    /// The plan's prudent value.
    pub fn value(&self, risk: Risk) -> f64 {
        self.sample.prudent(risk.rho())
    }

    /// The plan's outcome: a range only when every line has one.
    pub fn outcome(&self, actions: &[Action]) -> Outcome {
        let ranged = !self.lines.is_empty() && self.lines.iter().all(|l| actions[l.action].evidence.ranged());
        let cases = self.lines.iter().map(|l| actions[l.action].cases).min().unwrap_or(0);
        let worst = self.lines.iter().map(|l| actions[l.action].evidence).find(|e| !e.ranged()).unwrap_or(Evidence::FirstEstimate);
        self.sample.outcome(if ranged { Evidence::Market } else { worst }, cases)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum Mode {
    Gold,
    Minute,
    /// `λ · gold / cash + (1 − λ) · minutes / time`.
    Mixed(f64),
}

/// The plan ([module docs](self)). `previous`: the lines shown before
/// (key and steps); kept unless the new plan is worth more by over twice
/// the standard error of the difference, scenario by scenario, or one of
/// them now loses at its median.
pub fn allocate(actions: &[Action], limits: &Limits, risk: Risk, previous: Option<&[(String, usize)]>) -> Allocation {
    allocate_with(actions, limits, risk, previous, true)
}

/// [`allocate`], with the exact search where the plan is small (`exact`)
/// or the greedy plan alone: what the study of the two compares.
pub fn allocate_with(actions: &[Action], limits: &Limits, risk: Risk, previous: Option<&[(String, usize)]>, exact_search: bool) -> Allocation {
    let caps: Vec<Option<Copper>> = actions.iter().map(|a| item_cap(a, limits.wealth, risk)).collect();
    let scenarios = actions.iter().flat_map(|a| a.steps.first()).map(|s| s.value.len()).max().unwrap_or(0);
    let mut best = greedy_best(actions, limits, risk, &caps, scenarios);
    if exact_search {
        if let Some(found) = exact(actions, limits, risk, &caps, scenarios, best.0.value(risk)) {
            if let Some(pick) = found.pick {
                let plan = build(actions, limits, risk, &caps, scenarios, &pick);
                if plan.0.value(risk) > best.0.value(risk) + tolerance(best.0.value(risk)) {
                    best = plan;
                }
            }
            best.0.exact = found.complete;
        }
    }
    best.0.binding = match (best.1.both, best.1.cash, best.1.time) {
        (true, _, _) | (false, true, true) => Binding::Both,
        (false, true, false) => Binding::Gold,
        (false, false, true) => Binding::Time,
        _ => Binding::None,
    };
    if best.0.binding == Binding::None || best.0.binding == Binding::Time {
        best.0.shadow_gold = 0.0;
    }
    if best.0.binding == Binding::None || best.0.binding == Binding::Gold {
        best.0.shadow_minute = 0.0;
    }
    let mut out = best.0;
    if let Some(prev) = previous.filter(|p| !p.is_empty()) {
        let steps_of = |a: &Allocation| a.lines.iter().map(|l| (l.action, l.steps)).collect::<BTreeMap<usize, usize>>();
        // (The same plan again is today's, with its reasons.)
        if let Some(mut old) = replay(actions, limits, &caps, prev, scenarios).filter(|old| steps_of(old) != steps_of(&out)) {
            let d: Vec<f64> = out.sample.0.iter().zip(&old.sample.0).map(|(a, b)| a - b).collect();
            let n = d.len().max(1) as f64;
            let mean = d.iter().sum::<f64>() / n;
            let sd = (d.iter().map(|x| (x - mean).powi(2)).sum::<f64>() / (n - 1.0).max(1.0)).sqrt();
            let gain = out.value(risk) - old.value(risk);
            let losing = old.lines.iter().any(|l| l.sample.quantile(0.5) < 0.0);
            if !losing && gain <= 2.0 * sd / n.sqrt() {
                // Why each line stops where it does, and why the others are
                // out, as for any plan.
                let mut pick = vec![0; actions.len()];
                for l in &old.lines {
                    pick[l.action] = l.steps;
                }
                let read = build(actions, limits, risk, &caps, scenarios, &pick).0;
                for l in old.lines.iter_mut() {
                    if let Some(r) = read.lines.iter().find(|r| r.action == l.action) {
                        l.stop = r.stop;
                    }
                }
                old.left_out = read.left_out;
                out = Allocation { shadow_gold: out.shadow_gold, shadow_minute: out.shadow_minute, binding: out.binding, kept_previous: true, exact: false, ..old };
            }
        }
    }
    out
}

/// What counts as worth more: beyond the rounding of sums in another
/// order.
fn tolerance(v: f64) -> f64 {
    1e-9 * v.abs().max(1.0)
}

/// The greedy plan ([module docs](self)): by gold, by minutes, or by the
/// best mix of the two when both bind.
fn greedy_best(actions: &[Action], limits: &Limits, risk: Risk, caps: &[Option<Copper>], scenarios: usize) -> (Allocation, Blocked) {
    let run = |mode: Mode| greedy(actions, limits, risk, caps, mode, scenarios);
    let gold = run(Mode::Gold);
    match limits.minutes {
        None => gold,
        Some(_) if !gold.1.time => gold,
        Some(_) => {
            let minute = run(Mode::Minute);
            if !minute.1.cash {
                minute
            } else {
                // Both bind: the mix of the two that is worth most.
                let mut best = gold;
                for l in 1..10 {
                    let c = run(Mode::Mixed(f64::from(l) / 10.0));
                    if c.0.value(risk) > best.0.value(risk) + 1e-9 {
                        best = c;
                    }
                }
                if minute.0.value(risk) > best.0.value(risk) + 1e-9 {
                    best = minute;
                }
                best.1.both = true;
                best
            }
        }
    }
}

#[derive(Clone, Copy, Debug, Default)]
struct Blocked {
    cash: bool,
    time: bool,
    both: bool,
}

fn greedy(actions: &[Action], limits: &Limits, risk: Risk, caps: &[Option<Copper>], mode: Mode, scenarios: usize) -> (Allocation, Blocked) {
    let rho = risk.rho();
    let n = actions.len();
    let mut taken = vec![0usize; n];
    let mut stop: Vec<Option<Stop>> = vec![None; n];
    let mut gold_on = vec![0 as Copper; n];
    let mut minutes_on = vec![0.0f64; n];
    let mut samples: Vec<Sample> = vec![Sample::default(); n];
    let mut plan = Sample::zeros(scenarios);
    let mut worst: Vec<usize> = Vec::new();
    let mut cash_left = limits.cash.max(0);
    let mut minutes_left = limits.minutes.unwrap_or(f64::INFINITY).max(0.0);
    let mut blocked = Blocked::default();
    let mut last = (0.0f64, 0.0f64, 0.0f64); // value, gold, minutes of the last step
    let cash0 = limits.cash.max(1) as f64;
    let time0 = limits.minutes.unwrap_or(1.0).max(1e-9);
    loop {
        let mut best: Option<(usize, f64, f64)> = None;
        for a in 0..n {
            if stop[a].is_some() {
                continue;
            }
            let Some(st) = actions[a].steps.get(taken[a]) else {
                stop[a] = Some(Stop::Whole);
                continue;
            };
            if st.gold > cash_left {
                stop[a] = Some(Stop::Cash);
                blocked.cash = true;
                continue;
            }
            if st.minutes > minutes_left + 1e-9 {
                stop[a] = Some(Stop::Time);
                blocked.time = true;
                continue;
            }
            if caps[a].is_some_and(|c| gold_on[a] + st.gold > c) {
                stop[a] = Some(Stop::ItemCap);
                continue;
            }
            let w = marginal(&st.value, &worst, rho);
            if w <= 0.0 {
                stop[a] = Some(Stop::Value);
                continue;
            }
            let cost = match mode {
                Mode::Gold => st.gold.max(0) as f64,
                Mode::Minute => st.minutes.max(0.0),
                Mode::Mixed(l) => l * st.gold.max(0) as f64 / cash0 + (1.0 - l) * st.minutes.max(0.0) / time0,
            };
            // A step that costs nothing of what binds comes first.
            let ratio = if cost <= 1e-12 { w * 1e12 } else { w / cost };
            if best.map_or(true, |b| ratio > b.1) {
                best = Some((a, ratio, w));
            }
        }
        let Some((a, _, w)) = best else { break };
        let st = &actions[a].steps[taken[a]];
        plan.add(&st.value);
        samples[a].add(&st.value);
        taken[a] += 1;
        cash_left -= st.gold;
        minutes_left -= st.minutes;
        gold_on[a] += st.gold;
        minutes_on[a] += st.minutes;
        last = (w, st.gold as f64, st.minutes);
        if rho > 0.0 {
            worst = plan.worst_indices(WORST_SHARE);
        }
    }
    let mut out = Allocation { sample: plan, ..Default::default() };
    for a in 0..n {
        let why = stop[a].unwrap_or(Stop::Whole);
        if taken[a] == 0 {
            out.left_out.push((a, why));
            continue;
        }
        out.gold += gold_on[a];
        out.minutes += minutes_on[a];
        out.lines.push(Line { action: a, steps: taken[a], gold: gold_on[a], minutes: minutes_on[a], sample: std::mem::take(&mut samples[a]), stop: why });
    }
    // Shadow prices: the last step's value per copper and per minute.
    out.shadow_gold = if last.1 > 0.0 { last.0 / last.1 } else { 0.0 };
    out.shadow_minute = if last.2 > 0.0 { last.0 / last.2 } else { 0.0 };
    (out, blocked)
}

/// The prudent value a step adds to a plan whose worst fifth is `worst`
/// (its own worst fifth while the plan is empty).
fn marginal(step: &Sample, worst: &[usize], rho: f64) -> f64 {
    let mean = step.mean();
    if rho <= 0.0 {
        return mean;
    }
    let tail = if worst.is_empty() {
        step.worst_mean(WORST_SHARE)
    } else {
        worst.iter().map(|i| step.0.get(*i).copied().unwrap_or(0.0)).sum::<f64>() / worst.len() as f64
    };
    (1.0 - rho) * mean + rho * tail
}

/// The exact search runs on plans with at most this many choices in all
/// (each action's possible numbers of steps, none included, within the
/// gold, the time and its cap). A convention, like the next one: the
/// setting up grows with it (each choice's scenarios summed once).
pub const EXACT_OPTIONS: usize = 400;
/// Partial plans the search visits at most; past it, what it found is
/// kept when worth more than the greedy plan, but not called exact. On
/// the 2,000 generated plans of [`exact_study`] (up to 180 choices, 400
/// scenarios) the search took 0.13 ms at the median, 3 ms at the 95th
/// percentile and 4.6 ms at the most, setting up included, and ended on
/// 89 % of them (92 % with 5,000 partial plans, 96 % with 10,000, at up
/// to 10 and 23 ms).
pub const EXACT_NODES: usize = 2_000;

/// What the exact search found: the number of steps of each action of the
/// plan worth most (none when no plan is worth more than `floor`, the
/// greedy plan's value), and whether the search ended (the plan is the
/// best there is) within [`EXACT_NODES`].
#[derive(Clone, Debug, PartialEq)]
pub struct Exact {
    pub pick: Option<Vec<usize>>,
    pub complete: bool,
    pub nodes: usize,
}

/// One action's choices: its first `k` steps, `k` from 0 to the most that
/// fit, with their gold, minutes, summed scenarios and the most they can
/// add to a plan's prudent value (`upper`).
struct Choices {
    action: usize,
    gold: Vec<Copper>,
    minutes: Vec<f64>,
    sample: Vec<Vec<f64>>,
    mean: Vec<f64>,
    upper: Vec<f64>,
    /// The largest `upper`; the best of `upper` per copper (steps that cost
    /// gold) and what the steps without gold add at most; the same per
    /// minute.
    best: f64,
    per_gold: f64,
    free_gold: f64,
    per_minute: f64,
    free_minute: f64,
}

/// The number of the worst fifth of `n` scenarios, as
/// [`Sample::worst_mean`] counts it.
fn fifth(n: usize) -> usize {
    ((n as f64 * WORST_SHARE).ceil() as usize).clamp(1, n.max(1))
}

/// The prudent value of the scenarios `v` (`scratch` a buffer).
fn prudent_of(v: &[f64], rho: f64, scratch: &mut Vec<f64>) -> f64 {
    if v.is_empty() {
        return 0.0;
    }
    let mean = v.iter().sum::<f64>() / v.len() as f64;
    if rho <= 0.0 {
        return mean;
    }
    let k = fifth(v.len());
    scratch.clear();
    scratch.extend_from_slice(v);
    scratch.select_nth_unstable_by(k - 1, |a, b| a.total_cmp(b));
    let tail = scratch[..k].iter().sum::<f64>() / k as f64;
    (1.0 - rho) * mean + rho * tail
}

/// The mean of the best fifth of `v`: the most its worst fifth can add to
/// another's, scenario by scenario.
fn best_fifth(v: &[f64], scratch: &mut Vec<f64>) -> f64 {
    if v.is_empty() {
        return 0.0;
    }
    let k = fifth(v.len());
    scratch.clear();
    scratch.extend_from_slice(v);
    scratch.select_nth_unstable_by(k - 1, |a, b| b.total_cmp(a));
    scratch[..k].iter().sum::<f64>() / k as f64
}

/// The most a set of actions can add, steps that cost a resource filled in
/// by their value per unit of it as a fractional knapsack: each action
/// adds at most `free + min(best, ratio · its share)`.
fn knapsack_bound(parts: &mut [(f64, f64, f64)], budget: f64) -> f64 {
    // (ratio, best, free), the best ratio first.
    parts.sort_by(|a, b| b.0.total_cmp(&a.0));
    let mut left = budget.max(0.0);
    let mut sum = 0.0;
    for (ratio, best, free) in parts.iter() {
        sum += free;
        if *ratio <= 0.0 || left <= 0.0 {
            continue;
        }
        let need = best / ratio;
        if need <= left {
            sum += best;
            left -= need;
        } else {
            sum += ratio * left;
            left = 0.0;
        }
    }
    sum
}

/// The branch and bound over each action's number of steps
/// ([module docs](self)): `None` when the plan is too large for it
/// ([`EXACT_OPTIONS`]).
pub fn exact(actions: &[Action], limits: &Limits, risk: Risk, caps: &[Option<Copper>], scenarios: usize, floor: f64) -> Option<Exact> {
    let rho = risk.rho();
    let cash = limits.cash.max(0);
    let time = limits.minutes.unwrap_or(f64::INFINITY).max(0.0);
    let mut scratch: Vec<f64> = Vec::with_capacity(scenarios);
    // Each action's choices within the gold, the time and its cap.
    let mut options = 0usize;
    let mut room: Vec<(usize, usize)> = Vec::new();
    for (a, act) in actions.iter().enumerate() {
        let (mut g, mut m, mut k) = (0 as Copper, 0.0f64, 0usize);
        for st in &act.steps {
            let (ng, nm) = (g.saturating_add(st.gold.max(0)), m + st.minutes.max(0.0));
            if ng > cash || nm > time + 1e-9 || caps[a].is_some_and(|c| ng > c) {
                break;
            }
            g = ng;
            m = nm;
            k += 1;
        }
        if k > 0 {
            options += k;
            room.push((a, k));
        }
        if options > EXACT_OPTIONS {
            return None;
        }
    }
    let mut choices: Vec<Choices> = Vec::with_capacity(room.len());
    for (a, kmax) in room {
        let mut c = Choices { action: a, gold: vec![0], minutes: vec![0.0], sample: vec![vec![0.0; scenarios]], mean: vec![0.0], upper: vec![0.0], best: 0.0, per_gold: 0.0, free_gold: 0.0, per_minute: 0.0, free_minute: 0.0 };
        for st in actions[a].steps.iter().take(kmax) {
            let mut v = c.sample.last().cloned().unwrap_or_default();
            for (x, y) in v.iter_mut().zip(&st.value.0) {
                *x += y;
            }
            let mean = if v.is_empty() { 0.0 } else { v.iter().sum::<f64>() / v.len() as f64 };
            let upper = if rho > 0.0 { (1.0 - rho) * mean + rho * best_fifth(&v, &mut scratch) } else { mean };
            c.gold.push(c.gold.last().copied().unwrap_or(0) + st.gold.max(0));
            c.minutes.push(c.minutes.last().copied().unwrap_or(0.0) + st.minutes.max(0.0));
            c.sample.push(v);
            c.mean.push(mean);
            c.upper.push(upper);
        }
        for k in 1..c.upper.len() {
            let u = c.upper[k];
            if u <= 0.0 {
                continue;
            }
            c.best = c.best.max(u);
            if c.gold[k] > 0 {
                c.per_gold = c.per_gold.max(u / c.gold[k] as f64);
            } else {
                c.free_gold = c.free_gold.max(u);
            }
            if c.minutes[k] > 0.0 {
                c.per_minute = c.per_minute.max(u / c.minutes[k]);
            } else {
                c.free_minute = c.free_minute.max(u);
            }
        }
        // An action that can add nothing stays out of the search.
        if c.best > 0.0 {
            choices.push(c);
        }
    }
    // The actions that can add most first: the good plans come early and
    // the bound cuts more.
    choices.sort_by(|a, b| b.best.total_cmp(&a.best).then(a.action.cmp(&b.action)));
    let n = choices.len();
    let mut rest_best = vec![0.0f64; n + 1];
    for d in (0..n).rev() {
        rest_best[d] = rest_best[d + 1] + choices[d].best;
    }
    let mut s = Search {
        ch: &choices,
        rho,
        cash,
        time,
        plans: if rho > 0.0 { vec![vec![0.0; scenarios]; n + 1] } else { Vec::new() },
        scratch,
        pick: vec![0; n],
        rest_best,
        best: floor,
        best_pick: None,
        nodes: 0,
        complete: true,
    };
    s.visit(0, 0, 0.0, 0.0, None);
    let pick = s.best_pick.map(|p| {
        let mut out = vec![0usize; actions.len()];
        for (d, k) in p.into_iter().enumerate() {
            out[choices[d].action] = k;
        }
        out
    });
    Some(Exact { pick, complete: s.complete, nodes: s.nodes })
}

struct Search<'a> {
    ch: &'a [Choices],
    rho: f64,
    cash: Copper,
    time: f64,
    /// The plan's scenarios at each depth (the actions before it fixed).
    plans: Vec<Vec<f64>>,
    scratch: Vec<f64>,
    pick: Vec<usize>,
    /// What the actions from each depth on can add at most, each at its
    /// best.
    rest_best: Vec<f64>,
    best: f64,
    best_pick: Option<Vec<usize>>,
    nodes: usize,
    complete: bool,
}

impl Search<'_> {
    fn bound(&self, d: usize, cash_left: Copper, time_left: f64) -> f64 {
        let mut b = self.rest_best[d];
        let mut parts: Vec<(f64, f64, f64)> = self.ch[d..].iter().map(|c| (c.per_gold, c.best, c.free_gold)).collect();
        b = b.min(knapsack_bound(&mut parts, cash_left as f64));
        if time_left.is_finite() {
            let mut parts: Vec<(f64, f64, f64)> = self.ch[d..].iter().map(|c| (c.per_minute, c.best, c.free_minute)).collect();
            b = b.min(knapsack_bound(&mut parts, time_left));
        }
        b
    }

    /// Visits the plans with the actions before `d` fixed (their gold,
    /// minutes and mean so far; `known`: the plan's value when the parent
    /// had it, the last action at no step).
    fn visit(&mut self, d: usize, gold: Copper, minutes: f64, mean: f64, known: Option<f64>) {
        if self.nodes >= EXACT_NODES {
            self.complete = false;
            return;
        }
        self.nodes += 1;
        // The plan so far, the other actions at no step, is a plan.
        let w = match known {
            Some(w) => w,
            None if self.rho <= 0.0 => mean,
            None => prudent_of(&self.plans[d], self.rho, &mut self.scratch),
        };
        if w > self.best + tolerance(self.best) {
            self.best = w;
            let mut p = self.pick.clone();
            p[d..].iter_mut().for_each(|k| *k = 0);
            self.best_pick = Some(p);
        }
        if d == self.ch.len() || w + self.bound(d, self.cash - gold, self.time - minutes) <= self.best + tolerance(self.best) {
            return;
        }
        let c = &self.ch[d];
        for k in (0..c.gold.len()).rev() {
            let (g, m) = (gold + c.gold[k], minutes + c.minutes[k]);
            if g > self.cash || m > self.time + 1e-9 {
                continue;
            }
            if self.rho > 0.0 {
                let (head, tail) = self.plans.split_at_mut(d + 1);
                for ((x, p), y) in tail[0].iter_mut().zip(&head[d]).zip(&c.sample[k]) {
                    *x = p + y;
                }
            }
            self.pick[d] = k;
            self.visit(d + 1, g, m, mean + c.mean[k], (k == 0).then_some(w));
            if !self.complete {
                return;
            }
        }
        self.pick[d] = 0;
    }
}

/// The plan of `pick` (each action's number of steps), as the greedy one
/// reads: lines, what is left out and why, the limits it ran into, and
/// the shadow prices of its least valuable last step.
fn build(actions: &[Action], limits: &Limits, risk: Risk, caps: &[Option<Copper>], scenarios: usize, pick: &[usize]) -> (Allocation, Blocked) {
    let rho = risk.rho();
    let mut out = Allocation { sample: Sample::zeros(scenarios), ..Default::default() };
    for (a, &k) in pick.iter().enumerate() {
        for st in actions[a].steps.iter().take(k) {
            out.sample.add(&st.value);
            out.gold += st.gold;
            out.minutes += st.minutes;
        }
    }
    let cash_left = limits.cash.max(0) - out.gold;
    let minutes_left = limits.minutes.unwrap_or(f64::INFINITY).max(0.0) - out.minutes;
    let mut blocked = Blocked::default();
    let mut scratch = Vec::with_capacity(scenarios);
    let whole = prudent_of(&out.sample.0, rho, &mut scratch);
    // The shadow prices: the value of the least valuable last step per
    // copper, and per minute (what one more copper or minute would earn, as
    // the greedy plan's last step says).
    let (mut per_gold, mut per_minute): (Option<f64>, Option<f64>) = (None, None);
    for (a, act) in actions.iter().enumerate() {
        let k = pick.get(a).copied().unwrap_or(0);
        let gold_on: Copper = act.steps.iter().take(k).map(|s| s.gold).sum();
        let why = match act.steps.get(k) {
            None => Stop::Whole,
            Some(st) if st.gold > cash_left => {
                blocked.cash = true;
                Stop::Cash
            }
            Some(st) if st.minutes > minutes_left + 1e-9 => {
                blocked.time = true;
                Stop::Time
            }
            Some(st) if caps[a].is_some_and(|c| gold_on + st.gold > c) => Stop::ItemCap,
            // Worth nothing more to this plan.
            Some(_) => Stop::Value,
        };
        if k == 0 {
            out.left_out.push((a, why));
            continue;
        }
        let mut sample = Sample::zeros(scenarios);
        for st in act.steps.iter().take(k) {
            sample.add(&st.value);
        }
        let st = &act.steps[k - 1];
        let without: Vec<f64> = out.sample.0.iter().zip(st.value.0.iter().chain(std::iter::repeat(&0.0))).map(|(p, v)| p - v).collect();
        let w = whole - prudent_of(&without, rho, &mut scratch);
        if st.gold > 0 {
            let r = w / st.gold as f64;
            per_gold = Some(per_gold.map_or(r, |p| p.min(r)));
        }
        if st.minutes > 0.0 {
            let r = w / st.minutes;
            per_minute = Some(per_minute.map_or(r, |p| p.min(r)));
        }
        out.lines.push(Line { action: a, steps: k, gold: gold_on, minutes: act.steps.iter().take(k).map(|s| s.minutes).sum(), sample, stop: why });
    }
    out.shadow_gold = per_gold.unwrap_or(0.0).max(0.0);
    out.shadow_minute = per_minute.unwrap_or(0.0).max(0.0);
    blocked.both = blocked.cash && blocked.time;
    (out, blocked)
}
/// The exact plan against the greedy one on generated plans
/// ([`exact_study`]).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct ExactStudy {
    /// Plans generated, and those small enough for the exact search.
    pub cases: usize,
    pub searched: usize,
    /// Searches that ended (the plan proven the best there is).
    pub complete: usize,
    /// Plans the exact search made worth more, and worth less (never).
    pub better: usize,
    pub worse: usize,
    /// The gain where it was worth more, as a share of the greedy plan's
    /// value: the mean and the largest.
    pub mean_gain: f64,
    pub max_gain: f64,
    /// The most partial plans a search visited.
    pub max_nodes: usize,
}

/// A generated plan: 2 to 12 actions of 1 to 15 steps each (a lot's units
/// whose value falls a little with each unit, with a spread from none to
/// wide), gold a step from 1s to 50g, minutes from none to ten, a fifth of
/// the plans with no time limit, the gold and the time from a tenth of
/// what every step would take to all of it, and the player's gold from as
/// much to fifty times as much (the cap per item binds now and then).
pub fn generated_plan(seed: u64) -> (Vec<Action>, Limits, Risk) {
    let mut state = seed.wrapping_mul(0x9e37_79b9_7f4a_7c15).wrapping_add(0x2545_f491_4f6c_dd1d);
    let mut next = move || {
        state = state.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        (state >> 11) as f64 / (1u64 << 53) as f64
    };
    let draws = crate::outcome::Draws::new(crate::outcome::SCENARIOS, seed, 0.3);
    let n = 2 + (next() * 11.0) as usize;
    let mut actions = Vec::with_capacity(n);
    let (mut all_gold, mut all_minutes) = (0 as Copper, 0.0f64);
    for i in 0..n {
        let steps = 1 + (next() * 15.0) as usize;
        let gold = (100.0 * (500.0f64).powf(next())).round() as Copper;
        let minutes = if next() < 0.3 { 0.0 } else { (next() * 10.0 * 10.0).round() / 10.0 };
        let ret = -0.1 + 0.6 * next();
        let spread = next() * next() * 1.5;
        let fall = next() * 0.08;
        let q = crate::outcome::Quantiles3::new(-spread, 0.0, spread);
        let z = draws.of(crate::outcome::key(i as u32 + 1, seed as u32), &q);
        let list: Vec<Step> = (0..steps)
            .map(|k| {
                let mean = gold as f64 * (ret - fall * k as f64);
                Step { gold, minutes, value: Sample(z.iter().map(|x| mean + gold as f64 * 0.5 * x).collect()) }
            })
            .collect();
        all_gold += gold * steps as Copper;
        all_minutes += minutes * steps as f64;
        let kind = [ActionKind::Craft, ActionKind::Flip, ActionKind::Carry, ActionKind::Sell][i % 4];
        actions.push(Action { kind, item_id: i as ItemId + 1, key: format!("g{i}"), name: format!("g{i}"), steps: list, evidence: Evidence::Market, cases: 300 });
    }
    let cash = ((all_gold as f64) * (0.1 + 0.9 * next())).round() as Copper;
    let minutes = (next() >= 0.2).then(|| (all_minutes * (0.1 + 0.9 * next())).max(1.0));
    let wealth = ((cash as f64) * (1.0 + 49.0 * next())).round() as Copper;
    let risk = [Risk::Bold, Risk::Balanced, Risk::Prudent][(next() * 3.0) as usize % 3];
    (actions, Limits { cash, minutes, wealth }, risk)
}

/// The exact plan against the greedy one on `cases` generated plans
/// ([`generated_plan`], seeds from `seed`): how often the exact search
/// ran, ended, and made the plan worth more, and by how much.
pub fn exact_study(cases: usize, seed: u64) -> ExactStudy {
    let mut out = ExactStudy { cases, ..Default::default() };
    let mut gains = Vec::new();
    for c in 0..cases {
        let (actions, limits, risk) = generated_plan(seed.wrapping_add(c as u64));
        let greedy = allocate_with(&actions, &limits, risk, None, false);
        let caps: Vec<Option<Copper>> = actions.iter().map(|a| item_cap(a, limits.wealth, risk)).collect();
        let scenarios = actions.iter().flat_map(|a| a.steps.first()).map(|s| s.value.len()).max().unwrap_or(0);
        if let Some(found) = exact(&actions, &limits, risk, &caps, scenarios, greedy.value(risk)) {
            out.searched += 1;
            out.complete += usize::from(found.complete);
            out.max_nodes = out.max_nodes.max(found.nodes);
        }
        let best = allocate_with(&actions, &limits, risk, None, true);
        let (g, b) = (greedy.value(risk), best.value(risk));
        if b < g - tolerance(g) {
            out.worse += 1;
        } else if b > g + tolerance(g) {
            out.better += 1;
            gains.push((b - g) / g.abs().max(1.0));
        }
    }
    if !gains.is_empty() {
        out.mean_gain = gains.iter().sum::<f64>() / gains.len() as f64;
        out.max_gain = gains.iter().copied().fold(0.0, f64::max);
    }
    out
}

/// The previous lines, re-valued at today's figures (as many steps as
/// still fit).
fn replay(actions: &[Action], limits: &Limits, caps: &[Option<Copper>], prev: &[(String, usize)], scenarios: usize) -> Option<Allocation> {
    let mut out = Allocation { sample: Sample::zeros(scenarios), ..Default::default() };
    let mut cash = limits.cash.max(0);
    let mut minutes = limits.minutes.unwrap_or(f64::INFINITY);
    for (key, steps) in prev {
        let a = actions.iter().position(|x| &x.key == key)?;
        let mut line = Line { action: a, steps: 0, gold: 0, minutes: 0.0, sample: Sample::zeros(scenarios), stop: Stop::Whole };
        for st in actions[a].steps.iter().take(*steps) {
            if st.gold > cash || st.minutes > minutes || caps[a].is_some_and(|c| line.gold + st.gold > c) {
                break;
            }
            cash -= st.gold;
            minutes -= st.minutes;
            line.steps += 1;
            line.gold += st.gold;
            line.minutes += st.minutes;
            line.sample.add(&st.value);
        }
        if line.steps > 0 {
            out.sample.add(&line.sample);
            out.gold += line.gold;
            out.minutes += line.minutes;
            out.lines.push(line);
        }
    }
    Some(out)
}

/// The most gold the plan puts on an action's item: a share of the Kelly
/// stake of its first step's return (`f* = argmax E[ln(1 + f · R)]`, at
/// most all the gold) times the player's gold. `None`: no gold tied up, or
/// no gold known.
pub fn item_cap(a: &Action, wealth: Copper, risk: Risk) -> Option<Copper> {
    let first = a.steps.first()?;
    if first.gold <= 0 || wealth <= 0 {
        return None;
    }
    let r: Vec<f64> = first.value.0.iter().map(|v| v / first.gold as f64).collect();
    // A first estimate (one value, no range) says nothing of how it can go
    // wrong: on its one positive return Kelly would stake all the gold, the
    // loosest cap of all. It gets a fixed stake instead, under any measured
    // line's that loses now and then.
    let flat = r.windows(2).all(|w| (w[0] - w[1]).abs() < 1e-12);
    let f = if flat { FIRST_ESTIMATE_STAKE.min(kelly(&r)) } else { kelly(&r) };
    Some((risk.kelly_share() * f * wealth as f64).floor() as Copper)
}

/// The Kelly stake given to an action whose return is a first estimate (no
/// range): a fifth of the gold, half of which the plan uses (a tenth of the
/// player's gold on one item; a twentieth when prudent). A convention: what
/// is not measured gets no premium over what is.
pub const FIRST_ESTIMATE_STAKE: f64 = 0.2;

/// The Kelly stake of returns `r` (a share of the gold, 0 to 1).
pub fn kelly(r: &[f64]) -> f64 {
    if r.is_empty() || r.iter().sum::<f64>() <= 0.0 {
        return 0.0;
    }
    let worst = r.iter().copied().fold(f64::INFINITY, f64::min);
    let top = if worst < 0.0 { (-0.999 / worst).min(1.0) } else { 1.0 };
    let g = |f: f64| r.iter().map(|x| (1.0 + f * x).max(1e-12).ln()).sum::<f64>();
    // Golden section on a concave function.
    let (mut lo, mut hi) = (0.0f64, top);
    let k = (5f64.sqrt() - 1.0) / 2.0;
    for _ in 0..60 {
        let a = hi - k * (hi - lo);
        let b = lo + k * (hi - lo);
        if g(a) < g(b) {
            lo = a;
        } else {
            hi = b;
        }
    }
    ((lo + hi) / 2.0).clamp(0.0, 1.0)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::outcome::Draws;
    use crate::outcome::Quantiles3;

    /// An action of `n` equal steps of `gold` and `minutes`, each worth
    /// `value` with a spread of `spread` (a log-price band on the value).
    fn action(key: &str, n: usize, gold: Copper, minutes: f64, value: f64, spread: f64) -> Action {
        let d = Draws::new(400, 1, 0.0);
        let q = Quantiles3::new(-spread, 0.0, spread);
        let item = key.bytes().map(u32::from).sum::<u32>();
        let draws = d.of(crate::outcome::key(item, 0), &q);
        let step = Step { gold, minutes, value: Sample(draws.iter().map(|z| value + value.abs().max(1.0) * z).collect()) };
        Action { kind: ActionKind::Craft, item_id: item, key: key.into(), name: key.into(), steps: vec![step; n], evidence: Evidence::Market, cases: 300 }
    }

    #[test]
    fn with_gold_not_binding_the_order_is_gold_per_minute() {
        // A: 10 gold a step, 10 minutes, worth 5 (0.5 a minute, 0.5 a
        // copper). B: 1 000 gold, 2 minutes, worth 4 (2 a minute, 0.004 a
        // copper). 20 minutes, gold in plenty: B first, all of it.
        let acts = vec![action("A", 10, 10, 10.0, 5.0, 0.0), action("B", 10, 1_000, 2.0, 4.0, 0.0)];
        let lim = Limits { cash: 1_000_000_000, minutes: Some(20.0), wealth: 0 };
        let a = allocate(&acts, &lim, Risk::Bold, None);
        assert_eq!(a.binding, Binding::Time);
        let b = a.lines.iter().find(|l| acts[l.action].key == "B").unwrap();
        assert_eq!(b.steps, 10, "{:?}", a.lines);
        assert!(a.lines.iter().all(|l| acts[l.action].key == "B"), "no time left for A");
        assert!((a.shadow_minute - 2.0).abs() < 1e-9 && a.shadow_gold == 0.0, "{} {}", a.shadow_minute, a.shadow_gold);
    }

    #[test]
    fn with_time_not_binding_the_order_is_return_on_gold() {
        // The same two, 1 050 gold and all the time in the world: A's 0.5
        // a copper first.
        let acts = vec![action("A", 10, 10, 10.0, 5.0, 0.0), action("B", 10, 1_000, 2.0, 4.0, 0.0)];
        let lim = Limits { cash: 1_050, minutes: Some(10_000.0), wealth: 0 };
        let a = allocate(&acts, &lim, Risk::Bold, None);
        assert_eq!(a.binding, Binding::Gold);
        let first = &a.lines[0];
        assert_eq!((acts[first.action].key.as_str(), first.steps), ("A", 10));
        // B's 1 000 no longer fit the 950 left.
        assert!(a.left_out.iter().any(|(i, why)| acts[*i].key == "B" && *why == Stop::Cash), "{:?}", a.left_out);
        assert!((a.shadow_gold - 0.5).abs() < 1e-9 && a.shadow_minute == 0.0, "{} {}", a.shadow_gold, a.shadow_minute);
        // No time measured: the same, by gold alone.
        let a = allocate(&acts, &Limits { minutes: None, ..lim }, Risk::Bold, None);
        assert_eq!(acts[a.lines[0].action].key, "A");
    }

    #[test]
    fn the_cap_per_item_leaves_out_the_dear_item() {
        // A sword: 600 g for even odds of +300 g or −200 g; 1 000 g in all.
        // Kelly stakes half the gold on such a bet, the plan half of that:
        // 250 g, and a whole sword is too much on one item.
        let mut sword = action("sword", 1, 6_000_000, 0.0, 0.0, 0.0);
        sword.steps[0].value = Sample((0..400).map(|i| if i % 2 == 0 { 3_000_000.0 } else { -2_000_000.0 }).collect());
        assert_eq!(item_cap(&sword, 10_000_000, Risk::Bold), Some(2_500_000));
        assert_eq!(item_cap(&sword, 10_000_000, Risk::Prudent), Some(1_250_000));
        let potion = action("potion", 40, 1_000, 0.0, 200.0, 0.3);
        let lim = Limits { cash: 10_000_000, minutes: None, wealth: 10_000_000 };
        let a = allocate(&[sword.clone(), potion.clone()], &lim, Risk::Bold, None);
        assert!(a.left_out.iter().any(|(i, why)| *i == 0 && *why == Stop::ItemCap), "{:?}", a.left_out);
        assert_eq!(a.lines.len(), 1);
        // A player rich enough for it: in.
        let a = allocate(&[sword, potion], &Limits { cash: 10_000_000, minutes: None, wealth: 1_000_000_000 }, Risk::Bold, None);
        assert!(a.lines.iter().any(|l| l.action == 0), "{:?}", a.left_out);
        assert!((kelly(&[1.0, -0.5]) - 0.5).abs() < 1e-6);
        // A first estimate (no range): a tenth of the gold, never the
        // whole of it Kelly would stake on one sure-looking return.
        let mut guess = action("guess", 1, 6_000_000, 0.0, 0.0, 0.0);
        guess.steps[0].value = Sample::constant(400, 3_000_000.0);
        assert_eq!(item_cap(&guess, 10_000_000, Risk::Bold), Some(1_000_000));
        assert_eq!(item_cap(&guess, 10_000_000, Risk::Prudent), Some(500_000));
        assert_eq!(kelly(&[-0.1, -0.2]), 0.0);
    }

    #[test]
    fn a_step_that_is_worth_nothing_stops_its_action() {
        // Units worth less and less: 3, 2, 1, then −1 (it would not sell).
        let mut a = action("lot", 4, 10, 0.0, 0.0, 0.0);
        for (i, v) in [3.0, 2.0, 1.0, -1.0].iter().enumerate() {
            a.steps[i].value = Sample(vec![*v; 400]);
        }
        let r = allocate(&[a], &Limits { cash: 1_000, minutes: None, wealth: 0 }, Risk::Bold, None);
        assert_eq!((r.lines[0].steps, r.lines[0].stop), (3, Stop::Value));
    }

    #[test]
    fn the_prudent_profile_weighs_the_worst_cases() {
        // One steady, one wild with a higher mean: bold takes the wild one,
        // prudent the steady one, and leaves the wild one when gold is
        // short.
        let steady = action("steady", 5, 100, 0.0, 50.0, 0.05);
        let wild = action("wild", 5, 100, 0.0, 75.0, 3.0);
        let lim = Limits { cash: 500, minutes: None, wealth: 0 };
        let p = allocate(&[steady.clone(), wild.clone()], &lim, Risk::Prudent, None);
        assert_eq!(acts_of(&p, &[steady.clone(), wild.clone()]), vec![("steady".to_string(), 5)]);
        let b = allocate(&[steady.clone(), wild.clone()], &lim, Risk::Bold, None);
        assert!(acts_of(&b, &[steady, wild]).iter().any(|(k, _)| k == "wild"));
        assert!(p.sample.worst_mean(0.2) > b.sample.worst_mean(0.2), "the prudent plan's worst fifth is better");
    }

    fn acts_of(a: &Allocation, acts: &[Action]) -> Vec<(String, usize)> {
        a.lines.iter().map(|l| (acts[l.action].key.clone(), l.steps)).collect()
    }

    #[test]
    fn the_plan_is_stable_under_small_price_moves() {
        // Ten actions of near-equal value; prices move by 1 %: the plan
        // shown stays the one before.
        let base: Vec<Action> = (0..10).map(|i| action(&format!("a{i}"), 8, 100, 0.0, 30.0 + i as f64 * 0.2, 0.3)).collect();
        let lim = Limits { cash: 3_000, minutes: None, wealth: 0 };
        let first = allocate(&base, &lim, Risk::Bold, None);
        let shown: Vec<(String, usize)> = acts_of(&first, &base);
        // Every price 1 % off, some up, some down: a near tie flips.
        let moved: Vec<Action> = base
            .iter()
            .enumerate()
            .map(|(i, a)| {
                let f = if i % 2 == 0 { 1.012 } else { 0.988 };
                let mut a = a.clone();
                for s in a.steps.iter_mut() {
                    s.value = Sample(s.value.0.iter().map(|v| v * f).collect());
                }
                a
            })
            .collect();
        let fresh = allocate(&moved, &lim, Risk::Bold, None);
        let kept = allocate(&moved, &lim, Risk::Bold, Some(&shown));
        assert!(kept.kept_previous);
        assert_eq!(acts_of(&kept, &moved), shown);
        // Kept, it still says why the rest is out and where its lines stop.
        assert_eq!(kept.lines.len() + kept.left_out.len(), moved.len());
        assert!(kept.left_out.iter().all(|(_, why)| *why == Stop::Cash), "{:?}", kept.left_out);
        // The very same plan is no old plan kept: every reason stays.
        let again = allocate(&base, &lim, Risk::Bold, Some(&shown));
        assert!(!again.kept_previous);
        assert_eq!((&again.lines, &again.left_out), (&first.lines, &first.left_out));
        assert!(fresh.value(Risk::Bold) >= kept.value(Risk::Bold) - 1e-6);
        // A real change (one action doubles) is shown.
        let mut big = moved.clone();
        for s in big[0].steps.iter_mut() {
            s.value = Sample(s.value.0.iter().map(|v| v * 3.0).collect());
        }
        let changed = allocate(&big, &lim, Risk::Bold, Some(&shown));
        assert!(!changed.kept_previous);
        assert_eq!(changed.lines.iter().find(|l| big[l.action].key == "a0").map(|l| l.steps), Some(8));
    }

    #[test]
    fn the_exact_plan_takes_the_dear_step_that_fits_the_gold() {
        // 100 gold. A: one step of 60 worth 30 (0.5 a copper). B: one of
        // 50 worth 24 (0.48), C: one of 50 worth 24. Greedy takes A, then
        // neither B nor C fits: 30. Exact takes B and C: 48.
        let acts = vec![action("A", 1, 60, 0.0, 30.0, 0.0), action("B", 1, 50, 0.0, 24.0, 0.0), action("C", 1, 50, 0.0, 24.0, 0.0)];
        let lim = Limits { cash: 100, minutes: None, wealth: 0 };
        let greedy = allocate_with(&acts, &lim, Risk::Bold, None, false);
        assert!((greedy.value(Risk::Bold) - 30.0).abs() < 1e-6, "{}", greedy.value(Risk::Bold));
        let best = allocate(&acts, &lim, Risk::Bold, None);
        assert!(best.exact);
        assert!((best.value(Risk::Bold) - 48.0).abs() < 1e-6, "{}", best.value(Risk::Bold));
        assert_eq!(acts_of(&best, &acts), vec![("B".to_string(), 1), ("C".to_string(), 1)]);
        assert!(best.left_out.iter().any(|(i, why)| *i == 0 && *why == Stop::Cash), "{:?}", best.left_out);
        assert_eq!(best.binding, Binding::Gold);
        assert_eq!(best.gold, 100);
    }

    #[test]
    fn the_exact_plan_keeps_the_cap_per_item_and_the_time() {
        // The sword of the cap's test is still too much on one item, and
        // the minutes still bind.
        let mut sword = action("sword", 1, 6_000_000, 0.0, 0.0, 0.0);
        sword.steps[0].value = Sample((0..400).map(|i| if i % 2 == 0 { 3_000_000.0 } else { -2_000_000.0 }).collect());
        let potion = action("potion", 40, 1_000, 1.0, 200.0, 0.3);
        let lim = Limits { cash: 10_000_000, minutes: Some(25.0), wealth: 10_000_000 };
        for risk in [Risk::Bold, Risk::Balanced, Risk::Prudent] {
            let a = allocate(&[sword.clone(), potion.clone()], &lim, risk, None);
            assert!(a.lines.iter().all(|l| l.action != 0), "{risk:?}: {:?}", a.lines);
            assert!(a.minutes <= 25.0 + 1e-9);
            assert!(a.exact);
        }
    }

    #[test]
    fn a_plan_too_large_for_the_exact_search_is_the_greedy_one() {
        let acts: Vec<Action> = (0..30).map(|i| action(&format!("a{i}"), 40, 100, 0.0, 30.0 + i as f64, 0.3)).collect();
        let lim = Limits { cash: 1_000_000, minutes: None, wealth: 0 };
        let caps: Vec<Option<Copper>> = acts.iter().map(|_| None).collect();
        assert!(exact(&acts, &lim, Risk::Bold, &caps, 400, 0.0).is_none(), "1,200 choices: too many");
        let a = allocate(&acts, &lim, Risk::Bold, None);
        assert!(!a.exact);
        assert_eq!(a, allocate_with(&acts, &lim, Risk::Bold, None, false));
    }

    /// The search's worst case: as many choices as it takes, every line
    /// worth the same per copper and per minute (all plans of a size tie
    /// and the bound cuts little), the gold and the time binding. It stops
    /// at its budget of partial plans, the plan is never worth less than
    /// the greedy one nor called exact, and the search takes no longer
    /// than the greedy plan itself on the same lines.
    #[test]
    fn the_exact_search_stops_at_its_budget_on_many_level_lines() {
        let lim = Limits { cash: 100 * EXACT_OPTIONS as Copper / 2, minutes: Some(EXACT_OPTIONS as f64 / 3.0), wealth: 0 };
        let mut reached = 0;
        for (spread, steps) in [(0.0, 1), (0.3, 1), (0.3, 10)] {
            let acts: Vec<Action> = (0..EXACT_OPTIONS / steps).map(|i| action(&format!("a{i}"), steps, 100, 1.0, 30.0, spread)).collect();
            let caps: Vec<Option<Copper>> = acts.iter().map(|_| None).collect();
            for risk in [Risk::Bold, Risk::Prudent] {
                let t = std::time::Instant::now();
                let greedy = allocate_with(&acts, &lim, risk, None, false);
                let greedy_time = t.elapsed();
                let t = std::time::Instant::now();
                let found = exact(&acts, &lim, risk, &caps, 400, greedy.value(risk)).expect("within the choices the search takes");
                let search_time = t.elapsed();
                let what = format!("spread {spread}, {steps} steps, {risk:?}");
                assert!(found.nodes <= EXACT_NODES, "{what}: {} partial plans", found.nodes);
                reached += usize::from(found.nodes == EXACT_NODES && !found.complete);
                assert!(search_time <= greedy_time * 2 + std::time::Duration::from_millis(100), "{what}: search {search_time:?}, greedy {greedy_time:?}");
                let best = allocate(&acts, &lim, risk, None);
                assert!(best.value(risk) >= greedy.value(risk) - tolerance(greedy.value(risk)), "{what}");
                assert_eq!(best.exact, found.complete, "{what}");
                assert!(best.gold <= lim.cash && best.minutes <= lim.minutes.unwrap() + 1e-9, "{what}");
            }
        }
        assert!(reached >= 3, "the budget reached on {reached} of the cases: no worst case");
    }

    #[test]
    fn the_exact_plan_is_never_worth_less_than_the_greedy_one() {
        // Generated plans of every size, profile and limit (the measure
        // itself is `exact_study_numbers`, on 2,000): the exact search
        // never loses to the greedy plan, and every plan it gives keeps
        // the gold, the time and the cap per item.
        let study = exact_study(150, 7);
        assert_eq!(study.worse, 0, "{study:?}");
        assert!(study.searched == 150 && study.complete * 10 >= study.searched * 8, "{study:?}");
        assert!(study.better > 20, "{study:?}");
        for c in 0..100u64 {
            let (actions, limits, risk) = generated_plan(7 + c);
            let a = allocate(&actions, &limits, risk, None);
            assert!(a.gold <= limits.cash, "{c}");
            assert!(limits.minutes.map_or(true, |m| a.minutes <= m + 1e-6), "{c}");
            for l in &a.lines {
                let cap = item_cap(&actions[l.action], limits.wealth, risk);
                assert!(cap.map_or(true, |cap| l.gold <= cap), "{c}: {:?}", l);
            }
        }
    }

    #[test]
    #[ignore = "a measure, not a check: cargo test -p capital-core --release exact_study_numbers -- --ignored --nocapture"]
    fn exact_study_numbers() {
        let t = std::time::Instant::now();
        let study = exact_study(2_000, 7);
        println!("{study:?} in {:?}", t.elapsed());
        // The search alone, setting up included, plan by plan.
        let mut times: Vec<std::time::Duration> = Vec::new();
        for c in 0..2_000u64 {
            let (actions, limits, risk) = generated_plan(7 + c);
            let caps: Vec<Option<Copper>> = actions.iter().map(|a| item_cap(a, limits.wealth, risk)).collect();
            let t = std::time::Instant::now();
            let _ = exact(&actions, &limits, risk, &caps, crate::outcome::SCENARIOS, 0.0);
            times.push(t.elapsed());
        }
        times.sort();
        let slowest = times[times.len() - 1];
        println!("search: median {:?}, 95th {:?}", times[times.len() / 2], times[times.len() * 95 / 100]);
        println!("slowest exact search over the greedy plan: {slowest:?}");
    }
}
