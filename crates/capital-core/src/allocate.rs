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
    let caps: Vec<Option<Copper>> = actions.iter().map(|a| item_cap(a, limits.wealth, risk)).collect();
    let scenarios = actions.iter().flat_map(|a| a.steps.first()).map(|s| s.value.len()).max().unwrap_or(0);
    let run = |mode: Mode| greedy(actions, limits, risk, &caps, mode, scenarios);
    let gold = run(Mode::Gold);
    let mut best = match limits.minutes {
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
    };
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
        if let Some(old) = replay(actions, limits, &caps, prev, scenarios) {
            let d: Vec<f64> = out.sample.0.iter().zip(&old.sample.0).map(|(a, b)| a - b).collect();
            let n = d.len().max(1) as f64;
            let mean = d.iter().sum::<f64>() / n;
            let sd = (d.iter().map(|x| (x - mean).powi(2)).sum::<f64>() / (n - 1.0).max(1.0)).sqrt();
            let gain = out.value(risk) - old.value(risk);
            let losing = old.lines.iter().any(|l| l.sample.quantile(0.5) < 0.0);
            if !losing && gain <= 2.0 * sd / n.sqrt() {
                out = Allocation { shadow_gold: out.shadow_gold, shadow_minute: out.shadow_minute, binding: out.binding, kept_previous: true, ..old };
            }
        }
    }
    out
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
}
