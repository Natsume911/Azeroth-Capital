//! The website's public market data (azerothcapital.com).
//!
//! Every hour every WoW Forever auction house of every region that serves
//! Forever (four rulesets × Alliance, Horde and Blackwater) is read from
//! Blizzard's Game Data API with the **project's own** API client, never a
//! player's. The listings are aggregated with the engine's own statistics
//! ([`capital_core::auctions::aggregate`], the market value the app shows)
//! and written as three compact files the website reads, plus a private
//! state the next run continues from:
//!
//! * [`Index`] (`index.json`): the houses and the items' names and kinds;
//! * [`Current`] (`current.json`): each item at each house now, as
//!   `[market, min, quantity, auctions, sales_per_day, sales]` ([`Row`]);
//! * [`History`] (`history.json`): one point a day per item and house for
//!   90 days, `[day_index, market, min, quantity]`: the day's median of the
//!   hourly market values, its lowest price and its median quantity;
//! * [`State`] (`state.json`): the last scan of each house (to infer the
//!   hour's sales), the hours of sales of the last 25 hours, the
//!   sales of each of the last seven days and today, the day's hourly
//!   samples, the HTTP validators and the items whose name the API does
//!   not know (asked again after a week).
//!
//! Sales a day come from consecutive scans with the engine's own inference
//! ([`capital_core::velocity::infer_sales`]): an auction that disappears
//! before it could expire was bought, unless the book shows it was
//! withdrawn or posted again. Two figures are published: the units of the
//! last 24 hours (`null` until 12 hours of comparable scans exist within
//! them) and, robust to one bulk purchase and to the day of the week, the
//! median of the last seven days' totals with its low and high ends and
//! the auctions sold ([`capital_core::velocity::daily_sales`]). Hours
//! observed are scaled to a day by the hours' rhythm
//! ([`capital_core::velocity::rhythm_share`]), not in proportion: twelve
//! evening hours hold more than half a day's sales. Scans that look
//! partial or reset (weekly maintenance) are not compared. Random-suffix
//! variants ("of the Bear") are left out: they are not priced as their
//! base item.
//!
//! The format is documented in `docs/MARKET-DATA.md`.

use std::collections::{BTreeMap, BTreeSet, HashMap};

use serde::{Deserialize, Serialize};

use capital_core::auctions::PriceQuote;
use capital_core::item::{clean_text, Quality, MAX_NAME};
use capital_core::market::{House, MarketKey, Region};
use capital_core::velocity::{daily_sales, rhythm_share, sale_counts, scan_anomaly, DailySales, RawAuction, SaleCount, TimeLeft, DAY_MIN_SHARE, SALES_DAYS};
use capital_core::{ItemId, Timestamp};

use crate::blizzard::{days_from_civil, AccessToken, Blizzard, Credentials};
use crate::houses::HouseMap;
use crate::http::HttpClient;
use crate::{FetchedMarket, MarketFetch, Result, SourceError};

pub mod followed;

/// The files' format version.
pub const VERSION: u32 = 1;
/// The items' names in the other languages, as the website publishes them
/// every hour from the collector's index (`site/build.py`, the index's
/// format with only the names): the collector's own release is a draft,
/// which only the repository can download.
pub const PUBLISHED_INDEX: &str = "https://azerothcapital.com/prices/names.json";
/// The published index, gzipped or read, is well under this.
const PUBLISHED_MAX: usize = 16 * 1024 * 1024;
/// Days of history kept.
pub const HISTORY_DAYS: i64 = 90;
/// Sales a day are measured over the last day…
pub const SALES_WINDOW: i64 = 86_400;
/// …from at least this many hours of comparable scans.
pub const SALES_MIN_OBSERVED: i64 = 12 * 3_600;
/// Hours of sales kept in the state: the last day's, and the hour the
/// day's window may straddle (the days' totals are kept apart, in
/// [`HouseState::days`]).
pub const SALES_KEEP: i64 = 25 * 3_600;
/// Two scans further apart than this are not compared (no auction band
/// guarantees more).
pub const MAX_GAP: i64 = 12 * 3_600;
/// An item whose name the API does not know is asked again after a week.
pub const META_RETRY: i64 = 7 * 86_400;
const DAY: i64 = 86_400;

/// An item at a house now, written as `[market, min, quantity, auctions,
/// sales_per_day, sales]`. Files written before the sixth element have
/// five and still read (`sales` `None`); elements after the sixth are
/// skipped.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Row {
    /// Market value and lowest price a unit, copper.
    pub market: i64,
    pub min: i64,
    /// Units listed, and auctions.
    pub quantity: u64,
    pub auctions: u32,
    /// Units sold over the last 24 hours, scaled to a day by the hours'
    /// rhythm; `None` until 12 hours of them are observed.
    pub sold: Option<f64>,
    /// Sales a day over the last seven days; `None` until a day is
    /// observed.
    pub sales: Option<Sales>,
}

/// An item's sales a day over the last seven days, as written:
/// `[median, low, high, auctions, days]`: the median of the days' totals
/// (units), its low and high ends (`null` under three days), the auctions
/// sold in those days and how many days count
/// ([`capital_core::velocity::daily_sales`]).
pub type Sales = (f64, Option<f64>, Option<f64>, u32, u8);

impl Row {
    pub fn new(market: i64, min: i64, quantity: u64, auctions: u32, sold: Option<f64>) -> Row {
        Row { market, min, quantity, auctions, sold, sales: None }
    }

    /// The sales a day the engine counts on: the median of the last days
    /// when measured, else the last 24 hours'.
    pub fn sold_per_day(&self) -> Option<f64> {
        self.sales.map(|s| s.0).or(self.sold)
    }
}

impl Serialize for Row {
    fn serialize<S: serde::Serializer>(&self, s: S) -> std::result::Result<S::Ok, S::Error> {
        use serde::ser::SerializeTuple;
        let mut t = s.serialize_tuple(6)?;
        t.serialize_element(&self.market)?;
        t.serialize_element(&self.min)?;
        t.serialize_element(&self.quantity)?;
        t.serialize_element(&self.auctions)?;
        t.serialize_element(&self.sold)?;
        t.serialize_element(&self.sales)?;
        t.end()
    }
}

impl<'de> Deserialize<'de> for Row {
    fn deserialize<D: serde::Deserializer<'de>>(d: D) -> std::result::Result<Row, D::Error> {
        struct V;
        impl<'de> serde::de::Visitor<'de> for V {
            type Value = Row;
            fn expecting(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
                f.write_str("[market, min, quantity, auctions, sales_per_day, sales?]")
            }
            fn visit_seq<A: serde::de::SeqAccess<'de>>(self, mut seq: A) -> std::result::Result<Row, A::Error> {
                use serde::de::Error;
                let market = seq.next_element()?.ok_or_else(|| A::Error::invalid_length(0, &self))?;
                let min = seq.next_element()?.ok_or_else(|| A::Error::invalid_length(1, &self))?;
                let quantity = seq.next_element()?.ok_or_else(|| A::Error::invalid_length(2, &self))?;
                let auctions = seq.next_element()?.ok_or_else(|| A::Error::invalid_length(3, &self))?;
                let sold = seq.next_element()?.ok_or_else(|| A::Error::invalid_length(4, &self))?;
                let sales = seq.next_element::<Option<Sales>>()?.flatten();
                while seq.next_element::<serde::de::IgnoredAny>()?.is_some() {}
                Ok(Row { market, min, quantity, auctions, sold, sales })
            }
        }
        d.deserialize_seq(V)
    }
}
/// One day of an item at a house: index into [`History::days`], the day's
/// median market value, its lowest price and its median quantity.
pub type Point = (u32, i64, i64, u64);

