//! The gate of the tuning on the player's own results, in simulation:
//! players whose truth is known, each result predicted before it enters
//! the fit, by the starting estimate (the prior) and by the ladder (the
//! tuning while its guard lets it, else the prior), the day's state of the
//! ladder worked out from the results of the days before, exactly as the
//! app does.
//!
//! Scenarios, each on its own simulated players:
//!
//! * **sell, the market's figures off**: the order-book market of
//!   [`crate::liquidity::sim`] (sellers who undercut, bots, buyers by the
//!   hour), the app's sales a day off by a factor per item; the player
//!   posts a tenth of a day's sales of six of his forty items a day;
//! * **sell, the prior right**: the chance the prior gives is the truth,
//!   so a tuning can only add noise;
//! * **sell, the market turns**: the prior too low by one step of logit
//!   for three weeks, then too high by as much;
//! * **price realised (ψ)**: what a sale fetches over the price advised,
//!   off by the player's own `ψ` (and a case where it is 0);
//! * **width (s)**: closed batches whose spread is 1.2 to 2.2 times the
//!   paper band's (and a case where the paper band is right).
//!
//! The gate: after the player's first 80 results the ladder loses less
//! than the prior where the prior is off (the 95 % interval of the
//! difference below zero); where the prior is right it loses no more
//! (the interval holds zero or is below it); where the market turns, the
//! guard sends the tuning back to the prior.

use serde::{Deserialize, Serialize};

use super::*;
use crate::liquidity::sim::{item, Rng};
use crate::liquidity::{sell_odds, FrontCurve};

/// Results of a player before the scoring of the gate starts.
pub const AFTER: usize = 80;
const DAYS: i64 = 42;
const T0: Timestamp = 1_796_688_000;

/// One scenario of the gate.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Scenario {
    pub name: String,
    /// `sell`, `psi`, `width`.
    pub param: String,
    pub after: usize,
    /// Results scored after the first [`AFTER`] of each player.
    pub cases: usize,
    /// Mean loss of the prior and of the ladder, and the 95 % interval of
    /// their difference over resampled players.
    pub prior: f64,
    pub ladder: f64,
    pub diff_low: f64,
    pub diff_high: f64,
    /// Players whose tuning was in use on the last day, and those the guard
    /// sent back to the prior on some day after using it.
    pub in_use_share: f64,
    pub reverted_share: f64,
    /// For the bands: the share inside the band used, and inside the
    /// paper band.
    pub coverage: Option<f64>,
    pub prior_coverage: Option<f64>,
    /// What the gate asks of this scenario, and whether it holds.
    pub expect: String,
    pub passes: bool,
    pub verdict: String,
}

/// The gate's report.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct TuningGate {
    pub players: usize,
    pub scenarios: Vec<Scenario>,
}

impl TuningGate {
    pub fn passes(&self) -> bool {
        !self.scenarios.is_empty() && self.scenarios.iter().all(|s| s.passes)
    }
}

/// One player's results of a scenario, scored: (index among his results,
/// prior loss, ladder loss, inside the band used, inside the paper band).
struct PlayerRun {
    rows: Vec<(usize, f64, f64, Option<bool>, Option<bool>)>,
    in_use_end: bool,
    reverted: bool,
}

/// What a scenario expects.
#[derive(Clone, Copy, PartialEq)]
enum Expect {
    /// The prior is off: the ladder must lose less.
    Better,
    /// The prior is right: the ladder must lose no more.
    NoWorse,
    /// The market turns: the guard must send the tuning back.
    Reverts,
}

