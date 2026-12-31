use std::sync::atomic::{AtomicI64, Ordering};

use super::*;
use crate::blizzard::parse_http_date;
use crate::http::MockClient;

const EU: &str = "https://eu.api.blizzard.com";
const AT_9: &str = "Mon, 14 Dec 2026 09:00:00 GMT";
const AT_10: &str = "Mon, 14 Dec 2026 10:00:00 GMT";

struct TestClock(AtomicI64);

fn at(t: Timestamp) -> TestClock {
    TestClock(AtomicI64::new(t))
}

impl Clock for TestClock {
    fn now(&self) -> Timestamp {
        self.0.load(Ordering::Relaxed)
    }
    fn sleep_ms(&self, _ms: u64) {}
}

fn creds() -> Credentials {
    Credentials { client_id: "client".into(), client_secret: "secret".into() }
}

fn opts() -> CollectOptions {
    CollectOptions { regions: vec![Region::Eu, Region::Us], max_lookups: 10, max_icons: 10, retries: 1, backoff_ms: 0, workers: 3 }
}

/// An `auctions` document: (id, item, total buyout, quantity, band).
fn auctions(entries: &[(u64, u32, i64, u64, &str)]) -> String {
    let list: Vec<String> = entries
        .iter()
        .map(|(id, item, buyout, qty, tl)| format!(r#"{{"id":{id},"item":{{"id":{item}}},"buyout":{buyout},"quantity":{qty},"time_left":"{tl}"}}"#))
        .collect();
    format!(r#"{{"auctions":[{}]}}"#, list.join(","))
}

/// A `commodities` document: (id, item, unit price, quantity, band).
fn commodities(entries: &[(u64, u32, i64, u64, &str)]) -> String {
    let list: Vec<String> = entries
        .iter()
        .map(|(id, item, unit, qty, tl)| format!(r#"{{"id":{id},"item":{{"id":{item}}},"unit_price":{unit},"quantity":{qty},"time_left":"{tl}"}}"#))
        .collect();
    format!(r#"{{"auctions":[{}]}}"#, list.join(","))
}

const ITEM: &str = r#"{"id":2589,"name":{"en_US":"Linen Cloth","en_GB":"Linen Cloth","it_IT":"Stoffa di Lino"},
    "quality":{"type":"COMMON","name":{"en_US":"Common"}},"item_class":{"name":{"en_US":"Trade Goods"}},
    "item_subclass":{"name":{"en_US":"Cloth"}},"sell_price":13,"is_stackable":true}"#;

/// Every EU house answers `docs` (the commodities) and a single base
/// auction of item 4500, except PvP Horde (113), which fails; the US does
/// not serve Forever; item 4500's name is unknown to the API.
fn mock(commodity_docs: &str, taken: &str) -> MockClient {
    let m = MockClient::new();
    m.route("https://oauth.battle.net/token", 200, r#"{"access_token":"t0k","expires_in":86400}"#);
    m.route(&format!("{EU}/data/wow/ruleset/index"), 200, r#"{"rulesets":[{"id":1},{"id":2},{"id":3},{"id":15}]}"#);
    m.route("https://us.api.blizzard.com/data/wow/ruleset/index", 404, "{}");
    for rs in &HouseMap::default().rulesets {
        for house in House::ALL {
            let hid = rs.house_id(house);
            let base = format!("{EU}/data/wow/ruleset/{}/auctions/{hid}", rs.blizzard_ruleset_id);
            if hid == 113 {
                m.route(&base, 500, "{}");
                continue;
            }
            m.route_with_headers(&base, 200, auctions(&[(1, 4500, 30_000, 1, "VERY_LONG")]), &[("last-modified", taken)]);
            m.route_with_headers(&format!("{base}/commodities"), 200, commodities_doc(commodity_docs), &[("last-modified", taken)]);
        }
    }
    m.route(&format!("{EU}/data/wow/item/"), 200, ITEM);
    m.route(&format!("{EU}/data/wow/item/4500"), 404, "{}");
    m
}

fn commodities_doc(which: &str) -> String {
    match which {
        // Linen: 10 at 1s, 20 at 1s 20c; Copper Ore: 5 at 50s.
        "first" => commodities(&[(10, 2589, 100, 10, "VERY_LONG"), (11, 2589, 120, 20, "VERY_LONG"), (12, 2770, 5_000, 5, "LONG")]),
        // An hour later: the cheapest Linen (could not have expired) is gone.
        _ => commodities(&[(11, 2589, 120, 20, "VERY_LONG"), (12, 2770, 5_000, 5, "LONG"), (13, 2770, 4_900, 2, "VERY_LONG")]),
    }
}

#[test]
fn a_run_reads_every_house_and_writes_the_three_files() {
    let t9 = parse_http_date(AT_9).unwrap();
    let clock = at(t9 + 600);
    let out = collect(&mock("first", AT_9), &creds(), Previous::default(), &opts(), &clock).unwrap();

    // 12 houses in the EU, one failed; the US is skipped.
    assert_eq!(out.current.houses.len(), 11);
    assert!(!out.current.houses.contains_key("eu-pvp-horde"));
    assert!(out.report.iter().any(|l| l.starts_with("eu-pvp-horde: failed")), "{:?}", out.report);
    assert!(out.report.iter().any(|l| l == "us: does not serve WoW Forever (skipped)"));
    assert_eq!(out.index.houses.len(), 11);
    let h = out.index.houses.iter().find(|h| h.key == "eu-normal-blackwater").unwrap();
    assert_eq!((h.region.as_str(), h.ruleset.as_str(), h.faction.as_str(), h.updated.as_str()), ("eu", "normal", "blackwater", "2026-12-14T09:00:00Z"));
    assert!(out.index.houses.iter().any(|h| h.key == "eu-rp-pvp-alliance" && h.ruleset == "rp-pvp"));

    // The engine's own aggregation: Linen's market value is the weighted
    // mean of its cheap part, its minimum the cheapest unit.
    let row = out.current.houses["eu-normal-alliance"][&2589];
    assert_eq!((row.min, row.quantity, row.auctions, row.sold, row.sales), (100, 30, 2, None, None));
    assert!(row.market >= 100 && row.market <= 120, "{row:?}");
    assert_eq!(out.current.houses["eu-normal-alliance"][&4500], Row::new(30_000, 30_000, 1, 1, None));

    // One point of history today per item and house.
    assert_eq!(out.history.days, vec!["2026-12-14".to_string()]);
    assert_eq!(out.history.houses["eu-normal-alliance"][&2589], vec![(0, row.market, 100, 30)]);

    // Names: Linen named in both languages, item 4500 unknown to the API
    // (kept in the index without a name and remembered as a miss).
    let linen = &out.index.items[&2589];
    assert_eq!((linen.name.as_deref(), linen.name_it.as_deref(), linen.quality, linen.vendor), (Some("Linen Cloth"), Some("Stoffa di Lino"), Some(1), Some(13)));
    assert_eq!((linen.class.as_deref(), linen.subclass.as_deref(), linen.stack), (Some("Trade Goods"), Some("Cloth"), None));
    assert_eq!(out.index.items[&4500], ItemMeta::default());
    assert_eq!(out.state.misses.get(&4500), Some(&(t9 + 600)));
    assert_eq!(out.index.version, VERSION);
    assert_eq!(out.index.updated, "2026-12-14T09:10:00Z");
}

#[test]
fn icons_are_asked_once_for_named_items_and_kept_as_a_file_name() {
    let t9 = parse_http_date(AT_9).unwrap();
    let http = mock("first", AT_9);
    // Linen has media; Copper Ore has none in either catalogue (asked
    // again in a week); item 4500 has no name, so no icon is asked for it.
    http.route(&format!("{EU}/data/wow/media/item/2589"), 200, r#"{"assets":[{"key":"icon","value":"https://render.worldofwarcraft.com/classic1x-eu/icons/56/INV_Fabric_Linen_01.jpg","file_data_id":132889}],"id":2589}"#);
    http.route(&format!("{EU}/data/wow/media/item/2770"), 404, "{}");
    let out = collect(&http, &creds(), Previous::default(), &opts(), &at(t9)).unwrap();
    assert_eq!(out.index.items[&2589].icon.as_deref(), Some("inv_fabric_linen_01"));
    assert_eq!(out.index.items[&2770].icon, None);
    assert_eq!(out.state.icon_misses.get(&2770), Some(&t9));
    assert_eq!(out.index.items[&4500].icon, None);
    let media: Vec<String> = http.requests.lock().unwrap().iter().map(|r| r.url.clone()).filter(|u| u.contains("/media/item/")).collect();
    assert_eq!(media.len(), 3, "Linen once, Copper Ore in both catalogues: {media:?}");
    assert!(out.report.iter().any(|l| l.starts_with("item icons: 2 asked, 1 found, 1 without one")), "{:?}", out.report);
    let index = serde_json::to_value(&out.index).unwrap();
    assert_eq!(index["items"]["2589"]["icon"], "inv_fabric_linen_01");
    // The next run asks no icon again.
    let previous = Previous { index: Some(out.index), current: Some(out.current), history: Some(out.history), state: Some(out.state) };
    let again = mock("first", AT_9);
    collect(&again, &creds(), previous, &opts(), &at(t9 + 3_600)).unwrap();
    assert!(!again.requests.lock().unwrap().iter().any(|r| r.url.contains("/media/item/")));
    // Only Blizzard's image service, only a plain file name.
    for bad in [
        r#"{"assets":[{"key":"icon","value":"https://evil.test/icons/56/x.jpg"}]}"#,
        r#"{"assets":[{"key":"icon","value":"https://render.worldofwarcraft.com/us/icons/56/x%2F..jpg"}]}"#,
        r#"{"assets":[{"key":"icon","value":"https://render.worldofwarcraft.com/us/icons/56/.jpg"}]}"#,
        r#"{"assets":[{"key":"tile","value":"https://render.worldofwarcraft.com/us/icons/56/x.jpg"}]}"#,
    ] {
        assert_eq!(parse_icon(bad.as_bytes()), None, "{bad}");
    }
}

#[test]
fn the_files_have_the_documented_shapes() {
    let t9 = parse_http_date(AT_9).unwrap();
    let clock = at(t9);
    let out = collect(&mock("first", AT_9), &creds(), Previous::default(), &opts(), &clock).unwrap();
    let current = serde_json::to_value(&out.current).unwrap();
    let row = &current["houses"]["eu-normal-horde"]["2770"];
    assert_eq!(row, &serde_json::json!([5000, 5000, 5, 1, null, null]));
    let history = serde_json::to_value(&out.history).unwrap();
    assert_eq!(history["houses"]["eu-normal-horde"]["2770"], serde_json::json!([[0, 5000, 5000, 5]]));
    assert_eq!(history["days"], serde_json::json!(["2026-12-14"]));
    let index = serde_json::to_value(&out.index).unwrap();
    assert_eq!(index["version"], 1);
    assert_eq!(index["houses"][0].as_object().unwrap().keys().cloned().collect::<Vec<_>>(), ["faction", "key", "region", "ruleset", "updated"]);
    let item = index["items"]["2589"].as_object().unwrap();
    assert_eq!(item.keys().cloned().collect::<Vec<_>>(), ["class", "name", "name_it", "quality", "stack", "subclass", "vendor"]);
    assert_eq!(index["items"]["4500"]["name"], serde_json::Value::Null);
    // Compact: no whitespace in the written form.
    assert!(!serde_json::to_string(&out.current).unwrap().contains(' '));
}

#[test]
fn the_next_run_continues_the_state_and_reuses_the_names() {
    let t9 = parse_http_date(AT_9).unwrap();
    let t10 = parse_http_date(AT_10).unwrap();
    let first = collect(&mock("first", AT_9), &creds(), Previous::default(), &opts(), &at(t9)).unwrap();
    let previous = Previous { index: Some(first.index), current: Some(first.current), history: Some(first.history), state: Some(first.state) };
    let http = mock("second", AT_10);
    let out = collect(&http, &creds(), previous, &opts(), &at(t10)).unwrap();

    // The vanished Linen auction is a sale between the scans, but one hour
    // is not enough to say a day's sales.
    let hs = &out.state.houses["eu-normal-alliance"];
    assert_eq!(hs.sales.len(), 1);
    assert_eq!(hs.sales[0].0, t10);
    assert_eq!(hs.sales[0].1, 3_600);
    assert_eq!(hs.sales[0].2.get(&2589), Some(&10));
    assert_eq!(out.current.houses["eu-normal-alliance"][&2589].sold, None);
    // The day of the hour (its middle, 09:30): its share of the day's
    // sales by the hours' rhythm, the units and the one auction they
    // came from; not half a day yet, so no figure of the week.
    let day = &hs.days[..];
    assert_eq!((day.len(), day[0].0, day[0].2.get(&2589)), (1, t10.div_euclid(DAY), Some(&(10, 1))));
    assert!((day[0].1 - 0.788 / 24.0).abs() < 1e-4, "{}", day[0].1);
    assert_eq!(out.current.houses["eu-normal-alliance"][&2589].sales, None);
    // Two samples today: the day's point is their median, the lowest min.
    assert_eq!(hs.samples[&2770].len(), 2);
    assert_eq!(out.history.houses["eu-normal-alliance"][&2770][0].2, 4_900);

    // Known names are not asked again; the miss is not asked within a week.
    let asked: Vec<String> = http.requests.lock().unwrap().iter().map(|r| r.url.clone()).filter(|u| u.contains("/data/wow/item/")).collect();
    assert!(asked.is_empty(), "{asked:?}");
    assert_eq!(out.index.items[&2589].name.as_deref(), Some("Linen Cloth"));
    // The failed house still failed: nothing invented for it.
    assert!(!out.current.houses.contains_key("eu-pvp-horde"));
}

#[test]
fn an_unchanged_scan_adds_no_sample_and_no_sales() {
    let t9 = parse_http_date(AT_9).unwrap();
    let first = collect(&mock("first", AT_9), &creds(), Previous::default(), &opts(), &at(t9)).unwrap();
    let previous = Previous { index: Some(first.index), current: Some(first.current), history: Some(first.history), state: Some(first.state) };
    // Same documents, same Last-Modified (the API had nothing newer).
    let out = collect(&mock("first", AT_9), &creds(), previous, &opts(), &at(t9 + 1_800)).unwrap();
    let hs = &out.state.houses["eu-normal-alliance"];
    assert!(hs.sales.is_empty());
    assert_eq!(hs.samples[&2589].len(), 1);
}

#[test]
fn a_region_is_read_for_the_rulesets_it_serves() {
    let m = MockClient::new();
    m.route("https://oauth.battle.net/token", 200, r#"{"access_token":"t0k","expires_in":86400}"#);
    m.route("https://kr.api.blizzard.com/data/wow/ruleset/index", 200, r#"{"rulesets":[{"id":1},{"id":2}]}"#);
    for (rid, hid) in [(1, 110), (1, 113), (1, 116), (2, 111), (2, 114), (2, 117)] {
        let base = format!("https://kr.api.blizzard.com/data/wow/ruleset/{rid}/auctions/{hid}");
        m.route_with_headers(&base, 200, r#"{"auctions":[]}"#, &[("last-modified", AT_9)]);
        m.route_with_headers(&format!("{base}/commodities"), 200, commodities(&[(1, 2589, 100, 1, "LONG")]), &[("last-modified", AT_9)]);
    }
    m.route("https://kr.api.blizzard.com/data/wow/item/", 200, ITEM);
    let opts = CollectOptions { regions: vec![Region::Kr], ..opts() };
    let out = collect(&m, &creds(), Previous::default(), &opts, &at(parse_http_date(AT_9).unwrap())).unwrap();
    let keys: Vec<&String> = out.current.houses.keys().collect();
    assert_eq!(keys, ["kr-normal-alliance", "kr-normal-blackwater", "kr-normal-horde", "kr-pvp-alliance", "kr-pvp-blackwater", "kr-pvp-horde"]);
    assert!(out.report.iter().any(|l| l == "kr: rulesets pvp, normal"), "{:?}", out.report);
    // Names come from the region that serves them when Europe is not read.
    assert_eq!(out.index.items[&2589].name.as_deref(), Some("Linen Cloth"));
    let asked: Vec<String> = m.requests.lock().unwrap().iter().map(|r| r.url.clone()).collect();
    assert!(!asked.iter().any(|u| u.contains("/ruleset/3/") || u.contains("/ruleset/15/")), "no RP houses asked in Korea");
}

#[test]
fn a_ruleset_or_a_reserved_house_that_opens_is_said_in_the_report() {
    let t9 = parse_http_date(AT_9).unwrap();
    // Today: the four rulesets, the reserved houses empty or not served.
    let quiet = mock("first", AT_9);
    quiet.route(&format!("{EU}/data/wow/ruleset/1/auctions/112"), 200, r#"{"auctions":[]}"#);
    quiet.route(&format!("{EU}/data/wow/ruleset/1/auctions/115"), 404, "{}");
    let out = collect(&quiet, &creds(), Previous::default(), &opts(), &at(t9 + 600)).unwrap();
    assert!(!out.report.iter().any(|l| l.starts_with(NOTICE)), "{:?}", out.report);
    // A ruleset more, and a reserved house with auctions.
    let opened = mock("first", AT_9);
    opened.route(&format!("{EU}/data/wow/ruleset/index"), 200, r#"{"rulesets":[{"id":1},{"id":2},{"id":3},{"id":15},{"id":21}]}"#);
    opened.route(&format!("{EU}/data/wow/ruleset/1/auctions/118"), 200, auctions(&[(1, 4500, 30_000, 1, "VERY_LONG"), (2, 4500, 31_000, 1, "LONG")]));
    let out = collect(&opened, &creds(), Previous::default(), &opts(), &at(t9 + 600)).unwrap();
    let notices: Vec<&String> = out.report.iter().filter(|l| l.starts_with(NOTICE)).collect();
    assert_eq!(notices.len(), 2, "{notices:?}");
    assert!(notices.iter().any(|l| l.as_str() == "NOTICE eu: ruleset 21 served but not in the house map: a new ruleset (Hardcore?) to map"));
    assert!(notices.iter().any(|l| l.as_str() == "NOTICE eu: reserved house 118 lists 2 auctions: a new ruleset (Hardcore?) to map"));
    // The houses mapped are read as before.
    assert_eq!(out.current.houses.len(), 11);
}

#[test]
fn a_failed_token_fails_the_run() {
    let m = MockClient::new();
    m.route("https://oauth.battle.net/token", 401, "{}");
    let err = collect(&m, &creds(), Previous::default(), &opts(), &at(0)).unwrap_err();
    assert!(matches!(err, SourceError::Auth(_)), "{err}");
}

#[test]
fn sales_a_day_wait_for_twelve_hours_of_scans() {
    let now = 100 * DAY;
    let hour = |h: i64, units: u64| (now - h * 3_600, 3_600, BTreeMap::from([(1, units)]));
    let eleven: Vec<_> = (0..11).map(|h| hour(h, 2)).collect();
    assert_eq!(sales_per_day(&eleven, now), None);
    let twelve: Vec<_> = (0..12).map(|h| hour(h, 2)).collect();
    let (units, share) = sales_per_day(&twelve, now).unwrap();
    // Scaled to a day by the hours' rhythm: the twelve hours to midnight
    // hold 55 % of a day's sales, so 24 units in them are 43 a day (48 in
    // proportion to the hours).
    assert_eq!(units[&1], 24);
    assert!((share - 0.5536).abs() < 1e-3, "{share}");
    assert_eq!(round1(units[&1] as f64 / share), 43.4);
    // The twelve hours from midnight: 54 a day.
    let morning: Vec<_> = (12..24).map(|h| (now + h * 3_600 - 12 * 3_600 + 3_600, 3_600, BTreeMap::from([(1, 2)]))).collect();
    let (units, share) = sales_per_day(&morning, now + 12 * 3_600).unwrap();
    assert_eq!(round1(units[&1] as f64 / share), 53.8);
    // Intervals older than a day do not count.
    let old: Vec<_> = (24..40).map(|h| hour(h, 5)).collect();
    assert_eq!(sales_per_day(&old, now), None);
}

/// A house's scan of one item, Linen: `stack` auctions of `qty` units
/// (ids from `first`), taken at `at`.
fn scan_of(at: Timestamp, first: u64, stacks: u64, qty: u64) -> FetchedMarket {
    let raw: Vec<RawAuction> = (0..stacks)
        .map(|i| RawAuction { id: first + i, item_id: 2589, variant: String::new(), quantity: qty, unit_price: 100, time_left: TimeLeft::VeryLong })
        .collect();
    let quote = PriceQuote {
        item_id: 2589,
        variant: String::new(),
        min_buyout: 100,
        market_value: 100,
        median: 100,
        quantity: stacks * qty,
        auctions: stacks as u32,
        sold_per_day: None,
        change_24h: None,
        sale_rate: None,
        avg_sale: None,
        depth: Vec::new(),
    };
    FetchedMarket {
        snapshot: capital_core::auctions::MarketSnapshot {
            market: capital_core::market::MarketKey::new(Region::Eu, "normal", House::Alliance),
            source: capital_core::auctions::SourceKind::Blizzard,
            taken_at: at,
            quotes: vec![quote],
        },
        items: Vec::new(),
        raw: Some(raw),
        suffixes: Vec::new(),
        validators: Vec::new(),
    }
}

#[test]
fn the_week_is_the_median_of_the_days() {
    // Hourly scans over nine days: every hour 2 of 1,000 stacks of 5 go
    // (10 units, 2 auctions), except one hour on day 3 when a buyer takes
    // 200 stacks; new stacks are posted so the book never runs dry.
    let start = 1_000 * DAY;
    let mut next_id = 1;
    let mut stacks: Vec<u64> = Vec::new();
    let mut state: Option<HouseState> = None;
    let mut last = None;
    for h in 0..(9 * 24) {
        let at = start + h * 3_600 + 600;
        let bought = if h == 3 * 24 + 20 { 200 } else { 2 };
        stacks.drain(..bought.min(stacks.len()));
        while stacks.len() < 1_000 {
            stacks.push(next_id);
            next_id += 1;
        }
        let raw: Vec<RawAuction> = stacks
            .iter()
            .map(|id| RawAuction { id: *id, item_id: 2589, variant: String::new(), quantity: 5, unit_price: 100, time_left: TimeLeft::VeryLong })
            .collect();
        let mut f = scan_of(at, 0, 1, 5);
        f.raw = Some(raw);
        let (rows, hs, _) = process_house(&f, state.as_ref());
        last = Some(rows[&2589]);
        state = Some(hs);
    }
    let hs = state.unwrap();
    let today = (start + 8 * DAY).div_euclid(DAY);
    // The days kept: the last seven and today; each about a whole day.
    assert_eq!(hs.days.iter().map(|d| d.0).collect::<Vec<_>>(), (today - 7..=today).collect::<Vec<_>>());
    // Day 3 (the third kept): 23 usual hours and the bulk one; an hour is
    // the day of its middle (the scan of 00:10 closes the day before).
    assert_eq!(hs.days[2].2[&2589], (23 * 10 + 200 * 5, 23 * 2 + 200));
    assert_eq!(hs.days[3].2[&2589], (240, 48), "a usual day");
    assert!(hs.days[..7].iter().all(|d| (d.1 - 1.0).abs() < 1e-3), "whole days");
    let row = last.unwrap();
    // 240 units a usual day (24 hours of 10); the bulk day left out of the
    // middle; today, 23 hours scanned by 23:10, counts too.
    let (median, low, high, auctions, days) = row.sales.unwrap();
    assert_eq!(days, 7);
    assert!((median - 240.0).abs() < 12.0 && low.unwrap() <= median && high.unwrap() >= median && high.unwrap() < 300.0, "{:?}", row.sales);
    assert!(auctions >= 6 * 48 - 2, "{auctions}");
    // The last 24 hours, by the rhythm: about the same 240.
    assert!((row.sold.unwrap() - 240.0).abs() < 12.0, "{row:?}");
}

#[test]
fn old_rows_read_and_new_ones_have_six_elements() {
    let old: BTreeMap<ItemId, Row> = serde_json::from_str(r#"{"2589":[104,100,30,2,48.0],"2770":[5000,5000,5,1,null]}"#).unwrap();
    assert_eq!(old[&2589], Row::new(104, 100, 30, 2, Some(48.0)));
    assert_eq!(old[&2589].sold_per_day(), Some(48.0));
    let new: BTreeMap<ItemId, Row> = serde_json::from_str(r#"{"2589":[104,100,30,2,48.0,[40.0,25.0,60.0,210,7]],"2770":[5000,5000,5,1,null,[0.5,null,null,1,2],"later"]}"#).unwrap();
    assert_eq!(new[&2589].sales, Some((40.0, Some(25.0), Some(60.0), 210, 7)));
    assert_eq!(new[&2589].sold_per_day(), Some(40.0), "the week's median first");
    assert_eq!(new[&2770].sales, Some((0.5, None, None, 1, 2)), "an element after the sixth is skipped");
    assert_eq!(serde_json::to_string(&new[&2589]).unwrap(), "[104,100,30,2,48.0,[40.0,25.0,60.0,210,7]]");
    assert!(serde_json::from_str::<Row>("[1,2,3]").is_err());
}

#[test]
fn the_day_point_is_the_median_of_the_hours() {
    let hs = HouseState {
        day: "2026-12-14".into(),
        samples: BTreeMap::from([(7, vec![(10, 1), (30, 3), (20, 2)]), (8, vec![(5, 4), (9, 8)])]),
        day_min: BTreeMap::from([(7, 8), (8, 4)]),
        ..Default::default()
    };
    let mut points = Points::new();
    update_history(&mut points, "eu-normal-alliance", &hs);
    let p = &points["eu-normal-alliance"];
    assert_eq!(p[&7]["2026-12-14"], (20, 8, 2));
    assert_eq!(p[&8]["2026-12-14"], (5, 4, 4), "the lower middle for an even count");
}

#[test]
fn the_history_keeps_ninety_continuous_days() {
    let now = day_number("2026-12-14").unwrap() * DAY + 3_600;
    let mut points = Points::new();
    // Item 1: a point every day for 100 days; item 2: only 95 days ago.
    for back in 0..100 {
        let day = utc_day(now - back * DAY);
        points.entry("eu-normal-alliance".into()).or_default().entry(1).or_default().insert(day, (100 + back, 90, 5));
    }
    points.entry("eu-normal-alliance".into()).or_default().entry(2).or_default().insert(utc_day(now - 95 * DAY), (1, 1, 1));
    let h = history_from(points, now);
    assert_eq!(h.days.len(), 90);
    assert_eq!(h.days.first().map(String::as_str), Some("2026-09-16"));
    assert_eq!(h.days.last().map(String::as_str), Some("2026-12-14"));
    let item = &h.houses["eu-normal-alliance"][&1];
    assert_eq!(item.len(), 90);
    assert_eq!(item.last(), Some(&(89, 100, 90, 5)), "today is the last index");
    assert_eq!(item.first(), Some(&(0, 189, 90, 5)));
    assert!(!h.houses["eu-normal-alliance"].contains_key(&2), "nothing left within 90 days");

    // A short history starts at its first day, and a round trip keeps it.
    let mut short = Points::new();
    short.entry("x".into()).or_default().entry(3).or_default().insert(utc_day(now - 2 * DAY), (7, 6, 5));
    let h = history_from(short, now);
    assert_eq!(h.days, vec!["2026-12-12", "2026-12-13", "2026-12-14"]);
    assert_eq!(h.houses["x"][&3], vec![(0, 7, 6, 5)]);
    assert_eq!(history_from(history_map(h.clone()), now), h);
}

#[test]
fn item_documents_with_or_without_locales() {
    let m = parse_meta(ITEM.as_bytes()).unwrap();
    assert_eq!(m.name.as_deref(), Some("Linen Cloth"));
    assert_eq!(m.name_it.as_deref(), Some("Stoffa di Lino"));
    let plain = parse_meta(br#"{"id":5,"name":"Arcane Crystal","quality":{"type":"UNCOMMON"},"is_stackable":false}"#).unwrap();
    assert_eq!((plain.name.as_deref(), plain.name_it, plain.quality, plain.stack, plain.vendor), (Some("Arcane Crystal"), None, Some(2), Some(1), None));
    assert!(parse_meta(br#"{"name":"no id"}"#).is_err());
}

#[test]
fn days_and_times_in_utc() {
    let t = parse_http_date(AT_9).unwrap();
    assert_eq!(utc_day(t), "2026-12-14");
    assert_eq!(rfc3339(t + 61), "2026-12-14T09:01:01Z");
    assert_eq!(day_number("2026-12-14").map(|d| d * DAY), Some(t - 9 * 3_600));
    assert_eq!(day_number("2026-13-01"), None);
    assert_eq!(house_key(Region::Us, "rp-pvp", House::Neutral), "us-rp-pvp-blackwater");
    assert_eq!(house_info("us-rp-pvp-blackwater", String::new()).map(|h| (h.ruleset, h.faction)), Some(("rp-pvp".into(), "blackwater".into())));
}

#[test]
fn synthetic_data_has_the_same_shape() {
    let now = day_number("2026-12-14").unwrap() * DAY;
    let (index, current, history) = synthetic(300, 30, now);
    assert_eq!(index.items.len(), 300);
    assert_eq!(index.houses.len(), 6);
    assert_eq!(history.days.len(), 30);
    assert_eq!(history.days.last().map(String::as_str), Some("2026-12-14"));
    assert!(current.houses.len() == 6 && current.houses.values().all(|h| h.len() > 150));
    assert!(history.houses.values().flat_map(|h| h.values()).flatten().all(|p| (p.0 as usize) < history.days.len()));
    // Every listed item has a name, and the same call gives the same data.
    assert!(index.items.values().all(|m| m.name.is_some()));
    assert_eq!(synthetic(300, 30, now).1, current);
}

/// Linen Cloth's document with every locale, as the API answers without
/// one (the Spanish name only in es_MX, the French one the English).
const ITEM_ALL: &str = r#"{"id":2589,"name":{"en_US":"Linen Cloth","en_GB":"Linen Cloth","it_IT":"Stoffa di Lino","de_DE":"Leinenstoff",
    "fr_FR":"Linen Cloth","es_MX":"Paño de lino","pt_BR":"Tecido de Linho"},
    "quality":{"type":"COMMON"},"item_class":{"name":{"en_US":"Trade Goods"}},"item_subclass":{"name":{"en_US":"Cloth"}},"sell_price":13,"is_stackable":true}"#;

#[test]
fn german_french_and_spanish_names_from_the_same_document() {
    let m = parse_meta(ITEM_ALL.as_bytes()).unwrap();
    assert_eq!((m.name.as_deref(), m.name_it.as_deref(), m.name_de.as_deref()), (Some("Linen Cloth"), Some("Stoffa di Lino"), Some("Leinenstoff")));
    // es_ES missing: es_MX; the French name is the English one: left out.
    assert_eq!((m.name_es.as_deref(), m.name_fr.as_deref()), (Some("Paño de lino"), None));
    assert!(m.translated());
    assert_eq!((m.name_in("de"), m.name_in("fr"), m.name_in("es"), m.name_in("it"), m.name_in("en")), (Some("Leinenstoff"), Some("Linen Cloth"), Some("Paño de lino"), Some("Stoffa di Lino"), Some("Linen Cloth")));
    // Written only when present.
    let json = serde_json::to_value(&m).unwrap();
    assert_eq!(json.as_object().unwrap().keys().filter(|k| k.starts_with("name")).cloned().collect::<Vec<_>>(), ["name", "name_de", "name_es", "name_it"]);
    let old: ItemMeta = serde_json::from_str(r#"{"name":"Linen Cloth","name_it":"Stoffa di Lino","quality":1,"class":null,"subclass":null,"vendor":13,"stack":null}"#).unwrap();
    assert!(!old.translated() && old.name_in("de") == Some("Linen Cloth"), "an index written before reads as untranslated");
}

#[test]
fn items_named_before_are_asked_again_for_their_other_names_once() {
    let t9 = parse_http_date(AT_9).unwrap();
    // The index of an earlier version: Linen named, with its icon, but no
    // German, French or Spanish name.
    let first = collect(&mock("first", AT_9), &creds(), Previous::default(), &opts(), &at(t9)).unwrap();
    assert!(!first.index.items[&2589].translated());
    assert!(first.state.locale_misses.contains_key(&2589), "a document without them: not asked again for a week");
    let mut index = first.index.clone();
    index.items.get_mut(&2589).unwrap().icon = Some("inv_fabric_linen_01".into());
    let mut state = first.state.clone();
    state.locale_misses.clear();
    let previous = Previous { index: Some(index), current: Some(first.current.clone()), history: Some(first.history.clone()), state: Some(state) };
    let m = mock("second", AT_10);
    m.route(&format!("{EU}/data/wow/item/2589"), 200, ITEM_ALL);
    let t10 = parse_http_date(AT_10).unwrap();
    let out = collect(&m, &creds(), previous, &opts(), &at(t10)).unwrap();
    let linen = &out.index.items[&2589];
    assert_eq!((linen.name_de.as_deref(), linen.name_es.as_deref(), linen.icon.as_deref()), (Some("Leinenstoff"), Some("Paño de lino"), Some("inv_fabric_linen_01")), "{linen:?}");
    assert!(!out.state.locale_misses.contains_key(&2589));
    assert!(out.report.iter().any(|l| l.contains("1 in German, French or Spanish too")), "{:?}", out.report);
    // Translated: never asked again.
    let previous = Previous { index: Some(out.index), current: Some(out.current), history: Some(out.history), state: Some(out.state) };
    let m = mock("second", AT_10);
    let again = collect(&m, &creds(), previous, &opts(), &at(t10 + 3_600)).unwrap();
    let asked: Vec<String> = m.requests.lock().unwrap().iter().map(|r| r.url.clone()).filter(|u| u.contains("/data/wow/item/2589")).collect();
    assert!(asked.is_empty(), "{asked:?}");
    assert_eq!(again.index.items[&2589].name_de.as_deref(), Some("Leinenstoff"));
    // An untranslated one is asked again after a week, not before.
    let mut state = first.state.clone();
    state.locale_misses.insert(2589, t9);
    let previous = Previous { index: Some(first.index.clone()), current: Some(first.current.clone()), history: Some(first.history.clone()), state: Some(state.clone()) };
    let m = mock("second", AT_10);
    collect(&m, &creds(), previous, &opts(), &at(t9 + META_RETRY - 60)).unwrap();
    assert!(!m.requests.lock().unwrap().iter().any(|r| r.url.contains("/data/wow/item/2589")));
    let previous = Previous { index: Some(first.index), current: Some(first.current), history: Some(first.history), state: Some(state) };
    let m = mock("second", AT_10);
    collect(&m, &creds(), previous, &opts(), &at(t9 + META_RETRY + 60)).unwrap();
    assert!(m.requests.lock().unwrap().iter().any(|r| r.url.contains("/data/wow/item/2589")));
}

#[test]
fn the_published_index_is_downloaded_and_read() {
    use std::io::Write;
    let mut index = Index { version: VERSION, updated: "2026-12-14T09:23:00Z".into(), ..Default::default() };
    index.items.insert(2589, parse_meta(ITEM_ALL.as_bytes()).unwrap());
    let json = serde_json::to_vec(&index).unwrap();
    let mut gz = flate2::write::GzEncoder::new(Vec::new(), flate2::Compression::default());
    gz.write_all(&json).unwrap();
    let gz = gz.finish().unwrap();
    assert_eq!(parse_published_index(&gz).unwrap(), index);
    assert_eq!(parse_published_index(&json).unwrap(), index, "plain JSON too");
    assert!(parse_published_index(b"\x1f\x8b not gzip").is_err());
    assert!(parse_published_index(br#"{"version":2,"updated":"","houses":[],"items":{}}"#).is_err(), "another format version");
    // The website's file, plain JSON; a redirect's every hop is checked.
    assert!(PUBLISHED_INDEX.starts_with("https://azerothcapital.com/"));
    let m = MockClient::new();
    m.route(PUBLISHED_INDEX, 200, json.clone());
    assert_eq!(published_index(&m).unwrap().items[&2589].name_de.as_deref(), Some("Leinenstoff"));
    let m = MockClient::new();
    m.route_with_headers(PUBLISHED_INDEX, 302, "", &[("location", "https://evil.test/index.json.gz")]);
    assert!(published_index(&m).is_err(), "a redirect off the allowlist");
}

/// An auction of item 7 as the scans hold it.
fn listed(id: u64, quantity: u64, unit_price: i64, time_left: TimeLeft) -> RawAuction {
    RawAuction { id, item_id: 7, variant: String::new(), quantity, unit_price, time_left }
}

/// The first `n` ids followed from `from` on.
fn followed_ids(from: u64, n: usize) -> Vec<u64> {
    (from..).filter(|id| followed::sampled(*id)).take(n).collect()
}

#[test]
fn a_sample_of_the_auctions_at_the_lowest_price_is_followed_to_its_end() {
    use followed::{follow, said, Count};
    use TimeLeft::{Long, VeryLong};
    let t0 = 1_798_329_600; // 27 December 2026, midnight UTC
    let hour = 3_600;
    let usual = HashMap::from([(7, 240.0)]);
    let ids = followed_ids(1_000, 4);
    let rest = (1_000..).find(|id| !followed::sampled(*id)).unwrap();
    let old = listed(1, 50, 100, VeryLong);
    // Three put at the lowest price (one not in the sample), one above it.
    let first = vec![old.clone(), listed(ids[0], 24, 90, VeryLong), listed(ids[1], 12, 90, Long), listed(rest, 5, 90, VeryLong), listed(ids[2], 5, 95, VeryLong)];
    let (open, counts) = follow(&[], &[], std::slice::from_ref(&old), t0, &first, t0 + hour, &usual, true);
    assert_eq!(open.iter().map(|f| f.0).collect::<Vec<_>>(), vec![ids[0], ids[1]], "only those at the lowest price, only the sample");
    assert!(counts.is_empty());
    // Units ahead (half of the others at its price) and its own, in days of
    // sales.
    assert!((open[0].4 - (24.0 + 8.0) / 240.0).abs() < 1e-3, "{open:?}");

    // An hour later the first is gone with most of its day left: bought.
    let second = vec![old.clone(), first[2].clone()];
    let (open, counts) = follow(&open, &counts, &first, t0 + hour, &second, t0 + 2 * hour, &usual, true);
    assert_eq!(open.len(), 1);
    let day = t0.div_euclid(DAY);
    let of = |c: &[Count], h: u32| c.iter().filter(|c| c.0 == day && c.1 == h).fold((0, 0), |a, c| (a.0 + c.3, a.1 + c.4));
    assert_eq!((of(&counts, 2), of(&counts, 8), of(&counts, 24)), ((1, 1), (0, 0), (1, 1)), "a day-long listing says nothing of the 8-hour ones: {counts:?}");
    let two = counts.iter().find(|c| c.1 == 2).unwrap();
    let p = said(32.0 / 240.0, 300.0, t0 + hour, 2);
    assert!((two.5 - p).abs() < 1e-3 && (two.6 - (1.0 - p).powi(2)).abs() < 1e-3, "{two:?} {p}");

    // The other runs to its last band and is gone there: it ran out.
    let mut last = second.clone();
    last[1].time_left = TimeLeft::Short;
    let (open, counts) = follow(&open, &counts, &second, t0 + 7 * hour, &last, t0 + 8 * hour, &usual, true);
    let (open, counts) = follow(&open, &counts, &last, t0 + 8 * hour, std::slice::from_ref(&old), t0 + 9 * hour, &usual, true);
    assert!(open.is_empty());
    assert_eq!((of(&counts, 2), of(&counts, 8), of(&counts, 24)), ((2, 1), (1, 0), (1, 1)), "{counts:?}");

    // Scans that cannot be compared: what came of it is not known, unless
    // it had stood for the hours asked.
    let f = (ids[3], t0 + 10 * hour, 3, 0, 0.1);
    let (open, cut) = follow(&[f], &[], &[], t0 + 13 * hour, &[], t0 + 20 * hour, &usual, true);
    assert!(open.is_empty());
    assert_eq!((of(&cut, 2), of(&cut, 24)), ((1, 0), (0, 0)));
    // Two weeks of counts.
    let (_, kept) = follow(&[], &counts, &[], t0 + 20 * DAY, &[], t0 + 20 * DAY + hour, &usual, true);
    assert!(kept.is_empty());
}
