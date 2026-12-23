//! The gold goal from nothing ([`capital_core::ladder`]): a character's
//! target from the presets (or the next round amount above its gold), a
//! deadline from the presets, a time chip; the plan in play time and gold
//! up the capital ladder, the odds by date before starting, the lever that
//! moves them most, the next steps, and the sessions checked against the
//! plan. docs/GOAL.md says it in plain words.
//!
//! What the activities are made of, here:
//!
//! * **The spots the character farmed** ([`Engine::farm_index`]'s
//!   `farmed`), wherever they are, by what its own sessions there made at
//!   its faction's auction house. No other spot ever counts in the odds:
//!   nothing farmed yet, no odds, and the plan measures first. A spot of
//!   the farm list that may make more is an offer beside them.
//! * **The herbs and veins of a gathering skill it lacks**, for the lever,
//!   at the account's gathering pace.
//! * **What the bags hold**: the junk a merchant buys (one trip).
//! * **The rungs that need gold**: Today's plan worked out as if the
//!   character had the goal's gold ([`Engine::today_at`]): its crafts,
//!   merchant resales, bargains, trades, gear to disenchant and sales from
//!   stock, each with the house's demand already in its quantity, its
//!   minutes (the addon's hand-measured ones for a trip it does not time),
//!   the gold it ties up and the days its gold takes to come back.
//! * **The sessions**: when no spot is measured, the real gold an hour of
//!   the sessions checked.
//!
//! The goal is kept per character in the settings (`goal.zero.<id>`), and
//! so are the sessions checked (`goal.cp.<id>`): the addon checks each
//! session against the plan and the import brings them here. A goal set in
//! the app reaches the game through the addon's data (AppData.lua, the
//! character's `goal`), and one set in the game reaches the app at the
//! import: on both sides the newest wins, a goal cleared counting by when
//! it was cleared (`goal.off.<id>`), so neither side brings back a goal
//! the other cleared later.

use std::collections::HashMap;

use serde::{Deserialize, Serialize};

use capital_core::character::{Character, Location};
use capital_core::goal::GoalWord;
use capital_core::item::Quality;
use capital_core::ladder::{self as l, Activity, Basis, Checkpoint, Chip, LadderInput, Place, Repeat, Rung};
use capital_core::market::MarketKey;
use capital_core::money::Copper;
use capital_core::{Timestamp, DAY};

use crate::analysis::{coins, tr};
use crate::goal::{day_in, gold_words};
use crate::i18n::trf;
use crate::settings::Settings;
use crate::{Engine, Result};

/// Where a character's goal and its sessions checked are kept.
const GOAL_KEY: &str = "goal.zero.";
const CHECKPOINTS_KEY: &str = "goal.cp.";
/// The goals of a character that ended ([`l::PastGoal`]).
const PAST_KEY: &str = "goal.past.";

/// A goal's amount in words: whole gold for an amount chosen, the price as
/// it is for an item (1g 25s is not 1g).
fn target_words(item: Option<u32>, copper: Copper, lang: &str) -> String {
    if item.is_some() { coins(lang, copper) } else { gold_words(copper, lang) }
}

/// When a character's goal was cleared (in the app, or in the game and
/// imported).
const GOAL_OFF_KEY: &str = "goal.off.";
/// Days of play read for the time chips and the share of days played (the
/// addon keeps 35).
const PLAY_DAYS: i64 = 35;
/// The addon's hand-measured minutes (Home.lua H.ACTION, H.TRAVEL) for a
/// trip the player's own days do not time: the way to a merchant known
/// elsewhere, to the other auction house; a search and a purchase, a post,
/// the bags sold to a merchant, a craft's cast.
const TRAVEL_FAR: f64 = 6.0;
const TRAVEL_HOUSE: f64 = 8.0;
const BUY: f64 = 1.5;
const POST: f64 = 1.0;
const MERCHANT_SELL: f64 = 0.5;
const CAST: f64 = 0.05;

/// A character's goal as kept.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct ZeroGoalSpec {
    pub character_id: String,
    pub target: Copper,
    pub days: u32,
    pub chip: String,
    pub set_at: Timestamp,
    /// The item it is for: the target is its lowest price, which the addon
    /// follows, and `first_target` its price when chosen.
    #[serde(default)]
    pub item_id: Option<u32>,
    #[serde(default)]
    pub first_target: Option<Copper>,
    /// When its gold was there: reached from then on, though it is spent.
    #[serde(default)]
    pub reached_at: Option<Timestamp>,
}

/// A character's goal as the addon's data carry it: the goal set, or when
/// it was cleared ([module docs](self)).
#[derive(Clone, Debug, PartialEq)]
pub enum GoalExport {
    Set(ZeroGoalSpec),
    Cleared(Timestamp),
}

/// An activity of the plan, as the pages show it.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct GoalActivity {
    pub key: String,
    /// `farm`, `gather`, `fish`, `junk`, `sell`, `resale`, `craft`,
    /// `cooldown`, `flip`, `carry`, `disenchant`, `sessions`.
    pub kind: String,
    /// `zero`, `merchant`, `craft`, `trade`.
    pub rung: String,
    /// `hourly`, `daily`, `once`.
    pub repeat: String,
    /// `measured_here`, `measured_elsewhere`, `sessions`, `prices`,
    /// `unmeasured`.
    pub basis: String,
    /// Gold an hour (`None`: not measured), minutes a day at it (the
    /// house's demand, a batch), gold an hour past it.
    pub per_hour: Option<Copper>,
    pub cap_minutes: Option<f64>,
    pub after_hour: Copper,
    /// The gold an hour of it ties up, the least to start, the days its
    /// gold takes to come back, the share the market moves.
    pub capital_hour: Copper,
    pub unit_cost: Copper,
    pub cash_days: u32,
    pub market: f64,
    /// A profession the character lacks for it (the lever).
    pub needs: Option<String>,
    /// Sessions behind its pace.
    pub evidence: u32,
    /// "Farm Demo Wolf", where ("Elwynn Forest 40.0, 60.0", "a merchant"),
    /// and where its numbers come from ("your pace here (3 sessions)").
    pub what: String,
    pub location: String,
    pub source: String,
    pub item_id: u32,
}

/// A block of a day's plan.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct GoalBlock {
    pub key: String,
    pub kind: String,
    pub rung: String,
    /// Its first place (`farm`, `merchant`, `auction`, `craft`, `bank`).
    pub trip: String,
    pub minutes: f64,
    /// `None`: a block that measures.
    pub gold: Option<Copper>,
    pub capital: Copper,
    pub what: String,
    pub location: String,
    pub source: String,
}

/// A rung as it comes in on the mean path.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct GoalStage {
    pub rung: String,
    /// "No gold", "Merchants" …
    pub name: String,
    /// Days from today (0: today) and its date.
    pub day: u32,
    pub date: Timestamp,
    /// The gold that day, its best activity and its gold an hour (0: a
    /// sale made once, a day's batch: a minute's work is no hourly rate).
    pub gold: Copper,
    pub key: String,
    pub what: String,
    pub per_hour: Copper,
    /// Where it is done, where its numbers come from, and that day's plan
    /// of it: its minutes and its gold (`None`: a block that measures).
    pub location: String,
    pub source: String,
    pub minutes: f64,
    pub gold_day: Option<Copper>,
}

/// The odds by date.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct GoalOddsView {
    pub measurable: bool,
    /// The chance by the deadline, in tenths and its word.
    pub p: f64,
    pub tenths: u8,
    pub word: Option<String>,
    /// The chance by the end of each day (day 1: today), as far as the
    /// paths were followed.
    pub by_day: Vec<f64>,
    pub deadline_day: u32,
    /// The day by which it is likely (8 in 10) and the median day, with
    /// their dates (`None`: not within 120 days).
    pub likely_day: Option<u32>,
    pub likely_date: Option<Timestamp>,
    pub median_day: Option<u32>,
    pub median_date: Option<Timestamp>,
    pub paths: u32,
    /// The chance by the deadline in words, to the nearest 5 % ("35%",
    /// "under 5%", "over 95%": 500 paths say no finer figure).
    pub percent: String,
    /// The goal in one line: "100g by 13 December: 35% · likely by 19
    /// December" ("farm 10 minutes and I'll tell you the odds" before a
    /// pace is measured); the sentence beside it when there is more to say
    /// ("With this plan it is not likely even in 120 days.", said only
    /// of a plan with a spot farmed; a spot that may make more; there
    /// already, the deadline passed).
    pub headline: String,
    pub sentence: String,
}

/// What a lever does.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct GoalLeverView {
    /// `more_time`, `one_more_day`, `profession`, `no_reserve`.
    pub lever: String,
    pub profession: Option<String>,
    pub chip: Option<String>,
    pub minutes: Option<f64>,
    pub p: f64,
    pub tenths: u8,
    pub likely_day: Option<u32>,
    pub likely_date: Option<Timestamp>,
    /// "more time a day (90 min)", and the sentence with its effect.
    pub label: String,
    pub text: String,
}

/// The goal that is likely when the one chosen is not ([`l::longer`]):
/// what its button sets (the time chip kept) and its odds, as the goal
/// would show them once switched to.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct GoalLongerView {
    /// Its deadline preset and its target (the same amount, or a smaller
    /// one within a month).
    pub days: u32,
    pub target: Copper,
    pub p: f64,
    pub tenths: u8,
    pub percent: String,
    pub likely_day: Option<u32>,
    pub likely_date: Option<Timestamp>,
    /// "With more time: 100g by 18 December: 85% · likely by Friday", "A
    /// smaller goal: 50g by 3 January: 90% · likely by 20 December".
    pub text: String,
}

/// A next step: one trip.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct GoalStepView {
    pub place: String,
    pub keys: Vec<String>,
    pub minutes: f64,
    pub gold: Option<Copper>,
    pub capital: Copper,
    pub measure: bool,
    /// "Farm 30 min: Demo Wolf · Elwynn Forest 40.0, 60.0 (~2g 10s)".
    pub text: String,
}

/// A session checked.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct GoalCheckpointView {
    pub at: Timestamp,
    pub minutes: f64,
    pub gold: Copper,
    pub planned: Option<Copper>,
    pub planned_minutes: f64,
}

/// What the sessions say of the plan.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct GoalRealisationView {
    pub factor: f64,
    pub observed: Option<f64>,
    pub sessions: u32,
    pub weight: f64,
    pub pace_hour: Option<Copper>,
    pub spread: f64,
    pub time_ratio: Option<f64>,
    pub minutes: f64,
    pub text: String,
}

/// A time chip and the minutes a day it gives.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct GoalChipView {
    pub chip: String,
    pub minutes: f64,
    /// The player's own minutes (a week of play measured).
    pub measured: bool,
}

/// The amounts offered to a character with `gold`, and the next round one
/// above it: the presets it does not hold yet, and round amounts beyond
/// them until there are three with the next one (G.Amounts in the addon).
fn goal_targets(gold: Copper) -> (Vec<Copper>, Copper) {
    let next = l::next_round(gold);
    let mut out: Vec<Copper> = l::TARGETS_GOLD.iter().map(|g| g * 10_000).filter(|t| *t > gold).collect();
    let mut last = out.last().copied().unwrap_or(gold).max(next);
    while out.len() + usize::from(!out.contains(&next)) < 3 {
        last = l::next_round(last);
        out.push(last);
    }
    (out, next)
}

/// What the goal can be set to.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct GoalPresets {
    /// The character it is for (`None`: no character of the market yet)
    /// and its gold now.
    pub character_id: Option<String>,
    pub character: Option<String>,
    pub gold: Copper,
    /// The amounts it can aim for, all above its gold ([`goal_targets`]).
    pub targets: Vec<Copper>,
    /// The next round amount above the character's gold.
    pub next: Copper,
    pub deadlines: Vec<u32>,
    pub chips: Vec<GoalChipView>,
    /// The goals that ended, the newest first, and how they went against
    /// the chance given at their start ("Your goals: 3 of 4 reached; …";
    /// empty before two).
    pub past: Vec<PastGoalView>,
    pub record: String,
    /// The item that is the goal now (`None`: an amount, no goal, or one
    /// reached), so its page does not offer it again.
    pub goal_item: Option<u32>,
}

/// A goal that ended, as the pages show it.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct PastGoalView {
    pub ended_at: Timestamp,
    /// `reached`, `missed`, `dropped`.
    pub how: String,
    pub target: Copper,
    pub p: Option<f64>,
    pub item_id: Option<u32>,
    /// "100g: reached in 9 days, 7h 40m of play · at the start I said: 65%".
    pub text: String,
}

/// A character's goal from nothing with its plan, odds and next steps.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct ZeroGoalView {
    pub character_id: String,
    pub character: String,
    pub level: u32,
    pub gold: Copper,
    pub target: Copper,
    /// The goal in words: "100g", or the item it is for with its price,
    /// "Raider Shortsword (45g)"; what the price did since it was chosen
    /// (empty: nothing).
    pub name: String,
    pub item_id: Option<u32>,
    pub moved: String,
    /// When its gold was there (`None`: not yet).
    pub reached_at: Option<Timestamp>,
    pub days: u32,
    pub chip: String,
    pub set_at: Timestamp,
    pub deadline: Timestamp,
    pub days_left: u32,
    /// The chip's minutes a day, whether they are the player's own, the
    /// share of days played (`None`: a week not measured yet), the reserve.
    pub minutes: f64,
    pub minutes_measured: bool,
    pub play_share: Option<f64>,
    pub reserve: f64,
    pub activities: Vec<GoalActivity>,
    /// Today's plan, its gold and minutes.
    pub today: Vec<GoalBlock>,
    pub today_gold: Copper,
    pub today_minutes: f64,
    pub stages: Vec<GoalStage>,
    /// The gold at the end of each day on the mean path (day 1 first).
    pub projection: Vec<Copper>,
    pub mean_day: Option<u32>,
    pub odds: GoalOddsView,
    pub levers: Vec<GoalLeverView>,
    pub best_lever: Option<GoalLeverView>,
    /// When the deadline is not likely: the longer one that is, else a
    /// smaller amount within a month (`None`: neither, or it is likely).
    pub longer: Option<GoalLongerView>,
    pub steps: Vec<GoalStepView>,
    pub realisation: GoalRealisationView,
    pub checkpoints: Vec<GoalCheckpointView>,
    pub notes: Vec<String>,
}

