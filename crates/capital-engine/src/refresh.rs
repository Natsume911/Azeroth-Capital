//! Downloading market data: source selection, polite polling, sales
//! inference and catalogue enrichment.

use std::collections::{BTreeMap, HashMap};

use serde::{Deserialize, Serialize};

use capital_core::auctions::SourceKind;
use capital_core::market::MarketKey;
use capital_core::item::{clean_text, MAX_NAME};
use capital_core::velocity::{infer_sales, scan_anomaly};
use capital_core::{Timestamp, DAY};
use capital_sources::blizzard::{AccessToken, Blizzard, Credentials};
use capital_sources::umbral::Umbral;
use capital_sources::{MarketFetch, SourceError};
use capital_store::{FetchLog, HistoryRow};

use crate::settings::SourcePreference;
use crate::{CachedToken, Engine, EngineError, Result};

/// Umbral asks for at most one request per house per hour.
const UMBRAL_MIN_INTERVAL: i64 = 3_600;
/// Conditional requests to Blizzard are cheap; never poll more often.
const BLIZZARD_MIN_INTERVAL: i64 = 10 * 60;
/// The sales scan beside Umbral: Blizzard publishes hourly.
const SALES_SCAN_INTERVAL: i64 = 50 * 60;
/// Hours of own scans below which they are not used at all.
const OWN_SALES_MIN_HOURS: f64 = 6.0;
/// After a failure, wait this long before trying again.
pub(crate) const FAILURE_BACKOFF: i64 = 5 * 60;
/// Catalogue downloads (recipes, history backfill) at most daily.
pub(crate) const DAILY: i64 = DAY;
/// Item lookups per refresh, to stay far below Blizzard's rate limits.
const ITEM_LOOKUPS_PER_REFRESH: usize = 40;
/// Gear stats asked of the Game Data API per refresh.
const STATS_LOOKUPS_PER_REFRESH: usize = 60;
/// Setting: items the API previews no stats for (not asked again).
const NO_STATS_KEY: &str = "items.nostats";

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case", tag = "kind")]
pub enum RefreshOutcome {
    Updated,
    /// The source had nothing newer.
    NotModified,
    /// Skipped to respect the polling interval.
    Throttled { next_allowed_at: Timestamp },
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct RefreshReport {
    pub market: String,
    pub source: SourceKind,
    pub outcome: RefreshOutcome,
    pub taken_at: Option<Timestamp>,
    pub quotes: u32,
    pub items_learned: u32,
    pub sales_items: u32,
}

/// What a downloaded market added.
pub(crate) struct Ingested {
    pub taken_at: Timestamp,
    pub quotes: u32,
    pub learned: u32,
    pub sales_items: u32,
}

/// Fetch log of the sales scans beside Umbral.
const SALES_SCAN_LOG: &str = "blizzard-scan";

/// Setting: names of random suffixes by variant key, as JSON.
pub(crate) const SUFFIXES_KEY: &str = "item.suffixes";

/// The names of random suffixes (`u:12718` → `of the Eagle`).
pub(crate) fn suffix_names(db: &capital_store::Store) -> Result<HashMap<String, String>> {
    Ok(db.setting(SUFFIXES_KEY)?.and_then(|v| serde_json::from_str(&v).ok()).unwrap_or_default())
}

fn remember_suffixes(db: &capital_store::Store, found: &[(String, String)]) -> Result<()> {
    let mut known = suffix_names(db)?;
    let before = known.len();
    for (variant, name) in found {
        if known.len() < 5_000 || known.contains_key(variant) {
            known.insert(variant.clone(), name.clone());
        }
    }
    if known.len() != before || found.iter().any(|(v, n)| known.get(v) != Some(n)) {
        db.set_setting(SUFFIXES_KEY, &serde_json::to_string(&known).unwrap_or_default())?;
    }
    Ok(())
}

/// Setting: when the last raw scan of a house was taken.
pub(crate) fn scan_key(market: &MarketKey) -> String {
    scan_key_of(&market.id())
}

/// The same, for a market's id (`eu/normal/alliance`).
pub(crate) fn scan_key_of(market: &str) -> String {
    format!("scan.at:{market}")
}

/// Setting: what the stored recipe catalogue holds (raised when the parser
/// reads more of it, so the catalogue is fetched again after an update).
/// The fetch log of the items' names in other languages (source, key).
const NAMES_LOG: (&str, &str) = ("market-data", "names");
const RECIPES_FORMAT_KEY: &str = "recipes.format";
const RECIPES_FORMAT: &str = "3";

/// Whether it is too soon since a stored time to do something again. A
/// time later than now was written with the computer's clock ahead: it
/// counts as none, or everything would wait until that day comes.
pub(crate) fn too_soon(last: Option<Timestamp>, wait: i64, now: Timestamp) -> bool {
    last.is_some_and(|t| t <= now && now - t < wait)
}

/// Whether the last error is the source asking to be left alone for a
/// while: then the wait holds for the player's own refresh too. (Without a
/// network the download never reached it: a refresh asked for is tried.)
fn source_asks_to_wait(error: &str) -> bool {
    error.starts_with("rate limited by") || error.contains("answered HTTP 429") || error.contains("answered HTTP 503")
}

/// Under so many auctions a house may lose half of them in an hour.
const SMALL_HOUSE: usize = 100;

/// What a scan of the official feed is worth against the last one kept.
#[derive(Clone, Copy, Debug, PartialEq)]
enum ScanUse {
    /// The two can be compared.
    Compare,
    /// Good, but too much changed at once (the weekly maintenance, a night
    /// with the computer off): nothing is inferred, the next one is
    /// compared with this.
    Restart,
    /// Cut short: the house as it was known stays.
    Leave,
}

/// Judges a scan taken at `taken` and notes why it is not compared
/// ([`skipped_key`]). One of under half the house is taken for cut short,
/// until another, of another hour, is of the same size: then the house did
/// shrink; a house of a few auctions ([`SMALL_HOUSE`]) can halve by itself.
/// An empty one never replaces anything.
fn judge_scan(db: &capital_store::Store, market: &MarketKey, previous: &[capital_core::velocity::RawAuction], raw: &[capital_core::velocity::RawAuction], taken: Timestamp) -> Result<ScanUse> {
    let Some(why) = scan_anomaly(previous, raw) else { return Ok(ScanUse::Compare) };
    let key = skipped_key(market);
    let last = db.setting(&key)?;
    let again = || {
        let (at, count) = last.as_deref()?.strip_prefix("partial@")?.split_once('#')?;
        let (at, count) = (at.parse::<Timestamp>().ok()?, count.parse::<usize>().ok()?);
        Some(at < taken && raw.len() * 5 >= count * 4 && raw.len() * 4 <= count * 5)
    };
    let shrank = !raw.is_empty() && (previous.len() < SMALL_HOUSE || again() == Some(true));
    let to = if why != "partial" || shrank { ScanUse::Restart } else { ScanUse::Leave };
    db.set_setting(&key, &format!("{why}@{taken}#{}", raw.len()))?;
    Ok(to)
}

/// Setting: the last scan not compared with the one before, why and how
/// many auctions it had (`partial@time#auctions`, `reset@time#auctions`).
pub(crate) fn skipped_key(market: &MarketKey) -> String {
    format!("scan.skipped:{}", market.id())
}

/// Setting: the listings of every house of a region (`/houses`), as JSON.
fn house_sizes_key(region: capital_core::market::Region) -> String {
    format!("houses.listings:{}", region.as_str())
}

/// How large this faction house is against the region's average faction
/// house, by listings, when the sizes were downloaded: the factor the
/// source's sales a day (the region's average for a house) are scaled by
/// here, until the house's own sales are measured. Big houses sell more
/// than the average (on the busiest about 1.8 times), Roleplay ones far
/// less (down to a fifth): that sales follow listings is an assumption, the
/// best the data allows. `None` for Blackwater, which is scaled to its
/// supply item by item where houses are compared.
pub(crate) fn house_factor(db: &capital_store::Store, settings: &crate::Settings, market: &MarketKey) -> Result<Option<f64>> {
    let Some(sizes) = db.setting(&house_sizes_key(market.region))?.and_then(|v| serde_json::from_str::<Vec<capital_sources::umbral::HouseSize>>(&v).ok()) else {
        return Ok(None);
    };
    let Some(id) = settings.house_map.get(&market.ruleset).map(|r| r.house_id(market.house)) else { return Ok(None) };
    Ok(capital_sources::umbral::house_factor(&sizes, id))
}

/// Sales per day measured at this house, in place of the source's
/// estimate (TradeSkillMaster's regional figure, through Umbral). Measured
/// by auctionhouse.tk.gg over a day at least: the measured figure, as it is
/// (a floor: the site never counts what could have expired). From our own
/// scans: combined with the estimate item by item, the estimate counting as
/// `PRIOR_DAYS` days of observation, so `rate = (estimate × PRIOR_DAYS +
/// units seen) / (PRIOR_DAYS + days observed)`: our own sales take over as
/// the days add up, and an item not seen selling for a while drifts down
/// instead of dropping to zero.
pub(crate) fn blend_own_sales(db: &capital_store::Store, market: &MarketKey, quotes: &mut [capital_core::auctions::PriceQuote], now: Timestamp) -> Result<()> {
    const PRIOR_DAYS: f64 = 2.0;
    let Some(o) = db.sales_observed(market, now - 7 * DAY)? else { return Ok(()) };
    let (observed, rates) = (o.seconds, o.rates);
    let hours = observed as f64 / 3_600.0;
    if o.source == capital_store::TK_SOURCE && hours >= crate::tk::MEASURED_MIN_HOURS {
        for q in quotes.iter_mut().filter(|q| q.is_base()) {
            q.sold_per_day = Some(rates.get(&q.item_id).copied().unwrap_or(0.0));
        }
        return Ok(());
    }
    if hours < OWN_SALES_MIN_HOURS {
        return Ok(());
    }
    let days = hours / 24.0;
    for q in quotes.iter_mut().filter(|q| q.is_base()) {
        let seen = rates.get(&q.item_id).copied().unwrap_or(0.0) * days;
        q.sold_per_day = Some(match q.sold_per_day {
            Some(estimate) if estimate.is_finite() && estimate >= 0.0 => (estimate * PRIOR_DAYS + seen) / (PRIOR_DAYS + days),
            _ => seen / days,
        });
    }
    Ok(())
}

/// Setting: the items of a house whose sales a day are the player's own
/// sales there (a floor above the source's figure), with the units sold
/// in the week ([`own_sales_floor`]).
pub(crate) fn own_sales_key(market: &MarketKey) -> String {
    format!("sales.own:{}", market.id())
}

/// The units the player's characters of this house sold at auction over the
/// last `days` (their sale invoices), each with how many days ago: a
/// character's sales count at its faction's house.
fn own_sales(db: &capital_store::Store, market: &MarketKey, days: i64, now: Timestamp) -> Result<Vec<(capital_core::ItemId, i64, u64)>> {
    let here: std::collections::HashSet<String> = db
        .characters()?
        .into_iter()
        .filter(|c| c.trades_in(market) && c.house() == Some(market.house))
        .map(|c| c.id)
        .collect();
    if here.is_empty() {
        return Ok(Vec::new());
    }
    Ok(db
        .ledger(now - days * DAY, now + 1)?
        .into_iter()
        .filter(|e| e.kind == capital_core::ledger::EntryKind::Sale && here.contains(&e.character_id))
        .filter_map(|e| Some((e.item_id?, (now - e.at).max(0) / DAY, e.quantity)))
        .collect())
}

/// How many of each item the player sells at this house on a day it sells
/// any ([`capital_core::velocity::own_pace`]): the room a batch of it has,
/// when more than the share of the house's sales (the addon's `ns.OwnPace`).
pub(crate) fn own_paces(db: &capital_store::Store, market: &MarketKey, now: Timestamp) -> Result<BTreeMap<capital_core::ItemId, f64>> {
    use capital_core::velocity::{own_pace, OWN_PACE_DAYS};
    let mut by: BTreeMap<capital_core::ItemId, Vec<u64>> = BTreeMap::new();
    for (item, ago, n) in own_sales(db, market, OWN_PACE_DAYS, now)? {
        by.entry(item).or_insert_with(|| vec![0; OWN_PACE_DAYS as usize])[ago.min(OWN_PACE_DAYS - 1) as usize] += n;
    }
    Ok(by.into_iter().filter_map(|(item, days)| Some((item, own_pace(&days)?))).collect())
}

/// Observed first: the units the player's characters of this house sold
/// at auction over the last week (their sale invoices) are sales the house
/// had, so a figure under them (an estimate, or sales inferred or counted
/// on fewer hours) is raised to them
/// ([`capital_core::velocity::own_floor`]). The items raised are kept
/// ([`own_sales_key`]) so the words beside the figure say it. A
/// character's sales count at its faction's house (the invoice does not
/// say which house sold).
pub(crate) fn own_sales_floor(db: &capital_store::Store, market: &MarketKey, quotes: &mut [capital_core::auctions::PriceQuote], now: Timestamp) -> Result<()> {
    use capital_core::velocity::{own_floor, OWN_SALES_DAYS};
    let mut units: HashMap<capital_core::ItemId, u64> = HashMap::new();
    for (item, _, n) in own_sales(db, market, OWN_SALES_DAYS, now)? {
        *units.entry(item).or_default() += n;
    }
    let mut raised: BTreeMap<capital_core::ItemId, u64> = BTreeMap::new();
    for q in quotes.iter_mut().filter(|q| q.is_base()) {
        if let Some(&u) = units.get(&q.item_id) {
            let (sold, up) = own_floor(q.sold_per_day, u);
            q.sold_per_day = sold;
            if up {
                raised.insert(q.item_id, u);
            }
        }
    }
    db.set_setting(&own_sales_key(market), &serde_json::to_string(&raised).unwrap_or_default())?;
    Ok(())
}

impl Engine {
    /// Which source a refresh would use, given whether credentials exist.
    ///
    /// Automatic means Umbral Market: sales volumes, 24 h changes and
    /// history from the first refresh. The Blizzard feed is first-party but
    /// carries listings only; the app infers sales from its own hourly
    /// scans, which takes hours, so it is used only when chosen.
    pub fn market_source(&self, has_credentials: bool) -> Result<SourceKind> {
        Ok(match (self.settings()?.source, has_credentials) {
            (SourcePreference::Umbral | SourcePreference::Auto, _) => SourceKind::Umbral,
            (SourcePreference::Blizzard, false) => {
                return Err(EngineError::Invalid("Battle.net API credentials are required for the Blizzard source (Settings → Data sources)".into()))
            }
            (SourcePreference::Blizzard, true) => SourceKind::Blizzard,
        })
    }

