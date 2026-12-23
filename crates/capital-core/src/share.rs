//! Shared results: the weekly card a player who said yes sends to the
//! project's site, so that the figures of the farming places, of the advice
//! and of the goal's odds can be learned from real results and checked on
//! the weeks after.
//!
//! **One card a week for each install** ([`Card`]): the ISO week, the
//! client build, the version whose advice was followed, the region, the
//! kind of house, the character's level in bands of five, and totals only:
//!
//! * `farm`: by place (the zone and what was farmed most there), level band
//!   and alone or in a group: the minutes, all the kills, nodes and casts
//!   of those minutes, all their loot;
//! * `advice`: by kind of advice, the gold said and the gold come, the
//!   minutes said and taken;
//! * `lots`: auctions sold, expired and cancelled, by the units listed
//!   cheaper when posted and by length;
//! * `goals`: goals reached and missed, by the chance said (in tenths);
//! * `disenchants`: what came out, by band; `crates`: the Favor each sealed
//!   crate paid.
//!
//! **Never in it**: a name (character, guild, seller, item typed by hand),
//! a realm, gold owned, a price paid, a date or a time finer than the week,
//! free text. Small counts that could tell a player apart stay out: a
//! source seen under [`MIN_COUNT`] times, an item looted under
//! [`MIN_UNITS`] times, a place farmed under [`MIN_SECS`] seconds.
//!
//! A week stays open while the next one runs ([`open_weeks`]): a computer
//! that was off on Sunday, or a player who pastes the card by hand once a
//! week, still sends the whole of it. After that it is final.
//!
//! The addon writes the same card from its saved data (Share.lua) for
//! players without the app: `fixtures/share_save.lua` is the save both read
//! and `fixtures/share_body.json` the text both must write, to the letter.
//! The site's function (site/functions/api/share.js) refuses a card outside
//! the bounds of [`Card::check`].

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};

use crate::learn::{End, OwnCase, Strategy};
use crate::record::Outcome;
use crate::session::SourceKey;
use crate::{ItemId, Timestamp, DAY};

/// The card's format.
pub const VERSION: u32 = 1;
/// Seconds of farming a place needs in the week.
pub const MIN_SECS: i64 = 600;
/// Times a creature or a node must be seen to be named.
pub const MIN_COUNT: u64 = 5;
/// Units of an item that must be looted for it to be named.
pub const MIN_UNITS: u64 = 3;
/// Rows of a card at most.
pub const MAX_FARM: usize = 40;
pub const MAX_SOURCES: usize = 8;
pub const MAX_LOOT: usize = 24;
pub const MAX_BANDS: usize = 40;
pub const MAX_RESULTS: usize = 8;
pub const MAX_CRATES: usize = 24;
/// What a minute of play can hold at most: kills (openings, casts), units
/// of one item, copper. A place beyond them is no record of play.
pub const MAX_A_MINUTE: u64 = 30;
pub const MAX_UNITS_A_MINUTE: u64 = 100;
pub const MAX_COINS_A_MINUTE: i64 = 100_000;
/// The minutes of a week.
pub const WEEK_MINUTES: i64 = 7 * 1_440;
/// The largest gold of one case, and of a kind of advice in a week.
pub const MAX_CASE: i64 = 1_000_000_000;
pub const MAX_GOLD: i64 = 100_000_000_000;
/// The largest count of a row (cases, auctions, disenchants, hand-ins).
pub const MAX_COUNT: u32 = 5_000;
/// Units one disenchant can give, and Favor one crate can pay, at most.
pub const MAX_RESULT_UNITS: u64 = 20;
pub const MAX_FAVOR: i64 = 1_000;
/// Units listed cheaper at the post: none, up to 20, up to 200, more.
pub const AHEAD: [u64; 3] = [0, 20, 200];
/// The regions and the kinds of house a card names.
pub const REGIONS: [&str; 5] = ["us", "eu", "kr", "tw", "cn"];
pub const HOUSES: [&str; 5] = ["normal", "pvp", "rp", "rp-pvp", "hardcore"];
/// A region or a kind of house the save does not say.
pub const UNKNOWN: &str = "unknown";
/// The lengths of the install's random number and secret (letters and
/// digits).
pub const ID_LEN: usize = 22;
pub const KEY_LEN: usize = 43;

// ------------------------------------------------------------- the weeks

/// The week of a time: whole weeks (from Monday, UTC) since the one of
/// 1 January 1970.
pub fn week_index(at: Timestamp) -> i64 {
    (at.div_euclid(DAY) + 3).div_euclid(7)
}

/// The week's ISO name: `2026-W52`. A week belongs to the year of its
/// Thursday.
pub fn week_name(index: i64) -> String {
    let thursday = index * 7;
    let (mut year, mut first) = (1970i64, 0i64);
    loop {
        let days = if (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 { 366 } else { 365 };
        if thursday < first + days {
            return format!("{year:04}-W{:02}", (thursday - first) / 7 + 1);
        }
        first += days;
        year += 1;
    }
}

/// The weeks a card may still be sent for: the last one and this one.
pub fn open_weeks(now: Timestamp) -> [i64; 2] {
    let this = week_index(now);
    [this - 1, this]
}

// ------------------------------------------------------ what it is made of

/// A character, without a name: what the card says of the account.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Who {
    pub region: String,
    pub house: String,
    pub level: u32,
}

