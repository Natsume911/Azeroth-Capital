//! auctionhouse.tk.gg: a free hobby project with an open, keyless JSON API
//! built from Blizzard's hourly auction snapshots of every WoW Forever house
//! (EU and US, five rulesets, Alliance, Horde and Blackwater). Besides the
//! prices of every hour it infers the sales of each house, conservatively:
//! an auction that could have run out of time is never counted as sold, so
//! the volumes are a floor, not an exact count; on non-commodities (gear and
//! the like) every sale is an estimate.
//!
//! Endpoints read (documented at https://auctionhouse.tk.gg/data):
//! * `/api/markets`: every house with the time of its latest snapshot;
//! * `/api/m/{key}?v={snapshot}`: every item of one house, with the last 24
//!   hours (the cheapest ask and the units sold, hour by hour);
//! * `/api/m/{key}/item/{id}?hours=N&v={snapshot}`: one item's hourly
//!   history (up to 720 hours) and its daily candles since the site began.
//!
//! Fair use, as the site asks: at most one overview per house per hour,
//! with the versioned URL; item histories one at a time and spaced
//! ([`ITEM_GAP`]), never a loop over thousands; no guarantees; a link back
//! is appreciated. The data is derived from Blizzard's Battle.net API; the
//! site is not affiliated with Blizzard. Requests carry a generic User-Agent
//! ([`USER_AGENT`]) and nothing about the player: the market key is the
//! same information the other price requests carry.

use std::time::Duration;

use serde_json::Value;

pub use capital_core::auctions::DayCandle;
use capital_core::item::{ItemInfo, Quality};
use capital_core::market::{MarketKey, Region};
use capital_core::money::Copper;
use capital_core::{ItemId, Timestamp};

use crate::houses::HouseMap;
use crate::http::{HttpClient, HttpRequest, HttpResponse};
use crate::{check_url, Result, SourceError};

const SERVICE: &str = "auctionhouse.tk.gg";
pub const BASE: &str = "https://auctionhouse.tk.gg";
/// The page the credit links to.
pub const HOME: &str = "https://auctionhouse.tk.gg";
/// A generic User-Agent: no project, player or character name.
pub const USER_AGENT: &str = "Mozilla/5.0 (compatible)";
/// The shortest time between two item histories.
pub const ITEM_GAP: Duration = Duration::from_millis(2_500);
/// The longest hourly history the site gives (30 days).
pub const MAX_HOURS: u32 = 720;
/// Hours in an overview.
pub const OVERVIEW_HOURS: usize = 24;
/// The largest overview accepted (a busy house is a few MB).
const OVERVIEW_MAX_BODY: usize = 48 * 1024 * 1024;
/// Prices and units beyond these are not data.
const MAX_PRICE: i64 = 1_000_000_000_000;
const MAX_UNITS: u64 = 1_000_000_000;

/// The site's key of a house: `{region}-2-{house id}` (only EU and US).
pub fn market_key(market: &MarketKey, houses: &HouseMap) -> Option<String> {
    if !matches!(market.region, Region::Eu | Region::Us) {
        return None;
    }
    let id = houses.get(&market.ruleset)?.house_id(market.house);
    Some(format!("{}-2-{id}", market.region.as_str()))
}

/// Whether a text is a market key the site uses (`eu-2-119`).
pub fn is_key(key: &str) -> bool {
    let mut parts = key.split('-');
    let (Some(region), Some(two), Some(house), None) = (parts.next(), parts.next(), parts.next(), parts.next()) else { return false };
    matches!(region, "eu" | "us") && two == "2" && (2..=4).contains(&house.len()) && house.bytes().all(|b| b.is_ascii_digit())
}

/// The page of an item at a house on the site.
pub fn item_url(key: &str, id: ItemId) -> String {
    format!("{HOME}/m/{key}/{id}")
}

/// One house of `/api/markets`.
#[derive(Clone, Debug, PartialEq)]
pub struct TkHouse {
    pub key: String,
    /// Time of the latest snapshot taken in (Blizzard's Last-Modified),
    /// seconds; `None` before the first.
    pub snapshot: Option<Timestamp>,
    pub listings: Option<u64>,
    /// Hourly snapshots in the last 24 hours.
    pub hours: Option<u32>,
}