    /// Downloads the latest prices of `market` if the polling policy allows.
    /// `force` bypasses the user's interval but never the sources' own
    /// minimums.
    pub fn refresh_market(&self, market: &MarketKey, credentials: Option<&Credentials>, now: Timestamp, force: bool) -> Result<RefreshReport> {
        // Prices from Umbral, sales of this very house from our own scans of
        // the official feed (when the account is linked). A failed scan
        // never fails the refresh.
        if let Some(creds) = credentials {
            if self.market_source(true)? == SourceKind::Umbral {
                let _ = self.scan_sales(market, creds, now);
            }
            // Stats of the gear on sale for the characters here, ahead of
            // the addon (which reads the rest in game).
            let _ = self.fetch_gear_stats(market, creds, now);
        }
        // Sales and hourly prices measured at the house by
        // auctionhouse.tk.gg, before the prices, so the sales a day they
        // carry are the measured ones (best effort, at most hourly).
        let _ = self.refresh_tk(market, now);
        // What the prices did in the whole world, to set beside them (best
        // effort, at most hourly).
        let _ = self.refresh_moves(now);
        let report = self.refresh_market_inner(market, credentials, now, force)?;
        // Once a day, the chances from the lives of the house's auctions
        // tested again on the days held out (best effort).
        if credentials.is_some() {
            let _ = self.lives_gate_if_due(market, now);
        }
        if report.outcome == RefreshOutcome::Updated {
            // The demand forecast's input; a failure here must not fail the
            // refresh.
            let _ = self.record_demand_profile(market, now);
            // What the events around now did so far, kept beyond the
            // history it is measured from.
            let _ = self.update_event_studies(market, now);
        }
        Ok(report)
    }

