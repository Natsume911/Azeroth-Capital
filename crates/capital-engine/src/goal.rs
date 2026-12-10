//! The gold goal as odds, on the account's own record
//! ([`capital_core::goal`]): the days of the last four weeks from the gold
//! record, the ledger and the time played; today's plan as the anchor of a
//! played day; the plan's value at four budgets for the gold that limits;
//! the lever that moves the odds most. The goal itself is the player's own
//! target, kept in the settings (`goal_gold`, `goal_deadline`); the odds
//! said each day are kept with what came of the goal at its deadline
//! (`goal_log`): a memory for the player, not a statistic.
//!
//! The odds are shown because they passed their gate on simulated players
//! whose truth is known (`capital backtest --goal`, [`ODDS_IN_USE`]); the
//! trend of the plan's value is measured and kept, and enters the odds only
//! when it passes the same gate ([`TREND_IN_USE`]).

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};

use capital_core::goal::{best_lever, goal_odds, plan_trend, split_one_offs, BudgetCurve, GoalDay, GoalOdds, GoalSpec, GoalWord, PlanAnchor, MIN_HISTORY_DAYS};
use capital_core::ledger::EntryKind;
use capital_core::money::Copper;
use capital_core::outcome::Quantiles3;
use capital_core::record::Outcome as AuctionOutcome;
use capital_core::{Timestamp, DAY};

use crate::analysis::tr;
use crate::settings::Settings;
use crate::terminal::GoldGoal;
use crate::{Engine, Result};

/// Whether the odds are shown. On 6 000 simulated players (a regime that
/// drifts, days off, big purchases; `capital backtest --goal`) they passed
/// the gate: Brier 0.166 against
/// 0.310 for the date of arrival, every class with 300 cases within 4
/// points, 0.165 with a big purchase in the past. When they fail it, the
/// goal shows the pace and its dates instead.
pub const ODDS_IN_USE: bool = true;
/// Whether the trend of the plan's value enters the odds (ten days of it
/// at least). It failed the gate (Brier 0.195, a class 17 points off: the
/// regime that drifts back makes a fortnight's trend a false lead), so it
/// is measured, kept and said ("the plan's value has been falling"), not
/// used. In a market that keeps falling (a halving a week) it does better
/// than the spread alone (0.136 against 0.378) and still misses a class
/// by 17 points: neither passes there.
pub const TREND_IN_USE: bool = false;
/// Days of the record the odds look at.
pub const GOAL_HISTORY_DAYS: i64 = 28;
/// The budgets the plan's value is worked out at, as shares of today's.
const BUDGETS: [f64; 4] = [0.5, 1.0, 2.0, 4.0];

/// A day the odds of a goal were said, and what came of it.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct GoalLogEntry {
    pub day: Timestamp,
    pub goal: Copper,
    pub deadline: Timestamp,
    pub gold: Copper,
    pub tenths: Option<u8>,
    pub needed_per_day: Option<Copper>,
    pub plan: Option<Copper>,
    /// At the deadline: reached or not, and the gold then.
    pub reached: Option<bool>,
    pub final_gold: Option<Copper>,
    /// "On 12 December the app said 7 in 10." in the app's language.
    pub text: String,
}

/// Whole gold with the thousands grouped as each language writes them
/// ("1.000 g", "1,000g").
/// What the player has made a day so far, beside what the goal needs: it
/// says why the odds can be low while today's plan is worth more than
/// the need ("; so far about 4 a day").
fn pace_words(pace: Option<Copper>, it: bool) -> String {
    match pace {
        Some(p) if capital_core::outcome::whole_gold(p) > 0 => {
            let g = capital_core::outcome::whole_gold(p);
            if it {
                format!("; finora ne hai fatti circa {g} al giorno")
            } else {
                format!("; so far you made about {g} a day")
            }
        }
        Some(_) if it => "; finora il tuo oro non è cresciuto".to_string(),
        Some(_) => "; so far your gold has not grown".to_string(),
        None => String::new(),
    }
}

pub(crate) fn gold_words(copper: Copper, it: bool) -> String {
    let g = capital_core::outcome::whole_gold(copper);
    let digits = g.unsigned_abs().to_string();
    let mut out = String::new();
    for (i, ch) in digits.chars().enumerate() {
        if i > 0 && (digits.len() - i) % 3 == 0 {
            out.push(if it { '.' } else { ',' });
        }
        out.push(ch);
    }
    let sign = if g < 0 { "-" } else { "" };
    if it { format!("{sign}{out} g") } else { format!("{sign}{out}g") }
}