/// One item of an overview: its numbers now and its last 24 hours.
#[derive(Clone, Debug, PartialEq)]
pub struct OverviewItem {
    pub id: ItemId,
    /// A non-commodity (gear and the like): its sales are estimates only.
    pub estimate_only: bool,
    pub ask: Option<Copper>,
    pub listed: u64,
    pub listings: u32,
    pub median: Option<Copper>,
    /// Units sold over the last 24 hours (`None`: no hour could be compared).
    pub sold_24h: Option<u64>,
    pub value_24h: Option<Copper>,
    /// The part of `sold_24h` confirmed (partial fills and what went below
    /// them).
    pub sure_24h: Option<u64>,
    /// Hours of compared snapshots in the window.
    pub flow_hours: Option<u32>,
    /// Mean units listed over the 24 hours.
    pub avg_listed: Option<u64>,
    /// Units listed within 5 % of the ask (`depth5`): where a new listing
    /// at the ask stands.
    pub near: Option<u64>,
    /// Units newly listed, and units that ran out of time, over the 24
    /// hours.
    pub added_24h: Option<u64>,
    pub expired_24h: Option<u64>,
    /// The cheapest ask of each of the last 24 hours, oldest first.
    pub asks: Vec<Option<Copper>>,
    /// The units sold in each of the last 24 hours, oldest first (`None`:
    /// the hour could not be compared, or the item was not listed).
    pub sold: Vec<Option<u64>>,
    /// What the site says of the item (name, quality, class, merchant
    /// price), when it has looked it up.
    pub info: Option<ItemInfo>,
}

impl OverviewItem {
    /// The mean price paid over the 24 hours, else the ask.
    pub fn price_paid(&self) -> Option<Copper> {
        match (self.value_24h, self.sold_24h) {
            (Some(v), Some(n)) if n > 0 && v > 0 => Some((v as f64 / n as f64).round() as Copper),
            _ => self.ask,
        }
    }
}

/// `/api/m/{key}`: every item listed at one house.
#[derive(Clone, Debug, PartialEq)]
pub struct Overview {
    pub key: String,
    /// The snapshot's time, seconds.
    pub taken_at: Timestamp,
    /// Hourly snapshots in the 24-hour window.
    pub hours: u32,
    pub items: Vec<OverviewItem>,
}

impl Overview {
    /// The hour (its start, UTC) of slot `i` of the 24 (0 the oldest, 23
    /// the snapshot's own).
    pub fn slot_hour(&self, i: usize) -> Timestamp {
        hour_of(self.taken_at - (OVERVIEW_HOURS - 1 - i.min(OVERVIEW_HOURS - 1)) as i64 * 3_600)
    }

    /// The slots in which the house's snapshots could be compared (some
    /// item has a figure of units sold there): the hours its sales cover.
    pub fn compared_slots(&self) -> Vec<usize> {
        (0..OVERVIEW_HOURS).filter(|i| self.items.iter().any(|it| it.sold.get(*i).copied().flatten().is_some())).collect()
    }
}

/// The start of the UTC hour a moment falls in: the hourly figures of the
/// site are keyed by it, so the same hour read from two overviews is one.
pub fn hour_of(at: Timestamp) -> Timestamp {
    at.div_euclid(3_600) * 3_600
}

/// One hour of an item's history.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct HourPoint {
    /// The snapshot's time, seconds.
    pub at: Timestamp,
    pub ask: Option<Copper>,
    pub listed: Option<u64>,
    /// Units bought since the snapshot before (`None`: no snapshot close
    /// enough to compare).
    pub sold: Option<u64>,
    pub value: Option<Copper>,
    pub sure: Option<u64>,
    /// Units listed within 5 % of the ask (`depth5`).
    pub near: Option<u64>,
}

/// `/api/m/{key}/item/{id}`: one item's hours and days.
#[derive(Clone, Debug, PartialEq)]
pub struct ItemHistory {
    pub key: String,
    pub item_id: ItemId,
    pub hours: Vec<HourPoint>,
    pub daily: Vec<DayCandle>,
    /// When the house's sales began to be inferred by the current rules
    /// (`method.since`); the hours before overstate volume in slow markets.
    pub method_since: Option<Timestamp>,
}

