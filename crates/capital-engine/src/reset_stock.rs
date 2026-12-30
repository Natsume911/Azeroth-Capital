//! The stock for the reset: what to have ready for the raid week that
//! starts at the next weekly reset of the market's region, how many, how
//! to post it, what it should bring and what is at risk if prices fall
//! back to where they stood before the raids.
//!
//! * **The week**: day 0 is the 24 hours after the next reset
//!   ([`crate::events::next_reset`]), then days 1 to 6; a day is named by
//!   the weekday it starts on, at the reset's hour (UTC).
//! * **What**: the recipes the market's characters know whose product is a
//!   consumable (or ammunition), or an item a raid opening (started in the
//!   last four weeks or coming in the next three) is expected to raise; and
//!   what the characters already hold of those products. Not materials:
//!   the stock advice has them.
//! * **How many**: the planner's own rule over the seven days of the raid
//!   week at the user's share of the sales, what the characters hold (bags,
//!   banks, mail) and still have on auction taking its share first; what
//!   today's plan crafts of it counts toward the stock. The gold is the
//!   one today's plan leaves free: the character's, less the reserve, less
//!   what today's plan spends on its other lines (its crafts of these
//!   products are the stock's own). The stock is not added to today's
//!   number: it is the week's, and its texts say so.
//! * **How to post**: in lots that a day's share of the sales can take, one
//!   a day, at most seven; on a day of the week only when the weekly rhythm
//!   passed its gate ([`capital_core::weekly`]), never otherwise, and,
//!   where the house's own sales by day are measured (the hourly scans),
//!   only on a day that sells at least as much as the average day; the
//!   lots stay sized on the average day's share.
//! * **What it should bring**: each line's range when it sells: from now,
//!   the reset is one to seven days away and its lots go one a day after
//!   it, so a line sells on average the days to the reset, plus the middle
//!   of its lots, plus half a day on. Up to seven days, the house's price
//!   band measured at seven days; beyond, the one at fourteen; each only
//!   when it passed its own coverage test (never the three-day one, too
//!   narrow for goods sold that far on); otherwise the mean alone, said to
//!   have no range and why (two weeks ahead needs about 48 days of prices
//!   kept: with fewer it never can be measured, and it says so). Around
//!   the price expected within the week,
//!   with the seed every page draws with; the plan's range is the sum of
//!   its lines scenario by scenario, as today's.
//! * **What is at risk**: what the stock would bring less if prices went
//!   back to where they stood when the run-up to the raids began (the
//!   market value then, from the stored history); when that base is no
//!   longer in the history, it says so and gives no number.
//!
//! The "like last time" path of an item's chart ([`Engine::last_time_path`])
//! is the move the previous event of the same kind made, applied to today's
//! price: what the last event did, not a forecast.

use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};

use serde::{Deserialize, Serialize};

use capital_core::calibration::{CalRow, TWO_WEEK_HORIZON, WEEK_HORIZON};
use capital_core::character::Location;
use capital_core::crafting::{evaluate_all, CraftEvaluation};
use capital_core::market::MarketKey;
use capital_core::money::Copper;
use capital_core::outcome::{item_class, key, lot_sample_through, whole_gold, Draws, Evidence, Outcome, Sample, SCENARIOS, SEED};
use capital_core::planner::{plan_with, PlanContext, PlannedCraft, PlannerParams, QuantityLimit};
use capital_core::weekly::{self, Profile, RhythmGate, RhythmState, SalesShares, WEEK};
use capital_core::{ItemId, Timestamp, DAY};

use crate::analysis::{applied_risk, book_for, known_in_market, offered_recipes, tr, QUANTITY_RULE};
use crate::calibrate::TWO_WEEK_MIN_DAYS;
use crate::clock::LocalClock;
use crate::event_study::{EXPECTED_DOWN, EXPECTED_UP, FROM_DAY, TO_DAY};
use crate::events::{next_reset, value_at, DatedEvent, Expect};
use crate::views::{MarketFilter, MarketSort};
use crate::{Engine, Result, Settings};
use crate::i18n::{text, text_with, trf};

/// Days of the raid week.
const WEEK_DAYS: f64 = 7.0;
/// Item classes whose products are stocked for the week, as the catalogue
/// names them (`Consumable` from both sources; `Projectile`, ammunition).
pub const CLASSES: [&str; 2] = ["consumable", "projectile"];
/// Raid openings whose watched items are stocked: started this recently,
/// or starting this soon.
const RAID_SINCE: Timestamp = 28 * DAY;
const RAID_AHEAD: Timestamp = 21 * DAY;
/// Lots of a week at most: one a day.
const MAX_LOTS: u64 = 7;
/// The most traded consumables the rhythm's group adds to the candidates.
const RHYTHM_UNIVERSE: u32 = 300;
/// Weeks of history the rhythm reads at most.
const RHYTHM_WEEKS: i64 = 12;
/// The rhythm is measured again at most this often.
const RHYTHM_EVERY: Timestamp = DAY;
/// Days around an event the "like last time" path is drawn for.
const PATH_DAYS: i64 = 14;
/// The salt of the stock's draws ([`capital_core::outcome::key`]).
const DRAW_SALT: u32 = 6;
/// A day named by the rhythm must be worth this much over the week
/// (percent, rounded).
const MIN_DAY_PCT: f64 = 1.0;
/// Weeks of the scans' sales read for the share of each day (the scans
/// are kept 30 days).
const SALES_WEEKS: i64 = 5;
/// The least a line of the stock must be expected to bring over the week:
/// under a gold it is not worth stocking for the reset.
const MIN_LINE_GAIN: Copper = 10_000;

/// Whether a line of the stock is worth advising: its expected gain over
/// the week a gold at least ([`MIN_LINE_GAIN`]) and, with a band, its lower
/// end above nothing. A line whose gain is about zero («43× Basic Campfire
/// Kit» for «circa 0 g (tra 0 e 1)») is no stock: neither said nor sent to
/// the game, where it would make a bank or mail errand.
fn worth_stocking(o: &Outcome) -> bool {
    o.mean >= MIN_LINE_GAIN && !matches!(o.p10, Some(p) if p <= 0)
}

// ------------------------------------------------------------------ words

/// A weekday's name (Monday = 0) in a language.
pub fn weekday_name(day: usize, lang: &str) -> String {
    match day % 7 {
        0 => text(lang, "lunedì", "Monday"),
        1 => text(lang, "martedì", "Tuesday"),
        2 => text(lang, "mercoledì", "Wednesday"),
        3 => text(lang, "giovedì", "Thursday"),
        4 => text(lang, "venerdì", "Friday"),
        5 => text(lang, "sabato", "Saturday"),
        _ => text(lang, "domenica", "Sunday"),
    }
}

/// A weekday's short name (Monday = 0) in a language.
fn weekday_short(day: usize, lang: &str) -> String {
    match day % 7 {
        0 => text(lang, "lun", "Mon"),
        1 => text(lang, "mar", "Tue"),
        2 => text(lang, "mer", "Wed"),
        3 => text(lang, "gio", "Thu"),
        4 => text(lang, "ven", "Fri"),
        5 => text(lang, "sab", "Sat"),
        _ => text(lang, "dom", "Sun"),
    }
}

/// A month's name (January = 0) in a language.
pub(crate) fn month_name(m: usize, lang: &str) -> String {
    match m % 12 {
        0 => text(lang, "gennaio", "January"),
        1 => text(lang, "febbraio", "February"),
        2 => text(lang, "marzo", "March"),
        3 => text(lang, "aprile", "April"),
        4 => text(lang, "maggio", "May"),
        5 => text(lang, "giugno", "June"),
        6 => text(lang, "luglio", "July"),
        7 => text(lang, "agosto", "August"),
        8 => text(lang, "settembre", "September"),
        9 => text(lang, "ottobre", "October"),
        10 => text(lang, "novembre", "November"),
        _ => text(lang, "dicembre", "December"),
    }
}

/// A month's short name (January = 0) in a language.
pub(crate) fn month_short(m: usize, lang: &str) -> String {
    match m % 12 {
        0 => text(lang, "gen", "Jan"),
        1 => text(lang, "feb", "Feb"),
        2 => text(lang, "mar", "Mar"),
        3 => text(lang, "apr", "Apr"),
        4 => text(lang, "mag", "May"),
        5 => text(lang, "giu", "Jun"),
        6 => text(lang, "lug", "Jul"),
        7 => text(lang, "ago", "Aug"),
        8 => text(lang, "set", "Sep"),
        9 => text(lang, "ott", "Oct"),
        10 => text(lang, "nov", "Nov"),
        _ => text(lang, "dic", "Dec"),
    }
}

