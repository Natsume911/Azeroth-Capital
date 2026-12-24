//! Sales and hourly prices measured per house by auctionhouse.tk.gg
//! ([`capital_sources::tk`]), beside the price feed: Umbral stays the price
//! source the tables of the ranges are measured on; this adds what that
//! feed cannot give without the player's Battle.net keys.
//!
//! * **Every hour** (at most once an hour per house, the versioned URL):
//!   the overview of the house. Its last 24 hours of units sold go into
//!   the sales (source `tk`), each hour once; its hourly cheapest asks fill
//!   the hours of the history that have no point (never over one, and not
//!   the last two hours, which the price feed covers). The sales a day of
//!   the house's items are then measured here ([`Engine::sales_origin`]),
//!   ahead of the region's estimate.
//! * **Once per item** that matters (the products and materials of the
//!   crafts the market's characters know, the stock for the reset, the
//!   items the events watch, the most traded consumables; [`MAX_ITEMS`] at
//!   most): 720 hours of hourly asks and the daily candles, one item at a
//!   time, [`capital_sources::tk::ITEM_GAP`] apart, [`ITEMS_PER_ROUND`] a
//!   refresh and [`ITEMS_PER_DAY`] a day at most. Then only the daily
//!   candles, and only when the overviews missed hours (the app was off
//!   for more than a day).
//!
//! Retention: the hourly data derives from Blizzard's, like the scans: 30
//! days. The daily candles follow the history setting, like the price
//! feed's daily history. Turning the source off forgets all of it.

use std::collections::HashSet;
use std::sync::Mutex;
use std::time::{Duration, Instant};

use serde::{Deserialize, Serialize};

use capital_core::market::MarketKey;
use capital_core::{ItemId, Timestamp, DAY};
use capital_sources::tk::{self, hour_of, ItemHistory, Overview, Tk};
use capital_sources::SourceError;
use capital_store::{FetchLog, HistoryRow, TkItemState, TK_DAILY_SOURCE, TK_SOURCE};

use crate::analysis::{book_for, known_in_market, merged_recipes};
use crate::{Engine, Result, Settings};
use crate::i18n::trf;

/// The fetch log's source.
pub const TK_LOG: &str = "tk";
/// An overview of a house at most this often (the site's fair use).
const OVERVIEW_EVERY: Timestamp = 3_600;
/// The site had no newer snapshot: look again after this.
const NOT_NEWER_WAIT: Timestamp = 15 * 60;
/// After an error, wait this long.
const FAILURE_WAIT: Timestamp = 15 * 60;
/// The list of houses is reused this long by the houses of a refresh.
const MARKETS_FRESH: Timestamp = 10 * 60;
/// Item histories a refresh asks for at most (one at a time, spaced).
pub const ITEMS_PER_ROUND: usize = 12;
/// Item histories a day at most, every house together.
pub const ITEMS_PER_DAY: u32 = 300;
/// Items of a house whose history is downloaded at most.
pub const MAX_ITEMS: usize = 300;
/// The most profitable crafts whose product and materials are downloaded.
const PLAN_CRAFTS: usize = 40;
/// Hours of an overview's own: the hours before this many are left to the
/// price feed (its latest snapshot covers them).
const FEED_HOURS: Timestamp = 2 * 3_600;
/// Hours a house's sales measured here need before they replace the
/// region's estimate (an overview brings 23 or 24), and the house's own
/// scans (observed first: [`capital_store::OBSERVED_MIN_SECONDS`]).
pub const MEASURED_MIN_HOURS: f64 = 20.0;
/// The overviews missed more than this: the daily candles are due again.
const GAP: Timestamp = 25 * 3_600;

/// Setting: the snapshot of the house last read (seconds).
fn at_key(market: &MarketKey) -> String {
    format!("tk.at:{}", market.id())
}
/// Setting: the list of houses and their snapshots, with when it was read.
const MARKETS_KEY: &str = "tk.markets";
/// Setting: the items whose sales are estimates only (non-commodities).
const ESTIMATES_KEY: &str = "tk.estimates";
/// Setting: where the units on sale stood at the house's latest overview
/// (`{at, items: [[id, ask, units within 5 % of it, units listed], …]}`),
/// for the items that sold in its 24 hours.
fn near_key(market: &MarketKey) -> String {
    format!("{NEAR_PREFIX}{}", market.id())
}
pub(crate) const NEAR_PREFIX: &str = "tk.near:";
/// The overview's band of the ask counts for a price book this close to
/// it; older, every unit listed counts as before.
const NEAR_FRESH: Timestamp = 3 * 3_600;

