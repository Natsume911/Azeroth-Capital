use super::*;
use capital_core::auctions::{aggregate, Listing};
use capital_core::market::{House, Region};

fn market() -> MarketKey {
    MarketKey::new(Region::Eu, "normal", House::Alliance)
}

fn snapshot(at: Timestamp, price: i64) -> MarketSnapshot {
    let mut quotes = aggregate(&[
        Listing { item_id: 2447, variant: String::new(), quantity: 20, unit_buyout: price },
        Listing { item_id: 2447, variant: String::new(), quantity: 5, unit_buyout: price * 2 },
        Listing { item_id: 7909, variant: "item:7909::::::1019".into(), quantity: 1, unit_buyout: 50_000 },
    ]);
    quotes[0].sold_per_day = Some(120.0);
    quotes[0].sale_rate = Some(0.4);
    quotes[0].avg_sale = Some(price - 3);
    MarketSnapshot { market: market(), source: SourceKind::Blizzard, taken_at: at, quotes }
}

#[test]
fn migrates_and_reopens() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("nested").join("capital.sqlite");
    {
        let s = Store::open(&path).unwrap();
        assert_eq!(s.schema_version().unwrap(), schema::MIGRATIONS.len() as i64);
        s.set_setting("market", "eu/normal/alliance").unwrap();
    }
    let s = Store::open(&path).unwrap();
    assert_eq!(s.setting("market").unwrap().as_deref(), Some("eu/normal/alliance"));
    s.delete_setting("market").unwrap();
    assert_eq!(s.setting("market").unwrap(), None);
}

#[test]
fn items_merge_and_search() {
    let mut s = Store::open_in_memory().unwrap();
    let mut a = ItemInfo::named(2447, "Peacebloom");
    a.vendor_sell = Some(5);
    s.upsert_items(&[a], 1).unwrap();
    let mut b = ItemInfo::named(2447, "");
    b.quality = Some(Quality::Common);
    s.upsert_items(&[b, ItemInfo::named(765, "Silverleaf")], 2).unwrap();
    let got = s.item(2447).unwrap().unwrap();
    assert_eq!(got.name, "Peacebloom");
    assert_eq!(got.vendor_sell, Some(5));
    assert_eq!(got.quality, Some(Quality::Common));
    assert_eq!(s.search_items("leaf", 10).unwrap().len(), 1);
    assert_eq!(s.search_items("2447", 10).unwrap()[0].name, "Peacebloom");
    assert_eq!(s.search_items("100%", 10).unwrap().len(), 0);
    assert_eq!(s.item_count().unwrap(), 2);
}

#[test]
fn recipes_round_trip() {
    let mut s = Store::open_in_memory().unwrap();
    let r = Recipe {
        spell_id: 2330,
        name: "Minor Healing Potion".into(),
        profession: "alchemy".into(),
        product_id: 118,
        yield_min: 1,
        yield_max: 1,
        reagents: vec![Reagent { item_id: 2447, quantity: 1 }, Reagent { item_id: 765, quantity: 1 }, Reagent { item_id: 3371, quantity: 1 }],
        recipe_item_id: None,
        taught_by: vec![1, 2],
        skill_required: Some(1),
        cooldown_secs: None,
        aliases: Vec::new(),
    };
    s.replace_recipes("umbral", std::slice::from_ref(&r), 1).unwrap();
    s.replace_recipes("umbral", std::slice::from_ref(&r), 2).unwrap();
    let all = s.recipes().unwrap();
    assert_eq!(all.len(), 1);
    assert_eq!(all[0].reagents.len(), 3);
    assert_eq!(all[0].taught_by, vec![1, 2]);
    s.upsert_recipes("addon", std::slice::from_ref(&r), 3).unwrap();
    assert_eq!(s.recipe_count().unwrap(), 2, "same id from two sources kept apart");
    s.replace_recipes("umbral", &[], 4).unwrap();
    assert_eq!(s.recipe_count().unwrap(), 1);
    assert_eq!(s.recipes_with_source().unwrap()[0].1, "addon");
}