/// The weekday of a moment in UTC, Monday = 0 (1970-01-01 was a Thursday).
pub fn weekday(at: Timestamp) -> usize {
    (at.div_euclid(DAY) + 3).rem_euclid(7) as usize
}

/// The month (0-11) and day of the month of a moment, in UTC.
pub(crate) fn month_day(at: Timestamp) -> (usize, i64) {
    let z = at.div_euclid(DAY) + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    ((m - 1) as usize, d)
}

/// "16 dicembre", "16 December" (UTC).
pub fn date_words(at: Timestamp, lang: &str) -> String {
    let (m, d) = month_day(at);
    text_with(lang, "{day} {month}", "{day} {month}", &[("day", &d), ("month", &month_name(m, lang))])
}

/// "mercoledì 16 dicembre, 05:00" and "mer 16 dic, 05:00", in the player's
/// own time zone.
fn when_words(at: Timestamp, clock: &LocalClock, lang: &str) -> (String, String) {
    let h = clock.hour(at);
    let at = clock.local(at);
    let (wd, (m, d)) = (weekday(at), month_day(at));
    (
        text_with(lang, "{weekday} {date}, {hour}", "{weekday} {date}, {hour}", &[("weekday", &weekday_name(wd, lang)), ("date", &date_words(at, lang)), ("hour", &h)]),
        text_with(lang, "{weekday} {day} {month}, {hour}", "{weekday} {day} {month}, {hour}", &[("weekday", &weekday_short(wd, lang)), ("day", &d), ("month", &month_short(m, lang)), ("hour", &h)]),
    )
}

/// "il mercoledì", "la domenica"; "Wednesday".
fn the_day(wd: usize, lang: &str) -> String {
    match wd % 7 {
        0 => text(lang, "il lunedì", "Monday"),
        1 => text(lang, "il martedì", "Tuesday"),
        2 => text(lang, "il mercoledì", "Wednesday"),
        3 => text(lang, "il giovedì", "Thursday"),
        4 => text(lang, "il venerdì", "Friday"),
        5 => text(lang, "il sabato", "Saturday"),
        _ => text(lang, "la domenica", "Sunday"),
    }
}

/// "il primo mercoledì", "la prima domenica"; "Wednesday".
fn the_first_day(wd: usize, lang: &str) -> String {
    match wd % 7 {
        0 => text(lang, "il primo lunedì", "Monday"),
        1 => text(lang, "il primo martedì", "Tuesday"),
        2 => text(lang, "il primo mercoledì", "Wednesday"),
        3 => text(lang, "il primo giovedì", "Thursday"),
        4 => text(lang, "il primo venerdì", "Friday"),
        5 => text(lang, "il primo sabato", "Saturday"),
        _ => text(lang, "la prima domenica", "Sunday"),
    }
}

/// A percentage with its Italian article: "l'8 %", "l'11 %", "il 12 %".
fn pct_it(p: i64) -> String {
    if p == 1 || p == 11 || p.to_string().starts_with('8') { format!("l'{p} %") } else { format!("il {p} %") }
}

/// The head line: "Per il reset di mercoledì 16 dicembre (05:00): circa
/// 120 g (tra 80 e 160)"; without a band the mean, said to have none,
/// never an invented one; "nothing to prepare" for a plan with no line.
pub fn headline_in(language: &str, reset_at: Timestamp, clock: &LocalClock, o: &Outcome, lines: usize) -> String {
    if lines == 0 {
        return text(language, "Per il reset: niente da preparare", "For the reset: nothing to prepare");
    }
    let h = clock.hour(reset_at);
    let reset_at = clock.local(reset_at);
    let wd = weekday(reset_at);
    let when = text_with(language, "{weekday} {date} ({hour})", "{weekday} {date} ({hour})", &[("weekday", &weekday_name(wd, language)), ("date", &date_words(reset_at, language)), ("hour", &h)]);
    match (o.p10, o.p50, o.p90) {
        (Some(lo), Some(mid), Some(hi)) => {
            let (lo, mid, hi) = (whole_gold(lo), whole_gold(mid), whole_gold(hi));
            text_with(language, "Per il reset di {when}: circa {mid} g (tra {lo} e {hi})", "For the reset on {when}: about {mid}g ({lo} to {hi})", &[("when", &when), ("mid", &mid), ("lo", &lo), ("hi", &hi)])
        }
        _ => {
            let mean = whole_gold(o.mean);
            text_with(language, "Per il reset di {when}: circa {mean} g (senza fascia)", "For the reset on {when}: about {mean}g (no range)", &[("when", &when), ("mean", &mean)])
        }
    }
}

/// The head line's amount alone, capitalised: "Circa 11 g (tra 7 e 17)",
/// "Circa 46 g (senza fascia)", "Niente da preparare".
pub fn amount_in(language: &str, o: &Outcome, lines: usize) -> String {
    if lines == 0 {
        return text(language, "Niente da preparare", "Nothing to prepare");
    }
    match (o.p10, o.p50, o.p90) {
        (Some(lo), Some(mid), Some(hi)) => {
            let (lo, mid, hi) = (whole_gold(lo), whole_gold(mid), whole_gold(hi));
            text_with(language, "Circa {mid} g (tra {lo} e {hi})", "About {mid}g ({lo} to {hi})", &[("mid", &mid), ("lo", &lo), ("hi", &hi)])
        }
        _ => {
            let mean = whole_gold(o.mean);
            text_with(language, "Circa {mean} g (senza fascia)", "About {mean}g (no range)", &[("mean", &mean)])
        }
    }
}

/// Lots of `units` a day's share of the sales can take (`absorb` units a
/// day), on listings of `hours`: each about what the listing's length
/// absorbs, a day's worth at least, at most seven of them. (lots, size)
pub fn lots(units: u64, absorb: f64, hours: u32) -> (u64, u64) {
    if units == 0 {
        return (0, 0);
    }
    let absorb = if absorb.is_finite() { absorb.max(0.0) } else { 0.0 };
    let per_lot = (absorb * f64::from(hours.max(1)) / 24.0).max(absorb).ceil().max(1.0) as u64;
    match units.div_ceil(per_lot) {
        1 => (1, units),
        n if n > MAX_LOTS => (MAX_LOTS, units.div_ceil(MAX_LOTS)),
        n => (n, per_lot),
    }
}

// ------------------------------------------------------------------- views

/// One day of the raid week.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ResetDay {
    /// 0 = the 24 hours after the reset.
    pub day: u8,
    pub starts_at: Timestamp,
    /// The weekday it starts on, in the app's language.
    pub weekday: String,
}

/// A line of the stock for the reset: one product.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ResetLine {
    /// `craft` (some to make) or `sell` (only what is held).
    pub kind: String,
    pub item_id: ItemId,
    /// The recipe that makes it (0: none planned).
    pub spell_id: u32,
    pub name: String,
    /// The week's target in units: the user's share of seven days of the
    /// product's sales.
    pub target: u64,
    /// Units held in bags, banks and mailboxes, and still on auction.
    pub held: u64,
    pub listed: u64,
    /// Units the week's plan makes (crafts of it), of which today's plan
    /// crafts some already; what is left after today's.
    pub to_make: u64,
    pub crafts: u32,
    pub in_today: u64,
    pub left: u64,
    /// Units to post (held and to make): in lots, one a day.
    pub units: u64,
    pub lots: u64,
    pub lot_size: u64,
    /// The listing length of the duration advice (2, 8 or 24 hours).
    pub duration: Option<u32>,
    pub sold_per_day: f64,
    /// Units a day the user's share of the sales takes.
    pub absorb_per_day: f64,
    /// With the rhythm in use: the day of the raid week it usually costs
    /// most (0 = the day after the reset), its weekday and by how much over
    /// the week (percent).
    pub best_day: Option<u8>,
    pub best_weekday: Option<String>,
    pub day_pct: Option<f64>,
    /// With the rhythm in use, the measured share of the week's sales of
    /// the day it picked (the average day: a seventh); none when the
    /// house's sales by day are not measured. Under a seventh, no day.
    pub day_sales_share: Option<f64>,
    /// Days from now it sells on average (to the reset, the middle of its
    /// lots, half a day), and the horizon of the band it draws from (7 up
    /// to a week, else 14).
    pub sale_days: f64,
    pub band_days: u32,
    /// What the line should bring over the week: the crafts less their
    /// materials, what is held over a merchant's price, less the deposits
    /// expected to be lost.
    pub outcome: Outcome,
    /// The price a unit is expected to fetch within the week, the market
    /// value when the run-up to the raids began, and what the units to post
    /// would bring less at that price (after the cut).
    pub expected_price: Option<Copper>,
    pub base_price: Option<Copper>,
    pub risk: Option<Copper>,
    /// A batch: the planner's reason for its size (`share`, `cash`, `max`,
    /// `materials`, `cooldown`, `price`, `liquidity`); a sale: why nothing
    /// is made (`owned`, `saturated`, `crumbs`, `low_demand`, `no_gain`).
    pub limit: Option<String>,
    /// The line in sentences: how many and why, how to post, the day.
    pub why: String,
    pub make_text: String,
    pub post_text: String,
    pub day_text: Option<String>,
    /// The fall-back risk in a sentence, or why there is no number.
    pub risk_text: String,
}