/// A house in [`Index::houses`].
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct HouseInfo {
    /// `eu-normal-alliance`.
    pub key: String,
    pub region: String,
    pub ruleset: String,
    /// `alliance`, `horde` or `blackwater`.
    pub faction: String,
    /// When the house's listings were taken (RFC 3339, UTC).
    pub updated: String,
}

/// An item's name and kind in [`Index::items`]. `name` is `None` while the
/// API does not know the item.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct ItemMeta {
    pub name: Option<String>,
    pub name_it: Option<String>,
    /// The name in German, French and Spanish, from the same item document
    /// (asked without a locale, it carries every one): absent when the
    /// document has none, or the English one (the readers fall back to it).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub name_de: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub name_fr: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub name_es: Option<String>,
    /// 0 poor … 5 legendary (6 artifact).
    pub quality: Option<u8>,
    pub class: Option<String>,
    pub subclass: Option<String>,
    /// What a merchant pays for one, copper.
    pub vendor: Option<i64>,
    /// Units per stack, when the API says (1 for items that do not stack).
    pub stack: Option<u32>,
    /// The file name of the item's icon on Blizzard's image service
    /// (`inv_misc_herb_blacklotus`), from the item's media document; the
    /// website builds the image's address from it and shows it from there.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub icon: Option<String>,
}

impl ItemMeta {
    /// Whether it has a name in German, French or Spanish.
    pub fn translated(&self) -> bool {
        self.name_de.is_some() || self.name_fr.is_some() || self.name_es.is_some()
    }

