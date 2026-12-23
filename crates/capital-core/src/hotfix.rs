//! Hotfixes that move prices overnight, and the rule that follows from them.
//!
//! Blizzard's hotfixes sometimes change the supply or the demand of goods at
//! once: on 17 December 2026 every herb node gave twice the herbs, and the
//! prices of herbs and of what is made from them halved in a night. A price
//! compared with the item's usual one (the median of its past days) then
//! reads as a bargain for days, and a forecast that pulls toward the old
//! week calls for a rise that does not come.
//!
//! The calendar of those hotfixes is public data of the repository
//! (`data/hotfixes.json`, docs/MARKET-DATA.md); the engine reads it into
//! [`HotfixCalendar`]. The **price regime rule**, the same wherever a usual
//! price or a window of history is used (the engine, the website, the
//! addon): for an item a hotfix affects, its price level starts again the
//! day after the hotfix (00:00 UTC; the day of the hotfix itself mixes the
//! two levels, a hotfix landing at a different hour in each region). The
//! days before do not count toward its usual price, its history's
//! references or its forecast's pull; until the place's own minimum of
//! days exists after the hotfix, the item has none of them.

use std::collections::{BTreeSet, HashMap, HashSet};

use serde::{Deserialize, Serialize};

use crate::item::{class_names, ItemInfo};
use crate::{ItemId, Timestamp, DAY};

/// The calendar's format this build reads.
pub const CALENDAR_VERSION: u32 = 1;

/// `data/hotfixes.json`.
#[derive(Clone, Debug, Deserialize)]
pub struct HotfixCalendar {
    pub version: u32,
    pub hotfixes: Vec<Hotfix>,
}

#[derive(Clone, Debug, Deserialize)]
pub struct Hotfix {
    pub id: String,
    /// The day of the hotfix (UTC), `YYYY-MM-DD`.
    pub date: String,
    /// The regions it applies to (`us`, `eu`, `kr`, `tw`).
    pub regions: Vec<String>,
    pub title: String,
    /// Blizzard's notes.
    pub source: String,
    /// What it moved, the first group that names an item being its own.
    pub affects: Vec<Affects>,
}

/// A group of goods a hotfix moved, and why.
#[derive(Clone, Debug, Deserialize)]
pub struct Affects {
    #[serde(default)]
    pub why: String,
    /// Which way the price goes, when known.
    #[serde(default)]
    pub direction: Option<Move>,
    /// What the hotfix did to them, in a few words for the player.
    pub note: Note,
    /// The goods named.
    #[serde(default)]
    pub items: Vec<NamedItem>,
    /// Every good of a class (and subclass), less `except`.
    #[serde(default)]
    pub class: Option<ClassRef>,
    #[serde(default)]
    pub subclass: Option<ClassRef>,
    #[serde(default)]
    pub except: Vec<NamedItem>,
}

#[derive(Clone, Debug, Deserialize)]
pub struct NamedItem {
    pub id: ItemId,
    #[serde(default)]
    pub name: String,
}