    fn refresh_market_inner(&self, market: &MarketKey, credentials: Option<&Credentials>, now: Timestamp, force: bool) -> Result<RefreshReport> {
        let settings = self.settings()?;
        let source = self.market_source(credentials.is_some())?;
        let key = market.id();
        let log = self.db().fetch_log(source.as_str(), &key)?;

        let floor = if source == SourceKind::Umbral { UMBRAL_MIN_INTERVAL } else { BLIZZARD_MIN_INTERVAL };
        let interval = if force { floor } else { floor.max(settings.refresh_interval_minutes as i64 * 60) };
        let wait = match &log.last_error {
            Some(e) if force && !source_asks_to_wait(e) => 0,
            Some(_) => FAILURE_BACKOFF,
            None => interval,
        };
        let report = |outcome, taken_at, quotes, items, sales| RefreshReport {
            market: key.clone(),
            source: source.clone(),
            outcome,
            taken_at,
            quotes,
            items_learned: items,
            sales_items: sales,
        };
        if too_soon(log.last_attempt, wait, now) {
            return Ok(report(RefreshOutcome::Throttled { next_allowed_at: log.last_attempt.unwrap_or(now) + wait }, None, 0, 0, 0));
        }

        let validators: Vec<(String, String)> = log.last_modified.as_deref().and_then(|v| serde_json::from_str(v).ok()).unwrap_or_default();
        let result = match source {
            SourceKind::Blizzard => {
                let creds = credentials.expect("checked by market_source");
                self.blizzard_token(market, creds, now).and_then(|token| {
                    Blizzard::new(self.http.as_ref(), market.region)
                        .fetch_market(&token, market, &settings.house_map, &validators)
                        .map_err(EngineError::from)
                        .map(|f| (f, Some(token)))
                })
            }
            _ => Umbral::new(self.http.as_ref()).fetch_market(market, &settings.house_map).map_err(EngineError::from).map(|f| (f, None)),
        };

        let (fetch, token) = match result {
            Ok(r) => r,
            Err(e) => {
                if matches!(e, EngineError::Source(SourceError::Auth(_))) {
                    self.clear_session();
                }
                let failed = FetchLog { last_attempt: Some(now), last_error: Some(e.to_string()), ..log };
                self.db().put_fetch_log(source.as_str(), &key, &failed)?;
                return Err(e);
            }
        };

        let fetched = match fetch {
            MarketFetch::NotModified => {
                let ok = FetchLog { last_attempt: Some(now), last_error: None, ..log };
                self.db().put_fetch_log(source.as_str(), &key, &ok)?;
                return Ok(report(RefreshOutcome::NotModified, None, 0, 0, 0));
            }
            MarketFetch::Fetched(f) => f,
        };
        let validators = fetched.validators.clone();
        let behind = fetched.snapshot.taken_at.saturating_sub(now);
        let ingested = if behind > capital_store::MAX_CLOCK_AHEAD {
            // Prices of hours from now: this computer's clock is behind.
            let hours = ((behind as f64) / 3_600.0).round().to_string();
            Err(EngineError::Invalid(crate::i18n::trf(&settings, "L'orologio di questo computer è indietro di circa {hours} h: rimettilo e aggiorna di nuovo.", "This computer's clock is about {hours} h behind: set it right, then refresh again.", &[("hours", &hours)])))
        } else {
            self.ingest_fetch(market, *fetched, now)
        };
        let ingested = match ingested {
            Ok(i) => i,
            Err(e) => {
                // (Not downloaded again at each click for the same answer.)
                let failed = FetchLog { last_attempt: Some(now), last_error: Some(e.to_string()), ..log };
                self.db().put_fetch_log(source.as_str(), &key, &failed)?;
                return Err(e);
            }
        };
        let ok = FetchLog {
            last_attempt: Some(now),
            last_success: Some(now),
            last_modified: (!validators.is_empty()).then(|| serde_json::to_string(&validators).unwrap_or_default()),
            etag: None,
            last_error: None,
        };
        self.db().put_fetch_log(source.as_str(), &key, &ok)?;
        // A new hour of prices: the hours at the front and the undercuts of
        // the house (at most every six hours).
        self.update_front_stats(market, now)?;
        // Once a day, the chance of selling tested again on the house's
        // hours, and the tables of the ranges measured again on its history
        // (best effort: the prices are in either way).
        let _ = self.sales_odds_gate_if_due(market, now);
        let _ = self.calibrate_if_due(market, now);
        let mut learned = ingested.learned;
        if let Some(token) = token {
            learned += self.resolve_item_names(market, &token, now).unwrap_or(0);
        }
        Ok(report(RefreshOutcome::Updated, Some(ingested.taken_at), ingested.quotes, learned, ingested.sales_items))
    }

