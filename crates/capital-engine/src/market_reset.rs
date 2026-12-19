//! Market resets at a house ([`capital_core::anomaly`]): an item whose whole
//! offer was bought out and listed again far above its usual price, said
//! on the item's page with whether the new price sells.
//!
//! When the wall was first seen comes from the house's history (the last
//! scan that still had the old market, and the one after it). Whether the
//! new price sells comes from the app's own scans of the official feed
//! (Battle.net linked): at each one, the units bought at the new level of
//! every item whose book is a wall ([`capital_core::velocity::sales_at_prices`])
//! are noted with the seconds the pair of scans covers. Without own scans a
//! reset stays *asked only*: nothing says anyone buys at the new price.

use std::collections::{BTreeMap, HashMap};

use serde::{Deserialize, Serialize};

use capital_core::anomaly::{self, Reset, Seen};
use capital_core::auctions::PriceLevel;
use capital_core::ledger::EntryKind;
use capital_core::market::MarketKey;
use capital_core::velocity::RawAuction;
use capital_core::{Copper, ItemId, Timestamp, DAY};
use capital_store::Store;

use crate::{Engine, Result, Settings};
use crate::i18n::trf;

/// Days of history read for when the wall appeared: the week a wall is
/// said, and the two days before it.
const HISTORY_DAYS: i64 = 9;

/// Setting: the units bought at the new level of the walls of a house,
/// pair of scans by pair of scans, as JSON.
fn sold_key(market: &MarketKey) -> String {
    format!("anomaly.walls:{}", market.id())
}

/// By item, each pair of scans its wall was seen through: when the pair
/// ended, its seconds and the units bought at the new level.
type WallSales = BTreeMap<ItemId, Vec<(Timestamp, i64, u64)>>;

fn wall_sales(db: &Store, market: &MarketKey) -> Result<WallSales> {
    Ok(db.setting(&sold_key(market))?.and_then(|v| serde_json::from_str(&v).ok()).unwrap_or_default())
}

/// A market reset as the item's page says it.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct MarketResetView {
    pub reset: Reset,
    /// The line, in the app's language: «Mercato ripreso: tutta l'offerta
    /// da 19s 11c, di solito 29c. Nessuna vendita vista al nuovo prezzo.»
    pub text: String,
    /// What the player's own sales of the item realised, when there were
    /// some: «Le tue vendite: 87 a 42c nette l'una.»
    pub own_sales: Option<String>,
}

/// Notes the units bought at the new level of each wall of a scan of the
/// official feed, against the scan before (`elapsed` seconds earlier). Pairs
/// longer than 12 hours tell nothing; notes older than a week and a day go.
pub(crate) fn note_wall_sales(db: &Store, market: &MarketKey, previous: &[RawAuction], current: &[RawAuction], taken_at: Timestamp, elapsed: i64) -> Result<()> {
    if elapsed <= 0 || elapsed >= 12 * 3_600 || previous.is_empty() {
        return Ok(());
    }
    // The store's usual prices; an item a hotfix moved lately is never a
    // reset, so its usual price since is not needed.
    let fresh = crate::hotfix::regimes_of(db, market)?.fresh(taken_at, capital_store::USUAL_WINDOW_SECS);
    let usual = db.usual_prices(market, taken_at)?;
    // The books of the scan: levels by item, and whether it sells in stacks.
    let mut books: HashMap<ItemId, (BTreeMap<Copper, u64>, bool)> = HashMap::new();
    for a in current.iter().filter(|a| a.variant.is_empty() && a.unit_price > 0 && a.quantity > 0) {
        if !usual.contains_key(&a.item_id) || fresh.contains_key(&a.item_id) {
            continue;
        }
        let b = books.entry(a.item_id).or_default();
        *b.0.entry(a.unit_price).or_insert(0) += a.quantity;
        b.1 |= a.quantity > 1;
    }
    let sold = capital_core::velocity::sales_at_prices(previous, current, elapsed);
    let mut notes = wall_sales(db, market)?;
    let before = notes.clone();
    for (item, (book, stacked)) in &books {
        let Some(&u) = usual.get(item) else { continue };
        let levels: Vec<PriceLevel> = book.iter().map(|(&price, &quantity)| PriceLevel { price, quantity }).collect();
        let total = levels.iter().map(|l| l.quantity).sum();
        if anomaly::wall(u, &levels, total, Some(*stacked)).is_none() {
            continue;
        }
        let at_wall: u64 = sold.get(item).map_or(0, |v| v.iter().filter(|(p, _)| *p as f64 >= anomaly::RESET_RATIO * u as f64).map(|(_, n)| n).sum());
        notes.entry(*item).or_default().push((taken_at, elapsed, at_wall));
    }
    let oldest = taken_at - anomaly::OLD_SECS - DAY;
    notes.retain(|_, v| {
        v.retain(|(at, _, _)| *at >= oldest);
        !v.is_empty()
    });
    if notes != before {
        db.set_setting(&sold_key(market), &serde_json::to_string(&notes).unwrap_or_default())?;
    }
    Ok(())
}

