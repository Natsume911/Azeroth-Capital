//! The game's calendar: dated events that move the market (raid openings,
//! weekly resets) and the items each one tends to move, with their prices
//! now. The facts come from Blizzard's announcements, the game's own
//! calendar (read in game by the addon) and the market's own history around
//! them; an event lists only what was observed or announced.

use serde::{Deserialize, Serialize};

use capital_core::market::{MarketKey, Region};
use capital_core::{ItemId, Timestamp};

use crate::analysis::tr;
use crate::views::{MarketFilter, MarketSort};
use crate::{Engine, Result};
use crate::i18n::trf;

const DAY: Timestamp = 86_400;
const WEEK: Timestamp = 7 * DAY;
/// Events this far ahead are listed, and those started this recently (with
/// what they were measured to do).
const AHEAD: Timestamp = 21 * DAY;
const SINCE: Timestamp = 14 * DAY;
/// The run-up starts this long before an event: its prices then are the
/// base its effect is measured from.
pub(crate) const RUN_UP: Timestamp = 14 * DAY;

/// What an event is expected to do to an item.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum Expect {
    /// Demand rises with the event.
    #[serde(alias = "up")]
    Up,
    /// Supply grows or demand moves elsewhere.
    #[serde(alias = "down")]
    Down,
}

// ------------------------------------------------------------ the calendar
//
// The events are data, not code: `data/events.json` is built into the app
// and the same file on the project's repository replaces it when newer, so
// a date Blizzard announces tomorrow needs no new version (a daily job on
// the repository proposes the dates of Blizzard's news as changes to it).
// The file holds only public facts: no request carries anything about the
// player. What the game's own calendar lists, read in game by the addon,
// is merged in: its dates win (see `Calendar::with_game`).

/// Format of the calendar file this build reads.
const CALENDAR_VERSION: u32 = 1;
const BUILT_IN: &str = include_str!("../data/events.json");
/// Where the current calendar is published.
pub const CALENDAR_URL: &str = "https://raw.githubusercontent.com/Natsume911/Azeroth-Capital/main/crates/capital-engine/data/events.json";
const CALENDAR_KEY: &str = "calendar.json";
const CALENDAR_MAX_BYTES: usize = 256 * 1024;
const MAX_EVENTS: usize = 200;
const MAX_WATCH: usize = 40;
/// Events and watched items worked out at once: each watched item costs a
/// search of the market, so a file that lists many is cut, not obeyed.
const MAX_LISTED: usize = 24;
const MAX_WATCHED: usize = 120;
/// Kinds this build shows; others in a newer file are left out. `other`:
/// an event of the game's calendar that is none of these (a battleground
/// weekend).
const KINDS: &[&str] = &["raid", "holiday", "faire", "patch", "other"];
/// Setting: what the game's calendar listed, by region (`GameReads`).
const GAME_KEY: &str = "calendar.game";
/// Regions the calendar knows.
const REGIONS: [&str; 4] = ["eu", "us", "kr", "tw"];
/// How far apart an event of the file and one of the game's calendar may
/// start and still be the same.
const SAME_EVENT: Timestamp = 3 * DAY;
/// Events of the game's calendar kept a region (the newest), and how long
/// past ones stay (the studies of the next ones look back at them).
const MAX_GAME_EVENTS: usize = 150;
const GAME_KEPT: Timestamp = 400 * DAY;
/// Where a date of the game's calendar comes from, in the app's words.
const GAME_SOURCE: &str = "the game's calendar, read in game";

#[derive(Clone, Debug, Deserialize)]
struct Text {
    it: String,
    en: String,
}

impl Text {
    fn both(text: &str) -> Text {
        Text { it: text.to_string(), en: text.to_string() }
    }
}

#[derive(Clone, Debug, Deserialize)]
struct WatchDef {
    name: String,
    expect: Expect,
    why: Text,
}

fn yes() -> bool {
    true
}

#[derive(Clone, Debug, Deserialize)]
struct EventDef {
    id: String,
    kind: String,
    /// `2026-12-09T23:00:00Z`.
    at: String,
    #[serde(default)]
    ends: Option<String>,
    /// Regions it happens in (`eu`, `us`…); empty for every region.
    #[serde(default)]
    regions: Vec<String>,
    /// Whether Blizzard announced it; otherwise `source` says who did.
    #[serde(default = "yes")]
    announced: bool,
    #[serde(default)]
    source: String,
    title: Text,
    detail: Text,
    /// Items to watch; when empty, the app lists what the last event of
    /// the kind measurably moved (`event_study::Engine::learned_watch`).
    #[serde(default)]
    watch: Vec<WatchDef>,
    /// The id the game's own calendar gives this event (a holiday's), when
    /// known: the game's entry is matched to it by this id.
    #[serde(default)]
    game: Option<u32>,
}

#[derive(Clone, Debug, Deserialize)]
struct CalendarFile {
    version: u32,
    updated: String,
    events: Vec<EventDef>,
}

#[derive(Clone, Debug)]
struct Event {
    def: EventDef,
    at: Timestamp,
    ends: Option<Timestamp>,
    /// Its dates come from the game's calendar.
    from_game: bool,
}

impl Event {
    /// What ties the occurrences of one recurring event together: the
    /// game's id of a holiday, else its id without the date
    /// (`winter-veil-2026` → `winter-veil`).
    fn series(&self) -> String {
        if let Some(game) = self.def.game {
            return format!("game-{game}");
        }
        let mut parts: Vec<&str> = self.def.id.split('-').collect();
        while parts.len() > 1 && parts.last().is_some_and(|p| !p.is_empty() && p.bytes().all(|b| b.is_ascii_digit())) {
            parts.pop();
        }
        parts.join("-")
    }

    fn in_region(&self, region: &str) -> bool {
        self.def.regions.is_empty() || self.def.regions.iter().any(|r| r.eq_ignore_ascii_case(region))
    }
}

/// What the game's calendar listed in one region, as last read in game.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub(crate) struct GameRead {
    pub read_at: Timestamp,
    /// The client's language when it was read: `it`, `en`, or empty for
    /// another (its titles are in it).
    #[serde(default)]
    pub language: String,
    /// The span read: every event starting in it that the game listed is
    /// here.
    pub from: Timestamp,
    pub to: Timestamp,
    pub events: Vec<capital_savedvars::export::GameCalendarEvent>,
}

/// By region (`eu`).
type GameReads = std::collections::BTreeMap<String, GameRead>;

/// The dated events known: the file built into the app, or a newer one
/// downloaded since.
#[derive(Clone, Debug)]
pub struct Calendar {
    /// The day the file was last edited (`2026-12-08`).
    pub updated: String,
    events: Vec<Event>,
}

/// `20261216`: the UTC day of a time.
fn day_key(t: Timestamp) -> String {
    // The civil date from days since the epoch (proleptic Gregorian).
    let z = t.div_euclid(DAY) + 719_468;
    let era = z.div_euclid(146_097);
    let day_of_era = z - era * 146_097;
    let year_of_era = (day_of_era - day_of_era / 1_460 + day_of_era / 36_524 - day_of_era / 146_096) / 365;
    let day_of_year = day_of_era - (365 * year_of_era + year_of_era / 4 - year_of_era / 100);
    let mp = (5 * day_of_year + 2) / 153;
    let d = day_of_year - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = year_of_era + era * 400 + i64::from(m <= 2);
    format!("{y:04}{m:02}{d:02}")
}

/// Seconds since the epoch of `YYYY-MM-DDTHH:MM:SSZ` (UTC only).
fn parse_utc(s: &str) -> Option<Timestamp> {
    let b = s.as_bytes();
    if b.len() != 20 || b[4] != b'-' || b[7] != b'-' || b[10] != b'T' || b[13] != b':' || b[16] != b':' || b[19] != b'Z' {
        return None;
    }
    let n = |from: usize, to: usize| s.get(from..to)?.parse::<i64>().ok();
    let (y, m, d, h, min, sec) = (n(0, 4)?, n(5, 7)?, n(8, 10)?, n(11, 13)?, n(14, 16)?, n(17, 19)?);
    if !(1..=12).contains(&m) || !(1..=31).contains(&d) || h > 23 || min > 59 || sec > 59 {
        return None;
    }
    // Days from the civil date (proleptic Gregorian calendar).
    let y = if m <= 2 { y - 1 } else { y };
    let era = y.div_euclid(400);
    let year_of_era = y - era * 400;
    let day_of_year = (153 * (if m > 2 { m - 3 } else { m + 9 }) + 2) / 5 + d - 1;
    let day_of_era = year_of_era * 365 + year_of_era / 4 - year_of_era / 100 + day_of_year;
    Some((era * 146_097 + day_of_era - 719_468) * DAY + h * 3_600 + min * 60 + sec)
}