/// The weekly rhythm's gate, as the stock uses it.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct RhythmInfo {
    /// `on`, `few`, `worse`.
    pub state: String,
    pub cases: u32,
    pub tested_weeks: u32,
    pub weeks_used: u32,
    /// Weeks used that started after the raids opened.
    pub after_raid: u32,
    pub items: u32,
    /// The mean gain of the day picked and the lower bound of its 80 %
    /// interval, percent.
    pub gain_pct: Option<f64>,
    pub low_pct: Option<f64>,
    pub measured_at: Option<Timestamp>,
    /// The conventions: the group's weeks an item's own profile weighs
    /// against, the gain asked (percent), the cases and weeks asked.
    pub shrink_weeks: f64,
    pub min_gain_pct: f64,
    pub min_cases: u32,
    pub min_weeks: u32,
    pub text: String,
}

/// The stock for the reset ([module docs](self)).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct ResetStock {
    pub market: String,
    pub character: Option<String>,
    pub reset_at: Timestamp,
    pub days: Vec<ResetDay>,
    /// "mercoledì 16 dicembre, 04:00 UTC" and "mer 16 dic, 04:00 UTC".
    pub when: String,
    pub when_short: String,
    /// The head line, ready to show; where the number comes from.
    pub headline: String,
    /// The head line without the reset's date, for a page whose title
    /// already says it: "Circa 11 g (tra 7 e 17)".
    pub amount: String,
    pub evidence_text: String,
    /// The house's price bands ahead the lines draw from (seven days, or
    /// fourteen for those that sell later): the state of the one that
    /// decides (`passed`, `failed` its coverage test, `not_measured`), and
    /// its horizon in days: the longest needed that did not pass, else the
    /// longest needed.
    pub week_band: String,
    pub band_days: u32,
    /// The lines' sum, scenario by scenario (a band only when every line
    /// has one).
    pub outcome: Outcome,
    /// "Not added to today's number…", said once.
    pub not_added: String,
    /// Gold to spend (the reserve set aside, and what today's plan spends
    /// on its other lines) and gold its materials take; what today's plan
    /// spends on its other lines.
    pub cash: Copper,
    pub gold: Copper,
    pub today_gold: Copper,
    pub lines: Vec<ResetLine>,
    /// What the whole stock would bring less at the prices before the
    /// raids' run-up, and when that base was.
    pub risk: Option<Copper>,
    pub risk_text: String,
    pub base_at: Option<Timestamp>,
    pub base_event: Option<String>,
    /// What the raids' study measured since they opened, in a sentence.
    pub context: Option<String>,
    pub rhythm: RhythmInfo,
}

/// A point of the "like last time" path.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct PathPoint {
    pub at: Timestamp,
    pub value: Copper,
}

/// What an item's price would do if the event under way (or within two
/// weeks) moved it as the previous one of its kind did.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct LastTimePath {
    pub event_id: String,
    pub event_title: String,
    pub event_at: Timestamp,
    pub previous_id: String,
    pub previous_title: String,
    pub previous_at: Timestamp,
    /// The group of the previous study it follows (`expected_up`,
    /// `expected_down` or the item's class).
    pub group: String,
    /// «come l'ultima volta (…)», and the note beside it.
    pub label: String,
    pub note: String,
    /// From now to two weeks after the event, a point a day.
    pub points: Vec<PathPoint>,
}

fn rhythm_prefix(market: &MarketKey) -> String {
    format!("weekly:{}:", market.id())
}

fn rhythm_text(settings: &Settings, g: &RhythmGate) -> String {
    let pct = |v: Option<f64>| v.map_or_else(|| "—".to_string(), |x| format!("{x:+.1}"));
    let (cases, weeks) = (g.cases, g.tested_weeks);
    match g.state {
        // The gate is tested only on weeks after the raids opened.
        RhythmState::Few if weeks < weekly::MIN_TESTED_WEEKS => trf(settings, "Ritmo della settimana: non ancora misurabile (si prova solo sulle settimane dopo l'apertura dei raid: ne servono {min_tested_weeks}, finora {weeks}). I lotti non hanno un giorno.", "Weekly rhythm: not measurable yet (tested only on weeks after the raids opened: it needs {min_tested_weeks}, so far {weeks}). The lots carry no day.", &[("min_tested_weeks", &weekly::MIN_TESTED_WEEKS), ("weeks", &weeks)]),
        RhythmState::Few => trf(settings, "Ritmo della settimana: non ancora misurabile ({cases} casi su {weeks} settimane provate; ne servono {min_cases} su {min_tested_weeks}). I lotti non hanno un giorno.", "Weekly rhythm: not measurable yet ({cases} cases over {weeks} weeks tested; it needs {min_cases} over {min_tested_weeks}). The lots carry no day.", &[("cases", &cases), ("weeks", &weeks), ("min_cases", &weekly::MIN_CASES), ("min_tested_weeks", &weekly::MIN_TESTED_WEEKS)]),
        RhythmState::Worse => trf(settings, "Ritmo della settimana: misurato, nessun giorno conviene (guadagno medio {gain_pct} %, limite basso {low_pct} %, su {cases} casi in {weeks} settimane). I lotti non hanno un giorno.", "Weekly rhythm: measured, no day pays (mean gain {gain_pct} %, lower bound {low_pct} %, over {cases} cases in {weeks} weeks). The lots carry no day.", &[("gain_pct", &pct(g.gain_pct())), ("low_pct", &pct(g.low_pct())), ("cases", &cases), ("weeks", &weeks)]),
        RhythmState::On => trf(settings, "Ritmo della settimana: il giorno scelto rende in media {gain_pct} % (limite basso {low_pct} %, su {cases} casi in {weeks} settimane).", "Weekly rhythm: the day picked gains {gain_pct} % on average (lower bound {low_pct} %, over {cases} cases in {weeks} weeks).", &[("gain_pct", &pct(g.gain_pct())), ("low_pct", &pct(g.low_pct())), ("cases", &cases), ("weeks", &weeks)]),
    }
}

/// Where the number comes from; without a range, why: the band that
/// decides (`state`: `passed`, `failed`, `not_measured`; at `days`, 7 or
/// 14) not measured yet or not passing its test, or a class of prices that
/// cannot be estimated. `needed`: the horizons the lines draw from. Two
/// weeks ahead not measured with fewer days of prices kept than it needs
/// (`kept`): it never can be, and it says so.
fn evidence_text(settings: &Settings, o: &Outcome, lines: usize, state: &str, days: u32, needed: &BTreeSet<u32>, kept: u32) -> String {
    let t = |it: &str, en: &str| tr(settings, it, en);
    if lines == 0 {
        return t("con le ricette e le scorte che hai, niente da preparare", "with the recipes and stock you have, nothing to prepare");
    }
    let two_weeks = days == TWO_WEEK_HORIZON;
    match o.evidence {
        Evidence::Market => {
            let cases = [("cases", &o.cases as &dyn std::fmt::Display)];
            match (needed.contains(&WEEK_HORIZON), needed.contains(&TWO_WEEK_HORIZON)) {
                (true, true) => trf(settings, "stima iniziale (prezzi del mercato a una e a due settimane, {cases} prezzi verificati)", "first estimate (market prices one and two weeks ahead, {cases} prices checked)", &cases),
                (false, true) => trf(settings, "stima iniziale (prezzi del mercato a due settimane, {cases} prezzi verificati)", "first estimate (market prices two weeks ahead, {cases} prices checked)", &cases),
                _ => trf(settings, "stima iniziale (prezzi del mercato a una settimana, {cases} prezzi verificati)", "first estimate (market prices a week ahead, {cases} prices checked)", &cases),
            }
        }
        Evidence::CannotEstimate => t("nessuna fascia: una riga è in una classe di prezzi che qui non regge la prova (non stimabile)", "no range: a line is in a class of prices that fails its test here (cannot be estimated)"),
        Evidence::NotMeasured => t("nessuna fascia: vendite non misurate", "no range: sales not measured"),
        Evidence::FirstEstimate if state == "failed" && two_weeks => t("senza fascia: la fascia a due settimane non passa la prova di copertura", "no range: the two-week range does not pass its coverage test"),
        Evidence::FirstEstimate if state == "failed" => t("senza fascia: la fascia a una settimana non passa la prova di copertura", "no range: the one-week range does not pass its coverage test"),
        Evidence::FirstEstimate if days == TWO_WEEK_HORIZON && (kept as usize) < TWO_WEEK_MIN_DAYS => trf(settings, "senza fascia: la fascia a due settimane richiede circa {two_week_min_days} giorni di prezzi e l'app ne tiene {kept} (Impostazioni › Dati)", "no range: the two-week range needs about {two_week_min_days} days of prices and the app keeps {kept} (Settings › Data)", &[("two_week_min_days", &TWO_WEEK_MIN_DAYS), ("kept", &kept)]),
        Evidence::FirstEstimate if two_weeks => t("senza fascia: la fascia a due settimane non è ancora misurata", "no range: the two-week range is not measured yet"),
        Evidence::FirstEstimate => t("senza fascia: la fascia a una settimana non è ancora misurata", "no range: the one-week range is not measured yet"),
    }
}

