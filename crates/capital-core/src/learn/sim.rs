//! The gate of the personal rates in the plan, in simulation: players
//! whose truth is known, each result predicted before it enters either
//! fit, by the account's tuning as the app uses it (the ladder of
//! [`crate::calibration::own`]: `ψ` for the price reached, the shift and
//! the item's record for the chance of selling, each only while its guard
//! lets it, else the prior) and by the personal rate in its place where
//! one exists ([`super::personal`]: its measure used, from the item's own
//! results or its kind's), the ladder elsewhere. The same results, the
//! same days; the loss of each on every result after the player's first
//! [`AFTER`].
//!
//! Scenarios, each on its own simulated players:
//!
//! * **price, one `ψ` for every item**: what a sale fetches over the price
//!   advised is off by the player's own `ψ`, the same on all his items
//!   (the ladder's own case);
//! * **price, the items differ**: the same, each item off by its own on
//!   top (the personal rate's case: the item's own results);
//! * **price, the prior right**: nothing to learn;
//! * **sell, the market's figures off**: the chance the app gives is off
//!   by the player's own shift (every item alike);
//! * **sell, the items differ**: each item's chance off by its own;
//! * **sell, the prior right**.
//!
//! The gate, fixed before looking at results: in every scenario the
//! personal rates in place of the ladder lose no more than the ladder (the
//! upper end of the 95 % interval of the difference, resampling the
//! players, at most 2 % of the ladder's loss). Losses: the squared error
//! of `ln(got / expected)` for the price, the Brier score of the share
//! sold for the chance.

use serde::{Deserialize, Serialize};

use super::{personal, End, Market, OwnCase, Strategy};
use crate::calibration::own::{fit_psi, fit_sell, guard, sell_item_record, PriceCase, Scored, SellCase, PSI_FROM, SELL_FROM};
use crate::liquidity::sim::Rng;
use crate::{Timestamp, DAY};

/// Results of a player before the scoring starts (the tuning gate's).
pub const AFTER: usize = crate::calibration::own::sim::AFTER;
const DAYS: i64 = 42;
const T0: Timestamp = 1_796_688_000;
/// The most the personal rates may lose beyond the ladder, as a share of
/// the ladder's loss (the tuning gate's "no worse").
const SLACK: f64 = 0.02;

/// One scenario of the gate.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Scenario {
    pub name: String,
    /// `price` or `sell`.
    pub param: String,
    /// Results scored (after each player's first [`AFTER`]).
    pub cases: usize,
    /// Mean loss of the prior, of the ladder and of the personal rates in
    /// its place, and the 95 % interval of personal − ladder over
    /// resampled players.
    pub prior: f64,
    pub ladder: f64,
    pub personal: f64,
    pub diff_low: f64,
    pub diff_high: f64,
    /// The share of the results scored the personal rate predicted (the
    /// rest: the ladder), and of those, the item's own.
    pub personal_share: f64,
    pub item_share: f64,
    pub passes: bool,
    pub verdict: String,
}

/// The gate's report.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct PersonalGate {
    pub players: usize,
    pub scenarios: Vec<Scenario>,
}

impl PersonalGate {
    pub fn passes(&self) -> bool {
        !self.scenarios.is_empty() && self.scenarios.iter().all(|s| s.passes)
    }
}

/// A result scored: (index among the player's results, prior loss, ladder
/// loss, personal loss, personal used, from the item's own results).
type Row = (usize, f64, f64, f64, bool, bool);

