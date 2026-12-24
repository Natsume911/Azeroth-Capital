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
//!
//! A goal is also a choice anchored to game facts, never a typed number: a
//! profession of a character at 300 ([`GoalPlan`]). Its gold target is
//! derived from the path to 300 at today's prices (the gold to have for
//! the next stretch, up to the next rank), and it is funded in stages by
//! the capital rule ([`capital_core::leveling::capital`]): when the gold
//! less the reserve does not pay the stretch, the plan says what is
//! missing, what can be sold first and the earning phase with its chance
//! and date; then the purchase, the crafts, the rank and its requirement.
//! No step it says can be done now costs more than what can be spent.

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
use crate::i18n::trf;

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
/// Whether the chance of a whole non-gold goal is shown (a profession at
/// 300 by the date: earning, buying and the crafts' time together). Not
/// yet: it has not been backtested. The earning phase's chance is shown:
/// it is the gold goal's own question (that much gold by the date, on the
/// account's own days), which passed its gate ([`ODDS_IN_USE`]). The gate
/// this one needs, on `capital backtest --goal`'s simulated players: a
/// path whose gold target is derived again each day from prices that
/// drift, crafts drawn with the game's chance of a point, days of play
/// that hold the crafting time; a Brier score below the date of arrival's,
/// and every class with 300 cases within 4 points, as the gold goal's.
/// That test is not built yet (it needs simulated players who level, not
/// only earn: a path made again from drifting prices, each craft's point
/// drawn, the crafting time out of their days), so the goal card says
/// plainly that the chance is not validated, and gives the earning
/// phase's most likely date when there is one ([`path_odds_words`]).
pub const PATH_ODDS_IN_USE: bool = false;

/// What a profession goal says of its chance while [`PATH_ODDS_IN_USE`] is
/// off: "La probabilità di arrivare a 300 per la data non è ancora
/// validata: c'è la data più probabile della fase di guadagno." (the second
/// half only when the earning phase has that date).
fn path_odds_words(settings: &Settings, target: u32, earn_date: bool) -> String {
    if earn_date {
        trf(settings, "La probabilità di arrivare a {target} per la data non è ancora validata: c'è la data più probabile della fase di guadagno.", "The chance of reaching {target} by the date is not validated yet: there is the earning phase's most likely date.", &[("target", &target)])
    } else {
        trf(settings, "La probabilità di arrivare a {target} per la data non è ancora validata.", "The chance of reaching {target} by the date is not validated yet.", &[("target", &target)])
    }
}
/// The kinds of goal the player picks from. Riding is not among them: the
/// cost of the training and the mount on Forever comes from guides, not
/// from the game's data or a window the addon reads.
pub const GOAL_KINDS: [&str; 2] = ["gold", "profession"];
/// Where a non-gold goal is kept (the settings hold the gold goal).
const TARGET_KEY: &str = "goal_target";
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
fn pace_words(settings: &Settings, pace: Option<Copper>) -> String {
    match pace {
        Some(p) if capital_core::outcome::whole_gold(p) > 0 => {
            let g = capital_core::outcome::whole_gold(p);
            trf(settings, "; finora ne hai fatti circa {g} al giorno", "; so far you made about {g} a day", &[("g", &g)])
        }
        Some(_) => tr(settings, "; finora il tuo oro non è cresciuto", "; so far your gold has not grown"),
        None => String::new(),
    }
}

pub(crate) fn gold_words(copper: Copper, lang: &str) -> String {
    let g = capital_core::outcome::whole_gold(copper);
    let sign = if g < 0 { "-" } else { "" };
    let n = format!("{sign}{}", crate::i18n::group(lang, g.unsigned_abs()));
    crate::i18n::text_with(lang, "{n} g", "{n}g", &[("n", &n)])
}

/// The date of a deadline in words ("24 dicembre", "24 December"): the
/// apps set the deadline at the end of the chosen day, so the day is the
/// one half a day before it, in UTC.
pub(crate) fn day_words(at: Timestamp, lang: &str) -> String {
    let z = (at - DAY / 2).div_euclid(DAY) + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 } as usize;
    crate::i18n::text_with(lang, "{day} {month}", "{day} {month}", &[("day", &d), ("month", &crate::reset_stock::month_name(m - 1, lang))])
}

/// The day with its Italian article (`il 24 dicembre`, `l'11 dicembre`,
/// `dell'8 gennaio`): `article` is `il`, `Il` or `del`.
pub(crate) fn day_with_article(at: Timestamp, article: &str) -> String {
    let d = day_words(at, "it");
    let elided = d.starts_with("8 ") || d.starts_with("11 ");
    match (article, elided) {
        ("Il", true) => format!("L'{d}"),
        ("del", true) => format!("dell'{d}"),
        (_, true) => format!("l'{d}"),
        (a, false) => format!("{a} {d}"),
    }
}

/// A deadline's day inside a sentence: Italian with its article (`il 24
/// dicembre`, `l'11 dicembre`; `article` as in [`day_with_article`]),
/// every other language the date alone (`24 December`).
pub(crate) fn day_in(settings: &Settings, at: Timestamp, article: &str) -> String {
    trf(settings, &day_with_article(at, article), "{date}", &[("date", &day_words(at, &settings.language))])
}

/// A chance in tenths as the goal says it: "7 in 10", never "10 in 10"
/// nor "0 in 10".
pub(crate) fn tenths_words(n: u8, lang: &str) -> String {
    match n {
        0 => crate::i18n::text(lang, "meno di 1 su 10", "less than 1 in 10"),
        10.. => crate::i18n::text(lang, "più di 9 su 10", "more than 9 in 10"),
        n => crate::i18n::text_with(lang, "{n} su 10", "{n} in 10", &[("n", &n)]),
    }
}

pub(crate) fn cases_words(n: u8, lang: &str) -> String {
    match n {
        0 => crate::i18n::text(lang, "in meno di 1 caso su 10", "in less than 1 case in 10"),
        10.. => crate::i18n::text(lang, "in più di 9 casi su 10", "in more than 9 cases in 10"),
        1 => crate::i18n::text(lang, "in circa 1 caso su 10", "in about 1 case in 10"),
        n => crate::i18n::text_with(lang, "in circa {n} casi su 10", "in about {n} cases in 10", &[("n", &n)]),
    }
}