/// The game's numbering of a class or subclass and its English name (the
/// catalogue's sources spell the names their own way: the engine's own
/// name for the number counts too).
#[derive(Clone, Debug, Deserialize)]
pub struct ClassRef {
    pub id: i64,
    pub name: String,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Note {
    pub en: String,
    pub it: String,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Move {
    Up,
    Down,
}

/// 00:00 UTC of a day written `YYYY-MM-DD` (the market data's days).
pub fn day_start(date: &str) -> Option<Timestamp> {
    day_number(date).map(|d| d * DAY)
}

/// Days since 1970-01-01 of `YYYY-MM-DD` (proleptic Gregorian).
fn day_number(date: &str) -> Option<i64> {
    let mut parts = date.trim().splitn(3, '-').map(|p| p.parse::<i64>().ok());
    let (y, m, d) = (parts.next()??, parts.next()??, parts.next()??);
    if !(1..=12).contains(&m) || !(1..=31).contains(&d) {
        return None;
    }
    let y = if m <= 2 { y - 1 } else { y };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let doy = (153 * ((m + 9) % 12) + 2) / 5 + d - 1;
    Some(era * 146_097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719_468)
}

fn same(a: Option<&str>, names: &[Option<&str>]) -> bool {
    a.is_some_and(|a| names.iter().flatten().any(|n| n.eq_ignore_ascii_case(a.trim())))
}

impl Affects {
    /// Whether the group names an item: listed, or of its class (and
    /// subclass) and not excepted. `class` and `subclass`: the item's names
    /// as the catalogue has them (`None` unknown: only a listed item is
    /// named then).
    pub fn names(&self, item: ItemId, class: Option<&str>, subclass: Option<&str>) -> bool {
        if self.items.iter().any(|i| i.id == item) {
            return true;
        }
        let Some(c) = &self.class else { return false };
        if self.except.iter().any(|i| i.id == item) {
            return false;
        }
        let own = class_names(Some(c.id), self.subclass.as_ref().map(|s| s.id));
        if !same(class, &[Some(c.name.as_str()), own.0]) {
            return false;
        }
        match &self.subclass {
            Some(s) => same(subclass, &[Some(s.name.as_str()), own.1]),
            None => true,
        }
    }
}

impl Hotfix {
    /// 00:00 UTC of the hotfix's day; `None` when its date does not read.
    pub fn day(&self) -> Option<Timestamp> {
        day_number(&self.date).map(|d| d * DAY)
    }

    /// Whether it applies to a region (`None`, unknown: it does).
    pub fn applies_in(&self, region: Option<&str>) -> bool {
        region.map_or(true, |r| self.regions.iter().any(|x| x.eq_ignore_ascii_case(r.trim())))
    }

    /// The first group that names an item.
    pub fn group_of(&self, item: ItemId, class: Option<&str>, subclass: Option<&str>) -> Option<&Affects> {
        self.affects.iter().find(|g| g.names(item, class, subclass))
    }
}

impl HotfixCalendar {
    /// What is wrong with the calendar, if anything: a version this build
    /// does not read, a date that does not read, a region it does not know,
    /// a group naming nothing, a note left empty.
    pub fn problems(&self) -> Vec<String> {
        let mut out = Vec::new();
        if self.version != CALENDAR_VERSION {
            out.push(format!("version {} (this build reads {CALENDAR_VERSION})", self.version));
        }
        let mut ids = HashSet::new();
        for h in &self.hotfixes {
            if !ids.insert(h.id.as_str()) {
                out.push(format!("{}: id given twice", h.id));
            }
            if h.day().is_none() {
                out.push(format!("{}: date {:?} does not read", h.id, h.date));
            }
            if h.regions.is_empty() || h.regions.iter().any(|r| !matches!(r.as_str(), "us" | "eu" | "kr" | "tw")) {
                out.push(format!("{}: regions {:?}", h.id, h.regions));
            }
            if !h.source.starts_with("https://") || h.title.trim().is_empty() {
                out.push(format!("{}: no source or no title", h.id));
            }
            for g in &h.affects {
                if g.items.is_empty() && g.class.is_none() {
                    out.push(format!("{}: a group names no item and no class", h.id));
                }
                if g.note.en.trim().is_empty() || g.note.it.trim().is_empty() {
                    out.push(format!("{}: a group has no note", h.id));
                }
            }
        }
        out
    }
}

/// When an item's price level changed, by which hotfix.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Change {
    /// 00:00 UTC of the hotfix's day.
    pub day: Timestamp,
    /// When the new level starts counting: the day after the hotfix.
    pub from: Timestamp,
    pub hotfix: String,
    pub source: String,
    pub direction: Option<Move>,
    pub note: Note,
}

/// The changes of price level of the affected items of one region, each
/// item's oldest first ([`Regimes::resolve`]).
#[derive(Clone, Debug, Default)]
pub struct Regimes {
    by_item: HashMap<ItemId, Vec<Change>>,
}

impl Regimes {
    /// The changes the calendar makes in `region` (`None`: every hotfix)
    /// for the items it lists and, where a group names a class, for the
    /// items of the catalogue `items` of that class (an item the catalogue
    /// gives no class is matched only where it is listed). One change a
    /// hotfix for each item: its first group naming it.
    pub fn resolve<'a, I>(calendar: &HotfixCalendar, region: Option<&str>, items: I) -> Regimes
    where
        I: IntoIterator<Item = &'a ItemInfo>,
    {
        let hotfixes: Vec<(&Hotfix, Timestamp)> = calendar.hotfixes.iter().filter(|h| h.applies_in(region)).filter_map(|h| Some((h, h.day()?))).collect();
        let classes = hotfixes.iter().any(|(h, _)| h.affects.iter().any(|g| g.class.is_some()));
        let mut names: HashMap<ItemId, (Option<&str>, Option<&str>)> = HashMap::new();
        let mut ids: BTreeSet<ItemId> = hotfixes.iter().flat_map(|(h, _)| h.affects.iter().flat_map(|g| g.items.iter().map(|i| i.id))).collect();
        for info in items {
            let (c, s) = (info.class_name.as_deref(), info.subclass_name.as_deref());
            if classes && c.is_some() {
                ids.insert(info.id);
            }
            names.insert(info.id, (c, s));
        }
        let mut by_item: HashMap<ItemId, Vec<Change>> = HashMap::new();
        for id in ids {
            let (c, s) = names.get(&id).copied().unwrap_or((None, None));
            for (h, day) in &hotfixes {
                if let Some(g) = h.group_of(id, c, s) {
                    by_item.entry(id).or_default().push(Change {
                        day: *day,
                        from: day + DAY,
                        hotfix: h.id.clone(),
                        source: h.source.clone(),
                        direction: g.direction,
                        note: g.note.clone(),
                    });
                }
            }
        }
        for v in by_item.values_mut() {
            v.sort_by_key(|c| c.day);
        }
        Regimes { by_item }
    }