pub struct Tk<'a> {
    http: &'a dyn HttpClient,
}

impl<'a> Tk<'a> {
    pub fn new(http: &'a dyn HttpClient) -> Self {
        Tk { http }
    }

    fn get(&self, path: &str, max_body: usize) -> Result<HttpResponse> {
        let url = format!("{BASE}{path}");
        check_url(&url)?;
        let req = HttpRequest::get(url).header("User-Agent", USER_AGENT).header("Accept-Encoding", "gzip").max_body(max_body);
        let resp = self.http.send(&req)?;
        match resp.status {
            200 => Ok(resp),
            429 => Err(SourceError::RateLimited {
                service: SERVICE,
                retry_after_secs: resp.header("retry-after").and_then(|v| v.trim().parse().ok()).unwrap_or(3_600),
            }),
            s => Err(SourceError::Status { service: SERVICE, status: s, what: path.split('?').next().unwrap_or_default().to_string() }),
        }
    }

    /// `/api/markets`.
    pub fn fetch_markets(&self) -> Result<Vec<TkHouse>> {
        parse_markets(&self.get("/api/markets", crate::http::DEFAULT_MAX_BODY)?.body)
    }

    /// The overview of a house, as it came (for a cache), at the snapshot
    /// `snapshot` (the versioned URL) when known.
    pub fn overview_body(&self, key: &str, snapshot: Option<Timestamp>) -> Result<Vec<u8>> {
        if !is_key(key) {
            return Err(SourceError::Unsupported(format!("not a market key of {SERVICE}")));
        }
        let path = match snapshot {
            Some(t) => format!("/api/m/{key}?v={}", t * 1_000),
            None => format!("/api/m/{key}"),
        };
        Ok(self.get(&path, OVERVIEW_MAX_BODY)?.body)
    }

    pub fn fetch_overview(&self, key: &str, snapshot: Option<Timestamp>) -> Result<Overview> {
        parse_overview(&self.overview_body(key, snapshot)?, key)
    }

    /// One item's history as it came: `hours` hours (1 to 720) and its
    /// daily candles. One at a time: the caller spaces them by
    /// [`ITEM_GAP`].
    pub fn item_body(&self, key: &str, id: ItemId, hours: u32, snapshot: Option<Timestamp>) -> Result<Vec<u8>> {
        if !is_key(key) || id == 0 {
            return Err(SourceError::Unsupported(format!("not a market key or item of {SERVICE}")));
        }
        let hours = hours.clamp(1, MAX_HOURS);
        let path = match snapshot {
            Some(t) => format!("/api/m/{key}/item/{id}?hours={hours}&v={}", t * 1_000),
            None => format!("/api/m/{key}/item/{id}?hours={hours}"),
        };
        Ok(self.get(&path, crate::http::DEFAULT_MAX_BODY)?.body)
    }

    pub fn fetch_item(&self, key: &str, id: ItemId, hours: u32, snapshot: Option<Timestamp>) -> Result<ItemHistory> {
        parse_item(&self.item_body(key, id, hours, snapshot)?, key, id)
    }
}

fn schema(detail: impl Into<String>) -> SourceError {
    SourceError::Schema { service: SERVICE, detail: detail.into() }
}

/// Milliseconds to seconds, for a time that is one.
fn secs(v: Option<&Value>) -> Option<Timestamp> {
    v.and_then(Value::as_i64).filter(|t| *t > 0).map(|t| t / 1_000)
}

fn price(v: Option<&Value>) -> Option<Copper> {
    v.and_then(Value::as_i64).filter(|p| *p > 0 && *p < MAX_PRICE)
}

fn units(v: Option<&Value>) -> Option<u64> {
    v.and_then(Value::as_u64).filter(|n| *n < MAX_UNITS)
}

/// The house's key as the document gives it, checked against the one asked.
fn check_house(doc: &Value, key: &str) -> Result<()> {
    let got = doc.get("house").and_then(|h| h.get("key")).and_then(Value::as_str).unwrap_or_default();
    if got != key {
        let shown = format!("{:?}", got.chars().take(24).collect::<String>());
        return Err(schema(format!("asked for {key} but received {shown}")));
    }
    Ok(())
}