/// Where the units on sale stood at the house's latest overview, when it is
/// within [`NEAR_FRESH`] of `at` (the price book's snapshot).
pub(crate) fn near_ask(db: &capital_store::Store, market: &MarketKey, at: Timestamp) -> Result<std::collections::HashMap<ItemId, capital_core::pricing::NearAsk>> {
    #[derive(Deserialize)]
    struct Stored {
        at: Timestamp,
        items: Vec<(ItemId, i64, u64, u64)>,
    }
    let Some(stored) = db.setting(&near_key(market))?.and_then(|v| serde_json::from_str::<Stored>(&v).ok()) else { return Ok(Default::default()) };
    if (stored.at - at).abs() > NEAR_FRESH {
        return Ok(Default::default());
    }
    Ok(stored.items.into_iter().filter(|(_, ask, _, _)| *ask > 0).map(|(id, ask, near, listed)| (id, capital_core::pricing::NearAsk { ask, near, listed })).collect())
}
/// Setting: item histories asked today (`day,count`).
const DAY_COUNT_KEY: &str = "tk.items.day";

/// The time between two item histories in this process.
fn gap() -> Duration {
    if cfg!(test) {
        Duration::ZERO
    } else {
        tk::ITEM_GAP
    }
}

static LAST_ITEM: Mutex<Option<Instant>> = Mutex::new(None);

/// Waits until the previous item history of this process is
/// [`capital_sources::tk::ITEM_GAP`] old: one at a time, spaced.
pub fn pace() {
    let mut last = LAST_ITEM.lock().unwrap_or_else(|p| p.into_inner());
    if let Some(at) = *last {
        let wait = gap().saturating_sub(at.elapsed());
        if !wait.is_zero() {
            std::thread::sleep(wait);
        }
    }
    *last = Some(Instant::now());
}

/// What an overview added.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct TkRefresh {
    pub market: String,
    pub taken_at: Timestamp,
    /// Hours of sales observed, the rows of sales written, the hours of
    /// prices added to the history's gaps.
    pub hours: u32,
    pub sales_rows: u32,
    pub prices_added: u32,
    pub items: u32,
}

/// Where the sales a day of a house come from, for the words beside them.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct SalesOrigin {
    /// `tk` (observed here by auctionhouse.tk.gg), `blizzard` (inferred
    /// from the house's own scans) or empty (the region's estimate).
    pub source: String,
    pub hours: f64,
    /// The items whose figure is the player's own sales here (a floor
    /// above the source's), with the units of the week
    /// ([`crate::refresh::own_sales_floor`]).
    pub own: std::collections::HashMap<ItemId, u64>,
}

impl SalesOrigin {
    pub fn measured(&self) -> bool {
        match self.source.as_str() {
            TK_SOURCE => self.hours >= MEASURED_MIN_HOURS,
            "" => false,
            _ => self.hours >= crate::addon_data::OWN_SALES_HOURS,
        }
    }

    pub fn by_tk(&self) -> bool {
        self.source == TK_SOURCE && self.measured()
    }

    /// Sales inferred from two scans of the house (not observed).
    pub fn inferred(&self) -> bool {
        self.measured() && !self.by_tk()
    }

    /// What the addon is told the figures rest on: `observed` (measured by
    /// auctionhouse.tk.gg), `inferred` (the house's own scans), `regional`
    /// (the region's estimate).
    pub fn basis(&self) -> &'static str {
        if self.by_tk() {
            "observed"
        } else if self.measured() {
            "inferred"
        } else {
            "regional"
        }
    }
}

/// "24 h", "3 days": the time the sales were measured over.
fn window(settings: &Settings, hours: f64) -> String {
    if hours < 36.0 {
        "24 h".to_string()
    } else {
        let d = (hours / 24.0).round().max(2.0);
        trf(settings, "{d} giorni", "{d} days", &[("d", &format!("{d:.0}"))])
    }
}

/// The words of the sales a day measured by the site, for an item
/// (`estimate_only`: a non-commodity, whose sales are estimates).
pub fn tk_words(settings: &Settings, hours: f64, estimate_only: bool) -> String {
    let w = window(settings, hours);
    if estimate_only {
        trf(settings, "vendite: stimate qui da auctionhouse.tk.gg, {w} (stima)", "sales: estimated here by auctionhouse.tk.gg, {w} (estimate)", &[("w", &w)])
    } else {
        trf(settings, "vendite: misurate qui da auctionhouse.tk.gg, {w}, almeno", "sales: measured here by auctionhouse.tk.gg, {w}, at least", &[("w", &w)])
    }
}