/// A farming session: who, when it ended, where, for how long, what.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Session {
    pub who: usize,
    pub at: Timestamp,
    pub zone: u32,
    pub secs: i64,
    pub coins: i64,
    /// The character's level when it began and whether it was in a group:
    /// `None` in a session kept before they were written down.
    pub level: Option<u32>,
    pub group: Option<bool>,
    pub sources: Vec<(String, u64)>,
    pub loot: Vec<(ItemId, u64)>,
}

/// An auction that ended: the units listed cheaper when it was posted, its
/// length, how it ended.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Lot {
    pub who: usize,
    pub at: Timestamp,
    pub ahead: u64,
    pub hours: u32,
    pub end: Outcome,
}

/// An advice followed, with what it said and what came ([`OwnCase`]).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Case {
    pub who: usize,
    pub at: Timestamp,
    pub kind: Strategy,
    pub said: Option<i64>,
    pub come: Option<i64>,
    pub minutes_said: Option<i64>,
    pub minutes: Option<i64>,
}

impl Case {
    /// What the card keeps of a case of the player's record: one that sold
    /// or was done (an auction that expired is in the lots).
    pub fn of(who: usize, c: &OwnCase) -> Option<Case> {
        matches!(c.end, End::Sold | End::Done).then(|| Case { who, at: c.at, kind: c.strategy, said: c.expected, come: c.realised, minutes_said: c.expected_minutes, minutes: c.minutes })
    }
}

/// A goal that ended reached, or past its deadline, with the chance said
/// when it was set (hundredths).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Goal {
    pub who: usize,
    pub at: Timestamp,
    pub chance: u32,
    pub reached: bool,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Disenchant {
    pub at: Timestamp,
    pub band: String,
    pub units: Vec<(ItemId, u64)>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct CrateHandIn {
    pub at: Timestamp,
    pub item: ItemId,
    pub favor: i64,
}

/// What a card is built from: the addon's records, without a name in them.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Input {
    /// The client build and the addon's version of the save.
    pub build: u32,
    pub version: String,
    /// Those in use the last time each week was played: `2026-W52` → them.
    pub weeks: BTreeMap<String, (String, u32)>,
    pub who: Vec<Who>,
    pub sessions: Vec<Session>,
    pub lots: Vec<Lot>,
    pub cases: Vec<Case>,
    pub goals: Vec<Goal>,
    pub disenchants: Vec<Disenchant>,
    pub crates: Vec<CrateHandIn>,
}

impl Input {
    /// Leaves out what ended outside the weeks still open.
    pub fn keep_open(&mut self, now: Timestamp) {
        let open = open_weeks(now);
        let keep = |at: Timestamp| open.contains(&week_index(at));
        self.sessions.retain(|x| keep(x.at));
        self.lots.retain(|x| keep(x.at));
        self.cases.retain(|x| keep(x.at));
        self.goals.retain(|x| keep(x.at));
        self.disenchants.retain(|x| keep(x.at));
        self.crates.retain(|x| keep(x.at));
        let names = open.map(week_name);
        self.weeks.retain(|w, _| names.contains(w));
    }

    /// Adds another save's records (a second account of the same player).
    pub fn add(&mut self, other: &Input) {
        let shift = self.who.len();
        if version_of(&other.version) > version_of(&self.version) {
            self.version.clone_from(&other.version);
        }
        self.build = self.build.max(other.build);
        for (week, noted) in &other.weeks {
            let mine = self.weeks.entry(week.clone()).or_insert_with(|| noted.clone());
            if version_of(&noted.0) > version_of(&mine.0) {
                *mine = noted.clone();
            }
        }
        self.who.extend(other.who.iter().cloned());
        self.sessions.extend(other.sessions.iter().cloned().map(|x| Session { who: x.who + shift, ..x }));
        self.lots.extend(other.lots.iter().map(|x| Lot { who: x.who + shift, ..*x }));
        self.cases.extend(other.cases.iter().map(|x| Case { who: x.who + shift, ..*x }));
        self.goals.extend(other.goals.iter().map(|x| Goal { who: x.who + shift, ..*x }));
        self.disenchants.extend(other.disenchants.iter().cloned());
        self.crates.extend(other.crates.iter().cloned());
    }
}

/// `0.20.1` → (0, 20, 1); `None` for anything else.
pub fn version_of(text: &str) -> Option<(u32, u32, u32)> {
    let mut parts = text.split('.').map(|p| (!p.is_empty() && p.len() <= 4 && p.bytes().all(|b| b.is_ascii_digit())).then(|| p.parse::<u32>().ok()).flatten());
    match (parts.next(), parts.next(), parts.next(), parts.next()) {
        (Some(Some(a)), Some(Some(b)), Some(Some(c)), None) => Some((a, b, c)),
        _ => None,
    }
}

// ------------------------------------------------------------- the card