    /// Whether the last download of a house's prices failed, whichever
    /// source is in use: the game then says why they are old.
    pub(crate) fn prices_cut_off(&self, market: &MarketKey) -> Result<bool> {
        let db = self.db();
        let mut last: Option<FetchLog> = None;
        for source in [SourceKind::Umbral, SourceKind::Blizzard] {
            let log = db.fetch_log(source.as_str(), &market.id())?;
            if log.last_attempt > last.as_ref().and_then(|l| l.last_attempt) {
                last = Some(log);
            }
        }
        Ok(last.is_some_and(|l| l.last_error.is_some()))
    }

    /// What a downloaded market does to the database: with a raw scan of
    /// the official feed, the sales inferred against the scan before, the
    /// lives of the auctions and the player's own among them, the scan kept
    /// for the next comparison; the sales a day sized to the house; the
    /// items learned and the snapshot.
    pub(crate) fn ingest_fetch(&self, market: &MarketKey, fetched: capital_sources::FetchedMarket, now: Timestamp) -> Result<Ingested> {
        let settings = self.settings()?;
        let mut snapshot = fetched.snapshot;
        let mut sales_items = 0u32;
        let mut db = self.db();
        if let Some(raw) = &fetched.raw {
            // Infer sales against the previous raw scan of this house.
            let previous = db.latest_snapshot_info(market)?.filter(|i| i.source == SourceKind::Blizzard);
            let prev_scan = db.last_scan(market)?;
            let prev_at = db.setting(&scan_key(market))?.and_then(|v| v.parse::<Timestamp>().ok());
            let used = judge_scan(&db, market, &prev_scan, raw, snapshot.taken_at)?;
            if used == ScanUse::Leave {
                // Part of a house would read as the whole one: most items
                // gone, the prices of what is left as the market's.
                return Err(SourceError::Schema { service: "Battle.net", detail: format!("only {} auctions of a house of {}", raw.len(), prev_scan.len()) }.into());
            }
            if let Some(prev) = previous {
                let elapsed = snapshot.taken_at - prev.taken_at;
                if used == ScanUse::Compare && elapsed > 0 && !prev_scan.is_empty() {
                    let sales = infer_sales(&prev_scan, raw, elapsed);
                    if elapsed < 12 * 3_600 {
                        sales_items = sales.len() as u32;
                        db.record_sales(market, snapshot.taken_at, elapsed, &sales)?;
                        // What sold at the new level of a market reset
                        // (best effort: the sales are in either way).
                        let _ = crate::market_reset::note_wall_sales(&db, market, &prev_scan, raw, snapshot.taken_at, elapsed);
                    }
                }
            }
            if let Some(velocity) = db.sold_per_day(market, now - 7 * DAY, 6)? {
                for q in snapshot.quotes.iter_mut().filter(|q| q.is_base()) {
                    q.sold_per_day = Some(velocity.get(&q.item_id).copied().unwrap_or(0.0));
                }
            }
            // The lives of the auctions against the scan before (cut, where
            // the two are not compared).
            let day_sales: HashMap<capital_core::ItemId, f64> = snapshot.quotes.iter().filter(|q| q.is_base()).filter_map(|q| Some((q.item_id, q.sold_per_day?))).collect();
            crate::lives::track_scan(&mut db, market, &prev_scan, prev_at, raw, snapshot.taken_at, used == ScanUse::Compare, &day_sales)?;
            db.replace_last_scan(market, raw)?;
            db.set_setting(&scan_key(market), &snapshot.taken_at.to_string())?;
            crate::lives::track_own(&db, &market.id(), snapshot.taken_at)?;
        }
        if fetched.raw.is_none() {
            // The source's figure is the region's average for a house:
            // sized to this house before it meets our own scans.
            if let Some(factor) = house_factor(&db, &settings, market)? {
                for q in snapshot.quotes.iter_mut().filter(|q| q.is_base()) {
                    q.sold_per_day = q.sold_per_day.map(|s| s * factor);
                }
            }
            blend_own_sales(&db, market, &mut snapshot.quotes, now)?;
        }
        // Observed first: the player's own sales here are a floor.
        own_sales_floor(&db, market, &mut snapshot.quotes, now)?;
        if !fetched.suffixes.is_empty() {
            remember_suffixes(&db, &fetched.suffixes)?;
        }
        let learned = db.upsert_items(&fetched.items, now)? as u32;
        db.insert_snapshot(&snapshot, now)?;
        Ok(Ingested { taken_at: snapshot.taken_at, quotes: snapshot.quotes.len() as u32, learned, sales_items })
    }