fn limit_text(settings: &Settings, limit: Option<QuantityLimit>) -> Option<String> {
    let t = |it: &str, en: &str| tr(settings, it, en);
    Some(match limit? {
        QuantityLimit::Share | QuantityLimit::OwnPace => return None,
        QuantityLimit::Cash => t("Di più non si può: finito l'oro.", "No more: the gold ran out."),
        QuantityLimit::Max => trf(settings, "Di più non si può: il massimo di creazioni per ricetta ({planner_max_crafts}).", "No more: the most crafts a recipe may have ({planner_max_crafts}).", &[("planner_max_crafts", &settings.planner_max_crafts)]),
        QuantityLimit::Materials => t("Di più non si può: non ci sono altri materiali in vendita.", "No more: no more materials on sale."),
        QuantityLimit::Cooldown => t("Uno solo: c'è un tempo di ricarica.", "Just one: it has a cooldown."),
        QuantityLimit::Price => t("Di più renderebbe meno: il prezzo scende con quante ne metti in vendita.", "More would earn less: the price falls with the units you list."),
        QuantityLimit::Liquidity => t("Di più non si venderebbe abbastanza spesso da ripagarsi.", "More would not sell often enough to pay for itself."),
        QuantityLimit::SupplyAhead => t("Di più aspetterebbe troppo dietro quelli già in vendita.", "More would wait too long behind the units already on sale."),
    })
}