#[test]
fn snapshots_history_and_pruning() {
    let mut s = Store::open_in_memory().unwrap();
    for i in 0..5 {
        let id = s.insert_snapshot(&snapshot(1_000 + i * 3_600, 100 + i), 2_000 + i * 3_600).unwrap();
        assert!(id.is_some());
    }
    assert!(s.insert_snapshot(&snapshot(1_000 + 4 * 3_600, 104), 2_000 + 4 * 3_600).unwrap().is_none(), "duplicate ignored");
    assert_eq!(s.snapshot_infos().unwrap().len(), DETAILED_SNAPSHOTS_KEPT as usize);
    let latest = s.latest_snapshot(&market()).unwrap().unwrap();
    assert_eq!(latest.taken_at, 1_000 + 4 * 3_600);
    let base = latest.quotes.iter().find(|q| q.item_id == 2447).unwrap();
    assert_eq!(base.min_buyout, 104);
    assert_eq!(base.depth.len(), 2);
    assert_eq!(base.sold_per_day, Some(120.0));
    assert_eq!((base.sale_rate, base.avg_sale), (Some(0.4), Some(101)));
    assert!(latest.quotes.iter().any(|q| !q.variant.is_empty() && q.sale_rate.is_none() && q.avg_sale.is_none()));
    let h = s.history(&market(), 2447, 0).unwrap();
    assert_eq!(h.len(), 5, "history survives snapshot pruning");
    assert!(s.history(&market(), 7909, 0).unwrap().is_empty(), "variants not in history");
    let series = s.market_value_series(&market(), 0).unwrap();
    assert_eq!(series[&2447].len(), 5);
    let (first, last, n) = s.history_span(&market()).unwrap().unwrap();
    assert_eq!((first, last, n), (1_000, 1_000 + 4 * 3_600, 5));
}

#[test]
fn history_compaction_keeps_one_point_per_old_day() {
    let mut s = Store::open_in_memory().unwrap();
    let day0 = 100 * DAY;
    for h in 0..24 {
        s.insert_snapshot(&snapshot(day0 + h * 3_600, 100 + h), day0 + h * 3_600).unwrap();
    }
    let removed = s.compact_history(day0 + 30 * DAY).unwrap();
    assert_eq!(removed, 23);
    let h = s.history(&market(), 2447, 0).unwrap();
    assert_eq!(h.len(), 1);
    assert_eq!(h[0].min_buyout, 123, "the last point of the day is kept");
    assert_eq!(s.compact_history(day0 + 1).unwrap(), 0, "recent history untouched");
}

#[test]
fn characters_keep_newest() {
    let s = Store::open_in_memory().unwrap();
    let export = capital_savedvars::decode_file(include_str!("../../../fixtures/AzerothCapital.sample.lua")).unwrap();
    let mut c = export.characters[0].clone();
    assert!(s.upsert_character(&c).unwrap());
    let newer = c.updated_at;
    c.updated_at = newer - 10;
    c.money = 1;
    assert!(!s.upsert_character(&c).unwrap(), "older data does not overwrite");
    let stored = s.characters().unwrap();
    assert_eq!(stored.len(), 1);
    assert_ne!(stored[0].money, 1);
    assert!(s.delete_character(&c.id).unwrap());
}

#[test]
fn ledger_deduplicates() {
    let mut s = Store::open_in_memory().unwrap();
    let export = capital_savedvars::decode_file(include_str!("../../../fixtures/AzerothCapital.sample.lua")).unwrap();
    assert_eq!(s.insert_ledger(&export.ledger).unwrap(), 2);
    assert_eq!(s.insert_ledger(&export.ledger).unwrap(), 0);
    let all = s.ledger(0, i64::MAX).unwrap();
    assert_eq!(all.len(), 2);
    assert!(all[0].at >= all[1].at);
    assert!(s.delete_ledger_entry(&all[0].id).unwrap());
}

#[test]
fn points_watchlist_fetchlog() {
    let mut s = Store::open_in_memory().unwrap();
    let export = capital_savedvars::decode_file(include_str!("../../../fixtures/AzerothCapital.sample.lua")).unwrap();
    s.upsert_points(&export.points, "addon").unwrap();
    s.upsert_points(&export.points, "addon").unwrap();
    assert_eq!(s.points().unwrap().len(), 1);
    s.set_watch(&WatchEntry { market: "eu/normal/alliance".into(), item_id: 2447, alert_below: Some(50), alert_above: None, note: None, created_at: 1 })
        .unwrap();
    assert_eq!(s.watchlist().unwrap().len(), 1);
    assert!(s.remove_watch("eu/normal/alliance", 2447).unwrap());
    let log = FetchLog { last_attempt: Some(5), last_success: Some(5), last_modified: Some("x".into()), etag: None, last_error: None };
    s.put_fetch_log("blizzard", "eu/normal/alliance", &log).unwrap();
    assert_eq!(s.fetch_log("blizzard", "eu/normal/alliance").unwrap(), log);
    assert_eq!(s.fetch_log("blizzard", "missing").unwrap(), FetchLog::default());
    assert_eq!(s.stats().unwrap()["points"], 1);
}