/// The date of a deadline in words ("24 dicembre", "24 December"): the
/// apps set the deadline at the end of the chosen day, so the day is the
/// one half a day before it, in UTC.
pub(crate) fn day_words(at: Timestamp, it: bool) -> String {
    let z = (at - DAY / 2).div_euclid(DAY) + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 } as usize;
    const IT: [&str; 12] = ["gennaio", "febbraio", "marzo", "aprile", "maggio", "giugno", "luglio", "agosto", "settembre", "ottobre", "novembre", "dicembre"];
    const EN: [&str; 12] = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
    if it { format!("{d} {}", IT[m - 1]) } else { format!("{d} {}", EN[m - 1]) }
}

/// A chance in tenths as the goal says it: "7 in 10", never "10 in 10"
/// nor "0 in 10".
pub(crate) fn tenths_words(n: u8, it: bool) -> String {
    match (n, it) {
        (0, true) => "meno di 1 su 10".into(),
        (0, false) => "less than 1 in 10".into(),
        (10.., true) => "più di 9 su 10".into(),
        (10.., false) => "more than 9 in 10".into(),
        (n, true) => format!("{n} su 10"),
        (n, false) => format!("{n} in 10"),
    }
}

fn cases_words(n: u8, it: bool) -> String {
    match (n, it) {
        (0, true) => "in meno di 1 caso su 10".into(),
        (0, false) => "in less than 1 case in 10".into(),
        (10.., true) => "in più di 9 casi su 10".into(),
        (10.., false) => "in more than 9 cases in 10".into(),
        (1, true) => "in circa 1 caso su 10".into(),
        (1, false) => "in about 1 case in 10".into(),
        (n, true) => format!("in circa {n} casi su 10"),
        (n, false) => format!("in about {n} cases in 10"),
    }
}

impl Engine {
    /// Sets (or, with `None`, removes) the gold goal: the player's own
    /// target, kept in the settings.
    pub fn set_goal(&self, goal: Option<Copper>, deadline: Option<Timestamp>) -> Result<()> {
        let mut s = self.settings()?;
        match (goal.filter(|g| *g > 0), deadline.filter(|d| *d > 0)) {
            (Some(g), Some(d)) => {
                s.goal_gold = Some(g);
                s.goal_deadline = Some(d);
            }
            _ => {
                s.goal_gold = None;
                s.goal_deadline = None;
            }
        }
        self.save_settings(&s)
    }

    /// The goal in the settings with its odds (`None`: no goal set). The
    /// odds said today are kept, and a goal whose deadline has passed gets
    /// its outcome.
    pub fn goal(&self, now: Timestamp) -> Result<Option<GoldGoal>> {
        let s = self.settings()?;
        let (Some(goal), Some(deadline)) = (s.goal_gold, s.goal_deadline) else { return Ok(None) };
        let g = self.gold_goal(goal, deadline, now)?;
        let db = self.db();
        db.put_goal_day(&capital_store::GoalLogRow {
            day: now.div_euclid(DAY),
            goal,
            deadline,
            gold: g.current,
            tenths: g.reach_tenths,
            needed: g.needed_per_day,
            plan: g.plan_p50.or(g.plan_mean),
            ..Default::default()
        })?;
        drop(db);
        self.close_goals(now)?;
        Ok(Some(g))
    }

    /// Gives each goal whose deadline has passed what came of it: the gold
    /// of every character at the deadline.
    fn close_goals(&self, now: Timestamp) -> Result<()> {
        let open: Vec<(i64, i64)> = {
            let db = self.db();
            let mut v: Vec<(i64, i64)> = db.goal_days(None)?.into_iter().filter(|r| r.reached.is_none() && r.deadline <= now).map(|r| (r.goal, r.deadline)).collect();
            v.dedup();
            v
        };
        for (goal, deadline) in open {
            let gold = self.gold_at(deadline, now)?;
            self.db().set_goal_outcome(goal, deadline, gold >= goal, gold)?;
        }
        Ok(())
    }