    /// The name in `lang` (`en`, `it`, `de`, `fr`, `es`), else the English
    /// one.
    pub fn name_in(&self, lang: &str) -> Option<&str> {
        let local = match lang {
            "it" => &self.name_it,
            "de" => &self.name_de,
            "fr" => &self.name_fr,
            "es" => &self.name_es,
            _ => &None,
        };
        local.as_deref().or(self.name.as_deref())
    }
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Index {
    pub version: u32,
    pub updated: String,
    pub houses: Vec<HouseInfo>,
    pub items: BTreeMap<ItemId, ItemMeta>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Current {
    pub updated: String,
    pub houses: BTreeMap<String, BTreeMap<ItemId, Row>>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct History {
    pub days: Vec<String>,
    pub houses: BTreeMap<String, BTreeMap<ItemId, Vec<Point>>>,
}

/// What the next run continues from (not published).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct State {
    pub version: u32,
    pub houses: BTreeMap<String, HouseState>,
    /// Items the API does not know, with when they were last asked.
    #[serde(default)]
    pub misses: BTreeMap<ItemId, Timestamp>,
    /// Items whose media document gave no icon, with when they were last
    /// asked.
    #[serde(default)]
    pub icon_misses: BTreeMap<ItemId, Timestamp>,
    /// Named items whose document gave no German, French or Spanish name,
    /// with when they were last asked (asked again after a week).
    #[serde(default)]
    pub locale_misses: BTreeMap<ItemId, Timestamp>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct HouseState {
    /// When the last scan was taken.
    pub taken_at: Timestamp,
    /// `Last-Modified` of the two documents, for `If-Modified-Since`.
    #[serde(default)]
    pub validators: Vec<(String, String)>,
    /// The last scan's base-item auctions: id, item, quantity, unit price,
    /// time-left band (0 short … 3 very long).
    #[serde(default)]
    pub auctions: Vec<(u64, ItemId, u64, i64, u8)>,
    /// Sales between scans: (end, seconds, units by item).
    #[serde(default)]
    pub sales: Vec<(Timestamp, i64, BTreeMap<ItemId, u64>)>,
    /// Sales by UTC day, the last seven days and today: [`SalesDay`].
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub days: Vec<SalesDay>,
    /// The UTC day the samples belong to.
    #[serde(default)]
    pub day: String,
    /// The day's hourly samples: (market value, quantity).
    #[serde(default)]
    pub samples: BTreeMap<ItemId, Vec<(i64, u64)>>,
    /// The day's lowest price.
    #[serde(default)]
    pub day_min: BTreeMap<ItemId, i64>,
    /// The auctions followed until they end, and what those of the last
    /// days came to ([`followed`]).
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub followed: Vec<followed::Followed>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub came: Vec<followed::Count>,
}

/// One UTC day of sales at a house: the day (days since 1970-01-01), the
/// share of its sales the compared scans covered
/// ([`capital_core::velocity::rhythm_share`], four decimals), and by item
/// the units and the auctions sold.
pub type SalesDay = (i64, f64, BTreeMap<ItemId, (u64, u32)>);

/// The last run's files.
#[derive(Clone, Debug, Default)]
pub struct Previous {
    pub index: Option<Index>,
    pub current: Option<Current>,
    pub history: Option<History>,
    pub state: Option<State>,
}

impl Previous {
    /// Takes from an older copy of the history and of the state the days
    /// they lack: the daily prices, the sales of a UTC day and what came of
    /// the auctions followed from it. A day already there is left as it is,
    /// and so is everything about now. Says how many days were added (the
    /// prices', the sales').
    pub fn add_older(&mut self, history: History, state: State) -> (usize, usize) {
        let prices = self.history.get_or_insert_with(History::default).add_older(history);
        let mut sales = BTreeSet::new();
        for (key, old) in state.houses {
            let Some(house) = self.state.as_mut().and_then(|s| s.houses.get_mut(&key)) else { continue };
            let known: BTreeSet<i64> = house.days.iter().map(|d| d.0).collect();
            for day in old.days.into_iter().filter(|d| !known.contains(&d.0)) {
                sales.insert(day.0);
                house.days.push(day);
            }
            house.days.sort_by_key(|d| d.0);
            let known: BTreeSet<i64> = house.came.iter().map(|c| c.0).collect();
            house.came.extend(old.came.into_iter().filter(|c| !known.contains(&c.0)));
            house.came.sort_by_key(|c| (c.0, c.1, c.2));
        }
        (prices, sales.len())
    }
}

impl History {
    /// The points of the days it has none of, from an older copy; how many
    /// days that is.
    fn add_older(&mut self, older: History) -> usize {
        let mine: BTreeSet<&String> = self.days.iter().collect();
        let fresh: BTreeSet<&String> = older.days.iter().filter(|d| !mine.contains(d)).collect();
        let days: Vec<String> = mine.iter().chain(&fresh).map(|d| (*d).clone()).collect::<BTreeSet<_>>().into_iter().collect();
        let at: HashMap<&String, u32> = days.iter().enumerate().map(|(i, d)| (d, i as u32)).collect();
        let (moved, added) = (self.days.iter().map(|d| at[d]).collect::<Vec<_>>(), fresh.len());
        let from: Vec<Option<u32>> = older.days.iter().map(|d| fresh.contains(d).then(|| at[d])).collect();
        for points in self.houses.values_mut().flat_map(|items| items.values_mut()) {
            points.retain_mut(|p| moved.get(p.0 as usize).map(|i| p.0 = *i).is_some());
        }
        for (house, items) in older.houses {
            let house = self.houses.entry(house).or_default();
            for (id, points) in items {
                let kept = points.into_iter().filter_map(|p| Some(((*from.get(p.0 as usize)?)?, p.1, p.2, p.3)));
                let all = house.entry(id).or_default();
                all.extend(kept);
                all.sort_by_key(|p| p.0);
            }
            house.retain(|_, points| !points.is_empty());
        }
        self.days = days;
        added
    }
}

/// A run's files and what happened, line by line.
#[derive(Clone, Debug, Default)]
pub struct Output {
    pub index: Index,
    pub current: Current,
    pub history: History,
    pub state: State,
    pub report: Vec<String>,
}

#[derive(Clone, Debug)]
pub struct CollectOptions {
    pub regions: Vec<Region>,
    /// New item names asked per run at most.
    pub max_lookups: usize,
    /// Item icons asked per run at most.
    pub max_icons: usize,
    /// Tries after a transient failure (network, 5xx, rate limit).
    pub retries: u32,
    /// First wait after a failure, doubled each time (ms).
    pub backoff_ms: u64,
    /// Houses (and item names) read at the same time.
    pub workers: usize,
}

impl Default for CollectOptions {
    fn default() -> Self {
        CollectOptions { regions: Region::ALL.to_vec(), max_lookups: 3_000, max_icons: 3_000, retries: 3, backoff_ms: 2_000, workers: 4 }
    }
}

/// The time and the waits of a run, so tests run without sleeping.
pub trait Clock: Sync {
    fn now(&self) -> Timestamp;
    fn sleep_ms(&self, ms: u64);
    /// Whether item lookups must stop (the run's time budget is spent).
    fn out_of_time(&self) -> bool {
        false
    }
}

/// `eu-normal-alliance`.
pub fn house_key(region: Region, ruleset: &str, house: House) -> String {
    format!("{region}-{ruleset}-{}", faction(house))
}

/// The website's name of a house's side: Blackwater for the neutral one.
pub fn faction(house: House) -> &'static str {
    match house {
        House::Alliance => "alliance",
        House::Horde => "horde",
        House::Neutral => "blackwater",
    }
}

/// Auction houses no ruleset of the map names: empty since launch, kept for
/// a ruleset still to come (Hardcore opens on 4 February 2027). Asked each
/// hour; the report says when one lists auctions.
pub const RESERVED_HOUSES: [u32; 3] = [112, 115, 118];

/// The report's lines that call for a change of the house map (`houses.rs`)
/// start with this: a ruleset served that the map does not know, a reserved
/// house that lists auctions. The workflow raises them as warnings.
pub const NOTICE: &str = "NOTICE";

/// Reads every house and writes the files. Fails only when no token can be
/// had; a region or house that fails is reported and keeps its last data.
pub fn collect(http: &dyn HttpClient, creds: &Credentials, previous: Previous, opts: &CollectOptions, clock: &dyn Clock) -> Result<Output> {
    let start = clock.now();
    let mut report = Vec::new();
    let first = *opts.regions.first().ok_or_else(|| SourceError::Unsupported("no region to read".into()))?;
    let token = retry(opts, clock, || Blizzard::new(http, first).request_token(creds, start))?;
    let houses = HouseMap::default();

    let prev_state = previous.state.unwrap_or_default();
    let mut state = State {
        version: VERSION,
        houses: BTreeMap::new(),
        misses: prev_state.misses.clone(),
        icon_misses: prev_state.icon_misses.clone(),
        locale_misses: prev_state.locale_misses.clone(),
    };
    let mut current = previous.current.unwrap_or_default();
    let mut index = previous.index.unwrap_or_default();
    let mut history_points = history_map(previous.history.unwrap_or_default());
    // Houses kept from earlier runs keep their state.
    for (key, hs) in &prev_state.houses {
        state.houses.insert(key.clone(), hs.clone());
    }
    let mut served: Vec<Region> = Vec::new();

    // The houses to read: the rulesets each region serves (Korea and
    // Taiwan have no RP rulesets).
    let mut tasks: Vec<(Region, &crate::houses::RulesetHouses, House, String)> = Vec::new();
    for &region in &opts.regions {
        let b = Blizzard::new(http, region);
        match retry(opts, clock, || rulesets_served(&b, &token)) {
            Ok(Some(ids)) => {
                served.push(region);
                let known: Vec<_> = houses.rulesets.iter().filter(|rs| ids.contains(&rs.blizzard_ruleset_id)).collect();
                report.push(format!("{region}: rulesets {}", known.iter().map(|rs| rs.ruleset.as_str()).collect::<Vec<_>>().join(", ")));
                // A ruleset or a house that opened since the map was written.
                let unknown: Vec<String> = ids.iter().filter(|id| !houses.rulesets.iter().any(|rs| rs.blizzard_ruleset_id == **id)).map(u32::to_string).collect();
                if !unknown.is_empty() {
                    report.push(format!("{NOTICE} {region}: ruleset {} served but not in the house map: a new ruleset (Hardcore?) to map", unknown.join(", ")));
                }
                if let Some(rs) = known.first() {
                    for hid in RESERVED_HOUSES {
                        if let Ok(Some(n)) = retry(opts, clock, || auctions_listed(&b, &token, rs.blizzard_ruleset_id, hid)) {
                            if n > 0 {
                                report.push(format!("{NOTICE} {region}: reserved house {hid} lists {n} auctions: a new ruleset (Hardcore?) to map"));
                            }
                        }
                    }
                }
                for rs in known {
                    for house in House::ALL {
                        tasks.push((region, rs, house, house_key(region, &rs.ruleset, house)));
                    }
                }
            }
            Ok(None) => report.push(format!("{region}: does not serve WoW Forever (skipped)")),
            Err(e) => report.push(format!("{region}: unavailable ({e}); its last data are kept")),
        }
    }

    // A few houses at a time; each is aggregated as soon as it arrives and
    // its raw listings dropped, so memory holds only a few at once.
    let results = parallel(&tasks, opts.workers, |(region, rs, house, key)| {
        let started = std::time::Instant::now();
        let b = Blizzard::new(http, *region);
        let market = MarketKey::new(*region, &rs.ruleset, *house);
        let before = prev_state.houses.get(key);
        let validators = before.map(|h| h.validators.clone()).unwrap_or_default();
        let fetched = retry(opts, clock, || b.fetch_market(&token, &market, &houses, &validators));
        let secs = started.elapsed().as_secs_f64();
        match fetched {
            Ok(MarketFetch::NotModified) => HouseResult::NotModified,
            Ok(MarketFetch::Fetched(f)) => {
                let (rows, hs, note) = process_house(&f, before);
                HouseResult::Read { rows, state: Box::new(hs), note, secs }
            }
            Err(e) => HouseResult::Failed(e.to_string()),
        }
    });
    for ((_, _, _, key), result) in tasks.iter().zip(results) {
        match result {
            HouseResult::NotModified => report.push(format!("{key}: not modified since the last run")),
            HouseResult::Read { rows, state: hs, note, secs } => {
                report.push(format!("{key}: {} auctions, {} items in {secs:.1} s{note}", hs.auctions.len(), rows.len()));
                update_history(&mut history_points, key, &hs);
                current.houses.insert(key.clone(), rows);
                state.houses.insert(key.clone(), *hs);
            }
            HouseResult::Failed(e) => report.push(format!("{key}: failed ({e}); its last data are kept")),
        }
    }

    // Item names: the ones not known yet, most widely listed first; then
    // the items named before their German, French and Spanish names were
    // kept (the same document gives them, so one request each), each
    // asked again a week after a document that had none.
    let listed = listed_items(&current);
    let mut wanted: Vec<(bool, usize, ItemId)> = listed
        .iter()
        .filter_map(|(id, n)| {
            let named = index.items.get(id).is_some_and(|m| m.name.is_some());
            let due = if named {
                !index.items[id].translated() && state.locale_misses.get(id).map_or(true, |t| start - t >= META_RETRY)
            } else {
                state.misses.get(id).map_or(true, |t| start - t >= META_RETRY)
            };
            due.then_some((named, *n, *id))
        })
        .collect();
    wanted.sort_by(|a, b| a.0.cmp(&b.0).then(b.1.cmp(&a.1)).then(a.2.cmp(&b.2)));
    let ids: Vec<ItemId> = wanted.iter().take(opts.max_lookups).map(|w| w.2).collect();
    let meta_region = served.iter().copied().find(|r| *r == Region::Eu).or_else(|| served.first().copied());
    let (mut named, mut missing, mut asked, mut translated) = (0, 0, 0, 0);
    if let Some(region) = meta_region {
        let stop = std::sync::atomic::AtomicBool::new(false);
        let found = parallel(&ids, opts.workers, |id| {
            if stop.load(std::sync::atomic::Ordering::Relaxed) || clock.out_of_time() {
                return None;
            }
            let r = retry(opts, clock, || item_meta(&Blizzard::new(http, region), &token, *id));
            if r.is_err() {
                stop.store(true, std::sync::atomic::Ordering::Relaxed);
            }
            Some(r)
        });
        let mut stopped = None;
        for (id, r) in ids.iter().zip(found) {
            match r {
                None => {}
                Some(Ok(Some(mut meta))) => {
                    asked += 1;
                    // An item asked again for its other names keeps its icon.
                    if meta.icon.is_none() {
                        meta.icon = index.items.get(id).and_then(|m| m.icon.clone());
                    }
                    if meta.translated() {
                        translated += 1;
                        state.locale_misses.remove(id);
                    } else {
                        state.locale_misses.insert(*id, start);
                    }
                    index.items.insert(*id, meta);
                    state.misses.remove(id);
                    named += 1;
                }
                Some(Ok(None)) => {
                    asked += 1;
                    state.misses.insert(*id, start);
                    missing += 1;
                }
                Some(Err(e)) => {
                    asked += 1;
                    stopped.get_or_insert(format!("item names: stopped at item {id} ({e}), the rest next run"));
                }
            }
        }
        if let Some(line) = stopped {
            report.push(line);
        } else if asked < ids.len() {
            report.push("item names: out of time, the rest next run".into());
        }
    }
    report.push(format!(
        "item names: {asked} asked, {named} named ({translated} in German, French or Spanish too), {missing} unknown to the API, {} still to ask",
        wanted.len().saturating_sub(named + missing)
    ));
    if let Some(region) = meta_region {
        report.push(fetch_icons(http, region, &token, &listed, &mut index, &mut state, opts, clock, start));
    }

    let now = clock.now();
    let history = history_from(history_points, now);
    // Items no longer listed nor in the history leave the index; unknown
    // items listed now stay in it without a name.
    let mut kept: BTreeSet<ItemId> = listed.keys().copied().collect();
    for items in history.houses.values() {
        kept.extend(items.keys().copied());
    }
    index.items.retain(|id, _| kept.contains(id));
    for id in &kept {
        index.items.entry(*id).or_default();
    }
    state.misses.retain(|id, _| kept.contains(id));
    state.icon_misses.retain(|id, _| kept.contains(id));
    state.locale_misses.retain(|id, _| kept.contains(id));
    index.version = VERSION;
    index.updated = rfc3339(now);
    index.houses = current
        .houses
        .keys()
        .filter_map(|key| {
            let updated = state.houses.get(key).map(|h| rfc3339(h.taken_at)).or_else(|| index.houses.iter().find(|h| &h.key == key).map(|h| h.updated.clone()))?;
            house_info(key, updated)
        })
        .collect();
    current.updated = rfc3339(now);
    state.version = VERSION;
    Ok(Output { index, current, history, state, report })
}

pub(crate) fn retry<T>(opts: &CollectOptions, clock: &dyn Clock, mut f: impl FnMut() -> Result<T>) -> Result<T> {
    let mut attempt = 0;
    loop {
        match f() {
            Ok(v) => return Ok(v),
            Err(e) if attempt < opts.retries && transient(&e) => {
                let wait = match &e {
                    SourceError::RateLimited { retry_after_secs, .. } => (*retry_after_secs).clamp(1, 30) * 1_000,
                    _ => opts.backoff_ms.saturating_mul(1 << attempt),
                };
                clock.sleep_ms(wait);
                attempt += 1;
            }
            Err(e) => return Err(e),
        }
    }
}

fn transient(e: &SourceError) -> bool {
    match e {
        SourceError::Http(_) | SourceError::RateLimited { .. } => true,
        SourceError::Status { status, .. } => *status >= 500,
        _ => false,
    }
}

/// The rulesets a region serves for WoW Forever (its ruleset index);
/// `None` when the region does not serve Forever.
fn rulesets_served(b: &Blizzard, token: &AccessToken) -> Result<Option<Vec<u32>>> {
    let resp = b.get(token, "/data/wow/ruleset/index", &b.dynamic_namespace(), &[], None)?;
    if resp.status != 200 {
        return Ok(None);
    }
    #[derive(Deserialize)]
    struct Index {
        #[serde(default)]
        rulesets: Vec<Entry>,
    }
    #[derive(Deserialize)]
    struct Entry {
        id: u32,
    }
    let idx: Index = serde_json::from_slice(&resp.body).map_err(|e| crate::blizzard::schema(format!("ruleset index: {e}")))?;
    Ok(Some(idx.rulesets.into_iter().map(|e| e.id).collect()))
}

/// How many auctions (not commodities) house `house` lists; `None` when the
/// API does not serve it.
fn auctions_listed(b: &Blizzard, token: &AccessToken, ruleset_id: u32, house: u32) -> Result<Option<usize>> {
    let resp = b.get(token, &format!("/data/wow/ruleset/{ruleset_id}/auctions/{house}"), &b.dynamic_namespace(), &[], None)?;
    if resp.status != 200 {
        return Ok(None);
    }
    #[derive(Deserialize)]
    struct Doc {
        #[serde(default)]
        auctions: Vec<serde::de::IgnoredAny>,
    }
    let doc: Doc = serde_json::from_slice(&resp.body).map_err(|e| crate::blizzard::schema(format!("house {house}: {e}")))?;
    Ok(Some(doc.auctions.len()))
}

/// What reading one house gave.
enum HouseResult {
    NotModified,
    Read { rows: BTreeMap<ItemId, Row>, state: Box<HouseState>, note: String, secs: f64 },
    Failed(String),
}

/// `f` on every item with `workers` threads; the results in the items'
/// order.
pub(crate) fn parallel<T: Sync, R: Send>(items: &[T], workers: usize, f: impl Fn(&T) -> R + Sync) -> Vec<R> {
    use std::sync::atomic::{AtomicUsize, Ordering};
    let next = AtomicUsize::new(0);
    let out: std::sync::Mutex<Vec<Option<R>>> = std::sync::Mutex::new((0..items.len()).map(|_| None).collect());
    std::thread::scope(|scope| {
        for _ in 0..workers.clamp(1, items.len().max(1)) {
            scope.spawn(|| loop {
                let i = next.fetch_add(1, Ordering::Relaxed);
                let Some(item) = items.get(i) else { break };
                let r = f(item);
                out.lock().unwrap_or_else(|e| e.into_inner())[i] = Some(r);
            });
        }
    });
    out.into_inner().unwrap_or_else(|e| e.into_inner()).into_iter().map(|r| r.expect("every item was run")).collect()
}

/// Item icons: the named items without one, most widely listed first, at
/// most [`CollectOptions::max_icons`] a run; an item whose media gave none
/// is asked again after a week. Returns the report's line.
#[allow(clippy::too_many_arguments)]
fn fetch_icons(http: &dyn HttpClient, region: Region, token: &AccessToken, listed: &BTreeMap<ItemId, usize>, index: &mut Index, state: &mut State, opts: &CollectOptions, clock: &dyn Clock, start: Timestamp) -> String {
    let mut wanted: Vec<(usize, ItemId)> = index
        .items
        .iter()
        .filter(|(id, m)| m.name.is_some() && m.icon.is_none() && state.icon_misses.get(id).map_or(true, |t| start - t >= META_RETRY))
        .map(|(id, _)| (listed.get(id).copied().unwrap_or(0), *id))
        .collect();
    wanted.sort_by(|a, b| b.0.cmp(&a.0).then(a.1.cmp(&b.1)));
    let ids: Vec<ItemId> = wanted.iter().take(opts.max_icons).map(|w| w.1).collect();
    let stop = std::sync::atomic::AtomicBool::new(false);
    let found = parallel(&ids, opts.workers, |id| {
        if stop.load(std::sync::atomic::Ordering::Relaxed) || clock.out_of_time() {
            return None;
        }
        let r = retry(opts, clock, || item_icon(&Blizzard::new(http, region), token, *id));
        if r.is_err() {
            stop.store(true, std::sync::atomic::Ordering::Relaxed);
        }
        Some(r)
    });
    let (mut asked, mut got, mut none) = (0, 0, 0);
    let mut stopped = None;
    for (id, r) in ids.iter().zip(found) {
        match r {
            None => {}
            Some(Ok(Some(icon))) => {
                asked += 1;
                got += 1;
                state.icon_misses.remove(id);
                if let Some(m) = index.items.get_mut(id) {
                    m.icon = Some(icon);
                }
            }
            Some(Ok(None)) => {
                asked += 1;
                none += 1;
                state.icon_misses.insert(*id, start);
            }
            Some(Err(e)) => {
                asked += 1;
                stopped.get_or_insert(format!(" (stopped at item {id}: {e})"));
            }
        }
    }
    format!("item icons: {asked} asked, {got} found, {none} without one, {} still to ask{}", wanted.len().saturating_sub(got + none), stopped.unwrap_or_default())
}

/// An item's icon from its media document, in Forever's own catalogue or
/// the classic era's: the image's file name only. `None` when neither has
/// one.
fn item_icon(b: &Blizzard, token: &AccessToken, id: ItemId) -> Result<Option<String>> {
    for namespace in [b.static_namespace(), format!("static-classic1x-{}", b.region)] {
        let resp = b.get(token, &format!("/data/wow/media/item/{id}"), &namespace, &[], None)?;
        if resp.status == 404 {
            continue;
        }
        if resp.status != 200 {
            return Err(SourceError::Status { service: "Blizzard API", status: resp.status, what: format!("item media {id}") });
        }
        if let Some(icon) = parse_icon(&resp.body) {
            return Ok(Some(icon));
        }
    }
    Ok(None)
}

/// The icon's file name in an item media document (`assets`, key `icon`,
/// an address on Blizzard's image service ending in `/<name>.jpg`): only
/// lowercase letters, digits, `_` and `-`, at most 96 characters, so that
/// nothing else ever goes into an address.
pub fn parse_icon(body: &[u8]) -> Option<String> {
    let v: serde_json::Value = serde_json::from_slice(body).ok()?;
    let url = v["assets"].as_array()?.iter().find(|a| a["key"].as_str() == Some("icon"))?["value"].as_str()?;
    let rest = url.strip_prefix("https://render.worldofwarcraft.com/")?;
    let file = rest.rsplit('/').next()?;
    let name = file.strip_suffix(".jpg").or_else(|| file.strip_suffix(".png"))?.to_ascii_lowercase();
    (!name.is_empty() && name.len() <= 96 && name.bytes().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == b'_' || c == b'-')).then_some(name)
}

/// An item's name and kind, from Forever's own catalogue or, for the items
/// it does not know, the classic era's (the same ids). `None` when neither
/// knows it.
fn item_meta(b: &Blizzard, token: &AccessToken, id: ItemId) -> Result<Option<ItemMeta>> {
    for namespace in [b.static_namespace(), format!("static-classic1x-{}", b.region)] {
        let resp = b.get(token, &format!("/data/wow/item/{id}"), &namespace, &[], None)?;
        if resp.status == 404 {
            continue;
        }
        return parse_meta(&resp.body).map(Some);
    }
    Ok(None)
}

/// The published index ([`PUBLISHED_INDEX`]), downloaded and read: the
/// items' names in English, Italian, German, French and Spanish, for the
/// app's store. Every hop of GitHub's download redirect is checked against
/// the allowlist ([`crate::check_url`]); nothing about the player is sent.
pub fn published_index(http: &dyn HttpClient) -> Result<Index> {
    let resp = crate::updates::get(http, PUBLISHED_INDEX, PUBLISHED_MAX, "application/octet-stream")?;
    parse_published_index(&resp.body)
}

/// An `index.json`, gzipped (as published) or not, read up to
/// [`PUBLISHED_MAX`] bytes.
pub fn parse_published_index(body: &[u8]) -> Result<Index> {
    use std::io::Read;
    let bad = |detail: String| SourceError::Schema { service: "market data", detail };
    let json = if body.starts_with(&[0x1f, 0x8b]) {
        let mut out = Vec::new();
        flate2::read::GzDecoder::new(body).take(PUBLISHED_MAX as u64 + 1).read_to_end(&mut out).map_err(|e| bad(format!("index.json.gz: {e}")))?;
        if out.len() > PUBLISHED_MAX {
            return Err(bad("index.json.gz: too large".into()));
        }
        out
    } else {
        body.to_vec()
    };
    let index: Index = serde_json::from_slice(&json).map_err(|e| bad(format!("index.json: {e}")))?;
    if index.version != VERSION {
        return Err(bad(format!("index.json: version {}", index.version)));
    }
    Ok(index)
}

/// An item document asked without a locale: its texts are objects keyed by
/// locale (`en_US`, `it_IT`, `de_DE`, `fr_FR`, `es_ES`, `es_MX`…), or plain
/// strings when a locale was asked. A German, French or Spanish name the
/// same as the English one is left out.
pub fn parse_meta(body: &[u8]) -> Result<ItemMeta> {
    let v: serde_json::Value = serde_json::from_slice(body).map_err(|e| crate::blizzard::schema(format!("item: {e}")))?;
    if v["id"].as_u64().is_none() {
        return Err(crate::blizzard::schema("item without id".into()));
    }
    let english = |x: &serde_json::Value, max: usize| -> Option<String> {
        let s = match x {
            serde_json::Value::String(s) => Some(s.as_str()),
            serde_json::Value::Object(m) => ["en_US", "en_GB"].iter().find_map(|l| m.get(*l).and_then(|s| s.as_str())),
            _ => None,
        }?;
        let s = clean_text(s, max);
        (!s.is_empty()).then_some(s)
    };
    let local = |locales: &[&str]| match &v["name"] {
        serde_json::Value::Object(m) => {
            locales.iter().find_map(|l| m.get(*l).and_then(|s| s.as_str())).map(|s| clean_text(s, MAX_NAME)).filter(|s| !s.is_empty())
        }
        _ => None,
    };
    let name = english(&v["name"], MAX_NAME);
    let other = |locales: &[&str]| local(locales).filter(|s| Some(s) != name.as_ref());
    Ok(ItemMeta {
        name_it: local(&["it_IT"]),
        name_de: other(&["de_DE"]),
        name_fr: other(&["fr_FR"]),
        name_es: other(&["es_ES", "es_MX"]),
        name,
        quality: v["quality"]["type"].as_str().and_then(Quality::parse).map(Quality::index),
        class: english(&v["item_class"]["name"], 64),
        subclass: english(&v["item_subclass"]["name"], 64),
        vendor: v["sell_price"].as_i64().filter(|p| *p >= 0),
        stack: (v["is_stackable"].as_bool() == Some(false)).then_some(1),
        icon: None,
    })
}

fn band(t: TimeLeft) -> u8 {
    match t {
        TimeLeft::Short => 0,
        TimeLeft::Medium => 1,
        TimeLeft::Long => 2,
        TimeLeft::VeryLong => 3,
    }
}

fn from_band(b: u8) -> TimeLeft {
    match b {
        0 => TimeLeft::Short,
        1 => TimeLeft::Medium,
        2 => TimeLeft::Long,
        _ => TimeLeft::VeryLong,
    }
}

fn unpack(auctions: &[(u64, ItemId, u64, i64, u8)]) -> Vec<RawAuction> {
    auctions
        .iter()
        .map(|&(id, item_id, quantity, unit_price, tl)| RawAuction { id, item_id, variant: String::new(), quantity, unit_price, time_left: from_band(tl) })
        .collect()
}

/// One house's new scan: its rows, its next state and a note for the
/// report.
fn process_house(f: &FetchedMarket, before: Option<&HouseState>) -> (BTreeMap<ItemId, Row>, HouseState, String) {
    let taken_at = f.snapshot.taken_at;
    let raw: Vec<&RawAuction> = f.raw.as_deref().unwrap_or_default().iter().filter(|a| a.variant.is_empty()).collect();
    let packed: Vec<(u64, ItemId, u64, i64, u8)> = raw.iter().map(|a| (a.id, a.item_id, a.quantity, a.unit_price, band(a.time_left))).collect();
    let quotes: Vec<&PriceQuote> = f.snapshot.quotes.iter().filter(|q| q.is_base()).collect();
    let new_scan = before.map_or(true, |b| taken_at > b.taken_at);

    let mut sales: Vec<(Timestamp, i64, BTreeMap<ItemId, u64>)> =
        before.map(|b| b.sales.iter().filter(|s| s.0 > taken_at - SALES_KEEP).cloned().collect()).unwrap_or_default();
    let mut days: Vec<SalesDay> = before.map(|b| b.days.clone()).unwrap_or_default();
    let mut note = String::new();
    // The two scans when they can be read against each other.
    let mut compared: Option<(Vec<RawAuction>, Vec<RawAuction>)> = None;
    if let Some(b) = before.filter(|_| new_scan) {
        let elapsed = taken_at - b.taken_at;
        let previous = unpack(&b.auctions);
        let current: Vec<RawAuction> = unpack(&packed);
        if elapsed > MAX_GAP {
            note = format!(", {} h since the last scan: no sales compared", elapsed / 3_600);
        } else if let Some(why) = scan_anomaly(&previous, &current) {
            note = format!(", scan {why}: no sales compared");
        } else {
            let counts = sale_counts(&previous, &current, elapsed);
            sales.push((taken_at, elapsed, counts.iter().map(|s| (s.item_id, s.units)).collect()));
            add_to_day(&mut days, taken_at - elapsed, taken_at, &counts);
            compared = Some((previous, current));
        }
    }
    let today = taken_at.div_euclid(DAY);
    days.retain(|d| d.0 >= today - SALES_DAYS as i64 && d.0 <= today);
    let per_day = sales_per_day(&sales, taken_at);
    if per_day.is_none() {
        note.push_str(", sales not measured yet");
    }
    let week = week_of(&days, today);

    let day = utc_day(taken_at);
    let same_day = before.is_some_and(|b| b.day == day);
    let mut samples = if same_day { before.map(|b| b.samples.clone()).unwrap_or_default() } else { BTreeMap::new() };
    let mut day_min = if same_day { before.map(|b| b.day_min.clone()).unwrap_or_default() } else { BTreeMap::new() };
    if new_scan {
        for q in &quotes {
            samples.entry(q.item_id).or_default().push((q.market_value, q.quantity));
            let m = day_min.entry(q.item_id).or_insert(q.min_buyout);
            *m = (*m).min(q.min_buyout);
        }
    }

    let rows: BTreeMap<ItemId, Row> = quotes
        .iter()
        .map(|q| {
            let sold = per_day.as_ref().map(|(units, share)| round1(units.get(&q.item_id).copied().unwrap_or(0) as f64 / share));
            let sales = week.as_ref().and_then(|w| w.of(q.item_id)).map(|d| (round1(d.median), d.low.map(round1), d.high.map(round1), d.auctions, d.days));
            (q.item_id, Row { market: q.market_value, min: q.min_buyout, quantity: q.quantity, auctions: q.auctions, sold, sales })
        })
        .collect();
    let (followed, came) = match before {
        Some(b) if new_scan => {
            let usual: HashMap<ItemId, f64> = rows.iter().filter_map(|(id, r)| Some((*id, r.sold_per_day()?))).collect();
            let (previous, current) = compared.as_ref().map_or((&[][..], &[][..]), |(p, c)| (p, c));
            followed::follow(&b.followed, &b.came, previous, b.taken_at, current, taken_at, &usual, compared.is_some())
        }
        Some(b) => (b.followed.clone(), b.came.clone()),
        None => Default::default(),
    };
    let state = HouseState { taken_at, validators: f.validators.clone(), auctions: packed, sales, days, day, samples, day_min, followed, came };
    (rows, state, note)
}

/// The sales between two scans added to their day (the UTC day of the
/// interval's middle): its share of the day by the hours' rhythm, its
/// units and auctions by item. Days stay in order.
fn add_to_day(days: &mut Vec<SalesDay>, from: Timestamp, to: Timestamp, counts: &[SaleCount]) {
    let day = (from + (to - from) / 2).div_euclid(DAY);
    let i = match days.iter().position(|d| d.0 >= day) {
        Some(i) if days[i].0 == day => i,
        Some(i) => {
            days.insert(i, (day, 0.0, BTreeMap::new()));
            i
        }
        None => {
            days.push((day, 0.0, BTreeMap::new()));
            days.len() - 1
        }
    };
    let d = &mut days[i];
    d.1 = ((d.1 + rhythm_share(from, to)) * 10_000.0).round() / 10_000.0;
    for c in counts {
        let e = d.2.entry(c.item_id).or_insert((0, 0));
        e.0 += c.units;
        e.1 += c.auctions;
    }
}

/// The days the sales a day of a house rest on: the last
/// [`SALES_DAYS`] of those whose scans covered half a day's sales (today
/// among them once it has), oldest first.
struct Week<'a> {
    days: Vec<&'a SalesDay>,
}