fn summarise(name: &str, param: &str, runs: &[PlayerRun], expect: Expect) -> Scenario {
    let after: Vec<&(usize, f64, f64, Option<bool>, Option<bool>)> = runs.iter().flat_map(|r| r.rows.iter()).filter(|r| r.0 >= AFTER).collect();
    let n = after.len().max(1) as f64;
    let prior = after.iter().map(|r| r.1).sum::<f64>() / n;
    let ladder = after.iter().map(|r| r.2).sum::<f64>() / n;
    // Players resampled (their results are not independent of each other).
    let per: Vec<(f64, f64, f64)> = runs
        .iter()
        .map(|r| {
            let rows: Vec<_> = r.rows.iter().filter(|x| x.0 >= AFTER).collect();
            (rows.iter().map(|x| x.1).sum::<f64>(), rows.iter().map(|x| x.2).sum::<f64>(), rows.len() as f64)
        })
        .filter(|p| p.2 > 0.0)
        .collect();
    let mut seed: u64 = 0x7E57_0001;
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
    let cov = |k: usize| {
        let v: Vec<bool> = after.iter().filter_map(|r| if k == 0 { r.3 } else { r.4 }).collect();
        (!v.is_empty()).then(|| v.iter().filter(|b| **b).count() as f64 / v.len() as f64)
    };
    let players = runs.len().max(1) as f64;
    let in_use_share = runs.iter().filter(|r| r.in_use_end).count() as f64 / players;
    let reverted_share = runs.iter().filter(|r| r.reverted).count() as f64 / players;
    let (expect_text, passes) = match expect {
        Expect::Better => ("the ladder loses less than the prior (95 % interval below zero)", hi < 0.0),
        Expect::NoWorse => ("the ladder loses no more than the prior (the interval's upper end at most 2 % of the prior's loss)", hi <= 0.02 * prior),
        Expect::Reverts => ("the guard sends the tuning back to the prior for most players", reverted_share >= 0.5),
    };
    Scenario {
        name: name.into(),
        param: param.into(),
        after: AFTER,
        cases: after.len(),
        prior,
        ladder,
        diff_low: lo,
        diff_high: hi,
        in_use_share,
        reverted_share,
        coverage: cov(0),
        prior_coverage: cov(1),
        expect: expect_text.into(),
        passes,
        verdict: format!("{}: {expect_text}.", if passes { "passes" } else { "does not pass" }),
    }
}

/// The sell ladder of one player, day by day, on his auctions
/// `(day, item, prior, sold, posted)`.
fn run_sell(results: &[(i64, ItemId, f64, u64, u64)]) -> PlayerRun {
    let mut known: Vec<SellCase> = Vec::new();
    let mut scored: Vec<Scored> = Vec::new();
    let mut rows = Vec::new();
    let (mut was_in_use, mut reverted, mut in_use) = (false, false, false);
    for day in 0..DAYS {
        let start = T0 + day * DAY;
        let cal = fit_sell(&known, start);
        let g = guard(&scored, start);
        in_use = cal.cases as u32 >= SELL_FROM && g.beats && !g.reverted;
        if was_in_use && g.reverted {
            reverted = true;
        }
        was_in_use |= in_use;
        for &(_, item_id, prior, sold, posted) in results.iter().filter(|r| r.0 == day) {
            let y = sold.min(posted) as f64 / posted.max(1) as f64;
            let rec = item_record(&known, item_id, start);
            let tuned = cal.apply(prior, rec.0, rec.1);
            let used = if in_use { tuned } else { prior };
            rows.push((rows.len(), (prior - y).powi(2), (used - y).powi(2), None, None));
            if cal.cases as u32 >= SELL_FROM {
                scored.push(Scored { at: start + 3_600, prior: (prior - y).powi(2), tuned: (tuned - y).powi(2) });
            }
        }
        for &(_, item_id, prior, sold, posted) in results.iter().filter(|r| r.0 == day) {
            known.push(SellCase { at: start + 20 * 3_600, item_id, prior, sold, posted });
        }
    }
    PlayerRun { rows, in_use_end: in_use, reverted }
}