/// What an activity shows, beside the rules' figures.
#[derive(Clone, Debug, Default)]
struct Shown {
    what: String,
    location: String,
    item_id: u32,
    name: Option<String>,
}

fn rung_name(settings: &Settings, r: Rung) -> String {
    match r {
        Rung::Zero => tr(settings, "senza oro", "no gold"),
        Rung::Merchant => tr(settings, "mercanti", "merchants"),
        Rung::Craft => tr(settings, "creazioni", "crafts"),
        Rung::Trade => tr(settings, "casa d'aste", "auction house"),
    }
}

fn basis_words(settings: &Settings, a: &Activity) -> String {
    match a.basis {
        Basis::MeasuredHere if a.evidence == 1 => tr(settings, "il tuo ritmo qui (1 sessione)", "your pace here (1 session)"),
        Basis::MeasuredHere => trf(settings, "il tuo ritmo qui ({n} sessioni)", "your pace here ({n} sessions)", &[("n", &a.evidence)]),
        Basis::MeasuredElsewhere => tr(settings, "il tuo ritmo in altri posti", "your pace on other spots"),
        Basis::Sessions => trf(settings, "le tue sessioni: {gold} l'ora", "your sessions: {gold} an hour", &[("gold", &coins(&settings.language, a.per_hour.unwrap_or(0.0).round() as Copper))]),
        Basis::Prices => tr(settings, "i prezzi della casa d'aste", "the auction house's prices"),
        Basis::Unmeasured => tr(settings, "non ancora misurato", "not measured yet"),
    }
}

/// The start of the day `d` days after today's (UTC): the end of day `d`
/// (1: today) as the dates are said.
fn end_of_day(now: Timestamp, d: u32) -> Timestamp {
    (now.div_euclid(DAY) + i64::from(d)) * DAY
}

/// A chance in words to the nearest 5 %: "35%", "under 5%", "over 95%"
/// (500 simulated paths support no finer figure).
pub(crate) fn percent_words(p: f64, lang: &str) -> String {
    let r = if p.is_finite() { (p.clamp(0.0, 1.0) * 20.0).round() as i64 * 5 } else { 0 };
    match r {
        ..=0 => crate::i18n::text(lang, "meno del 5%", "under 5%"),
        100.. => crate::i18n::text(lang, "più del 95%", "over 95%"),
        r => crate::i18n::text_with(lang, "{pct}%", "{pct}%", &[("pct", &r)]),
    }
}

/// "By" a day of the goal as the card says it, from `now`: by today, by
/// tomorrow, by its weekday two to six days ahead, else by its date ("entro
/// il 2 gennaio", "by 2 January"). `at` is a deadline or the end of a day,
/// as [`day_in`] reads it.
pub(crate) fn by_words(settings: &Settings, now: Timestamp, at: Timestamp) -> String {
    let day = (at - DAY / 2).div_euclid(DAY);
    match day - now.div_euclid(DAY) {
        ..=0 => tr(settings, "entro oggi", "by today"),
        1 => tr(settings, "entro domani", "by tomorrow"),
        2..=6 => trf(settings, "entro {day}", "by {day}", &[("day", &crate::reset_stock::weekday_name(crate::reset_stock::weekday(day * DAY), &settings.language))]),
        _ => trf(settings, &format!("entro {}", crate::goal::day_with_article(at, "il")), "by {date}", &[("date", &crate::goal::day_words(at, &settings.language))]),
    }
}

fn copper(x: f64) -> Copper {
    l::round_copper(x) as Copper
}

impl Engine {
    /// Sets a character's goal: `target` copper (the presets or the next
    /// round amount: [`Engine::goal_presets`]), `days` one of
    /// [`l::DEADLINE_DAYS`], `chip` a time chip.
    pub fn set_zero_goal(&self, character_id: &str, target: Copper, days: u32, chip: &str, now: Timestamp) -> Result<()> {
        if target <= 0 || !l::DEADLINE_DAYS.contains(&days) || Chip::parse(chip).is_none() || character_id.is_empty() {
            return Err(crate::EngineError::Invalid("goal".into()));
        }
        // The same amount chosen again (another deadline, another play
        // time): the item it is for stays.
        let old = self.zero_goal_spec(character_id)?.filter(|s| s.target == target && s.reached_at.is_none());
        let (item_id, first_target) = old.map_or((None, None), |s| (s.item_id, s.first_target));
        self.save_goal(&ZeroGoalSpec { character_id: character_id.to_string(), target, days, chip: chip.to_string(), set_at: now, item_id, first_target, reached_at: None })
    }

    fn save_goal(&self, spec: &ZeroGoalSpec) -> Result<()> {
        self.db().set_setting(&format!("{GOAL_KEY}{}", spec.character_id), &serde_json::to_string(spec).map_err(|e| crate::EngineError::Invalid(e.to_string()))?)?;
        Ok(())
    }

    /// Makes an item a character's goal ("I want this", as Want.lua W.Set):
    /// its lowest price in the house is the target, the deadline the
    /// shortest preset the plan's mean path makes with a third of room
    /// (two weeks with nothing measured), the play time the goal's before.
    /// An error, in words, without a price or with the gold there already.
    pub fn set_item_goal(&self, market: &MarketKey, character_id: Option<&str>, item_id: u32, now: Timestamp) -> Result<()> {
        let settings = self.settings()?;
        let sorry = |s: String| crate::EngineError::Invalid(s);
        let Some(c) = self.planning_character(market, character_id)? else {
            return Err(sorry(tr(&settings, "Serve un personaggio di questo mercato: entra in gioco una volta con l'addon.", "A character of this market is needed: log in once with the addon.")));
        };
        let price = {
            let db = self.db();
            crate::analysis::book_for(&db, &settings, market)?.and_then(|(_, b)| b.quote(item_id).map(|q| q.min_buyout)).filter(|p| *p > 0)
        };
        let Some(price) = price else {
            return Err(sorry(tr(&settings, "Nessuno lo vende adesso in questa casa d'aste: senza un prezzo non può essere un obiettivo.", "Nobody sells it at this auction house now: without a price it cannot be a goal.")));
        };
        if c.money >= price {
            return Err(sorry(trf(&settings, "Hai già l'oro: costa {gold}.", "You have the gold already: it costs {gold}.", &[("gold", &coins(&settings.language, price))])));
        }
        let chip = self.zero_goal_spec(&c.id)?.and_then(|s| Chip::parse(&s.chip)).unwrap_or(Chip::Usual);
        let (days, known, played, today_minutes) = self.goal_play(&c.id, now)?;
        let r = l::realisation(&self.goal_checkpoints(&c.id)?);
        let acts: Vec<Activity> = self.goal_activities(&settings, market, &c, price, &r, now)?.0.into_iter().map(|(a, _)| a).collect();
        let longest = *l::DEADLINE_DAYS.last().unwrap_or(&30);
        let days = if !l::measured(&acts) {
            14
        } else {
            let mut input = LadderInput::new(acts, c.money as f64, price as f64, longest, l::chip_minutes(chip, &days).0);
            input.on_sale = self.coming_from_auctions(&c, now)? as f64;
            input.played_today = today_minutes;
            input.play_share = l::play_share(known, played).unwrap_or(1.0);
            input.reserve = if settings.planner_reserve.is_finite() { settings.planner_reserve.clamp(0.0, 0.95) } else { 0.25 };
            input.realised = r.factor;
            input.active = self.active_share(&c.id)?;
            let mean = l::ladder(&input).mean_day;
            l::DEADLINE_DAYS.iter().copied().find(|d| mean.is_some_and(|m| f64::from(m) * 4.0 / 3.0 <= f64::from(*d))).unwrap_or(longest)
        };
        self.save_goal(&ZeroGoalSpec { character_id: c.id, target: price, days, chip: chip.as_str().into(), set_at: now, item_id: Some(item_id), first_target: None, reached_at: None })
    }

    /// The goals of a character that ended, oldest first.
    pub fn past_goals(&self, character_id: &str) -> Result<Vec<l::PastGoal>> {
        Ok(self.db().setting(&format!("{PAST_KEY}{character_id}"))?.and_then(|j| serde_json::from_str(&j).ok()).unwrap_or_default())
    }

    /// Adds goals that ended (the addon's, at the import), one per start.
    pub(crate) fn add_past_goals(&self, character_id: &str, goals: &[l::PastGoal], now: Timestamp) -> Result<()> {
        if goals.is_empty() {
            return Ok(());
        }
        let old = self.past_goals(character_id)?;
        let kept = l::keep_past(&[old.as_slice(), goals].concat(), now);
        if kept != old {
            self.db().set_setting(&format!("{PAST_KEY}{character_id}"), &serde_json::to_string(&kept).map_err(|e| crate::EngineError::Invalid(e.to_string()))?)?;
        }
        Ok(())
    }

    /// The goals that ended as the pages show them, the newest first, and
    /// how they went against the chance given at their start.
    fn past_views(&self, settings: &Settings, character_id: &str) -> Result<(Vec<PastGoalView>, String)> {
        let past = self.past_goals(character_id)?;
        let lang = settings.language.as_str();
        let names = self.item_names(&past.iter().filter_map(|g| g.item_id).collect::<Vec<_>>())?;
        let views = past
            .iter()
            .rev()
            .map(|g| {
                let price = target_words(g.item_id, g.target, lang);
                let name = g.item_id.and_then(|i| names.get(&i)).map_or(price.clone(), |n| format!("{n} ({price})"));
                let days = ((g.ended_at - g.set_at) as f64 / DAY as f64).ceil().max(1.0) as i64;
                let span = if days == 1 { tr(settings, "un giorno", "a day") } else { trf(settings, "{days} giorni", "{days} days", &[("days", &days)]) };
                let mut text = match g.how {
                    l::GoalEnd::Reached => trf(settings, "{goal}: raggiunto in {days}", "{goal}: reached in {days}", &[("goal", &name), ("days", &span)]),
                    l::GoalEnd::Missed => trf(settings, "{goal}: non raggiunto in {days} giorni", "{goal}: not reached in {days} days", &[("goal", &name), ("days", &g.days)]),
                    l::GoalEnd::Dropped => trf(settings, "{goal}: lasciato dopo {days}", "{goal}: dropped after {days}", &[("goal", &name), ("days", &span)]),
                };
                if let Some(m) = g.minutes.filter(|m| *m >= 1.0) {
                    let m = m.round() as i64;
                    let time = if m < 60 { format!("{m} min") } else { format!("{} h {} min", m / 60, m % 60) };
                    text = format!("{text}, {}", trf(settings, "{time} di gioco", "{time} of play", &[("time", &time)]));
                }
                if let Some(p) = g.p {
                    text = format!("{text} · {}", trf(settings, "all'inizio ti davo: {pct}", "at the start I said: {pct}", &[("pct", &percent_words(p, lang))]));
                }
                PastGoalView { ended_at: g.ended_at, how: g.how.as_str().into(), target: g.target, p: g.p, item_id: g.item_id, text }
            })
            .collect();
        let r = l::past_record(&past);
        let mut record = String::new();
        if r.ended >= 2 {
            record = trf(settings, "I tuoi obiettivi: {reached} raggiunti su {ended}", "Your goals: {reached} of {ended} reached", &[("reached", &r.reached), ("ended", &r.ended)]);
            if let Some(p) = r.said {
                record = format!("{record}; {}", trf(settings, "all'inizio ti davo in media: {pct}", "at the start I said, on average: {pct}", &[("pct", &percent_words(p, lang))]));
            }
            if r.dropped > 0 {
                record = format!("{record} {}", trf(settings, "({n} lasciati prima)", "({n} dropped before the end)", &[("n", &r.dropped)]));
            }
        }
        Ok((views, record))
    }

    /// No goal for the character (its sessions checked stay), from `now`:
    /// a goal of the addon set before then is not taken back at the import.
    pub fn clear_zero_goal(&self, character_id: &str, now: Timestamp) -> Result<()> {
        let db = self.db();
        db.delete_setting(&format!("{GOAL_KEY}{character_id}"))?;
        db.set_setting(&format!("{GOAL_OFF_KEY}{character_id}"), &now.to_string())?;
        Ok(())
    }

    pub fn zero_goal_spec(&self, character_id: &str) -> Result<Option<ZeroGoalSpec>> {
        Ok(self.db().setting(&format!("{GOAL_KEY}{character_id}"))?.and_then(|j| serde_json::from_str(&j).ok()))
    }

    /// When the character's goal was last cleared (`None`: never).
    pub fn zero_goal_cleared(&self, character_id: &str) -> Result<Option<Timestamp>> {
        Ok(self.db().setting(&format!("{GOAL_OFF_KEY}{character_id}"))?.and_then(|v| v.parse().ok()))
    }

    /// What the addon's data carry of a character's goal: the goal, else
    /// when it was cleared, else nothing.
    pub fn goal_export(&self, character_id: &str) -> Result<Option<GoalExport>> {
        Ok(match self.zero_goal_spec(character_id)? {
            Some(s) => Some(GoalExport::Set(s)),
            None => self.zero_goal_cleared(character_id)?.map(GoalExport::Cleared),
        })
    }

    /// The addon's goal of a character, when it was set after the one kept
    /// here and after the goal was last cleared here (the import). The same
    /// goal from the same start with another play time is the game's newer
    /// one: the addon keeps the deadline when only the play time changes
    /// (Goal.lua `G.Set`), the target follows the price of the item it is
    /// for and its gold may be there since (Want.lua), while a goal changed
    /// here always starts now.
    pub(crate) fn keep_addon_goal(&self, spec: &ZeroGoalSpec) -> Result<bool> {
        let replay = |s: &ZeroGoalSpec| s.set_at == spec.set_at && s.days == spec.days && s != spec && (s.target == spec.target || (s.item_id.is_some() && s.item_id == spec.item_id));
        let newer = self.zero_goal_spec(&spec.character_id)?.map_or(true, |s| s.set_at < spec.set_at || replay(&s)) && self.zero_goal_cleared(&spec.character_id)?.map_or(true, |off| off < spec.set_at);
        if newer && spec.target > 0 && l::DEADLINE_DAYS.contains(&spec.days) && Chip::parse(&spec.chip).is_some() {
            self.save_goal(spec)?;
            return Ok(true);
        }
        Ok(false)
    }