impl Week<'_> {
    /// An item's figure over the week (0 sold when it sold on none of its
    /// days).
    fn of(&self, item: ItemId) -> Option<DailySales> {
        let per_day: Vec<(f64, u64, u32)> = self.days.iter().map(|d| d.2.get(&item).map_or((d.1, 0, 0), |&(units, auctions)| (d.1, units, auctions))).collect();
        daily_sales(&per_day)
    }
}

/// [`Week`] of a house's days on day `today`; `None` without a day that
/// counts.
fn week_of(days: &[SalesDay], today: i64) -> Option<Week<'_>> {
    let mut kept: Vec<&SalesDay> = days.iter().filter(|d| d.0 <= today && d.1 >= DAY_MIN_SHARE).collect();
    kept.sort_by_key(|d| d.0);
    let kept = kept.split_off(kept.len().saturating_sub(SALES_DAYS));
    (!kept.is_empty()).then_some(Week { days: kept })
}

/// The sales a day of a house's items as they were known at the end of UTC
/// day `day` (days since 1970-01-01), from the days its state still holds:
/// the median of the seven up to it, `least` of them at least; only the
/// items that sold `at_least` a day or more. `None` while that day is not
/// over in the state, or with too few days before it.
pub fn sold_known(house: &HouseState, day: i64, least: usize, at_least: f64) -> Option<BTreeMap<ItemId, f64>> {
    if house.taken_at.div_euclid(DAY) <= day {
        return None;
    }
    let week = week_of(&house.days, day).filter(|w| w.days.len() >= least)?;
    let items: BTreeSet<ItemId> = week.days.iter().flat_map(|d| d.2.keys().copied()).collect();
    Some(items.into_iter().filter_map(|id| Some((id, round1(week.of(id)?.median)))).filter(|(_, sold)| *sold >= at_least).collect())
}

