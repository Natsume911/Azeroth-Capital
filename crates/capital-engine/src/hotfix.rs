//! The hotfixes that moved prices overnight (`data/hotfixes.json`, built
//! into the app) applied to a market: the price regime rule of
//! [`capital_core::hotfix`]. For an item a hotfix moved, the days before its
//! new level do not count toward its usual price, its references, its
//! week's figures or its forecast's pull; until enough days exist since,
//! it has none.

use std::collections::{HashMap, HashSet};
use std::sync::{Arc, OnceLock};

use capital_core::hotfix::{HotfixCalendar, Regimes};
use capital_core::item::ItemInfo;
use capital_core::market::MarketKey;
use capital_core::stats::{median_of_days, PricePoint};
use capital_core::{ItemId, Timestamp};
use capital_store::Store;

use crate::Result;

const BUILT_IN: &str = include_str!("../../../data/hotfixes.json");

/// The calendar built into this version (an empty one if it did not read:
/// a test keeps it reading).
pub fn calendar() -> &'static HotfixCalendar {
    static CALENDAR: OnceLock<HotfixCalendar> = OnceLock::new();
    CALENDAR.get_or_init(|| serde_json::from_str(BUILT_IN).unwrap_or(HotfixCalendar { version: capital_core::hotfix::CALENDAR_VERSION, hotfixes: Vec::new() }))
}

/// The changes of price level in `market`'s region, for the items of the
/// catalogue `items` (classes) and the ones the calendar lists.
pub(crate) fn regimes(items: &[ItemInfo], market: &MarketKey) -> Regimes {
    Regimes::resolve(calendar(), Some(market.region.as_str()), items)
}

/// [`regimes`] with the database's catalogue (kept while it stays as it
/// is).
pub(crate) fn regimes_of(db: &Store, market: &MarketKey) -> Result<Arc<Regimes>> {
    db.kept(&format!("regimes:{}", market.region.as_str()), || Ok(regimes(&db.items()?, market)))
}

/// The store's usual prices at `until` (the median of the week's days)
/// under the regime rule: an item whose new level started within the week
/// has the median of its days since, with the store's minimum of days, or
/// none. Also those items, with when their level started (for
/// `PriceBook::with_fresh`), and the items whose week a market reset moved
/// (for `PriceBook::with_unsettled`), an item with a new level by its days
/// since; and the usual units on sale (for `PriceBook::with_usual_units`),
/// under the same rule.
pub(crate) fn usual_prices(db: &Store, market: &MarketKey, until: Timestamp, regimes: &Regimes) -> Result<Usual> {
    let mut usual = (*db.usual_prices(market, until)?).clone();
    let mut unsettled = (*db.unsettled_items(market, until)?).clone();
    let mut units = (*db.usual_units(market, until)?).clone();
    let fresh = regimes.fresh(until, capital_store::USUAL_WINDOW_SECS);
    for (item, from) in &fresh {
        let rows = db.history(market, *item, *from)?;
        match capital_core::moves::usual_units(&crate::why::offers_before(&rows, until, *from)) {
            Some(u) => units.insert(*item, u),
            None => units.remove(item),
        };
        let points: Vec<PricePoint> = rows.iter().filter(|h| h.market_value > 0).map(|h| PricePoint { at: h.at, price: h.market_value }).collect();
        unsettled.remove(item);
        match median_of_days(&points, *from, until, capital_store::USUAL_MIN_DAYS) {
            Some(u) => {
                let before: Vec<i64> = points.iter().filter(|p| p.at.div_euclid(capital_core::DAY) < until.div_euclid(capital_core::DAY)).map(|p| p.price).collect();
                if !capital_core::dip::settled(&before, u) {
                    unsettled.insert(*item);
                }
                usual.insert(*item, u)
            }
            None => usual.remove(item),
        };
    }
    Ok(Usual { prices: usual, units, fresh, unsettled })
}

/// What a house's last week says of its items ([`usual_prices`]).
#[derive(Default)]
pub(crate) struct Usual {
    pub prices: HashMap<ItemId, i64>,
    pub units: HashMap<ItemId, f64>,
    pub fresh: HashMap<ItemId, Timestamp>,
    pub unsettled: HashSet<ItemId>,
}