impl Engine {
    /// Whether an item's market at a house was reset ([`capital_core::anomaly`]),
    /// on the latest snapshot: its book (the levels kept, else the cheapest
    /// price and the units), its usual price from the history (none for an
    /// item a hotfix moved lately), when the wall appeared, the units seen
    /// bought at the new level since. `None` when it was not.
    pub(crate) fn market_reset(&self, settings: &Settings, market: &MarketKey, item: &capital_core::item::ItemInfo) -> Result<Option<MarketResetView>> {
        let db = self.db();
        let Some(snapshot) = db.latest_snapshot(market)? else { return Ok(None) };
        let Some(q) = snapshot.quotes.iter().find(|q| q.item_id == item.id && q.is_base()) else { return Ok(None) };
        let regimes = capital_core::hotfix::Regimes::resolve(crate::hotfix::calendar(), Some(market.region.as_str()), std::iter::once(item));
        let now = snapshot.taken_at;
        // A hotfix moved its level lately: never a reset (its usual price
        // since is not needed).
        let moved = regimes.fresh(now, capital_store::USUAL_WINDOW_SECS).contains_key(&item.id);
        let usual = if moved { None } else { db.usual_prices(market, now)?.get(&item.id).copied() };
        let levels = if q.depth.is_empty() { vec![PriceLevel { price: q.min_buyout, quantity: q.quantity }] } else { q.depth.clone() };
        let commodity = item.max_stack.map(|s| s > 1);
        // Cheap first: no wall, no history read.
        if usual.map_or(true, |u| anomaly::wall(u, &levels, q.quantity, commodity).is_none()) {
            return Ok(None);
        }
        let points: Vec<(Timestamp, Copper)> = db.history(market, item.id, now - HISTORY_DAYS * DAY)?.iter().filter(|h| h.at <= now).map(|h| (h.at, h.market_value)).collect();
        let (normal_at, since) = usual.map_or((None, None), |u| anomaly::history_seen(&points, u));
        let from = since.unwrap_or(now);
        let (sold, secs) = wall_sales(&db, market)?.get(&item.id).map_or((0, 0), |v| {
            v.iter().filter(|(at, _, _)| *at > from && *at <= now).fold((0, 0), |(n, s), (_, secs, units)| (n + units, s + secs))
        });
        let seen = Seen { now, normal_at, since, sold, secs };
        let Some(reset) = anomaly::reset(usual, moved, &levels, q.quantity, commodity, &seen) else { return Ok(None) };
        // What the player's own sales of it realised, after the cut.
        let (units, net) = db
            .ledger(0, now.max(crate::analysis::wall_clock()))?
            .iter()
            .filter(|e| e.kind == EntryKind::Sale && e.item_id == Some(item.id) && e.quantity > 0)
            .fold((0u64, 0i64), |(n, a), e| (n + e.quantity, a + e.amount));
        let own_sales = (units > 0 && net > 0).then(|| {
            let each = crate::analysis::coins(&settings.language, (net as f64 / units as f64).round() as Copper);
            trf(settings, "Le tue vendite: {units} a {net} nette l'una.", "Your own sales: {units} at {net} net each.", &[("units", &units), ("net", &each)])
        });
        Ok(Some(MarketResetView { text: reset_text(settings, &reset), reset, own_sales }))
    }
}

/// The reset in one line (`anomaly::text` in the settings' language):
/// «Mercato ripreso: tutta l'offerta da 19s 11c, di solito 29c. Nessuna
/// vendita vista al nuovo prezzo.»; with sales «… Venduti 24 al nuovo
/// prezzo in 6 h.»
fn reset_text(settings: &Settings, r: &Reset) -> String {
    let coins = |c: Copper| crate::analysis::coins(&settings.language, c);
    let head = trf(settings, "Mercato ripreso: tutta l'offerta da {wall}, di solito {usual}.", "Market reset: the whole offer from {wall}, usually {usual}.", &[("wall", &coins(r.wall)), ("usual", &coins(r.usual))]);
    let tail = match r.state {
        anomaly::ResetState::Asked => crate::analysis::tr(settings, "Nessuna vendita vista al nuovo prezzo.", "No sale seen at the new price."),
        anomaly::ResetState::Selling => {
            let hours = ((r.secs as f64 / 3_600.0 + 0.5).floor() as i64).max(1);
            let span = if hours < 48 {
                format!("{hours} h")
            } else {
                let days = (r.secs as f64 / DAY as f64 + 0.5).floor() as i64;
                trf(settings, "{days} giorni", "{days} days", &[("days", &days)])
            };
            trf(settings, "Venduti {sold} al nuovo prezzo in {span}.", "{sold} sold at the new price in {span}.", &[("sold", &r.sold), ("span", &span)])
        }
    };
    format!("{head} {tail}")
}

#[cfg(test)]
mod tests {
    use super::*;
    use capital_core::auctions::{aggregate, Listing, MarketSnapshot, SourceKind};
    use capital_core::item::ItemInfo;
    use capital_core::ledger::LedgerEntry;
    use capital_core::velocity::TimeLeft;
    use capital_store::HistoryRow;

    const FIRE_OIL: ItemId = 6371;