/// Units sold by item over the last day and the share of a day's sales
/// observed (by the hours' rhythm), when at least [`SALES_MIN_OBSERVED`]
/// of comparable scans exist.
fn sales_per_day(sales: &[(Timestamp, i64, BTreeMap<ItemId, u64>)], now: Timestamp) -> Option<(BTreeMap<ItemId, u64>, f64)> {
    let recent: Vec<_> = sales.iter().filter(|s| s.0 > now - SALES_WINDOW).collect();
    let observed: i64 = recent.iter().map(|s| s.1).sum();
    if observed < SALES_MIN_OBSERVED {
        return None;
    }
    let share: f64 = recent.iter().map(|s| rhythm_share(s.0 - s.1, s.0)).sum();
    let mut units: BTreeMap<ItemId, u64> = BTreeMap::new();
    for s in recent {
        for (id, n) in &s.2 {
            *units.entry(*id).or_default() += n;
        }
    }
    Some((units, share))
}

fn round1(x: f64) -> f64 {
    (x * 10.0).round() / 10.0
}

/// The middle value (the lower of the two middle ones for an even count).
fn median<T: Copy + Ord>(mut v: Vec<T>) -> Option<T> {
    if v.is_empty() {
        return None;
    }
    v.sort_unstable();
    Some(v[(v.len() - 1) / 2])
}

