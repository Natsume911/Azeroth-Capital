//! Players whose truth is known, to test the odds of the gold goal
//! against: each has two weeks of history (trade on the days played, days
//! off, small other flows, sometimes one big purchase) and a goal 7 to 21
//! days ahead. The truth: a level of gold
//! a played day of the player's own, a market regime that drifts (AR(1)
//! in logs, and optionally a steady fall), heavy-tailed days, days off at
//! the player's own rate. One future path per player says whether the goal
//! was reached.
//!
//! The methods see what the app sees: each day's trade (the ledger) and
//! the change of the gold, whether the day was played, today's plan (the
//! truth's day at today's regime, off by a random factor, as a forecast
//! is), and the plan's value of each past day.
//!
//! The gate: every class of odds with 300 cases or
//! more within 10 points of what came true, Brier score 0.18 or less, on
//! the players with no big purchase ahead (what the sentence can be about:
//! "if you make no extraordinary purchase"); and a big purchase in the
//! past does not move the score by more than [`ROBUST`].

use serde::{Deserialize, Serialize};

use super::*;

/// Brier score the odds must keep.
pub const BRIER_MAX: f64 = 0.18;
/// Points a class of odds may be off what came true.
pub const CLASS_GAP: f64 = 0.10;
/// Cases a class needs to be judged.
pub const CLASS_MIN: usize = 300;
/// How far a big purchase in the past may move the Brier score.
pub const ROBUST: f64 = 0.02;

/// One simulated player, as the app would see him, and the truth.
#[derive(Clone, Debug)]
pub struct SimPlayer {
    pub days: Vec<GoalDay>,
    /// Gold at the end of each day of the history (the first: before it).
    pub gold: Vec<f64>,
    pub goal: f64,
    pub days_left: usize,
    pub anchor: PlanAnchor,
    pub plan_series: Vec<(i64, f64)>,
    pub reached: bool,
    pub big_past: bool,
    pub big_ahead: bool,
}

/// What is simulated.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct SimSpec {
    pub players: usize,
    pub paths: usize,
    pub history: usize,
    pub seed: u64,
    /// A steady fall of the market a day (in logs), on top of the regime;
    /// 0 for the regime alone.
    pub decay: f64,
}

impl Default for SimSpec {
    fn default() -> Self {
        SimSpec { players: 6_000, paths: PATHS, history: 14, seed: 77, decay: 0.0 }
    }
}

/// Simulates the players.
pub fn simulate(spec: &SimSpec) -> Vec<SimPlayer> {
    let mut rng = Rng::new(spec.seed);
    let h = spec.history;
    (0..spec.players)
        .map(|_| {
            let mu = rng.uniform(8f64.ln(), 80f64.ln()).exp();
            let act = rng.uniform(0.4, 0.95);
            let sig = rng.uniform(0.4, 0.9);
            let n = 7 + rng.below(15);
            let t = h + n;
            let mut x = 0.35 * rng.normal();
            let m: Vec<f64> = (0..t)
                .map(|d| {
                    x = 0.85 * x + 0.35 * (1.0 - 0.85f64.powi(2)).sqrt() * rng.normal();
                    (x + spec.decay * d as f64).exp()
                })
                .collect();
            let played: Vec<bool> = (0..t).map(|_| rng.unit() < act).collect();
            let trade: Vec<f64> = (0..t).map(|d| if played[d] { mu * m[d] * ((-sig * sig / 2.0 + sig * rng.normal()).exp() - 0.15) } else { 0.0 }).collect();
            let other: Vec<f64> = (0..t).map(|d| if played[d] { 0.5 + 2.0 * rng.normal() } else { 0.0 }).collect();
            let w0 = rng.uniform(50f64.ln(), 3_000f64.ln()).exp();
            let big_day = if rng.unit() < 0.35 { Some(rng.below(t)) } else { None };
            let mut gold = vec![w0];
            let mut big = vec![0.0; t];
            for d in 0..t {
                let mut g = gold[d] + trade[d] + other[d];
                if big_day == Some(d) {
                    big[d] = 0.4 * g.max(0.0);
                    g -= big[d];
                }
                gold.push(g);
            }
            let now = gold[h];
            // The goal: between easy and hard for the player as he looks
            // now (at today's level of a steady fall, when there is one).
            let goal = now + mu * (spec.decay * h as f64).exp() * act * n as f64 * (0.6 * rng.normal()).exp();
            let reached = gold[t] >= goal;
            // Today's plan: the truth's played day at today's regime, off by
            // a factor (a forecast).
            let off = (0.3 * rng.normal()).exp();
            let level = mu * m[h.saturating_sub(1)] * off;
            let q = |z: f64| level * ((-sig * sig / 2.0 + sig * z).exp() - 0.15);
            let anchor = PlanAnchor { band: Quantiles3::new(q(-crate::outcome::Z90), q(0.0), q(crate::outcome::Z90)), realised: 1.0 };
            let plan_series = (0..h).map(|d| (d as i64, mu * m[d] * (0.2 * rng.normal()).exp())).collect();
            SimPlayer {
                days: (0..h).map(|d| GoalDay { trade: trade[d], rest: other[d] - big[d], played: played[d] }).collect(),
                gold: gold[..=h].to_vec(),
                goal,
                days_left: n,
                anchor,
                plan_series,
                reached,
                big_past: big[..h].iter().any(|b| *b > 0.0),
                big_ahead: big[h..].iter().any(|b| *b > 0.0),
            }
        })
        .collect()
}