    fn auction(id: u64, quantity: u64, unit_price: Copper) -> RawAuction {
        RawAuction { id, item_id: FIRE_OIL, variant: String::new(), quantity, unit_price, time_left: TimeLeft::VeryLong }
    }

    /// A scan of the official feed of the house, as a refresh takes it in.
    fn scan(e: &Engine, m: &MarketKey, at: Timestamp, raw: Vec<RawAuction>) {
        let listings: Vec<Listing> = raw.iter().map(|a| Listing { item_id: a.item_id, variant: String::new(), quantity: a.quantity, unit_buyout: a.unit_price }).collect();
        let snapshot = MarketSnapshot { market: m.clone(), source: SourceKind::Blizzard, taken_at: at, quotes: aggregate(&listings) };
        let fetched = capital_sources::FetchedMarket { snapshot, items: Vec::new(), raw: Some(raw), validators: Vec::new(), suffixes: Vec::new() };
        e.ingest_fetch(m, fetched, at).unwrap();
    }

    /// Fire Oil at eu-rp-alliance, 19 December 2026: 29c all week, the cheap
    /// units bought out within an hour, the whole book listed again from
    /// 18s 11c; then 24 of them bought at the new price.
    #[test]
    fn fire_oil_reset_asked_then_selling() {
        let e = Engine::in_memory(std::sync::Arc::new(capital_sources::http::MockClient::new())).unwrap();
        let mut settings = e.settings().unwrap();
        settings.language = "en".into();
        e.save_settings(&settings).unwrap();
        let m = e.active_market().unwrap();
        let t0 = 20_806 * DAY + 120;
        let mut oil = ItemInfo::named(FIRE_OIL, "Fire Oil");
        oil.max_stack = Some(20);
        e.db().upsert_items(&[oil], t0).unwrap();
        let rows: Vec<(ItemId, HistoryRow)> = (1..=6).map(|d| (FIRE_OIL, HistoryRow { at: t0 - d * DAY, min_buyout: 27, market_value: 29, quantity: 360 })).collect();
        e.db().import_history(&m, SourceKind::Umbral, &rows).unwrap();

        // Midnight: 237 at 29c.
        scan(&e, &m, t0, vec![auction(1, 200, 29), auction(2, 37, 29)]);
        assert!(e.item_detail(&m, FIRE_OIL, t0).unwrap().market_reset.is_none(), "the usual market");
        // An hour later: all of it bought, the whole book from 18s 11c.
        let wall = vec![auction(10, 80, 1_811), auction(11, 24, 1_811), auction(12, 8, 1_811), auction(13, 187, 1_911), auction(14, 30, 1_999), auction(15, 56, 2_000)];
        let t1 = t0 + 3_600;
        scan(&e, &m, t1, wall.clone());
        let d = e.item_detail(&m, FIRE_OIL, t1).unwrap();
        let r = d.market_reset.expect("a market reset");
        assert_eq!((r.reset.state, r.reset.wall, r.reset.usual, r.reset.units, r.reset.since), (anomaly::ResetState::Asked, 1_811, 29, 385, t1));
        assert_eq!(r.text, "Market reset: the whole offer from 18s 11c, usually 29c. No sale seen at the new price.");
        assert_eq!(r.own_sales, None);
        // Then 24 bought at 18s 11c: it sells, 6 at a time at most.
        let t2 = t1 + 3_600;
        let rest: Vec<RawAuction> = wall.iter().filter(|a| a.id != 11).cloned().collect();
        scan(&e, &m, t2, rest);
        e.db()
            .insert_ledger(&[LedgerEntry {
                id: "sold".into(),
                at: t0 - 30 * DAY,
                character_id: "c".into(),
                kind: EntryKind::Sale,
                item_id: Some(FIRE_OIL),
                item_name: "Fire Oil".into(),
                quantity: 87,
                amount: 87 * 42,
                fee: 0,
                counterparty: None,
                note: None,
            }])
            .unwrap();
        let r = e.item_detail(&m, FIRE_OIL, t2).unwrap().market_reset.expect("still a reset");
        assert_eq!((r.reset.state, r.reset.sold, r.reset.secs, r.reset.cap, r.reset.since), (anomaly::ResetState::Selling, 24, 3_600, 6, t1));
        assert_eq!(r.text, "Market reset: the whole offer from 18s 11c, usually 29c. 24 sold at the new price in 1 h.");
        assert_eq!(r.own_sales.as_deref(), Some("Your own sales: 87 at 42c net each."));
        // The line of a plan on it keeps its sign of doubt: today's price
        // over twice the usual one.
        let settings = e.settings().unwrap();
        let book = crate::analysis::book_for(&e.db(), &settings, &m).unwrap().unwrap().1;
        assert!(capital_core::doubt::signs(&book, "sell", FIRE_OIL, 6, 0, 10_000).contains(&capital_core::doubt::SPIKE));
        // The cheap market back: no reset.
        scan(&e, &m, t2 + 3_600, vec![auction(20, 300, 30)]);
        assert!(e.item_detail(&m, FIRE_OIL, t2 + 3_600).unwrap().market_reset.is_none());
    }
}