type Points = BTreeMap<String, BTreeMap<ItemId, BTreeMap<String, (i64, i64, u64)>>>;

fn history_map(h: History) -> Points {
    let mut out: Points = BTreeMap::new();
    for (house, items) in h.houses {
        for (id, points) in items {
            for (i, market, min, qty) in points {
                if let Some(day) = h.days.get(i as usize) {
                    out.entry(house.clone()).or_default().entry(id).or_default().insert(day.clone(), (market, min, qty));
                }
            }
        }
    }
    out
}

/// Today's point of every item the house listed today.
fn update_history(points: &mut Points, key: &str, hs: &HouseState) {
    let house = points.entry(key.to_string()).or_default();
    for (id, samples) in &hs.samples {
        let (Some(market), Some(qty), Some(min)) =
            (median(samples.iter().map(|s| s.0).collect()), median(samples.iter().map(|s| s.1).collect()), hs.day_min.get(id))
        else {
            continue;
        };
        house.entry(*id).or_default().insert(hs.day.clone(), (market, *min, qty));
    }
}

/// The history file: the days from 89 days before `now`'s to `now`'s (or
/// from the first day with a point), and the points within them.
fn history_from(points: Points, now: Timestamp) -> History {
    let today = now.div_euclid(DAY);
    let first_kept = today - (HISTORY_DAYS - 1);
    let earliest = points
        .values()
        .flat_map(|items| items.values())
        .flat_map(|p| p.keys())
        .filter_map(|d| day_number(d))
        .filter(|d| *d >= first_kept && *d <= today)
        .min()
        .unwrap_or(today);
    let days: Vec<String> = (earliest..=today).map(|d| utc_day(d * DAY)).collect();
    let mut houses: BTreeMap<String, BTreeMap<ItemId, Vec<Point>>> = BTreeMap::new();
    for (house, items) in points {
        let mut out: BTreeMap<ItemId, Vec<Point>> = BTreeMap::new();
        for (id, by_day) in items {
            let kept: Vec<Point> = by_day
                .into_iter()
                .filter_map(|(day, (m, lo, q))| {
                    let n = day_number(&day)?;
                    (n >= earliest && n <= today).then(|| ((n - earliest) as u32, m, lo, q))
                })
                .collect();
            if !kept.is_empty() {
                out.insert(id, kept);
            }
        }
        if !out.is_empty() {
            houses.insert(house, out);
        }
    }
    History { days, houses }
}