#[derive(Clone, Debug, Default, PartialEq)]
pub struct FarmRow {
    pub zone: u32,
    pub level: Option<u32>,
    pub group: Option<bool>,
    pub sessions: u32,
    pub minutes: i64,
    pub coins: i64,
    /// All of those minutes, also the creatures and nodes too few to be
    /// named: what an hour gives is counted on these.
    pub kills: u64,
    pub nodes: u64,
    pub casts: u64,
    /// The most first.
    pub sources: Vec<(String, u64)>,
    pub loot: Vec<(ItemId, u64)>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct AdviceRow {
    pub kind: Strategy,
    /// Cases with the gold said and the gold come, and their sums.
    pub n: u32,
    pub said: i64,
    pub come: i64,
    /// Cases with the minutes said and taken, and their sums.
    pub timed: u32,
    pub minutes_said: i64,
    pub minutes: i64,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct LotRow {
    /// 0: none cheaper; 1: up to 20 units; 2: up to 200; 3: more.
    pub ahead: u32,
    pub hours: u32,
    pub sold: u32,
    pub expired: u32,
    pub cancelled: u32,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct GoalRow {
    /// The chance said, in tenths: 6 is 60 to 69 %; 9, 90 % or more.
    pub chance: u32,
    pub reached: u32,
    pub missed: u32,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct DisenchantRow {
    pub band: String,
    pub n: u32,
    pub units: Vec<(ItemId, u64)>,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct CrateRow {
    pub item: ItemId,
    pub favor: i64,
    pub n: u32,
}

/// One week of an install ([module docs](self)).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Card {
    pub week: String,
    pub build: u32,
    pub version: String,
    pub region: String,
    pub house: String,
    pub level: Option<u32>,
    pub farm: Vec<FarmRow>,
    pub advice: Vec<AdviceRow>,
    pub lots: Vec<LotRow>,
    pub goals: Vec<GoalRow>,
    pub disenchants: Vec<DisenchantRow>,
    pub crates: Vec<CrateRow>,
}

/// A level's band: 38 is 35 (35 to 39).
fn band(level: u32) -> u32 {
    level / 5 * 5
}

fn one_of(value: &str, known: &[&str]) -> String {
    if known.contains(&value) { value } else { UNKNOWN }.to_string()
}

/// The source a session had most of (the first by name on a tie).
fn top_source(sources: &[(String, u64)]) -> Option<&str> {
    let mut best: Option<&(String, u64)> = None;
    for s in sources {
        if best.map_or(true, |b| s.1 > b.1 || (s.1 == b.1 && s.0 < b.0)) {
            best = Some(s);
        }
    }
    best.filter(|b| b.1 > 0).map(|b| b.0.as_str())
}

/// The kills, the nodes (herbs and veins) and the casts of the fishing line
/// among some sources; a skinning and a chest are none of them.
fn totals<'a>(sources: impl IntoIterator<Item = (&'a String, &'a u64)>) -> [u64; 3] {
    let mut out = [0; 3];
    for (key, n) in sources {
        match SourceKey::parse(key) {
            Some(SourceKey::Creature(_)) => out[0] += n,
            Some(SourceKey::Object(_) | SourceKey::Herb(_) | SourceKey::Ore(_)) => out[1] += n,
            Some(SourceKey::Fishing(_)) => out[2] += n,
            Some(SourceKey::Skinning(_) | SourceKey::Other) | None => {}
        }
    }
    out
}

/// The card of one week.
pub fn card(input: &Input, week: i64) -> Card {
    let name = week_name(week);
    let (version, build) = input.weeks.get(&name).cloned().unwrap_or_else(|| (input.version.clone(), input.build));
    let inside = |at: Timestamp| week_index(at) == week;

    // The character with the most to say speaks for the header.
    let mut said = vec![0u32; input.who.len()];
    for who in input.sessions.iter().filter(|x| inside(x.at)).map(|x| x.who)
        .chain(input.lots.iter().filter(|x| inside(x.at)).map(|x| x.who))
        .chain(input.cases.iter().filter(|x| inside(x.at)).map(|x| x.who))
        .chain(input.goals.iter().filter(|x| inside(x.at)).map(|x| x.who))
    {
        if let Some(n) = said.get_mut(who) {
            *n += 1;
        }
    }
    let mut speaker: Option<usize> = None;
    for (i, w) in input.who.iter().enumerate() {
        if speaker.map_or(true, |s| said[i] > said[s] || (said[i] == said[s] && w.level > input.who[s].level)) {
            speaker = Some(i);
        }
    }
    let speaker = speaker.map(|i| &input.who[i]);

    Card {
        week: name,
        build,
        version: if version_of(&version).is_some() { version } else { "0.0.0".into() },
        region: one_of(speaker.map_or("", |w| w.region.as_str()), &REGIONS),
        house: one_of(speaker.map_or("", |w| w.house.as_str()), &HOUSES),
        level: speaker.map(|w| w.level).filter(|l| (1..=100).contains(l)).map(band),
        farm: farm_rows(input.sessions.iter().filter(|x| inside(x.at))),
        advice: advice_rows(input.cases.iter().filter(|x| inside(x.at))),
        lots: lot_rows(input.lots.iter().filter(|x| inside(x.at))),
        goals: goal_rows(input.goals.iter().filter(|x| inside(x.at))),
        disenchants: disenchant_rows(input.disenchants.iter().filter(|x| inside(x.at))),
        crates: crate_rows(input.crates.iter().filter(|x| inside(x.at))),
    }
}

/// The cards of the weeks still open, the older first; an empty one is
/// left out.
pub fn cards(input: &Input, now: Timestamp) -> Vec<Card> {
    open_weeks(now).into_iter().map(|w| card(input, w)).filter(|c| !c.is_empty() && c.check().is_ok()).collect()
}

fn farm_rows<'a>(sessions: impl Iterator<Item = &'a Session>) -> Vec<FarmRow> {
    #[derive(Default)]
    struct Sum {
        sessions: u32,
        secs: i64,
        coins: i64,
        sources: BTreeMap<String, u64>,
        loot: BTreeMap<ItemId, u64>,
    }
    let mut places: BTreeMap<(u32, String, Option<u32>, Option<bool>), Sum> = BTreeMap::new();
    for s in sessions {
        let Some(top) = top_source(&s.sources) else { continue };
        if s.secs <= 0 || s.zone == 0 || s.coins < 0 {
            continue;
        }
        let level = s.level.filter(|l| (1..=100).contains(l)).map(band);
        let sum = places.entry((s.zone, top.to_string(), level, s.group)).or_default();
        sum.sessions += 1;
        sum.secs += s.secs;
        sum.coins += s.coins;
        for (key, n) in &s.sources {
            *sum.sources.entry(key.clone()).or_default() += n;
        }
        for (item, n) in &s.loot {
            *sum.loot.entry(*item).or_default() += n;
        }
    }
    let mut rows: Vec<(String, FarmRow)> = Vec::new();
    for ((zone, top, level, group), sum) in places {
        let minutes = (sum.secs + 30) / 60;
        let times: u64 = sum.sources.values().sum();
        if sum.secs < MIN_SECS || minutes > WEEK_MINUTES || times > MAX_A_MINUTE * minutes as u64 || sum.coins > MAX_COINS_A_MINUTE * minutes || sum.loot.values().any(|n| *n > MAX_UNITS_A_MINUTE * minutes as u64) {
            continue;
        }
        let [kills, nodes, casts] = totals(&sum.sources);
        let mut sources: Vec<(String, u64)> = sum.sources.into_iter().filter(|(_, n)| *n >= MIN_COUNT).collect();
        sources.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
        sources.truncate(MAX_SOURCES);
        if sources.is_empty() {
            continue;
        }
        let mut loot: Vec<(ItemId, u64)> = sum.loot.into_iter().filter(|(_, n)| *n >= MIN_UNITS).collect();
        loot.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
        loot.truncate(MAX_LOOT);
        rows.push((top, FarmRow { zone, level, group, sessions: sum.sessions, minutes, coins: sum.coins, kills, nodes, casts, sources, loot }));
    }
    // The places farmed longest first (then by zone, source, level, group:
    // the map's order, which a stable sort keeps).
    rows.sort_by_key(|(_, r)| std::cmp::Reverse(r.minutes));
    rows.truncate(MAX_FARM);
    rows.into_iter().map(|(_, r)| r).collect()
}

fn advice_rows<'a>(cases: impl Iterator<Item = &'a Case>) -> Vec<AdviceRow> {
    let mut rows = Strategy::ALL.map(|kind| AdviceRow { kind, n: 0, said: 0, come: 0, timed: 0, minutes_said: 0, minutes: 0 });
    for c in cases {
        let Some(r) = rows.iter_mut().find(|r| r.kind == c.kind) else { continue };
        if let (Some(said), Some(come)) = (c.said, c.come) {
            if (1..=MAX_CASE).contains(&said) && come.abs() <= MAX_CASE && r.n < MAX_COUNT {
                r.n += 1;
                r.said += said;
                r.come += come;
            }
        }
        if let (Some(said), Some(took)) = (c.minutes_said, c.minutes) {
            if (1..=60 * 1_440).contains(&said) && (0..=60 * 1_440).contains(&took) && r.timed < MAX_COUNT {
                r.timed += 1;
                r.minutes_said += said;
                r.minutes += took;
            }
        }
    }
    rows.into_iter().filter(|r| (r.n > 0 || r.timed > 0) && r.said <= MAX_GOLD && r.come.abs() <= MAX_GOLD).collect()
}

/// The band of the units listed cheaper ([`AHEAD`]).
fn ahead_band(units: u64) -> u32 {
    AHEAD.iter().position(|top| units <= *top).unwrap_or(AHEAD.len()) as u32
}

fn lot_rows<'a>(lots: impl Iterator<Item = &'a Lot>) -> Vec<LotRow> {
    let mut rows: BTreeMap<(u32, u32), LotRow> = BTreeMap::new();
    for l in lots.filter(|l| matches!(l.hours, 2 | 8 | 24)) {
        let key = (ahead_band(l.ahead), l.hours);
        let r = rows.entry(key).or_insert(LotRow { ahead: key.0, hours: key.1, ..LotRow::default() });
        let n = match l.end {
            Outcome::Sold => &mut r.sold,
            Outcome::Expired => &mut r.expired,
            Outcome::Cancelled => &mut r.cancelled,
        };
        *n = (*n + 1).min(MAX_COUNT);
    }
    rows.into_values().collect()
}