fn clip(s: &str, max: usize) -> String {
    s.chars().filter(|c| !c.is_control()).take(max).collect()
}

impl Calendar {
    /// Reads a calendar file; `None` when it is not one this build can
    /// read. Events it cannot read (an unknown kind, a bad date) are left
    /// out; texts are cut to a sane length.
    pub fn parse(text: &str) -> Option<Calendar> {
        let file: CalendarFile = serde_json::from_str(text).ok()?;
        let dated = file.updated.len() == 10 && file.updated.bytes().enumerate().all(|(i, b)| if i == 4 || i == 7 { b == b'-' } else { b.is_ascii_digit() });
        if file.version != CALENDAR_VERSION || !dated {
            return None;
        }
        let mut events = Vec::new();
        for mut def in file.events.into_iter().take(MAX_EVENTS) {
            let id_ok = !def.id.is_empty() && def.id.len() <= 64 && def.id.bytes().all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-');
            let Some(at) = parse_utc(&def.at) else { continue };
            if !id_ok || !KINDS.contains(&def.kind.as_str()) || events.iter().any(|e: &Event| e.def.id == def.id) {
                continue;
            }
            let ends = def.ends.as_deref().and_then(parse_utc).filter(|e| *e > at);
            def.title = Text { it: clip(&def.title.it, 160), en: clip(&def.title.en, 160) };
            def.detail = Text { it: clip(&def.detail.it, 800), en: clip(&def.detail.en, 800) };
            def.source = clip(&def.source, 200);
            def.watch.truncate(MAX_WATCH);
            for w in &mut def.watch {
                w.name = clip(&w.name, 80);
                w.why = Text { it: clip(&w.why.it, 160), en: clip(&w.why.en, 160) };
            }
            events.push(Event { def, at, ends, from_game: false });
        }
        Some(Calendar { updated: file.updated, events })
    }

    /// The calendar this build ships with.
    pub fn built_in() -> &'static Calendar {
        static BUILT: std::sync::OnceLock<Calendar> = std::sync::OnceLock::new();
        BUILT.get_or_init(|| Calendar::parse(BUILT_IN).expect("the built-in calendar is valid"))
    }

    pub fn len(&self) -> usize {
        self.events.len()
    }

    /// An event's title in Italian and English.
    pub fn titles(&self, id: &str) -> Option<(String, String)> {
        self.events.iter().find(|e| e.def.id == id).map(|e| (e.def.title.it.clone(), e.def.title.en.clone()))
    }

    /// What ties an event to the other occurrences of the same one (a
    /// holiday's across the years); see `Event::series`.
    pub(crate) fn series(&self, id: &str) -> Option<String> {
        self.events.iter().find(|e| e.def.id == id).map(Event::series)
    }

    /// This calendar with what the game's own calendar listed in `region`
    /// merged in. An event of the game that is one of the file's (the same
    /// kind starting within three days, and the same game id when the file
    /// gives one) takes the game's dates in that region, with the game's
    /// title in the client's language and the file's other texts and items;
    /// the file's entry stays as it is for the other regions. One the file
    /// does not have is added with the game's title and description.
    pub(crate) fn with_game(&self, region: &str, read: &GameRead) -> Calendar {
        let region = region.to_ascii_lowercase();
        let mut out = self.clone();
        let mut taken = vec![false; out.events.len()];
        // File events of this region only, now the game's.
        let mut gone = vec![false; out.events.len()];
        let mut added: Vec<Event> = Vec::new();
        for g in &read.events {
            if !KINDS.contains(&g.kind.as_str()) || g.starts_at <= 0 {
                continue;
            }
            let ends = g.ends_at.filter(|e| *e > g.starts_at);
            let best = out
                .events
                .iter()
                .enumerate()
                .filter(|(i, f)| !taken[*i] && !f.from_game && f.def.kind == g.kind && f.in_region(&region))
                .filter(|(_, f)| f.def.game.map_or(true, |id| id == g.game_id) && (f.at - g.starts_at).abs() <= SAME_EVENT)
                .min_by_key(|(_, f)| (f.def.game != Some(g.game_id), (f.at - g.starts_at).abs()))
                .map(|(i, _)| i);
            let title = clip(&g.title, 160);
            if let Some(i) = best {
                taken[i] = true;
                let file = &mut out.events[i];
                let mut merged = file.clone();
                merged.at = g.starts_at;
                merged.ends = ends;
                merged.from_game = true;
                merged.def.game = Some(g.game_id);
                merged.def.regions = vec![region.clone()];
                merged.def.announced = true;
                merged.def.source = GAME_SOURCE.to_string();
                match read.language.as_str() {
                    "it" if !title.is_empty() => merged.def.title.it = title,
                    "en" if !title.is_empty() => merged.def.title.en = title,
                    _ => {}
                }
                // The file's entry, for the other regions.
                if file.def.regions.is_empty() {
                    file.def.regions = REGIONS.iter().filter(|r| **r != region).map(|r| r.to_string()).collect();
                } else {
                    file.def.regions.retain(|r| !r.eq_ignore_ascii_case(&region));
                    gone[i] = file.def.regions.is_empty();
                }
                added.push(merged);
                continue;
            }
            let id = format!("game-{}-{}", g.game_id, day_key(g.starts_at));
            if title.is_empty() || added.iter().any(|e| e.def.id == id) {
                continue;
            }
            // (Both words by `text`, so the catalogues hold them too.)
            let generic = |lang: &str| crate::i18n::text(lang, "Dal calendario del gioco, letto dall'addon.", "From the game's own calendar, read by the addon.");
            let (generic_it, generic_en) = (generic("it"), generic("en"));
            let said = clip(&g.detail, 800);
            let detail = match read.language.as_str() {
                "it" if !said.is_empty() => Text { it: said, en: generic_en },
                "en" if !said.is_empty() => Text { it: generic_it, en: said },
                _ => Text { it: generic_it, en: generic_en },
            };
            let def = EventDef {
                id,
                kind: g.kind.clone(),
                at: String::new(),
                ends: None,
                regions: vec![region.clone()],
                announced: true,
                source: GAME_SOURCE.to_string(),
                title: Text::both(&title),
                detail,
                watch: Vec::new(),
                game: Some(g.game_id),
            };
            added.push(Event { def, at: g.starts_at, ends, from_game: true });
        }
        let mut i = 0;
        out.events.retain(|_| {
            i += 1;
            !gone[i - 1]
        });
        out.events.extend(added);
        out.events.sort_by_key(|e| e.at);
        out
    }

    pub fn is_empty(&self) -> bool {
        self.events.is_empty()
    }

    /// The events of `region` (every kind), earliest first, as the stock
    /// for the reset and the "like last time" path read them.
    pub(crate) fn dated(&self, region: Region) -> Vec<DatedEvent> {
        let here = region.as_str();
        let mut out: Vec<DatedEvent> = self
            .events
            .iter()
            .filter(|e| e.in_region(here))
            .map(|e| DatedEvent {
                id: e.def.id.clone(),
                kind: e.def.kind.clone(),
                at: e.at,
                title: (e.def.title.it.clone(), e.def.title.en.clone()),
                watch: e.def.watch.iter().map(|w| (w.name.clone(), w.expect)).collect(),
            })
            .collect();
        out.sort_by_key(|e| e.at);
        out
    }
}

/// An event of the calendar with its date, titles and the items it watches
/// by name.
#[derive(Clone, Debug, PartialEq)]
pub(crate) struct DatedEvent {
    pub id: String,
    pub kind: String,
    pub at: Timestamp,
    /// Italian, English.
    pub title: (String, String),
    pub watch: Vec<(String, Expect)>,
}

impl DatedEvent {
    /// When its run-up began: the base its effect is measured from.
    pub fn run_up_from(&self) -> Timestamp {
        self.at - RUN_UP
    }

    /// What it is expected to do to an item, by name.
    pub fn expects(&self, name: &str) -> Option<Expect> {
        self.watch.iter().find(|(n, _)| n.eq_ignore_ascii_case(name)).map(|(_, e)| *e)
    }
}