    /// The gold of every character at `at` (now's when `at` is now or
    /// later).
    fn gold_at(&self, at: Timestamp, now: Timestamp) -> Result<Copper> {
        let chars: Vec<_> = self.db().characters()?.into_iter().filter(|c| !c.profile_only()).collect();
        Ok(chars
            .iter()
            .map(|c| if at >= now { c.money } else { c.money_log.iter().rev().find(|(t, _)| *t <= at).or_else(|| c.money_log.first()).map(|(_, m)| *m).unwrap_or(c.money) })
            .sum())
    }

    /// The odds said of the goals of the last weeks, day by day, with what
    /// came of each at its deadline.
    pub fn goal_log(&self, now: Timestamp) -> Result<Vec<GoalLogEntry>> {
        let it = self.settings()?.language == "it";
        self.close_goals(now)?;
        Ok(self
            .db()
            .goal_days(None)?
            .into_iter()
            .map(|r| {
                let when = day_words(r.day * DAY + DAY, it);
                let said = r.tenths.map(|t| tenths_words(t, it));
                let text = match (said, it) {
                    (Some(s), true) => format!("Il {when} l'app diceva {s}."),
                    (Some(s), false) => format!("On {when} the app said {s}."),
                    (None, true) => format!("Il {when}: non ancora misurabile."),
                    (None, false) => format!("On {when}: not measurable yet."),
                };
                GoalLogEntry {
                    day: r.day * DAY,
                    goal: r.goal,
                    deadline: r.deadline,
                    gold: r.gold,
                    tenths: r.tenths,
                    needed_per_day: r.needed,
                    plan: r.plan,
                    reached: r.reached,
                    final_gold: r.final_gold,
                    text,
                }
            })
            .collect())
    }

    /// The account's days for the goal, oldest first, over the last four
    /// weeks of its gold record: what trade brought each day (the ledger's
    /// sales, purchases and deposits, the deposits of the player's own
    /// auctions), the rest of the change of the gold, and whether it was
    /// played. With the gold of every character now.
    pub(crate) fn goal_record(&self, now: Timestamp) -> Result<(Vec<GoalDay>, Copper)> {
        let db = self.db();
        let chars: Vec<_> = db.characters()?.into_iter().filter(|c| !c.profile_only()).collect();
        let gold_now: Copper = chars.iter().map(|c| c.money).sum();
        let first = chars.iter().filter_map(|c| c.money_log.first().map(|p| p.0)).min();
        let Some(first) = first else { return Ok((Vec::new(), gold_now)) };
        let gold_at = |t: Timestamp| -> Copper {
            chars
                .iter()
                .map(|c| if t >= now { c.money } else { c.money_log.iter().rev().find(|(p, _)| *p <= t).or_else(|| c.money_log.first()).map(|(_, m)| *m).unwrap_or(c.money) })
                .sum()
        };
        let from = now - GOAL_HISTORY_DAYS * DAY;
        let start = first.max(from);
        let n = ((now - start) / DAY).max(0) as usize;
        if n == 0 {
            return Ok((Vec::new(), gold_now));
        }
        let day_of = |t: Timestamp| -> Option<usize> {
            if t <= now - n as i64 * DAY || t > now {
                return None;
            }
            // Day i covers (now - (n - i) days, now - (n - i - 1) days].
            Some(n - 1 - ((now - t) / DAY).min(n as i64 - 1) as usize)
        };
        let mut trade = vec![0.0f64; n];
        let auctions = db.own_auction_records(now - n as i64 * DAY - 7 * DAY)?;
        let own_deposits = !auctions.is_empty();
        for e in db.ledger(now - n as i64 * DAY, now)? {
            let Some(i) = day_of(e.at) else { continue };
            match e.kind {
                EntryKind::Sale | EntryKind::Purchase | EntryKind::VendorPurchase | EntryKind::VendorSale => trade[i] += e.amount as f64,
                EntryKind::DepositLost if !own_deposits => trade[i] += e.amount as f64,
                _ => {}
            }
        }
        // Deposits: paid when an auction is posted, given back on what sold.
        for a in &auctions {
            if let Some(i) = day_of(a.posted_at) {
                trade[i] -= a.deposit as f64;
            }
            if let (Some(AuctionOutcome::Sold), Some(end)) = (a.outcome, a.ended_at) {
                if let Some(i) = day_of(end) {
                    trade[i] += a.deposit as f64 - a.deposit_lost() as f64;
                }
            }
        }
        let play = db.play_days((now - n as i64 * DAY).div_euclid(DAY))?;
        drop(db);
        let measured = !play.is_empty();
        let mut played = vec![false; n];
        for d in play.iter().filter(|d| d.seconds > 0) {
            // A UTC day of play: the day of the record that holds its noon.
            if let Some(i) = day_of(d.day * DAY + DAY / 2) {
                played[i] = true;
            }
        }
        let days = (0..n)
            .map(|i| {
                let end = now - (n - 1 - i) as i64 * DAY;
                let change = (gold_at(end) - gold_at(end - DAY)) as f64;
                let rest = change - trade[i];
                GoalDay { trade: trade[i], rest, played: if measured { played[i] } else { trade[i] != 0.0 || change != 0.0 } }
            })
            .collect();
        Ok((days, gold_now))
    }