/// The methods compared.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Method {
    /// The rule before: the median daily change of the gold over the last
    /// week, "in time" or not (1 or 0).
    Pace,
    /// The odds without the plan's trend (fewer than ten days of it).
    Odds,
    /// The odds with the plan's trend and its uncertainty.
    OddsTrend,
    /// The trend only when it stands out of its own error (twice its
    /// standard error).
    OddsClearTrend,
}

impl Method {
    pub const ALL: [Method; 4] = [Method::Pace, Method::Odds, Method::OddsTrend, Method::OddsClearTrend];

    pub fn label(self) -> &'static str {
        match self {
            Method::Pace => "pace (the rule before)",
            Method::Odds => "odds, spread only",
            Method::OddsTrend => "odds, with the plan's trend",
            Method::OddsClearTrend => "odds, the trend when clear",
        }
    }
}

/// The chance a method gives a player.
pub fn predict(p: &SimPlayer, method: Method, paths: usize, seed: u64) -> f64 {
    let h = p.days.len();
    let now = p.gold[h];
    let need = p.goal - now;
    match method {
        Method::Pace => {
            let mut changes: Vec<f64> = (h.saturating_sub(7)..h).map(|d| p.gold[d + 1] - p.gold[d]).collect();
            changes.sort_by(|a, b| a.total_cmp(b));
            let pace = median(&changes);
            f64::from(u8::from(pace * p.days_left as f64 >= need))
        }
        Method::Odds | Method::OddsTrend | Method::OddsClearTrend => {
            let flows = split_one_offs(&p.days, now);
            let mut s = GoalSpec::new(flows, need, p.days_left as f64, now);
            s.anchor = Some(p.anchor);
            s.paths = paths;
            s.seed = seed;
            if method == Method::OddsTrend {
                s.trend = plan_trend(&p.plan_series);
                s.use_trend = true;
            }
            if method == Method::OddsClearTrend {
                s.trend = plan_trend(&p.plan_series).filter(|t| t.slope.abs() >= 2.0 * t.se);
                s.use_trend = true;
            }
            goal_odds(&s).map_or(0.0, |o| o.p)
        }
    }
}

/// A class of odds: what was said on average and how often it came true.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct ClassRow {
    pub label: String,
    pub cases: usize,
    pub said: f64,
    pub came: f64,
}

impl ClassRow {
    pub fn gap(&self) -> f64 {
        (self.said - self.came).abs()
    }
}

/// How one method did on a group of players.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct MethodScore {
    pub method: String,
    pub cases: usize,
    pub brier: f64,
    /// The Brier score of the group's own rate said to everyone.
    pub base: f64,
    /// By tenth shown (0 to 10), by word, and by six classes (0–1, 1–3,
    /// 3–5, 5–7, 7–9, 9–10 in 10).
    pub tenths: Vec<ClassRow>,
    pub words: Vec<ClassRow>,
    pub e5: Vec<ClassRow>,
    /// The largest gap of a class with [`CLASS_MIN`] cases, over the
    /// tenths and the words.
    pub max_gap: f64,
}

fn rows(cases: &[(f64, bool)], bins: &[(f64, f64, String)]) -> Vec<ClassRow> {
    bins.iter()
        .map(|(lo, hi, label)| {
            let inside: Vec<&(f64, bool)> = cases.iter().filter(|(p, _)| *p >= *lo && *p < *hi).collect();
            let n = inside.len();
            ClassRow {
                label: label.clone(),
                cases: n,
                said: if n == 0 { 0.0 } else { inside.iter().map(|c| c.0).sum::<f64>() / n as f64 },
                came: if n == 0 { 0.0 } else { inside.iter().filter(|c| c.1).count() as f64 / n as f64 },
            }
        })
        .collect()
}