    /// The addon's goal cleared at `at` (the import): the goal kept here
    /// goes when it was set before then. Whether it went.
    pub(crate) fn keep_addon_clear(&self, character_id: &str, at: Timestamp) -> Result<bool> {
        if self.zero_goal_cleared(character_id)?.is_some_and(|off| off >= at) {
            return Ok(false);
        }
        let older = self.zero_goal_spec(character_id)?.map_or(true, |s| s.set_at < at);
        if older {
            self.clear_zero_goal(character_id, at)?;
        }
        Ok(older)
    }

    /// The sessions checked of a character, oldest first.
    pub fn goal_checkpoints(&self, character_id: &str) -> Result<Vec<Checkpoint>> {
        Ok(self.db().setting(&format!("{CHECKPOINTS_KEY}{character_id}"))?.and_then(|j| serde_json::from_str(&j).ok()).unwrap_or_default())
    }

    /// Adds sessions checked (the addon's, at the import): one per end
    /// time, the newest kept ([`l::keep`]). How many were new.
    pub fn add_goal_checkpoints(&self, character_id: &str, cps: &[Checkpoint], now: Timestamp) -> Result<u32> {
        let mut all = self.goal_checkpoints(character_id)?;
        let mut new = 0;
        for c in cps {
            if c.minutes.is_finite() && c.minutes >= l::MIN_SESSION_MINUTES && !all.iter().any(|x| x.at == c.at) {
                all.push(*c);
                new += 1;
            }
        }
        if new > 0 {
            let kept = l::keep(&all, now);
            self.db().set_setting(&format!("{CHECKPOINTS_KEY}{character_id}"), &serde_json::to_string(&kept).map_err(|e| crate::EngineError::Invalid(e.to_string()))?)?;
        }
        Ok(new)
    }

    /// The share of its minutes the character really farms, over its
    /// farming sessions ([`l::active_share`]; Goal.lua's `activeShare`).
    fn active_share(&self, character_id: &str) -> Result<f64> {
        let sessions = crate::world::kept_sessions(self.db().farm_sessions(Some(character_id), 0)?);
        let (active, span) = sessions.iter().fold((0i64, 0i64), |(a, b), (s, _)| (a + s.active_secs.max(0), b + (s.ended_at - s.started_at).max(s.active_secs)));
        Ok(l::active_share(active as f64, span as f64))
    }

    /// The minutes the character played each day it played, the days
    /// known since its first and the days played, the minutes today.
    fn goal_play(&self, character_id: &str, now: Timestamp) -> Result<(Vec<f64>, usize, usize, f64)> {
        let today = now.div_euclid(DAY);
        let days: Vec<_> = self.db().play_days(today - PLAY_DAYS + 1)?.into_iter().filter(|d| d.character_id == character_id).collect();
        let first = days.iter().map(|d| d.day).min();
        let minutes: Vec<f64> = days.iter().filter(|d| d.seconds > 0).map(|d| f64::from(d.seconds) / 60.0).collect();
        let known = first.map_or(0, |f| (today - f + 1).max(0) as usize);
        let played = minutes.len();
        let now_minutes = days.iter().find(|d| d.day == today).map_or(0.0, |d| f64::from(d.seconds) / 60.0);
        Ok((minutes, known, played, now_minutes))
    }

    /// What the goal can be set to, for a character.
    pub fn goal_presets(&self, market: &MarketKey, character_id: Option<&str>, now: Timestamp) -> Result<GoalPresets> {
        let c = self.planning_character(market, character_id)?;
        let (days, _, _, _) = match &c {
            Some(c) => self.goal_play(&c.id, now)?,
            None => (Vec::new(), 0, 0, 0.0),
        };
        let (past, record) = match &c {
            Some(c) => self.past_views(&self.settings()?, &c.id)?,
            None => Default::default(),
        };
        let goal_item = match &c {
            Some(c) => self.zero_goal_spec(&c.id)?.filter(|s| s.reached_at.is_none()).and_then(|s| s.item_id),
            None => None,
        };
        let gold = c.as_ref().map_or(0, |c| c.money);
        let (targets, next) = goal_targets(gold);
        Ok(GoalPresets {
            character_id: c.as_ref().map(|c| c.id.clone()),
            character: c.as_ref().map(|c| c.name.clone()),
            gold,
            targets,
            next,
            deadlines: l::DEADLINE_DAYS.to_vec(),
            chips: Chip::ALL
                .iter()
                .map(|chip| {
                    let (minutes, measured) = l::chip_minutes(*chip, &days);
                    GoalChipView { chip: chip.as_str().into(), minutes, measured }
                })
                .collect(),
            past,
            record,
            goal_item,
        })
    }

    /// The character's activities ([module docs](self)), with what each
    /// shows, and the spot that may make more ([`better_spot`]).
    fn goal_activities(&self, settings: &Settings, market: &MarketKey, c: &Character, target: Copper, r: &l::Realisation, now: Timestamp) -> Result<(Vec<(Activity, Shown)>, Option<String>)> {
        let mut out: Vec<(Activity, Shown)> = Vec::new();
        // The spots it farmed, at its faction's house whatever house is
        // looked at: Blackwater open for a minute changes no odds.
        let home = c.home_market().unwrap_or_else(|| market.clone());
        let index = self.farm_index_with(&home, Some(&c.id), now, true)?;
        let named = |kind: &str, name: &str, place: &crate::world::WorldPlace| -> (&'static str, Shown) {
            let (kind, what) = match kind {
                "herbalism" | "mining" | "skinning" => ("gather", trf(settings, "Raccogli {name}", "Gather {name}", &[("name", &name)])),
                "fishing" => ("fish", trf(settings, "Pesca a {name}", "Fish in {name}", &[("name", &name)])),
                _ => ("farm", trf(settings, "Farma {name}", "Farm {name}", &[("name", &name)])),
            };
            let location = match (&place.zone, place.x, place.y) {
                (Some(z), Some(x), Some(y)) => format!("{z} {x:.1}, {y:.1}"),
                (Some(z), _, _) => z.clone(),
                _ => String::new(),
            };
            (kind, Shown { what, location, item_id: 0, name: Some(name.to_string()) })
        };
        for spot in index.farmed.iter().filter(|f| f.per_hour.is_some()) {
            let (kind, shown) = named(&spot.kind, &spot.name, &spot.place);
            let mut a = l::farm_activity(&format!("farm:{}", spot.key), kind, spot.pace, spot.per_kill, spot.cap_kills, spot.after_cap, Basis::MeasuredHere, spot.count);
            a.evidence = spot.sessions;
            out.push((a, shown));
        }
        // Nothing farmed yet: the spots to measure, the best first (any
        // creature of its level without the catalogue).
        if out.is_empty() {
            for spot in index.spots.iter().filter(|s| s.needs.is_none()) {
                let (kind, shown) = named(&spot.kind, &spot.name, &spot.place);
                out.push((l::farm_activity(&format!("farm:{}", spot.key), kind, None, spot.per_kill, spot.cap_kills, spot.after_cap, Basis::Unmeasured, 0), shown));
            }
            if out.is_empty() {
                let (kind, shown) = named("creature", &tr(settings, "creature del tuo livello", "creatures of your level"), &Default::default());
                out.push((l::farm_activity("farm:any", kind, None, 0, None, None, Basis::Unmeasured, 0), shown));
            }
        }
        // The herbs and veins of the professions it lacks, for the lever.
        let gathering = self.pooled_paces(&c.id, c.level.max(1), now)?.get("gathering").copied();
        for spot in index.spots.iter().filter(|s| s.needs.is_some() && !index.farmed.iter().any(|f| f.key == s.key && f.per_hour.is_some())) {
            let (kind, shown) = named(&spot.kind, &spot.name, &spot.place);
            let mut a = l::farm_activity(&format!("farm:{}", spot.key), kind, gathering, spot.per_kill, spot.cap_kills, spot.after_cap, Basis::MeasuredElsewhere, l::ELSEWHERE);
            a.needs = spot.needs.clone();
            out.push((a, shown));
        }
        let offer = better_spot(settings, &index);
        // The junk in the bags, to a merchant.
        let items: HashMap<u32, capital_core::item::ItemInfo> = self.db().items()?.into_iter().map(|i| (i.id, i)).collect();
        let (mut junk, mut n) = (0i64, 0u32);
        for (id, units) in c.stock(&[Location::Bags]) {
            if let Some(i) = items.get(&id).filter(|i| i.quality == Some(Quality::Poor)) {
                if let Some(v) = i.vendor_sell.filter(|v| *v > 0) {
                    junk += v * units as i64;
                    n += 1;
                }
            }
        }
        if junk > 0 {
            let mut a = Activity::batch("junk", "junk", Repeat::Once, junk as f64, TRAVEL_FAR + MERCHANT_SELL, 0.0, 0.0);
            a.market = 0.0;
            out.push((a, Shown { what: trf(settings, "Vendi al mercante {n} oggetti", "Sell {n} items to a merchant", &[("n", &n)]), location: tr(settings, "un mercante", "a merchant"), ..Default::default() }));
        }
        // The rungs that need gold: Today's plan with the goal's gold.
        let mut what_if = settings.clone();
        what_if.time_choice = "long".into();
        let bags = c.stock(&[Location::Bags]);
        let fees = settings.fees_for(market.house);
        if let Ok(plan) = self.today_at(&what_if, market, Some(&c.id), now, false, Some(target.max(c.money))) {
            for line in &plan.lines {
                let mut value = line.outcome.p50.unwrap_or(line.outcome.mean) as f64;
                let mut q = line.quantity.max(1) as f64;
                let capital = line.gold.max(0) as f64;
                // A sale from stock: the units in the bags (those in the
                // bank or the mail are not at hand, as in the addon), their
                // deposit the gold to start with (back on the sale).
                let mut deposit = 0.0;
                if line.kind == "sell" {
                    let held = bags.get(&line.item_id).copied().unwrap_or(0).min(line.quantity);
                    if held == 0 {
                        continue;
                    }
                    value *= held as f64 / q;
                    q = held as f64;
                    // At the length the stock advice lists it for (the
                    // longest, the largest deposit, when it does not say).
                    let length = match line.duration {
                        Some(2) => capital_core::fees::AuctionDuration::Short,
                        Some(8) => capital_core::fees::AuctionDuration::Medium,
                        _ => capital_core::fees::AuctionDuration::Long,
                    };
                    deposit = fees.deposit(items.get(&line.item_id).and_then(|i| i.vendor_sell), held, length) as f64;
                }
                let (rep, minutes) = match line.kind.as_str() {
                    // A craft of materials already held: once (the next
                    // batch's are to buy).
                    "craft" => (if capital > 0.0 { Repeat::Daily } else { Repeat::Once }, line.minutes.unwrap_or(BUY + POST + CAST * q)),
                    "resale" => (Repeat::Daily, line.minutes.unwrap_or(TRAVEL_FAR + 1.0 + POST)),
                    "carry" => (Repeat::Once, line.minutes.unwrap_or(BUY + TRAVEL_HOUSE + POST)),
                    "disenchant" => (Repeat::Once, line.minutes.unwrap_or(BUY + CAST * q + POST)),
                    "sell" => (Repeat::Once, line.minutes.unwrap_or(POST)),
                    _ => (Repeat::Once, line.minutes.unwrap_or(BUY + POST)),
                };
                // A sale from stock: the merchant's price of its units too
                // (the line counts what it adds over it).
                let vendor = if line.kind == "sell" { items.get(&line.item_id).and_then(|i| i.vendor_sell).unwrap_or(0) as f64 * q } else { 0.0 };
                let gold = value + vendor;
                if gold <= 0.0 || minutes <= 0.0 {
                    continue;
                }
                let mut a = Activity::batch(&line.key, &line.kind, rep, gold, minutes, capital, if capital > 0.0 { capital / q } else { deposit });
                a.cash_days = match (line.kind.as_str(), line.sell_days) {
                    (_, Some(d)) if d.is_finite() && d > 0.0 => d.ceil() as u32,
                    _ => 1,
                };
                if line.kind == "sell" && line.sell_days.is_none() {
                    a.cash_days = 1;
                }
                let what = if line.advice.is_empty() { line.name.clone() } else { format!("{} · {}", line.advice, line.name) };
                let location = match a.legs.first() {
                    Some(Place::Merchant) => tr(settings, "un mercante", "a merchant"),
                    _ => tr(settings, "casa d'aste", "auction house"),
                };
                out.push((a, Shown { what, location, item_id: line.item_id, name: None }));
            }
        }
        // No spot measured: the sessions' real gold an hour.
        let acts: Vec<Activity> = out.iter().map(|(a, _)| a.clone()).collect();
        if !l::measured(&acts) {
            if let Some(s) = l::sessions_activity(r, r.sessions) {
                out.retain(|(a, _)| !(a.repeat == Repeat::Hourly && a.per_hour.is_none()));
                out.push((s, Shown { what: tr(settings, "Gioca come nelle tue sessioni", "Play as in your sessions"), ..Default::default() }));
            }
        }
        Ok((out, offer))
    }

