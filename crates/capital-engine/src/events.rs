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
const RUN_UP: Timestamp = 14 * DAY;

/// What an event is expected to do to an item.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum Expect {
    /// Demand rises with the event.
    Up,
    /// Supply grows or demand moves elsewhere.
    Down,
}

struct Watch {
    name: &'static str,
    expect: Expect,
    why_it: &'static str,
    why_en: &'static str,
}

struct EventDef {
    id: &'static str,
    at: Timestamp,
    title_it: &'static str,
    title_en: &'static str,
    detail_it: &'static str,
    detail_en: &'static str,
    watch: &'static [Watch],
}

const RAID_CONSUMABLE_IT: &str = "consumabile da raid";
const RAID_CONSUMABLE_EN: &str = "raid consumable";

/// The first raid tier: one unlock for every region at the same moment,
/// 2026-12-09 23:00 UTC (15:00 PST, 00:00 CET on the 10th).
const EVENTS: &[EventDef] = &[EventDef {
    id: "raids-2026-12",
    at: 1_796_857_200,
    title_it: "Aprono i raid: Barrow Deeps, Hyjal Summit, Onyxia's Lair",
    title_en: "Raids open: Barrow Deeps, Hyjal Summit, Onyxia's Lair",
    detail_it: "Stesso momento in tutte le regioni. I consumabili hanno iniziato a salire 10–14 giorni prima; dopo l'apertura la domanda resta, a ogni reset settimanale. Il nuovo tier creato con Malleable Essence of Nature (dal disincantamento del bottino di Hyjal e Barrow Deeps) userà barre, pelli e stoffe pregiate man mano che l'essenza arriva.",
    detail_en: "The same moment in every region. Consumables started rising 10–14 days before; after the opening demand stays, at every weekly reset. The new crafted tier with Malleable Essence of Nature (from disenchanting Hyjal and Barrow Deeps loot) will use bars, hides and fine cloth as the essence comes in.",
    watch: &[
        Watch { name: "Major Mana Potion", expect: Expect::Up, why_it: RAID_CONSUMABLE_IT, why_en: RAID_CONSUMABLE_EN },
        Watch { name: "Greater Fire Protection Potion", expect: Expect::Up, why_it: "resistenza al fuoco per Onyxia", why_en: "fire resistance for Onyxia" },
        Watch { name: "Flask of the Titans", expect: Expect::Up, why_it: RAID_CONSUMABLE_IT, why_en: RAID_CONSUMABLE_EN },
        Watch { name: "Flask of Supreme Power", expect: Expect::Up, why_it: RAID_CONSUMABLE_IT, why_en: RAID_CONSUMABLE_EN },
        Watch { name: "Flask of Distilled Wisdom", expect: Expect::Up, why_it: RAID_CONSUMABLE_IT, why_en: RAID_CONSUMABLE_EN },
        Watch { name: "Black Lotus", expect: Expect::Up, why_it: "reagente delle fiaschette", why_en: "flask reagent" },
        Watch { name: "Dreamfoil", expect: Expect::Up, why_it: "reagente di pozioni da raid", why_en: "raid potion reagent" },
        Watch { name: "Living Essence", expect: Expect::Up, why_it: "reagente di creazioni da raid", why_en: "raid crafting reagent" },
        Watch { name: "Heavy Thorium Bar", expect: Expect::Up, why_it: "munizioni da raid (8 barre ogni 200) e tier creato", why_en: "raid ammo (8 bars per 200) and the crafted tier" },
        Watch { name: "Mooncloth", expect: Expect::Up, why_it: "tier creato", why_en: "crafted tier" },
        Watch { name: "Rune Thread", expect: Expect::Up, why_it: "tier creato", why_en: "crafted tier" },
        Watch { name: "Arcanite Bar", expect: Expect::Down, why_it: "sceso prima dell'apertura; il tier creato lo richiederà più avanti", why_en: "fell before the opening; the crafted tier will need it later" },
        Watch { name: "Cured Rugged Hide", expect: Expect::Down, why_it: "sceso prima dell'apertura; il tier creato lo richiederà più avanti", why_en: "fell before the opening; the crafted tier will need it later" },
        Watch { name: "Death Lotus", expect: Expect::Down, why_it: "nuova erba, offerta in crescita; serve alle fiaschette \"Natural\" di Hyjal", why_en: "new herb, supply growing; needed by Hyjal's \"Natural\" flasks" },
    ],
}];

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
    /// `raid` or `reset`.
    pub kind: String,
    pub starts_at: Timestamp,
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
}