fn goal_rows<'a>(goals: impl Iterator<Item = &'a Goal>) -> Vec<GoalRow> {
    let mut rows: BTreeMap<u32, GoalRow> = BTreeMap::new();
    for g in goals.filter(|g| g.chance <= 100) {
        let chance = (g.chance / 10).min(9);
        let r = rows.entry(chance).or_insert(GoalRow { chance, ..GoalRow::default() });
        let n = if g.reached { &mut r.reached } else { &mut r.missed };
        *n = (*n + 1).min(MAX_COUNT);
    }
    rows.into_values().collect()
}

/// A band of the disenchanting rules as the addon writes it:
/// `<2|3|4>:<armor|weapon|any>:<top level|top>`.
pub fn valid_band(key: &str) -> bool {
    let mut parts = key.split(':');
    let (Some(q), Some(gear), Some(top), None) = (parts.next(), parts.next(), parts.next(), parts.next()) else { return false };
    matches!(q, "2" | "3" | "4") && matches!(gear, "armor" | "weapon" | "any") && (top == "top" || (!top.starts_with('0') && top.len() <= 3 && !top.is_empty() && top.bytes().all(|b| b.is_ascii_digit())))
}

/// What was farmed, by the key the addon writes ([`SourceKey`]): its letter
/// and a number.
pub fn valid_source(key: &str) -> bool {
    (2..=10).contains(&key.len()) && key.is_ascii() && key[1..].bytes().all(|b| b.is_ascii_digit()) && SourceKey::parse(key).is_some()
}