    /// The plan's value of each past day (every character's plans of the
    /// day added up), oldest first.
    fn plan_series(&self, now: Timestamp) -> Result<Vec<(i64, f64)>> {
        let mut by_day: BTreeMap<i64, f64> = BTreeMap::new();
        for (day, _, _, expected, _) in self.db().plan_values(now.div_euclid(DAY) - GOAL_HISTORY_DAYS)? {
            *by_day.entry(day).or_default() += expected as f64;
        }
        Ok(by_day.into_iter().collect())
    }

    /// Works out the odds of a goal into `g` (its pace fields already
    /// there).
    pub(crate) fn fill_goal_odds(&self, g: &mut GoldGoal, now: Timestamp) -> Result<()> {
        let settings = self.settings()?;
        let it = settings.language == "it";
        let t = |a: &str, b: &str| tr(&settings, a, b);
        let market = settings.market();
        // Today's plan: the anchor of a played day, and the figure beside
        // what the goal needs a day.
        let today = self.today_with(&settings, &market, None, now, false).ok().filter(|p| !p.lines.is_empty());
        if let Some(p) = &today {
            g.plan_p10 = p.outcome.p10;
            g.plan_p50 = p.outcome.p50;
            g.plan_p90 = p.outcome.p90;
            g.plan_mean = Some(p.outcome.mean);
        }
        let gold_word = gold_words(g.goal, it);
        let date = day_words(g.deadline, it);
        g.need_text = match (g.needed_per_day, &today) {
            (Some(need), Some(p)) => {
                let plan = match (p.outcome.p10, p.outcome.p50, p.outcome.p90) {
                    (Some(lo), Some(mid), Some(hi)) => t(
                        &format!("il piano di oggi ne vale circa {} (tra {} e {})", capital_core::outcome::whole_gold(mid), capital_core::outcome::whole_gold(lo), capital_core::outcome::whole_gold(hi)),
                        &format!("today's plan is worth about {} ({} to {})", capital_core::outcome::whole_gold(mid), capital_core::outcome::whole_gold(lo), capital_core::outcome::whole_gold(hi)),
                    ),
                    _ => t(
                        &format!("il piano di oggi ne vale circa {} (senza fascia)", capital_core::outcome::whole_gold(p.outcome.mean)),
                        &format!("today's plan is worth about {} (no range)", capital_core::outcome::whole_gold(p.outcome.mean)),
                    ),
                };
                t(&format!("Ti servono {} al giorno{}; {plan}.", gold_words(need, true), pace_words(g.pace_per_day, true)), &format!("You need {} a day{}; {plan}.", gold_words(need, false), pace_words(g.pace_per_day, false)))
            }
            (Some(need), None) => t(
                &format!("Ti servono {} al giorno{}.", gold_words(need, true), pace_words(g.pace_per_day, true)),
                &format!("You need {} a day{}.", gold_words(need, false), pace_words(g.pace_per_day, false)),
            ),
            (None, _) => String::new(),
        };
        if g.remaining <= 0 {
            g.odds = "reached".into();
            g.reach_tenths = Some(10);
            g.reach_word = Some(GoalWord::AlmostSure.as_str().into());
            g.headline = t("Ci sei già", "You are there already");
            g.sentence = t(&format!("Ci sei già: hai {}.", gold_words(g.current, true)), &format!("You are there already: you have {}.", gold_words(g.current, false)));
            return Ok(());
        }
        if g.days_left <= 0.0 {
            g.odds = "past".into();
            g.headline = t("Scadenza passata", "Deadline passed");
            g.sentence = t(
                &format!("La scadenza del {date} è passata: mancano {} a {gold_word}.", gold_words(g.remaining, true)),
                &format!("The deadline of {date} has passed: {} short of {gold_word}.", gold_words(g.remaining, false)),
            );
            return Ok(());
        }
        let (days, gold_now) = self.goal_record(now)?;
        g.history_days = days.len() as u32;
        let flows = split_one_offs(&days, gold_now as f64);
        g.played_days = flows.played_days() as u32;
        g.goal_one_off = flows.one_off.round() as Copper;
        if days.len() < MIN_HISTORY_DAYS || !ODDS_IN_USE {
            g.odds = if ODDS_IN_USE { "not_measurable" } else { "pace_only" }.into();
            g.headline = t("Non ancora misurabile", "Not measurable yet");
            g.sentence = if ODDS_IN_USE {
                t(
                    "Non ancora misurabile: servono almeno tre giorni del tuo oro registrati dall'addon.",
                    "Not measurable yet: it takes three days of your gold recorded by the addon.",
                )
            } else {
                String::new()
            };
            return Ok(());
        }
        let mut spec = GoalSpec::new(flows.clone(), g.remaining as f64, g.days_left, gold_now as f64);
        spec.horizon = (g.days_left.ceil() as usize * 2).max(g.days_left.ceil() as usize + 14);
        spec.seed ^= (g.goal as u64).wrapping_mul(31) ^ g.deadline as u64;
        let realised = self.tuning(now).map(|t| t.plan_realisation()).unwrap_or(1.0);
        spec.anchor = today.as_ref().map(|p| match (p.outcome.p10, p.outcome.p50, p.outcome.p90) {
            (Some(lo), Some(mid), Some(hi)) => PlanAnchor { band: Quantiles3::new(lo as f64, mid as f64, hi as f64), realised },
            _ => PlanAnchor { realised, ..PlanAnchor::point(p.outcome.mean as f64) },
        });
        let trend = plan_trend(&self.plan_series(now)?);
        g.trend_measured = trend.is_some();
        spec.trend = trend;
        spec.use_trend = TREND_IN_USE;
        let reserve = if settings.planner_reserve.is_finite() { settings.planner_reserve.clamp(0.0, 0.95) } else { 0.25 };
        spec.spend_share = 1.0 - reserve;
        spec.curve = self.budget_curve(&market, now).ok().flatten();
        let Some(odds) = goal_odds(&spec) else {
            g.odds = "not_measurable".into();
            g.headline = t("Non ancora misurabile", "Not measurable yet");
            g.sentence = t(
                "Non ancora misurabile: le tue giornate registrate non bastano ancora per una stima.",
                "Not measurable yet: your recorded days are not enough for an estimate yet.",
            );
            return Ok(());
        };
        // The time "long" against the usual one, when the time binds.
        let long_ratio = match &today {
            Some(p) if p.minutes_measured && matches!(p.binding.as_str(), "time" | "both") && settings.time_choice != "long" => {
                let mut s = settings.clone();
                s.time_choice = "long".into();
                let long = self.today_with(&s, &market, None, now, false).ok();
                match long {
                    Some(l) if p.outcome.mean > 0 => l.outcome.mean as f64 / p.outcome.mean as f64,
                    _ => 1.0,
                }
            }
            _ => 1.0,
        };
        let lever = best_lever(&spec, &odds, long_ratio);
        self.write_odds(g, &odds, lever, trend, &settings, now);
        Ok(())
    }