    /// Scans the official auction feed of `market`, at most hourly, and
    /// records the sales inferred against the previous scan. Prices are left
    /// to the price source. Returns the items seen selling.
    pub fn scan_sales(&self, market: &MarketKey, creds: &Credentials, now: Timestamp) -> Result<u32> {
        let key = market.id();
        let log = self.db().fetch_log(SALES_SCAN_LOG, &key)?;
        let wait = if log.last_error.is_some() { FAILURE_BACKOFF } else { SALES_SCAN_INTERVAL };
        if too_soon(log.last_attempt, wait, now) {
            return Ok(0);
        }
        let settings = self.settings()?;
        let validators: Vec<(String, String)> = log.last_modified.as_deref().and_then(|v| serde_json::from_str(v).ok()).unwrap_or_default();
        let fetched = self.blizzard_token(market, creds, now).and_then(|token| {
            Blizzard::new(self.http.as_ref(), market.region).fetch_market(&token, market, &settings.house_map, &validators).map_err(EngineError::from)
        });
        let fetched = match fetched {
            Ok(MarketFetch::Fetched(f)) => f,
            Ok(MarketFetch::NotModified) => {
                self.db().put_fetch_log(SALES_SCAN_LOG, &key, &FetchLog { last_attempt: Some(now), last_error: None, ..log })?;
                return Ok(0);
            }
            Err(e) => {
                self.db().put_fetch_log(SALES_SCAN_LOG, &key, &FetchLog { last_attempt: Some(now), last_error: Some(e.to_string()), ..log })?;
                return Err(e);
            }
        };
        let Some(raw) = fetched.raw.as_ref() else { return Ok(0) };
        let taken = fetched.snapshot.taken_at;
        let mut db = self.db();
        let mut seen = 0;
        let previous = db.setting(&scan_key(market))?.and_then(|v| v.parse::<Timestamp>().ok());
        let prev_scan = db.last_scan(market)?;
        // One cut short is left out: the next is compared with the last good
        // one, and the lives go on from it.
        let used = judge_scan(&db, market, &prev_scan, raw, taken)?;
        if used != ScanUse::Leave {
            if let Some(prev) = previous.filter(|_| used == ScanUse::Compare) {
                let elapsed = taken - prev;
                // Longer gaps hide sales behind expirations: not counted.
                if elapsed > 0 && elapsed < 12 * 3_600 && !prev_scan.is_empty() {
                    let sales = infer_sales(&prev_scan, raw, elapsed);
                    seen = sales.len() as u32;
                    db.record_sales(market, taken, elapsed, &sales)?;
                    let _ = crate::market_reset::note_wall_sales(&db, market, &prev_scan, raw, taken, elapsed);
                }
            }
            // The lives of the auctions, with the sales a day of the prices
            // in use (the source's, sized to the house and blended with
            // these scans).
            let day_sales: HashMap<capital_core::ItemId, f64> = db
                .latest_snapshot(market)?
                .map(|s| s.quotes.iter().filter(|q| q.is_base()).filter_map(|q| Some((q.item_id, q.sold_per_day?))).collect())
                .unwrap_or_default();
            crate::lives::track_scan(&mut db, market, &prev_scan, previous, raw, taken, used == ScanUse::Compare, &day_sales)?;
            db.replace_last_scan(market, raw)?;
            db.set_setting(&scan_key(market), &taken.to_string())?;
            crate::lives::track_own(&db, &market.id(), taken)?;
        }
        let ok = FetchLog {
            last_attempt: Some(now),
            last_success: Some(now),
            last_modified: (!fetched.validators.is_empty()).then(|| serde_json::to_string(&fetched.validators).unwrap_or_default()),
            etag: None,
            last_error: None,
        };
        db.put_fetch_log(SALES_SCAN_LOG, &key, &ok)?;
        Ok(seen)
    }