#[test]
fn retention_and_sales() {
    use capital_core::velocity::{RawAuction, SalesEstimate, TimeLeft};
    let mut s = Store::open_in_memory().unwrap();
    let now = 100 * DAY;
    s.insert_snapshot(&snapshot(now - 40 * DAY, 100), now - 40 * DAY).unwrap(); // blizzard, too old
    s.insert_snapshot(&snapshot(now - DAY, 100), now - DAY).unwrap();
    s.import_history(&market(), SourceKind::Umbral, &[(2447, HistoryRow { at: now - 60 * DAY, min_buyout: 90, market_value: 95, quantity: 10 })])
        .unwrap();
    s.record_sales(&market(), now - 40 * DAY, 3_600, &[SalesEstimate { item_id: 2447, units: 99, value: 1 }]).unwrap();
    s.enforce_retention(now, 90 * DAY).unwrap();
    let h = s.history(&market(), 2447, 0).unwrap();
    assert_eq!(h.len(), 2, "old Blizzard point removed, Umbral backfill kept with a 90-day setting");
    s.enforce_retention(now, 30 * DAY).unwrap();
    assert_eq!(s.history(&market(), 2447, 0).unwrap().len(), 1, "30-day setting trims every source");
    assert_eq!(s.snapshot_infos().unwrap().len(), 1);

    let auctions = vec![RawAuction { id: 1, item_id: 2447, variant: String::new(), quantity: 5, unit_price: 10, time_left: TimeLeft::Long }];
    s.replace_last_scan(&market(), &auctions).unwrap();
    assert_eq!(s.last_scan(&market()).unwrap(), auctions);
    assert!(s.sold_per_day(&market(), 0, 1).unwrap().is_none(), "not enough observed time");
    for h in 0..12 {
        s.record_sales(&market(), now + h * 3_600, 3_600, &[SalesEstimate { item_id: 2447, units: 2, value: 20 }]).unwrap();
    }
    let v = s.sold_per_day(&market(), now - DAY, 6).unwrap().unwrap();
    assert!((v[&2447] - 48.0).abs() < 1e-9, "2 per hour = 48 per day");
}

#[test]
fn a_snapshot_dated_in_the_future_is_refused_and_one_stored_before_goes() {
    let mut s = Store::open_in_memory().unwrap();
    let now = 1_765_000_000;
    assert!(s.insert_snapshot(&snapshot(now + 10 * 365 * 86_400, 9_999_999), now).is_err(), "years ahead");
    assert!(s.insert_snapshot(&snapshot(now + 600, 100), now).unwrap().is_some(), "a clock a few minutes ahead is fine");
    // One stored before the rule existed (written straight into the table).
    s.conn
        .execute("INSERT INTO snapshots(market, source, taken_at, fetched_at, quote_count) VALUES (?1, 'umbral', ?2, ?3, 0)", params![market().id(), now + 10 * 365 * 86_400, now])
        .unwrap();
    assert_eq!(s.latest_snapshot_info(&market()).unwrap().unwrap().taken_at, now + 10 * 365 * 86_400);
    s.insert_snapshot(&snapshot(now + 3_000, 120), now + 2_000).unwrap();
    assert_eq!(s.latest_snapshot_info(&market()).unwrap().unwrap().taken_at, now + 3_000, "the honest snapshot is the latest again");
}