fn summarise(name: &str, param: &str, runs: &[Vec<Row>]) -> Scenario {
    let after: Vec<&Row> = runs.iter().flatten().filter(|r| r.0 >= AFTER).collect();
    let n = after.len().max(1) as f64;
    let mean = |f: &dyn Fn(&Row) -> f64| after.iter().map(|r| f(r)).sum::<f64>() / n;
    let (prior, ladder, own) = (mean(&|r| r.1), mean(&|r| r.2), mean(&|r| r.3));
    let per: Vec<(f64, f64, f64)> = runs
        .iter()
        .map(|rows| {
            let rows: Vec<&Row> = rows.iter().filter(|r| r.0 >= AFTER).collect();
            (rows.iter().map(|r| r.2).sum::<f64>(), rows.iter().map(|r| r.3).sum::<f64>(), rows.len() as f64)
        })
        .filter(|p| p.2 > 0.0)
        .collect();
    let mut seed: u64 = 0x7E57_0002;
    let mut diffs: Vec<f64> = (0..2_000)
        .map(|_| {
            let (mut a, mut b, mut m) = (0.0, 0.0, 0.0);
            for _ in 0..per.len() {
                seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
                let p = per[((seed >> 33) as usize) % per.len().max(1)];
                a += p.0;
                b += p.1;
                m += p.2;
            }
            if m > 0.0 { (b - a) / m } else { 0.0 }
        })
        .collect();
    let lo = crate::calibration::quantile(&mut diffs, 0.025);
    let hi = crate::calibration::quantile(&mut diffs, 0.975);
    let used = after.iter().filter(|r| r.4).count();
    let passes = hi <= SLACK * ladder;
    Scenario {
        name: name.into(),
        param: param.into(),
        cases: after.len(),
        prior,
        ladder,
        personal: own,
        diff_low: lo,
        diff_high: hi,
        personal_share: used as f64 / n,
        item_share: if used > 0 { after.iter().filter(|r| r.4 && r.5).count() as f64 / used as f64 } else { 0.0 },
        passes,
        verdict: format!(
            "{}: the personal rates in place of the ladder lose no more than it (the interval's upper end at most {:.0} % of its loss).",
            if passes { "passes" } else { "does not pass" },
            SLACK * 100.0
        ),
    }
}

/// Whether the personal rate takes the ladder's place for one result:
/// its measure (`None`: not used), the market's figure it is set against,
/// whether the ladder is in use, and the personal rate's own guard against
/// the ladder on the player's earlier results.
fn takes(rule: Rule, value: Option<f64>, market: f64, ladder_in_use: bool, own_guard: bool) -> bool {
    let Some(v) = value else { return false };
    match rule {
        Rule::Used => true,
        Rule::Moved => market > 0.0 && (v / market - 1.0).abs() >= super::MOVED,
        Rule::Idle => !ladder_in_use,
        Rule::Guarded => own_guard,
        Rule::GuardedMoved => own_guard && market > 0.0 && (v / market - 1.0).abs() >= super::MOVED,
    }
}

/// One player's sales: (day, item, expected gold, gold got).
fn run_price(sales: &[(i64, u32, f64, f64)], rule: Rule) -> Vec<Row> {
    let mut known: Vec<PriceCase> = Vec::new();
    let mut cases: Vec<OwnCase> = Vec::new();
    let mut scored: Vec<Scored> = Vec::new();
    let mut own_scored: Vec<Scored> = Vec::new();
    let mut rows = Vec::new();
    for day in 0..DAYS {
        let start = T0 + day * DAY;
        let (psi, n) = fit_psi(&known, start);
        let g = guard(&scored, start);
        let in_use = n >= PSI_FROM && g.beats && !g.reverted;
        let used_psi = if in_use { psi } else { 0.0 };
        let og = guard(&own_scored, start);
        let today: Vec<&(i64, u32, f64, f64)> = sales.iter().filter(|s| s.0 == day).collect();
        for &&(_, item, expected, got) in &today {
            let x = (got / expected).ln();
            let key = item.to_string();
            let p = personal(&cases, Strategy::Craft, Some(&key), &Market { gold: Some(expected as i64), revenue: Some(expected as i64), ..Default::default() }, start);
            let m = p.price.filter(|m| m.used && m.value.is_some_and(|v| v > 0.0));
            let value = m.and_then(|m| m.value);
            let take = takes(rule, value, 1.0, in_use, og.beats && !og.reverted);
            let pred = if take { value.map_or(used_psi, f64::ln) } else { used_psi };
            rows.push((rows.len(), x * x, (x - used_psi).powi(2), (x - pred).powi(2), take, take && m.is_some_and(|m| m.item)));
            if n >= PSI_FROM {
                scored.push(Scored { at: start + 3_600, prior: x * x, tuned: (x - psi).powi(2) });
            }
            if let Some(v) = value {
                own_scored.push(Scored { at: start + 3_600, prior: (x - used_psi).powi(2), tuned: (x - v.ln()).powi(2) });
            }
        }
        for &&(_, item, expected, got) in &today {
            let at = start + 20 * 3_600;
            known.push(PriceCase { at, log_ratio: (got / expected).ln() });
            cases.push(OwnCase { character_id: String::new(), strategy: Strategy::Craft, key: item.to_string(), at, end: End::Sold, expected: Some(expected.round() as i64), realised: Some(got.round() as i64), minutes: None, expected_minutes: None, advice: None });
        }
    }
    rows
}