/// Refuses a snapshot dated in the future: its hours would count in every
/// "last seven days", and no honest one after it would be newer.
fn not_ahead(taken_at: Timestamp, now: Timestamp) -> Result<()> {
    if taken_at > now.saturating_add(capital_store::MAX_CLOCK_AHEAD) {
        return Err(crate::EngineError::Invalid(format!("auctionhouse.tk.gg: sales dated {} s in the future", taken_at.saturating_sub(now))));
    }
    Ok(())
}

impl Engine {
    /// Where the sales a day of `market` come from now.
    pub fn sales_origin(&self, market: &MarketKey, now: Timestamp) -> Result<SalesOrigin> {
        let db = self.db();
        let own = db.setting(&crate::refresh::own_sales_key(market))?.and_then(|v| serde_json::from_str(&v).ok()).unwrap_or_default();
        // (Every page and every bargain asks: kept for the minute.)
        let seen = db.kept(&format!("sold:{}:{}", market.id(), now.div_euclid(60)), || db.sales_observed(market, now - 7 * DAY))?;
        Ok(match &*seen {
            Some(o) => SalesOrigin { source: o.source.clone(), hours: o.seconds as f64 / 3_600.0, own },
            None => SalesOrigin { own, ..SalesOrigin::default() },
        })
    }

    /// Whether the site counts an item's sales as estimates only.
    pub fn tk_estimate_only(&self, item: ItemId) -> Result<bool> {
        Ok(self.estimate_only_items()?.contains(&item))
    }

    /// Every item the site counts as estimates only (non-commodities).
    pub fn tk_estimate_items(&self) -> Result<Vec<ItemId>> {
        Ok(self.db().setting(ESTIMATES_KEY)?.and_then(|v| serde_json::from_str::<Vec<ItemId>>(&v).ok()).unwrap_or_default())
    }

    fn estimate_only_items(&self) -> Result<HashSet<ItemId>> {
        Ok(self.db().setting(ESTIMATES_KEY)?.and_then(|v| serde_json::from_str::<Vec<ItemId>>(&v).ok()).unwrap_or_default().into_iter().collect())
    }

    /// The snapshot the site holds of a house, from its list of houses
    /// (read again when older than ten minutes).
    fn tk_snapshot(&self, key: &str, now: Timestamp) -> Result<Option<Timestamp>> {
        #[derive(Serialize, Deserialize, Default)]
        struct Kept {
            at: Timestamp,
            houses: Vec<(String, Option<Timestamp>)>,
        }
        let kept: Option<Kept> = self.db().setting(MARKETS_KEY)?.and_then(|v| serde_json::from_str(&v).ok());
        let kept = match kept.filter(|k| k.at <= now && now - k.at < MARKETS_FRESH) {
            Some(k) => k,
            None => {
                let houses = Tk::new(self.http.as_ref()).fetch_markets()?;
                let k = Kept { at: now, houses: houses.into_iter().map(|h| (h.key, h.snapshot)).collect() };
                self.db().set_setting(MARKETS_KEY, &serde_json::to_string(&k).unwrap_or_default())?;
                k
            }
        };
        Ok(kept.houses.into_iter().find(|(k, _)| k == key).and_then(|(_, s)| s))
    }

    /// Reads the overview of `market` from auctionhouse.tk.gg when the site
    /// has a newer snapshot, at most once an hour (best effort beside the
    /// price feed). `None`: off, not a house the site knows, too soon, or
    /// nothing newer.
    pub fn refresh_tk(&self, market: &MarketKey, now: Timestamp) -> Result<Option<TkRefresh>> {
        let settings = self.settings()?;
        if !settings.tk_sales {
            return Ok(None);
        }
        let Some(key) = tk::market_key(market, &settings.house_map) else { return Ok(None) };
        let log = self.db().fetch_log(TK_LOG, &key)?;
        let wait = match (&log.last_error, log.last_success == log.last_attempt) {
            (Some(_), _) => FAILURE_WAIT,
            (None, true) => OVERVIEW_EVERY,
            (None, false) => NOT_NEWER_WAIT,
        };
        if crate::refresh::too_soon(log.last_attempt, wait, now) {
            return Ok(None);
        }
        let result = (|| -> Result<Option<TkRefresh>> {
            let Some(snapshot) = self.tk_snapshot(&key, now)? else { return Ok(None) };
            not_ahead(snapshot, now)?;
            // (One kept from the future, by a version that did not check,
            // would be the latest for ever.)
            let last = self.db().setting(&at_key(market))?.and_then(|v| v.parse::<Timestamp>().ok()).filter(|l| not_ahead(*l, now).is_ok());
            if last.is_some_and(|l| snapshot <= l) {
                return Ok(None);
            }
            let overview = Tk::new(self.http.as_ref()).fetch_overview(&key, Some(snapshot))?;
            self.ingest_tk_overview(market, &overview, now).map(Some)
        })();
        let db = self.db();
        match &result {
            Ok(r) => db.put_fetch_log(TK_LOG, &key, &FetchLog { last_attempt: Some(now), last_success: if r.is_some() { Some(now) } else { log.last_success }, ..Default::default() })?,
            Err(e) => db.put_fetch_log(TK_LOG, &key, &FetchLog { last_attempt: Some(now), last_error: Some(e.to_string()), ..log })?,
        }
        result
    }

