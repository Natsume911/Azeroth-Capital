//! What an event did to prices, day by day. For each day from two weeks
//! before an event to two weeks after, how far each kind of item had moved
//! from its price at the start of the run-up, next to the whole market over
//! the same days.
//!
//! Only these few percentages are kept, so the measure outlives the price
//! history it was made from, and the next event of the same kind has a
//! "last time" to show.

use serde::{Deserialize, Serialize};

use capital_core::market::MarketKey;
use capital_core::{ItemId, Timestamp};
use capital_store::HistoryRow;

use crate::analysis::tr;
use crate::events::Expect;
use crate::views::{MarketFilter, MarketSort};
use crate::{Engine, Result, Settings};

const DAY: Timestamp = 86_400;
/// Days measured around an event.
pub const FROM_DAY: i64 = -14;
pub const TO_DAY: i64 = 14;
/// A study is made again when older than this, while its event is near.
const STALE: Timestamp = 6 * 3_600;
/// Items the study looks at: the most traded ones.
const UNIVERSE: u32 = 300;
/// A kind of item needs this many of them to say anything.
const MIN_GROUP: usize = 3;
/// Changes under this many percent are not worth a sentence.
const NOTABLE: f64 = 3.0;

pub const EXPECTED_UP: &str = "expected_up";
pub const EXPECTED_DOWN: &str = "expected_down";

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct StudyGroup {
    /// `expected_up`, `expected_down`, or an item class (`consumable`,
    /// `tradeskill`, `armor`, `weapon`, `recipe`).
    pub key: String,
    pub items: u32,
    /// Median percent change from the base, a value per day measured
    /// (the first is `from_day`).
    pub change: Vec<Option<f64>>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct EventStudy {
    pub event_id: String,
    pub kind: String,
    pub title_it: String,
    pub title_en: String,
    pub market: String,
    pub event_at: Timestamp,
    pub computed_at: Timestamp,
    pub from_day: i64,
    /// The last day measured, relative to the event.
    pub last_day: i64,
    /// The whole market: turnover-weighted median change, per day.
    pub index: Vec<Option<f64>>,
    pub groups: Vec<StudyGroup>,
}

/// One item's part in a study.
pub struct Series {
    pub groups: Vec<String>,
    /// Its weight in the market index (turnover).
    pub weight: f64,
    pub history: Vec<HistoryRow>,
}

/// The market value over the `span` ending at `at`: the median of its
/// points, so one odd hour (or the time of day) does not stand for a day.
fn value_over(history: &[HistoryRow], at: Timestamp, span: Timestamp) -> Option<f64> {
    median(history.iter().filter(|h| h.at <= at && h.at > at - span && h.market_value > 0).map(|h| h.market_value as f64).collect())
}

fn median(mut values: Vec<f64>) -> Option<f64> {
    if values.is_empty() {
        return None;
    }
    values.sort_by(|a, b| a.total_cmp(b));
    let n = values.len();
    Some(if n % 2 == 1 { values[n / 2] } else { (values[n / 2 - 1] + values[n / 2]) / 2.0 })
}

impl EventStudy {
    fn at(&self, values: &[Option<f64>], day: i64) -> Option<f64> {
        let i = usize::try_from(day - self.from_day).ok()?;
        values.get(i).copied().flatten()
    }

    /// A group's change on `day` (relative to the event), from the base.
    pub fn change(&self, key: &str, day: i64) -> Option<f64> {
        let g = self.groups.iter().find(|g| g.key == key)?;
        self.at(&g.change, day)
    }

    pub fn index_on(&self, day: i64) -> Option<f64> {
        self.at(&self.index, day)
    }

    /// A group's change from one day to another, in percent of its price
    /// on the first.
    pub fn change_between(&self, key: &str, from: i64, to: i64) -> Option<f64> {
        let (a, b) = (self.change(key, from)?, self.change(key, to)?);
        Some(((100.0 + b) / (100.0 + a) - 1.0) * 100.0)
    }

    /// The day a group stood highest, with how high.
    pub fn peak(&self, key: &str) -> Option<(i64, f64)> {
        let g = self.groups.iter().find(|g| g.key == key)?;
        g.change.iter().enumerate().filter_map(|(i, c)| Some((self.from_day + i as i64, (*c)?))).max_by(|a, b| a.1.total_cmp(&b.1))
    }

    /// Whether every day of the window was measured.
    pub fn complete(&self) -> bool {
        self.last_day >= TO_DAY
    }
}

/// Measures an event from the histories of the items around it. `now`
/// bounds the days measured: a study made before the window closes holds
/// the days so far.
pub fn study(event_id: &str, kind: &str, titles: (&str, &str), market: &str, event_at: Timestamp, now: Timestamp, series: &[Series]) -> EventStudy {
    let last_day = ((now - event_at).div_euclid(DAY)).clamp(FROM_DAY, TO_DAY);
    let days: Vec<i64> = (FROM_DAY..=last_day).collect();
    // Each item's change per day from its price as the run-up began.
    let changes: Vec<Vec<Option<f64>>> = series
        .iter()
        .map(|s| {
            let base = value_over(&s.history, event_at + FROM_DAY * DAY, 2 * DAY);
            days.iter()
                .map(|d| {
                    let (base, v) = (base?, value_over(&s.history, (event_at + d * DAY).min(now), DAY)?);
                    Some((v - base) / base * 100.0)
                })
                .collect()
        })
        .collect();
    let index = (0..days.len()).map(|i| crate::terminal::weighted_median(series.iter().zip(&changes).filter_map(|(s, c)| Some((c[i]?, s.weight))).collect())).collect();
    let mut keys: Vec<&String> = series.iter().flat_map(|s| &s.groups).collect();
    keys.sort();
    keys.dedup();
    let mut groups = Vec::new();
    for key in keys {
        let members: Vec<&Vec<Option<f64>>> = series.iter().zip(&changes).filter(|(s, c)| s.groups.contains(key) && c.iter().any(Option::is_some)).map(|(_, c)| c).collect();
        let expected = key == EXPECTED_UP || key == EXPECTED_DOWN;
        if members.is_empty() || (!expected && members.len() < MIN_GROUP) {
            continue;
        }
        let change = (0..days.len()).map(|i| median(members.iter().filter_map(|c| c[i]).collect())).collect();
        groups.push(StudyGroup { key: key.clone(), items: members.len() as u32, change });
    }
    EventStudy {
        event_id: event_id.to_string(),
        kind: kind.to_string(),
        title_it: titles.0.to_string(),
        title_en: titles.1.to_string(),
        market: market.to_string(),
        event_at,
        computed_at: now,
        from_day: FROM_DAY,
        last_day,
        index,
        groups,
    }
}

fn group_name(settings: &Settings, key: &str) -> String {
    match key {
        EXPECTED_UP => tr(settings, "gli oggetti attesi in salita", "the items expected to rise"),
        EXPECTED_DOWN => tr(settings, "gli oggetti attesi in calo", "the items expected to fall"),
        "consumable" => tr(settings, "i consumabili", "consumables"),
        "tradeskill" => tr(settings, "i materiali", "trade goods"),
        "armor" => tr(settings, "le armature", "armor"),
        "weapon" => tr(settings, "le armi", "weapons"),
        "recipe" => tr(settings, "le ricette", "recipes"),
        other => other.to_string(),
    }
}

fn signed(v: f64) -> String {
    format!("{}{:.0} %", if v >= 0.0 { "+" } else { "−" }, v.abs())
}

/// The groups worth a sentence, the largest moves first: at most four.
fn notable(mut parts: Vec<(String, f64)>) -> Vec<(String, f64)> {
    parts.retain(|(_, v)| v.abs() >= NOTABLE);
    parts.sort_by(|a, b| b.1.abs().total_cmp(&a.1.abs()));
    parts.truncate(4);
    parts
}

fn joined(parts: &[(String, f64)]) -> String {
    parts.iter().map(|(n, v)| format!("{n} {}", signed(*v))).collect::<Vec<_>>().join(", ")
}

/// What a study says, in sentences: the run-up by kind of item next to the
/// whole market, and what happened since the event.
pub fn lines(settings: &Settings, s: &EventStudy) -> Vec<String> {
    let mut out = Vec::new();
    let run_up_day = s.last_day.min(0);
    let run_up: Vec<(String, f64)> = s.groups.iter().filter_map(|g| Some((group_name(settings, &g.key), s.change(&g.key, run_up_day)?))).collect();
    let run_up = notable(run_up);
    if !run_up.is_empty() {
        let market = s.index_on(run_up_day).map(|m| tr(settings, &format!(" (tutto il mercato {})", signed(m)), &format!(" (the whole market {})", signed(m)))).unwrap_or_default();
        let span = if run_up_day < 0 { tr(settings, "Da due settimane prima a oggi", "From two weeks before to today") } else { tr(settings, "Nelle due settimane prima", "Over the two weeks before") };
        out.push(format!("{span}: {}{market}.", joined(&run_up)));
    }
    if s.last_day >= 1 {
        let since = notable(s.groups.iter().filter_map(|g| Some((group_name(settings, &g.key), s.change_between(&g.key, 0, s.last_day)?))).collect());
        if !since.is_empty() {
            let days = s.last_day;
            out.push(tr(settings, &format!("Nei {days} giorni dopo: {}.", joined(&since)), &format!("In the {days} days after: {}.", joined(&since))));
        }
    }
    out
}

/// What the last event of the same kind did, for one that is still ahead.
pub fn last_time(settings: &Settings, s: &EventStudy) -> Option<String> {
    let mut parts = Vec::new();
    for g in &s.groups {
        let (Some(before), Some(after)) = (s.change(&g.key, 0), s.change_between(&g.key, 0, s.last_day)) else { continue };
        if before.abs() < NOTABLE && after.abs() < NOTABLE {
            continue;
        }
        parts.push((
            before.abs().max(after.abs()),
            tr(
                settings,
                &format!("{} {} prima e {} nei {} giorni dopo", group_name(settings, &g.key), signed(before), signed(after), s.last_day),
                &format!("{} {} before and {} in the {} days after", group_name(settings, &g.key), signed(before), signed(after), s.last_day),
            ),
        ));
    }
    if parts.is_empty() || s.last_day < 1 {
        return None;
    }
    parts.sort_by(|a, b| b.0.total_cmp(&a.0));
    let text = parts.into_iter().take(3).map(|p| p.1).collect::<Vec<_>>().join("; ");
    let title = tr(settings, &s.title_it, &s.title_en);
    Some(tr(settings, &format!("L'ultima volta ({title}): {text}."), &format!("Last time ({title}): {text}.")))
}

fn study_key(market: &MarketKey, event_id: &str) -> String {
    format!("study:{}:{event_id}", market.id())
}

fn index_key(market: &MarketKey) -> String {
    format!("studies:{}", market.id())
}

/// The studies kept for a market: event id, kind, when.
type StudyIndex = Vec<(String, String, Timestamp)>;

impl Engine {
    /// The study kept for an event on `market`.
    pub fn event_study(&self, market: &MarketKey, event_id: &str) -> Result<Option<EventStudy>> {
        Ok(self.db().setting(&study_key(market, event_id))?.and_then(|t| serde_json::from_str(&t).ok()))
    }

    /// The study of the latest earlier event of `kind` on `market`.
    pub fn previous_study(&self, market: &MarketKey, kind: &str, before: Timestamp) -> Result<Option<EventStudy>> {
        let index: StudyIndex = self.db().setting(&index_key(market))?.and_then(|t| serde_json::from_str(&t).ok()).unwrap_or_default();
        let Some((id, _, _)) = index.into_iter().filter(|(_, k, at)| k == kind && *at < before).max_by_key(|(_, _, at)| *at) else { return Ok(None) };
        self.event_study(market, &id)
    }

    /// Measures the events around `now` on `market` and keeps the result.
    /// Made again every few hours while an event's window is open; what is
    /// kept after it closes stays. Returns the studies made now.
    pub fn update_event_studies(&self, market: &MarketKey, now: Timestamp) -> Result<u32> {
        let events: Vec<crate::events::GameEvent> = self
            .upcoming_events(market, now)?
            .into_iter()
            .filter(|e| e.kind != "reset" && now >= e.starts_at + FROM_DAY * DAY && now <= e.starts_at + (TO_DAY + 1) * DAY)
            .collect();
        let mut due = Vec::new();
        for e in events {
            let fresh = self.event_study(market, &e.id)?.is_some_and(|s| now - s.computed_at < STALE);
            if !fresh {
                due.push(e);
            }
        }
        if due.is_empty() {
            return Ok(0);
        }
        // The most traded items, with their class; each event adds the
        // items it watches.
        let table = self.market_table_filtered(market, "", &MarketFilter::default(), MarketSort::Turnover, UNIVERSE, now)?;
        let earliest = due.iter().map(|e| e.starts_at).min().unwrap_or(now) + (FROM_DAY - 2) * DAY;
        let mut universe: Vec<(ItemId, Option<String>, f64, Vec<HistoryRow>)> = Vec::new();
        for r in table.rows.iter().filter(|r| r.market_value > 0) {
            let history = self.db().history(market, r.item_id, earliest)?;
            universe.push((r.item_id, r.category.as_ref().map(|c| c.to_ascii_lowercase()), r.market_value as f64 * r.sold_per_day.unwrap_or(0.0), history));
        }
        let mut made = 0;
        for e in due {
            let mut series: Vec<Series> = Vec::new();
            for (id, class, weight, history) in &universe {
                let mut groups: Vec<String> = class.iter().cloned().collect();
                if let Some(w) = e.items.iter().find(|i| i.item_id == Some(*id)) {
                    groups.push(if w.expect == Expect::Up { EXPECTED_UP } else { EXPECTED_DOWN }.to_string());
                }
                series.push(Series { groups, weight: *weight, history: history.clone() });
            }
            // Watched items too thinly traded to be in the universe.
            for w in e.items.iter().filter(|w| w.item_id.is_some_and(|id| universe.iter().all(|u| u.0 != id))) {
                let Some(id) = w.item_id else { continue };
                let history = self.db().history(market, id, earliest)?;
                series.push(Series { groups: vec![if w.expect == Expect::Up { EXPECTED_UP } else { EXPECTED_DOWN }.to_string()], weight: 0.0, history });
            }
            let (title_it, title_en) = self.calendar().titles(&e.id).unwrap_or_else(|| (e.title.clone(), e.title.clone()));
            let s = study(&e.id, &e.kind, (&title_it, &title_en), &market.id(), e.starts_at, now, &series);
            if s.groups.is_empty() {
                continue;
            }
            self.keep_study(market, &s)?;
            made += 1;
        }
        Ok(made)
    }

    /// Keeps a study of `market`, in place of the one of the same event.
    pub(crate) fn keep_study(&self, market: &MarketKey, s: &EventStudy) -> Result<()> {
        let db = self.db();
        db.set_setting(&study_key(market, &s.event_id), &serde_json::to_string(s).unwrap_or_default())?;
        let mut index: StudyIndex = db.setting(&index_key(market))?.and_then(|t| serde_json::from_str(&t).ok()).unwrap_or_default();
        index.retain(|(id, _, _)| id != &s.event_id);
        index.push((s.event_id.clone(), s.kind.clone(), s.event_at));
        db.set_setting(&index_key(market), &serde_json::to_string(&index).unwrap_or_default())?;
        Ok(())
    }

    /// What is measured about an event, in sentences: its own study so far,
    /// and, while it is still ahead, what the last one of its kind did.
    pub fn study_lines(&self, market: &MarketKey, event: &crate::events::GameEvent, now: Timestamp) -> Result<Vec<String>> {
        let settings = self.settings()?;
        let mut out = Vec::new();
        if let Some(s) = self.event_study(market, &event.id)? {
            out.extend(lines(&settings, &s));
        }
        if event.starts_at > now {
            if let Some(previous) = self.previous_study(market, &event.kind, event.starts_at)? {
                out.extend(last_time(&settings, &previous));
            }
        }
        Ok(out)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// One point a day from `start`, and the first value the day before
    /// too (the base is the median of two days).
    fn daily(start: Timestamp, values: &[i64]) -> Vec<HistoryRow> {
        let row = |at, v: i64| HistoryRow { at, min_buyout: v, market_value: v, quantity: 10 };
        std::iter::once(row(start - DAY, values[0])).chain(values.iter().enumerate().map(|(i, v)| row(start + i as i64 * DAY, *v))).collect()
    }

    #[test]
    fn a_day_is_the_median_of_its_points() {
        let row = |at, v: i64| HistoryRow { at, min_buyout: v, market_value: v, quantity: 1 };
        // Hourly points of one day, one of them absurd.
        let hours: Vec<HistoryRow> = (0..24).map(|h| row(EVENT - h * 3_600, if h == 5 { 9_000 } else { 100 + h })).collect();
        assert_eq!(value_over(&hours, EVENT, DAY), Some(112.5));
        assert_eq!(value_over(&hours, EVENT - 2 * DAY, DAY), None, "no points that day");
        assert_eq!(value_over(&hours, EVENT + DAY - 1, DAY), Some(100.0), "only the points within the span");
    }

    fn series(group: &str, weight: f64, start: Timestamp, values: &[i64]) -> Series {
        Series { groups: vec![group.to_string()], weight, history: daily(start, values) }
    }

    /// 29 daily values from day −14 to +14: a rise to `peak` at the event
    /// and back to `end`.
    fn bump(base: i64, peak: i64, end: i64) -> Vec<i64> {
        (0..29).map(|i| if i <= 14 { base + (peak - base) * i / 14 } else { peak + (end - peak) * (i - 14) / 14 }).collect()
    }

    const EVENT: Timestamp = 2_000 * DAY;

    fn sample(now: Timestamp) -> EventStudy {
        let start = EVENT + FROM_DAY * DAY;
        let mut all = vec![
            series("consumable", 5.0, start, &bump(100, 150, 120)),
            series("consumable", 5.0, start, &bump(200, 280, 240)),
            series("consumable", 5.0, start, &bump(50, 80, 60)),
            series("tradeskill", 50.0, start, &bump(100, 100, 100)),
            series("tradeskill", 50.0, start, &bump(100, 102, 100)),
            series("tradeskill", 50.0, start, &bump(100, 98, 100)),
            // Two weapons only: too few to speak for weapons.
            series("weapon", 1.0, start, &bump(100, 300, 300)),
            series("weapon", 1.0, start, &bump(100, 300, 300)),
        ];
        all.push(Series { groups: vec![EXPECTED_UP.to_string()], weight: 0.0, history: daily(start, &bump(10, 30, 20)) });
        study("raids", "raid", ("Aprono i raid", "Raids open"), "eu/normal/alliance", EVENT, now, &all)
    }

    #[test]
    fn measures_each_kind_of_item_per_day() {
        let s = sample(EVENT + 20 * DAY);
        assert_eq!((s.from_day, s.last_day), (-14, 14));
        assert!(s.complete());
        assert_eq!(s.index.len(), 29);
        // The median consumable: +50 % at the event, +20 % two weeks after.
        assert_eq!(s.change("consumable", -14), Some(0.0));
        assert_eq!(s.change("consumable", 0), Some(50.0));
        assert_eq!(s.change("consumable", 14), Some(20.0));
        assert!((s.change_between("consumable", 0, 14).unwrap() + 20.0).abs() < 1e-9);
        assert_eq!(s.peak("consumable"), Some((0, 50.0)));
        // Trade goods carry the turnover: the market did not move.
        assert_eq!(s.index_on(0), Some(0.0));
        assert_eq!(s.change("tradeskill", 0), Some(0.0));
        // A single watched item is enough for its own group; two weapons are not.
        assert_eq!(s.change(EXPECTED_UP, 0), Some(200.0));
        assert!(s.groups.iter().all(|g| g.key != "weapon"));
        assert_eq!(s.groups.iter().find(|g| g.key == "consumable").unwrap().items, 3);
    }

    #[test]
    fn a_study_made_early_holds_the_days_so_far() {
        // Two days before the event.
        let s = sample(EVENT - 2 * DAY);
        assert_eq!(s.last_day, -2);
        assert!(!s.complete());
        assert_eq!(s.index.len(), 13);
        assert!(s.change("consumable", -2).is_some_and(|c| c > 40.0 && c < 50.0));
        assert_eq!(s.change("consumable", 0), None, "not measured yet");
        assert_eq!(s.change("consumable", -20), None, "outside the window");
    }

    #[test]
    fn says_it_in_sentences() {
        let en = Settings::default();
        let it = Settings { language: "it".into(), ..Default::default() };
        let before = lines(&en, &sample(EVENT - 2 * DAY));
        assert_eq!(before.len(), 1);
        assert!(before[0].starts_with("From two weeks before to today: the items expected to rise +170 %, consumables +42 %"), "{}", before[0]);
        assert!(before[0].ends_with("(the whole market +0 %)."), "{}", before[0]);
        let after = lines(&en, &sample(EVENT + 7 * DAY));
        assert_eq!(after.len(), 2);
        assert!(after[0].starts_with("Over the two weeks before: the items expected to rise +200 %, consumables +50 %"), "{}", after[0]);
        assert!(after[1].starts_with("In the 7 days after: the items expected to rise −17 %, consumables −10 %"), "{}", after[1]);
        assert!(!after[0].contains("trade goods"), "what did not move is not listed");
        assert!(lines(&it, &sample(EVENT + 7 * DAY))[1].starts_with("Nei 7 giorni dopo: gli oggetti attesi in salita −17 %, i consumabili −10 %"));
        // For the next event of the kind.
        let last = last_time(&en, &sample(EVENT + 20 * DAY)).unwrap();
        assert!(last.starts_with("Last time (Raids open): the items expected to rise +200 % before and −33 % in the 14 days after; consumables +50 % before and −20 % in the 14 days after"), "{last}");
        assert!(last_time(&it, &sample(EVENT + 20 * DAY)).unwrap().starts_with("L'ultima volta (Aprono i raid): "));
        assert_eq!(last_time(&en, &sample(EVENT - 2 * DAY)), None, "nothing to say before it happened");
    }

    #[test]
    fn missing_history_measures_nothing() {
        // History that starts after the run-up began has no base.
        let late = Series { groups: vec!["consumable".into()], weight: 1.0, history: daily(EVENT - 5 * DAY, &[100, 110, 120, 130, 140, 150, 160]) };
        let s = study("e", "raid", ("", ""), "m", EVENT, EVENT + DAY, &[late]);
        assert!(s.groups.is_empty());
        assert!(s.index.iter().all(Option::is_none));
        assert!(lines(&Settings::default(), &s).is_empty());
    }
}