/// Parses `/api/markets`.
pub fn parse_markets(body: &[u8]) -> Result<Vec<TkHouse>> {
    let doc: Value = serde_json::from_slice(body).map_err(|e| schema(format!("markets: {e}")))?;
    let houses = doc.get("houses").and_then(Value::as_array).ok_or_else(|| schema("markets: `houses` missing"))?;
    let out: Vec<TkHouse> = houses
        .iter()
        .filter_map(|h| {
            let key = h.get("key").and_then(Value::as_str).filter(|k| is_key(k))?.to_string();
            Some(TkHouse {
                key,
                snapshot: secs(h.get("snapshot")),
                listings: units(h.get("listings")),
                hours: h.get("hours").and_then(Value::as_u64).and_then(|v| u32::try_from(v).ok()),
            })
        })
        .collect();
    if out.is_empty() {
        return Err(schema("markets: no house"));
    }
    Ok(out)
}

/// Parses `/api/m/{key}`. The numbers of each item are positional, named
/// in `f`: they are looked up by name, so new fields change nothing.
pub fn parse_overview(body: &[u8], key: &str) -> Result<Overview> {
    let doc: Value = serde_json::from_slice(body).map_err(|e| schema(format!("overview: {e}")))?;
    check_house(&doc, key)?;
    let taken_at = secs(doc.get("t")).ok_or_else(|| schema("overview: no snapshot yet"))?;
    let names: Vec<&str> = doc.get("f").and_then(Value::as_array).map(|a| a.iter().filter_map(Value::as_str).collect()).unwrap_or_default();
    let col = |n: &str| names.iter().position(|f| *f == n);
    let Some(c_ask) = col("ask") else { return Err(schema("overview: no `ask` field")) };
    let (c_listed, c_listings, c_median, c_vol, c_value, c_sure, c_flow, c_avg) =
        (col("listed"), col("listings"), col("median"), col("vol24"), col("value24"), col("sure24"), col("flowHours"), col("avgListed24"));
    let (c_near, c_added, c_expired) = (col("depth5"), col("added24"), col("expired24"));
    let rows = doc.get("items").and_then(Value::as_array).ok_or_else(|| schema("overview: `items` missing"))?;
    let mut items = Vec::with_capacity(rows.len());
    for r in rows {
        let Some(id) = r.get("id").and_then(Value::as_u64).and_then(|v| ItemId::try_from(v).ok()).filter(|v| *v > 0) else { continue };
        let Some(o) = r.get("o").and_then(Value::as_array) else { continue };
        let at = |c: Option<usize>| c.and_then(|i| o.get(i));
        let hourly = |name: &str| -> Vec<&Value> {
            let mut v: Vec<&Value> = r.get(name).and_then(Value::as_array).map(|a| a.iter().take(OVERVIEW_HOURS).collect()).unwrap_or_default();
            // Fewer than 24 hours: the oldest are missing.
            while v.len() < OVERVIEW_HOURS {
                v.insert(0, &Value::Null);
            }
            v
        };
        items.push(OverviewItem {
            id,
            estimate_only: r.get("nc").is_some_and(|v| !v.is_null() && v != &Value::Bool(false) && v.as_i64() != Some(0)),
            ask: price(o.get(c_ask)),
            listed: units(at(c_listed)).unwrap_or(0),
            listings: units(at(c_listings)).map(|v| v.min(u32::MAX as u64) as u32).unwrap_or(0),
            median: price(at(c_median)),
            sold_24h: units(at(c_vol)),
            value_24h: at(c_value).and_then(Value::as_i64).filter(|v| *v >= 0 && *v < MAX_PRICE.saturating_mul(1_000)),
            sure_24h: units(at(c_sure)),
            flow_hours: at(c_flow).and_then(Value::as_u64).and_then(|v| u32::try_from(v).ok()),
            avg_listed: units(at(c_avg)),
            near: units(at(c_near)),
            added_24h: units(at(c_added)),
            expired_24h: units(at(c_expired)),
            asks: hourly("s").into_iter().map(|v| price(Some(v))).collect(),
            sold: hourly("v").into_iter().map(|v| units(Some(v))).collect(),
            info: item_info(id, r),
        });
    }
    Ok(Overview { key: key.to_string(), taken_at, hours: doc.get("hours").and_then(Value::as_u64).unwrap_or(0).min(24) as u32, items })
}