    /// What an overview does to the database: its hours of sales (each
    /// hour once, by its start), the hours of prices the history lacks
    /// (not the last two: the price feed's), the items whose sales are
    /// estimates; the daily candles due again after a gap.
    pub fn ingest_tk_overview(&self, market: &MarketKey, overview: &Overview, now: Timestamp) -> Result<TkRefresh> {
        not_ahead(overview.taken_at, now)?;
        let slots = overview.compared_slots();
        let hours: Vec<Timestamp> = slots.iter().map(|i| overview.slot_hour(*i)).collect();
        let feed_from = hour_of(overview.taken_at.min(now)) - FEED_HOURS + 3_600;
        let mut sales = Vec::new();
        let mut prices = Vec::new();
        let mut estimates = Vec::new();
        // Where the units on sale stand, for the items that sell.
        let mut near: Vec<(ItemId, i64, u64, u64)> = Vec::new();
        for it in &overview.items {
            if it.estimate_only {
                estimates.push(it.id);
            }
            if let (Some(ask), Some(n)) = (it.ask.filter(|a| *a > 0), it.near) {
                if it.sold_24h.unwrap_or(0) > 0 && !it.estimate_only {
                    near.push((it.id, ask, n, it.listed.max(n)));
                }
            }
            let paid = it.price_paid().unwrap_or(0);
            for i in &slots {
                if let Some(n) = it.sold.get(*i).copied().flatten().filter(|n| *n > 0) {
                    sales.push((it.id, overview.slot_hour(*i), n, paid.saturating_mul(n as i64)));
                }
            }
            for (i, ask) in it.asks.iter().enumerate() {
                let at = overview.slot_hour(i);
                if let Some(ask) = ask.filter(|_| at < feed_from) {
                    let quantity = if i + 1 == tk::OVERVIEW_HOURS { it.listed } else { it.avg_listed.unwrap_or(it.listed) };
                    prices.push((it.id, HistoryRow { at, min_buyout: ask, market_value: ask, quantity }));
                }
            }
        }
        let mut db = self.db();
        let previous = db.setting(&at_key(market))?.and_then(|v| v.parse::<Timestamp>().ok());
        db.forget_sales_after(market, TK_SOURCE, overview.taken_at)?;
        let sales_rows = db.record_hourly_sales(market, TK_SOURCE, &hours, &sales)? - hours.len();
        let prices_added = db.fill_history(market, TK_SOURCE, &prices, 3_600)?;
        if previous.is_some_and(|p| overview.taken_at - p > GAP) {
            db.mark_tk_daily_due(market)?;
        }
        db.set_setting(&at_key(market), &overview.taken_at.to_string())?;
        db.set_setting(&near_key(market), &serde_json::json!({ "at": overview.taken_at, "items": near }).to_string())?;
        drop(db);
        if !estimates.is_empty() {
            let mut known = self.estimate_only_items()?;
            let before = known.len();
            known.extend(estimates);
            if known.len() != before {
                let mut v: Vec<ItemId> = known.into_iter().collect();
                v.sort_unstable();
                self.db().set_setting(ESTIMATES_KEY, &serde_json::to_string(&v).unwrap_or_default())?;
            }
        }
        Ok(TkRefresh {
            market: market.id(),
            taken_at: overview.taken_at,
            hours: hours.len() as u32,
            sales_rows: sales_rows as u32,
            prices_added: prices_added as u32,
            items: overview.items.len() as u32,
        })
    }