/// The weekly reset after `now` in `region` (instances, raid lockouts):
/// NA Tuesday 15:00 UTC, EU Wednesday 04:00 UTC, KR and TW Wednesday 23:00 UTC
/// (Thursday morning locally).
pub fn next_reset(region: Region, now: Timestamp) -> Timestamp {
    // 1970-01-01 was a Thursday: day 0 of the week counted from Thursday.
    let (weekday_from_thursday, hour) = match region {
        Region::Us => (5, 15), // Tuesday
        Region::Eu => (6, 4),  // Wednesday
        Region::Kr | Region::Tw => (6, 23),
    };
    let offset = weekday_from_thursday * DAY + hour * 3_600;
    let week_start = now - (now % WEEK);
    let mut at = week_start + offset;
    while at <= now {
        at += WEEK;
    }
    at
}

/// When a region resets, in words: its day and hour where the player is.
fn reset_schedule(settings: &crate::Settings, clock: &crate::clock::LocalClock, region: Region, reset: Timestamp) -> String {
    let day = crate::reset_stock::weekday_name(crate::reset_stock::weekday(clock.local(reset)), &settings.language);
    let hour = clock.hour(reset);
    let values: [(&str, &dyn std::fmt::Display); 2] = [("day", &day), ("hour", &hour)];
    match region {
        Region::Us => trf(settings, "Nord America: ogni {day} alle {hour}", "North America: every {day} at {hour}", &values),
        Region::Eu => trf(settings, "Europa: ogni {day} alle {hour}", "Europe: every {day} at {hour}", &values),
        Region::Kr | Region::Tw => trf(settings, "Corea e Taiwan: ogni {day} alle {hour}", "Korea and Taiwan: every {day} at {hour}", &values),
    }
}

/// An item an event moves, with its price now.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct EventItem {
    pub item_id: Option<ItemId>,
    pub name: String,
    pub expect: Expect,
    pub why: String,
    /// Whether it can be told as advice: the calendar lists it, or two
    /// earlier events moved it the same way. Seen once, it is shown with
    /// the event as what happened last time, and no more.
    #[serde(default = "yes")]
    pub sure: bool,
    pub market_value: Option<i64>,
    pub change_24h: Option<f64>,
    /// Percent change over the last 7 days of history (as `change_24h`),
    /// when there is enough of it.
    pub change_7d: Option<f64>,
    /// Percent change of the market value from the start of the run-up
    /// (two weeks before the event) to now: what the event did so far,
    /// measured on this market.
    #[serde(default)]
    pub change_run_up: Option<f64>,
    /// Percent change since the event started, once it has.
    #[serde(default)]
    pub change_since_start: Option<f64>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct GameEvent {
    pub id: String,
    /// `raid`, `holiday`, `faire`, `patch`, `other` (from the game's
    /// calendar) or `reset`.
    pub kind: String,
    pub starts_at: Timestamp,
    /// When it ends, for events that last (a holiday, a faire).
    #[serde(default)]
    pub ends_at: Option<Timestamp>,
    /// Whether Blizzard announced it. When not, `source` says where the
    /// date comes from, and the app says so.
    #[serde(default = "yes")]
    pub announced: bool,
    #[serde(default)]
    pub source: String,
    pub title: String,
    pub detail: String,
    pub items: Vec<EventItem>,
    /// When the run-up began (the base of `change_run_up`).
    #[serde(default)]
    pub run_up_from: Timestamp,
    /// Median `change_run_up` of the items expected to rise, and of those
    /// expected to fall: whether the market did what was expected.
    #[serde(default)]
    pub measured_up: Option<f64>,
    #[serde(default)]
    pub measured_down: Option<f64>,
    /// The whole market over the same days (turnover-weighted median change
    /// of its most traded items): an item is moved by the event only as far
    /// as it moved apart from this.
    #[serde(default)]
    pub market_change: Option<f64>,
    /// What was measured day by day around it, in sentences: each kind of
    /// item next to the whole market, and what the last event of the same
    /// kind did (see `event_study`).
    #[serde(default)]
    pub study: Vec<String>,
}

/// Items the market index is made of: the most traded ones.
const INDEX_ITEMS: u32 = 300;

/// The market value at `at`: the last point at or before it, if no older
/// than `tolerance`.
pub(crate) fn value_at(history: &[capital_store::HistoryRow], at: Timestamp, tolerance: Timestamp) -> Option<i64> {
    history.iter().rev().find(|h| h.at <= at).filter(|h| at - h.at <= tolerance && h.market_value > 0).map(|h| h.market_value)
}

/// Percent change from `from` to `to`.
fn change(from: Option<i64>, to: Option<i64>) -> Option<f64> {
    let (from, to) = (from.filter(|v| *v > 0)?, to?);
    Some((to - from) as f64 / from as f64 * 100.0)
}

fn median(mut values: Vec<f64>) -> Option<f64> {
    if values.is_empty() {
        return None;
    }
    values.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
    let n = values.len();
    Some(if n % 2 == 1 { values[n / 2] } else { (values[n / 2 - 1] + values[n / 2]) / 2.0 })
}

/// `2 d 11 h`, `5 h`, in the user's language.
fn duration(settings: &crate::Settings, seconds: Timestamp) -> String {
    let (d, h) = (seconds / DAY, (seconds % DAY) / 3_600);
    match (d, h) {
        (0, h) => trf(settings, "{h} h", "{h} h", &[("h", &h)]),
        (d, 0) => trf(settings, "{d} g", "{d} d", &[("d", &d)]),
        (d, h) => trf(settings, "{d} g {h} h", "{d} d {h} h", &[("d", &d), ("h", &h)]),
    }
}

impl Engine {
    /// The calendar in use: the downloaded one when it is newer than the
    /// one this build ships with, with what the game's own calendar listed
    /// (read in game by the addon) merged in.
    pub fn calendar(&self) -> Calendar {
        let built_in = Calendar::built_in();
        let (stored, game) = {
            let db = self.db();
            (db.setting(CALENDAR_KEY).ok().flatten(), db.setting(GAME_KEY).ok().flatten())
        };
        let file = match stored.and_then(|t| Calendar::parse(&t)) {
            Some(c) if c.updated.as_str() > built_in.updated.as_str() => c,
            _ => built_in.clone(),
        };
        let reads: GameReads = game.and_then(|t| serde_json::from_str(&t).ok()).unwrap_or_default();
        reads.iter().fold(file, |c, (region, read)| c.with_game(region, read))
    }

    /// Keeps what the game's calendar listed, as the addon read it in game
    /// (`region`: the save's when the reading names none). A newer reading
    /// replaces what an older one said about its span; the events before it
    /// stay a while, for the studies of the next ones. An older reading
    /// than the one kept changes nothing. Returns the events it brought.
    pub(crate) fn keep_game_calendar(&self, read: &capital_savedvars::export::GameCalendar, region: Option<&str>, now: Timestamp) -> Result<u32> {
        let Some(region) = read.region.as_deref().or(region).map(str::to_ascii_lowercase).filter(|r| REGIONS.contains(&r.as_str())) else { return Ok(0) };
        let db = self.db();
        let mut reads: GameReads = db.setting(GAME_KEY)?.and_then(|t| serde_json::from_str(&t).ok()).unwrap_or_default();
        let old = reads.remove(&region).unwrap_or_default();
        if old.read_at > read.read_at {
            reads.insert(region, old);
            return Ok(0);
        }
        let from = if read.to > read.from && read.from > 0 { read.from } else { read.read_at };
        let fresh: Vec<_> = read
            .events
            .iter()
            .filter(|e| KINDS.contains(&e.kind.as_str()) && e.starts_at <= read.read_at + 200 * DAY && e.ends_at.unwrap_or(e.starts_at) >= now - GAME_KEPT)
            .cloned()
            .collect();
        let brought = fresh.len() as u32;
        let mut events: Vec<_> = old
            .events
            .into_iter()
            .filter(|e| e.starts_at < from && e.ends_at.unwrap_or(e.starts_at) >= now - GAME_KEPT && !fresh.iter().any(|f| f.game_id == e.game_id && f.starts_at == e.starts_at))
            .collect();
        events.extend(fresh);
        events.sort_by_key(|e| (e.starts_at, e.game_id));
        let excess = events.len().saturating_sub(MAX_GAME_EVENTS);
        events.drain(..excess);
        let language = match read.locale.as_deref().map(|l| l.get(..2).unwrap_or("").to_ascii_lowercase()) {
            Some(l) if l == "it" || l == "en" => l,
            _ => String::new(),
        };
        reads.insert(region, GameRead { read_at: read.read_at, language, from, to: read.to.max(from), events });
        db.set_setting(GAME_KEY, &serde_json::to_string(&reads).unwrap_or_default())?;
        Ok(brought)
    }