    /// A character's goal with its plan, odds, levers and next steps
    /// (`None`: no goal for the character). The Monte Carlo runs here.
    pub fn zero_goal(&self, market: &MarketKey, character_id: Option<&str>, now: Timestamp) -> Result<Option<ZeroGoalView>> {
        let Some(c) = self.planning_character(market, character_id)? else { return Ok(None) };
        let Some(spec) = self.zero_goal_spec(&c.id)? else { return Ok(None) };
        let settings = self.settings()?;
        let lang = settings.language.as_str();
        let t = |it: &str, en: &str| tr(&settings, it, en);
        let chip = Chip::parse(&spec.chip).unwrap_or(Chip::Usual);
        let (days, known, played, today_minutes) = self.goal_play(&c.id, now)?;
        let (minutes, minutes_measured) = l::chip_minutes(chip, &days);
        let share = l::play_share(known, played);
        let reserve = if settings.planner_reserve.is_finite() { settings.planner_reserve.clamp(0.0, 0.95) } else { 0.25 };
        let cps = self.goal_checkpoints(&c.id)?;
        let r = l::realisation(&cps);
        let deadline = spec.set_at + i64::from(spec.days) * DAY;
        let days_left = ((deadline - now) as f64 / DAY as f64).ceil().max(0.0) as u32;
        let (pairs, offer) = self.goal_activities(&settings, market, &c, spec.target, &r, now)?;
        let acts: Vec<Activity> = pairs.iter().map(|(a, _)| a.clone()).collect();
        let shown: Vec<&Shown> = pairs.iter().map(|(_, s)| s).collect();
        let mut input = LadderInput::new(acts.clone(), c.money as f64, spec.target as f64, days_left.max(1), minutes);
        input.on_sale = self.coming_from_auctions(&c, now)? as f64;
        input.played_today = today_minutes;
        input.play_share = share.unwrap_or(1.0);
        input.reserve = reserve;
        input.realised = r.factor;
        input.active = self.active_share(&c.id)?;
        input.day_sd = r.spread;
        input.seed = l::seed_of(spec.target as f64, spec.days, spec.set_at.div_euclid(DAY) as u64);
        let ladder = l::ladder(&input);
        let odds = l::odds(&input);
        // (A goal reached has no plan left: its gold may be spent since.)
        let over = spec.reached_at.is_some();
        let levers = if odds.measurable && days_left > 0 && !over {
            let up = chip.up().map(|u| (u, l::chip_minutes(u, &days).0));
            l::levers(&input, up)
        } else {
            Vec::new()
        };
        let best = l::best_lever(&odds, &levers);
        // The goal that is likely, as it would be once switched to (set now).
        let longer = if days_left > 0 && !over { l::longer(&input, &odds, spec.days, now.div_euclid(DAY) as u64) } else { None };

        let activity = |a: &Activity, s: &Shown| GoalActivity {
            key: a.key.clone(),
            kind: a.kind.clone(),
            rung: a.rung.as_str().into(),
            repeat: a.repeat.as_str().into(),
            basis: a.basis.as_str().into(),
            per_hour: a.per_hour.map(copper),
            cap_minutes: a.cap_minutes,
            after_hour: copper(a.after_hour),
            capital_hour: copper(a.capital_hour),
            unit_cost: copper(a.unit_cost),
            cash_days: a.cash_days,
            market: a.market,
            needs: a.needs.clone(),
            evidence: a.evidence,
            what: s.what.clone(),
            location: s.location.clone(),
            source: basis_words(&settings, a),
            item_id: s.item_id,
        };
        let block = |b: &l::Block| {
            let a = &acts[b.activity];
            GoalBlock {
                key: b.key.clone(),
                kind: a.kind.clone(),
                rung: a.rung.as_str().into(),
                trip: a.legs.first().map_or("auction", |p| p.as_str()).into(),
                minutes: b.minutes,
                gold: b.gold.map(copper),
                capital: copper(b.capital),
                what: shown[b.activity].what.clone(),
                location: shown[b.activity].location.clone(),
                source: basis_words(&settings, a),
            }
        };
        let lever_view = |e: &l::LeverEffect| {
            let label = match e.lever.as_str() {
                "more_time" => trf(&settings, "più tempo al giorno ({minutes} min)", "more time a day ({minutes} min)", &[("minutes", &(e.minutes.unwrap_or(0.0).round() as i64))]),
                "one_more_day" => t("giocare un giorno in più a settimana", "playing one more day a week"),
                "profession" => trf(&settings, "prendere {profession}", "taking up {profession}", &[("profession", &crate::leveling::profession_name(&settings, e.profession.as_deref().unwrap_or("")))]),
                _ => t("non tenere da parte la riserva", "not keeping the reserve aside"),
            };
            let pct = percent_words(e.odds.p, lang);
            let text = match e.odds.likely_day {
                Some(d) => trf(&settings, "Aiuta di più: {lever} ({pct}, probabile {by})", "Helps most: {lever} ({pct}, likely {by})", &[("lever", &label), ("pct", &pct), ("by", &by_words(&settings, now, end_of_day(now, d)))]),
                None => trf(&settings, "Aiuta di più: {lever} ({pct})", "Helps most: {lever} ({pct})", &[("lever", &label), ("pct", &pct)]),
            };
            GoalLeverView {
                lever: e.lever.clone(),
                profession: e.profession.clone(),
                chip: e.chip.map(|c| c.as_str().into()),
                minutes: e.minutes,
                p: e.odds.p,
                tenths: e.odds.tenths,
                likely_day: e.odds.likely_day,
                likely_date: e.odds.likely_day.map(|d| end_of_day(now, d)),
                label,
                text,
            }
        };
        // "100g", or the item it is for with its price.
        let price = target_words(spec.item_id, spec.target, lang);
        let name = match spec.item_id {
            Some(i) => self.item_names(&[i])?.remove(&i).map_or(price.clone(), |n| format!("{n} ({price})")),
            None => price.clone(),
        };
        let odds_view = {
            let word = GoalWord::of(odds.tenths);
            let goal = name.clone();
            // The deadline's own day: it falls at the hour the goal was set,
            // not at the end of a day as `by_words` and `day_in` read it.
            let due = deadline + DAY / 2;
            let by = by_words(&settings, now, due);
            let (headline, sentence) = if spec.reached_at.is_some() || (c.money >= spec.target && spec.item_id.is_some()) {
                let buy = spec.item_id.is_some() && c.money >= spec.target;
                (
                    trf(&settings, "Obiettivo raggiunto: {goal}", "Goal reached: {goal}", &[("goal", &goal)]),
                    if buy { t("Hai l'oro: compralo alla casa d'aste.", "You have the gold: buy it at the auction house.") } else { String::new() },
                )
            } else if c.money >= spec.target {
                (t("Ci sei già", "You are there already"), trf(&settings, "Ci sei già: hai {gold}.", "You are there already: you have {gold}.", &[("gold", &target_words(spec.item_id, c.money, lang))]))
            } else if days_left == 0 {
                (
                    t("Scadenza passata", "Deadline passed"),
                    trf(
                        &settings,
                        "La scadenza {date} è passata: mancano {missing} a {goal}.",
                        "The deadline of {date} has passed: {missing} short of {goal}.",
                        &[("date", &day_in(&settings, due, "del")), ("missing", &target_words(spec.item_id, spec.target - c.money, lang)), ("goal", &goal)],
                    ),
                )
            } else if !odds.measurable {
                (trf(&settings, "{goal} {by}: farma 10 minuti e ti dico le probabilità", "{goal} {by}: farm 10 minutes and I'll tell you the odds", &[("goal", &goal), ("by", &by)]), String::new())
            } else {
                // "100g by 13 December: 35% · likely by 19 December": the
                // chance by the deadline and the day by which it is likely
                // (8 paths in 10), or that it is not likely at all.
                let pct = percent_words(odds.p, lang);
                match odds.likely_day {
                    Some(d) => (
                        trf(&settings, "{goal} {by}: {pct} · probabile {likely}", "{goal} {by}: {pct} · likely {likely}", &[("goal", &goal), ("by", &by), ("pct", &pct), ("likely", &by_words(&settings, now, end_of_day(now, d)))]),
                        offer.unwrap_or_default(),
                    ),
                    None => (
                        trf(&settings, "{goal} {by}: {pct}", "{goal} {by}: {pct}", &[("goal", &goal), ("by", &by), ("pct", &pct)]),
                        // Said only of a plan with a spot farmed.
                        if acts.iter().any(|a| a.basis == Basis::MeasuredHere) {
                            trf(&settings, "Con questo piano non è probabile nemmeno in {days} giorni.", "With this plan it is not likely even in {days} days.", &[("days", &l::HORIZON)])
                        } else {
                            trf(&settings, "Farma {minutes} minuti e rifaccio il conto col tuo ritmo.", "Farm for {minutes} minutes and I'll work it out again at your pace.", &[("minutes", &(l::MEASURE_MINUTES as i64))])
                        },
                    ),
                }
            };
            GoalOddsView {
                measurable: odds.measurable,
                p: odds.p,
                tenths: odds.tenths,
                word: odds.measurable.then(|| word.as_str().to_string()),
                by_day: odds.by_day.clone(),
                deadline_day: days_left,
                likely_day: odds.likely_day,
                likely_date: odds.likely_day.map(|d| end_of_day(now, d)),
                median_day: odds.median_day,
                median_date: odds.median_day.map(|d| end_of_day(now, d)),
                paths: odds.paths as u32,
                percent: if odds.measurable { percent_words(odds.p, lang) } else { String::new() },
                headline,
                sentence,
            }
        };
        let longer_view = longer.map(|a| {
            let pct = percent_words(a.odds.p, lang);
            let goal = gold_words(a.target as Copper, lang);
            let by = by_words(&settings, now, now + i64::from(a.days) * DAY);
            let line = match a.odds.likely_day {
                Some(d) => trf(&settings, "{goal} {by}: {pct} · probabile {likely}", "{goal} {by}: {pct} · likely {likely}", &[("goal", &goal), ("by", &by), ("pct", &pct), ("likely", &by_words(&settings, now, end_of_day(now, d)))]),
                None => trf(&settings, "{goal} {by}: {pct}", "{goal} {by}: {pct}", &[("goal", &goal), ("by", &by), ("pct", &pct)]),
            };
            let text = if a.target as Copper == spec.target {
                trf(&settings, "Con più tempo: {line}", "With more time: {line}", &[("line", &line)])
            } else {
                trf(&settings, "Un obiettivo più piccolo: {line}", "A smaller goal: {line}", &[("line", &line)])
            };
            GoalLongerView { days: a.days, target: a.target as Copper, p: a.odds.p, tenths: a.odds.tenths, percent: pct, likely_day: a.odds.likely_day, likely_date: a.odds.likely_day.map(|d| end_of_day(now, d)), text }
        });
        let realised_acts = input.realised_acts();
        let stages = ladder
            .stages
            .iter()
            .map(|s| {
                let i = acts.iter().position(|a| a.key == s.key).unwrap_or(0);
                // That day's plan of it, as the mean path makes it.
                let day: Vec<l::Block> = if s.day == 0 {
                    ladder.today.clone()
                } else {
                    l::plan_day(&realised_acts, s.cash, input.reserve, input.minutes, false, None, days_left.checked_sub(s.day).filter(|d| *d > 0))
                };
                let mine: Vec<&l::Block> = day.iter().filter(|b| b.key == s.key).collect();
                GoalStage {
                    rung: s.rung.as_str().into(),
                    name: rung_name(&settings, s.rung),
                    day: s.day,
                    date: end_of_day(now, s.day + 1),
                    gold: copper(s.cash),
                    key: s.key.clone(),
                    what: shown.get(i).map(|x| x.what.clone()).unwrap_or_default(),
                    per_hour: if acts.get(i).is_some_and(|a| a.repeat == Repeat::Hourly) { copper(s.per_hour) } else { 0 },
                    location: shown.get(i).map(|x| x.location.clone()).unwrap_or_default(),
                    source: acts.get(i).map(|a| basis_words(&settings, a)).unwrap_or_default(),
                    minutes: mine.iter().map(|b| b.minutes).sum(),
                    gold_day: if mine.iter().any(|b| b.gold.is_none()) { None } else { Some(copper(mine.iter().filter_map(|b| b.gold).sum())) },
                }
            })
            .collect();
        let steps = if over { Vec::new() } else { self.steps_of(&settings, &input, &acts, &shown, chip, minutes - today_minutes, days_left, l::STEPS) };
        let moved = match spec.first_target.filter(|p| *p != spec.target) {
            Some(was) if spec.reached_at.is_none() => trf(&settings, "Il prezzo è cambiato: {now}, era {was} quando l'hai scelto.", "Its price moved: {now}, it was {was} when you chose it.", &[("now", &price), ("was", &coins(lang, was))]),
            _ => String::new(),
        };
        let realisation = GoalRealisationView {
            factor: r.factor,
            observed: r.observed,
            sessions: r.sessions,
            weight: r.weight,
            pace_hour: r.pace_hour.map(copper),
            spread: r.spread,
            time_ratio: r.time_ratio,
            minutes: r.minutes,
            text: match r.observed {
                Some(o) if r.sessions == 1 => trf(&settings, "Fai il {pct}% del piano, su 1 sessione.", "You make {pct}% of the plan, over 1 session.", &[("pct", &((o * 100.0).round() as i64))]),
                Some(o) => trf(&settings, "Fai il {pct}% del piano, su {n} sessioni.", "You make {pct}% of the plan, over {n} sessions.", &[("pct", &((o * 100.0).round() as i64)), ("n", &r.sessions)]),
                None => t("Nessuna sessione controllata ancora: i numeri sono quelli del piano.", "No session checked yet: the figures are the plan's."),
            },
        };
        let mut notes = vec![t("Le probabilità valgono se giochi il tempo scelto e non fai spese straordinarie.", "The odds hold if you play the time chosen and make no extraordinary purchase.")];
        if !minutes_measured {
            notes.push(trf(&settings, "{minutes} min al giorno: quelli dichiarati, finché una settimana di gioco non misura i tuoi.", "{minutes} min a day: the stated ones, until a week of play measures yours.", &[("minutes", &(minutes.round() as i64))]));
        }
        Ok(Some(ZeroGoalView {
            character_id: c.id.clone(),
            character: c.name.clone(),
            level: c.level,
            gold: c.money,
            target: spec.target,
            name,
            item_id: spec.item_id,
            moved,
            reached_at: spec.reached_at,
            days: spec.days,
            chip: chip.as_str().into(),
            set_at: spec.set_at,
            deadline,
            days_left,
            minutes,
            minutes_measured,
            play_share: share,
            reserve,
            activities: pairs.iter().map(|(a, s)| activity(a, s)).collect(),
            today: ladder.today.iter().map(block).collect(),
            today_gold: copper(ladder.today_gold),
            today_minutes: ladder.today_minutes,
            stages: if over { Vec::new() } else { stages },
            projection: ladder.projection.iter().map(|g| copper(*g)).collect(),
            mean_day: ladder.mean_day,
            odds: odds_view,
            best_lever: best.as_ref().map(lever_view),
            levers: levers.iter().map(lever_view).collect(),
            longer: longer_view,
            steps,
            realisation,
            checkpoints: cps.iter().map(|x| GoalCheckpointView { at: x.at, minutes: x.minutes, gold: x.gold, planned: x.planned, planned_minutes: x.planned_minutes }).collect(),
            notes,
        }))
    }