    /// What one item's history does to the database: its hourly asks in
    /// the gaps of the history (not the last two hours), its daily candles
    /// (and a point for a day with none), what was downloaded.
    pub fn ingest_tk_item(&self, market: &MarketKey, history: &ItemHistory, full: bool, now: Timestamp) -> Result<usize> {
        let feed_from = hour_of(now) - FEED_HOURS + 3_600;
        let id = history.item_id;
        let hours: Vec<(ItemId, HistoryRow)> = history
            .hours
            .iter()
            .filter(|h| h.at < feed_from)
            .filter_map(|h| Some((id, HistoryRow { at: hour_of(h.at), min_buyout: h.ask?, market_value: h.ask?, quantity: h.listed.unwrap_or(0) })))
            .collect();
        // A day's close stands at its last hour: a day with no point at all
        // (before the hours kept) gets it.
        let days: Vec<(ItemId, HistoryRow)> = history
            .daily
            .iter()
            .filter(|d| d.day + DAY <= hour_of(now))
            .filter_map(|d| Some((id, HistoryRow { at: d.day + DAY - 3_600, min_buyout: d.close?, market_value: d.close?, quantity: d.listed.unwrap_or(0) })))
            .collect();
        let mut db = self.db();
        let mut n = if full { db.fill_history(market, TK_SOURCE, &hours, 3_600)? } else { 0 };
        n += db.fill_history(market, TK_DAILY_SOURCE, &days, DAY)?;
        // (A day not begun would stay the latest candle.)
        let daily: Vec<_> = history.daily.iter().filter(|d| d.day <= now).copied().collect();
        db.put_tk_daily(market, id, &daily)?;
        let before = db.tk_items(market)?.get(&id).copied().unwrap_or_default();
        db.set_tk_item(market, id, &TkItemState { history_at: if full { Some(now) } else { before.history_at }, daily_at: Some(now), daily_due: false })?;
        Ok(n)
    }

    /// The items of a house whose history is worth downloading, the most
    /// useful first: the products and materials of the most profitable
    /// crafts the market's characters know, the stock for the reset (their
    /// consumables), the items the events around now watch, then the most
    /// traded consumables (the weekly rhythm's group). [`MAX_ITEMS`] at
    /// most.
    pub fn tk_wanted(&self, market: &MarketKey, now: Timestamp) -> Result<Vec<ItemId>> {
        let settings = self.settings()?;
        let db = self.db();
        let Some((_, book)) = book_for(&db, &settings, market)? else { return Ok(Vec::new()) };
        let characters = db.characters()?;
        let recipes = merged_recipes(&db)?;
        drop(db);
        let known = known_in_market(&characters, market);
        let mut out: Vec<ItemId> = Vec::new();
        let mut seen = HashSet::new();
        let mut push = |id: ItemId, out: &mut Vec<ItemId>| {
            if id > 0 && book.quote(id).is_some() && seen.insert(id) {
                out.push(id);
            }
        };
        let is_consumable = |id: ItemId| book.item(id).and_then(|i| i.class_name.as_deref()).is_some_and(|c| crate::reset_stock::CLASSES.iter().any(|k| c.eq_ignore_ascii_case(k)));
        let mut evaluations: Vec<_> = capital_core::crafting::evaluate_all(&book, &recipes, &known, &settings.crafting).into_iter().filter(|e| e.known && e.complete).collect();
        evaluations.sort_by_key(|e| std::cmp::Reverse(e.profit));
        for e in evaluations.iter().filter(|e| e.today_profit > 0).take(PLAN_CRAFTS) {
            push(e.product_id, &mut out);
            for r in &e.reagents {
                push(r.item_id, &mut out);
            }
        }
        for e in evaluations.iter().filter(|e| is_consumable(e.product_id)) {
            push(e.product_id, &mut out);
        }
        // The items the events from two weeks ago to three weeks ahead watch.
        let names: HashSet<String> = self
            .calendar()
            .dated(market.region)
            .iter()
            .filter(|e| e.at >= now - 14 * DAY && e.at <= now + 21 * DAY)
            .flat_map(|e| e.watch.iter().map(|(n, _)| n.to_lowercase()))
            .collect();
        if !names.is_empty() {
            let mut watched: Vec<ItemId> = book.quotes().filter(|q| q.is_base() && names.contains(&book.name(q.item_id).to_lowercase())).map(|q| q.item_id).collect();
            watched.sort_unstable();
            for id in watched {
                push(id, &mut out);
            }
        }
        // The most traded consumables (gold a day).
        let mut traded: Vec<(ItemId, f64)> = book
            .quotes()
            .filter(|q| q.is_base() && book.item(q.item_id).and_then(|i| i.class_name.as_deref()).is_some_and(|c| c.eq_ignore_ascii_case("consumable")))
            .map(|q| (q.item_id, q.market_value as f64 * q.sold_per_day.unwrap_or(0.0)))
            .filter(|(_, t)| *t > 0.0)
            .collect();
        traded.sort_by(|a, b| b.1.total_cmp(&a.1).then(a.0.cmp(&b.0)));
        for (id, _) in traded {
            push(id, &mut out);
        }
        out.truncate(MAX_ITEMS);
        Ok(out)
    }