/// The site's description of an item (its names are Blizzard's, in US
/// English); `None` before it has been looked up.
fn item_info(id: ItemId, r: &Value) -> Option<ItemInfo> {
    let text = |k: &str| r.get(k).and_then(Value::as_str).map(|s| capital_core::item::clean_text(s, 64)).filter(|s| !s.is_empty());
    let mut info = ItemInfo::named(id, r.get("name").and_then(Value::as_str).filter(|s| !s.trim().is_empty())?);
    info.quality = r.get("q").and_then(Value::as_str).and_then(|q| match q {
        "POOR" => Some(Quality::Poor),
        "COMMON" => Some(Quality::Common),
        "UNCOMMON" => Some(Quality::Uncommon),
        "RARE" => Some(Quality::Rare),
        "EPIC" => Some(Quality::Epic),
        "LEGENDARY" => Some(Quality::Legendary),
        _ => None,
    });
    info.class_name = text("cls");
    info.subclass_name = text("sub");
    info.vendor_sell = price(r.get("sell"));
    info.vendor_buy = price(r.get("buy"));
    info.item_level = r.get("lvl").and_then(Value::as_u64).and_then(|v| u32::try_from(v).ok());
    Some(info)
}

/// Parses `/api/m/{key}/item/{id}`.
pub fn parse_item(body: &[u8], key: &str, id: ItemId) -> Result<ItemHistory> {
    let doc: Value = serde_json::from_slice(body).map_err(|e| schema(format!("item: {e}")))?;
    check_house(&doc, key)?;
    if doc.get("item").and_then(|i| i.get("id")).and_then(Value::as_u64) != Some(u64::from(id)) {
        return Err(schema(format!("item: asked for {id}")));
    }
    let series = doc.get("series").ok_or_else(|| schema("item: `series` missing"))?;
    let column = |name: &str| series.get(name).and_then(Value::as_array);
    let times = column("t").ok_or_else(|| schema("item: `series.t` missing"))?;
    let (ask, listed, sold, value, sure, near) = (column("ask"), column("listed"), column("sold"), column("value"), column("sure"), column("depth5"));
    fn cell(c: Option<&Vec<Value>>, i: usize) -> Option<&Value> {
        c.and_then(|c| c.get(i))
    }
    let mut hours: Vec<HourPoint> = times
        .iter()
        .enumerate()
        .filter_map(|(i, t)| {
            Some(HourPoint {
                at: secs(Some(t))?,
                ask: price(cell(ask, i)),
                listed: units(cell(listed, i)),
                sold: units(cell(sold, i)),
                value: cell(value, i).and_then(Value::as_i64).filter(|v| *v >= 0),
                sure: units(cell(sure, i)),
                near: units(cell(near, i)),
            })
        })
        .collect();
    hours.sort_by_key(|h| h.at);
    hours.dedup_by_key(|h| h.at);
    let mut daily = Vec::new();
    if let Some(d) = doc.get("daily") {
        let names: Vec<&str> = d.get("f").and_then(Value::as_array).map(|a| a.iter().filter_map(Value::as_str).collect()).unwrap_or_default();
        let col = |n: &str| names.iter().position(|f| *f == n);
        let (c_d, c_open, c_high, c_low, c_close) = (col("d"), col("open"), col("high"), col("low"), col("close"));
        let (c_vol, c_value, c_listed, c_hours, c_sure) = (col("vol"), col("value"), col("listed"), col("hours"), col("sure"));
        for row in d.get("rows").and_then(Value::as_array).into_iter().flatten().take(20_000) {
            let Some(row) = row.as_array() else { continue };
            let at = |c: Option<usize>| c.and_then(|i| row.get(i));
            let Some(day) = secs(at(c_d)) else { continue };
            daily.push(DayCandle {
                day: day.div_euclid(86_400) * 86_400,
                open: price(at(c_open)),
                high: price(at(c_high)),
                low: price(at(c_low)),
                close: price(at(c_close)),
                vol: units(at(c_vol)),
                value: at(c_value).and_then(Value::as_i64).filter(|v| *v >= 0),
                listed: units(at(c_listed)),
                hours: at(c_hours).and_then(Value::as_u64).unwrap_or(0).min(24) as u32,
                sure: units(at(c_sure)),
            });
        }
        daily.sort_by_key(|c| c.day);
        daily.dedup_by_key(|c| c.day);
    }
    Ok(ItemHistory { key: key.to_string(), item_id: id, hours, daily, method_since: secs(doc.get("method").and_then(|m| m.get("since"))) })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::http::MockClient;
    use capital_core::market::House;

    const MARKETS: &str = include_str!("../../../fixtures/tk/markets.json");
    const OVERVIEW: &str = include_str!("../../../fixtures/tk/overview.json");
    const ITEM: &str = include_str!("../../../fixtures/tk/item.json");

    #[test]
    fn keys_follow_the_house_map() {
        let map = HouseMap::default();
        assert_eq!(market_key(&MarketKey::new(Region::Eu, "rp", House::Alliance), &map).as_deref(), Some("eu-2-119"));
        assert_eq!(market_key(&MarketKey::new(Region::Us, "normal", House::Neutral), &map).as_deref(), Some("us-2-117"));
        assert_eq!(market_key(&MarketKey::new(Region::Eu, "rp-pvp", House::Horde), &map).as_deref(), Some("eu-2-124"));
        assert_eq!(market_key(&MarketKey::new(Region::Kr, "pvp", House::Horde), &map), None, "only EU and US");
        assert_eq!(market_key(&MarketKey::new(Region::Eu, "hardcore", House::Horde), &map), None);
        assert!(is_key("eu-2-119") && is_key("us-2-110"));
        assert!(!is_key("eu-2-119/../x") && !is_key("kr-2-110") && !is_key("eu-3-110") && !is_key("eu-2-") && !is_key("eu-2-1x0"));
        assert_eq!(item_url("eu-2-119", 14047), "https://auctionhouse.tk.gg/m/eu-2-119/14047");
    }

    #[test]
    fn parses_markets() {
        let m = parse_markets(MARKETS.as_bytes()).unwrap();
        assert_eq!(m.len(), 4);
        let h = m.iter().find(|h| h.key == "eu-2-119").unwrap();
        assert_eq!((h.snapshot, h.listings, h.hours), (Some(1_796_938_637), Some(64_377), Some(23)));
        assert_eq!(m.iter().find(|h| h.key == "eu-2-112").unwrap().snapshot, Some(1_796_938_624), "an empty house is still a house");
        assert!(parse_markets(b"{\"houses\":[]}").is_err());
    }

    #[test]
    fn parses_an_overview_by_field_name() {
        let o = parse_overview(OVERVIEW.as_bytes(), "eu-2-119").unwrap();
        assert_eq!((o.taken_at, o.hours), (1_796_938_637, 23));
        assert_eq!(o.items.len(), 4, "a row without an id is skipped");
        let cloth = o.items.iter().find(|i| i.id == 14047).unwrap();
        assert!(!cloth.estimate_only);
        assert_eq!((cloth.ask, cloth.listed, cloth.listings, cloth.median), (Some(500), 4_241, 148, Some(509)));
        assert_eq!((cloth.sold_24h, cloth.sure_24h, cloth.flow_hours, cloth.avg_listed), (Some(14_365), Some(3_988), Some(23), Some(3_667)));
        assert_eq!((cloth.near, cloth.added_24h, cloth.expired_24h), (Some(3_051), Some(24_822), Some(7_360)), "where a new listing stands, and the day's flow");
        assert_eq!(cloth.asks.len(), 24);
        assert_eq!((cloth.asks[0], cloth.asks[9], cloth.asks[23]), (Some(511), None, Some(500)));
        assert_eq!((cloth.sold[0], cloth.sold[9], cloth.sold[23]), (Some(865), None, Some(402)));
        assert_eq!(cloth.sold.iter().flatten().sum::<u64>(), 14_365, "the hours add up to the day");
        assert_eq!(cloth.price_paid(), Some(520), "the mean paid over the day");
        let info = cloth.info.as_ref().unwrap();
        assert_eq!((info.name.as_str(), info.quality, info.class_name.as_deref(), info.vendor_sell), ("Runecloth", Some(Quality::Common), Some("Trade Goods"), Some(400)));
        let sword = o.items.iter().find(|i| i.id == 25).unwrap();
        assert!(sword.estimate_only, "a non-commodity: its sales are estimates");
        // The slots: the 24 hours to the snapshot, by the start of each
        // hour; the hour the house missed has no sales anywhere.
        assert_eq!(o.slot_hour(23), 1_796_936_400);
        assert_eq!(o.slot_hour(0), 1_796_936_400 - 23 * 3_600);
        assert!(!o.compared_slots().contains(&9) && o.compared_slots().len() == 23);
        // A short array: the oldest hours are the missing ones.
        let short = o.items.iter().find(|i| i.id == 2592).unwrap();
        assert_eq!((short.sold[0], short.sold[3], short.sold[23]), (None, None, Some(4_909)));
        assert!(parse_overview(OVERVIEW.as_bytes(), "eu-2-120").is_err(), "another house's data is refused");
        assert!(parse_overview(b"{\"house\":{\"key\":\"eu-2-119\"},\"t\":null,\"items\":[]}", "eu-2-119").is_err());
    }

    #[test]
    fn parses_an_item_history() {
        let h = parse_item(ITEM.as_bytes(), "eu-2-119", 14047).unwrap();
        assert_eq!(h.method_since, Some(1_794_737_930));
        assert_eq!(h.hours.len(), 6);
        assert_eq!(h.hours[0], HourPoint { at: 1_794_683_932, ask: Some(1_130), listed: Some(1_323), sold: None, value: None, sure: None, near: Some(1_276) });
        assert_eq!((h.hours[1].sold, h.hours[1].value), (Some(165), Some(186_450)));
        assert_eq!((h.hours[5].sold, h.hours[5].sure), (Some(402), Some(201)));
        assert_eq!(h.daily.len(), 3);
        let d = h.daily[1];
        assert_eq!((d.day, d.open, d.close, d.vol, d.hours, d.sure), (1_794_700_800, Some(1_077), Some(689), Some(1_828), 24, Some(231)));
        assert_eq!(h.daily[0].sure, None, "a day before the current rules");
        assert!(parse_item(ITEM.as_bytes(), "eu-2-119", 2589).is_err(), "another item's history is refused");
        assert!(parse_item(ITEM.as_bytes(), "eu-2-111", 14047).is_err());
    }

    #[test]
    fn requests_are_versioned_and_carry_nothing_about_the_player() {
        let m = MockClient::new();
        m.route(&format!("{BASE}/api/markets"), 200, MARKETS);
        m.route(&format!("{BASE}/api/m/eu-2-119?"), 200, OVERVIEW);
        m.route(&format!("{BASE}/api/m/eu-2-119/item/14047"), 200, ITEM);
        let tk = Tk::new(&m);
        let houses = tk.fetch_markets().unwrap();
        let snap = houses.iter().find(|h| h.key == "eu-2-119").unwrap().snapshot;
        tk.fetch_overview("eu-2-119", snap).unwrap();
        tk.fetch_item("eu-2-119", 14047, 5_000, snap).unwrap();
        let reqs = m.requests.lock().unwrap().clone();
        assert_eq!(reqs[1].url, "https://auctionhouse.tk.gg/api/m/eu-2-119?v=1796938637000");
        assert_eq!(reqs[2].url, "https://auctionhouse.tk.gg/api/m/eu-2-119/item/14047?hours=720&v=1796938637000", "at most 720 hours");
        for r in &reqs {
            assert!(r.headers.contains(&("User-Agent".to_string(), USER_AGENT.to_string())));
            let all = format!("{} {:?}", r.url, r.headers).to_lowercase();
            for word in ["azeroth", "capital", "github", "natsume", "liraen"] {
                assert!(!all.contains(word), "{all}");
            }
        }
        assert!(tk.fetch_overview("eu-2-119/../x", None).is_err());
        assert_eq!(m.requests.lock().unwrap().len(), 3, "a bad key never leaves the app");
        m.route(&format!("{BASE}/api/m/eu-2-120"), 429, "");
        assert!(matches!(tk.fetch_overview("eu-2-120", None), Err(SourceError::RateLimited { .. })));
    }
}