    /// The next `n` steps of a character's goal now (no Monte Carlo):
    /// worked out again from the gold and the minutes played today each
    /// time it is asked, so they refill as each is done.
    pub fn zero_goal_steps(&self, market: &MarketKey, character_id: Option<&str>, n: usize, now: Timestamp) -> Result<Vec<GoalStepView>> {
        let Some(c) = self.planning_character(market, character_id)? else { return Ok(Vec::new()) };
        let Some(spec) = self.zero_goal_spec(&c.id)?.filter(|s| s.reached_at.is_none()) else { return Ok(Vec::new()) };
        let settings = self.settings()?;
        let chip = Chip::parse(&spec.chip).unwrap_or(Chip::Usual);
        let (days, _, _, today_minutes) = self.goal_play(&c.id, now)?;
        let (minutes, _) = l::chip_minutes(chip, &days);
        let r = l::realisation(&self.goal_checkpoints(&c.id)?);
        let (pairs, _) = self.goal_activities(&settings, market, &c, spec.target, &r, now)?;
        let acts: Vec<Activity> = pairs.iter().map(|(a, _)| a.clone()).collect();
        let shown: Vec<&Shown> = pairs.iter().map(|(_, s)| s).collect();
        let deadline = spec.set_at + i64::from(spec.days) * DAY;
        let days_left = ((deadline - now) as f64 / DAY as f64).ceil().max(0.0) as u32;
        let mut input = LadderInput::new(acts.clone(), c.money as f64, spec.target as f64, days_left.max(1), minutes);
        input.on_sale = self.coming_from_auctions(&c, now)? as f64;
        input.reserve = if settings.planner_reserve.is_finite() { settings.planner_reserve.clamp(0.0, 0.95) } else { 0.25 };
        input.realised = r.factor;
        input.active = self.active_share(&c.id)?;
        Ok(self.steps_of(&settings, &input, &acts, &shown, chip, minutes - today_minutes, days_left, n))
    }

    /// The next steps of a plan: today's minutes left (a farm block of the
    /// chip at least, past them), a block that measures first when nothing
    /// to farm is measured.
    #[allow(clippy::too_many_arguments)]
    fn steps_of(&self, settings: &Settings, input: &LadderInput, acts: &[Activity], shown: &[&Shown], chip: Chip, left: f64, days_left: u32, n: usize) -> Vec<GoalStepView> {
        let left = left.max(chip.step_minutes());
        let realised = input.realised_acts();
        let measure = l::to_measure(&realised);
        let rest = if measure.is_some() { (left - l::MEASURE_MINUTES).max(0.0) } else { left };
        let mut day = l::plan_day(&realised, input.cash, input.reserve, rest, true, None, Some(days_left.max(1)));
        if let Some(i) = measure {
            day.insert(0, l::Block { activity: i, key: realised[i].key.clone(), minutes: l::MEASURE_MINUTES, gold: None, capital: 0.0 });
        }
        l::next_steps(&day, &realised, chip, 0.0, n, &[]).into_iter().map(|s| step_view(settings, &s, acts, shown)).collect()
    }
}

/// The spot of the farm list that may make more an hour than the best the
/// character measured (each by how sure it is), worth ten minutes: beside
/// the odds, never in them. `None` without, or with nothing measured
/// (Goal.lua `G.Offer`).
fn better_spot(settings: &Settings, index: &crate::world::FarmIndex) -> Option<String> {
    let best = index.farmed.iter().filter_map(|f| f.per_hour).max()?;
    let sure = |basis: &str| if basis == "yours" { capital_core::world::SURE_YOURS } else { capital_core::world::SURE_TYPICAL };
    let s = index.spots.iter().find(|s| s.needs.is_none() && s.basis != "here" && s.hour as f64 * sure(&s.basis) > best as f64)?;
    let spot = match &s.place.zone {
        Some(z) => format!("{} · {z}", s.name),
        None => s.name.clone(),
    };
    Some(trf(settings, "Forse rende di più: {spot}. Provalo 10 minuti.", "This may pay more: {spot}. Try it for 10 minutes.", &[("spot", &spot)]))
}

/// A step in words ([`GoalStepView::text`]).
fn step_view(settings: &Settings, s: &l::Step, acts: &[Activity], shown: &[&Shown]) -> GoalStepView {
    let lang = settings.language.as_str();
    let mut parts: Vec<String> = Vec::new();
    let mut loot = false;
    for k in &s.keys {
        let Some(i) = acts.iter().position(|a| &a.key == k) else { continue };
        let (a, sh) = (&acts[i], shown[i]);
        if a.repeat == Repeat::Hourly && s.place != Place::Farm {
            if !loot {
                parts.push(tr(settings, "vendi il bottino", "sell the loot"));
            }
            loot = true;
        } else if s.place == Place::Farm && sh.name.is_some() {
            let name = sh.name.clone().unwrap_or_default();
            parts.push(if sh.location.is_empty() { name } else { format!("{name} · {}", sh.location) });
        } else {
            parts.push(sh.what.clone());
        }
    }
    let what = parts.join("; ");
    let minutes = s.minutes.round() as i64;
    let gold = match s.gold {
        Some(g) if g > 0.0 => format!(" (~{})", coins(lang, copper(g))),
        _ => String::new(),
    };
    let text = if s.measure {
        trf(settings, "Misura: {what} per {minutes} min, poi ti dico quanto rende", "Measure: {what} for {minutes} min, then I'll tell you what it pays", &[("what", &what), ("minutes", &minutes)])
    } else {
        let head = match s.place {
            Place::Farm => trf(settings, "Farma {minutes} min: {what}", "Farm {minutes} min: {what}", &[("minutes", &minutes), ("what", &what)]),
            Place::Merchant => trf(settings, "Mercante: {what}", "Merchant: {what}", &[("what", &what)]),
            Place::Auction => trf(settings, "Casa d'aste: {what}", "Auction house: {what}", &[("what", &what)]),
            Place::Craft => trf(settings, "Professione: {what}", "Profession: {what}", &[("what", &what)]),
            Place::Bank => trf(settings, "Banca: {what}", "Bank: {what}", &[("what", &what)]),
        };
        head + &gold
    };
    GoalStepView { place: s.place.as_str().into(), keys: s.keys.clone(), minutes: s.minutes, gold: s.gold.map(copper), capital: copper(s.capital), measure: s.measure, text }
}

#[cfg(test)]
mod tests {
    use super::*;
    use capital_core::session;
    use crate::goal::day_words;

    const NOW: i64 = 1_796_400_000;
    const G: Copper = 10_000;

    fn demo() -> (Engine, MarketKey, String) {
        let e = Engine::in_memory(std::sync::Arc::new(capital_sources::http::MockClient::new())).unwrap();
        e.seed_demo(NOW).unwrap();
        let m = e.active_market().unwrap();
        let mut s = e.settings().unwrap();
        s.language = "en".into();
        e.save_settings(&s).unwrap();
        let id = e.planning_character(&m, None).unwrap().unwrap().id;
        (e, m, id)
    }

    fn set_money(e: &Engine, id: &str, money: Copper) {
        let mut c = e.db().characters().unwrap().into_iter().find(|c| c.id == id).unwrap();
        c.money = money;
        c.updated_at += 1;
        e.db().upsert_character(&c).unwrap();
    }

    #[test]
    fn the_odds_to_five_percent_and_the_days_as_the_card_says_them() {
        assert_eq!(percent_words(0.35, "en"), "35%");
        assert_eq!(percent_words(0.337, "it"), "35%");
        assert_eq!(percent_words(0.02, "en"), "under 5%");
        assert_eq!(percent_words(0.02, "it"), "meno del 5%");
        assert_eq!(percent_words(0.03, "en"), "5%");
        assert_eq!(percent_words(0.98, "en"), "over 95%");
        assert_eq!(percent_words(0.97, "it"), "95%");
        assert_eq!(percent_words(0.99, "it"), "più del 95%");
        assert_eq!(percent_words(f64::NAN, "en"), "under 5%");
        let mut s = Settings { language: "en".into(), ..Default::default() };
        // The end of today, of tomorrow, then weekdays, then the date.
        let today = NOW.div_euclid(DAY);
        assert_eq!(by_words(&s, NOW, end_of_day(NOW, 1)), "by today");
        assert_eq!(by_words(&s, NOW, end_of_day(NOW, 2)), "by tomorrow");
        assert_eq!(by_words(&s, NOW, end_of_day(NOW, 3)), format!("by {}", crate::reset_stock::weekday_name(crate::reset_stock::weekday((today + 2) * DAY), "en")));
        assert_eq!(by_words(&s, NOW, end_of_day(NOW, 8)), format!("by {}", day_words(end_of_day(NOW, 8), "en")));
        s.language = "it".into();
        assert_eq!(by_words(&s, NOW, end_of_day(NOW, 2)), "entro domani");
        let far = by_words(&s, NOW, end_of_day(NOW, 9));
        assert!(far.starts_with("entro il ") || far.starts_with("entro l'"), "{far}");
    }

    #[test]
    fn a_goal_is_set_from_the_presets_only() {
        let (e, m, id) = demo();
        set_money(&e, &id, 38 * G);
        let p = e.goal_presets(&m, Some(&id), NOW).unwrap();
        assert_eq!(p.targets, vec![50 * G, 100 * G, 250 * G, 500 * G]);
        assert_eq!(p.character_id.as_deref(), Some(id.as_str()), "whom it is for");
        assert_eq!(p.deadlines, vec![7, 14, 30]);
        assert!(p.next > e.planning_character(&m, Some(&id)).unwrap().unwrap().money);
        assert!(p.chips.windows(2).all(|w| w[0].minutes <= w[1].minutes), "{:?}", p.chips);
        assert!(e.set_zero_goal(&id, 100 * G, 10, "usual", NOW).is_err(), "only the deadlines offered");
        assert!(e.set_zero_goal(&id, 100 * G, 7, "lots", NOW).is_err(), "only the chips");
        assert!(e.set_zero_goal(&id, 0, 7, "usual", NOW).is_err());
        assert!(e.zero_goal(&m, Some(&id), NOW).unwrap().is_none(), "no goal: nothing");
        e.set_zero_goal(&id, 100 * G, 7, "usual", NOW).unwrap();
        assert_eq!(e.zero_goal_spec(&id).unwrap().map(|s| (s.target, s.days, s.chip)), Some((100 * G, 7, "usual".to_string())));
        e.clear_zero_goal(&id, NOW).unwrap();
        assert!(e.zero_goal_spec(&id).unwrap().is_none());
    }

    #[test]
    fn the_amounts_offered_are_above_the_gold_held() {
        let (e, m, id) = demo();
        let offered = |money: i64| {
            set_money(&e, &id, money);
            let p = e.goal_presets(&m, Some(&id), NOW).unwrap();
            let mut all = p.targets.clone();
            if !all.contains(&p.next) {
                all.push(p.next);
            }
            all.sort_unstable();
            (all, p.next)
        };
        // As the addon's G.Amounts at the same gold.
        assert_eq!(offered(300), (vec![10 * G, 50 * G, 100 * G, 250 * G, 500 * G], 10 * G));
        assert_eq!(offered(60 * G), (vec![100 * G, 250 * G, 500 * G], 100 * G));
        assert_eq!(offered(300 * G).0[0], 500 * G);
        for money in [0, 50 * G, 100 * G, 499 * G, 500 * G, 3_000 * G, 90_000 * G] {
            let (all, next) = offered(money);
            assert!(all.len() >= 3 && all.iter().all(|t| *t > money), "{money}: {all:?}");
            assert_eq!(all[0], next, "the first is the next round amount: {all:?}");
            assert!(all.windows(2).all(|w| w[0] < w[1]), "{all:?}");
        }
    }