/// Items the market index is made of: the most traded ones.
const INDEX_ITEMS: u32 = 300;

/// The market value at `at`: the last point at or before it, if no older
/// than `tolerance`.
fn value_at(history: &[capital_store::HistoryRow], at: Timestamp, tolerance: Timestamp) -> Option<i64> {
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
    /// A short note for each item a coming event moves, for the planner's
    /// lines: "rising before: Raids open… (in 2 d 11 h)".
    pub fn event_notes(&self, market: &MarketKey, now: Timestamp) -> Result<std::collections::HashMap<ItemId, String>> {
        let settings = self.settings()?;
        let mut notes = std::collections::HashMap::new();
        for e in self.upcoming_events(market, now)?.into_iter().filter(|e| e.kind == "raid") {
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
        for e in EVENTS.iter().filter(|e| e.at >= now - SINCE && e.at <= now + AHEAD) {
            let run_up_from = e.at - RUN_UP;
            let market_change = if now > run_up_from { self.market_change_since(market, run_up_from, now)? } else { None };
            let mut items = Vec::new();
            for w in e.watch {
                let table = self.market_table_filtered(market, w.name, &MarketFilter::default(), MarketSort::Turnover, 20, now)?;
                let row = table.rows.into_iter().find(|r| r.name.eq_ignore_ascii_case(w.name));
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
                    if now > e.at {
                        change_since_start = change(value_at(&history, e.at, DAY), now_value);
                    }
                }
                items.push(EventItem {
                    item_id: row.as_ref().map(|r| r.item_id),
                    name: w.name.to_string(),
                    expect: w.expect,
                    why: tr(&settings, w.why_it, w.why_en),
                    market_value: row.as_ref().map(|r| r.market_value),
                    change_24h: row.as_ref().and_then(|r| r.change_24h),
                    change_7d,
                    change_run_up,
                    change_since_start,
                });
            }
            let measured = |expect: Expect| median(items.iter().filter(|i| i.expect == expect).filter_map(|i| i.change_run_up).collect());
            out.push(GameEvent {
                id: e.id.to_string(),
                kind: "raid".into(),
                starts_at: e.at,
                title: tr(&settings, e.title_it, e.title_en),
                detail: tr(&settings, e.detail_it, e.detail_en),
                measured_up: measured(Expect::Up),
                measured_down: measured(Expect::Down),
                market_change,
                run_up_from,
                items,
            });
        }
        let reset = next_reset(market.region, now);
        out.push(GameEvent {
            id: format!("reset-{reset}"),
            kind: "reset".into(),
            starts_at: reset,
            title: tr(&settings, "Reset settimanale", "Weekly reset"),
            detail: tr(
                &settings,
                "Si azzerano i lock dei raid: dopo il reset tornano le richieste di consumabili per la settimana.",
                "Raid lockouts reset: consumable demand for the week comes back after it.",
            ),
            items: Vec::new(),
            run_up_from: reset,
            measured_up: None,
            measured_down: None,
            market_change: None,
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
        assert_eq!(EVENTS[0].at % DAY, 23 * 3_600);
        assert_eq!((EVENTS[0].at - 1_796_644_800) / 3_600, 59, "59 hours after Monday noon");
    }
}