fn run_psi(results: &[(i64, f64)]) -> PlayerRun {
    let mut known: Vec<PriceCase> = Vec::new();
    let mut scored: Vec<Scored> = Vec::new();
    let mut rows = Vec::new();
    let (mut was_in_use, mut reverted, mut in_use) = (false, false, false);
    for day in 0..DAYS {
        let start = T0 + day * DAY;
        let (psi, n) = fit_psi(&known, start);
        let g = guard(&scored, start);
        in_use = n >= PSI_FROM && g.beats && !g.reverted;
        if was_in_use && g.reverted {
            reverted = true;
        }
        was_in_use |= in_use;
        for &(_, x) in results.iter().filter(|r| r.0 == day) {
            let used = if in_use { psi } else { 0.0 };
            rows.push((rows.len(), x * x, (x - used).powi(2), None, None));
            if n >= PSI_FROM {
                scored.push(Scored { at: start + 3_600, prior: x * x, tuned: (x - psi).powi(2) });
            }
        }
        for &(_, x) in results.iter().filter(|r| r.0 == day) {
            known.push(PriceCase { at: start + 20 * 3_600, log_ratio: x });
        }
    }
    PlayerRun { rows, in_use_end: in_use, reverted }
}

fn run_width(results: &[(i64, BandCase)]) -> PlayerRun {
    let mut known: Vec<BandCase> = Vec::new();
    let mut scored: Vec<Scored> = Vec::new();
    let mut rows = Vec::new();
    let (mut was_in_use, mut reverted, mut in_use) = (false, false, false);
    for day in 0..DAYS {
        let start = T0 + day * DAY;
        let fit = fit_width(&known, start);
        let g = guard(&scored, start);
        in_use = fit.is_some() && g.beats && !g.reverted;
        if was_in_use && g.reverted {
            reverted = true;
        }
        was_in_use |= in_use;
        for (_, c) in results.iter().filter(|r| r.0 == day) {
            let s = fit.map_or(1.0, |f| f.0);
            let used = if in_use { s } else { 1.0 };
            rows.push((rows.len(), c.score(1.0), c.score(used), Some(c.stretch() <= used), Some(c.stretch() <= 1.0)));
            if fit.is_some() {
                scored.push(Scored { at: start + 3_600, prior: c.score(1.0), tuned: c.score(s) });
            }
        }
        for (_, c) in results.iter().filter(|r| r.0 == day) {
            known.push(BandCase { at: start + 20 * 3_600, ..*c });
        }
    }
    PlayerRun { rows, in_use_end: in_use, reverted }
}

fn logit(p: f64) -> f64 {
    let p = p.clamp(1e-4, 1.0 - 1e-4);
    (p / (1.0 - p)).ln()
}

fn expit(x: f64) -> f64 {
    1.0 / (1.0 + (-x).exp())
}

fn binomial(rng: &mut Rng, n: u64, p: f64) -> u64 {
    (0..n).filter(|_| rng.unit() < p).count() as u64
}