    #[test]
    fn from_one_copper_the_plan_farms_and_the_odds_say_when() {
        let (e, m, id) = demo();
        set_money(&e, &id, 1);
        e.set_zero_goal(&id, 100 * G, 7, "usual", NOW).unwrap();
        let v = e.zero_goal(&m, Some(&id), NOW).unwrap().unwrap();
        assert_eq!((v.gold, v.target, v.days_left), (1, 100 * G, 7));
        // The spots farmed: the stalkers at what the character's sessions
        // made there; the golem, never farmed, is not in the odds.
        let stalker = v.activities.iter().find(|a| a.what.contains("Thistle Stalker")).expect("the stalker");
        assert_eq!((stalker.basis.as_str(), stalker.evidence), ("measured_here", 3));
        assert!(stalker.source.starts_with("your pace here (3 sessions)"), "{}", stalker.source);
        assert!(!v.activities.iter().any(|a| a.what.contains("Ironstone Golem")), "{:?}", v.activities);
        assert!(v.activities.iter().filter(|a| a.kind == "farm" || a.kind == "gather" && a.needs.is_none()).all(|a| a.basis == "measured_here"));
        assert!(v.activities.iter().filter(|a| a.repeat == "hourly").all(|a| a.per_hour.is_some()));
        // The rungs that need gold are there, from Today's plan at the goal's gold.
        assert!(v.activities.iter().any(|a| a.rung != "zero" && a.capital_hour > 0), "{:?}", v.activities.iter().map(|a| (&a.kind, &a.rung)).collect::<Vec<_>>());
        // With 1 copper, today: only what needs no gold (what the bags hold
        // sold, crafts of materials held, farming), within the chip's minutes.
        assert!(!v.today.is_empty() && v.today.iter().all(|b| b.capital == 0), "{:?}", v.today);
        assert!(v.today.iter().any(|b| b.trip == "farm"));
        assert!(v.today_minutes <= v.minutes + 1e-9);
        assert_eq!(v.stages.first().map(|s| (s.rung.as_str(), s.day)), Some(("zero", 0)));
        // Each rung says what, where, how long and the gold, with the source of its numbers.
        let first = &v.stages[0];
        let block: f64 = v.today.iter().filter(|b| b.key == first.key).map(|b| b.minutes).sum();
        assert!(first.minutes > 0.0 && (first.minutes - block).abs() < 1e-9, "{first:?}");
        assert!(!first.what.is_empty() && !first.source.is_empty(), "{first:?}");
        assert!(v.stages.iter().all(|s| s.gold_day.map_or(true, |g| g >= 0) && s.minutes >= 0.0));
        // Gold an hour is said of what goes on by the hour, never of a sale
        // made once in a minute.
        let hourly = |s: &GoalStage| v.activities.iter().any(|a| a.key == s.key && a.repeat == "hourly");
        assert!(v.stages.iter().any(|s| !hourly(s)), "{:?}", v.stages);
        assert!(v.stages.iter().all(|s| hourly(s) || s.per_hour == 0), "{:?}", v.stages);
        // The odds by day, the date by which it is likely, in one line:
        // "100g by 28 December: 35% · likely by 2 January".
        assert!(v.odds.measurable && v.odds.by_day.windows(2).all(|w| w[1] >= w[0]));
        assert!(v.odds.headline.starts_with(&format!("100g by {}: {}", day_words(v.deadline, "en"), v.odds.percent)), "{}", v.odds.headline);
        assert_eq!(v.odds.percent, percent_words(v.odds.p, "en"));
        match v.odds.likely_date {
            Some(d) => assert!(d > NOW && v.odds.headline.ends_with(&format!(" · likely {}", by_words(&e.settings().unwrap(), NOW, d))) && !v.odds.sentence.contains("not likely"), "{}", v.odds.headline),
            None => assert_eq!(v.odds.sentence, "With this plan it is not likely even in 120 days."),
        }
        // The same odds with the other house looked at: farming is valued at
        // the character's faction's.
        let farm = |v: &ZeroGoalView| v.activities.iter().filter(|a| a.basis == "measured_here").map(|a| (a.key.clone(), a.per_hour)).collect::<Vec<_>>();
        let w = e.zero_goal(&m.with_house(capital_core::market::House::Neutral), Some(&id), NOW).unwrap().unwrap();
        assert_eq!(farm(&w), farm(&v));
        // The levers, and the best when one helps.
        assert!(v.levers.iter().any(|l| l.lever == "more_time" && l.minutes == Some(90.0)), "{:?}", v.levers);
        if let Some(b) = &v.best_lever {
            assert!(b.text.starts_with("Helps most: ") && b.text.contains(&percent_words(b.p, "en")), "{}", b.text);
        }
        // The next steps: trips, at most three. The Ember Essences are in
        // the bank (not at hand): no sale of them; first the crafts of
        // materials held, no purchase first, then their products posted.
        assert!(!v.steps.is_empty() && v.steps.len() <= 3);
        assert!(!v.steps.iter().any(|s| s.text.contains("Ember Essence")), "{:?}", v.steps);
        assert_eq!(v.steps[0].place, "craft", "the crafts of materials held, no purchase first: {:?}", v.steps);
        assert!(v.steps[0].text.starts_with("Profession: Craft 5 · Draught of Clarity (demo)"), "{}", v.steps[0].text);
        assert_eq!(v.steps[1].place, "auction", "{:?}", v.steps);
        let more = e.zero_goal_steps(&m, Some(&id), 6, NOW).unwrap();
        let farm = more.iter().find(|s| s.place == "farm").expect("a farm block");
        assert!(farm.minutes <= 30.0 && farm.text.starts_with("Farm "), "{}", farm.text);
        assert_eq!(&more[..v.steps.len()], &v.steps[..], "more steps: the same first ones");
        assert_eq!(e.zero_goal_steps(&m, Some(&id), 3, NOW).unwrap(), v.steps, "the steps alone, the same");
        assert!(v.notes.iter().any(|n| n.contains("extraordinary purchase")));
    }

    /// With 1 copper every step is one the character can take: no sale of
    /// what is in the bank (not at hand), no post whose deposit the gold
    /// does not pay, no craft of materials held counted again every day.
    #[test]
    fn from_one_copper_every_step_is_one_the_character_can_take() {
        let (e, m, id) = demo();
        set_money(&e, &id, 1);
        e.set_zero_goal(&id, 100 * G, 7, "usual", NOW).unwrap();
        let v = e.zero_goal(&m, Some(&id), NOW).unwrap().unwrap();
        let c = e.planning_character(&m, Some(&id)).unwrap().unwrap();
        let bags = c.stock(&[Location::Bags]);
        for a in v.activities.iter().filter(|a| a.kind == "sell") {
            assert!(bags.get(&a.item_id).is_some_and(|n| *n > 0), "a sale of what the bags hold only: {a:?}");
        }
        assert!(!v.activities.iter().any(|a| a.key == "sell:900010"), "the Ember Essences are in the bank");
        for a in v.activities.iter().filter(|a| a.kind == "craft" && a.capital_hour == 0) {
            assert_eq!(a.repeat, "once", "materials held: once, the next batch's are to buy: {a:?}");
        }
        let spend = l::spendable(1.0, v.reserve) as Copper;
        for s in &v.steps {
            for k in &s.keys {
                let a = v.activities.iter().find(|a| &a.key == k).unwrap();
                assert!(a.unit_cost <= spend && s.capital <= spend, "{}: {a:?}", s.text);
            }
        }
        // The craft of materials held is made today, not on every day after.
        let day = l::plan_day(
            &v.activities.iter().filter(|a| a.kind == "craft" && a.capital_hour == 0).map(|a| { let mut x = Activity::batch(&a.key, &a.kind, Repeat::Once, a.per_hour.unwrap() as f64, 60.0, 0.0, 0.0); x.cap_minutes = a.cap_minutes; x }).collect::<Vec<_>>(),
            1.0, 0.25, 45.0, false, None, Some(6),
        );
        assert!(day.is_empty(), "{day:?}");
        // A sale from the bags waits for the gold of its deposit.
        let mut withbags = e.db().characters().unwrap().into_iter().find(|c| c.id == id).unwrap();
        withbags.holdings.iter_mut().filter(|h| h.item_id == 900_010).for_each(|h| h.location = Location::Bags);
        withbags.updated_at += 1;
        e.db().upsert_character(&withbags).unwrap();
        let v = e.zero_goal(&m, Some(&id), NOW).unwrap().unwrap();
        let sale = v.activities.iter().find(|a| a.key == "sell:900010").expect("the essences in the bags: their sale");
        let plan = e.today_at(&e.settings().unwrap(), &m, Some(&id), NOW, false, Some(100 * G)).unwrap();
        let length = match plan.lines.iter().find(|l| l.key == "sell:900010").and_then(|l| l.duration) {
            Some(2) => capital_core::fees::AuctionDuration::Short,
            Some(8) => capital_core::fees::AuctionDuration::Medium,
            _ => capital_core::fees::AuctionDuration::Long,
        };
        assert_eq!(sale.unit_cost, e.settings().unwrap().fees_for(m.house).deposit(Some(800), 6, length), "their deposit first, at the length advised: {sale:?}");
        assert!(!v.steps.iter().any(|s| s.keys.contains(&sale.key)), "1 copper pays no deposit: {:?}", v.steps);
        set_money(&e, &id, 20 * G);
        let v = e.zero_goal(&m, Some(&id), NOW).unwrap().unwrap();
        assert!(v.steps.iter().any(|s| s.keys.contains(&"sell:900010".to_string())), "20 gold do: {:?}", v.steps);
    }

    /// A goal not likely by its deadline offers the longer preset that
    /// makes it likely (else a smaller amount within a month), with the
    /// odds it shows once switched to: the same draws.
    #[test]
    fn a_goal_out_of_reach_offers_the_deadline_that_is_likely() {
        let (e, m, id) = demo();
        set_money(&e, &id, 1);
        e.set_zero_goal(&id, 100 * G, 7, "usual", NOW).unwrap();
        let v = e.zero_goal(&m, Some(&id), NOW).unwrap().unwrap();
        assert!(v.odds.p < l::LIKELY, "{}", v.odds.p);
        let alt = v.longer.clone().expect("a goal that is likely");
        assert!(alt.p >= l::LIKELY && alt.likely_day.is_some_and(|d| d <= alt.days), "{alt:?}");
        if alt.target == 100 * G {
            assert!(alt.days > 7 && alt.text.starts_with(&format!("With more time: 100g by {}: {}", day_words(NOW + i64::from(alt.days) * DAY, "en"), alt.percent)), "{}", alt.text);
        } else {
            assert!(alt.days == 30 && alt.target < 100 * G && alt.text.starts_with("A smaller goal: "), "{}", alt.text);
        }
        // Switched (the time chip kept): the odds offered are the odds shown.
        e.set_zero_goal(&id, alt.target, alt.days, &v.chip, NOW).unwrap();
        let w = e.zero_goal(&m, Some(&id), NOW).unwrap().unwrap();
        assert_eq!((w.target, w.days, w.chip.as_str()), (alt.target, alt.days, "usual"));
        assert_eq!((w.odds.p, w.odds.likely_day), (alt.p, alt.likely_day), "the same draws");
        assert!(w.longer.is_none(), "likely now: nothing more offered");
        // Likely already: nothing offered.
        set_money(&e, &id, 49 * G);
        e.set_zero_goal(&id, 50 * G, 30, "usual", NOW).unwrap();
        let v = e.zero_goal(&m, Some(&id), NOW).unwrap().unwrap();
        assert!(v.odds.p >= l::LIKELY && v.longer.is_none(), "{} {:?}", v.odds.p, v.longer);
    }

    /// Never a spot in a zone well above the character: the game's levels
    /// of the zone (noted by the addon) bound it, else its creatures'.
    #[test]
    fn no_spot_in_a_zone_well_above_the_character() {
        let (e, m, id) = demo();
        let mut low = e.db().characters().unwrap().into_iter().find(|c| c.id == id).unwrap();
        low.id = "demo-low".into();
        low.level = 10;
        e.db().upsert_character(&low).unwrap();
        let moonpetal = |who: &str| e.farm_index_with(&m, Some(who), NOW, true).unwrap().spots.iter().any(|s| s.name == "Moonpetal Bush (demo)");
        assert!(moonpetal("demo-low"), "Feralas's levels not known, no creature there: within reach");
        e.db().upsert_map_art(&[capital_core::routes::MapArt { map_id: 1444, name: "Feralas".into(), levels: Some((40, 50)), ..Default::default() }], NOW).unwrap();
        assert!(!moonpetal("demo-low"), "a level-10 herbalist is not sent to Feralas (levels 40 to 50)");
        assert!(moonpetal(&id), "the level-42 one is");
        // The creatures of Stranglethorn (40 to 43) bound it without the game's levels.
        let f = e.farm_index_with(&m, Some("demo-low"), NOW, true).unwrap();
        assert!(f.spots.iter().all(|s| s.place.zone.as_deref() != Some("Stranglethorn Vale")), "{:?}", f.spots.iter().map(|s| &s.name).collect::<Vec<_>>());
    }

    /// The minutes already played today are not counted again: a day
    /// played to its end, the goal's mean path arrives a day later.
    #[test]
    fn the_odds_count_only_the_minutes_left_today() {
        let (e, m, id) = demo();
        set_money(&e, &id, 1);
        e.set_zero_goal(&id, 100 * G, 14, "usual", NOW).unwrap();
        let fresh = e.zero_goal(&m, Some(&id), NOW).unwrap().unwrap();
        let today = capital_core::record::PlayDay { character_id: id.clone(), day: NOW.div_euclid(DAY), seconds: 45 * 60, ..Default::default() };
        e.db().upsert_play_time(&[today]).unwrap();
        let played = e.zero_goal(&m, Some(&id), NOW).unwrap().unwrap();
        assert_eq!(played.mean_day, fresh.mean_day.map(|d| d + 1), "{:?} {:?}", fresh.projection, played.projection);
        assert!(played.odds.p <= fresh.odds.p, "{} {}", played.odds.p, fresh.odds.p);
        assert_eq!(played.projection[0], 1, "nothing more today: {:?}", played.projection);
    }

    /// The lever «taking up herbalism» counts only the nodes a new herbalist
    /// gathers: not the demo's Moonpetal, whose skill is not known.
    #[test]
    fn the_lever_counts_only_what_a_new_gatherer_gathers() {
        let (e, m, id) = demo();
        let mut twin = e.db().characters().unwrap().into_iter().find(|c| c.id == id).unwrap();
        twin.id = "demo-twin".into();
        twin.professions.clear();
        twin.money = 1;
        e.db().upsert_character(&twin).unwrap();
        e.add_goal_checkpoints("demo-twin", &[l::checkpoint(NOW - 3_600, 40.0, 4 * G, None, 45.0).unwrap()], NOW).unwrap();
        e.set_zero_goal("demo-twin", 100 * G, 14, "usual", NOW).unwrap();
        let v = e.zero_goal(&m, Some("demo-twin"), NOW).unwrap().unwrap();
        assert!(v.activities.iter().all(|a| a.needs.is_none()), "{:?}", v.activities);
        assert!(v.levers.iter().all(|l| l.lever != "profession"), "{:?}", v.levers);
        let f = e.farm_index_with(&m, Some("demo-twin"), NOW, true).unwrap();
        assert!(f.spots.iter().all(|s| s.needs.is_none()), "{:?}", f.spots.iter().map(|s| (&s.name, &s.needs)).collect::<Vec<_>>());
    }

