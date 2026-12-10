//! The game's calendar: dated events that move the market (raid openings,
//! weekly resets) and the items each one tends to move, with their prices
//! now. The facts come from Blizzard's announcements and the market's own
//! history around them; an event lists only what was observed or announced.

use serde::{Deserialize, Serialize};

use capital_core::market::{MarketKey, Region};
use capital_core::{ItemId, Timestamp};

use crate::analysis::tr;
use crate::views::{MarketFilter, MarketSort};
use crate::{Engine, Result};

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
// a date Blizzard announces tomorrow needs no new version. The file holds
// only public facts: no request carries anything about the player.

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
/// Kinds this build shows; others in a newer file are left out.
const KINDS: &[&str] = &["raid", "holiday", "faire", "patch"];

#[derive(Clone, Debug, Deserialize)]
struct Text {
    it: String,
    en: String,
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
    #[serde(default)]
    watch: Vec<WatchDef>,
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
}

/// The dated events known: the file built into the app, or a newer one
/// downloaded since.
#[derive(Clone, Debug)]
pub struct Calendar {
    /// The day the file was last edited (`2026-12-08`).
    pub updated: String,
    events: Vec<Event>,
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
            events.push(Event { def, at, ends });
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
            .filter(|e| e.def.regions.is_empty() || e.def.regions.iter().any(|r| r.eq_ignore_ascii_case(here)))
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

/// When a region resets, in words.
fn reset_schedule(region: Region) -> (&'static str, &'static str) {
    match region {
        Region::Us => ("Nord America: martedì alle 15:00 UTC", "North America: Tuesdays at 15:00 UTC"),
        Region::Eu => ("Europa: mercoledì alle 04:00 UTC", "Europe: Wednesdays at 04:00 UTC"),
        Region::Kr | Region::Tw => ("Corea e Taiwan: mercoledì alle 23:00 UTC", "Korea and Taiwan: Wednesdays at 23:00 UTC"),
    }
}

/// An item an event moves, with its price now.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct EventItem {
    pub item_id: Option<ItemId>,
    pub name: String,
    pub expect: Expect,
    pub why: String,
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
    /// `raid`, `holiday`, `faire`, `patch` or `reset`.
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
        (0, h) => tr(settings, &format!("{h} h"), &format!("{h} h")),
        (d, 0) => tr(settings, &format!("{d} g"), &format!("{d} d")),
        (d, h) => tr(settings, &format!("{d} g {h} h"), &format!("{d} d {h} h")),
    }
}

impl Engine {
    /// The calendar in use: the downloaded one when it is newer than the
    /// one this build ships with.
    pub fn calendar(&self) -> Calendar {
        let built_in = Calendar::built_in();
        let stored = self.db().setting(CALENDAR_KEY).ok().flatten().and_then(|t| Calendar::parse(&t));
        match stored {
            Some(c) if c.updated.as_str() > built_in.updated.as_str() => c,
            _ => built_in.clone(),
        }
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
                tr(&settings, &format!("tra {}", duration(&settings, e.starts_at - now)), &format!("in {}", duration(&settings, e.starts_at - now)))
            } else {
                tr(&settings, "in corso", "under way")
            };
            for i in e.items {
                let Some(id) = i.item_id else { continue };
                let note = match i.expect {
                    Expect::Up => tr(&settings, &format!("domanda in salita: {} ({when})", e.title), &format!("demand rising: {} ({when})", e.title)),
                    Expect::Down => tr(&settings, &format!("prezzo in calo intorno a: {} ({when})", e.title), &format!("price falling around: {} ({when})", e.title)),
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
        let mut out = Vec::new();
        let calendar = self.calendar();
        let here = market.region.as_str();
        let listed = |e: &&Event| e.ends.unwrap_or(e.at) >= now - SINCE && e.at <= now + AHEAD && (e.def.regions.is_empty() || e.def.regions.iter().any(|r| r.eq_ignore_ascii_case(here)));
        let mut watched = 0usize;
        for event in calendar.events.iter().filter(listed).take(MAX_LISTED) {
            let e = &event.def;
            let run_up_from = event.at - RUN_UP;
            let market_change = if now > run_up_from { self.market_change_since(market, run_up_from, now)? } else { None };
            let mut items = Vec::new();
            for w in &e.watch {
                if watched >= MAX_WATCHED {
                    break;
                }
                watched += 1;
                let table = self.market_table_filtered(market, &w.name, &MarketFilter::default(), MarketSort::Turnover, 20, now)?;
                let row = table.rows.into_iter().find(|r| r.name.eq_ignore_ascii_case(&w.name));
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
                    name: w.name.clone(),
                    expect: w.expect,
                    why: tr(&settings, &w.why.it, &w.why.en),
                    market_value: row.as_ref().map(|r| r.market_value),
                    change_24h: row.as_ref().and_then(|r| r.change_24h),
                    change_7d,
                    change_run_up,
                    change_since_start,
                });
            }
            let measured = |expect: Expect| median(items.iter().filter(|i| i.expect == expect).filter_map(|i| i.change_run_up).collect());
            out.push(GameEvent {
                id: e.id.clone(),
                kind: e.kind.clone(),
                starts_at: event.at,
                ends_at: event.ends,
                announced: e.announced,
                source: e.source.clone(),
                title: tr(&settings, &e.title.it, &e.title.en),
                detail: tr(&settings, &e.detail.it, &e.detail.en),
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
        let (when_it, when_en) = reset_schedule(market.region);
        let first_after_raid = calendar.events.iter().any(|e| e.def.kind == "raid" && e.at < reset && e.at > reset - WEEK);
        let (first_it, first_en) = if first_after_raid { ("Il primo dopo l'apertura dei raid. ", "The first since the raids opened. ") } else { ("", "") };
        out.push(GameEvent {
            id: format!("reset-{reset}"),
            kind: "reset".into(),
            starts_at: reset,
            ends_at: None,
            announced: true,
            source: String::new(),
            title: tr(&settings, "Reset settimanale", "Weekly reset"),
            detail: tr(
                &settings,
                &format!("{first_it}Si azzerano i lock dei raid ({when_it}): dopo il reset tornano le richieste di consumabili per la settimana."),
                &format!("{first_en}Raid lockouts reset ({when_en}): consumable demand for the week comes back after it."),
            ),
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

    #[test]
    fn reset_days_in_words() {
        assert!(reset_schedule(Region::Eu).1.contains("Wednesdays at 04:00"));
        assert!(reset_schedule(Region::Us).1.contains("Tuesdays at 15:00"));
        assert!(reset_schedule(Region::Kr).1.contains("23:00"));
        // KR and TW: Wednesday 23:00 UTC.
        let monday = 1_796_644_800;
        assert_eq!(next_reset(Region::Tw, monday), monday + 2 * DAY + 11 * 3_600);
    }
}