    fn write_odds(&self, g: &mut GoldGoal, odds: &GoalOdds, lever: Option<(capital_core::goal::Lever, GoalOdds)>, trend: Option<capital_core::goal::Trend>, settings: &Settings, now: Timestamp) {
        let it = settings.language == "it";
        let t = |a: &str, b: &str| tr(settings, a, b);
        let word = GoalWord::of(odds.tenths);
        g.odds = "odds".into();
        g.reach_tenths = Some(odds.tenths);
        g.reach_word = Some(word.as_str().into());
        let at = |d: Option<f64>| d.map(|d| now + (d * DAY as f64).round() as Timestamp);
        g.eta_p10 = at(odds.eta_p10);
        g.eta_p50 = at(odds.eta_p50);
        g.eta_p90 = at(odds.eta_p90);
        g.trend_used = odds.trend_used;
        g.headline = format!("{} · {}", tenths_words(odds.tenths, it), word.text(it));
        g.sentence = t(
            &format!("Arrivi a {} entro il {} {}, se non fai spese straordinarie.", gold_words(g.goal, true), day_words(g.deadline, true), cases_words(odds.tenths, true)),
            &format!("You reach {} by {} {}, if you make no extraordinary purchase.", gold_words(g.goal, false), day_words(g.deadline, false), cases_words(odds.tenths, false)),
        );
        if let Some((l, o)) = lever {
            g.lever = Some(l.as_str().into());
            g.lever_tenths = Some(o.tenths);
            g.lever_text = Some(t(
                &format!("Conta di più: {} ({}).", l.text(true), tenths_words(o.tenths, true)),
                &format!("What counts most: {} ({}).", l.text(false), tenths_words(o.tenths, false)),
            ));
        }
        g.notes.clear();
        // A plan's value clearly falling, its trend not in the odds: in a
        // market that keeps falling the odds come out too high (on the
        // simulated players, a halving a week made them so).
        if let Some(falling) = trend.filter(|x| !odds.trend_used && x.slope < 0.0 && x.slope.abs() >= 2.0 * x.se) {
            g.notes.push(t(
                &format!("Il valore del piano scende da {} giorni: se continua, queste probabilità sono ottimiste.", falling.days),
                &format!("The plan's value has been falling for {} days: if it goes on, these odds are optimistic.", falling.days),
            ));
        }
        if !odds.trend_used {
            g.notes.push(if g.trend_measured {
                t(
                    "Il valore del piano cambia di giorno in giorno: conta la sua dispersione, non ancora la sua tendenza.",
                    "The plan's value moves from day to day: its spread counts, not yet its trend.",
                )
            } else {
                t(
                    "Senza tendenza: il valore del piano è salvato da meno di 10 giorni, conta solo la sua dispersione.",
                    "No trend: the plan's value has been saved for fewer than 10 days, only its spread counts.",
                )
            });
        }
        if odds.own_weight < 1.0 {
            g.notes.push(t(
                &format!("Pochi giorni giocati ({}): i giorni a venire poggiano anche sul piano di oggi.", odds.played_days),
                &format!("Few days played ({}): the days ahead also rest on today's plan.", odds.played_days),
            ));
        }
        if g.goal_one_off > 0 {
            g.notes.push(t(
                &format!("Spese straordinarie lasciate fuori dal ritmo: {}.", gold_words(g.goal_one_off, true)),
                &format!("Extraordinary spending left out of the pace: {}.", gold_words(g.goal_one_off, false)),
            ));
        }
    }