    /// Downloads the current calendar (at most once a day) and keeps it
    /// when it is one this build can read. Returns the events it holds.
    pub fn refresh_calendar(&self, now: Timestamp, force: bool) -> Result<u32> {
        use capital_sources::http::HttpRequest;
        use capital_sources::SourceError;
        use capital_store::FetchLog;
        let log = self.db().fetch_log("calendar", "events")?;
        if !force && log.last_success.map(|t| now - t < DAY).unwrap_or(false) {
            return Ok(0);
        }
        let fetch = || -> std::result::Result<(String, Calendar), SourceError> {
            capital_sources::check_url(CALENDAR_URL)?;
            let resp = self.http.send(&HttpRequest::get(CALENDAR_URL).max_body(CALENDAR_MAX_BYTES).header("Accept-Encoding", "gzip"))?;
            if resp.status != 200 {
                return Err(SourceError::Status { service: "calendar", status: resp.status, what: "events.json".into() });
            }
            let text = String::from_utf8(resp.body).map_err(|_| SourceError::Schema { service: "calendar", detail: "not UTF-8".into() })?;
            let calendar = Calendar::parse(&text).ok_or_else(|| SourceError::Schema { service: "calendar", detail: "not a calendar this version can read".into() })?;
            Ok((text, calendar))
        };
        let result = fetch();
        let db = self.db();
        match result {
            Ok((text, calendar)) => {
                db.set_setting(CALENDAR_KEY, &text)?;
                db.put_fetch_log("calendar", "events", &FetchLog { last_attempt: Some(now), last_success: Some(now), ..Default::default() })?;
                Ok(calendar.len() as u32)
            }
            Err(e) => {
                db.put_fetch_log("calendar", "events", &FetchLog { last_attempt: Some(now), last_error: Some(e.to_string()), ..log })?;
                Err(e.into())
            }
        }
    }

    /// A short note for each item a coming event moves, for the planner's
    /// lines: "rising before: Raids open… (in 2 d 11 h)".
    pub fn event_notes(&self, market: &MarketKey, now: Timestamp) -> Result<std::collections::HashMap<ItemId, String>> {
        let settings = self.settings()?;
        let mut notes = std::collections::HashMap::new();
        for e in self.upcoming_events(market, now)?.into_iter().filter(|e| e.kind != "reset") {
            let when = if e.starts_at > now {
                trf(&settings, "tra {time}", "in {time}", &[("time", &duration(&settings, e.starts_at - now))])
            } else {
                tr(&settings, "in corso", "under way")
            };
            for i in e.items.into_iter().filter(|i| i.sure) {
                let Some(id) = i.item_id else { continue };
                let note = match i.expect {
                    Expect::Up => trf(&settings, "domanda in salita: {title} ({when})", "demand rising: {title} ({when})", &[("title", &e.title), ("when", &when)]),
                    Expect::Down => trf(&settings, "prezzo in calo intorno a: {title} ({when})", "price falling around: {title} ({when})", &[("title", &e.title), ("when", &when)]),
                };
                notes.entry(id).or_insert(note);
            }
        }
        Ok(notes)
    }

    /// How the whole market moved from `since` to now: the turnover-weighted
    /// median change of its most traded items' market values.
    fn market_change_since(&self, market: &MarketKey, since: Timestamp, now: Timestamp) -> Result<Option<f64>> {
        let table = self.market_table_filtered(market, "", &MarketFilter::default(), MarketSort::Turnover, INDEX_ITEMS, now)?;
        let mut changes = Vec::new();
        for r in table.rows.iter().filter(|r| r.market_value > 0) {
            let history = self.db().history(market, r.item_id, since - 2 * DAY)?;
            if let Some(c) = change(value_at(&history, since, 2 * DAY), Some(r.market_value)) {
                changes.push((c, r.market_value as f64 * r.sold_per_day.unwrap_or(0.0)));
            }
        }
        Ok(crate::terminal::weighted_median(changes))
    }

    /// Events from two weeks ago to three weeks ahead, soonest first, with
    /// the prices now of the items they move on `market`.
    pub fn upcoming_events(&self, market: &MarketKey, now: Timestamp) -> Result<Vec<GameEvent>> {
        let settings = self.settings()?;
        Ok((*self.shared(&format!("events:{}:{}", market.id(), settings.language), now, || self.events_ahead(&settings, market, now))?).clone())
    }