/// Items listed now, with in how many houses.
fn listed_items(current: &Current) -> BTreeMap<ItemId, usize> {
    let mut out: BTreeMap<ItemId, usize> = BTreeMap::new();
    for items in current.houses.values() {
        for id in items.keys() {
            *out.entry(*id).or_default() += 1;
        }
    }
    out
}

fn house_info(key: &str, updated: String) -> Option<HouseInfo> {
    let (region, rest) = key.split_once('-')?;
    let (ruleset, faction) = rest.rsplit_once('-')?;
    Some(HouseInfo { key: key.to_string(), region: region.to_string(), ruleset: ruleset.to_string(), faction: faction.to_string(), updated })
}

/// `YYYY-MM-DD` (UTC) of a timestamp.
pub fn utc_day(t: Timestamp) -> String {
    let (y, m, d) = civil(t.div_euclid(DAY));
    format!("{y:04}-{m:02}-{d:02}")
}

/// RFC 3339 (UTC, whole seconds) of a timestamp.
pub fn rfc3339(t: Timestamp) -> String {
    let s = t.rem_euclid(DAY);
    format!("{}T{:02}:{:02}:{:02}Z", utc_day(t), s / 3_600, s / 60 % 60, s % 60)
}

/// Days since 1970-01-01 of a `YYYY-MM-DD` day.
fn day_number(s: &str) -> Option<i64> {
    let mut parts = s.splitn(3, '-');
    let y: i64 = parts.next()?.parse().ok()?;
    let m: i64 = parts.next()?.parse().ok()?;
    let d: i64 = parts.next()?.parse().ok()?;
    ((1..=12).contains(&m) && (1..=31).contains(&d)).then(|| days_from_civil(y, m, d))
}