#[test]
fn usual_prices_are_the_median_of_the_last_days_and_ignore_a_lone_spike() {
    let mut s = Store::open_in_memory().unwrap();
    let until = 100 * DAY;
    let row = |at, mv| HistoryRow { at, min_buyout: mv, market_value: mv, quantity: 5 };
    let mut rows = Vec::new();
    // Six days at about 70c, then the last hours at 1g 11s (one seller's
    // lone auction): the usual price stays where the sales were.
    for d in 1..=6 {
        rows.push((6373, row(until - d * DAY, 68 + d)));
        rows.push((6373, row(until - d * DAY + 3_600, 70)));
    }
    for h in 1..=6 {
        rows.push((6373, row(until - h * 3_600, 11_099)));
    }
    // Two days are not enough; older than the week does not count.
    rows.push((2447, row(until - DAY, 50)));
    rows.push((2447, row(until - 2 * DAY, 50)));
    rows.push((2447, row(until - 9 * DAY, 50)));
    // At `until` itself: today's snapshot, not its own reference.
    rows.push((2447, row(until, 50)));
    s.import_history(&market(), SourceKind::Umbral, &rows).unwrap();
    let usual = s.usual_prices(&market(), until).unwrap();
    assert_eq!(usual.get(&6373), Some(&71), "days of 70–72c and one day of the spike");
    assert_eq!(usual.get(&2447), None);
    // Kept, then worked out again once the history changes.
    assert!(std::sync::Arc::ptr_eq(&usual, &s.usual_prices(&market(), until).unwrap()));
    s.import_history(&market(), SourceKind::Umbral, &[(2447, row(until - 3 * DAY, 60))]).unwrap();
    assert_eq!(s.usual_prices(&market(), until).unwrap().get(&2447), Some(&50));
}

#[test]
fn the_feeds_partial_day_is_replaced_by_the_complete_one() {
    let mut s = Store::open_in_memory().unwrap();
    let today = 100 * DAY;
    let row = |at, mv| HistoryRow { at, min_buyout: mv, market_value: mv, quantity: 5 };
    // Downloaded at 01:00: today is an average of one hour, 22 % off.
    s.import_history(&market(), SourceKind::Umbral, &[(2447, row(today - 5 * DAY, 100)), (2447, row(today - DAY, 100)), (2447, row(today, 78))]).unwrap();
    // A point the app saw itself at the same moment is never overwritten.
    s.conn
        .execute("INSERT INTO price_history(market, item_id, at, min_buyout, market_value, quantity, source) VALUES (?1, 7909, ?2, 50, 50, 1, 'blizzard')", params![market().id(), today])
        .unwrap();
    // The next day's download: today complete, tomorrow partial, and an
    // old day that differs (kept as first imported).
    let n = s
        .import_history(&market(), SourceKind::Umbral, &[(2447, row(today - 5 * DAY, 90)), (2447, row(today, 100)), (2447, row(today + DAY, 60)), (7909, row(today, 70))])
        .unwrap();
    assert_eq!(n, 2, "today's partial average replaced, tomorrow added");
    let h = s.history(&market(), 2447, 0).unwrap();
    assert_eq!(h.iter().map(|r| (r.at, r.market_value)).collect::<Vec<_>>(), vec![(today - 5 * DAY, 100), (today - DAY, 100), (today, 100), (today + DAY, 60)]);
    assert_eq!(s.history(&market(), 7909, 0).unwrap()[0].market_value, 50, "what the app saw stays");
    // The same download again changes nothing.
    assert_eq!(s.import_history(&market(), SourceKind::Umbral, &[(2447, row(today, 100)), (2447, row(today + DAY, 60))]).unwrap(), 0);
}

#[test]
fn the_usual_price_is_the_cores_median_of_days() {
    let mut s = Store::open_in_memory().unwrap();
    let until = 100 * DAY;
    let mut rows = Vec::new();
    for (i, at) in [until - 6 * DAY, until - 5 * DAY + 600, until - 5 * DAY + 7_200, until - 3 * DAY, until - DAY, until - 3_600].into_iter().enumerate() {
        rows.push((2447, HistoryRow { at, min_buyout: 1, market_value: 40 + 13 * i as i64, quantity: 1 }));
    }
    s.import_history(&market(), SourceKind::Umbral, &rows).unwrap();
    let points: Vec<PricePoint> = rows.iter().map(|(_, r)| PricePoint { at: r.at, price: r.market_value }).collect();
    let core = capital_core::stats::median_of_days(&points, until - USUAL_WINDOW_SECS, until, USUAL_MIN_DAYS);
    assert_eq!(s.usual_prices(&market(), until).unwrap().get(&2447).copied(), core);
    assert!(core.is_some());
}