/// The points of an item's history from the start of its price level at
/// `at` (all of them when no hotfix moved it): what its forecast and its
/// window's figures are worked out from.
pub(crate) fn since_level(regimes: &Regimes, item: ItemId, at: Timestamp, points: &[PricePoint]) -> Vec<PricePoint> {
    match regimes.start(item, at) {
        Some(start) => points.iter().copied().filter(|p| p.at >= start).collect(),
        None => points.to_vec(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use capital_core::DAY;

    /// `fixtures/parity.lua`'s `regime`: the price level after a hotfix, on
    /// the calendar built into the app, as the addon answers it
    /// (addon/tests/test_parity.lua, on the copy the addon ships).
    #[test]
    fn the_price_level_after_a_hotfix_is_the_addons() {
        use capital_core::hotfix::note_text;
        let file = capital_savedvars::lua::parse_file(include_str!("../../../fixtures/parity.lua")).unwrap();
        let parity = file.get("Parity").and_then(|v| v.as_table()).unwrap();
        let cases: Vec<_> = parity.get("regime").and_then(|v| v.as_table()).unwrap().entries.values().filter_map(|v| v.as_table()).cloned().collect();
        assert!(cases.len() >= 10);
        for c in &cases {
            let int = |k: &str| c.get(k).and_then(|v| v.as_i64());
            let item = int("item").unwrap() as ItemId;
            // The class as the engine's catalogue names it from the game's
            // numbers (the feed's and the addon's).
            let mut info = ItemInfo::named(item, "x");
            let (class, sub) = capital_core::item::class_names(int("class"), int("subclass"));
            info.class_name = class.map(str::to_string);
            info.subclass_name = sub.map(str::to_string);
            let regimes = Regimes::resolve(calendar(), c.get("region").and_then(|v| v.as_str()), std::iter::once(&info));
            let until = int("today").unwrap() * DAY + 12 * 3_600;
            let days = c.get("days").and_then(|v| v.as_table()).unwrap();
            let points: Vec<PricePoint> = (1..=days.len() as i64)
                .filter_map(|i| {
                    let d = days.get_index(i)?.as_table()?;
                    Some(PricePoint { at: d.get_index(1)?.as_i64()? * DAY + 3_600, price: d.get_index(2)?.as_i64()? })
                })
                .collect();
            assert_eq!(points.len(), days.len(), "{c:?}");
            assert_eq!(regimes.start(item, until), int("from").map(|d| d * DAY), "from: {c:?}");
            let usual = median_of_days(&points, regimes.since(item, until - capital_store::USUAL_WINDOW_SECS, until), until, capital_store::USUAL_MIN_DAYS);
            assert_eq!(usual, int("usual"), "usual: {c:?}");
            for lang in ["it", "en"] {
                let note = regimes.recent(item, until, capital_store::USUAL_WINDOW_SECS).map(|ch| note_text(lang, ch));
                assert_eq!(note.as_deref(), c.get(lang).and_then(|v| v.as_str()), "{lang}: {c:?}");
            }
        }
    }

    /// Two days after the herbs doubled (17 December 2026), Dreamfoil's
    /// week mixes the two levels and its feed's average paid is the old
    /// one: the app gives it no usual price, no reference and no forecast,
    /// and its page says why; a day later its three days have a median.
    #[test]
    fn a_hotfix_starts_an_items_price_level_again() {
        use capital_core::auctions::{MarketSnapshot, PriceQuote, SourceKind};
        use capital_store::HistoryRow;
        let e = crate::Engine::in_memory(std::sync::Arc::new(capital_sources::http::MockClient::new())).unwrap();
        let mut settings = e.settings().unwrap();
        settings.language = "en".into();
        e.save_settings(&settings).unwrap();
        let m = e.active_market().unwrap();
        let d17 = 1_797_465_600;
        let mut dreamfoil = ItemInfo::named(13463, "Dreamfoil");
        dreamfoil.class_name = Some("Tradeskill".into());
        dreamfoil.subclass_name = Some("Herb".into());
        e.db().upsert_items(&[dreamfoil, ItemInfo::named(12359, "Thorium Bar")], d17).unwrap();
        let row = |at, mv| HistoryRow { at, min_buyout: mv, market_value: mv, quantity: 500 };
        let mut rows = Vec::new();
        for d in -14..=3i64 {
            rows.push((13463, row(d17 + d * DAY + 3_600, if d >= 1 { 3_800 + 10 * d } else { 7_500 + 10 * d })));
            rows.push((12359, row(d17 + d * DAY + 3_600, 1_450)));
        }
        e.db().import_history(&m, SourceKind::Umbral, &rows).unwrap();
        let at = |now: Timestamp| {
            let quote = |item, price: i64| PriceQuote {
                item_id: item,
                variant: String::new(),
                min_buyout: price,
                market_value: price,
                median: price,
                quantity: 900,
                auctions: 40,
                sold_per_day: Some(300.0),
                change_24h: None,
                sale_rate: None,
                avg_sale: Some(price * 2),
                depth: Vec::new(),
            };
            let snap = MarketSnapshot { market: m.clone(), source: SourceKind::Umbral, taken_at: now, quotes: vec![quote(13463, 3_700), quote(12359, 1_450)] };
            e.db().insert_snapshot(&snap, now).unwrap();
            // The settings first: the database's lock is not re-entrant.
            let settings = e.settings().unwrap();
            let db = e.db();
            crate::analysis::book_for(&db, &settings, &m).unwrap().unwrap().1
        };
        let now = d17 + 2 * DAY + 12 * 3_600;
        let book = at(now);
        assert!(e.db().usual_prices(&m, now).unwrap().get(&13463).is_some(), "the store's week mixes the two levels");
        assert_eq!(book.usual(13463), None, "two days of the new level; the feed's average reaches back before it");
        assert_eq!(book.usual(12359), Some(1_450));
        let refs = crate::analysis::references(&e.db(), &m, now).unwrap();
        assert!(!refs.contains_key(&13463) && refs.contains_key(&12359));
        let d = e.item_detail(&m, 13463, now).unwrap();
        assert_eq!(d.price_level.as_deref(), Some("New price level since 17 Dec (game update: twice the herbs per node)"));
        assert!(d.forecast_7d.is_none() && d.history.len() >= 16, "the chart keeps every day; the forecast waits for the new level's");
        let thorium = e.item_detail(&m, 12359, now).unwrap();
        assert_eq!(thorium.price_level, None);
        assert!(thorium.forecast_7d.is_some());
        // A day later: three days of the new level, their median (the 19th
        // holds that day's snapshot too: 3 820 and 3 700, 3 760 the day).
        let later = now + DAY;
        assert_eq!(at(later).usual(13463), Some(3_810));
    }

    /// The calendar in the repository reads, every date and region is
    /// valid, and it moves the goods of the December hotfixes.
    #[test]
    fn the_built_in_calendar_reads() {
        let cal: HotfixCalendar = serde_json::from_str(BUILT_IN).expect("data/hotfixes.json reads");
        assert!(cal.problems().is_empty(), "{:?}", cal.problems());
        assert!(cal.hotfixes.len() >= 2);
        let mut dreamfoil = ItemInfo::named(13463, "Dreamfoil");
        dreamfoil.class_name = Some("Tradeskill".into());
        dreamfoil.subclass_name = Some("Herb".into());
        let mut wildvine = dreamfoil.clone();
        wildvine.id = 8153;
        let r = Regimes::resolve(&cal, Some("eu"), &[dreamfoil, wildvine]);
        let d19 = 1_797_638_400;
        assert_eq!(r.start(13463, d19), Some(d19 - capital_core::DAY), "from 18 December");
        assert_eq!(r.start(13468, d19), Some(d19 - capital_core::DAY), "Black Lotus, listed");
        assert_eq!(r.start(13510, d19), Some(d19 - capital_core::DAY), "Flask of the Titans, made from the herbs");
        assert_eq!(r.start(274030, d19), Some(1_797_033_600), "Malleable Essence of Nature, from 12 December");
        assert_eq!(r.start(8153, d19), None, "Wildvine comes from creatures");
    }
}