impl Engine {
    /// The stock for the reset of `market` ([module docs](self)).
    pub fn reset_stock(&self, market: &MarketKey, now: Timestamp) -> Result<ResetStock> {
        let settings = self.settings()?;
        let lang = settings.language.as_str();
        let t = |a: &str, b: &str| tr(&settings, a, b);
        let reset = next_reset(market.region, now);
        let events = self.calendar().dated(market.region);
        let raids: Vec<&DatedEvent> = events.iter().filter(|e| e.kind == "raid").collect();
        let raid_opened = raids.iter().map(|e| e.at).filter(|at| *at <= now).max();
        // Items a raid opening near now is expected to raise, by name.
        let up: HashSet<String> = raids
            .iter()
            .filter(|e| e.at >= now - RAID_SINCE && e.at <= now + RAID_AHEAD)
            .flat_map(|e| e.watch.iter().filter(|(_, x)| *x == Expect::Up).map(|(n, _)| n.to_lowercase()))
            .collect();
        let character = self.planning_character(market, None)?;
        let db = self.db();
        let book = book_for(&db, &settings, market)?.map(|(_, b)| b);
        let all = db.characters()?;
        let recipes = offered_recipes(&db, &settings)?;
        let span = db.history_span(market)?;
        drop(db);
        let clock = crate::clock::clock();
        let (when, when_short) = when_words(reset, &clock, lang);
        let mut out = ResetStock {
            market: market.id(),
            character: character.as_ref().map(|c| c.name.clone()),
            reset_at: reset,
            days: (0..7u8).map(|d| ResetDay { day: d, starts_at: reset + i64::from(d) * DAY, weekday: weekday_name(weekday(clock.local(reset + i64::from(d) * DAY)), lang) }).collect(),
            when,
            when_short,
            not_added: t(
                "Non si somma al numero di oggi: è la scorta per la settimana del reset, con l'oro che il piano di oggi lascia libero.",
                "Not added to today's number: it is the stock for the reset's week, with the gold today's plan leaves free.",
            ),
            week_band: "not_measured".into(),
            band_days: WEEK_HORIZON,
            ..Default::default()
        };
        let Some(book) = book else {
            out.headline = headline_in(&settings.language, reset, &clock, &out.outcome, 0);
            out.amount = amount_in(&settings.language, &out.outcome, 0);
            out.evidence_text = t("nessun dato di mercato: aggiorna il mercato", "no market data: refresh the market first");
            out.rhythm = RhythmInfo { state: RhythmState::Few.as_str().into(), text: rhythm_text(&settings, &RhythmGate::default()), ..rhythm_conventions() };
            return Ok(out);
        };

        // The candidates: products of the recipes the market's characters
        // know that are consumables, or that a raid near now raises.
        let known = known_in_market(&all, market);
        let candidate = |id: ItemId| {
            book.item(id).and_then(|i| i.class_name.as_deref()).is_some_and(|c| CLASSES.iter().any(|k| c.eq_ignore_ascii_case(k))) || up.contains(&book.name(id).to_lowercase())
        };
        let evaluations: Vec<CraftEvaluation> = evaluate_all(&book, &recipes, &known, &settings.crafting).into_iter().filter(|e| e.known && e.complete && candidate(e.product_id)).collect();
        let mut products: Vec<ItemId> = evaluations.iter().map(|e| e.product_id).collect();
        products.sort_unstable();
        products.dedup();
        let is_product = |id: &ItemId| products.binary_search(id).is_ok();

        // What every character of the market holds, and still has on sale.
        let mut held: BTreeMap<ItemId, u64> = BTreeMap::new();
        let mut materials: BTreeMap<ItemId, u64> = BTreeMap::new();
        for c in all.iter().filter(|c| c.trades_in(market) && !c.profile_only()) {
            for (item, n) in c.stock(&[Location::Bags, Location::Bank, Location::Mail]) {
                *materials.entry(item).or_insert(0) += n;
                if is_product(&item) {
                    *held.entry(item).or_insert(0) += n;
                }
            }
        }
        let mut listed: BTreeMap<ItemId, u64> = BTreeMap::new();
        for a in self.own_auctions(now)?.into_iter().filter(|a| a.market == market.id() && is_product(&a.item_id)) {
            *listed.entry(a.item_id).or_insert(0) += a.quantity.saturating_sub(a.sold_units.unwrap_or(0));
        }
        let own_supply: BTreeMap<ItemId, u64> = products.iter().map(|p| (*p, held.get(p).copied().unwrap_or(0) + listed.get(p).copied().unwrap_or(0))).collect();

        // What today's plan does: its crafts of these products count toward
        // the stock (and their gold is the stock's); the gold its other
        // lines spend is not the stock's.
        let yield_of = |spell: u32| evaluations.iter().find(|e| e.spell_id == spell).map_or(1.0, |e| e.expected_yield);
        let mut today_units: HashMap<ItemId, f64> = HashMap::new();
        let mut today_gold: Copper = 0;
        // (Nor are the goods: what today's plan takes from stock for its
        // other crafts and what the paths and raid nights keep is not
        // there for the stock's. The products held stay counted as they
        // are.)
        let holders: Vec<_> = all.iter().filter(|c| c.trades_in(market) && !c.profile_only()).cloned().collect();
        let kept = self.kept_units(market, &holders, now)?;
        let mut taken: BTreeMap<ItemId, u64> = kept.iter().map(|(item, k)| (*item, k.units())).collect();
        if let Ok(p) = self.addon_plan(market, None) {
            let mut others: BTreeMap<ItemId, u64> = BTreeMap::new();
            for c in p.crafts.iter().filter(|c| !is_product(&c.product_id)) {
                for g in recipes.iter().find(|r| r.spell_id == c.spell_id).map_or(&[][..], |r| &r.reagents) {
                    *others.entry(g.item_id).or_insert(0) += u64::from(g.quantity) * u64::from(c.crafts);
                }
            }
            for (item, n) in p.from_stock {
                *taken.entry(item).or_insert(0) += n.min(others.get(&item).copied().unwrap_or(0));
            }
        }
        for (item, n) in taken {
            if let Some(m) = materials.get_mut(&item) {
                *m = m.saturating_sub(n);
            }
        }
        if let Ok(today) = self.today_with(&settings, market, None, now, false) {
            for l in &today.lines {
                // (A ready cooldown's craft is a craft too.)
                if (l.kind == "craft" || l.kind == "cooldown") && is_product(&l.item_id) {
                    *today_units.entry(l.item_id).or_insert(0.0) += l.quantity as f64 * yield_of(l.spell_id);
                } else {
                    today_gold += l.gold.max(0);
                }
            }
        }
        out.today_gold = today_gold;
        // The gold: the character's less the reserve (as today's), less
        // what today's plan spends on its other lines.
        let wealth = character.as_ref().map_or(0, |c| c.money.max(0));
        let reserve = if settings.planner_reserve.is_finite() { settings.planner_reserve.clamp(0.0, 0.95) } else { 0.25 };
        let free = ((wealth as f64 * (1.0 - reserve)).floor() as Copper - today_gold).max(0);

        // How many: the planner over the raid week.
        let mut curves = HashMap::new();
        if QUANTITY_RULE == capital_core::planner::QuantityRule::Liquidity {
            for e in &evaluations {
                curves.entry(e.product_id).or_insert(self.front_curve(market, e.product_id)?);
            }
        }
        // Stock for the reset waits for the raid week on purpose: the
        // units on sale today do not bound it.
        let ctx = PlanContext { quantity: QUANTITY_RULE, supply: capital_core::planner::SupplyRule::Shown, within_share: true, curves, bands: None, risk: applied_risk(&settings), seed: SEED, makers: None };
        let params = PlannerParams {
            budget: free,
            reserve: 0.0,
            horizon_days: WEEK_DAYS,
            max_market_share: settings.market_share,
            max_crafts_per_recipe: settings.planner_max_crafts,
            known_only: true,
            own_supply,
            ..Default::default()
        };
        let plan = plan_with(&book, &recipes, &evaluations, &materials, &params, &ctx);
        out.cash = plan.cash_available;
        out.gold = plan.cash_needed;

        // The rhythm, measured at most once a day.
        let (gate, measured_at) = self.rhythm_gate(market, now, &products, raid_opened)?;
        out.rhythm = RhythmInfo {
            state: gate.state.as_str().into(),
            cases: gate.cases,
            tested_weeks: gate.tested_weeks,
            weeks_used: gate.weeks_used,
            after_raid: gate.after_raid,
            items: gate.items,
            gain_pct: gate.gain_pct(),
            low_pct: gate.low_pct(),
            measured_at: Some(measured_at),
            text: rhythm_text(&settings, &gate),
            ..rhythm_conventions()
        };
        // Each day's share of the week's sales, where the scans measured
        // it: only a day named by the rhythm asks.
        let shares = if gate.state == RhythmState::On { self.day_shares(market, reset, now, &products)? } else { HashMap::new() };

        // The base of the fall-back risk: the latest raid whose run-up began
        // within the stored history.
        let any_run_up = raids.iter().any(|e| e.run_up_from() <= now);
        let base_event = raids.iter().rev().find(|e| e.run_up_from() <= now && span.is_some_and(|(first, _, _)| first <= e.run_up_from())).copied();
        out.base_at = base_event.map(DatedEvent::run_up_from);
        out.base_event = base_event.map(|e| tr(&settings, &e.title.0, &e.title.1));
        let base_at = out.base_at;
        let risk_words = |risk: Option<Copper>| -> String {
            match (risk, base_at) {
                (Some(r), Some(at)) => {
                    let (date, x) = (date_words(at, &settings.language), whole_gold(r));
                    // Under a gold: no "0g less".
                    if x == 0 {
                        trf(&settings, "Se i prezzi tornano a quelli di prima della rincorsa ai raid ({date}), questa scorta renderebbe quasi lo stesso (meno di 1 g in meno).", "If prices go back to where they stood before the raid run-up ({date}), this stock would bring about the same (under 1g less).", &[("date", &date)])
                    } else {
                        trf(&settings, "Se i prezzi tornano a quelli di prima della rincorsa ai raid ({date}), questa scorta renderebbe circa {x} g in meno.", "If prices go back to where they stood before the raid run-up ({date}), this stock would bring about {x}g less.", &[("date", &date), ("x", &x)])
                    }
                }
                _ if any_run_up => t("Base di prima dei raid non più nello storico.", "Pre-raid base no longer in the history."),
                _ => String::new(),
            }
        };

        // The lines.
        // The bands a week and two weeks ahead, each on its own test: the
        // table's other horizons passing or not does not matter to them.
        let table = self.bands(market)?.price;
        let draws = Draws::new(SCENARIOS, SEED, table.as_ref().filter(|p| p.week_ships || p.two_weeks_ships).map_or(0.0, |p| p.rho));
        let to_reset = (reset - now).max(0) as f64 / DAY as f64;
        let mut needed: BTreeSet<u32> = BTreeSet::new();
        let keep = 1.0 - f64::from(book.fees.cut_bps) / 10_000.0;
        let share = settings.market_share.clamp(0.0, 1.0);
        let mut lines: Vec<(ResetLine, Option<Sample>)> = Vec::new();
        // The materials of the batches left out, not the stock's gold.
        let mut dropped_cash: Copper = 0;
        for &p in &products {
            let Some(sold) = book.sold_per_day(p).filter(|s| *s > 0.0) else { continue };
            let batches: Vec<&PlannedCraft> = plan.crafts.iter().filter(|c| c.product_id == p).collect();
            let to_make = batches.iter().map(|c| c.units).sum::<f64>().round().max(0.0) as u64;
            let (h, l) = (held.get(&p).copied().unwrap_or(0), listed.get(&p).copied().unwrap_or(0));
            if to_make == 0 && h == 0 {
                continue;
            }
            let crafts: u32 = batches.iter().map(|c| c.crafts).sum();
            let recipe_names: Vec<&str> = evaluations.iter().filter(|e| e.product_id == p).map(|e| e.name.as_str()).collect();
            let spell_id = batches.first().map(|c| c.spell_id).unwrap_or(0);
            let cost: f64 = batches.iter().map(|c| f64::from(c.crafts) * evaluations.iter().find(|e| e.spell_id == c.spell_id).map_or(0.0, |e| e.cost as f64)).sum();
            let in_today = today_units.get(&p).map_or(0, |u| (u.round().max(0.0) as u64).min(to_make));
            let units = h + to_make;
            let target = (sold * share * WEEK_DAYS).round() as u64;
            let absorb = sold * share;
            // How to post: the duration advice's length, lots a day's
            // share takes.
            let vendor = book.item(p).and_then(|i| i.vendor_sell).unwrap_or(0).max(0);
            let margin = book.net_sell_price(p).unwrap_or(0) - vendor;
            let duration = self.sell_advice(market, &book, p, units.max(1), 0.0, margin, now)?.map(|a| a.duration_hours);
            let (n_lots, lot_size) = lots(units, absorb, duration.unwrap_or(24));
            // The day of the week, only with the rhythm in use.
            let day = if gate.state == RhythmState::On {
                let history = self.db().history(market, p, reset - (RHYTHM_WEEKS + 1) * WEEK)?;
                let points: Vec<(Timestamp, i64)> = history.iter().map(|r| (r.at, r.market_value)).collect();
                let own = Profile::of(weekly::weeks(&points, reset, now).values());
                let profile = weekly::shrunk(own.as_ref(), &gate.group, weekly::SHRINK_WEEKS);
                let d = weekly::best_day(&profile);
                let pct = profile[d].exp_m1() * 100.0;
                (pct.round() >= MIN_DAY_PCT).then_some((d, pct))
            } else {
                None
            };
            // Price is not volume: where the sales by day are measured, the
            // day must sell at least as much as the average day.
            let sales: Option<&SalesShares> = shares.get(&p);
            let day_sales_share = day.zip(sales).map(|((d, _), s)| s.days[d]);
            let day = day.filter(|(d, _)| !matches!(sales, Some(s) if !s.at_least_average(*d)));
            let day_wd = day.map(|(d, _)| weekday(clock.local(reset + d as i64 * DAY)));
            // What it should bring over the week.
            let center = book.sell_price_within(p, WEEK_DAYS);
            let fixed = cost + (h as f64) * vendor as f64 + book.expected_deposit_loss(p, units) as f64;
            let class = item_class(&book, p);
            // When it sells: to the reset, the middle of its lots (one a
            // day), half a day; the band of that horizon.
            let sale_days = to_reset + (n_lots.max(1) - 1) as f64 / 2.0 + 0.5;
            let band_days = if sale_days <= WEEK_DAYS { WEEK_HORIZON } else { TWO_WEEK_HORIZON };
            needed.insert(band_days);
            let band = table.as_ref().ok_or(Evidence::FirstEstimate).and_then(|t| t.ahead_band(band_days, class));
            let (outcome, sample) = match (center, band) {
                (Some(c), Ok((q, cases))) => {
                    let s = lot_sample_through(&q, c as f64, units as f64, fixed, book.fees.cut_bps, &draws, key(p, DRAW_SALT));
                    (s.outcome(Evidence::Market, cases), Some(s))
                }
                (Some(c), Err(e)) => (Outcome::point((units as f64 * book.fees.net_of_cut(c) as f64 - fixed).round() as Copper, e), None),
                (None, _) => (Outcome::point(-(fixed.round() as Copper), Evidence::FirstEstimate), None),
            };
            // A line whose gain is about zero is no stock for the week,
            // whether to make or only to sell: left out (it read "about
            // 0g", one row per odd unit in the bags, and a craft of 43 kits
            // for nothing sent the player to the bank).
            if !worth_stocking(&outcome) {
                dropped_cash += batches.iter().map(|c| c.cash).sum::<Copper>();
                continue;
            }
            // What is at risk if prices go back to before the run-up.
            let base = match base_event {
                Some(e) => {
                    let history = self.db().history(market, p, e.run_up_from() - 2 * DAY)?;
                    value_at(&history, e.run_up_from(), 2 * DAY)
                }
                None => None,
            };
            let risk = base.zip(center).map(|(b, c)| (units as f64 * (c - b).max(0) as f64 * keep).round() as Copper);

            // In sentences.
            let have = h + l;
            let share_pct = (share * 100.0).round();
            let mut make_text = trf(&settings, "Obiettivo della settimana: {target} (il {share_pct} % di {sold} vendite al giorno per 7 giorni). Ne hai {have}", "Target for the week: {target} ({share_pct} % of {sold} sales a day for 7 days). You have {have}", &[("target", &target), ("share_pct", &share_pct), ("sold", &format!("{sold:.0}")), ("have", &have)]);
            if l > 0 {
                make_text.push_str(&trf(&settings, ", di cui {l} all'asta", ", {l} of them on auction", &[("l", &l)]));
            }
            make_text.push('.');
            let planner_limit = batches.first().and_then(|c| c.limit);
            let limit = if to_make > 0 {
                make_text.push_str(&trf(&settings, " Da fare {to_make}", " To make {to_make}", &[("to_make", &to_make)]));
                if in_today > 0 {
                    make_text.push_str(&trf(&settings, ", di cui {in_today} nel piano di oggi", ", {in_today} of them in today's plan", &[("in_today", &in_today)]));
                }
                make_text.push('.');
                if let Some(s) = limit_text(&settings, planner_limit) {
                    make_text.push(' ');
                    make_text.push_str(&s);
                }
                planner_limit.map(|q| q.as_str().to_string())
            } else {
                let excluded = |names: &[String]| recipe_names.iter().any(|n| names.iter().any(|x| x == n));
                let (code, sentence) = if excluded(&plan.owned) || have >= target {
                    ("owned", t(" Basta vendere quelle.", " Selling them is enough."))
                } else if excluded(&plan.saturated) {
                    ("saturated", t(" Niente da creare: all'asta c'è già più di una settimana di vendite.", " Nothing to make: more than a week of sales is already listed."))
                } else if excluded(&plan.crumbs) {
                    ("crumbs", t(" Niente da creare: un lotto renderebbe troppo poco.", " Nothing to make: a batch would earn too little."))
                } else if excluded(&plan.low_demand) {
                    ("low_demand", t(" Niente da creare: la tua quota non basta per una creazione.", " Nothing to make: your share is not enough for a craft."))
                } else {
                    ("no_gain", t(" Niente da creare: ai prezzi di oggi non rende.", " Nothing to make: it does not pay at today's prices."))
                };
                make_text.push_str(&sentence);
                Some(code.to_string())
            };
            let post_text = match (n_lots, day_wd) {
                (1, None) => trf(&settings, "In un lotto da circa {lot_size}.", "In one lot of about {lot_size}.", &[("lot_size", &lot_size)]),
                (1, Some(wd)) => trf(&settings, "In un lotto da circa {lot_size}, {day}.", "In one lot of about {lot_size}, on {day}.", &[("lot_size", &lot_size), ("day", &the_day(wd, &settings.language))]),
                (n, None) => trf(&settings, "In {n} lotti da circa {lot_size}, uno al giorno.", "In {n} lots of about {lot_size}, one a day.", &[("n", &n), ("lot_size", &lot_size)]),
                (n, Some(wd)) => trf(&settings, "In {n} lotti da circa {lot_size}, uno al giorno, {first}.", "In {n} lots of about {lot_size}, one a day, the first on {first}.", &[("n", &n), ("lot_size", &lot_size), ("first", &the_first_day(wd, &settings.language))]),
            };
            let day_text = day.zip(day_wd).map(|((_, pct), wd)| {
                let (p, n) = (pct.round() as i64, gate.weeks_used);
                // Italian says the percentage with its article ("l'8 %").
                let pct = trf(&settings, &pct_it(p), "{p} %", &[("p", &p)]);
                let values: [(&str, &dyn std::fmt::Display); 3] = [("day", &the_day(wd, &settings.language)), ("pct", &pct), ("n", &n)];
                if sales.is_some() {
                    trf(&settings, "Di solito {day} costa circa {pct} più della media della settimana e si vende almeno quanto la media (misurato su {n} settimane).", "Usually {day} costs about {pct} more than the week's average and sells at least as much as the average day (measured over {n} weeks).", &values)
                } else {
                    trf(&settings, "Di solito {day} costa circa {pct} più della media della settimana (misurato su {n} settimane) (vendite per giorno non misurate).", "Usually {day} costs about {pct} more than the week's average (measured over {n} weeks) (sales by day not measured).", &values)
                }
            });
            let mut why = format!("{make_text} {post_text}");
            if let Some(d) = &day_text {
                why.push(' ');
                why.push_str(d);
            }
            lines.push((
                ResetLine {
                    kind: if to_make > 0 { "craft" } else { "sell" }.into(),
                    item_id: p,
                    spell_id,
                    name: book.name(p),
                    target,
                    held: h,
                    listed: l,
                    to_make,
                    crafts,
                    in_today,
                    left: to_make - in_today,
                    units,
                    lots: n_lots,
                    lot_size,
                    duration,
                    sold_per_day: sold,
                    absorb_per_day: absorb,
                    best_day: day.map(|(d, _)| d as u8),
                    best_weekday: day_wd.map(|wd| weekday_name(wd, lang)),
                    day_pct: day.map(|(_, p)| p),
                    day_sales_share,
                    sale_days,
                    band_days,
                    outcome,
                    expected_price: center,
                    base_price: base,
                    risk,
                    limit,
                    why,
                    make_text,
                    post_text,
                    day_text,
                    risk_text: risk_words(risk),
                },
                sample,
            ));
        }
        lines.sort_by(|a, b| b.0.outcome.mean.cmp(&a.0.outcome.mean).then(a.0.item_id.cmp(&b.0.item_id)));
        out.gold = (out.gold - dropped_cash).max(0);

        // The plan: the sum of its lines, scenario by scenario.
        let ranged = !lines.is_empty() && lines.iter().all(|(_, s)| s.is_some());
        out.outcome = if ranged {
            let mut total = Sample::zeros(SCENARIOS);
            for (_, s) in &lines {
                if let Some(s) = s {
                    total.add(s);
                }
            }
            total.outcome(Evidence::Market, lines.iter().map(|(l, _)| l.outcome.cases).min().unwrap_or(0))
        } else {
            let evidence = lines.iter().map(|(l, _)| l.outcome.evidence).find(|e| !e.ranged()).unwrap_or(Evidence::FirstEstimate);
            Outcome::point(lines.iter().map(|(l, _)| l.outcome.mean).sum(), evidence)
        };
        let lines: Vec<ResetLine> = lines.into_iter().map(|(l, _)| l).collect();
        out.headline = headline_in(&settings.language, reset, &clock, &out.outcome, lines.len());
        out.amount = amount_in(&settings.language, &out.outcome, lines.len());
        // The band that decides: the longest needed that did not pass, else
        // the longest needed (a week without lines).
        if needed.is_empty() {
            needed.insert(WEEK_HORIZON);
        }
        let state = |h: u32| table.as_ref().map_or("not_measured", |p| p.ahead_state(h));
        let decides = needed.iter().rev().find(|h| state(**h) != "passed").or_else(|| needed.iter().next_back()).copied().unwrap_or(WEEK_HORIZON);
        out.week_band = state(decides).to_string();
        out.band_days = decides;
        // The days of prices kept: Blizzard's own are kept 30 days whatever
        // the setting says.
        let kept = if settings.source == crate::SourcePreference::Blizzard { settings.history_days.min((capital_store::BLIZZARD_TTL_SECS / DAY) as u32) } else { settings.history_days };
        out.evidence_text = evidence_text(&settings, &out.outcome, lines.len(), &out.week_band, decides, &needed, kept);
        // The whole stock's risk.
        let with_base: Vec<Copper> = lines.iter().filter_map(|l| l.risk).collect();
        out.risk = (!with_base.is_empty()).then(|| with_base.iter().sum());
        out.risk_text = if lines.is_empty() { String::new() } else { risk_words(out.risk) };
        let missing = lines.len() - with_base.len();
        if out.risk.is_some() && missing > 0 {
            let s = out.risk_text.trim_end_matches('.').to_string();
            out.risk_text = trf(&settings, "{s} (senza {missing} oggetti: la loro base non è più nello storico).", "{s} (without {missing} items: their base is no longer in the history).", &[("s", &s), ("missing", &missing)]);
        }
        // What the raids' study measured since they opened: its sentence on
        // the days after (none before a day has passed).
        if let Some(e) = raids.iter().rev().find(|e| e.at <= now) {
            if let Some(s) = self.event_study(market, &e.id)?.filter(|s| s.last_day >= 1) {
                let after = trf(&settings, "Nei {last_day} giorni dopo", "In the {last_day} days after", &[("last_day", &s.last_day)]);
                out.context = crate::event_study::lines(&settings, &s).into_iter().find(|l| l.starts_with(&after));
            }
        }
        out.lines = lines;
        Ok(out)
    }