fn disenchant_rows<'a>(list: impl Iterator<Item = &'a Disenchant>) -> Vec<DisenchantRow> {
    let mut bands: BTreeMap<&str, (u32, BTreeMap<ItemId, u64>)> = BTreeMap::new();
    for d in list.filter(|d| valid_band(&d.band) && !d.units.is_empty() && d.units.iter().all(|(_, n)| (1..=MAX_RESULT_UNITS).contains(n))) {
        let b = bands.entry(d.band.as_str()).or_default();
        if b.0 >= MAX_COUNT {
            continue;
        }
        b.0 += 1;
        for (item, n) in &d.units {
            *b.1.entry(*item).or_default() += n;
        }
    }
    bands
        .into_iter()
        .take(MAX_BANDS)
        .map(|(band, (n, units))| {
            let mut units: Vec<(ItemId, u64)> = units.into_iter().collect();
            units.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
            units.truncate(MAX_RESULTS);
            DisenchantRow { band: band.to_string(), n, units }
        })
        .collect()
}

fn crate_rows<'a>(list: impl Iterator<Item = &'a CrateHandIn>) -> Vec<CrateRow> {
    let mut rows: BTreeMap<(ItemId, i64), u32> = BTreeMap::new();
    for c in list.filter(|c| c.item > 0 && (1..=MAX_FAVOR).contains(&c.favor)) {
        let n = rows.entry((c.item, c.favor)).or_default();
        *n = (*n + 1).min(MAX_COUNT);
    }
    rows.into_iter().take(MAX_CRATES).map(|((item, favor), n)| CrateRow { item, favor, n }).collect()
}

impl Card {
    /// Nothing happened that week: no card is sent for it.
    pub fn is_empty(&self) -> bool {
        self.farm.is_empty() && self.advice.is_empty() && self.lots.is_empty() && self.goals.is_empty() && self.disenchants.is_empty() && self.crates.is_empty()
    }

    /// The bounds the site holds a card to: the first one broken, in words.
    pub fn check(&self) -> Result<(), String> {
        let ok = |good: bool, what: &str| if good { Ok(()) } else { Err(what.to_string()) };
        let level = |l: Option<u32>| l.map_or(true, |l| l <= 100 && l % 5 == 0);
        let item = |i: ItemId| (1..10_000_000).contains(&i);
        ok(self.week.len() == 8 && self.week.is_ascii() && &self.week[4..6] == "-W", "week")?;
        ok(self.build < 100_000_000, "build")?;
        ok(version_of(&self.version).is_some(), "version")?;
        ok(self.region == UNKNOWN || REGIONS.contains(&self.region.as_str()), "region")?;
        ok(self.house == UNKNOWN || HOUSES.contains(&self.house.as_str()), "house")?;
        ok(level(self.level), "level")?;
        ok(self.farm.len() <= MAX_FARM, "farm rows")?;
        for r in &self.farm {
            let m = r.minutes;
            ok(r.zone > 0 && r.zone < 1_000_000 && level(r.level), "a place")?;
            ok((MIN_SECS / 60..=WEEK_MINUTES).contains(&m) && r.sessions >= 1 && i64::from(r.sessions) <= m, "a place's minutes")?;
            ok((0..=MAX_COINS_A_MINUTE * m).contains(&r.coins), "a place's coins")?;
            ok((1..=MAX_SOURCES).contains(&r.sources.len()) && r.loot.len() <= MAX_LOOT, "a place's lists")?;
            ok(r.sources.iter().all(|(k, n)| valid_source(k) && *n >= MIN_COUNT), "a source")?;
            let (all, named) = ([r.kills, r.nodes, r.casts], totals(r.sources.iter().map(|(k, n)| (k, n))));
            ok(r.sources.iter().map(|s| s.1).sum::<u64>() <= MAX_A_MINUTE * m as u64 && all.iter().sum::<u64>() <= MAX_A_MINUTE * m as u64 && all.iter().zip(named).all(|(a, n)| *a >= n), "a place's kills")?;
            ok(r.loot.iter().all(|(i, n)| item(*i) && (MIN_UNITS..=MAX_UNITS_A_MINUTE * m as u64).contains(n)), "a place's loot")?;
        }
        ok(self.farm.iter().map(|r| r.minutes).sum::<i64>() <= 2 * WEEK_MINUTES, "the week's minutes")?;
        for r in &self.advice {
            ok(r.n <= MAX_COUNT && r.timed <= MAX_COUNT && r.n + r.timed > 0, "an advice's cases")?;
            ok((0..=MAX_GOLD).contains(&r.said) && r.come.abs() <= MAX_GOLD && (r.n > 0 || (r.said == 0 && r.come == 0)), "an advice's gold")?;
            let most = i64::from(r.timed) * 60 * 1_440;
            ok((0..=most).contains(&r.minutes_said) && (0..=most).contains(&r.minutes), "an advice's minutes")?;
        }
        ok(self.disenchants.len() <= MAX_BANDS && self.crates.len() <= MAX_CRATES, "rows")?;
        for r in &self.disenchants {
            ok(valid_band(&r.band) && (1..=MAX_COUNT).contains(&r.n) && (1..=MAX_RESULTS).contains(&r.units.len()), "a band")?;
            ok(r.units.iter().all(|(i, n)| item(*i) && (1..=MAX_RESULT_UNITS * u64::from(r.n)).contains(n)), "a band's results")?;
        }
        for r in &self.crates {
            ok(item(r.item) && (1..=MAX_FAVOR).contains(&r.favor) && (1..=MAX_COUNT).contains(&r.n), "a crate")?;
        }
        Ok(())
    }
}