    fn blizzard_token(&self, market: &MarketKey, creds: &Credentials, now: Timestamp) -> Result<AccessToken> {
        self.app_token(market.region, creds, now)
    }

    /// The app's client-credentials token for `region`, cached in memory.
    pub(crate) fn app_token(&self, region: capital_core::market::Region, creds: &Credentials, now: Timestamp) -> Result<AccessToken> {
        let mut cache = self.token.lock().unwrap_or_else(|p| p.into_inner());
        let secret = crate::secret_fingerprint(&creds.client_secret);
        if let Some(c) = cache.as_ref() {
            if c.region == region && c.client_id == creds.client_id && c.secret == secret && c.token.is_valid(now) {
                return Ok(c.token.clone());
            }
        }
        let token = Blizzard::new(self.http.as_ref(), region).request_token(creds, now)?;
        *cache = Some(CachedToken { region, client_id: creds.client_id.clone(), secret, token: token.clone() });
        Ok(token)
    }

    /// Asks the Game Data API for the stats of the gear on sale that the
    /// character pages compare and nobody has read yet. The game's own
    /// reading (the addon's) is never replaced; items the API previews no
    /// stats for are not asked again. Returns the items learned.
    pub fn fetch_gear_stats(&self, market: &MarketKey, creds: &Credentials, now: Timestamp) -> Result<u32> {
        let ids: Vec<u32> = {
            let characters = self.db().characters()?;
            let mut wanted: Vec<u32> = Vec::new();
            for c in characters.iter().filter(|c| !c.gear.is_empty() && c.trades_in(market)).take(12) {
                if let Some(sheet) = self.character_sheet(market, Some(&c.id), None, None, now)? {
                    wanted.extend(sheet.wanted);
                }
            }
            let db = self.db();
            let tried: std::collections::HashSet<u32> = db.setting(NO_STATS_KEY)?.and_then(|s| serde_json::from_str(&s).ok()).unwrap_or_default();
            let cache = crate::import::item_stats(&db)?;
            let mut seen = std::collections::HashSet::new();
            wanted.into_iter().filter(|id| !tried.contains(id) && !cache.contains_key(&id.to_string()) && seen.insert(*id)).take(STATS_LOOKUPS_PER_REFRESH).collect()
        };
        if ids.is_empty() {
            return Ok(0);
        }
        let token = self.app_token(market.region, creds, now)?;
        let api = Blizzard::new(self.http.as_ref(), market.region);
        let mut learned: Vec<(u32, BTreeMap<String, f64>)> = Vec::new();
        let mut empty = Vec::new();
        for id in ids {
            match api.item_with_stats(&token, id) {
                Ok(Some((_, stats))) => {
                    if stats.is_empty() {
                        empty.push(id);
                    } else {
                        learned.push((id, stats));
                    }
                }
                Ok(None) => empty.push(id),
                Err(_) => break,
            }
        }
        let db = self.db();
        if !learned.is_empty() {
            let mut cache = crate::import::item_stats(&db)?;
            for (id, stats) in &learned {
                cache.entry(id.to_string()).or_insert_with(|| stats.clone());
            }
            db.set_setting(crate::import::ITEM_STATS_KEY, &serde_json::to_string(&cache).unwrap_or_default())?;
        }
        if !empty.is_empty() {
            let mut tried: Vec<u32> = db.setting(NO_STATS_KEY)?.and_then(|s| serde_json::from_str(&s).ok()).unwrap_or_default();
            tried.extend(empty);
            tried.sort_unstable();
            tried.dedup();
            db.set_setting(NO_STATS_KEY, &serde_json::to_string(&tried).unwrap_or_default())?;
        }
        Ok(learned.len() as u32)
    }