/// Runs every scenario on `players` simulated players each.
pub fn gate(players: usize, seed: u64) -> TuningGate {
    let mut rng = Rng(seed);
    let mut scenarios = Vec::new();
    let z90 = crate::outcome::Z90;

    // The order-book market: a pool of items, each player drawing forty
    // with his own error on their sales a day.
    let pool: Vec<(Vec<crate::liquidity::sim::Outcome>, f64)> = (0..120).map(|_| item(&mut rng, DAYS as u32)).collect();
    let runs: Vec<PlayerRun> = (0..players)
        .map(|_| {
            let items: Vec<(usize, f64)> = (0..40).map(|_| ((rng.unit() * pool.len() as f64) as usize % pool.len(), (0.5 * rng.normal()).exp())).collect();
            let mut results = Vec::new();
            for day in 5..DAYS {
                for _ in 0..6 {
                    let k = (rng.unit() * items.len() as f64) as usize % items.len();
                    let (idx, bias) = items[k];
                    let (out, truth) = &pool[idx];
                    if let Some(&(_, posted, sold)) = out.iter().find(|o| i64::from(o.0) == day) {
                        let app = truth * bias;
                        let prior = sell_odds(posted, 0.0, app / 24.0, &FrontCurve::CLASS, 24.0, 1.0).frac_sold;
                        results.push((day, idx as ItemId, prior, sold, posted));
                    }
                }
            }
            run_sell(&results)
        })
        .collect();
    scenarios.push(summarise("sell, the market's figures off (order book)", "sell", &runs, Expect::Better));

    // The prior right, and the market turning.
    for (name, turn) in [("sell, the prior right", false), ("sell, the market turns after three weeks", true)] {
        let runs: Vec<PlayerRun> = (0..players)
            .map(|_| {
                let items: Vec<f64> = (0..30).map(|_| 0.2 + 0.75 * rng.unit()).collect();
                let mut results = Vec::new();
                for day in 0..DAYS {
                    let shift = if !turn { 0.0 } else if day < 21 { 1.0 } else { -1.0 };
                    for _ in 0..6 {
                        let k = (rng.unit() * items.len() as f64) as usize % items.len();
                        let prior = items[k];
                        let truth = expit(logit(prior) + shift);
                        let posted = 1 + (rng.unit() * 10.0) as u64;
                        results.push((day, k as ItemId, prior, binomial(&mut rng, posted, truth), posted));
                    }
                }
                run_sell(&results)
            })
            .collect();
        scenarios.push(summarise(name, "sell", &runs, if turn { Expect::Reverts } else { Expect::NoWorse }));
    }

    // The price realised.
    for (name, off) in [("price realised, the player paid less than advised", true), ("price realised, the prior right", false)] {
        let runs: Vec<PlayerRun> = (0..players)
            .map(|_| {
                let psi = if off { -0.08 + 0.08 * rng.normal() } else { 0.0 };
                let results: Vec<(i64, f64)> = (0..DAYS).flat_map(|d| (0..3).map(move |_| d)).map(|d| (d, psi + 0.15 * rng.normal())).collect();
                run_psi(&results)
            })
            .collect();
        scenarios.push(summarise(name, "psi", &runs, if off { Expect::Better } else { Expect::NoWorse }));
    }

    // The width of the profit bands.
    for (name, narrow) in [("width, the paper bands too narrow", true), ("width, the paper bands right", false)] {
        let runs: Vec<PlayerRun> = (0..players)
            .map(|_| {
                let k = if narrow { 1.2 + rng.unit() } else { 1.0 };
                let results: Vec<(i64, BandCase)> = (0..DAYS)
                    .flat_map(|d| (0..3).map(move |_| d))
                    .map(|d| {
                        let expected = 2_000.0 + 3_000.0 * rng.unit();
                        let w = 0.4 * expected;
                        let real = expected + k * w / z90 * rng.normal();
                        (d, BandCase { at: 0, p10: expected - w, p50: expected, p90: expected + w, realised: real })
                    })
                    .collect();
                run_width(&results)
            })
            .collect();
        scenarios.push(summarise(name, "width", &runs, if narrow { Expect::Better } else { Expect::NoWorse }));
    }
    TuningGate { players, scenarios }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_tuning_beats_the_prior_where_it_is_off_and_goes_back_when_it_does_not() {
        // A smaller run than the gate's (`capital backtest --tuning`).
        let g = gate(24, 7);
        for s in &g.scenarios {
            eprintln!("{}: prior {:.4}, ladder {:.4} ({:+.4} to {:+.4}); in use {:.2}, reverted {:.2}; {}", s.name, s.prior, s.ladder, s.diff_low, s.diff_high, s.in_use_share, s.reverted_share, s.verdict);
        }
        let get = |name: &str| g.scenarios.iter().find(|s| s.name.starts_with(name)).unwrap();
        assert!(get("sell, the market's").ladder < get("sell, the market's").prior);
        assert!(get("price realised, the player").ladder < get("price realised, the player").prior);
        assert!(get("width, the paper bands too narrow").ladder < get("width, the paper bands too narrow").prior);
        assert!(get("sell, the market turns").reverted_share > 0.3, "{:?}", get("sell, the market turns"));
    }
}