    /// The plan's value at half, the same, twice and four times today's
    /// gold of the market's crafter: the gold that limits. `None` when the
    /// plan is worth nothing today.
    fn budget_curve(&self, market: &capital_core::market::MarketKey, _now: Timestamp) -> Result<Option<BudgetCurve>> {
        let Some(c) = self.planning_character(market, None)? else { return Ok(None) };
        if c.money <= 0 {
            return Ok(None);
        }
        let mut points = Vec::new();
        for share in BUDGETS {
            let budget = (c.money as f64 * share).round() as Copper;
            let p = self.production_plan(market, Some(&c.id), Some(budget), true)?;
            let v = p.outcome.as_ref().and_then(|o| o.p50).unwrap_or(p.expected_profit) as f64;
            points.push((budget as f64, v.max(0.0)));
        }
        if points.iter().find(|p| (p.0 - c.money as f64).abs() < 1.0).map_or(true, |p| p.1 <= 0.0) {
            return Ok(None);
        }
        Ok(Some(BudgetCurve { cash: c.money as f64, points }))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn words_of_the_goal() {
        assert_eq!(gold_words(10_000_000, true), "1.000 g");
        assert_eq!(gold_words(10_000_000, false), "1,000g");
        assert_eq!(gold_words(310_000, false), "31g");
        // 23:59 local of 24 December, in Europe and in America.
        assert_eq!(day_words(1_798_153_140, true), "24 dicembre");
        assert_eq!(day_words(1_798_185_540, false), "24 December");
        assert_eq!(tenths_words(7, true), "7 su 10");
        assert_eq!(tenths_words(10, false), "more than 9 in 10");
        assert_eq!(tenths_words(0, true), "meno di 1 su 10");
        assert_eq!(cases_words(7, true), "in circa 7 casi su 10");
    }
}