// ------------------------------------------------------------- the text

fn opt<T: std::fmt::Display>(v: Option<T>) -> String {
    v.map_or_else(|| "null".to_string(), |v| v.to_string())
}

/// `{"c1234": 51, "c1240": 12}`.
fn map<K: std::fmt::Display>(list: &[(K, u64)]) -> String {
    let inner: Vec<String> = list.iter().map(|(k, n)| format!("\"{k}\": {n}")).collect();
    format!("{{{}}}", inner.join(", "))
}

/// A list, one row a line.
fn rows(name: &str, lines: &[String], last: bool) -> String {
    let end = if last { "" } else { "," };
    if lines.is_empty() {
        return format!("      \"{name}\": []{end}\n");
    }
    format!("      \"{name}\": [\n        {}\n      ]{end}\n", lines.join(",\n        "))
}

/// The text sent: the install's random number and its cards, one row a
/// line, so that a player can read it. What the preview shows is this very
/// text.
pub fn body(id: &str, cards: &[Card]) -> String {
    let mut out = format!("{{\n  \"v\": {VERSION},\n  \"id\": \"{id}\",\n  \"cards\": [");
    for (i, c) in cards.iter().enumerate() {
        out.push_str(if i == 0 { "\n    {\n" } else { ",\n    {\n" });
        out.push_str(&format!(
            "      \"week\": \"{}\",\n      \"build\": {},\n      \"version\": \"{}\",\n      \"region\": \"{}\",\n      \"house\": \"{}\",\n      \"level\": {},\n",
            c.week, c.build, c.version, c.region, c.house, opt(c.level)
        ));
        let farm: Vec<String> = c
            .farm
            .iter()
            .map(|r| {
                format!(
                    "{{\"zone\": {}, \"level\": {}, \"group\": {}, \"sessions\": {}, \"minutes\": {}, \"coins\": {}, \"kills\": {}, \"nodes\": {}, \"casts\": {}, \"sources\": {}, \"loot\": {}}}",
                    r.zone, opt(r.level), opt(r.group), r.sessions, r.minutes, r.coins, r.kills, r.nodes, r.casts, map(&r.sources), map(&r.loot)
                )
            })
            .collect();
        let advice: Vec<String> = c
            .advice
            .iter()
            .map(|r| format!("{{\"kind\": \"{}\", \"n\": {}, \"said\": {}, \"come\": {}, \"timed\": {}, \"minutes_said\": {}, \"minutes\": {}}}", r.kind.as_str(), r.n, r.said, r.come, r.timed, r.minutes_said, r.minutes))
            .collect();
        let lots: Vec<String> = c.lots.iter().map(|r| format!("{{\"ahead\": {}, \"hours\": {}, \"sold\": {}, \"expired\": {}, \"cancelled\": {}}}", r.ahead, r.hours, r.sold, r.expired, r.cancelled)).collect();
        let goals: Vec<String> = c.goals.iter().map(|r| format!("{{\"chance\": {}, \"reached\": {}, \"missed\": {}}}", r.chance, r.reached, r.missed)).collect();
        let disenchants: Vec<String> = c.disenchants.iter().map(|r| format!("{{\"band\": \"{}\", \"n\": {}, \"units\": {}}}", r.band, r.n, map(&r.units))).collect();
        let crates: Vec<String> = c.crates.iter().map(|r| format!("{{\"crate\": {}, \"favor\": {}, \"n\": {}}}", r.item, r.favor, r.n)).collect();
        out.push_str(&rows("farm", &farm, false));
        out.push_str(&rows("advice", &advice, false));
        out.push_str(&rows("lots", &lots, false));
        out.push_str(&rows("goals", &goals, false));
        out.push_str(&rows("disenchants", &disenchants, false));
        out.push_str(&rows("crates", &crates, true));
        out.push_str("    }");
    }
    out.push_str(if cards.is_empty() { "]\n}\n" } else { "\n  ]\n}\n" });
    out
}