    /// The weekly rhythm's gate of `market`: as kept in the calibration
    /// table when measured within a day, else measured now on the
    /// candidates and the most traded consumables, and kept. With the time
    /// it was measured.
    fn rhythm_gate(&self, market: &MarketKey, now: Timestamp, candidates: &[ItemId], raid_opened: Option<Timestamp>) -> Result<(RhythmGate, Timestamp)> {
        let prefix = rhythm_prefix(market);
        let kept = self.db().calibration_run(&prefix)?;
        if let Some((at, rows)) = kept.filter(|(at, _)| *at <= now && now - *at < RHYTHM_EVERY) {
            let rows: Vec<CalRow> = rows.into_iter().map(|(key, value, cases)| CalRow { key, value, cases }).collect();
            if let Some(g) = RhythmGate::from_rows(&rows, &prefix) {
                return Ok((g, at));
            }
        }
        let g = self.measure_rhythm(market, now, candidates, raid_opened)?;
        let rows: Vec<(String, f64, i64)> = g.to_rows(&prefix).into_iter().map(|r| (r.key, r.value, r.cases)).collect();
        let mut db = self.db();
        db.put_calibrations(&rows, now, Some("weekly rhythm: the day picked by the earlier weeks against any day of the week, item-weeks in time order, bootstrap by whole weeks"))?;
        Ok((g, now))
    }