    #[test]
    fn more_gold_opens_the_rungs_and_the_odds_rise_with_the_time() {
        let (e, m, id) = demo();
        set_money(&e, &id, 1);
        e.set_zero_goal(&id, 250 * G, 14, "short", NOW).unwrap();
        let short = e.zero_goal(&m, Some(&id), NOW).unwrap().unwrap();
        e.set_zero_goal(&id, 250 * G, 14, "long", NOW).unwrap();
        let long = e.zero_goal(&m, Some(&id), NOW).unwrap().unwrap();
        assert!(long.minutes > short.minutes);
        assert!(long.odds.p >= short.odds.p - 0.02, "{} {}", long.odds.p, short.odds.p);
        // With capital the plan buys too.
        set_money(&e, &id, 200 * G);
        let rich = e.zero_goal(&m, Some(&id), NOW).unwrap().unwrap();
        assert!(rich.today.iter().any(|b| b.capital > 0), "{:?}", rich.today);
        let spent: Copper = rich.today.iter().map(|b| b.capital).sum();
        assert!(spent <= (200 * G) as f64 as Copper, "within the gold less the reserve");
    }

    #[test]
    fn nothing_measured_the_plan_measures_first() {
        let (e, m, id) = demo();
        // A twin with no sessions of its own and no herbalism: no pace for
        // its creatures (kills are a character's own).
        let mut twin = e.db().characters().unwrap().into_iter().find(|c| c.id == id).unwrap();
        twin.id = "demo-twin".into();
        twin.professions.clear();
        twin.money = 1;
        e.db().upsert_character(&twin).unwrap();
        e.set_zero_goal("demo-twin", 100 * G, 7, "usual", NOW).unwrap();
        let v = e.zero_goal(&m, Some("demo-twin"), NOW).unwrap().unwrap();
        assert!(!v.odds.measurable, "{:?}", v.odds);
        assert_eq!(v.odds.headline, format!("100g by {}: farm 10 minutes and I'll tell you the odds", day_words(v.deadline, "en")));
        assert!(v.odds.sentence.is_empty() && v.odds.percent.is_empty());
        assert_eq!((v.today[0].gold, v.today[0].minutes), (None, l::MEASURE_MINUTES));
        assert!(v.steps[0].measure && v.steps[0].text.starts_with("Measure: "), "{}", v.steps[0].text);
        // A herb node it lacks the skill for: offered for the lever only.
        assert!(v.activities.iter().filter(|a| a.kind == "gather").all(|a| a.needs.as_deref() == Some("herbalism")));
        // What it can do once without gold is never "not likely even in 120
        // days": nothing farmed, no verdict.
        assert!(!v.odds.headline.contains('%'), "{}", v.odds.headline);
        // A session checked: its real gold an hour stands in.
        e.add_goal_checkpoints("demo-twin", &[l::checkpoint(NOW - 3_600, 40.0, 4 * G, None, 45.0).unwrap()], NOW).unwrap();
        let v = e.zero_goal(&m, Some("demo-twin"), NOW).unwrap().unwrap();
        assert!(v.odds.measurable && v.activities.iter().any(|a| a.basis == "sessions" && a.per_hour == Some(6 * G)), "{:?}", v.activities);
        // A goal far off on those sessions alone: farm and it is worked out
        // again, not "not likely even in 120 days".
        e.set_zero_goal("demo-twin", 9_999 * G, 7, "short", NOW).unwrap();
        let v = e.zero_goal(&m, Some("demo-twin"), NOW).unwrap().unwrap();
        assert_eq!((v.odds.likely_day, v.odds.sentence.as_str()), (None, "Farm for 10 minutes and I'll work it out again at your pace."));
    }

    /// A spot of the list that may make more than the best one farmed is
    /// offered beside the odds, never counted in them.
    #[test]
    fn a_better_spot_is_an_offer_not_part_of_the_odds() {
        use crate::world::{FarmIndex, FarmSpot, FarmedSpot, WorldPlace};
        let s = Settings { language: "en".into(), ..Default::default() };
        let spot = |name: &str, hour: i64, basis: &str| FarmSpot { name: name.into(), hour, basis: basis.into(), place: WorldPlace { zone: Some("Duskwood".into()), ..Default::default() }, ..Default::default() };
        let farmed = |hour: Option<i64>| vec![FarmedSpot { per_hour: hour, ..Default::default() }];
        let index = |spots: Vec<FarmSpot>, hour| FarmIndex { spots, farmed: farmed(hour), ..Default::default() };
        let better = |i: &FarmIndex| better_spot(&s, i);
        assert_eq!(better(&index(vec![spot("Demo Wolf", 2_000, "typical")], Some(1_000))).as_deref(), Some("This may pay more: Demo Wolf · Duskwood. Try it for 10 minutes."));
        assert_eq!(better(&index(vec![spot("Demo Wolf", 1_400, "typical")], Some(1_000))), None, "arithmetic counts for two thirds");
        assert!(better(&index(vec![spot("Demo Wolf", 1_400, "yours")], Some(1_000))).is_some());
        assert_eq!(better(&index(vec![spot("Demo Wolf", 9_000, "here")], Some(1_000))), None, "farmed already");
        assert_eq!(better(&index(vec![spot("Demo Wolf", 9_000, "typical")], None)), None, "nothing measured to compare with");
    }

    #[test]
    fn the_sessions_checked_are_kept_once_and_correct_the_plan() {
        let (e, m, id) = demo();
        let cp = |at: i64, gold: Copper, planned: Copper| l::checkpoint(at, 60.0, gold, Some(planned as f64), 45.0).unwrap();
        assert_eq!(e.add_goal_checkpoints(&id, &[cp(NOW - 7_200, 5 * G, 10 * G), cp(NOW - 3_600, 5 * G, 10 * G)], NOW).unwrap(), 2);
        assert_eq!(e.add_goal_checkpoints(&id, &[cp(NOW - 3_600, 5 * G, 10 * G)], NOW).unwrap(), 0, "once");
        assert_eq!(e.goal_checkpoints(&id).unwrap().len(), 2);
        e.set_zero_goal(&id, 500 * G, 30, "usual", NOW).unwrap();
        let v = e.zero_goal(&m, Some(&id), NOW).unwrap().unwrap();
        assert_eq!((v.realisation.sessions, v.realisation.observed), (2, Some(0.5)));
        assert!((v.realisation.factor - (2.0 / 9.0 * 0.5 + 7.0 / 9.0)).abs() < 1e-12);
        assert_eq!(v.realisation.text, "You make 50% of the plan, over 2 sessions.");
        assert_eq!(v.checkpoints.len(), 2);
    }

    #[test]
    fn the_deadline_is_said_on_its_own_day_whatever_the_hour_it_was_set() {
        let (e, m, id) = demo();
        // Set at 08:00 UTC: the deadline is at 08:00 a week later, that day
        // (as the detail's title and the game say it), not the day before.
        let morning = NOW.div_euclid(DAY) * DAY + 8 * 3_600;
        set_money(&e, &id, 1);
        e.set_zero_goal(&id, 100 * G, 7, "usual", morning).unwrap();
        let v = e.zero_goal(&m, Some(&id), morning + 600).unwrap().unwrap();
        assert_eq!(v.deadline, morning + 7 * DAY);
        let day = day_words(v.deadline + DAY / 2, "en");
        assert!(v.odds.headline.starts_with(&format!("100g by {day}")), "{} ({day})", v.odds.headline);
        // Past it: the deadline of that day has passed.
        let v = e.zero_goal(&m, Some(&id), morning + 8 * DAY).unwrap().unwrap();
        assert!(v.odds.sentence.starts_with(&format!("The deadline of {day} has passed")), "{}", v.odds.sentence);
    }

    #[test]
    fn one_session_is_said_in_the_singular() {
        let s = Settings { language: "en".into(), ..Default::default() };
        let mut a = l::farm_activity("farm:x", "farm", Some(60.0), 100, None, None, Basis::MeasuredHere, 0);
        a.evidence = 1;
        assert_eq!(basis_words(&s, &a), "your pace here (1 session)", "as the addon says it");
        a.evidence = 2;
        assert_eq!(basis_words(&s, &a), "your pace here (2 sessions)");
        let it = Settings { language: "it".into(), ..Default::default() };
        a.evidence = 1;
        assert_eq!(basis_words(&it, &a), "il tuo ritmo qui (1 sessione)");
        let (e, m, id) = demo();
        let cp = l::checkpoint(NOW - 3_600, 60.0, 5 * G, Some(10.0 * G as f64), 45.0).unwrap();
        e.add_goal_checkpoints(&id, &[cp], NOW).unwrap();
        e.set_zero_goal(&id, 500 * G, 30, "usual", NOW).unwrap();
        let v = e.zero_goal(&m, Some(&id), NOW).unwrap().unwrap();
        assert_eq!(v.realisation.text, "You make 50% of the plan, over 1 session.");
    }

    #[test]
    fn the_addons_goal_and_its_sessions_come_with_the_import() {
        let (e, _m, _) = demo();
        let text = include_str!("../../../fixtures/farm_sessions.lua").replacen(
            "\t\t\t[\"faction\"] = \"Alliance\",",
            "\t\t\t[\"faction\"] = \"Alliance\",\n\t\t\t[\"goal\"] = { [\"t\"] = 1000000, [\"d\"] = 14, [\"chip\"] = \"long\", [\"at\"] = 1796390000, [\"cp\"] = { \"1796380000:300:25000:20000:90\", \"1796385000:60:900:-:90\", \"1796386000:45:900:-:90\", \"bad\" } },",
            1,
        );
        let r = e.import_saved_variables(&text, NOW).unwrap();
        assert_eq!(r.goal_sessions, 2, "{r:?}");
        let id = "Player-1403-0A1B2C3D";
        assert_eq!(e.zero_goal_spec(id).unwrap().map(|s| (s.target, s.days, s.chip, s.set_at)), Some((1_000_000, 14, "long".to_string(), 1_796_390_000)));
        let cps = e.goal_checkpoints(id).unwrap();
        assert_eq!(cps.iter().map(|c| (c.at, c.minutes, c.gold, c.planned)).collect::<Vec<_>>(), vec![(1_796_380_000, 30.0, 25_000, Some(20_000)), (1_796_385_000, 6.0, 900, None)], "a session under 5 minutes is none");
        // An older goal of the addon does not replace a newer one set here.
        e.set_zero_goal(id, 50 * G, 7, "short", NOW).unwrap();
        e.import_saved_variables(&text, NOW).unwrap();
        assert_eq!(e.zero_goal_spec(id).unwrap().map(|s| s.target), Some(50 * G));
        // Cleared in game before the goal set here: it stays; after it: it goes.
        let cleared = |at: i64| include_str!("../../../fixtures/farm_sessions.lua").replacen("\t\t\t[\"faction\"] = \"Alliance\",", &format!("\t\t\t[\"faction\"] = \"Alliance\",\n\t\t\t[\"goalOff\"] = {at},"), 1);
        e.import_saved_variables(&cleared(NOW - 60), NOW).unwrap();
        assert_eq!(e.zero_goal_spec(id).unwrap().map(|s| s.target), Some(50 * G));
        e.import_saved_variables(&cleared(NOW + 60), NOW + 120).unwrap();
        assert!(e.zero_goal_spec(id).unwrap().is_none());
        assert_eq!(e.zero_goal_cleared(id).unwrap(), Some(NOW + 60));
        // The addon's goal set before that clear does not come back.
        e.import_saved_variables(&text, NOW + 180).unwrap();
        assert!(e.zero_goal_spec(id).unwrap().is_none());
    }

    #[test]
    fn the_goal_set_here_reaches_the_game_and_the_newest_wins() {
        let (e, m, id) = demo();
        e.set_zero_goal(&id, 100 * G, 14, "long", NOW).unwrap();
        let spec = ZeroGoalSpec { character_id: id.clone(), target: 100 * G, days: 14, chip: "long".into(), set_at: NOW, ..Default::default() };
        let p = e.addon_payload(&m, None, &[], NOW).unwrap();
        let lists = p.characters.iter().find(|c| c.character_id == id).expect("the character's lists");
        assert_eq!(lists.goal, Some(GoalExport::Set(spec.clone())));
        let text = crate::addon_data::render(&p);
        assert!(text.contains(&format!("\t\t\tgoal = {{ t = {}, d = 14, chip = \"long\", at = {NOW} }},", 100 * G)), "the goal written for Goal.lua");
        // Cleared here: the addon is told when.
        e.clear_zero_goal(&id, NOW + 60).unwrap();
        assert_eq!(e.goal_export(&id).unwrap(), Some(GoalExport::Cleared(NOW + 60)));
        let text = crate::addon_data::render(&e.addon_payload(&m, None, &[], NOW + 60).unwrap());
        assert!(text.contains(&format!("\t\t\tgoal = {{ off = {} }},", NOW + 60)));
        // A goal of the addon set before that clear does not come back;
        // one set after it does.
        assert!(!e.keep_addon_goal(&ZeroGoalSpec { set_at: NOW + 30, ..spec.clone() }).unwrap());
        assert!(e.zero_goal_spec(&id).unwrap().is_none());
        assert!(e.keep_addon_goal(&ZeroGoalSpec { set_at: NOW + 120, target: 50 * G, ..spec.clone() }).unwrap());
        assert_eq!(e.goal_export(&id).unwrap(), Some(GoalExport::Set(ZeroGoalSpec { set_at: NOW + 120, target: 50 * G, ..spec.clone() })));
        // Cleared in game before that goal: it stays; after it: it goes.
        assert!(!e.keep_addon_clear(&id, NOW + 90).unwrap());
        assert!(e.zero_goal_spec(&id).unwrap().is_some());
        assert!(e.keep_addon_clear(&id, NOW + 200).unwrap());
        assert_eq!(e.goal_export(&id).unwrap(), Some(GoalExport::Cleared(NOW + 200)));
        // Set here again later: it wins over the clear.
        e.set_zero_goal(&id, 250 * G, 30, "short", NOW + 300).unwrap();
        assert!(matches!(e.goal_export(&id).unwrap(), Some(GoalExport::Set(s)) if s.target == 250 * G && s.set_at == NOW + 300));
        // A character with neither: nothing written.
        assert_eq!(e.goal_export("Player-0-none").unwrap(), None);
    }