    pub fn is_empty(&self) -> bool {
        self.by_item.is_empty()
    }

    /// The item's latest change known at `at`: the last hotfix whose day
    /// has begun.
    pub fn change(&self, item: ItemId, at: Timestamp) -> Option<&Change> {
        self.by_item.get(&item)?.iter().rev().find(|c| c.day <= at)
    }

    /// When the item's price level at `at` started counting (`None`: no
    /// hotfix moved it). On the day of the hotfix, after `at`: nothing
    /// counts yet.
    pub fn start(&self, item: ItemId, at: Timestamp) -> Option<Timestamp> {
        self.change(item, at).map(|c| c.from)
    }

    /// The start of a window of history ending at `at`, moved to the start
    /// of the item's price level when that is later: the regime rule.
    pub fn since(&self, item: ItemId, since: Timestamp, at: Timestamp) -> Timestamp {
        self.start(item, at).map_or(since, |s| s.max(since))
    }

    /// The item's change when its level started less than `window` before
    /// `at` (a window of that length still reaches back before it): the
    /// places that look back that far say so to the player.
    pub fn recent(&self, item: ItemId, at: Timestamp, window: i64) -> Option<&Change> {
        self.change(item, at).filter(|c| c.from > at - window)
    }

    /// Every item whose level started less than `window` before `at`, and
    /// when it started.
    pub fn fresh(&self, at: Timestamp, window: i64) -> HashMap<ItemId, Timestamp> {
        self.by_item.keys().filter_map(|item| Some((*item, self.recent(*item, at, window)?.from))).collect()
    }

    /// The items with a change, for the decision tests' sake.
    pub fn items(&self) -> impl Iterator<Item = ItemId> + '_ {
        self.by_item.keys().copied()
    }
}

const MONTHS_EN: [&str; 12] = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const MONTHS_IT: [&str; 12] = ["gen", "feb", "mar", "apr", "mag", "giu", "lug", "ago", "set", "ott", "nov", "dic"];

/// The day and month of a time: "17 Dec", "17 dic".
fn day_month(lang: &str, at: Timestamp) -> String {
    let (d, m) = civil_day_month(at);
    let months = if lang == "it" { &MONTHS_IT } else { &MONTHS_EN };
    format!("{d} {}", months[m - 1])
}

/// The day of the month and the month (1 to 12) of a time, UTC.
fn civil_day_month(at: Timestamp) -> (i64, usize) {
    // Civil date from days (H. Hinnant).
    let z = at.div_euclid(DAY) + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 } as usize;
    (d, m)
}