    /// The rhythm's group: the candidates and the most traded consumables.
    pub(crate) fn rhythm_items(&self, market: &MarketKey, now: Timestamp, candidates: &[ItemId]) -> Result<Vec<ItemId>> {
        let table = self.market_table_filtered(market, "", &MarketFilter { category: "Consumable".into(), liquid_only: false }, MarketSort::Turnover, RHYTHM_UNIVERSE, now)?;
        let mut ids: Vec<ItemId> = candidates.to_vec();
        ids.extend(table.rows.iter().map(|r| r.item_id));
        ids.sort_unstable();
        ids.dedup();
        Ok(ids)
    }

    /// Each product's share of the raid week's sales by day, from the
    /// house's measured hourly sales (its own scans, or auctionhouse.tk.gg,
    /// whichever observed it longer) or, with fewer than two complete weeks
    /// of those, from the daily candles of the site for the items
    /// downloaded (each UTC day counted in the raid day its middle falls
    /// in) ([`weekly::sales_shares`]): its own when it sold in two complete
    /// weeks measured, else the rhythm's group's; a product with neither is
    /// left out (its sales by day are not measured).
    fn day_shares(&self, market: &MarketKey, reset: Timestamp, now: Timestamp, products: &[ItemId]) -> Result<HashMap<ItemId, SalesShares>> {
        let since = reset - SALES_WEEKS * WEEK;
        let db = self.db();
        let mut scanned = weekly::scanned_weeks(&db.scanned_by_day(market, since)?, reset, now);
        let sold = if (scanned.len() as u32) >= weekly::MIN_SALES_WEEKS {
            db.sales_by_day(market, since)?
        } else {
            let (days, sold) = db.tk_daily_sales(market, since)?;
            scanned = weekly::scanned_weeks(&days, reset, now);
            sold
        };
        if (scanned.len() as u32) < weekly::MIN_SALES_WEEKS {
            return Ok(HashMap::new());
        }
        drop(db);
        let mut group: BTreeMap<Timestamp, u64> = BTreeMap::new();
        for id in self.rhythm_items(market, now, products)? {
            for (at, n) in sold.get(&id).into_iter().flatten() {
                *group.entry(*at).or_insert(0) += n;
            }
        }
        let group = weekly::sales_shares(&group.into_iter().collect::<Vec<_>>(), &scanned, reset);
        Ok(products.iter().filter_map(|p| sold.get(p).and_then(|v| weekly::sales_shares(v, &scanned, reset)).or_else(|| group.clone()).map(|s| (*p, s))).collect())
    }

    /// Measures the weekly rhythm of `market` now ([`capital_core::weekly`]):
    /// the weeks of the candidates and of the most traded consumables.
    pub(crate) fn measure_rhythm(&self, market: &MarketKey, now: Timestamp, candidates: &[ItemId], raid_opened: Option<Timestamp>) -> Result<RhythmGate> {
        let anchor = next_reset(market.region, now);
        let since = anchor - (RHYTHM_WEEKS + 1) * WEEK;
        let ids = self.rhythm_items(market, now, candidates)?;
        let db = self.db();
        let mut items = Vec::new();
        for id in ids {
            let points: Vec<(Timestamp, i64)> = db.history(market, id, since)?.iter().map(|r| (r.at, r.market_value)).collect();
            let w = weekly::weeks(&points, anchor, now);
            if !w.is_empty() {
                items.push(w);
            }
        }
        Ok(weekly::measure(&items, anchor, raid_opened))
    }

    /// The "like last time" path of an item's price chart: when an event
    /// (not a reset) starts within two weeks or is under way, today's value
    /// moved day by day as the previous complete study of the same kind
    /// measured its group (`expected_up` or `expected_down` when the event
    /// watches the item, else its class), from now to two weeks after the
    /// event. `None` when any piece is missing.
    pub fn last_time_path(&self, market: &MarketKey, item_id: ItemId, now: Timestamp) -> Result<Option<LastTimePath>> {
        let settings = self.settings()?;
        let db = self.db();
        let book = book_for(&db, &settings, market)?.map(|(_, b)| b);
        let info = db.item(item_id)?;
        drop(db);
        let Some(book) = book else { return Ok(None) };
        let Some(today) = book.quote(item_id).map(|q| q.market_value).filter(|v| *v > 0) else { return Ok(None) };
        let name = info.as_ref().map(|i| i.name.clone()).unwrap_or_else(|| book.name(item_id));
        let class = info.as_ref().and_then(|i| i.class_name.clone()).or_else(|| book.item(item_id).and_then(|i| i.class_name.clone())).map(|c| c.to_ascii_lowercase());
        for e in self.calendar().dated(market.region).iter().filter(|e| now >= e.at - PATH_DAYS * DAY && now <= e.at + PATH_DAYS * DAY) {
            let Some(previous) = self.previous_study(market, &e.kind, e.at)?.filter(|s| s.complete()) else { continue };
            let group = match e.expects(&name) {
                Some(Expect::Up) => EXPECTED_UP.to_string(),
                Some(Expect::Down) => EXPECTED_DOWN.to_string(),
                None => match &class {
                    Some(c) => c.clone(),
                    None => continue,
                },
            };
            // A study's day `d` is the day ending at the event + `d` days:
            // now falls in the one ending next.
            let from = (now - e.at + DAY - 1).div_euclid(DAY).clamp(FROM_DAY, TO_DAY);
            if previous.change(&group, from).is_none() {
                continue;
            }
            let points: Vec<PathPoint> = (from..=TO_DAY)
                .filter_map(|day| {
                    let c = previous.change_between(&group, from, day)?;
                    Some(PathPoint { at: now + (day - from) * DAY, value: (today as f64 * (1.0 + c / 100.0)).round().max(1.0) as Copper })
                })
                .collect();
            if points.len() < 2 {
                continue;
            }
            let previous_title = tr(&settings, &previous.title_it, &previous.title_en);
            let date = date_words(previous.event_at, &settings.language);
            return Ok(Some(LastTimePath {
                event_id: e.id.clone(),
                event_title: tr(&settings, &e.title.0, &e.title.1),
                event_at: e.at,
                previous_id: previous.event_id.clone(),
                label: trf(&settings, "come l'ultima volta ({previous_title}, {date})", "like last time ({previous_title}, {date})", &[("previous_title", &previous_title), ("date", &date)]),
                note: tr(&settings, "non è una previsione: è quello che fece l'evento precedente", "not a forecast: it is what the previous event did"),
                previous_title,
                previous_at: previous.event_at,
                group,
                points,
            }));
        }
        Ok(None)
    }
}