    /// Downloads the histories of the items of `market` that matter and
    /// have none yet (or whose daily candles are due again), one at a time
    /// and spaced, [`ITEMS_PER_ROUND`] at most, [`ITEMS_PER_DAY`] a day.
    /// Only for the house the player looks at or plays in. Returns the
    /// items read.
    pub fn backfill_tk(&self, market: &MarketKey, now: Timestamp) -> Result<usize> {
        let settings = self.settings()?;
        if !settings.tk_sales {
            return Ok(0);
        }
        let Some(key) = tk::market_key(market, &settings.house_map) else { return Ok(0) };
        if settings.market() != *market && self.last_played_market()?.as_ref() != Some(market) {
            return Ok(0);
        }
        let Some(snapshot) = self.db().setting(&at_key(market))?.and_then(|v| v.parse::<Timestamp>().ok()) else { return Ok(0) };
        let today = now.div_euclid(DAY);
        let asked = self
            .db()
            .setting(DAY_COUNT_KEY)?
            .and_then(|v| v.split_once(',').and_then(|(d, n)| Some((d.parse::<i64>().ok()?, n.parse::<u32>().ok()?))))
            .filter(|(d, _)| *d == today)
            .map_or(0, |(_, n)| n);
        if asked >= ITEMS_PER_DAY {
            return Ok(0);
        }
        let wanted = self.tk_wanted(market, now)?;
        let state = self.db().tk_items(market)?;
        let mut due: Vec<(ItemId, bool)> = wanted.iter().filter(|id| state.get(id).map_or(true, |s| s.history_at.is_none())).map(|id| (*id, true)).collect();
        due.extend(wanted.iter().filter(|id| state.get(id).is_some_and(|s| s.history_at.is_some() && s.daily_due)).map(|id| (*id, false)));
        due.truncate(ITEMS_PER_ROUND.min((ITEMS_PER_DAY - asked) as usize));
        let source = Tk::new(self.http.as_ref());
        let (mut read, mut count) = (0usize, asked);
        let log_key = format!("items:{key}");
        let mut error = None;
        for (id, full) in due {
            pace();
            count += 1;
            match source.fetch_item(&key, id, if full { tk::MAX_HOURS } else { 1 }, Some(snapshot)) {
                Ok(h) => {
                    self.ingest_tk_item(market, &h, full, now)?;
                    read += 1;
                }
                // The site has no history of it here: not asked again.
                Err(SourceError::Status { status: 404, .. }) => {
                    self.db().set_tk_item(market, id, &TkItemState { history_at: Some(now), daily_at: Some(now), daily_due: false })?;
                }
                Err(e) => {
                    error = Some(e.to_string());
                    break;
                }
            }
        }
        let db = self.db();
        db.set_setting(DAY_COUNT_KEY, &format!("{today},{count}"))?;
        db.put_fetch_log(TK_LOG, &log_key, &FetchLog { last_attempt: Some(now), last_success: error.is_none().then_some(now), last_error: error, ..Default::default() })?;
        Ok(read)
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use capital_core::item::ItemInfo;
    use capital_core::market::{House, Region};
    use capital_sources::http::MockClient;

    use super::*;

    const MARKETS: &str = include_str!("../../../fixtures/tk/markets.json");
    const OVERVIEW: &str = include_str!("../../../fixtures/tk/overview.json");
    const ITEM: &str = include_str!("../../../fixtures/tk/item.json");
    /// The overview's snapshot.
    const T: Timestamp = 1_796_938_637;

    /// The price feed of the same house, its sales a day the region's.
    fn umbral(ts: Timestamp) -> String {
        format!(
            r#"{{"region":"eu","faction":"alliance","ts":{ts},"fields":["id","minp","mkt","med","qty","n","sold_per_day","name"],
               "rows":[[14047,500,505,510,4200,150,2600.0,"Runecloth"],[25,1500,1500,1500,1,1,0.5,"Worn Shortsword"],[15997,49,49,49,31700,19,30000.0,"Thorium Shells"]]}}"#
        )
    }

    fn mock() -> Arc<MockClient> {
        let m = Arc::new(MockClient::new());
        m.route("https://auctionhouse.tk.gg/api/markets", 200, MARKETS);
        m.route("https://auctionhouse.tk.gg/api/m/eu-2-119?", 200, OVERVIEW);
        m.route("https://auctionhouse.tk.gg/api/m/eu-2-119/item/14047", 200, ITEM);
        m.route("https://umbralmarket.com/api/forever/v1/items", 200, umbral(T - 300));
        m
    }

    fn market() -> MarketKey {
        MarketKey::new(Region::Eu, "rp", House::Alliance)
    }

    fn tk_requests(m: &MockClient) -> Vec<capital_sources::http::HttpRequest> {
        m.requests.lock().unwrap().iter().filter(|r| r.url.starts_with(tk::BASE)).cloned().collect()
    }

    #[test]
    fn the_overview_is_read_once_an_hour_and_its_sales_are_measured_here() {
        let m = mock();
        let e = Engine::in_memory(m.clone()).unwrap();
        let now = T + 600;
        e.refresh_market(&market(), None, now, false).unwrap();
        // The list of houses, then the overview at its snapshot.
        let asked = tk_requests(&m);
        assert_eq!(asked.iter().map(|r| r.url.as_str()).collect::<Vec<_>>(), vec!["https://auctionhouse.tk.gg/api/markets", "https://auctionhouse.tk.gg/api/m/eu-2-119?v=1796938637000"]);
        assert!(asked.iter().all(|r| r.headers.contains(&("User-Agent".to_string(), tk::USER_AGENT.to_string()))));
        // The sales a day are the ones measured here: 14 365 units in the
        // 23 hours compared, never the region's 2 600 sized to the house.
        let origin = e.sales_origin(&market(), now).unwrap();
        assert_eq!((origin.source.as_str(), origin.hours), (TK_SOURCE, 23.0));
        let snap = e.db().latest_snapshot(&market()).unwrap().unwrap();
        let sold = |id: ItemId| snap.quotes.iter().find(|q| q.item_id == id).unwrap().sold_per_day.unwrap();
        assert!((sold(14047) - 14_365.0 * 24.0 / 23.0).abs() < 1e-6, "{}", sold(14047));
        assert_eq!(sold(25), 0.0, "listed, nothing sold in the day");
        // Said where it comes from: a floor on goods that stack, an
        // estimate on gear.
        let words = e.item_liquidity(&market(), 14047, None, now).unwrap().unwrap();
        assert_eq!((words.sales_source.as_str(), words.sales_text.as_str()), ("house", "sales: measured here by auctionhouse.tk.gg, 24 h, at least"));
        assert!(e.tk_estimate_only(25).unwrap() && !e.tk_estimate_only(14047).unwrap());
        // Where the units on sale stand: the price book reads the band of
        // the ask (3 051 of 4 241 Runecloth within 5 % of 5s), not gear.
        let near = near_ask(&e.db(), &market(), snap.taken_at).unwrap();
        assert_eq!(near.get(&14047), Some(&capital_core::pricing::NearAsk { ask: 500, near: 3_051, listed: 4_241 }));
        assert!(!near.contains_key(&25), "a non-commodity's units are not one queue");
        let settings = e.settings().unwrap();
        let book = crate::analysis::book_for(&e.db(), &settings, &market()).unwrap().unwrap().1;
        assert_eq!(book.supply_ahead(14047, 499), Some((3_051, capital_core::pricing::AheadBasis::NearAsk)));
        assert!(near_ask(&e.db(), &market(), snap.taken_at + 4 * 3_600).unwrap().is_empty(), "an overview hours older than the book is not used");
        let mut s = e.settings().unwrap();
        s.language = "it".into();
        e.save_settings(&s).unwrap();
        assert_eq!(tk_words(&e.settings().unwrap(), 23.0, true), "vendite: stimate qui da auctionhouse.tk.gg, 24 h (stima)");
        assert_eq!(tk_words(&e.settings().unwrap(), 160.0, false), "vendite: misurate qui da auctionhouse.tk.gg, 7 giorni, almeno");
        // The hours of prices the history lacked are filled, never the last
        // two (the feed's) nor the hour the house missed.
        let history = e.db().history(&market(), 14047, 0).unwrap();
        let tk_hours: Vec<Timestamp> = history.iter().map(|r| r.at).filter(|at| at % 3_600 == 0 && *at < hour_of(T) - 3_600).collect();
        assert_eq!(tk_hours.len(), 21, "22 hours before the last two, less the one missed");
        assert!(history.iter().any(|r| r.at == T - 300), "the feed's own point stays");
        // Within the hour: nothing asked again.
        let before = tk_requests(&m).len();
        assert!(e.refresh_tk(&market(), now + 1_800).unwrap().is_none());
        assert_eq!(tk_requests(&m).len(), before);
        // An hour later the site has nothing newer: the list only.
        assert!(e.refresh_tk(&market(), now + 3_700).unwrap().is_none());
        assert_eq!(tk_requests(&m).len(), before + 1);
        // Turned off: nothing asked, and what it brought is forgotten.
        let mut s = e.settings().unwrap();
        s.tk_sales = false;
        e.save_settings(&s).unwrap();
        assert!(e.refresh_tk(&market(), now + 9_000).unwrap().is_none());
        assert_eq!(tk_requests(&m).len(), before + 1);
        assert_eq!(e.sales_origin(&market(), now).unwrap(), SalesOrigin::default());
        assert!(e.db().history(&market(), 14047, 0).unwrap().iter().all(|r| r.at == T - 300));
        assert!(near_ask(&e.db(), &market(), snap.taken_at).unwrap().is_empty(), "nor where the units stood");
    }

    /// A clock years ahead at the site: its hours would count in every
    /// "last seven days", and no honest snapshot after it would be newer.
    #[test]
    fn a_snapshot_dated_in_the_future_freezes_nothing() {
        let later = |text: &str| text.replace("1796938637000", "2096938637000");
        let hostile = Arc::new(MockClient::new());
        hostile.route("https://auctionhouse.tk.gg/api/markets", 200, later(MARKETS));
        hostile.route("https://auctionhouse.tk.gg/api/m/eu-2-119?", 200, later(OVERVIEW));
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("capital.sqlite");
        let now = T + 600;
        let e = Engine::open_with_http(&path, hostile).unwrap();
        assert!(e.refresh_tk(&market(), now).is_err());
        assert_eq!(e.sales_origin(&market(), now).unwrap(), SalesOrigin::default(), "no hour of it counts");
        drop(e);
        // The site is right again: read at the next round.
        let e = Engine::open_with_http(&path, mock()).unwrap();
        assert!(e.refresh_tk(&market(), now + 3_700).unwrap().is_some());
        assert_eq!(e.sales_origin(&market(), now).unwrap().hours, 23.0);
        // What an earlier version kept of such a snapshot goes with the
        // next honest one.
        e.db().set_setting(&at_key(&market()), &(T + 300_000_000).to_string()).unwrap();
        e.db().record_hourly_sales(&market(), TK_SOURCE, &[T + 300_000_000], &[(14047, T + 300_000_000, 9_000_000, 1)]).unwrap();
        assert!(e.refresh_tk(&market(), now + 7_400).unwrap().is_some());
        assert_eq!(e.sales_origin(&market(), now).unwrap().hours, 23.0);
        // Nor a day of an item's candles.
        let mut history = tk::parse_item(ITEM.as_bytes(), "eu-2-119", 14047).unwrap();
        let mut ahead = history.daily[0];
        ahead.day = T.div_euclid(DAY) * DAY + 400 * DAY;
        history.daily.push(ahead);
        e.ingest_tk_item(&market(), &history, true, now + 7_500).unwrap();
        assert!(e.db().tk_daily(&market(), 14047, 0).unwrap().iter().all(|d| d.day <= now + 7_500));
    }

    #[test]
    fn the_items_that_matter_are_read_one_at_a_time_and_once() {
        let m = mock();
        let e = Engine::in_memory(m.clone()).unwrap();
        let now = T + 600;
        let mut s = e.settings().unwrap();
        s.ruleset = "rp".into();
        e.save_settings(&s).unwrap();
        e.refresh_market(&market(), None, now, false).unwrap();
        // The rhythm's group: the most traded consumables.
        let mut info = ItemInfo::named(14047, "Runecloth");
        info.class_name = Some("Consumable".into());
        e.db().upsert_items(&[info], now).unwrap();
        assert_eq!(e.tk_wanted(&market(), now).unwrap(), vec![14047]);
        assert_eq!(e.backfill_tk(&market(), now).unwrap(), 1);
        let item_calls: Vec<String> = tk_requests(&m).into_iter().map(|r| r.url).filter(|u| u.contains("/item/")).collect();
        assert_eq!(item_calls, vec!["https://auctionhouse.tk.gg/api/m/eu-2-119/item/14047?hours=720&v=1796938637000".to_string()]);
        let state = e.db().tk_items(&market()).unwrap()[&14047];
        assert_eq!((state.history_at, state.daily_due), (Some(now), false));
        assert_eq!(e.db().tk_daily(&market(), 14047, 0).unwrap().len(), 3);
        // Read once: the next rounds ask for nothing.
        assert_eq!(e.backfill_tk(&market(), now + 3_600).unwrap(), 0);
        assert_eq!(tk_requests(&m).into_iter().filter(|r| r.url.contains("/item/")).count(), 1);
        // The overviews missed more than a day: the candles alone, again.
        e.db().mark_tk_daily_due(&market()).unwrap();
        assert_eq!(e.backfill_tk(&market(), now + 7_200).unwrap(), 1);
        assert!(tk_requests(&m).last().unwrap().url.contains("/item/14047?hours=1&"));
        // Another house than the one played or looked at: nothing.
        let other = market().with_house(House::Horde);
        assert_eq!(e.backfill_tk(&other, now).unwrap(), 0);
    }
}