/// Scores the chances said to a group against what came true.
pub fn score(method: &str, cases: &[(f64, bool)]) -> MethodScore {
    let n = cases.len().max(1) as f64;
    let rate = cases.iter().filter(|c| c.1).count() as f64 / n;
    let y = |b: bool| if b { 1.0 } else { 0.0 };
    let tenth_bins: Vec<(f64, f64, String)> = (0..=10).map(|k| ((k as f64 - 0.5) / 10.0, (k as f64 + 0.5) / 10.0 + if k == 10 { 0.01 } else { 0.0 }, format!("{k} in 10"))).collect();
    let word_bins: Vec<(f64, f64, String)> = vec![
        (-0.01, 0.15, "very hard (0-1)".into()),
        (0.15, 0.35, "hard (2-3)".into()),
        (0.35, 0.65, "in the balance (4-6)".into()),
        (0.65, 0.85, "likely (7-8)".into()),
        (0.85, 1.01, "almost sure (9-10)".into()),
    ];
    let e5_bins: Vec<(f64, f64, String)> = [(0.0f64, 0.1f64), (0.1, 0.3), (0.3, 0.5), (0.5, 0.7), (0.7, 0.9), (0.9, 1.01)].iter().map(|(a, b)| (*a, *b, format!("[{a:.1},{:.1})", b.min(1.0)))).collect();
    let tenths = rows(cases, &tenth_bins);
    let words = rows(cases, &word_bins);
    let max_gap = tenths.iter().chain(words.iter()).filter(|r| r.cases >= CLASS_MIN).map(ClassRow::gap).fold(0.0, f64::max);
    MethodScore {
        method: method.into(),
        cases: cases.len(),
        brier: cases.iter().map(|(p, b)| (p - y(*b)).powi(2)).sum::<f64>() / n,
        base: cases.iter().map(|(_, b)| (rate - y(*b)).powi(2)).sum::<f64>() / n,
        tenths,
        words,
        e5: rows(cases, &e5_bins),
        max_gap,
    }
}

/// The gate on one simulation.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct GateReport {
    pub spec: Option<SimSpec>,
    pub players: usize,
    pub reached: f64,
    pub big_past: usize,
    pub big_ahead: usize,
    /// Per group (`no big purchase ahead`, `a big purchase in the past and
    /// none ahead`, `a big purchase ahead`), per method.
    pub groups: Vec<(String, Vec<MethodScore>)>,
}

impl GateReport {
    fn get(&self, group: usize, method: Method) -> Option<&MethodScore> {
        self.groups.get(group)?.1.iter().find(|m| m.method == method.label())
    }

    /// Whether a method passes: its Brier score and every class with
    /// enough cases on the players with no big purchase ahead, and a big
    /// purchase in the past moving its score by [`ROBUST`] at most.
    pub fn passes(&self, method: Method) -> bool {
        let (Some(clean), Some(past)) = (self.get(0, method), self.get(1, method)) else { return false };
        clean.brier <= BRIER_MAX && clean.max_gap <= CLASS_GAP && (past.brier - clean.brier).abs() <= ROBUST
    }
}

/// Runs the gate: every method on every simulated player.
pub fn gate(spec: &SimSpec) -> GateReport {
    let players = simulate(spec);
    let mut said: Vec<Vec<f64>> = vec![Vec::with_capacity(players.len()); Method::ALL.len()];
    for (i, p) in players.iter().enumerate() {
        for (k, m) in Method::ALL.iter().enumerate() {
            said[k].push(predict(p, *m, spec.paths, spec.seed ^ (i as u64).wrapping_mul(0x2545_F491)));
        }
    }
    let groups: [(&str, Box<dyn Fn(&SimPlayer) -> bool>); 3] = [
        ("no big purchase ahead", Box::new(|p: &SimPlayer| !p.big_ahead)),
        ("a big purchase in the last two weeks, none ahead", Box::new(|p: &SimPlayer| p.big_past && !p.big_ahead)),
        ("a big purchase ahead (nobody can know)", Box::new(|p: &SimPlayer| p.big_ahead)),
    ];
    GateReport {
        spec: Some(*spec),
        players: players.len(),
        reached: players.iter().filter(|p| p.reached).count() as f64 / players.len().max(1) as f64,
        big_past: players.iter().filter(|p| p.big_past).count(),
        big_ahead: players.iter().filter(|p| p.big_ahead).count(),
        groups: groups
            .iter()
            .map(|(name, keep)| {
                let scores = Method::ALL
                    .iter()
                    .enumerate()
                    .map(|(k, m)| {
                        let cases: Vec<(f64, bool)> = players.iter().enumerate().filter(|(_, p)| keep(p)).map(|(i, p)| (said[k][i], p.reached)).collect();
                        score(m.label(), &cases)
                    })
                    .collect();
                (name.to_string(), scores)
            })
            .collect(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_odds_come_true_on_players_whose_truth_is_known() {
        // A smaller run than the gate's (`capital backtest --goal`: 6 000
        // players, 2 000 paths), with looser limits for its fewer cases.
        let r = gate(&SimSpec { players: 1_500, paths: 400, ..SimSpec::default() });
        let pace = r.get(0, Method::Pace).unwrap();
        let odds = r.get(0, Method::Odds).unwrap();
        let past = r.get(1, Method::Odds).unwrap();
        eprintln!(
            "goal odds on {} simulated players: Brier pace {:.3}, odds {:.3} (base {:.3}), largest class gap {:.2}; a big purchase in the past: {:.3}",
            r.players, pace.brier, odds.brier, odds.base, odds.max_gap, past.brier
        );
        assert!(odds.brier < pace.brier, "the odds beat the date of arrival");
        assert!(odds.brier <= BRIER_MAX + 0.01, "{}", odds.brier);
        for row in odds.words.iter().filter(|r| r.cases >= 150) {
            assert!(row.gap() <= CLASS_GAP + 0.03, "{row:?}");
        }
        assert!((past.brier - odds.brier).abs() <= ROBUST + 0.02, "{} {}", past.brier, odds.brier);
    }
}