    /// The same figures as test_goal.lua's.
    #[test]
    fn recent_sessions_count_more_in_the_pace_elsewhere() {
        let (e, _, _) = demo();
        let who = "demo-another".to_string();
        let session = |days: i64, active_secs: i64, kills: u64, level: Option<u32>| {
            let ended_at = NOW - days * 86_400;
            session::FarmSession {
                character_id: who.clone(),
                started_at: ended_at - active_secs,
                ended_at,
                map_id: 1429,
                active_secs,
                kills,
                sources: vec![session::SessionSource { key: "c990701".into(), count: kills, coins: 0, items: vec![] }],
                level,
                ..Default::default()
            }
        };
        e.db().upsert_farm_sessions(&[session(0, 300, 10, None)], "addon").unwrap();
        assert_eq!(e.pooled_paces(&who, 38, NOW).unwrap().get("kill"), None, "five minutes are no pace");
        e.db().upsert_farm_sessions(&[session(0, 1_800, 60, None), session(14, 1_800, 30, None)], "addon").unwrap();
        let sessions: Vec<_> = e.db().farm_sessions(None, 0).unwrap().into_iter().filter(|s| s.0.character_id == who).collect();
        assert_eq!(sessions.len(), 3);
        // (The five minutes are in it too: 10 kills in 300 s today.)
        let want = (30.0 * 0.25 + 60.0 + 10.0) * 3_600.0 / (1_800.0 * 0.25 + 1_800.0 + 300.0);
        let got = e.pooled_paces(&who, 38, NOW).unwrap()["kill"];
        assert!((got - want).abs() < 1e-9, "{got} against {want}");
        // The same at levels: those of ten levels below weigh a quarter.
        e.db().upsert_farm_sessions(&[session(0, 300, 10, Some(38)), session(0, 1_800, 60, Some(38)), session(14, 1_800, 30, Some(28))], "addon").unwrap();
        let want = (30.0 * 0.25 * 0.25 + 60.0 + 10.0) * 3_600.0 / (1_800.0 * 0.25 * 0.25 + 1_800.0 + 300.0);
        let got = e.pooled_paces(&who, 38, NOW).unwrap()["kill"];
        assert!((got - want).abs() < 1e-9, "{got} against {want}");
    }

    #[test]
    fn an_item_wanted_is_the_goal_and_the_game_follows_its_price() {
        let (e, m, id) = demo();
        set_money(&e, &id, 1);
        let item = {
            let settings = e.settings().unwrap();
            let db = e.db();
            let (_, book) = crate::analysis::book_for(&db, &settings, &m).unwrap().unwrap();
            let q = book.quotes().filter(|q| q.min_buyout > G).min_by_key(|q| (q.min_buyout, q.item_id)).expect("something over a gold on sale").clone();
            (q.item_id, q.min_buyout)
        };
        e.set_item_goal(&m, Some(&id), item.0, NOW).unwrap();
        let spec = e.zero_goal_spec(&id).unwrap().unwrap();
        assert_eq!((spec.item_id, spec.target, spec.first_target, spec.reached_at), (Some(item.0), item.1, None, None));
        assert!(l::DEADLINE_DAYS.contains(&spec.days));
        assert_eq!(e.goal_presets(&m, Some(&id), NOW).unwrap().goal_item, Some(item.0));
        let v = e.zero_goal(&m, Some(&id), NOW).unwrap().unwrap();
        let name = e.item_names(&[item.0]).unwrap().remove(&item.0).unwrap();
        assert_eq!(v.name, format!("{name} ({})", coins("en", item.1)));
        assert!(v.odds.headline.starts_with(&v.name), "{}", v.odds.headline);
        // To the game with the item.
        let text = crate::addon_data::render(&e.addon_payload(&m, None, &[], NOW).unwrap());
        assert!(text.contains(&format!("at = {NOW}, i = {} }},", item.0)), "the item goes with the goal");
        // Its deadline changed here: the item stays; another amount: it goes.
        e.set_zero_goal(&id, item.1, 30, "long", NOW + 10).unwrap();
        assert_eq!(e.zero_goal_spec(&id).unwrap().unwrap().item_id, Some(item.0));
        // The game followed its price, from the same start.
        let moved = ZeroGoalSpec { target: item.1 * 2, first_target: Some(item.1), ..e.zero_goal_spec(&id).unwrap().unwrap() };
        assert!(e.keep_addon_goal(&moved).unwrap());
        let v = e.zero_goal(&m, Some(&id), NOW + 20).unwrap().unwrap();
        assert_eq!((v.target, v.moved.as_str()), (item.1 * 2, format!("Its price moved: {}, it was {} when you chose it.", coins("en", item.1 * 2), coins("en", item.1)).as_str()));
        // Its gold was there, then spent on it: reached, no steps left.
        assert!(e.keep_addon_goal(&ZeroGoalSpec { reached_at: Some(NOW + 30), ..moved.clone() }).unwrap());
        let v = e.zero_goal(&m, Some(&id), NOW + 40).unwrap().unwrap();
        assert!(v.odds.headline.starts_with("Goal reached: ") && v.odds.sentence.is_empty() && v.steps.is_empty() && v.stages.is_empty() && v.levers.is_empty() && v.longer.is_none(), "{}", v.odds.headline);
        assert_eq!(e.goal_presets(&m, Some(&id), NOW + 40).unwrap().goal_item, None);
        assert!(e.zero_goal_steps(&m, Some(&id), 3, NOW + 40).unwrap().is_empty());
        e.set_zero_goal(&id, item.1 * 2, 30, "long", NOW + 50).unwrap();
        assert_eq!(e.zero_goal_spec(&id).unwrap().unwrap().item_id, None, "a goal reached lends its item to none");
        // With the gold, or without a price: said, nothing set.
        set_money(&e, &id, item.1);
        assert!(e.set_item_goal(&m, Some(&id), item.0, NOW).unwrap_err().to_string().starts_with("You have the gold already"));
        assert!(e.set_item_goal(&m, Some(&id), 999_999_999, NOW).unwrap_err().to_string().starts_with("Nobody sells it"));
    }

    #[test]
    fn the_goals_that_ended_come_with_the_import_and_answer_for_the_odds() {
        let (e, _m, _) = demo();
        let id = "Player-1403-0A1B2C3D";
        let day = |n: i64| NOW - n * DAY;
        let text = |goals: &str| include_str!("../../../fixtures/farm_sessions.lua").replacen("\t\t\t[\"faction\"] = \"Alliance\",", &format!("\t\t\t[\"faction\"] = \"Alliance\",\n\t\t\t[\"goals\"] = {{ {goals} }},"), 1);
        let first = format!("\"{}:{}:r:1000000:1:14:65:12:460:-\", \"{}:{}:m:5000000:300:7:80:-:-:15210\", \"bad\", \"1:2:x:3:4:5:6:7:8:9\"", day(60), day(51), day(50), day(43));
        e.import_saved_variables(&text(&first), NOW).unwrap();
        let past = e.past_goals(id).unwrap();
        assert_eq!(past.iter().map(|g| (g.how, g.target, g.gold, g.p, g.minutes, g.item_id)).collect::<Vec<_>>(), vec![(l::GoalEnd::Reached, 100 * G, Some(1), Some(0.65), Some(460.0), None), (l::GoalEnd::Missed, 500 * G, Some(300), Some(0.8), None, Some(15210))], "the damaged ones left out");
        // Again, with one more: once each.
        let second = format!("{first}, \"{}:{}:c:2500000:300:7:-:-:90:-\"", day(40), day(38));
        e.import_saved_variables(&text(&second), NOW + 60).unwrap();
        assert_eq!(e.past_goals(id).unwrap().len(), 3);
        let (views, record) = e.past_views(&e.settings().unwrap(), id).unwrap();
        assert_eq!(record, "Your goals: 1 of 2 reached; at the start I said, on average: 75% (1 dropped before the end)");
        assert_eq!(views[0].text, "250g: dropped after 2 days, 1 h 30 min of play");
        assert!(views[1].text.ends_with(": not reached in 7 days · at the start I said: 80%"), "{}", views[1].text);
        assert_eq!(views[2].text, "100g: reached in 9 days, 7 h 40 min of play · at the start I said: 65%");
        // Past 400 days they go.
        assert!(l::keep_past(&e.past_goals(id).unwrap(), NOW + 400 * DAY).is_empty());
    }

    #[test]
    fn every_characters_goal_reaches_the_game_past_the_lists_and_without_prices() {
        let (e, m, id) = demo();
        let me = e.db().characters().unwrap().into_iter().find(|c| c.id == id).unwrap();
        // Twelve characters of the house played since: the goal's
        // character is past the ones that get lists.
        for i in 0..12 {
            let mut c = me.clone();
            c.id = format!("Player-1-ALT{i:02}");
            c.name = format!("Alt{i}");
            c.updated_at = me.updated_at + 10 + i;
            e.db().upsert_character(&c).unwrap();
        }
        // An older one with its goal removed here, one of the other faction.
        let mut gone = me.clone();
        gone.id = "Player-1-GONE".into();
        gone.updated_at = me.updated_at - 10;
        e.db().upsert_character(&gone).unwrap();
        let mut horde = me.clone();
        horde.id = "Player-1-HORDE".into();
        horde.faction = "Horde".into();
        horde.updated_at = me.updated_at - 20;
        e.db().upsert_character(&horde).unwrap();
        assert!(!horde.trades_in(&m));
        e.set_zero_goal(&id, 100 * G, 14, "long", NOW).unwrap();
        e.set_zero_goal(&gone.id, 50 * G, 7, "short", NOW - 60).unwrap();
        e.clear_zero_goal(&gone.id, NOW - 30).unwrap();
        e.set_zero_goal(&horde.id, 50 * G, 7, "short", NOW).unwrap();
        let p = e.addon_payload(&m, None, &[], NOW).unwrap();
        assert!(!p.characters.iter().any(|c| c.character_id == id), "past the twelve with lists");
        let text = crate::addon_data::render(&p);
        let vars = capital_savedvars::lua::parse_file(&text).unwrap();
        let chars = vars["AzerothCapitalAppData"].as_table().unwrap().get("chars").unwrap().as_table().unwrap();
        let mine = chars.get(&id).expect("the goal's character").as_table().unwrap();
        let goal = mine.get("goal").unwrap().as_table().unwrap();
        assert_eq!((goal.get("t").and_then(|v| v.as_i64()), goal.get("chip").and_then(|v| v.as_str()), goal.get("at").and_then(|v| v.as_i64())), (Some(100 * G), Some("long"), Some(NOW)));
        for list in ["shopping", "posts", "crafts", "carry", "leveling"] {
            assert!(mine.get(list).and_then(|v| v.as_table()).is_some_and(|t| t.entries.is_empty()), "{list}: none, as for a character without lists");
        }
        let off = chars.get("Player-1-GONE").unwrap().as_table().unwrap().get("goal").unwrap().as_table().unwrap();
        assert_eq!(off.get("off").and_then(|v| v.as_i64()), Some(NOW - 30), "a removal too");
        assert!(chars.get("Player-1-HORDE").is_none(), "another house's character is not written here");
        assert!(chars.get("Player-1-ALT00").is_some_and(|v| v.as_table().unwrap().get("goal").is_none()), "nothing for a character without a goal");
        // Without prices the app writes no lists at all: the goals still go.
        let bare = Engine::in_memory(std::sync::Arc::new(capital_sources::http::MockClient::new())).unwrap();
        bare.db().upsert_character(&me).unwrap();
        bare.set_zero_goal(&id, 250 * G, 30, "usual", NOW).unwrap();
        let text = crate::addon_data::render(&bare.addon_payload(&m, None, &[], NOW).unwrap());
        assert!(text.contains(&format!("\t\t\tgoal = {{ t = {}, d = 30, chip = \"usual\", at = {NOW} }},", 250 * G)), "{text}");
    }

    #[test]
    fn the_play_time_changed_in_game_reaches_the_app() {
        let (e, _m, _) = demo();
        let id = "Player-1403-0A1B2C3D";
        let at = 1_796_390_000;
        // The goal set here, taken by the game with the same start.
        e.set_zero_goal(id, 100 * G, 14, "usual", at).unwrap();
        // Its play time changed in game: Goal.lua keeps the deadline (the
        // same `at`) when only the play time changes.
        let text = include_str!("../../../fixtures/farm_sessions.lua").replacen(
            "\t\t\t[\"faction\"] = \"Alliance\",",
            &format!("\t\t\t[\"faction\"] = \"Alliance\",\n\t\t\t[\"goal\"] = {{ [\"t\"] = {}, [\"d\"] = 14, [\"chip\"] = \"long\", [\"at\"] = {at} }},", 100 * G),
            1,
        );
        e.import_saved_variables(&text, NOW).unwrap();
        assert_eq!(e.zero_goal_spec(id).unwrap().map(|s| (s.target, s.days, s.chip, s.set_at)), Some((100 * G, 14, "long".to_string(), at)), "the game's play time, the deadline where it was");
        assert!(matches!(e.goal_export(id).unwrap(), Some(GoalExport::Set(s)) if s.chip == "long"), "written back as the game has it");
        // The same goal again: nothing changes; another target or deadline
        // with the same start is not the game's play time.
        assert!(!e.keep_addon_goal(&ZeroGoalSpec { character_id: id.into(), target: 100 * G, days: 14, chip: "long".into(), set_at: at, ..Default::default() }).unwrap());
        assert!(!e.keep_addon_goal(&ZeroGoalSpec { character_id: id.into(), target: 250 * G, days: 14, chip: "short".into(), set_at: at, ..Default::default() }).unwrap());
        // A goal changed here since: the game's older one does not come back.
        e.set_zero_goal(id, 100 * G, 14, "short", at + 60).unwrap();
        e.import_saved_variables(&text, NOW).unwrap();
        assert_eq!(e.zero_goal_spec(id).unwrap().map(|s| (s.chip, s.set_at)), Some(("short".to_string(), at + 60)));
    }
}