    /// Looks up names of the most traded items still missing from the
    /// catalogue (the Blizzard auction feed carries ids only).
    fn resolve_item_names(&self, market: &MarketKey, token: &AccessToken, now: Timestamp) -> Result<u32> {
        let missing: Vec<u32> = {
            let db = self.db();
            let Some(snap) = db.latest_snapshot(market)? else { return Ok(0) };
            let known: std::collections::HashSet<u32> = db.items()?.into_iter().filter(|i| !i.name.starts_with("Item #")).map(|i| i.id).collect();
            let tried: std::collections::HashSet<u32> = db
                .setting("items.unresolvable")?
                .and_then(|s| serde_json::from_str(&s).ok())
                .unwrap_or_default();
            let mut quotes: Vec<_> = snap.quotes.iter().filter(|q| q.is_base() && !known.contains(&q.item_id) && !tried.contains(&q.item_id)).collect();
            quotes.sort_by_key(|q| std::cmp::Reverse(q.quantity));
            quotes.into_iter().take(ITEM_LOOKUPS_PER_REFRESH).map(|q| q.item_id).collect()
        };
        let api = Blizzard::new(self.http.as_ref(), market.region);
        let mut found = Vec::new();
        let mut unresolvable = Vec::new();
        for id in missing {
            match api.item(token, id) {
                Ok(Some(info)) => found.push(info),
                Ok(None) => unresolvable.push(id),
                Err(_) => break,
            }
        }
        let db = self.db();
        if !unresolvable.is_empty() {
            let mut tried: Vec<u32> = db.setting("items.unresolvable")?.and_then(|s| serde_json::from_str(&s).ok()).unwrap_or_default();
            tried.extend(unresolvable);
            tried.sort_unstable();
            tried.dedup();
            db.set_setting("items.unresolvable", &serde_json::to_string(&tried).unwrap_or_default())?;
        }
        drop(db);
        Ok(self.db().upsert_items(&found, now)? as u32)
    }

    /// The items' names in Italian, German, French and Spanish, from the
    /// index the hourly collector publishes (`marketdata::PUBLISHED_INDEX`,
    /// docs/MARKET-DATA.md), at most once a day (after a failure, again in
    /// a few minutes): the Market page and the item search show and match
    /// them in the app's language. Returns the names kept.
    pub fn refresh_item_names(&self, now: Timestamp, force: bool) -> Result<u32> {
        let log = self.db().fetch_log(NAMES_LOG.0, NAMES_LOG.1)?;
        let wait = if log.last_error.is_some() { FAILURE_BACKOFF } else { DAILY };
        if !force && too_soon(log.last_attempt, wait, now) {
            return Ok(0);
        }
        match capital_sources::marketdata::published_index(self.http.as_ref()) {
            Ok(index) => {
                let n = self.import_item_names(&index, now)?;
                self.db().put_fetch_log(NAMES_LOG.0, NAMES_LOG.1, &FetchLog { last_attempt: Some(now), last_success: Some(now), ..Default::default() })?;
                Ok(n)
            }
            Err(e) => {
                self.db().put_fetch_log(NAMES_LOG.0, NAMES_LOG.1, &FetchLog { last_attempt: Some(now), last_error: Some(e.to_string()), ..log })?;
                Err(e.into())
            }
        }
    }