/// What the player reads beside the item's usual price: "New price level
/// since 17 Dec (game update: twice the herbs per node)". The addon's
/// Hotfixes.lua `ns.Hotfixes.Note` says the same (fixtures/parity.lua).
pub fn note_text(lang: &str, change: &Change) -> String {
    if lang == "it" {
        // "dall'8", "dall'11": the article elides before a vowel.
        let from = if matches!(civil_day_month(change.day).0, 8 | 11) { "dall'" } else { "dal " };
        format!("Nuovo livello di prezzo {from}{} (aggiornamento del gioco: {})", day_month("it", change.day), change.note.it)
    } else {
        format!("New price level since {} (game update: {})", day_month("en", change.day), change.note.en)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn calendar() -> HotfixCalendar {
        serde_json::from_str(
            r#"{"version":1,"hotfixes":[
              {"id":"a","date":"2026-12-11","regions":["eu","us"],"title":"t","source":"https://x","affects":[
                {"note":{"en":"fewer needed","it":"ne servono meno"},"direction":"down","items":[{"id":8846,"name":"Gromsblood"}]},
                {"note":{"en":"no longer from disenchanting","it":"non più dal disincanto"},"direction":"up","items":[{"id":274030}]}]},
              {"id":"b","date":"2026-12-17","regions":["eu","us","kr","tw"],"title":"t","source":"https://x","affects":[
                {"note":{"en":"bonus Black Lotus","it":"Loto Nero in più"},"items":[{"id":13468}]},
                {"note":{"en":"twice the herbs per node","it":"erbe raddoppiate per nodo"},"class":{"id":7,"name":"Trade Goods"},"subclass":{"id":9,"name":"Herb"},"except":[{"id":13468},{"id":8153}]}]}]}"#,
        )
        .unwrap()
    }

    fn herb(id: ItemId, class: &str) -> ItemInfo {
        let mut i = ItemInfo::named(id, "x");
        i.class_name = Some(class.into());
        i.subclass_name = Some("Herb".into());
        i
    }

    #[test]
    fn an_item_starts_again_the_day_after_its_latest_hotfix() {
        let cal = calendar();
        assert!(cal.problems().is_empty(), "{:?}", cal.problems());
        let d17 = day_number("2026-12-17").unwrap() * DAY;
        assert_eq!(d17, 1_797_465_600);
        // The Blizzard API's names and the engine's own for class 7.
        let items = [herb(8846, "Trade Goods"), herb(13463, "Tradeskill"), herb(8153, "Trade Goods")];
        let r = Regimes::resolve(&cal, Some("eu"), &items);
        // Gromsblood: listed on the 11th, a herb on the 17th.
        assert_eq!(r.start(8846, d17 - 3 * DAY), Some(d17 - 5 * DAY), "the 11th's, from the 12th");
        assert_eq!(r.start(8846, d17 + 2 * DAY), Some(d17 + DAY), "the 17th's, from the 18th");
        assert_eq!(r.change(8846, d17 + 3_600).unwrap().note.en, "twice the herbs per node");
        // On the hotfix's day, nothing counts yet.
        assert_eq!(r.since(13463, d17 - 7 * DAY, d17 + 3_600), d17 + DAY);
        assert_eq!(r.since(13463, d17 + 3 * DAY, d17 + 9 * DAY), d17 + 3 * DAY, "a window after the start keeps its own");
        // Excepted, unknown, or before the hotfix: none.
        assert_eq!(r.start(8153, d17 + DAY), None);
        assert_eq!(r.start(2589, d17 + DAY), None);
        assert_eq!(r.start(13463, d17 - DAY), None);
        // Black Lotus: listed, though excepted from the herbs.
        assert_eq!(r.change(13468, d17 + DAY).unwrap().note.en, "bonus Black Lotus");
        // A region the first hotfix does not name.
        let kr = Regimes::resolve(&cal, Some("kr"), &items);
        assert_eq!(kr.start(274030, d17), None);
        assert_eq!(kr.start(8846, d17), Some(d17 + DAY));
        // Recent: while a window of a week still reaches back before it.
        assert!(r.recent(13463, d17 + 7 * DAY, 7 * DAY).is_some());
        assert!(r.recent(13463, d17 + 8 * DAY, 7 * DAY).is_none());
        assert_eq!(r.fresh(d17 + 2 * DAY, 7 * DAY).get(&274030), None, "the 11th's is a week old");
        assert_eq!(r.fresh(d17 + 2 * DAY, 7 * DAY).get(&13463), Some(&(d17 + DAY)));
    }

    #[test]
    fn the_note_says_the_day_of_the_hotfix_and_what_it_did() {
        let cal = calendar();
        let r = Regimes::resolve(&cal, None, &[herb(13463, "Trade Goods")]);
        let c = r.change(13463, 1_797_638_400).unwrap();
        assert_eq!(note_text("en", c), "New price level since 17 Dec (game update: twice the herbs per node)");
        assert_eq!(note_text("it", c), "Nuovo livello di prezzo dal 17 dic (aggiornamento del gioco: erbe raddoppiate per nodo)");
        assert_eq!(day_month("en", 0), "1 Jan");
        assert_eq!(day_month("it", day_number("2028-02-29").unwrap() * DAY + 5), "29 feb");
    }

    #[test]
    fn a_calendar_that_does_not_read_says_why() {
        let mut cal = calendar();
        cal.hotfixes[0].date = "2026-13-01".into();
        cal.hotfixes[1].regions.push("xx".into());
        assert_eq!(cal.problems().len(), 2);
    }
}