/// (year, month, day) of a day number (H. Hinnant).
fn civil(days: i64) -> (i64, i64, i64) {
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    (yoe + era * 400 + i64::from(m <= 2), m, d)
}

/// Fictional data in the files' shape, for building and testing the website
/// without the API: `items` invented items over six houses in two regions
/// and `days` days ending on `now`'s. Deterministic.
pub fn synthetic(items: usize, days: usize, now: Timestamp) -> (Index, Current, History) {
    let mut rng = 0x2545_f491_4f6c_dd1d_u64;
    let mut next = move || {
        rng ^= rng << 13;
        rng ^= rng >> 7;
        rng ^= rng << 17;
        rng
    };
    const FIRST: [&str; 12] = ["Ember", "Frost", "Gloam", "Sun", "Moon", "Storm", "Thorn", "Ash", "Brine", "Dusk", "Iron", "Silk"];
    const SECOND: [&str; 12] = ["Essence", "Dust", "Bloom", "Ore", "Bar", "Cloth", "Hide", "Oil", "Draught", "Shard", "Leaf", "Scale"];
    const CLASSES: [(&str, &str); 6] =
        [("Trade Goods", "Herb"), ("Trade Goods", "Metal & Stone"), ("Trade Goods", "Cloth"), ("Consumable", "Potion"), ("Trade Goods", "Enchanting"), ("Recipe", "Alchemy")];
    let houses: Vec<String> = ["eu", "us"]
        .iter()
        .flat_map(|r| ["normal-alliance", "normal-horde", "normal-blackwater"].iter().map(move |h| format!("{r}-{h}")))
        .collect();
    let today = now.div_euclid(DAY);
    let first_day = today - days.max(1) as i64 + 1;
    let mut index = Index { version: VERSION, updated: rfc3339(now), houses: Vec::new(), items: BTreeMap::new() };
    let mut current = Current { updated: rfc3339(now), houses: BTreeMap::new() };
    let mut history = History { days: (first_day..=today).map(|d| utc_day(d * DAY)).collect(), houses: BTreeMap::new() };
    for k in &houses {
        index.houses.extend(house_info(k, rfc3339(now - (next() % 3_000) as i64)));
    }
    for i in 0..items {
        let id = 900_001 + i as ItemId;
        let (class, subclass) = CLASSES[i % CLASSES.len()];
        let name = format!("{} {} (demo)", FIRST[i % FIRST.len()], SECOND[(i / FIRST.len()) % SECOND.len()]);
        index.items.insert(
            id,
            ItemMeta {
                name: Some(name),
                quality: Some((next() % 4) as u8),
                class: Some(class.into()),
                subclass: Some(subclass.into()),
                vendor: Some((next() % 2_000) as i64),
                stack: Some([1, 5, 10, 20][(next() % 4) as usize]),
                ..Default::default()
            },
        );
        let base = 50 + (next() % 50_000) as i64;
        for (h, key) in houses.iter().enumerate() {
            if next() % 5 == 0 {
                continue; // not every item is listed at every house
            }
            let factor = if key.ends_with("blackwater") { 1.15 } else { 1.0 + h as f64 * 0.02 };
            let mut price = base as f64 * factor;
            let mut points = Vec::new();
            for d in 0..days.max(1) {
                price *= 1.0 + ((next() % 1_001) as f64 / 1_000.0 - 0.5) * 0.12;
                price = price.max(1.0);
                if next() % 9 == 0 {
                    continue; // a day without listings
                }
                let market = price.round() as i64;
                let min = (price * 0.9).round().max(1.0) as i64;
                points.push((d as u32, market, min, 1 + next() % 400));
            }
            if let Some(&(_, market, min, qty)) = points.last() {
                let sold = (next() % 3 != 0).then(|| round1((next() % 2_000) as f64 / 10.0));
                let sales = sold.map(|s: f64| (round1(s * 0.9), Some(round1(s * 0.6)), Some(round1(s * 1.4)), (s * 7.0) as u32, 7));
                current.houses.entry(key.clone()).or_default().insert(id, Row { market, min, quantity: qty, auctions: 1 + (qty / 7) as u32, sold, sales });
            }
            if !points.is_empty() {
                history.houses.entry(key.clone()).or_default().insert(id, points);
            }
        }
    }
    (index, current, history)
}

#[cfg(test)]
mod tests;