    /// Keeps the names an index of the market data gives in Italian,
    /// German, French and Spanish (cleaned as every feed's names). Returns
    /// the names kept.
    pub fn import_item_names(&self, index: &capital_sources::marketdata::Index, now: Timestamp) -> Result<u32> {
        let mut names = Vec::new();
        for (id, m) in &index.items {
            for (lang, name) in [("it", &m.name_it), ("de", &m.name_de), ("fr", &m.name_fr), ("es", &m.name_es)] {
                if let Some(n) = name.as_deref().map(|n| clean_text(n, MAX_NAME)).filter(|n| !n.is_empty()) {
                    names.push((*id, lang, n));
                }
            }
        }
        Ok(self.db().put_item_names(&names, now)? as u32)
    }

    /// Downloads the community recipe catalogue (at most once a day), and on
    /// the same round the items' names in the other languages
    /// ([`Engine::refresh_item_names`]), how the bargains turned out
    /// ([`Engine::refresh_scorecard`]), where they come back
    /// ([`Engine::refresh_spots`]) and the shared results
    /// ([`Engine::share_daily`]), their own failures left aside.
    pub fn refresh_recipes(&self, now: Timestamp, force: bool) -> Result<u32> {
        let _ = self.refresh_item_names(now, force);
        let _ = self.refresh_scorecard(now, force);
        let _ = self.refresh_spots(now, force);
        let _ = self.share_daily(now);
        let log = self.db().fetch_log("umbral", "recipes")?;
        // A catalogue stored by a version that read less of it (the items
        // that teach each recipe, then the skill thresholds) is fetched
        // again at once.
        let current = self.db().setting(RECIPES_FORMAT_KEY)?.as_deref() == Some(RECIPES_FORMAT);
        if !force && current && too_soon(log.last_success, DAILY, now) {
            return Ok(0);
        }
        let result = Umbral::new(self.http.as_ref()).fetch_recipes();
        let mut db = self.db();
        match result {
            Ok(r) => {
                let n = db.replace_recipes("umbral", &r.recipes, now)?;
                db.replace_skill_recipes(&r.skills, now)?;
                db.set_setting(RECIPES_FORMAT_KEY, RECIPES_FORMAT)?;
                db.upsert_items(&r.items, now)?;
                db.put_fetch_log("umbral", "recipes", &FetchLog { last_attempt: Some(now), last_success: Some(now), ..Default::default() })?;
                Ok(n as u32)
            }
            Err(e) => {
                db.put_fetch_log("umbral", "recipes", &FetchLog { last_attempt: Some(now), last_error: Some(e.to_string()), ..log })?;
                Err(e.into())
            }
        }
    }

    /// Imports daily history for the market so charts and forecasts work
    /// from the first day (at most once a day per market).
    pub fn backfill_history(&self, market: &MarketKey, now: Timestamp, force: bool) -> Result<u32> {
        // The histories of the items that matter from auctionhouse.tk.gg, a
        // few each round until they are in (best effort; only the house
        // played or looked at).
        let _ = self.backfill_tk(market, now);
        let key = format!("history:{}", market.id());
        let log = self.db().fetch_log("umbral", &key)?;
        if !force && too_soon(log.last_success, DAILY, now) {
            return Ok(0);
        }
        let settings = self.settings()?;
        let points = Umbral::new(self.http.as_ref()).fetch_history(market, &settings.house_map)?;
        let oldest = now - settings.history_days as i64 * DAY;
        let rows: Vec<(u32, HistoryRow)> = points
            .into_iter()
            // A day dated in the future would read as the latest for ever.
            .filter(|p| p.at >= oldest && p.at <= now + DAY)
            .map(|p| (p.item_id, HistoryRow { at: p.at, min_buyout: p.min_buyout, market_value: p.market_value, quantity: p.quantity }))
            .collect();
        let mut db = self.db();
        let n = db.import_history(market, SourceKind::Umbral, &rows)?;
        db.put_fetch_log("umbral", &key, &FetchLog { last_attempt: Some(now), last_success: Some(now), ..Default::default() })?;
        drop(db);
        // The sizes of the region's houses, with the same daily download;
        // without them the region's average stands as it is.
        let _ = self.refresh_house_sizes(market.region, now, force);
        Ok(n as u32)
    }

    /// Downloads how many listings each house of `region` holds (at most
    /// once a day): what sizes the source's sales a day to a house.
    pub fn refresh_house_sizes(&self, region: capital_core::market::Region, now: Timestamp, force: bool) -> Result<usize> {
        let key = house_sizes_key(region);
        let log = self.db().fetch_log("umbral", &key)?;
        let wait = if log.last_error.is_some() { FAILURE_BACKOFF } else { DAILY };
        if !force && too_soon(log.last_attempt, wait, now) {
            return Ok(0);
        }
        match Umbral::new(self.http.as_ref()).fetch_house_sizes(region) {
            Ok(sizes) => {
                let db = self.db();
                db.set_setting(&key, &serde_json::to_string(&sizes).unwrap_or_default())?;
                db.put_fetch_log("umbral", &key, &FetchLog { last_attempt: Some(now), last_success: Some(now), ..Default::default() })?;
                Ok(sizes.len())
            }
            Err(e) => {
                self.db().put_fetch_log("umbral", &key, &FetchLog { last_attempt: Some(now), last_error: Some(e.to_string()), ..log })?;
                Err(e.into())
            }
        }
    }
}