/// One player's posts: (day, item, the app's chance, units sold of those
/// posted, each a single-unit auction).
fn run_sell(posts: &[(i64, u32, f64, u64, u64)], rule: Rule) -> Vec<Row> {
    let mut known: Vec<SellCase> = Vec::new();
    let mut cases: Vec<OwnCase> = Vec::new();
    let mut scored: Vec<Scored> = Vec::new();
    let mut own_scored: Vec<Scored> = Vec::new();
    let mut rows = Vec::new();
    for day in 0..DAYS {
        let start = T0 + day * DAY;
        let cal = fit_sell(&known, start);
        let g = guard(&scored, start);
        let in_use = cal.cases as u32 >= SELL_FROM && g.beats && !g.reverted;
        let og = guard(&own_scored, start);
        let today: Vec<&(i64, u32, f64, u64, u64)> = posts.iter().filter(|p| p.0 == day).collect();
        for &&(_, item, prior, sold, posted) in &today {
            let y = sold.min(posted) as f64 / posted.max(1) as f64;
            let rec = sell_item_record(&known, item, start - 1);
            let tuned = cal.apply(prior, rec.0, rec.1);
            let ladder = if in_use { tuned } else { prior };
            let key = item.to_string();
            let p = personal(&cases, Strategy::Sell, Some(&key), &Market { sale: Some(prior), gold: Some(1_000), ..Default::default() }, start);
            let m = p.sale.filter(|m| m.used);
            let value = m.and_then(|m| m.value);
            let take = takes(rule, value, prior, in_use, og.beats && !og.reverted);
            let pred = if take { value.unwrap_or(ladder) } else { ladder };
            rows.push((rows.len(), (prior - y).powi(2), (ladder - y).powi(2), (pred - y).powi(2), take, take && m.is_some_and(|m| m.item)));
            if cal.cases as u32 >= SELL_FROM {
                scored.push(Scored { at: start + 3_600, prior: (prior - y).powi(2), tuned: (tuned - y).powi(2) });
            }
            if let Some(v) = value {
                own_scored.push(Scored { at: start + 3_600, prior: (ladder - y).powi(2), tuned: (v - y).powi(2) });
            }
        }
        for &&(_, item, prior, sold, posted) in &today {
            let at = start + 20 * 3_600;
            known.push(SellCase { at, item_id: item, prior, sold, posted });
            for u in 0..posted {
                let end = if u < sold { End::Sold } else { End::Expired };
                cases.push(OwnCase { character_id: String::new(), strategy: Strategy::Sell, key: item.to_string(), at: at + u as i64, end, expected: Some(1_000), realised: (end == End::Sold).then_some(1_000), minutes: Some(600), expected_minutes: Some(720), advice: None });
            }
        }
    }
    rows
}

fn logit(p: f64) -> f64 {
    let p = p.clamp(1e-4, 1.0 - 1e-4);
    (p / (1.0 - p)).ln()
}

fn expit(x: f64) -> f64 {
    1.0 / (1.0 + (-x).exp())
}