    fn events_ahead(&self, settings: &crate::Settings, market: &MarketKey, now: Timestamp) -> Result<Vec<GameEvent>> {
        let mut out = Vec::new();
        let calendar = self.calendar();
        let here = market.region.as_str();
        let listed = |e: &&Event| e.ends.unwrap_or(e.at) >= now - SINCE && e.at <= now + AHEAD && e.in_region(here);
        let mut watched = 0usize;
        for event in calendar.events.iter().filter(listed).take(MAX_LISTED) {
            let e = &event.def;
            let run_up_from = event.at - RUN_UP;
            let market_change = if now > run_up_from { self.market_change_since(market, run_up_from, now)? } else { None };
            // The items it watches: the file's, or, when it lists none, what
            // the last event of its kind measurably moved on this house.
            let learned = if e.watch.is_empty() { self.learned_watch(market, &e.kind, &event.series(), event.at)? } else { None };
            let watch: Vec<(String, Expect, String, bool)> = match &learned {
                Some(l) => l.movers.items.iter().map(|m| (m.name.clone(), m.expect, crate::event_study::learned_why(settings, m), l.again.contains(&m.item_id))).collect(),
                None => e.watch.iter().map(|w| (w.name.clone(), w.expect, tr(settings, &w.why.it, &w.why.en), true)).collect(),
            };
            let mut items = Vec::new();
            for (name, expect, why, sure) in watch {
                if watched >= MAX_WATCHED {
                    break;
                }
                watched += 1;
                let table = self.market_table_filtered(market, &name, &MarketFilter::default(), MarketSort::Turnover, 20, now)?;
                let row = table.rows.into_iter().find(|r| r.name.eq_ignore_ascii_case(&name));
                let change_7d = row.as_ref().and_then(|r| {
                    let (first, last) = (*r.sparkline.first()?, *r.sparkline.last()?);
                    (r.sparkline.len() >= 4 && first > 0).then(|| (last - first) as f64 / first as f64 * 100.0)
                });
                // What it did, from this market's own history: the price at
                // the start of the run-up (within two days) and at the start.
                let (mut change_run_up, mut change_since_start) = (None, None);
                if let Some(r) = &row {
                    let history = self.db().history(market, r.item_id, run_up_from - 2 * DAY)?;
                    let now_value = Some(r.market_value);
                    if now > run_up_from {
                        change_run_up = change(value_at(&history, run_up_from, 2 * DAY), now_value);
                    }
                    if now > event.at {
                        change_since_start = change(value_at(&history, event.at, DAY), now_value);
                    }
                }
                items.push(EventItem {
                    item_id: row.as_ref().map(|r| r.item_id),
                    name,
                    expect,
                    why,
                    sure,
                    market_value: row.as_ref().map(|r| r.market_value),
                    change_24h: row.as_ref().and_then(|r| r.change_24h),
                    change_7d,
                    change_run_up,
                    change_since_start,
                });
            }
            let measured = |expect: Expect| median(items.iter().filter(|i| i.expect == expect).filter_map(|i| i.change_run_up).collect());
            let mut detail = tr(settings, &e.detail.it, &e.detail.en);
            if let Some(l) = &learned {
                detail = format!("{detail} {}", crate::event_study::learned_note(settings, &e.kind, &l.movers)).trim().to_string();
            }
            out.push(GameEvent {
                id: e.id.clone(),
                kind: e.kind.clone(),
                starts_at: event.at,
                ends_at: event.ends,
                announced: e.announced,
                source: e.source.clone(),
                title: tr(settings, &e.title.it, &e.title.en),
                detail,
                measured_up: measured(Expect::Up),
                measured_down: measured(Expect::Down),
                market_change,
                run_up_from,
                items,
                study: Vec::new(),
            });
        }
        for e in &mut out {
            e.study = self.study_lines(market, e, now).unwrap_or_default();
        }
        // The weekly reset is each region's own: the first one after a raid
        // tier opens is when its second week of demand starts.
        let reset = next_reset(market.region, now);
        let when = reset_schedule(settings, &crate::clock::clock(), market.region, reset);
        let first_after_raid = calendar.events.iter().any(|e| e.def.kind == "raid" && e.in_region(here) && e.at < reset && e.at > reset - WEEK);
        out.push(GameEvent {
            id: format!("reset-{reset}"),
            kind: "reset".into(),
            starts_at: reset,
            ends_at: None,
            announced: true,
            source: String::new(),
            title: tr(settings, "Reset settimanale", "Weekly reset"),
            detail: if first_after_raid {
                trf(
                    settings,
                    "Il primo dopo l'apertura dei raid. Si azzerano i lock dei raid ({when}): dopo il reset tornano le richieste di consumabili per la settimana.",
                    "The first since the raids opened. Raid lockouts reset ({when}): consumable demand for the week comes back after it.",
                    &[("when", &when)],
                )
            } else {
                trf(
                    settings,
                    "Si azzerano i lock dei raid ({when}): dopo il reset tornano le richieste di consumabili per la settimana.",
                    "Raid lockouts reset ({when}): consumable demand for the week comes back after it.",
                    &[("when", &when)],
                )
            },
            items: Vec::new(),
            run_up_from: reset,
            measured_up: None,
            measured_down: None,
            market_change: None,
            study: Vec::new(),
        });
        out.sort_by_key(|e| e.starts_at);
        Ok(out)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn weekly_resets() {
        // 2026-12-07 12:00 UTC is a Monday.
        let monday = 1_796_644_800;
        assert_eq!(next_reset(Region::Us, monday), monday + DAY + 3 * 3_600, "Tuesday 15:00 UTC");
        assert_eq!(next_reset(Region::Eu, monday), monday + 2 * DAY - 8 * 3_600, "Wednesday 04:00 UTC");
        // Right after a reset, the next one is a week later.
        let eu = next_reset(Region::Eu, monday);
        assert_eq!(next_reset(Region::Eu, eu), eu + WEEK);
    }

    #[test]
    fn durations_in_both_languages() {
        let it = crate::Settings { language: "it".into(), ..Default::default() };
        let en = crate::Settings::default();
        assert_eq!(duration(&it, 2 * DAY + 11 * 3_600), "2 g 11 h");
        assert_eq!(duration(&en, 2 * DAY + 11 * 3_600), "2 d 11 h");
        assert_eq!(duration(&en, 5 * 3_600 + 59), "5 h");
        assert_eq!(duration(&en, 3 * DAY), "3 d");
    }

    #[test]
    fn effects_are_measured_from_history() {
        let row = |at, market_value| capital_store::HistoryRow { at, min_buyout: market_value, market_value, quantity: 10 };
        let start = 1_000 * DAY;
        let history = vec![row(start - 15 * DAY, 90), row(start - 14 * DAY - 3_600, 100), row(start - 3_600, 150), row(start + DAY, 140)];
        let base = value_at(&history, start - RUN_UP, 2 * DAY);
        assert_eq!(base, Some(100), "the last point before the run-up starts");
        assert_eq!(change(base, Some(130)), Some(30.0));
        assert_eq!(value_at(&history, start, DAY), Some(150));
        // History that starts after the run-up began measures nothing.
        assert_eq!(value_at(&history[2..], start - RUN_UP, 2 * DAY), None);
        assert_eq!(change(None, Some(1)), None);
        assert_eq!(median(vec![30.0, -10.0, 50.0]), Some(30.0));
        assert_eq!(median(vec![10.0, 20.0]), Some(15.0));
        assert_eq!(median(vec![]), None);
    }

    #[test]
    fn the_raid_unlock_is_one_moment() {
        // 2026-12-09 23:00 UTC.
        let raid = Calendar::built_in().events.iter().find(|e| e.def.kind == "raid").expect("the raid opening");
        assert_eq!(raid.at, 1_796_857_200);
        assert_eq!(raid.at % DAY, 23 * 3_600);
        assert_eq!((raid.at - 1_796_644_800) / 3_600, 59, "59 hours after Monday noon");
        assert!(raid.def.announced && raid.def.regions.is_empty(), "announced, the same moment everywhere");
    }

    #[test]
    fn dates_are_read_as_utc() {
        assert_eq!(parse_utc("1970-01-01T00:00:00Z"), Some(0));
        assert_eq!(parse_utc("2026-12-09T23:00:00Z"), Some(1_796_857_200));
        assert_eq!(parse_utc("2024-02-29T12:00:00Z"), Some(1_709_208_000), "leap day");
        assert_eq!(parse_utc("2027-01-02T06:00:00Z"), Some(1_798_869_600));
        for bad in ["2026-12-09", "2026-12-09T23:00:00", "2026-13-01T00:00:00Z", "2026-12-09 23:00:00Z", "2026-12-09T24:00:00Z", "2026-12-09T23:00:00+01"] {
            assert_eq!(parse_utc(bad), None, "{bad}");
        }
    }

    #[test]
    fn the_built_in_calendar_is_sound() {
        let c = Calendar::built_in();
        assert!(c.len() >= 3 && !c.is_empty());
        assert!(c.events.iter().all(|e| !e.def.title.it.is_empty() && !e.def.title.en.is_empty() && !e.def.detail.en.is_empty()));
        // What Blizzard did not announce says where its date comes from.
        assert!(c.events.iter().filter(|e| !e.def.announced).all(|e| !e.def.source.is_empty()));
        let veil = c.events.iter().find(|e| e.def.id == "winter-veil-2026").unwrap();
        assert!(!veil.def.announced && veil.ends.is_some_and(|e| e > veil.at));
    }

    #[test]
    fn a_calendar_file_is_read_defensively() {
        let event = |id: &str, kind: &str, at: &str| format!(r#"{{"id":"{id}","kind":"{kind}","at":"{at}","title":{{"it":"T","en":"T"}},"detail":{{"it":"D","en":"D"}}}}"#);
        let file = |version: u32, updated: &str, events: &[String]| format!(r#"{{"version":{version},"updated":"{updated}","events":[{}]}}"#, events.join(","));
        let good = file(1, "2027-01-05", &[event("a", "raid", "2027-01-10T00:00:00Z"), event("b", "holiday", "2027-02-01T00:00:00Z")]);
        let c = Calendar::parse(&good).unwrap();
        assert_eq!((c.len(), c.updated.as_str()), (2, "2027-01-05"));
        assert!(c.events[0].def.announced, "announced unless said otherwise");
        // A newer format, a file that is no calendar, a bad date of the file.
        assert!(Calendar::parse(&file(2, "2027-01-05", &[])).is_none());
        assert!(Calendar::parse("<html>not found</html>").is_none());
        assert!(Calendar::parse(&file(1, "January", &[])).is_none());
        // Events this build cannot read are left out, the rest kept.
        let mixed = file(1, "2027-01-05", &[event("a", "raid", "soon"), event("B!", "raid", "2027-01-10T00:00:00Z"), event("c", "tournament", "2027-01-10T00:00:00Z"), event("d", "patch", "2027-01-10T00:00:00Z"), event("d", "patch", "2027-01-11T00:00:00Z")]);
        let c = Calendar::parse(&mixed).unwrap();
        assert_eq!(c.len(), 1, "bad date, bad id, unknown kind and a repeated id are dropped");
        assert_eq!(c.events[0].def.id, "d");
        // Texts are cut and control characters removed.
        let long = file(1, "2027-01-05", &[format!(r#"{{"id":"x","kind":"raid","at":"2027-01-10T00:00:00Z","title":{{"it":"{0}","en":"a\nb"}},"detail":{{"it":"D","en":"D"}}}}"#, "t".repeat(500))]);
        let c = Calendar::parse(&long).unwrap();
        assert_eq!(c.events[0].def.title.it.chars().count(), 160);
        assert_eq!(c.events[0].def.title.en, "ab");
    }

    fn game_event(game_id: u32, kind: &str, title: &str, starts_at: Timestamp, ends_at: Option<Timestamp>) -> capital_savedvars::export::GameCalendarEvent {
        capital_savedvars::export::GameCalendarEvent { game_id, kind: kind.into(), title: title.into(), detail: String::new(), starts_at, ends_at }
    }

    /// What an Italian client listed for December 2026 to February 2027.
    fn italian_read() -> GameRead {
        let at = |s: &str| parse_utc(s).unwrap();
        let mut veil = game_event(141, "holiday", "Festa del Velo d'Inverno", at("2026-12-15T05:00:00Z"), Some(at("2027-01-02T05:00:00Z")));
        veil.detail = "Grande Padre Inverno porta doni.".into();
        let mut onyxia = game_event(9001, "raid", "Apertura dell'incursione: Tana di Onyxia", at("2027-01-13T22:00:00Z"), None);
        onyxia.detail = "Si apre l'incursione.".into();
        GameRead {
            read_at: at("2026-12-05T10:00:00Z"),
            language: "it".into(),
            from: at("2026-11-30T23:00:00Z"),
            to: at("2027-02-28T23:00:00Z"),
            events: vec![
                game_event(374, "faire", "Fiera di Lunacupa", at("2026-12-06T23:01:00Z"), Some(at("2026-12-13T22:59:00Z"))),
                veil,
                onyxia,
                game_event(9002, "other", "Chiamata alle armi: Forra dei Cantaguerra", at("2027-01-15T23:00:00Z"), Some(at("2027-01-20T05:00:00Z"))),
                game_event(9003, "tournament", "Something new", at("2027-01-20T00:00:00Z"), None),
            ],
        }
    }

    #[test]
    fn the_game_calendar_wins_on_its_dates_and_the_file_keeps_its_text() {
        let file = Calendar::built_in();
        let merged = file.with_game("eu", &italian_read());
        let find = |region: Region, id: &str| merged.dated(region).into_iter().find(|e| e.id == id);
        let event = |region: &str, id: &str| merged.events.iter().find(|e| e.def.id == id && e.in_region(region)).unwrap().clone();
        // The faire: the game's dates in Europe, the file's elsewhere.
        let faire = event("eu", "darkmoon-2026-12");
        assert_eq!((faire.at, faire.ends), (parse_utc("2026-12-06T23:01:00Z").unwrap(), parse_utc("2026-12-13T22:59:00Z")));
        assert_eq!(faire.def.title.it, "Fiera di Lunacupa", "the game's title in the client's language");
        assert_eq!(faire.def.title.en, "Darkmoon Faire in Mulgore", "the file's in the other");
        assert!(faire.def.detail.en.starts_with("One week."), "the file's detail");
        assert!(faire.def.announced && faire.def.source == GAME_SOURCE && faire.def.game == Some(374), "a date of the game's is Blizzard's own");
        assert_eq!(find(Region::Eu, "darkmoon-2026-12").unwrap().watch, vec![("Ace of Elementals".to_string(), Expect::Up)], "the file's items");
        let us = event("us", "darkmoon-2026-12");
        assert_eq!(us.at, parse_utc("2026-12-07T00:00:00Z").unwrap(), "another region keeps the file's date");
        assert!(!us.def.announced && us.def.title.it == "Fiera di Lunacupa a Mulgore");
        assert_eq!(merged.dated(Region::Eu).iter().filter(|e| e.id == "darkmoon-2026-12").count(), 1, "one entry a region");
        // Winter Veil: the game's an hour earlier, matched a day apart.
        let veil = event("eu", "winter-veil-2026");
        assert_eq!((veil.at, veil.ends), (parse_utc("2026-12-15T05:00:00Z").unwrap(), parse_utc("2027-01-02T05:00:00Z")));
        assert_eq!(veil.series(), "game-141", "next year's is the same holiday");
        assert_eq!(event("kr", "winter-veil-2026").series(), "winter-veil");
        // The raid opening the file does not have, and the call to arms.
        let onyxia = event("eu", "game-9001-20270113");
        assert_eq!((onyxia.def.kind.as_str(), onyxia.at, onyxia.ends), ("raid", parse_utc("2027-01-13T22:00:00Z").unwrap(), None));
        assert_eq!((onyxia.def.title.it.as_str(), onyxia.def.title.en.as_str()), ("Apertura dell'incursione: Tana di Onyxia", "Apertura dell'incursione: Tana di Onyxia"));
        assert_eq!(onyxia.def.detail.it, "Si apre l'incursione.");
        assert_eq!(onyxia.def.detail.en, "From the game's own calendar, read by the addon.");
        assert!(onyxia.def.watch.is_empty() && onyxia.def.regions == vec!["eu".to_string()]);
        assert!(find(Region::Us, "game-9001-20270113").is_none(), "only where it was read");
        assert_eq!(event("eu", "game-9002-20270115").def.kind, "other");
        assert!(merged.events.iter().all(|e| e.def.kind != "tournament"), "a kind this build does not know is left out");
        // The file's raid opening, not listed by the game, stays as it was.
        assert_eq!(find(Region::Eu, "raids-2026-12").unwrap().at, 1_796_857_200);
        assert!(merged.events.windows(2).all(|w| w[0].at <= w[1].at), "soonest first");
        // An English client: the game's title goes in the English slot.
        let mut english = italian_read();
        english.language = "en".into();
        english.events[0].title = "Darkmoon Faire".into();
        let faire = file.with_game("eu", &english).events.into_iter().find(|e| e.def.id == "darkmoon-2026-12" && e.from_game).unwrap();
        assert_eq!((faire.def.title.it.as_str(), faire.def.title.en.as_str()), ("Fiera di Lunacupa a Mulgore", "Darkmoon Faire"));
        // Too far from the file's date: another event.
        let mut late = italian_read();
        late.events.truncate(1);
        late.events[0].starts_at += 5 * DAY;
        late.events[0].ends_at = None;
        let merged = file.with_game("eu", &late);
        assert_eq!(merged.dated(Region::Eu).iter().filter(|e| e.kind == "faire").count(), 2, "the file's and the game's, apart");
    }

    #[test]
    fn a_game_id_in_the_file_matches_only_that_event() {
        let text = r#"{"version":1,"updated":"2027-01-01","events":[
            {"id":"veil-2026","kind":"holiday","at":"2026-12-15T06:00:00Z","game":141,"title":{"it":"Velo","en":"Veil"},"detail":{"it":"D","en":"D"}},
            {"id":"other-holiday-2026","kind":"holiday","at":"2026-12-15T06:00:00Z","regions":["eu"],"title":{"it":"Altra","en":"Other"},"detail":{"it":"D","en":"D"}}]}"#;
        let file = Calendar::parse(text).unwrap();
        let mut read = italian_read();
        read.events.retain(|e| e.game_id == 141);
        let merged = file.with_game("eu", &read);
        let eu: Vec<DatedEvent> = merged.dated(Region::Eu);
        assert_eq!(eu.iter().find(|e| e.id == "veil-2026").unwrap().at, parse_utc("2026-12-15T05:00:00Z").unwrap(), "by its game id, though another starts as close");
        assert_eq!(eu.iter().find(|e| e.id == "other-holiday-2026").unwrap().at, parse_utc("2026-12-15T06:00:00Z").unwrap());
        assert_eq!(merged.series("veil-2026").as_deref(), Some("game-141"));
        assert_eq!(merged.series("other-holiday-2026").as_deref(), Some("other-holiday"));
        // A region-only file event the game matched is gone from the others.
        let only_eu = Calendar::parse(r#"{"version":1,"updated":"2027-01-01","events":[{"id":"eu-faire","kind":"faire","at":"2026-12-07T00:00:00Z","regions":["eu"],"title":{"it":"F","en":"F"},"detail":{"it":"D","en":"D"}}]}"#).unwrap();
        let mut read = italian_read();
        read.events.truncate(1);
        let merged = only_eu.with_game("eu", &read);
        assert_eq!(merged.events.len(), 1);
        assert!(merged.events[0].from_game);
    }

    mod with_engine {
        use super::super::*;
        use crate::event_study::{EventMovers, EventStudy, Mover};
        use std::sync::Arc;

        /// Monday 2026-12-07 12:00 UTC.
        const MONDAY: Timestamp = 1_796_644_800;

        fn engine(file: Option<String>) -> (Engine, MarketKey) {
            let mock = Arc::new(capital_sources::http::MockClient::new());
            if let Some(f) = file {
                mock.route(CALENDAR_URL, 200, f);
            }
            let e = Engine::in_memory(mock).unwrap();
            e.seed_demo(MONDAY).unwrap();
            let market = e.active_market().unwrap();
            assert_eq!(market.region, Region::Eu);
            (e, market)
        }

        /// A save whose calendar was read at `at` for the span `from`–`to`.
        fn save(at: Timestamp, from: Timestamp, to: Timestamp, events: &str) -> String {
            format!("AzerothCapitalDB = {{ schema = 2, client = {{ region = \"eu\", locale = \"itIT\" }}, characters = {{}}, calendar = {{ at = {at}, locale = \"itIT\", tz = 3600, from = {from}, to = {to}, ev = {{ {events} }} }} }}")
        }

        #[test]
        fn the_addons_reading_of_the_game_calendar_reaches_the_app() {
            let (e, market) = engine(None);
            let at = |s: &str| parse_utc(s).unwrap();
            let faire = format!("{{ id = 374, k = \"faire\", t = \"Fiera di Lunacupa\", s = {}, e = {} }}", at("2026-12-06T23:01:00Z"), at("2026-12-13T22:59:00Z"));
            let raid = format!("{{ id = 9001, k = \"raid\", t = \"Apertura dell'incursione: Tana di Onyxia\", s = {} }}", at("2026-12-20T22:00:00Z"));
            let autumn = format!("{{ id = 500, k = \"holiday\", t = \"Fine dell'autunno\", s = {}, e = {} }}", at("2026-11-10T05:00:00Z"), at("2026-11-20T05:00:00Z"));
            // Read on 25 November for November to January.
            let first = save(at("2026-11-25T10:00:00Z"), at("2026-10-31T23:00:00Z"), at("2027-01-31T23:00:00Z"), &format!("{autumn}, {faire}, {raid}"));
            let report = e.import_saved_variables(&first, MONDAY).unwrap();
            assert_eq!(report.calendar_events, 3);
            let events = e.upcoming_events(&market, MONDAY).unwrap();
            let f = events.iter().find(|x| x.id == "darkmoon-2026-12").unwrap();
            assert_eq!((f.starts_at, f.ends_at), (at("2026-12-06T23:01:00Z"), Some(at("2026-12-13T22:59:00Z"))), "the game's dates");
            assert_eq!(f.title, "Darkmoon Faire in Mulgore", "the file's English title (the game's was Italian)");
            assert!(f.announced, "a date of the game's own calendar is Blizzard's");
            assert_eq!(f.items.len(), 1, "the file's items");
            let r = events.iter().find(|x| x.id == "game-9001-20261220").expect("the raid opening only the game listed");
            assert_eq!((r.kind.as_str(), r.title.as_str(), r.starts_at), ("raid", "Apertura dell'incursione: Tana di Onyxia", at("2026-12-20T22:00:00Z")));
            assert_eq!(r.detail, "From the game's own calendar, read by the addon.");
            // The rest of the app reads the same calendar.
            assert!(e.calendar().dated(Region::Eu).iter().any(|x| x.id == "game-9001-20261220"));
            assert!(e.calendar().dated(Region::Us).iter().all(|x| !x.id.starts_with("game-")), "only in the region it was read");

            // An older save (another account's) changes nothing.
            let older = save(at("2026-11-20T10:00:00Z"), at("2026-10-31T23:00:00Z"), at("2027-01-31T23:00:00Z"), &faire);
            assert_eq!(e.import_saved_variables(&older, MONDAY).unwrap().calendar_events, 0);
            assert!(e.calendar().dated(Region::Eu).iter().any(|x| x.id == "game-9001-20261220"));
            // A newer one replaces what the older said of its span (the
            // raid opening is no longer listed); what began before stays.
            let newer = save(at("2026-12-05T10:00:00Z"), at("2026-11-30T23:00:00Z"), at("2027-02-28T23:00:00Z"), &faire);
            assert_eq!(e.import_saved_variables(&newer, MONDAY).unwrap().calendar_events, 1);
            let eu = e.calendar().dated(Region::Eu);
            assert!(eu.iter().all(|x| x.id != "game-9001-20261220"), "gone from the game's calendar, gone from the app's");
            assert!(eu.iter().any(|x| x.id == "game-500-20261110"), "the holiday before the span read stays, for the studies");
            assert_eq!(eu.iter().filter(|x| x.kind == "faire").count(), 1);
            // A reading dated in the future is not taken.
            let future = save(MONDAY + 2 * DAY, at("2026-11-30T23:00:00Z"), at("2027-02-28T23:00:00Z"), &raid);
            assert_eq!(e.import_saved_variables(&future, MONDAY).unwrap().calendar_events, 0);
            assert!(e.calendar().dated(Region::Eu).iter().all(|x| x.id != "game-9001-20261220"));
        }

        #[test]
        fn a_study_keeps_what_moved_item_by_item_for_the_next_one() {
            // NOW is 2026-12-04 16:00 UTC; the demo's prices run up to it.
            const NOW: Timestamp = 1_796_400_000;
            let file = r#"{"version":1,"updated":"2030-01-01","events":[
                {"id":"demo-raid","kind":"raid","at":"2026-12-02T16:00:00Z","title":{"it":"Raid demo","en":"Demo raid"},"detail":{"it":"D","en":"D"},
                 "watch":[{"name":"Ember Essence (demo)","expect":"up","why":{"it":"p","en":"p"}}]},
                {"id":"demo-raid-2","kind":"raid","at":"2026-12-20T16:00:00Z","title":{"it":"Raid demo 2","en":"Demo raid 2"},"detail":{"it":"D","en":"D"}}]}"#;
            let mock = Arc::new(capital_sources::http::MockClient::new());
            mock.route(CALENDAR_URL, 200, file);
            let e = Engine::in_memory(mock).unwrap();
            e.seed_demo(NOW).unwrap();
            let market = e.active_market().unwrap();
            e.refresh_calendar(NOW, true).unwrap();
            assert_eq!(e.update_event_studies(&market, NOW).unwrap(), 1);
            let kept = e.event_movers(&market, "demo-raid").unwrap().expect("kept beside the study");
            assert_eq!((kept.kind.as_str(), kept.series.as_str(), kept.last_day, kept.title_en.as_str()), ("raid", "demo-raid", 0, "Demo raid"));
            assert!(!kept.items.is_empty(), "the demo has an item that moved apart");
            assert!(kept.items.iter().all(|m| (m.expect == Expect::Up) == (m.change > 0.0) && m.change.abs() >= 10.0 && !m.name.is_empty()), "{:?}", kept.items);
            // The next raid, which lists nothing, watches exactly these.
            let next = e.upcoming_events(&market, NOW).unwrap().into_iter().find(|x| x.id == "demo-raid-2").unwrap();
            assert_eq!(next.items.iter().map(|i| (i.name.clone(), i.expect)).collect::<Vec<_>>(), kept.items.iter().map(|m| (m.name.clone(), m.expect)).collect::<Vec<_>>());
            assert!(next.detail.ends_with("Items to watch: what the last raid opening moved (Demo raid), measured on this auction house."), "{}", next.detail);
        }

        fn study(id: &str, kind: &str, at: Timestamp) -> EventStudy {
            EventStudy {
                event_id: id.into(),
                kind: kind.into(),
                title_it: format!("{id} (it)"),
                title_en: format!("{id} (en)"),
                market: String::new(),
                event_at: at,
                computed_at: at + 15 * DAY,
                from_day: -14,
                last_day: 14,
                index: Vec::new(),
                groups: Vec::new(),
            }
        }

        fn movers(id: &str, kind: &str, series: &str, at: Timestamp, last_day: i64, items: &[(&str, Expect, f64)]) -> EventMovers {
            EventMovers {
                event_id: id.into(),
                kind: kind.into(),
                series: series.into(),
                title_it: format!("{id} (it)"),
                title_en: format!("{id} (en)"),
                event_at: at,
                computed_at: at,
                last_day,
                items: items.iter().enumerate().map(|(i, (name, expect, change))| Mover { item_id: 900 + i as u32, name: name.to_string(), expect: *expect, change: *change, market: Some(2.0) }).collect(),
            }
        }

        /// The December fair ran while the first raids were about to open:
        /// what rose then rose for the raids, and is no reason to buy
        /// before the next fair.
        #[test]
        fn a_fair_beside_a_raid_opening_teaches_nothing_of_the_next_one() {
            let file = r#"{"version":1,"updated":"2030-01-01","events":[
                {"id":"raids","kind":"raid","at":"2026-11-10T23:00:00Z","title":{"it":"R","en":"R"},"detail":{"it":"D","en":"D"}},
                {"id":"fair-next","kind":"faire","at":"2026-12-20T00:00:00Z","title":{"it":"Fiera","en":"Fair"},"detail":{"it":"D","en":"D"}}]}"#;
            let (e, market) = engine(Some(file.to_string()));
            e.refresh_calendar(MONDAY, true).unwrap();
            let raids = parse_utc("2026-11-10T23:00:00Z").unwrap();
            let fair = |now| e.upcoming_events(&market, now).unwrap().into_iter().find(|x| x.id == "fair-next").unwrap();
            let keep = |id: &str, at: Timestamp, items: &[(&str, Expect, f64)]| {
                e.keep_study(&market, &study(id, "faire", at)).unwrap();
                e.keep_movers(&market, &movers(id, "faire", "faire", at, 14, items)).unwrap();
            };
            keep("fair-raids", raids - 3 * DAY, &[("Elixir of Shadow Power", Expect::Up, 60.0)]);
            assert!(e.previous_study(&market, "faire", MONDAY).unwrap().is_none());
            assert!(fair(MONDAY).items.is_empty(), "the raids' doing");
            // A fair of its own, seen once: shown as what happened, no advice.
            keep("fair-a", raids - 60 * DAY, &[("Ace of Elementals", Expect::Up, 40.0), ("Snowball", Expect::Up, 20.0), ("Pumpkin", Expect::Down, -20.0)]);
            let once = fair(MONDAY);
            assert_eq!((once.items.len(), once.items.iter().filter(|i| i.sure).count()), (3, 0));
            assert_eq!(e.previous_study(&market, "faire", MONDAY).unwrap().unwrap().event_id, "fair-a");
            // A second one: what it moved the same way is worth telling.
            keep("fair-b", raids - 90 * DAY, &[("Ace of Elementals", Expect::Up, 25.0), ("Snowball", Expect::Down, -20.0)]);
            let twice = fair(MONDAY);
            assert_eq!(twice.items.iter().filter(|i| i.sure).map(|i| i.name.as_str()).collect::<Vec<_>>(), vec!["Ace of Elementals"]);
        }

        #[test]
        fn an_event_without_items_watches_what_the_last_one_of_its_kind_moved() {
            let file = r#"{"version":1,"updated":"2030-01-01","events":[
                {"id":"tier-2","kind":"raid","at":"2026-12-20T23:00:00Z","title":{"it":"Secondo tier","en":"Second tier"},"detail":{"it":"Nuovi raid.","en":"New raids."}},
                {"id":"tier-2-listed","kind":"raid","at":"2026-12-21T23:00:00Z","title":{"it":"T","en":"T"},"detail":{"it":"D","en":"D"},
                 "watch":[{"name":"Black Lotus","expect":"up","why":{"it":"p","en":"flask reagent"}}]},
                {"id":"veil-2026","kind":"holiday","at":"2026-12-15T06:00:00Z","title":{"it":"Velo","en":"Veil"},"detail":{"it":"D","en":"D"}},
                {"id":"lunar-2027","kind":"holiday","at":"2026-12-16T06:00:00Z","title":{"it":"Luna","en":"Lunar"},"detail":{"it":"D","en":"D"}}]}"#;
            let (e, market) = engine(Some(file.to_string()));
            e.refresh_calendar(MONDAY, true).unwrap();
            let before = MONDAY - 60 * DAY;
            // The last raid opening, measured over its whole run-up; an older
            // one; a more recent one measured only in part.
            for (id, at, last_day, items) in [
                ("raid-a", before, 0, vec![("Major Mana Potion", Expect::Up, 34.0), ("Arcanite Bar", Expect::Down, -15.0)]),
                ("raid-old", before - 90 * DAY, 14, vec![("Mooncloth", Expect::Up, 20.0)]),
                ("raid-partial", before + 20 * DAY, -3, vec![("Rune Thread", Expect::Up, 12.0)]),
            ] {
                e.keep_study(&market, &study(id, "raid", at)).unwrap();
                e.keep_movers(&market, &movers(id, "raid", "raid", at, last_day, &items)).unwrap();
            }
            // Last year's Winter Veil, and another holiday.
            e.keep_study(&market, &study("veil-2025", "holiday", before - 300 * DAY)).unwrap();
            e.keep_movers(&market, &movers("veil-2025", "holiday", "veil", before - 300 * DAY, 14, &[("Snowball", Expect::Up, 50.0)])).unwrap();
            e.keep_study(&market, &study("harvest-2026", "holiday", before)).unwrap();
            e.keep_movers(&market, &movers("harvest-2026", "holiday", "harvest", before, 14, &[("Pumpkin", Expect::Up, 40.0)])).unwrap();

            let events = e.upcoming_events(&market, MONDAY).unwrap();
            let tier = events.iter().find(|x| x.id == "tier-2").unwrap();
            assert_eq!(tier.items.iter().map(|i| (i.name.as_str(), i.expect)).collect::<Vec<_>>(), vec![("Major Mana Potion", Expect::Up), ("Arcanite Bar", Expect::Down)], "the last raid opening measured whole");
            assert_eq!(tier.items[0].why, "+34 % over the two weeks before, last time (the market +2 %)");
            assert_eq!(tier.detail, "New raids. Items to watch: what the last raid opening moved (raid-a (en)), measured on this auction house.");
            let listed = events.iter().find(|x| x.id == "tier-2-listed").unwrap();
            assert_eq!((listed.items.len(), listed.items[0].why.as_str(), listed.detail.as_str()), (1, "flask reagent", "D"), "a list written in the file stays");
            // A holiday learns only from the same holiday's last time.
            let veil = events.iter().find(|x| x.id == "veil-2026").unwrap();
            assert_eq!(veil.items.iter().map(|i| i.name.as_str()).collect::<Vec<_>>(), vec!["Snowball"]);
            assert!(veil.detail.ends_with("what this holiday last time moved (veil-2025 (en)), measured on this auction house."), "{}", veil.detail);
            let lunar = events.iter().find(|x| x.id == "lunar-2027").unwrap();
            assert!(lunar.items.is_empty() && lunar.detail == "D", "nothing learned from another holiday");
            // The planner's notes and the addon read the same items.
            assert!(e.event_notes(&market, MONDAY).unwrap().is_empty(), "the demo market sells none of them");
            // In Italian.
            let mut settings = e.settings().unwrap();
            settings.language = "it".into();
            e.save_settings(&settings).unwrap();
            let tier = e.upcoming_events(&market, MONDAY).unwrap().into_iter().find(|x| x.id == "tier-2").unwrap();
            assert_eq!(tier.items[0].why, "+34 % nelle due settimane prima, l'ultima volta (il mercato +2 %)");
            assert!(tier.detail.ends_with("Oggetti da seguire: quelli che ha mosso l'ultima apertura dei raid (raid-a (it)), misurati su questa casa d'aste."), "{}", tier.detail);
            // Another house has learned nothing yet.
            let mut horde = market.clone();
            horde.house = capital_core::market::House::Horde;
            assert!(e.upcoming_events(&horde, MONDAY).unwrap().iter().find(|x| x.id == "tier-2").unwrap().items.is_empty());
        }
    }

    #[test]
    fn utc_days_of_the_game_ids() {
        assert_eq!(day_key(0), "19700101");
        assert_eq!(day_key(1_796_857_200), "20261209");
        assert_eq!(day_key(1_709_208_000), "20240229");
        assert_eq!(day_key(parse_utc("2027-01-01T00:00:00Z").unwrap() - 1), "20261231");
    }

    #[test]
    fn reset_days_in_words() {
        let en = crate::Settings { language: "en".into(), ..Default::default() };
        // Said where the player is: each region's own hour, its own day.
        let words = |clock: &crate::clock::LocalClock, r: Region| reset_schedule(&en, clock, r, next_reset(r, 1_797_000_000));
        let utc = crate::clock::LocalClock::default();
        assert_eq!(words(&utc, Region::Eu), "Europe: every Wednesday at 04:00 UTC");
        assert_eq!(words(&utc, Region::Us), "North America: every Tuesday at 15:00 UTC");
        let seoul = crate::clock::LocalClock::new(vec![(0, 9 * 3_600)]).unwrap();
        assert_eq!(words(&seoul, Region::Kr), "Korea and Taiwan: every Thursday at 08:00", "Wednesday 23:00 UTC is Thursday there");
        // KR and TW: Wednesday 23:00 UTC.
        let monday = 1_796_644_800;
        assert_eq!(next_reset(Region::Tw, monday), monday + 2 * DAY + 11 * 3_600);
    }
}