/// How likely the goal is, in a word.
pub(crate) fn goal_word_text(settings: &Settings, w: GoalWord) -> String {
    match w {
        GoalWord::AlmostSure => tr(settings, "quasi certo", "almost sure"),
        GoalWord::Likely => tr(settings, "probabile", "likely"),
        GoalWord::InTheBalance => tr(settings, "in bilico", "in the balance"),
        GoalWord::Hard => tr(settings, "difficile", "hard"),
        GoalWord::VeryHard => tr(settings, "molto difficile", "very hard"),
    }
}

/// What would move the odds most, in words.
fn lever_text(settings: &Settings, l: capital_core::goal::Lever) -> String {
    use capital_core::goal::Lever;
    match l {
        Lever::OneMoreDay => tr(settings, "giocare un giorno in più a settimana", "playing one more day a week"),
        Lever::LongTime => tr(settings, "scegliere «tanto tempo» invece del solito", "choosing \"a lot of time\" instead of the usual"),
        Lever::NoReserve => tr(settings, "non tenere da parte la riserva", "not keeping the reserve aside"),
        Lever::ThreeMoreDays => tr(settings, "tre giorni in più di scadenza", "three more days to the deadline"),
    }
}

impl Engine {
    /// Sets (or, with `None`, removes) the gold goal: the player's own
    /// target, kept in the settings.
    pub fn set_goal(&self, goal: Option<Copper>, deadline: Option<Timestamp>) -> Result<()> {
        // One goal at a time: a gold goal set (or none) ends a profession's.
        self.db().delete_setting(TARGET_KEY)?;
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
    /// of every character at the deadline. The game writes its data when the
    /// player leaves or reloads, so the last evening's gold can come after
    /// the deadline: a goal is closed once every character was saved past
    /// it, or a day later.
    fn close_goals(&self, now: Timestamp) -> Result<()> {
        let open: Vec<(i64, i64)> = {
            let db = self.db();
            let saved = db.characters()?.iter().filter(|c| !c.profile_only()).map(|c| c.updated_at).min().unwrap_or(i64::MAX);
            let mut v: Vec<(i64, i64)> = db.goal_days(None)?.into_iter().filter(|r| r.reached.is_none() && r.deadline <= now && (saved >= r.deadline || now - r.deadline >= DAY)).map(|r| (r.goal, r.deadline)).collect();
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
        let settings = self.settings()?;
        self.close_goals(now)?;
        let days = self.db().goal_days(None)?;
        // The last day of each goal: where an outcome still to come is said.
        let mut last: std::collections::HashMap<(i64, i64), i64> = Default::default();
        for r in &days {
            let d = last.entry((r.goal, r.deadline)).or_insert(r.day);
            *d = (*d).max(r.day);
        }
        Ok(days
            .into_iter()
            .map(|r| {
                let when = day_in(&settings, r.day * DAY + DAY, "Il");
                let text = match r.tenths.map(|t| tenths_words(t, &settings.language)) {
                    Some(said) => trf(&settings, "{when} l'app diceva {said}.", "On {when} the app said {said}.", &[("when", &when), ("said", &said)]),
                    None => trf(&settings, "{when}: non ancora misurabile.", "On {when}: not measurable yet.", &[("when", &when)]),
                };
                let text = if r.reached.is_none() && r.deadline <= now && last.get(&(r.goal, r.deadline)) == Some(&r.day) {
                    format!("{text} {}", tr(&settings, "L'esito si saprà al prossimo salvataggio del gioco: esci o fai /reload.", "The outcome comes with the game's next save: log out or /reload."))
                } else {
                    text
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
        let lang = settings.language.as_str();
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
        let gold_word = gold_words(g.goal, lang);
        g.need_text = match (g.needed_per_day, &today) {
            (Some(need), Some(p)) => {
                let plan = match (p.outcome.p10, p.outcome.p50, p.outcome.p90) {
                    (Some(lo), Some(mid), Some(hi)) => trf(&settings, "il piano di oggi ne vale circa {mid} (tra {lo} e {hi})", "today's plan is worth about {mid} ({lo} to {hi})", &[("mid", &capital_core::outcome::whole_gold(mid)), ("lo", &capital_core::outcome::whole_gold(lo)), ("hi", &capital_core::outcome::whole_gold(hi))]),
                    _ => trf(&settings, "il piano di oggi ne vale circa {mean} (senza fascia)", "today's plan is worth about {mean} (no range)", &[("mean", &capital_core::outcome::whole_gold(p.outcome.mean))]),
                };
                trf(&settings, "Ti servono {need} al giorno{pace}; {plan}.", "You need {need} a day{pace}; {plan}.", &[("need", &gold_words(need, lang)), ("pace", &pace_words(&settings, g.pace_per_day)), ("plan", &plan)])
            }
            (Some(need), None) => trf(&settings, "Ti servono {need} al giorno{pace}.", "You need {need} a day{pace}.", &[("need", &gold_words(need, lang)), ("pace", &pace_words(&settings, g.pace_per_day))]),
            (None, _) => String::new(),
        };
        if g.remaining <= 0 {
            g.odds = "reached".into();
            g.reach_tenths = Some(10);
            g.reach_word = Some(GoalWord::AlmostSure.as_str().into());
            g.headline = t("Ci sei già", "You are there already");
            g.sentence = trf(&settings, "Ci sei già: hai {gold}.", "You are there already: you have {gold}.", &[("gold", &gold_words(g.current, lang))]);
            return Ok(());
        }
        if g.days_left <= 0.0 {
            g.odds = "past".into();
            g.headline = t("Scadenza passata", "Deadline passed");
            g.sentence = trf(
                &settings,
                "La scadenza {date} è passata: mancano {missing} a {goal}.",
                "The deadline of {date} has passed: {missing} short of {goal}.",
                &[("date", &day_in(&settings, g.deadline, "del")), ("missing", &gold_words(g.remaining, lang)), ("goal", &gold_word)],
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
        let lang = settings.language.as_str();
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
        g.headline = format!("{} · {}", tenths_words(odds.tenths, lang), goal_word_text(settings, word));
        g.sentence = trf(
            settings,
            "Arrivi a {goal} entro {date} {cases}, se non fai spese straordinarie.",
            "You reach {goal} by {date} {cases}, if you make no extraordinary purchase.",
            &[("goal", &gold_words(g.goal, lang)), ("date", &day_in(settings, g.deadline, "il")), ("cases", &cases_words(odds.tenths, lang))],
        );
        if let Some((l, o)) = lever {
            g.lever = Some(l.as_str().into());
            g.lever_tenths = Some(o.tenths);
            g.lever_text = Some(trf(settings, "Conta di più: {lever} ({odds}).", "What counts most: {lever} ({odds}).", &[("lever", &lever_text(settings, l)), ("odds", &tenths_words(o.tenths, lang))]));
        }
        g.notes.clear();
        // A plan's value clearly falling, its trend not in the odds: in a
        // market that keeps falling the odds come out too high (on the
        // simulated players, a halving a week made them so).
        if let Some(falling) = trend.filter(|x| !odds.trend_used && x.slope < 0.0 && x.slope.abs() >= 2.0 * x.se) {
            g.notes.push(trf(settings, "Il valore del piano scende da {days} giorni: se continua, queste probabilità sono ottimiste.", "The plan's value has been falling for {days} days: if it goes on, these odds are optimistic.", &[("days", &falling.days)]));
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
            g.notes.push(trf(settings, "Pochi giorni giocati ({played_days}): i giorni a venire poggiano anche sul piano di oggi.", "Few days played ({played_days}): the days ahead also rest on today's plan.", &[("played_days", &odds.played_days)]));
        }
        if g.goal_one_off > 0 {
            g.notes.push(trf(settings, "Spese straordinarie lasciate fuori dal ritmo: {gold}.", "Extraordinary spending left out of the pace: {gold}.", &[("gold", &gold_words(g.goal_one_off, lang))]));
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

// ---------------------------------------------------- goals of other kinds

/// A non-gold goal as kept: a profession of a character at 300, by a date.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct GoalTarget {
    /// `profession`.
    pub kind: String,
    pub character_id: String,
    /// The profession's key (`enchanting` …).
    pub profession: String,
    pub deadline: Timestamp,
}

/// A goal the player can pick: the gold goal (its amount and date chosen
/// in the form), or a profession of a character at 300, with the gold its
/// path derives at today's prices.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct GoalChoice {
    /// `gold` or `profession`.
    pub kind: String,
    pub character_id: String,
    pub character: String,
    pub profession: String,
    pub profession_name: String,
    pub skill: u32,
    pub target: u32,
    /// The gold to have for the next stretch and for the whole path (none
    /// when the path has no prices yet).
    pub next_gold: Option<Copper>,
    pub whole_gold: Option<Copper>,
    /// "Liraen (demo) · Incantamento 213 → 300".
    pub label: String,
}

/// A phase of a goal, in order: `sell` (something held, first), `earn`
/// (the gold the next stretch lacks, with its chance and date), `buy`,
/// `craft`, `rank`, `level` (a level the next rank asks), `rest` (the
/// stretches after), `stop` (where the path ends for want of a recipe or a
/// price).
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct GoalPhase {
    pub kind: String,
    pub title: String,
    pub detail: String,
    /// The gold of the phase: what it brings (sell), what is to earn,
    /// what is to spend (buy, rank, rest); 0 when none.
    pub gold: Copper,
    pub from: u32,
    pub to: u32,
    /// It can be done now: a purchase it holds is within what can be spent.
    pub now: bool,
    /// The earning phase's chance by the date, in tenths, its word and
    /// its dates of arrival (P10, median, P90).
    pub tenths: Option<u8>,
    pub word: Option<String>,
    pub eta_p10: Option<Timestamp>,
    pub eta_p50: Option<Timestamp>,
    pub eta_p90: Option<Timestamp>,
    /// What a rank's requirement rests on (`guides`, `original`, `game`).
    pub basis: String,
}

/// A goal of a kind other than gold, with its derived gold and its phases.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct GoalPlan {
    pub kind: String,
    pub character_id: String,
    pub character: String,
    pub profession: String,
    pub profession_name: String,
    pub skill: u32,
    pub target: u32,
    /// Where the path arrives (the target, or where it stops).
    pub reach: u32,
    pub deadline: Timestamp,
    /// The derived gold: what the next stretch asks (to keep aside), and
    /// the whole path.
    pub derived_gold: Copper,
    pub whole_gold: Copper,
    /// The capital rule on the next stretch: the character's gold, the
    /// reserve, what can be spent, what is missing, the gold to have, and
    /// the verdict (`ok`, `sell_first`, `short`; `reached`, `no_path`).
    pub money: Copper,
    pub reserve: Copper,
    pub spendable: Copper,
    pub missing: Copper,
    pub to_have: Copper,
    pub verdict: String,
    /// The share of the gold kept in reserve.
    pub reserve_share: f64,
    /// "Incantamento 213 → 300: prossimo tratto 12g", and a sentence.
    pub headline: String,
    pub sentence: String,
    pub phases: Vec<GoalPhase>,
    pub notes: Vec<String>,
    /// The earning phase as a gold goal: the account's gold plus what is
    /// to earn, by the date, with its odds (none when nothing is to earn).
    pub earn: Option<GoldGoal>,
}

/// "Incantamento", "Enchanting".
fn profession_words(settings: &Settings, slug: &str) -> String {
    crate::leveling::profession_name(settings, slug)
}

fn rank_words(settings: &Settings, key: &str) -> String {
    match key {
        "apprentice" => tr(settings, "Apprendista", "Apprentice"),
        "journeyman" => tr(settings, "Lavorante", "Journeyman"),
        "expert" => tr(settings, "Esperto", "Expert"),
        "artisan" => tr(settings, "Artigiano", "Artisan"),
        other => other.to_string(),
    }
}

impl Engine {
    /// The goal of a kind other than gold, when one is kept.
    pub fn goal_target(&self) -> Result<Option<GoalTarget>> {
        Ok(self.db().setting(TARGET_KEY)?.and_then(|j| serde_json::from_str::<GoalTarget>(&j).ok()).filter(|t| t.kind == "profession"))
    }

    /// Sets the goal to a profession of a character at 300 by `deadline`
    /// (the end of the chosen day): a choice, the gold it asks derived
    /// from the path. It replaces the gold goal (one goal at a time).
    pub fn set_profession_goal(&self, character_id: &str, profession: &str, deadline: Timestamp) -> Result<()> {
        let slug = crate::leveling::profession_slug(profession).ok_or_else(|| crate::EngineError::Invalid(format!("no path for the profession {profession}")))?;
        let has = self.db().characters()?.into_iter().any(|c| c.id == character_id && c.professions.iter().any(|p| crate::leveling::profession_slug(&p.name) == Some(slug)));
        if !has {
            return Err(crate::EngineError::Invalid("the character does not have this profession".into()));
        }
        if deadline <= 0 {
            return Err(crate::EngineError::Invalid("a goal needs a date".into()));
        }
        self.set_goal(None, None)?;
        let target = GoalTarget { kind: "profession".into(), character_id: character_id.to_string(), profession: slug.to_string(), deadline };
        let json = serde_json::to_string(&target).map_err(|e| crate::EngineError::Invalid(e.to_string()))?;
        self.db().set_setting(TARGET_KEY, &json)?;
        Ok(())
    }

    /// The goals the player can pick: the gold goal, and each profession of
    /// a character not at 300 yet that has a path, with the gold the path
    /// derives.
    pub fn goal_choices(&self) -> Result<Vec<GoalChoice>> {
        let settings = self.settings()?;
        let mut out = vec![GoalChoice { kind: "gold".into(), label: tr(&settings, "Oro", "Gold"), ..Default::default() }];
        let characters = self.db().characters()?;
        for c in &characters {
            let market = c.home_market().unwrap_or_else(|| settings.market());
            for p in &c.professions {
                let Some(slug) = crate::leveling::profession_slug(&p.name) else { continue };
                if p.rank >= capital_core::leveling::MAX_SKILL || out.iter().any(|o| o.character_id == c.id && o.profession == slug) {
                    continue;
                }
                let view = self.leveling(&market, Some(&c.id), slug, None)?;
                let next = view.as_ref().and_then(|v| crate::leveling::stretches(v).first().map(|s| s.gold));
                let name = profession_words(&settings, slug);
                out.push(GoalChoice {
                    kind: "profession".into(),
                    character_id: c.id.clone(),
                    character: c.name.clone(),
                    profession: slug.to_string(),
                    profession_name: name.clone(),
                    skill: p.rank,
                    target: capital_core::leveling::MAX_SKILL,
                    next_gold: next,
                    whole_gold: view.as_ref().filter(|v| !v.steps.is_empty()).map(|v| v.keep_aside),
                    label: format!("{} · {} {} → {}", c.name, name, p.rank, capital_core::leveling::MAX_SKILL),
                });
            }
        }
        Ok(out)
    }

    /// The goal of a kind other than gold with its phases, when one is kept
    /// (`None`: the goal is gold, or there is none).
    pub fn goal_plan(&self, now: Timestamp) -> Result<Option<GoalPlan>> {
        let Some(target) = self.goal_target()? else { return Ok(None) };
        let settings = self.settings()?;
        let t = |a: &str, b: &str| tr(&settings, a, b);
        let Some(c) = self.db().characters()?.into_iter().find(|c| c.id == target.character_id) else { return Ok(None) };
        let slug = target.profession.as_str();
        let skill = c.professions.iter().find(|p| crate::leveling::profession_slug(&p.name) == Some(slug)).map(|p| p.rank).unwrap_or(0);
        let name = profession_words(&settings, slug);
        let max = capital_core::leveling::MAX_SKILL;
        let mut plan = GoalPlan {
            kind: "profession".into(),
            character_id: c.id.clone(),
            character: c.name.clone(),
            profession: slug.to_string(),
            profession_name: name.clone(),
            skill,
            target: max,
            reach: skill,
            deadline: target.deadline,
            money: c.money.max(0),
            ..Default::default()
        };
        plan.headline = format!("{name} {skill} → {max}");
        if skill >= max {
            plan.verdict = "reached".into();
            plan.sentence = trf(&settings, "Ci sei già: {name} {skill}.", "You are there already: {name} {skill}.", &[("name", &name), ("skill", &skill)]);
            return Ok(Some(plan));
        }
        let market = c.home_market().unwrap_or_else(|| settings.market());
        let Some(view) = self.leveling(&market, Some(&c.id), slug, None)? else {
            plan.verdict = "no_path".into();
            plan.sentence = t(
                "Il percorso non si può calcolare: mancano i prezzi della casa d'aste o le ricette della professione.",
                "The path cannot be worked out: the auction house's prices or the profession's recipes are missing.",
            );
            return Ok(Some(plan));
        };
        plan.reach = view.to;
        plan.whole_gold = view.keep_aside;
        let stretches = crate::leveling::stretches(&view);
        let share = if settings.planner_reserve.is_finite() { settings.planner_reserve.clamp(0.0, 0.95) } else { capital_core::leveling::RESERVE };
        plan.reserve_share = share;
        let Some(next) = stretches.first().cloned() else {
            plan.verdict = "no_path".into();
            plan.sentence = if view.stop.is_empty() { t("Nessun passo del percorso da qui.", "No step of the path from here.") } else { view.stop.clone() };
            self.stop_phases(&mut plan, &view, &settings);
            return Ok(Some(plan));
        };
        plan.derived_gold = next.gold;
        plan.headline = trf(&settings, "{name} {skill} → {max}: prossimo tratto {coins}", "{name} {skill} → {max}: next stretch {coins}", &[("name", &name), ("skill", &skill), ("max", &max), ("coins", &crate::analysis::coins(&settings.language, next.gold))]);
        // What the character holds that its profession makes, to sell first.
        let sell = if next.gold > 0 { self.sell_first(&market, &c, slug, &view, now)? } else { None };
        let cap = capital_core::leveling::capital(
            &capital_core::leveling::CapitalInput { need: next.gold, money: c.money, base: None, spent: 0, sell: sell.is_some(), tool: false },
            share,
        );
        let (spendable, short) = match &cap {
            Some(k) => {
                plan.reserve = k.reserve;
                plan.spendable = k.spendable;
                plan.missing = k.missing;
                plan.to_have = k.to_have;
                plan.verdict = k.verdict.as_str().into();
                (k.spendable, k.short)
            }
            None => {
                plan.verdict = "ok".into();
                plan.spendable = (c.money.max(0) - capital_core::leveling::reserve_of(c.money, share)).max(0);
                plan.reserve = capital_core::leveling::reserve_of(c.money, share);
                (plan.spendable, false)
            }
        };
        let coins = crate::analysis::coins;
        plan.sentence = if short {
            trf(&settings, "Con {money} ne puoi spendere {spendable} ({reserve} restano da parte): per il tratto fino a {to} ne mancano {missing}. Prima guadagni, poi compri e sali.", "With {money} you can spend {spendable} ({reserve} stay aside): {missing} short of the stretch to {to}. First earn, then buy and level.", &[("money", &coins(&settings.language, plan.money)), ("spendable", &coins(&settings.language, spendable)), ("reserve", &coins(&settings.language, plan.reserve)), ("missing", &coins(&settings.language, plan.missing)), ("to", &next.to)])
        } else {
            trf(&settings, "Con {money} ne puoi spendere {spendable} ({reserve} restano da parte): il tratto fino a {to} si paga ora.", "With {money} you can spend {spendable} ({reserve} stay aside): the stretch to {to} is paid now.", &[("money", &coins(&settings.language, plan.money)), ("spendable", &coins(&settings.language, spendable)), ("reserve", &coins(&settings.language, plan.reserve)), ("to", &next.to)])
        };
        if short {
            if let Some((what, value)) = &sell {
                plan.phases.push(GoalPhase {
                    kind: "sell".into(),
                    title: trf(&settings, "Vendi prima {what}", "Sell first {what}", &[("what", &what)]),
                    detail: trf(&settings, "Circa {value}: conta per la fase di guadagno, ai prezzi di oggi.", "About {value}: it counts toward the earning phase, at today's prices.", &[("value", &coins(&settings.language, *value))]),
                    gold: *value,
                    now: true,
                    ..Default::default()
                });
            }
            let earn = self.earn_phase(&mut plan, &next, now, &settings)?;
            plan.phases.push(earn);
        }
        // The stretch: its purchase, then its crafts (a rank first when it
        // opens the stretch).
        let paid_now = !short;
        let first_rank = next.steps.first().map(|i| &view.steps[*i]).filter(|s| s.kind == "rank");
        if let Some(r) = first_rank {
            plan.phases.push(rank_phase(r, &settings, paid_now && r.fee_known && r.fee + r.extra_cost <= spendable));
        }
        let buy = next.gold - first_rank.map_or(0, |r| r.fee + r.extra_cost);
        if buy > 0 {
            plan.phases.push(GoalPhase {
                kind: "buy".into(),
                title: trf(&settings, "Compra per {buy}", "Buy for {buy}", &[("buy", &coins(&settings.language, buy))]),
                detail: {
                    let mut d = trf(&settings, "Materiali e ricette del tratto {from}–{to}, con le creazioni che bastano 19 volte su 20; quello che avanza si rivende.", "Materials and recipes of the stretch {from}–{to}, with the crafts that are enough 19 times in 20; what is left over can be sold again.", &[("from", &next.from), ("to", &next.to)]);
                    if short {
                        d.push(' ');
                        d.push_str(&t("Dopo la fase di guadagno.", "After the earning phase."));
                    }
                    d
                },
                gold: buy,
                from: next.from,
                to: next.to,
                now: paid_now && buy <= spendable,
                ..Default::default()
            });
        }
        if next.crafts > 0 {
            plan.phases.push(GoalPhase {
                kind: "craft".into(),
                title: trf(&settings, "Sali da {from} a {to}", "Level from {from} to {to}", &[("from", &next.from), ("to", &next.to)]),
                detail: if next.net > 0 {
                    trf(&settings, "Circa {crafts} creazioni; costo netto {net} (quello che rivendi è già tolto).", "About {crafts} crafts; net cost {net} (what you sell back is taken off).", &[("crafts", &next.crafts), ("net", &coins(&settings.language, next.net))])
                } else {
                    trf(&settings, "Circa {crafts} creazioni; si ripaga rivendendo i prodotti.", "About {crafts} crafts; it pays for itself selling the products.", &[("crafts", &next.crafts)])
                },
                from: next.from,
                to: next.to,
                now: paid_now,
                ..Default::default()
            });
        }
        if next.fee_unknown {
            plan.notes.push(t(
                "Il prezzo dell'istruttore per il rango non è ancora noto e non è nella cifra: apri l'istruttore con l'addon e lo leggo.",
                "The trainer's price of the rank is not known yet and is not in the figure: open the trainer with the addon and it is read.",
            ));
        }
        // After the stretch: the next rank, then the rest in one figure.
        let mut rest = stretches.iter().skip(1);
        if let Some(after) = rest.next() {
            if let Some(r) = after.steps.first().map(|i| &view.steps[*i]).filter(|s| s.kind == "rank") {
                plan.phases.push(rank_phase(r, &settings, false));
            }
            let more: Copper = std::iter::once(after).chain(rest).map(|s| s.gold).sum::<Copper>() - after.steps.first().map(|i| &view.steps[*i]).filter(|s| s.kind == "rank").map_or(0, |r| r.fee + r.extra_cost);
            let end = stretches.last().map_or(after.to, |s| s.to);
            if more > 0 {
                plan.phases.push(GoalPhase {
                    kind: "rest".into(),
                    title: trf(&settings, "Poi fino a {end}: {more}", "Then to {end}: {more}", &[("end", &end), ("more", &coins(&settings.language, more))]),
                    detail: t("Il resto del percorso ai prezzi di oggi, da finanziare tratto per tratto.", "The rest of the path at today's prices, funded one stretch at a time."),
                    gold: more,
                    from: after.from,
                    to: end,
                    ..Default::default()
                });
            }
        }
        self.stop_phases(&mut plan, &view, &settings);
        plan.notes.push(t(
            "L'obiettivo in oro viene dal percorso ai prezzi di oggi: si ricalcola a ogni sincronizzazione.",
            "The gold target comes from the path at today's prices: it is worked out again at every sync.",
        ));
        // No chance of the whole goal yet: said plainly where the card
        // speaks, with the earning phase's date when there is one.
        if !PATH_ODDS_IN_USE {
            let earn_date = plan.phases.iter().any(|ph| ph.kind == "earn" && ph.eta_p50.is_some());
            plan.sentence.push(' ');
            plan.sentence.push_str(&path_odds_words(&settings, max, earn_date));
        }
        Ok(Some(plan))
    }

    /// The phase of a level the path stops at (its requirement and what it
    /// rests on), or of a stretch no recipe can take.
    fn stop_phases(&self, plan: &mut GoalPlan, view: &crate::leveling::LevelingView, settings: &Settings) {
        let t = |a: &str, b: &str| tr(settings, a, b);
        if !view.stop_rank.is_empty() {
            let rank = rank_words(settings, &view.stop_rank);
            let basis = crate::leveling::requirement_basis(settings, &view.stop_basis);
            plan.phases.push(GoalPhase {
                kind: "level".into(),
                title: trf(settings, "{rank}: serve il livello {stop_level}", "{rank}: level {stop_level} needed", &[("rank", &rank), ("stop_level", &view.stop_level)]),
                detail: if basis.is_some() && !view.stop.is_empty() { view.stop.clone() } else { format!("{}{}", view.stop, basis.map(|b| format!(" {}{b}.", t("Il requisito: ", "The requirement: "))).unwrap_or_default()) },
                from: view.to,
                to: view.to,
                basis: view.stop_basis.clone(),
                ..Default::default()
            });
        } else if !view.stop.is_empty() {
            plan.phases.push(GoalPhase { kind: "stop".into(), title: trf(settings, "Il percorso si ferma a {to}", "The path stops at {to}", &[("to", &view.to)]), detail: view.stop.clone(), from: view.to, to: view.to, ..Default::default() });
        }
    }

    /// The earning phase of a stretch the gold less the reserve does not
    /// pay: the gold to earn for a plan made then to pay it with its
    /// reserve kept, with the gold goal's odds of earning it by the date.
    fn earn_phase(&self, plan: &mut GoalPlan, next: &crate::leveling::Stretch, now: Timestamp, settings: &Settings) -> Result<GoalPhase> {
        let t = |a: &str, b: &str| tr(settings, a, b);
        let coins = crate::analysis::coins;
        let to_earn = (plan.to_have - plan.money).max(0);
        let current = self.gold_history(now - 7 * DAY, now, 200)?.last().map(|p| p.1).unwrap_or(plan.money);
        let g = self.gold_goal(current + to_earn, plan.deadline, now)?;
        let pct = (plan.reserve_share * 100.0).round() as u32;
        let mut detail = trf(settings, "Il tratto fino a {to} chiede {gold} e la riserva resta il {pct}% dell'oro: lo paghi con {to_have} in tasca (ne hai {money}). Il piano di Oggi è la fase di guadagno.", "The stretch to {to} asks {gold} and the reserve stays {pct}% of the gold: you pay it with {to_have} on hand (you have {money}). Today's plan is the earning phase.", &[("to", &next.to), ("gold", &coins(&settings.language, next.gold)), ("pct", &pct), ("to_have", &coins(&settings.language, plan.to_have)), ("money", &coins(&settings.language, plan.money))]);
        let mut phase = GoalPhase { kind: "earn".into(), title: trf(settings, "Guadagna {to_earn}", "Earn {to_earn}", &[("to_earn", &coins(&settings.language, to_earn))]), gold: to_earn, now: true, ..Default::default() };
        match g.odds.as_str() {
            "odds" => {
                let tenths = g.reach_tenths.unwrap_or(0);
                phase.tenths = Some(tenths);
                phase.word = g.reach_word.clone();
                phase.eta_p10 = g.eta_p10;
                phase.eta_p50 = g.eta_p50;
                phase.eta_p90 = g.eta_p90;
                detail.push(' ');
                detail.push_str(&trf(
                    settings,
                    "Ci arrivi entro {date} {cases}, se non fai spese straordinarie.",
                    "You get there by {date} {cases}, if you make no extraordinary purchase.",
                    &[("date", &day_in(settings, plan.deadline, "il")), ("cases", &cases_words(tenths, &settings.language))],
                ));
                if let Some(d) = g.eta_p50 {
                    detail.push(' ');
                    detail.push_str(&trf(settings, "La data più probabile: {date}.", "Most likely date: {date}.", &[("date", &day_in(settings, d, "il"))]));
                }
            }
            "past" => {
                detail.push(' ');
                detail.push_str(&t("La data dell'obiettivo è passata: scegline un'altra per sapere quando ci arrivi.", "The goal's date has passed: choose another to know when you get there."));
            }
            _ if !g.sentence.is_empty() => {
                detail.push(' ');
                detail.push_str(&g.sentence);
            }
            _ => {}
        }
        if !g.need_text.is_empty() {
            detail.push(' ');
            detail.push_str(&g.need_text);
        }
        phase.detail = detail;
        plan.earn = Some(g);
        Ok(phase)
    }

    /// What the character holds that its profession makes (the path's
    /// products and those of the recipes of the profession), not a
    /// material the path uses, worth selling: the one that fetches the
    /// most, in words ("7 × Elixir (demo) all'asta"), with what it fetches.
    fn sell_first(&self, market: &capital_core::market::MarketKey, c: &capital_core::character::Character, slug: &str, view: &crate::leveling::LevelingView, now: Timestamp) -> Result<Option<(String, Copper)>> {
        let settings = self.settings()?;
        let mut made: std::collections::HashSet<u32> = view.steps.iter().filter(|s| s.product_id > 0).map(|s| s.product_id).collect();
        made.extend(self.db().skill_recipes(Some(slug))?.into_iter().filter(|r| r.product_id > 0).map(|r| r.product_id));
        let used: std::collections::HashSet<u32> = view.steps.iter().flat_map(|s| s.reagents.iter().map(|r| r.item_id)).collect();
        let best = self
            .stock_advice(market, now)?
            .into_iter()
            .filter(|a| made.contains(&a.item_id) && !used.contains(&a.item_id) && matches!(a.action.as_str(), "sell" | "vendor") && a.value > 0)
            .filter(|a| a.holders.iter().any(|h| h.character == c.name))
            .max_by_key(|a| a.value);
        Ok(best.map(|a| {
            let place = if a.action == "vendor" { tr(&settings, "dal mercante", "to a merchant") } else { tr(&settings, "all'asta", "at auction") };
            (format!("{} × {} {place}", a.quantity, a.name), a.value)
        }))
    }
}

/// A rank of the path as a phase: what it asks (level, skill, the trainer's
/// fee or the book's price) and what that rests on.
fn rank_phase(r: &crate::leveling::LevelingStep, settings: &Settings, now: bool) -> GoalPhase {
    let gold = r.fee + r.extra_cost;
    let basis = crate::leveling::requirement_basis(settings, &r.basis);
    let mut title = if r.level > 1 {
        trf(settings, "{title}: dal livello {level}, da abilità {from_skill}", "{title}: from level {level}, from skill {from_skill}", &[("title", &r.title), ("level", &r.level), ("from_skill", &r.from_skill)])
    } else {
        r.title.clone()
    };
    if let Some(b) = &basis {
        title.push_str(&format!(" ({b})"));
    }
    GoalPhase { kind: "rank".into(), title, detail: r.lines.iter().skip(1).cloned().collect::<Vec<_>>().join(" "), gold, from: r.from, to: r.to, now, basis: r.basis.clone(), ..Default::default() }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn words_of_the_goal() {
        assert_eq!(gold_words(10_000_000, "it"), "1.000 g");
        assert_eq!(gold_words(10_000_000, "en"), "1,000g");
        assert_eq!(gold_words(310_000, "en"), "31g");
        // 23:59 local of 24 December, in Europe and in America.
        assert_eq!(day_words(1_798_153_140, "it"), "24 dicembre");
        assert_eq!(day_words(1_798_185_540, "en"), "24 December");
        assert_eq!(tenths_words(7, "it"), "7 su 10");
        assert_eq!(tenths_words(10, "en"), "more than 9 in 10");
        assert_eq!(tenths_words(0, "it"), "meno di 1 su 10");
        assert_eq!(cases_words(7, "it"), "in circa 7 casi su 10");
        // The article before 8 and 11.
        assert_eq!(day_with_article(1_798_153_140, "il"), "il 24 dicembre");
        assert_eq!(day_with_article(1_798_153_140 - 13 * DAY, "il"), "l'11 dicembre");
        assert_eq!(day_with_article(1_798_153_140 - 16 * DAY, "del"), "dell'8 dicembre");
        assert_eq!(day_with_article(1_798_153_140 - 13 * DAY, "Il"), "L'11 dicembre");
    }

    /// The addon's capital rule answers the same cases (fixtures/parity.lua's
    /// `capital`; the addon's side: addon/tests/test_leveling.lua).
    #[test]
    fn the_capital_rule_answers_the_shared_cases_as_the_addon_does() {
        use capital_core::leveling::{capital, CapitalInput};
        let file = capital_savedvars::lua::parse_file(include_str!("../../../fixtures/parity.lua")).unwrap();
        let parity = file.get("Parity").and_then(|v| v.as_table()).unwrap();
        let cases: Vec<_> = parity.get("capital").and_then(|v| v.as_table()).unwrap().entries.values().filter_map(|v| v.as_table()).cloned().collect();
        assert!(cases.len() >= 8);
        let int = |t: &capital_savedvars::lua::LuaTable, k: &str| t.get(k).and_then(|v| v.as_i64());
        let flag = |t: &capital_savedvars::lua::LuaTable, k: &str| t.get(k).and_then(|v| v.as_bool()).unwrap_or(false);
        for c in &cases {
            let input = CapitalInput { need: int(c, "need").unwrap(), money: int(c, "money").unwrap(), base: int(c, "base"), spent: int(c, "spent").unwrap_or(0), sell: flag(c, "sell"), tool: flag(c, "tool") };
            let got = capital(&input, c.get("share").and_then(|v| v.as_f64()).unwrap_or(f64::NAN));
            let Some(want) = c.get("expect").and_then(|v| v.as_table()) else {
                assert!(got.is_none(), "{c:?}");
                continue;
            };
            let got = got.unwrap_or_else(|| panic!("{c:?}"));
            assert_eq!(
                (got.reserve, got.spendable, got.short, got.below, got.missing, got.to_have, got.verdict.as_str()),
                (
                    int(want, "reserve").unwrap(),
                    int(want, "spendable").unwrap(),
                    flag(want, "short"),
                    flag(want, "below"),
                    int(want, "missing").unwrap(),
                    int(want, "to_have").unwrap(),
                    want.get("verdict").and_then(|v| v.as_str()).unwrap()
                ),
                "{c:?}"
            );
        }
    }

    use std::sync::Arc;

    use capital_core::character::ProfessionSkill;
    use capital_core::leveling::SkillRecipe;
    use capital_core::recipe::Reagent;
    use capital_sources::http::MockClient;

    const NOW: i64 = 1_796_400_000;

    /// The demo with an enchanter of 213 who has 3g and level 30, its two
    /// enchantments of the demo's essences: the owner's own case.
    fn poor_enchanter() -> Engine {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        e.seed_demo(NOW).unwrap();
        let mut s = e.settings().unwrap();
        s.language = "it".into();
        e.save_settings(&s).unwrap();
        let mut recipes = e.db().skill_recipes(None).unwrap();
        let enchantment = |id: u32, name: &str, reagents: Vec<Reagent>, yellow: u32, grey: u32| SkillRecipe {
            spell_id: id,
            recipe_id: None,
            name: name.into(),
            profession: "enchanting".into(),
            product_id: 0,
            yield_min: 1,
            yield_max: 1,
            reagents,
            taught_by: Vec::new(),
            learn: None,
            yellow,
            grey,
            cooldown_secs: None,
        };
        recipes.push(enchantment(990_201, "Enchant Bracer - Glow (demo)", vec![Reagent { item_id: 900_010, quantity: 1 }], 215, 240));
        recipes.push(enchantment(990_202, "Enchant Cloak - Dusk (demo)", vec![Reagent { item_id: 900_010, quantity: 2 }, Reagent { item_id: 900_003, quantity: 1 }], 245, 270));
        e.db().replace_skill_recipes(&recipes, NOW).unwrap();
        let mut c = e.db().characters().unwrap().into_iter().find(|c| c.id == "demo-liraen").unwrap();
        c.money = 30_000;
        c.level = 30;
        c.professions.push(ProfessionSkill { name: "Enchanting".into(), rank: 213, max_rank: 225, not_levelled: false });
        c.known_recipes.push(990_201);
        e.db().upsert_character(&c).unwrap();
        e
    }

    #[test]
    fn a_profession_goal_derives_its_gold_and_is_funded_in_stages() {
        let e = poor_enchanter();
        // The choices: gold, and each profession not at 300 with the gold
        // its path derives.
        let choices = e.goal_choices().unwrap();
        assert_eq!(choices[0].kind, "gold");
        let ench = choices.iter().find(|c| c.profession == "enchanting").expect("a choice");
        assert_eq!((ench.skill, ench.target, ench.label.as_str()), (213, 300, "Liraen (demo) · Incantamento 213 → 300"));
        assert!(ench.next_gold.is_some_and(|g| g > 0), "{ench:?}");
        e.set_profession_goal("demo-liraen", "Incantamento", NOW + 14 * DAY).unwrap();
        assert!(e.settings().unwrap().goal_gold.is_none() && e.goal(NOW).unwrap().is_none(), "one goal at a time");
        let p = e.goal_plan(NOW).unwrap().expect("a plan");
        // 3g, a quarter kept: 2g 25s to spend, the stretch to 225 asks more.
        assert_eq!((p.money, p.reserve, p.spendable), (30_000, 7_500, 22_500));
        assert_eq!(p.derived_gold, ench.next_gold.unwrap());
        assert!(p.derived_gold > p.spendable && p.missing == p.derived_gold - p.spendable && p.verdict == "short", "{p:?}");
        assert!(p.to_have - capital_core::leveling::reserve_of(p.to_have, 0.25) >= p.derived_gold);
        assert!(p.sentence.contains("ne mancano") && p.headline.starts_with("Incantamento 213 → 300: prossimo tratto "), "{} / {}", p.headline, p.sentence);
        // First the earning phase, with its chance and its date.
        let earn = &p.phases[0];
        assert_eq!(earn.kind, "earn", "{:?}", p.phases);
        assert_eq!(earn.gold, p.to_have - p.money);
        assert!(earn.tenths.is_some() && earn.eta_p50.is_some(), "{earn:?}");
        assert!(earn.detail.contains(" casi su 10") && earn.detail.contains("se non fai spese straordinarie") && earn.detail.contains("la riserva resta il 25% dell'oro"), "{}", earn.detail);
        // No step said to be doable now costs more than what can be spent.
        for ph in p.phases.iter().filter(|ph| matches!(ph.kind.as_str(), "buy" | "craft" | "rank" | "rest")) {
            assert!(!ph.now || ph.gold <= p.spendable, "{ph:?}");
        }
        let buy = p.phases.iter().find(|ph| ph.kind == "buy").expect("the purchase");
        assert!(!buy.now && buy.gold == p.derived_gold && buy.detail.contains("Dopo la fase di guadagno"), "{buy:?}");
        let craft = p.phases.iter().find(|ph| ph.kind == "craft").expect("the crafts");
        assert_eq!((craft.from, craft.to, craft.now), (213, 225, false));
        // Artisan asks level 35: what Forever guides report, said so.
        let level = p.phases.iter().find(|ph| ph.kind == "level").expect("the level");
        assert!(level.title.contains("Artigiano") && level.title.contains("35") && level.basis == "guides", "{level:?}");
        assert!(level.detail.contains("da guide, non verificato"), "{}", level.detail);
        // Its chance of 300 by the date: not validated yet, said plainly on
        // the card, with the earning phase's date beside it.
        assert!(p.sentence.ends_with(" La probabilità di arrivare a 300 per la data non è ancora validata: c'è la data più probabile della fase di guadagno."), "{}", p.sentence);
        assert!(earn.detail.contains("La data più probabile: "), "{}", earn.detail);
        // Rich enough: the stretch is paid now, no earning phase.
        let mut c = e.db().characters().unwrap().into_iter().find(|c| c.id == "demo-liraen").unwrap();
        c.money = 10_000_000;
        e.db().upsert_character(&c).unwrap();
        let rich = e.goal_plan(NOW).unwrap().unwrap();
        assert_eq!(rich.verdict, "ok");
        assert!(rich.phases.iter().all(|ph| ph.kind != "earn") && rich.phases.iter().any(|ph| ph.kind == "buy" && ph.now), "{:?}", rich.phases);
        // No earning phase: no date to point to, the chance still not given.
        assert!(rich.sentence.ends_with("si paga ora. La probabilità di arrivare a 300 per la data non è ancora validata."), "{}", rich.sentence);
        let en = Settings { language: "en".into(), ..Default::default() };
        assert_eq!(path_odds_words(&en, 300, true), "The chance of reaching 300 by the date is not validated yet: there is the earning phase's most likely date.");
        // A gold goal set ends it.
        e.set_goal(Some(20_000_000), Some(NOW + 10 * DAY)).unwrap();
        assert!(e.goal_plan(NOW).unwrap().is_none() && e.goal_target().unwrap().is_none());
    }
}