/// Where the personal rate takes the ladder's place.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Rule {
    /// Wherever its measure is used (three results or more).
    Used,
    /// Where it moved the market's figure by [`super::MOVED`] or more.
    Moved,
    /// Where the ladder is not in use (too few results, or its guard).
    Idle,
    /// While it predicted the player's results better than the ladder in
    /// use, each scored before it entered either fit (the ladder's own
    /// guard, [`crate::calibration::own::guard`]).
    Guarded,
    /// [`Rule::Guarded`] where it moved the market's figure.
    GuardedMoved,
}

/// Runs every scenario on `players` simulated players each, with the rule
/// the app uses ([`Rule::GuardedMoved`]).
pub fn gate(players: usize, seed: u64) -> PersonalGate {
    gate_with(players, seed, Rule::GuardedMoved)
}

/// [`gate`] with another rule.
pub fn gate_with(players: usize, seed: u64, rule: Rule) -> PersonalGate {
    let mut rng = Rng(seed);
    let mut scenarios = Vec::new();
    for (name, off, spread) in [("price, one ψ for every item", true, 0.0), ("price, the items differ", true, 0.15), ("price, the prior right", false, 0.0)] {
        let runs: Vec<Vec<Row>> = (0..players)
            .map(|_| {
                let psi = if off { -0.08 + 0.08 * rng.normal() } else { 0.0 };
                let items: Vec<f64> = (0..30).map(|_| spread * rng.normal()).collect();
                let mut sales = Vec::new();
                for day in 0..DAYS {
                    for _ in 0..3 {
                        let k = (rng.unit() * items.len() as f64) as usize % items.len();
                        let expected = 1_000.0 + 4_000.0 * rng.unit();
                        let x = psi + items[k] + 0.15 * rng.normal();
                        sales.push((day, k as u32, expected, expected * x.exp()));
                    }
                }
                run_price(&sales, rule)
            })
            .collect();
        scenarios.push(summarise(name, "price", &runs));
    }
    for (name, shift_sd, item_sd) in [("sell, the market's figures off", 0.8, 0.0), ("sell, the items differ", 0.0, 0.8), ("sell, the prior right", 0.0, 0.0)] {
        let runs: Vec<Vec<Row>> = (0..players)
            .map(|_| {
                let shift = shift_sd * rng.normal();
                let items: Vec<(f64, f64)> = (0..30).map(|_| (0.2 + 0.75 * rng.unit(), item_sd * rng.normal())).collect();
                let mut posts = Vec::new();
                for day in 0..DAYS {
                    for _ in 0..6 {
                        let k = (rng.unit() * items.len() as f64) as usize % items.len();
                        let (prior, bias) = items[k];
                        let truth = expit(logit(prior) + shift + bias);
                        let posted = 1 + (rng.unit() * 4.0) as u64;
                        let sold = (0..posted).filter(|_| rng.unit() < truth).count() as u64;
                        posts.push((day, k as u32, prior, sold, posted));
                    }
                }
                run_sell(&posts, rule)
            })
            .collect();
        scenarios.push(summarise(name, "sell", &runs));
    }
    PersonalGate { players, scenarios }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_personal_rates_in_place_of_the_ladder_lose_no_more() {
        // A smaller run than the gate's (`capital backtest --personal`).
        let g = gate(60, 11);
        for s in &g.scenarios {
            eprintln!(
                "{}: prior {:.5}, ladder {:.5}, personal {:.5} ({:+.5} to {:+.5}); personal used {:.2} (item {:.2}); {}",
                s.name, s.prior, s.ladder, s.personal, s.diff_low, s.diff_high, s.personal_share, s.item_share, s.verdict
            );
        }
        assert_eq!(g.scenarios.len(), 6);
        assert!(g.scenarios.iter().all(|s| s.cases > 0));
        assert!(g.passes(), "{:?}", g.scenarios.iter().filter(|s| !s.passes).map(|s| &s.name).collect::<Vec<_>>());
        // Where the items differ, the item's own results win.
        let differ = g.scenarios.iter().find(|s| s.name == "price, the items differ").unwrap();
        assert!(differ.personal < differ.ladder && differ.personal_share > 0.1);
        // Wherever its measure exists, it would not pass.
        let used = gate_with(24, 11, Rule::Used);
        assert!(!used.passes());
    }
}