/// The rhythm's conventions, for the pages' "?".
fn rhythm_conventions() -> RhythmInfo {
    RhythmInfo {
        shrink_weeks: weekly::SHRINK_WEEKS,
        min_gain_pct: weekly::MIN_GAIN * 100.0,
        min_cases: weekly::MIN_CASES,
        min_weeks: weekly::MIN_TESTED_WEEKS,
        ..Default::default()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn days_and_dates_are_said_in_utc() {
        // Wednesday 2026-12-16 04:00 UTC: the EU reset after the raids open.
        let reset = 1_797_393_600;
        assert_eq!(weekday(reset), 2);
        assert_eq!(weekday(0), 3, "1970-01-01 was a Thursday");
        assert_eq!(date_words(reset, "it"), "16 dicembre");
        assert_eq!(date_words(reset, "en"), "16 December");
        assert_eq!(when_words(reset, &LocalClock::default(), "it"), ("mercoledì 16 dicembre, 04:00 UTC".to_string(), "mer 16 dic, 04:00 UTC".to_string()));
        assert_eq!(when_words(reset, &LocalClock::default(), "en").1, "Wed 16 Dec, 04:00 UTC");
        // Where the player is: the evening before in New York.
        let new_york = LocalClock::new(vec![(0, -5 * 3_600)]).unwrap();
        assert_eq!(when_words(reset, &new_york, "en").1, "Tue 15 Dec, 23:00");
        let rome = LocalClock::new(vec![(0, 3_600)]).unwrap();
        assert_eq!(when_words(reset, &rome, "it").0, "mercoledì 16 dicembre, 05:00");
        assert_eq!(the_day(6, "it"), "la domenica");
        assert_eq!(the_day(2, "it"), "il mercoledì");
        assert_eq!((pct_it(8), pct_it(11), pct_it(12), pct_it(85), pct_it(1), pct_it(18)), ("l'8 %".into(), "l'11 %".into(), "il 12 %".into(), "l'85 %".into(), "l'1 %".into(), "il 18 %".into()));
    }

    #[test]
    fn the_head_line_says_the_reset_and_never_an_invented_band() {
        let reset = 1_797_393_600;
        let ranged = Outcome { p10: Some(805_000), p50: Some(1_204_999), p90: Some(1_600_000), mean: 1_210_000, evidence: Evidence::Market, cases: 900, ..Default::default() };
        assert_eq!(headline_in("it", reset, &LocalClock::default(), &ranged, 2), "Per il reset di mercoledì 16 dicembre (04:00 UTC): circa 120 g (tra 81 e 160)");
        assert_eq!(headline_in("en", reset, &LocalClock::default(), &ranged, 2), "For the reset on Wednesday 16 December (04:00 UTC): about 120g (81 to 160)");
        let point = Outcome::point(455_000, Evidence::FirstEstimate);
        assert_eq!(headline_in("it", reset, &LocalClock::default(), &point, 1), "Per il reset di mercoledì 16 dicembre (04:00 UTC): circa 46 g (senza fascia)");
        assert_eq!(headline_in("en", reset, &LocalClock::default(), &point, 1), "For the reset on Wednesday 16 December (04:00 UTC): about 46g (no range)");
        assert_eq!(headline_in("it", reset, &LocalClock::default(), &point, 0), "Per il reset: niente da preparare");
        assert_eq!(headline_in("en", reset, &LocalClock::default(), &point, 0), "For the reset: nothing to prepare");
    }

    /// German, French and Spanish: the catalogues' words, dates and coin
    /// letters in the same sentences (a test of the catalogues as much as
    /// of the code; `i18n::tests` has the rules).
    #[test]
    fn the_head_line_in_german_french_and_spanish() {
        let reset = 1_797_393_600;
        let ranged = Outcome { p10: Some(805_000), p50: Some(1_204_999), p90: Some(1_600_000), mean: 1_210_000, evidence: Evidence::Market, cases: 900, ..Default::default() };
        let point = Outcome::point(455_000, Evidence::FirstEstimate);
        if crate::i18n::is_language("de") {
            assert_eq!(date_words(reset, "de"), "16. Dezember");
            assert_eq!(when_words(reset, &LocalClock::default(), "de").1, "Mi, 16. Dez., 04:00 UTC");
            assert_eq!(headline_in("de", reset, &LocalClock::default(), &ranged, 2), "Für den Reset am Mittwoch, 16. Dezember (04:00 UTC): etwa 120 g (81 bis 160)");
            assert_eq!(amount_in("de", &point, 1), "Etwa 46 g (ohne Band)");
        }
        if crate::i18n::is_language("fr") {
            assert_eq!(date_words(reset, "fr"), "16 décembre");
            assert_eq!(headline_in("fr", reset, &LocalClock::default(), &ranged, 2), "Pour le reset du mercredi 16 décembre (04:00 UTC) : environ 120 po (de 81 à 160)");
            assert_eq!(headline_in("fr", reset, &LocalClock::default(), &point, 0), "Pour le reset : rien à préparer");
        }
        if crate::i18n::is_language("es") {
            assert_eq!(date_words(reset, "es"), "16 de diciembre");
            assert_eq!(headline_in("es", reset, &LocalClock::default(), &point, 1), "Para el reinicio del miércoles 16 de diciembre (04:00 UTC): unos 46 o (sin franja)");
        }
    }

    #[test]
    fn a_line_whose_gain_is_about_zero_is_no_stock() {
        let band = |p10, mean, p90| Outcome { p10: Some(p10), p50: Some(mean), p90: Some(p90), mean, evidence: Evidence::Market, cases: 900, ..Default::default() };
        // «43× Basic Campfire Kit … circa 0 g (tra 0 e 1)».
        assert!(!worth_stocking(&band(0, 4_000, 12_000)));
        assert!(!worth_stocking(&Outcome::point(0, Evidence::FirstEstimate)));
        assert!(!worth_stocking(&Outcome::point(9_999, Evidence::FirstEstimate)), "under a gold");
        // A gold on average but a loss one time in ten: not clearly positive.
        assert!(!worth_stocking(&band(-2_000, 15_000, 30_000)));
        assert!(worth_stocking(&band(5_000, 15_000, 30_000)));
        assert!(worth_stocking(&Outcome::point(10_000, Evidence::FirstEstimate)), "a gold without a band");
    }

    #[test]
    fn lots_take_a_days_share_one_a_day_seven_at_most() {
        // 22 units a day at the share, 24-hour listings: 60 units in three
        // lots of 22.
        assert_eq!(lots(60, 22.0, 24), (3, 22));
        // Shorter listings still post a day's worth at least.
        assert_eq!(lots(60, 22.0, 8), (3, 22));
        // More than a week's worth: seven lots, each bigger.
        assert_eq!(lots(300, 22.0, 24), (7, 43));
        assert_eq!(lots(5, 22.0, 24), (1, 5), "one lot holds what there is");
        assert_eq!(lots(3, 0.2, 24), (3, 1), "a slow item: one unit a day");
        assert_eq!(lots(0, 22.0, 24), (0, 0));
    }
}