/// An install's random number or secret: letters and digits, of that length.
pub fn valid_token(text: &str, len: usize) -> bool {
    text.len() == len && text.bytes().all(|b| b.is_ascii_alphanumeric())
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::{prop, prop_assert_eq, proptest};

    /// 23 December 2026, 12:00 UTC (a Wednesday).
    const NOW: i64 = 1_797_724_800 + 3 * DAY + 12 * 3_600;

    fn at(text: &str) -> i64 {
        // Days from the civil date (Hinnant).
        let p: Vec<i64> = text.split('-').map(|x| x.parse().unwrap()).collect();
        let (y, m, d) = (if p[1] <= 2 { p[0] - 1 } else { p[0] }, p[1], p[2]);
        let era = y.div_euclid(400);
        let yoe = y - era * 400;
        let doy = (153 * (if m > 2 { m - 3 } else { m + 9 }) + 2) / 5 + d - 1;
        (era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468) * DAY
    }

    #[test]
    fn weeks_are_the_calendars() {
        for (day, week) in [
            ("1970-01-01", "1970-W01"),
            ("2026-12-20", "2026-W51"),
            ("2026-12-21", "2026-W52"),
            ("2026-12-23", "2026-W52"),
            ("2027-01-03", "2026-W53"),
            ("2027-01-04", "2027-W01"),
            ("2024-12-30", "2025-W01"),
            ("2028-01-01", "2027-W52"),
        ] {
            assert_eq!(week_name(week_index(at(day))), week, "{day}");
        }
        // Monday at midnight begins it; the week before stays open.
        let monday = at("2026-12-21");
        assert_eq!(week_index(monday - 1) + 1, week_index(monday));
        assert_eq!(open_weeks(monday).map(week_name), ["2026-W51", "2026-W52"]);
    }

    fn session(who: usize, secs: i64, sources: &[(&str, u64)], loot: &[(u32, u64)]) -> Session {
        Session { who, at: NOW - DAY, zone: 1_436, secs, coins: 500, level: Some(17), group: Some(false), sources: sources.iter().map(|(k, n)| (k.to_string(), *n)).collect(), loot: loot.to_vec() }
    }

    fn input() -> Input {
        Input {
            build: 71_309,
            version: "0.20.0".into(),
            who: vec![Who { region: "eu".into(), house: "normal".into(), level: 38 }, Who { region: "us".into(), house: "pvp".into(), level: 60 }],
            ..Input::default()
        }
    }

    #[test]
    fn a_place_is_all_the_loot_over_all_the_minutes() {
        let mut i = input();
        i.sessions = vec![session(0, 900, &[("c117", 30), ("c118", 12)], &[(2_589, 20), (2_592, 2)]), session(0, 930, &[("c117", 28), ("c999", 4)], &[(2_589, 11)])];
        let c = card(&i, week_index(NOW));
        assert_eq!(c.farm.len(), 1);
        let r = &c.farm[0];
        assert_eq!((r.sessions, r.minutes, r.coins, r.level, r.group), (2, 31, 1_000, Some(15), Some(false)));
        assert_eq!(r.sources, [("c117".to_string(), 58), ("c118".to_string(), 12)], "a creature met four times is not named");
        assert_eq!((r.kills, r.nodes, r.casts), (74, 0, 0), "but it is among the kills of those minutes");
        assert_eq!(r.loot, [(2_589, 31)], "nor an item looted twice");
        // Another level band, or a group, is another row; nine minutes none.
        i.sessions[1].level = Some(21);
        assert_eq!(card(&i, week_index(NOW)).farm.len(), 2);
        i.sessions[1].secs = 540;
        assert_eq!(card(&i, week_index(NOW)).farm.len(), 1);
    }

    #[test]
    fn a_place_no_player_could_farm_is_left_out() {
        let mut i = input();
        i.sessions = vec![session(0, 600, &[("c117", 301)], &[])];
        assert!(card(&i, week_index(NOW)).farm.is_empty(), "thirty kills a minute at most");
        i.sessions = vec![session(0, 600, &[("c117", 50)], &[(2_589, 1_001)])];
        assert!(card(&i, week_index(NOW)).farm.is_empty(), "a hundred units a minute at most");
    }

    #[test]
    fn the_character_with_the_most_to_say_speaks_and_nothing_makes_no_card() {
        let mut i = input();
        assert!(cards(&i, NOW).is_empty(), "nothing to say: no card");
        assert_eq!(card(&i, week_index(NOW)).region, "us", "the highest, when none has more");
        i.lots = vec![Lot { who: 0, at: NOW, ahead: 0, hours: 24, end: Outcome::Sold }];
        let c = &cards(&i, NOW)[0];
        assert_eq!((c.region.as_str(), c.house.as_str(), c.level), ("eu", "normal", Some(35)));
        i.who[0].region = "moon".into();
        assert_eq!(cards(&i, NOW)[0].region, UNKNOWN);
    }

    #[test]
    fn advice_lots_goals_disenchants_and_crates_are_counted() {
        let mut i = input();
        let case = |kind, said, come| Case { who: 0, at: NOW, kind, said, come, minutes_said: Some(60), minutes: Some(90) };
        i.cases = vec![case(Strategy::Craft, Some(1_000), Some(900)), case(Strategy::Craft, Some(500), None), case(Strategy::Sell, Some(-5), Some(10))];
        let lot = |ahead, end| Lot { who: 0, at: NOW, ahead, hours: 24, end };
        i.lots = vec![lot(0, Outcome::Sold), lot(1, Outcome::Expired), lot(20, Outcome::Cancelled), lot(21, Outcome::Sold), lot(500, Outcome::Sold)];
        i.goals = vec![Goal { who: 0, at: NOW, chance: 100, reached: true }, Goal { who: 0, at: NOW, chance: 64, reached: false }];
        i.disenchants = vec![Disenchant { at: NOW, band: "2:armor:25".into(), units: vec![(10_940, 4)] }, Disenchant { at: NOW, band: "2:armor:25".into(), units: vec![(10_998, 1)] }];
        i.crates = vec![CrateHandIn { at: NOW, item: 248_765, favor: 5 }, CrateHandIn { at: NOW, item: 248_765, favor: 5 }];
        let c = &cards(&i, NOW)[0];
        assert_eq!(c.advice[0], AdviceRow { kind: Strategy::Sell, n: 0, said: 0, come: 0, timed: 1, minutes_said: 60, minutes: 90 }, "a loss said has no ratio");
        assert_eq!(c.advice[1], AdviceRow { kind: Strategy::Craft, n: 1, said: 1_000, come: 900, timed: 2, minutes_said: 120, minutes: 180 });
        assert_eq!(c.lots.iter().map(|r| (r.ahead, r.sold, r.expired, r.cancelled)).collect::<Vec<_>>(), [(0, 1, 0, 0), (1, 0, 1, 1), (2, 1, 0, 0), (3, 1, 0, 0)]);
        assert_eq!(c.goals, [GoalRow { chance: 6, reached: 0, missed: 1 }, GoalRow { chance: 9, reached: 1, missed: 0 }]);
        assert_eq!(c.disenchants[0].n, 2);
        assert_eq!(c.crates, [CrateRow { item: 248_765, favor: 5, n: 2 }]);
        // The week before is a card of its own, with the version noted then.
        i.crates[0].at = NOW - 7 * DAY;
        i.weeks.insert("2026-W51".into(), ("0.19.0".into(), 71_139));
        let both = cards(&i, NOW);
        assert_eq!(both.iter().map(|c| (c.week.as_str(), c.version.as_str(), c.build)).collect::<Vec<_>>(), [("2026-W51", "0.19.0", 71_139), ("2026-W52", "0.20.0", 71_309)]);
    }

    #[test]
    fn a_second_account_adds_up_and_old_records_leave() {
        let mut a = input();
        a.crates = vec![CrateHandIn { at: NOW, item: 1, favor: 5 }];
        let mut b = input();
        b.version = "0.20.1".into();
        b.lots = vec![Lot { who: 1, at: NOW, ahead: 0, hours: 2, end: Outcome::Sold }, Lot { who: 1, at: NOW - 14 * DAY, ahead: 0, hours: 2, end: Outcome::Sold }];
        b.keep_open(NOW);
        assert_eq!(b.lots.len(), 1);
        a.add(&b);
        assert_eq!((a.version.as_str(), a.who.len(), a.lots[0].who), ("0.20.1", 4, 3));
        let c = &cards(&a, NOW)[0];
        assert_eq!((c.lots.len(), c.crates.len()), (1, 1));
    }

    proptest! {
        /// Whatever the save says, the card sent is one the site takes.
        #[test]
        fn every_card_stays_inside_the_bounds(
            sessions in prop::collection::vec((0i64..20_000, 0u32..3, 0u64..5_000, 0i64..9_000_000, prop::option::of(0u32..200), 0u64..9_000), 0..60),
            cases in prop::collection::vec((prop::option::of(-2_000_000_000i64..2_000_000_000), prop::option::of(-2_000_000_000i64..2_000_000_000), prop::option::of(-5i64..100_000)), 0..40),
            units in prop::collection::vec((0u32..5, 0u64..30), 0..30),
        ) {
            let mut i = input();
            i.sessions = sessions.iter().map(|(secs, zone, n, coins, level, loot)| Session { who: 0, at: NOW, zone: *zone, secs: *secs, coins: *coins, level: *level, group: None, sources: vec![(format!("c{}", n % 7), *n), ("x0".into(), n / 9)], loot: vec![(2_589, *loot), (118, loot / 50)] }).collect();
            i.cases = cases.iter().map(|(said, come, m)| Case { who: 0, at: NOW, kind: Strategy::Deal, said: *said, come: *come, minutes_said: *m, minutes: *m }).collect();
            i.disenchants = units.iter().map(|(item, n)| Disenchant { at: NOW, band: "3:any:top".into(), units: vec![(*item + 1, *n)] }).collect();
            i.crates = units.iter().map(|(item, n)| CrateHandIn { at: NOW, item: *item, favor: *n as i64 }).collect();
            let c = card(&i, week_index(NOW));
            prop_assert_eq!(c.check(), Ok(()));
        }
    }

    #[test]
    fn the_text_is_json_a_player_can_read() {
        let mut i = input();
        i.sessions = vec![session(0, 900, &[("c117", 30)], &[(2_589, 20)])];
        let text = body("abcdefghijklmnopqrstuv", &cards(&i, NOW));
        let v: serde_json::Value = serde_json::from_str(&text).unwrap();
        assert_eq!(v["cards"][0]["farm"][0]["sources"]["c117"], 30);
        assert_eq!(v["cards"][0]["advice"], serde_json::json!([]));
        assert!(text.lines().all(|l| l.len() < 900));
        let none: serde_json::Value = serde_json::from_str(&body("abcdefghijklmnopqrstuv", &[])).unwrap();
        assert_eq!(none["cards"], serde_json::json!([]));
    }
}
