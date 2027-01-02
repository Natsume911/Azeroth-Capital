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
fn item_names_in_other_languages() {
    let mut s = Store::open_in_memory().unwrap();
    assert!(s.item_names("de").unwrap().is_empty());
    let names = [(2589, "de", "Leinenstoff".to_string()), (2589, "it", "Stoffa di Lino".to_string()), (2592, "de", "Wollstoff".to_string()),
        (2589, "en", "Linen Cloth".to_string()), (765, "fr", "  ".to_string()), (0, "es", "Nada".to_string())];
    assert_eq!(s.put_item_names(&names, 1).unwrap(), 3, "English, empty names and item 0 left out");
    let de = s.item_names("de").unwrap();
    assert_eq!((de.len(), de[&2589].as_str(), de[&2592].as_str()), (2, "Leinenstoff", "Wollstoff"));
    assert_eq!(s.item_names("it").unwrap()[&2589], "Stoffa di Lino");
    assert!(s.item_names("en").unwrap().is_empty() && s.item_names("fr").unwrap().is_empty());
    // A newer name replaces the one kept.
    s.put_item_names(&[(2589, "de", "Leinenstoff (neu)".to_string())], 2).unwrap();
    assert_eq!(s.item_names("de").unwrap()[&2589], "Leinenstoff (neu)");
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

/// What the game client said of an item (the addon read it) is put over
/// the catalogues' record, and stays over it when a catalogue writes the
/// item again; a later client's word replaces an earlier one's, never the
/// reverse.
#[test]
fn the_games_word_wins_over_the_catalogues() {
    let mut s = Store::open_in_memory().unwrap();
    let mut wand = ItemInfo::named(990_201, "Demo Wand");
    wand.binding = Some(Binding::OnEquip);
    wand.max_stack = Some(20);
    s.upsert_items(&[wand.clone(), ItemInfo::named(990_202, "Demo Cap")], 1).unwrap();
    let said = GameFacts { item_id: 990_201, build: Some(71_309), binding: Some(Binding::OnPickup), max_stack: Some(1), disenchantable: Some(false) };
    assert_eq!(s.put_game_facts(&[said.clone(), GameFacts { item_id: 990_203, ..Default::default() }], 2).unwrap(), 1, "nothing said, nothing kept");
    // A catalogue writes the wand again, with its own word.
    s.upsert_items(&[wand], 3).unwrap();
    let got = s.item(990_201).unwrap().unwrap();
    assert_eq!((got.binding, got.max_stack, got.disenchantable), (Some(Binding::OnPickup), Some(1), Some(false)));
    let all = s.items().unwrap();
    assert_eq!(all.iter().find(|i| i.id == 990_201), Some(&got));
    assert_eq!(all.iter().find(|i| i.id == 990_202).unwrap().binding, None, "an item the game said nothing of");
    assert_eq!(s.search_items("Wand", 5).unwrap(), vec![got.clone()]);
    assert_eq!(s.game_facts().unwrap().get(&990_201), Some(&said));
    // An earlier client's word does not replace it; a later one's does.
    let earlier = GameFacts { item_id: 990_201, build: Some(71_000), binding: Some(Binding::OnEquip), ..Default::default() };
    s.put_game_facts(&[earlier], 4).unwrap();
    assert_eq!(s.item(990_201).unwrap().unwrap().binding, Some(Binding::OnPickup));
    let later = GameFacts { item_id: 990_201, build: Some(72_000), binding: Some(Binding::OnEquip), disenchantable: Some(true), ..Default::default() };
    s.put_game_facts(&[later], 5).unwrap();
    let got = s.item(990_201).unwrap().unwrap();
    assert_eq!((got.binding, got.max_stack, got.disenchantable), (Some(Binding::OnEquip), Some(1), Some(true)));
    // A fact whose build is not known replaces one, and is replaced.
    s.put_game_facts(&[GameFacts { item_id: 990_201, disenchantable: Some(false), ..Default::default() }], 6).unwrap();
    assert_eq!(s.item(990_201).unwrap().unwrap().disenchantable, Some(false));
    assert_eq!(s.game_facts().unwrap()[&990_201].build, Some(72_000), "the newest build of its facts");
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
fn history_compaction_goes_on_from_the_last_day_thinned() {
    let mut s = Store::open_in_memory().unwrap();
    let day0 = 100 * DAY;
    // Four days of prices, one an hour.
    for h in 0..96 {
        s.insert_snapshot(&snapshot(day0 + h * 3_600, 100 + h), day0 + h * 3_600).unwrap();
    }
    let points = |s: &Store| s.history(&market(), 2447, 0).unwrap().len();
    // The cutoff falls at noon of the second day: the first is done, half
    // of the second.
    let now = day0 + DAY + DAY / 2 + FULL_RESOLUTION_SECS;
    assert_eq!(s.compact_history(now).unwrap(), 23 + 12);
    // The next day finishes the second and half of the third.
    assert_eq!(s.compact_history(now + DAY).unwrap(), 11 + 12);
    assert_eq!(points(&s), 96 - 58);
    // Points an import adds to a day already done wait for the week's
    // whole pass, and go then.
    let row = |at| (2447, HistoryRow { at, min_buyout: 90, market_value: 95, quantity: 5 });
    s.import_history(&market(), SourceKind::Umbral, &[row(day0 + 60), row(day0 + 120)]).unwrap();
    assert_eq!(s.compact_history(now + 2 * DAY).unwrap(), 11 + 12, "the days done are left alone");
    assert_eq!(s.compact_history(now + 7 * DAY).unwrap(), 11 + 2, "once a week all of it");
    assert_eq!(points(&s), 4, "one point a day");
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
    // By day from a moment: an interval counts in the day it ends; one
    // ending on the day's last second is still that day's.
    let from = now - 6 * 3_600;
    s.record_sales(&market(), from + DAY, 3_600, &[SalesEstimate { item_id: 2447, units: 3, value: 30 }]).unwrap();
    s.record_sales(&market(), from + DAY + 3_600, 3_600, &[SalesEstimate { item_id: 2447, units: 1, value: 10 }]).unwrap();
    let by_day = s.sales_by_day(&market(), from).unwrap();
    assert_eq!(by_day[&2447], vec![(from, 12 * 2 + 3), (from + DAY, 1)]);
    assert_eq!(s.scanned_by_day(&market(), from).unwrap(), vec![(from, 13 * 3_600), (from + DAY, 3_600)]);
    assert!(s.sales_by_day(&market(), now + DAY).unwrap().is_empty());
    // One item's days, the same.
    let one = s.item_sales_by_day(&market(), 2447, from).unwrap();
    assert_eq!(one, [(from, 12 * 2 + 3), (from + DAY, 1)].into_iter().collect());
    assert!(s.item_sales_by_day(&market(), 1, from).unwrap().is_empty());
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
fn the_usual_units_are_those_of_the_days_before_at_their_last_count() {
    let mut s = Store::open_in_memory().unwrap();
    let until = 100 * DAY + 6 * 3_600;
    let row = |at, quantity| HistoryRow { at, min_buyout: 5, market_value: 5, quantity };
    let on = |day: i64, hour: i64, q| (2447, row(day * DAY + hour * 3_600, q));
    // Three days before (the first counted twice), and today's: left out.
    let mut rows = vec![on(97, 1, 900), on(97, 23, 240), on(98, 5, 250), on(99, 5, 260), on(100, 1, 4_000)];
    // Two days before: not enough.
    rows.extend([(765, row(98 * DAY, 10)), (765, row(99 * DAY, 10)), (765, row(100 * DAY, 10))]);
    s.import_history(&market(), SourceKind::Umbral, &rows).unwrap();
    let units = s.usual_units(&market(), until).unwrap();
    assert_eq!((units.get(&2447), units.get(&765)), (Some(&250.0), None));
    s.import_history(&market(), SourceKind::Umbral, &[(765, row(97 * DAY, 30))]).unwrap();
    assert_eq!(s.usual_units(&market(), until).unwrap().get(&765), Some(&10.0), "worked out again");
}

#[test]
fn a_week_a_market_reset_moved_is_no_level() {
    let mut s = Store::open_in_memory().unwrap();
    let until = 100 * DAY + 12 * 3_600;
    let day = 100 * DAY;
    let row = |at, mv| HistoryRow { at, min_buyout: mv, market_value: mv, quantity: 5 };
    let mut rows = Vec::new();
    for d in 0..=6 {
        // Reset four days ago, back this morning: its middle price is the
        // reset's own. The other sold at 100 all week, and someone sells it
        // at 20 today: a dump, not a reset.
        rows.push((6373, row(day - d * DAY + 3_600, if (1..=4).contains(&d) { 1_811 } else { 29 })));
        rows.push((2447, row(day - d * DAY + 3_600, if d == 0 { 20 } else { 100 })));
    }
    s.import_history(&market(), SourceKind::Umbral, &rows).unwrap();
    assert_eq!(s.usual_prices(&market(), until).unwrap().get(&6373), Some(&1_811));
    let unsettled = s.unsettled_items(&market(), until).unwrap();
    assert!(unsettled.contains(&6373) && !unsettled.contains(&2447));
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

/// A database of the version before the record of the player's own results
/// opens as the new one: the names of other players gone, the invoices
/// keyed with them keyed again without, nothing counted twice.
#[test]
fn a_database_of_the_previous_version_is_upgraded_and_forgets_other_players() {
    use capital_core::ledger::{invoice_id, invoice_id_from_key, EntryKind};
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("old.sqlite");
    let raw = |character: &str, key: &str| format!("inv-{:016x}", capital_core::ledger::fnv1a(format!("{character}|{key}").as_bytes()));
    let at = 490_265 * 3_600 + 120;
    {
        // The schema as the previous version left it.
        let mut conn = rusqlite::Connection::open(&path).unwrap();
        for (i, sql) in schema::MIGRATIONS.iter().enumerate().take(schema::NO_NAMES - 1) {
            let tx = conn.transaction().unwrap();
            tx.execute_batch(sql).unwrap();
            tx.pragma_update(None, "user_version", (i + 1) as i64).unwrap();
            tx.commit().unwrap();
        }
        let add = |id: &str, kind: &str, item: &str, n: i64, amount: i64, who: Option<&str>| {
            conn.execute(
                "INSERT INTO ledger(id, at, character_id, kind, item_name, quantity, amount, fee, counterparty) VALUES (?1, ?2, 'C1', ?3, ?4, ?5, ?6, 0, ?7)",
                params![id, at, kind, item, n, amount, who],
            )
            .unwrap();
        };
        // Two alike sales to two buyers (both copy 1 of their keys), a third
        // alike as copy 2, a purchase from a seller, one invoice without a
        // name, one from before the addon keyed invoices, one typed in.
        add(&raw("C1", "sale|Elixir|5|42750|Abc|490265#1"), "sale", "Elixir", 5, 42_750, Some("Abc"));
        add(&raw("C1", "sale|Elixir|5|42750|Xyz|490265#1"), "sale", "Elixir", 5, 42_750, Some("Xyz"));
        add(&raw("C1", "sale|Elixir|5|42750|Abc|490265#2"), "sale", "Elixir", 5, 42_750, Some("Abc"));
        add(&raw("C1", "purchase|Peacebloom|20|6000|Def|490265#1"), "purchase", "Peacebloom", 20, -6_000, Some("Def"));
        add(&raw("C1", "sale|Ore|2|900||490265#1"), "sale", "Ore", 2, 900, None);
        add(&invoice_id("C1", EntryKind::Sale, "Cloth", 300, at), "sale", "Cloth", 1, 300, Some("Ghi"));
        add("manual-1", "manual", "Gift", 1, 100, Some("Jkl"));
    }
    let mut s = Store::open(&path).unwrap();
    assert_eq!(s.schema_version().unwrap(), schema::MIGRATIONS.len() as i64);
    let rows = s.ledger(0, i64::MAX).unwrap();
    assert_eq!(rows.len(), 7, "nothing lost, nothing doubled");
    assert!(rows.iter().all(|e| e.counterparty.is_none()), "no other player's name is kept");
    let ids: std::collections::HashSet<String> = rows.iter().map(|e| e.id.clone()).collect();
    for k in 1..=3 {
        assert!(ids.contains(&invoice_id_from_key("C1", &format!("sale|Elixir|5|42750||490265#{k}"))), "copy {k}");
    }
    assert!(ids.contains(&invoice_id_from_key("C1", "purchase|Peacebloom|20|6000||490265#1")));
    assert!(ids.contains(&invoice_id_from_key("C1", "sale|Ore|2|900||490265#1")));
    assert!(ids.contains(&invoice_id("C1", EntryKind::Sale, "Cloth", 300, at)), "an invoice keyed before the addon had keys keeps its id");
    assert!(ids.contains("manual-1"));
    // The same invoices read again from a file written after the update:
    // all known.
    let again: Vec<LedgerEntry> = rows.to_vec();
    assert_eq!(s.insert_ledger(&again).unwrap(), 0);
    // The new tables are there and empty.
    assert!(s.own_auction_records(0).unwrap().is_empty());
    assert!(s.advice_records(0).unwrap().is_empty());
    assert_eq!(s.calibration("front_n0").unwrap(), None);
}

#[test]
fn the_record_of_own_auctions_advice_and_play_is_kept_and_completed() {
    use capital_core::record::{AdviceForecast, AdviceOutcome, AdviceRecord, Outcome, OwnAuctionRecord, PlayDay};
    let mut s = Store::open_in_memory().unwrap();
    let post = OwnAuctionRecord {
        id: "C1:77".into(),
        character_id: "C1".into(),
        market: "eu/normal/alliance".into(),
        auction_id: Some(77),
        item_id: 118,
        quantity: 5,
        unit_price: 4_500,
        duration: 24,
        deposit: 60,
        ahead: Some(3),
        lowest: Some(4_501),
        posted_at: 1_000,
        outcome: None,
        ended_at: None,
        sold: 0,
        source: None,
        advice_id: Some(4),
        previous: None,
    };
    s.upsert_own_auctions(std::slice::from_ref(&post)).unwrap();
    // The outcome comes later, from the mail: it completes the row and
    // keeps what the post knew.
    let end = OwnAuctionRecord { outcome: Some(Outcome::Sold), ended_at: Some(9_000), sold: 5, source: Some("mail".into()), advice_id: None, ahead: None, ..post.clone() };
    s.upsert_own_auctions(&[end]).unwrap();
    let rows = s.own_auction_records(0).unwrap();
    assert_eq!(rows.len(), 1);
    assert_eq!((rows[0].outcome, rows[0].sold, rows[0].advice_id, rows[0].ahead), (Some(Outcome::Sold), 5, Some(4), Some(3)));
    // An advice is logged once a day per character, kind and item.
    let a = AdviceRecord {
        id: 0,
        made_at: 86_400 * 3 + 10,
        market: "eu/normal/alliance".into(),
        character_id: "C1".into(),
        kind: "sell".into(),
        item_id: 118,
        spell_id: 0,
        quantity: 5.0,
        price: Some(4_500),
        duration: Some(24),
        gold: None,
        forecast: AdviceForecast { p_first: Some(0.8), speed: Some("within_day".into()), ..Default::default() },
        state: "open".into(),
    };
    let k = s.log_advice(&a, Some("{}")).unwrap();
    assert_eq!(s.log_advice(&AdviceRecord { made_at: a.made_at + 600, ..a.clone() }, None).unwrap(), k, "the same advice that day");
    let read = s.advice_records(0).unwrap();
    assert_eq!(read.len(), 1);
    assert_eq!(read[0].forecast.p_first, Some(0.8));
    s.set_advice_outcome(&AdviceOutcome { advice_id: k, posted: 5, sold: 5, first_sold_out: Some(true), ..Default::default() }, "closed", 10_000).unwrap();
    assert_eq!(s.advice_outcomes(0).unwrap()[0].first_sold_out, Some(true));
    assert_eq!(s.advice_records(0).unwrap()[0].state, "closed");
    // Play time: a day only grows.
    let day = PlayDay { character_id: "C1".into(), day: 20_000, seconds: 600, auction: 120, hours: 1 << 21, ..Default::default() };
    s.upsert_play_time(std::slice::from_ref(&day)).unwrap();
    s.upsert_play_time(&[PlayDay { seconds: 300, hours: 1 << 8, ..day }]).unwrap();
    let days = s.play_days(0).unwrap();
    assert_eq!((days[0].seconds, days[0].hours), (600, (1 << 21) | (1 << 8)));
    // Calibration keeps its last nine values.
    for i in 0..12 {
        s.put_calibration("front_n0", i, 8.0 + i as f64, 60, None).unwrap();
    }
    assert_eq!(s.calibration("front_n0").unwrap(), Some((11, 19.0, 60)));
    // A table is read back as its latest run: a key that run did not write
    // (a class that vanished) is not part of it.
    s.put_calibrations(&[("band:m:price:1:0:3:p50".into(), 0.1, 300), ("band:m:price:1:0:4:p50".into(), 0.2, 250)], 100, None).unwrap();
    s.put_calibrations(&[("band:m:price:1:0:3:p50".into(), 0.15, 320), ("band:m:pick:all:p50".into(), f64::NAN, 1)], 200, None).unwrap();
    let (at, rows) = s.calibration_run("band:m:price:").unwrap().unwrap();
    assert_eq!((at, rows), (200, vec![("band:m:price:1:0:3:p50".to_string(), 0.15, 320)]));
    assert_eq!(s.calibration_run("band:m:pick:").unwrap(), None, "not a number is never stored");
    assert_eq!(s.calibration_run("band:other:").unwrap(), None);
    // Retention: market prices of an advice go after 30 days; the record stays 400.
    let now = 86_400 * 500;
    s.enforce_retention(now, MAX_HISTORY_SECS).unwrap();
    assert!(s.own_auction_records(0).unwrap().is_empty(), "posted over 400 days before");
}

/// The addon keeps its last ends only: a save can hold the return of what
/// was left of a stack and no longer the sale before it.
#[test]
fn a_stack_sold_in_part_stays_sold_when_a_later_save_has_only_its_return() {
    use capital_core::record::{Outcome, OwnAuctionRecord};
    let mut s = Store::open_in_memory().unwrap();
    let sold = OwnAuctionRecord {
        id: "C1:77".into(),
        character_id: "C1".into(),
        market: "eu/normal/alliance".into(),
        auction_id: Some(77),
        item_id: 118,
        quantity: 20,
        unit_price: 4_500,
        duration: 24,
        deposit: 100,
        ahead: None,
        lowest: None,
        posted_at: 1_000,
        outcome: Some(Outcome::Sold),
        ended_at: Some(9_000),
        sold: 12,
        source: Some("mail".into()),
        advice_id: None,
        previous: None,
    };
    s.upsert_own_auctions(std::slice::from_ref(&sold)).unwrap();
    s.upsert_own_auctions(&[OwnAuctionRecord { outcome: Some(Outcome::Expired), ended_at: Some(90_000), sold: 0, ..sold.clone() }]).unwrap();
    let rows = s.own_auction_records(0).unwrap();
    assert_eq!((rows[0].outcome, rows[0].sold, rows[0].ended_at), (Some(Outcome::Sold), 12, Some(90_000)));
    assert_eq!(rows[0].deposit_lost(), 40, "the deposit of the eight returned");
    // One that sold nothing did expire.
    let none = OwnAuctionRecord { id: "C1:78".into(), auction_id: Some(78), outcome: None, ended_at: None, sold: 0, source: None, ..sold };
    s.upsert_own_auctions(std::slice::from_ref(&none)).unwrap();
    s.upsert_own_auctions(&[OwnAuctionRecord { outcome: Some(Outcome::Expired), ended_at: Some(90_000), ..none }]).unwrap();
    assert_eq!(s.own_auction_records(0).unwrap()[1].outcome, Some(Outcome::Expired));
}

/// One record nobody can read hides that character, not every one.
#[test]
fn a_character_that_cannot_be_read_does_not_hide_the_others() {
    let s = Store::open_in_memory().unwrap();
    let c = capital_savedvars::decode_file(include_str!("../../../fixtures/AzerothCapital.sample.lua")).unwrap().characters.remove(0);
    for id in ["C1", "C2"] {
        s.upsert_character(&Character { id: id.into(), ..c.clone() }).unwrap();
    }
    s.conn.execute("UPDATE characters SET data = '{\"id\":7}' WHERE id = 'C1'", []).unwrap();
    assert_eq!(s.characters().unwrap().iter().map(|c| c.id.as_str()).collect::<Vec<_>>(), ["C2"]);
    let bad = s.unreadable_characters().unwrap();
    assert_eq!(bad.len(), 1);
    assert_eq!(bad[0].0, "C1");
}

/// The app and `capital sync` on one database: who reads before writing
/// waits for the other's write, it does not fail at once.
#[test]
fn two_connections_that_write_wait_for_each_other() {
    use capital_core::item::ItemInfo;
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("capital.sqlite");
    let mut stores = [Store::open(&path).unwrap(), Store::open(&path).unwrap()];
    std::thread::scope(|s| {
        for (k, db) in stores.iter_mut().enumerate() {
            s.spawn(move || {
                for n in 0..150u32 {
                    let items: Vec<ItemInfo> = (0..20).map(|i| ItemInfo::named(1 + i, format!("{k} {n}"))).collect();
                    db.upsert_items(&items, i64::from(n)).unwrap();
                }
            });
        }
    });
}

#[test]
fn the_goals_memory_and_what_an_advice_realised_are_kept() {
    use capital_core::record::{AdviceForecast, AdviceOutcome, AdviceRecord};
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("v11.sqlite");
    // A database of the version before, with an advice and its outcome.
    {
        let mut conn = rusqlite::Connection::open(&path).unwrap();
        for (i, sql) in schema::MIGRATIONS.iter().enumerate().take(11) {
            let tx = conn.transaction().unwrap();
            tx.execute_batch(sql).unwrap();
            tx.pragma_update(None, "user_version", (i + 1) as i64).unwrap();
            tx.commit().unwrap();
        }
        conn.execute("INSERT INTO advice(id, made_at, day, market, character_id, kind, quantity, forecast) VALUES (1, 100, 0, 'eu/normal/alliance', 'C1', 'sell', 5, '{}')", []).unwrap();
        conn.execute("INSERT INTO advice_outcome(advice_id, posted, sold, updated_at) VALUES (1, 5, 3, 200)", []).unwrap();
    }
    let s = Store::open(&path).unwrap();
    assert_eq!(s.schema_version().unwrap(), schema::MIGRATIONS.len() as i64);
    let o = &s.advice_outcomes(0).unwrap()[0];
    assert_eq!((o.posted, o.sold, o.realised, o.left_units, o.left_value), (5, 3, None, 0, 0), "kept, with nothing realised yet");
    // A closed batch: its profit and what was left at the merchant's price.
    let a = AdviceRecord {
        id: 0,
        made_at: 86_400 * 3,
        market: "eu/normal/alliance".into(),
        character_id: "C1".into(),
        kind: "craft".into(),
        item_id: 118,
        spell_id: 7,
        quantity: 10.0,
        price: None,
        duration: None,
        gold: Some(5_000),
        forecast: AdviceForecast { profit: Some(2_000), p10: Some(500), p50: Some(1_900), p90: Some(3_500), cost: Some(5_000), units: Some(10.0), ..Default::default() },
        state: "open".into(),
    };
    let k = s.log_advice(&a, None).unwrap();
    assert_eq!(s.advice_records(86_400).unwrap()[0].forecast.cost, Some(5_000));
    s.set_advice_outcome(&AdviceOutcome { advice_id: k, done: 10.0, posted: 10, sold: 8, realised: Some(1_234), left_units: 2, left_value: 40, closed_at: Some(86_400 * 5), ..Default::default() }, "closed", 86_400 * 5).unwrap();
    let o = s.advice_outcomes(86_400).unwrap().into_iter().find(|o| o.advice_id == k).unwrap();
    assert_eq!((o.realised, o.left_units, o.left_value), (Some(1_234), 2, 40));
    // The goal's memory: the first odds of a day stay; the outcome at the
    // deadline is set once; it goes 30 days after the deadline.
    let deadline = 86_400 * 20;
    let day = |d: i64, tenths: u8| GoalLogRow { day: d, goal: 10_000_000, deadline, gold: 6_000_000, tenths: Some(tenths), needed: Some(400_000), plan: Some(380_000), ..Default::default() };
    s.put_goal_day(&day(10, 7)).unwrap();
    s.put_goal_day(&day(10, 9)).unwrap();
    s.put_goal_day(&day(11, 6)).unwrap();
    let rows = s.goal_days(Some((10_000_000, deadline))).unwrap();
    assert_eq!(rows.iter().map(|r| r.tenths).collect::<Vec<_>>(), vec![Some(7), Some(6)]);
    assert_eq!(s.set_goal_outcome(10_000_000, deadline, true, 10_500_000).unwrap(), 2);
    assert_eq!(s.set_goal_outcome(10_000_000, deadline, false, 1).unwrap(), 0, "set once");
    assert!(s.goal_days(None).unwrap().iter().all(|r| r.reached == Some(true) && r.final_gold == Some(10_500_000)));
    let mut s = s;
    s.enforce_retention(deadline + 29 * 86_400, MAX_HISTORY_SECS).unwrap();
    assert_eq!(s.goal_days(None).unwrap().len(), 2);
    s.enforce_retention(deadline + 31 * 86_400, MAX_HISTORY_SECS).unwrap();
    assert!(s.goal_days(None).unwrap().is_empty());
}

#[test]
fn auction_lives_are_kept_compact_and_short() {
    use capital_core::lives::{step, LifeEnd};
    use capital_core::velocity::{RawAuction, TimeLeft};
    let raw = |id: u64, qty: u64, price: i64, tl: TimeLeft| RawAuction { id, item_id: 2447, variant: String::new(), quantity: qty, unit_price: price, time_left: tl };
    let mut s = Store::open_in_memory().unwrap();
    let m = "eu/normal/alliance";
    let t0 = 86_400 * 20_000;
    let sales: HashMap<ItemId, f64> = [(2447, 120.0)].into_iter().collect();
    let s0 = vec![raw(1, 5, 100, TimeLeft::VeryLong)];
    let s1 = vec![raw(1, 5, 100, TimeLeft::VeryLong), raw(2, 10, 99, TimeLeft::VeryLong), raw(3, 4, 120, TimeLeft::Long)];
    let s2 = vec![raw(3, 4, 120, TimeLeft::Long)];
    // The first scan pair: two lives start (the auction of the first scan
    // has none: its posting time is not known).
    let ended = s.record_life_step(m, &step(&s0, t0, &s1, t0 + 3_600, &sales), t0, t0 + 3_600).unwrap();
    assert!(ended.is_empty());
    assert_eq!(s.life_counts(m).unwrap().lives, 2);
    // An hour later the new lowest is gone with hours left: gone early.
    let ended = s.record_life_step(m, &step(&s1, t0 + 3_600, &s2, t0 + 7_200, &sales), t0 + 3_600, t0 + 7_200).unwrap();
    assert_eq!(ended.len(), 1, "auction 1 had no life");
    let l = &ended[0];
    assert_eq!((l.auction_id, l.end, l.first_seen, l.last_seen, l.ended_at), (2, LifeEnd::GoneEarly, t0 + 3_600, t0 + 3_600, Some(t0 + 7_200)));
    assert_eq!(l.day_sales, Some(120.0));
    assert_eq!(s.life(m, 2).unwrap().unwrap().end, LifeEnd::GoneEarly);
    let rows = s.life_curve_rows(m, 0, i64::MAX).unwrap();
    assert_eq!(rows.iter().map(|r| (r.horizon, r.cases, r.gone)).collect::<Vec<_>>(), vec![(2, 1, 1), (24, 1, 1)]);
    assert_eq!(s.life_hour_rows(m, 0, i64::MAX).unwrap().iter().map(|r| r.seconds).sum::<i64>(), 7_200);
    // The scans break off: the open life is cut, and what it showed counts
    // at two hours (it was there for longer).
    assert_eq!(s.cut_lives(m, t0 + 3 * 3_600 + 7_200).unwrap(), 1);
    let l = s.life(m, 3).unwrap().unwrap();
    assert_eq!(l.end, LifeEnd::Cut);
    assert!(s.life_curve_rows(m, 0, i64::MAX).unwrap().iter().any(|r| r.horizon == 2 && r.cases == 1 && r.gone == 0));
    assert_eq!(s.lives_first_seen(m, t0, t0 + 3_601).unwrap().len(), 2);
    assert_eq!(s.lives_of_items(m, &[2447], t0).unwrap().len(), 2);
    assert!(s.lives_of_items(m, &[1], t0).unwrap().is_empty());
    // Scores, and the retention: raw lives 7 days, the rest 30.
    let day = t0 / 86_400;
    s.put_life_scores(m, &[capital_core::lives::DayScore { day, horizon: 24, cases: 10, curves: 1.0, curves_quarter: 1.1, recon: 2.0, recon_hours: 1.9, diff_sq: 0.5, hours_diff_sq: 0.1 }]).unwrap();
    assert_eq!(s.life_scores(m, 0).unwrap()[0].diff_sq, 0.5);
    s.enforce_retention(t0 + 8 * 86_400, MAX_HISTORY_SECS).unwrap();
    assert_eq!(s.life_counts(m).unwrap().lives, 0);
    assert!(!s.life_curve_rows(m, 0, i64::MAX).unwrap().is_empty() && !s.life_scores(m, 0).unwrap().is_empty());
    s.enforce_retention(t0 + 31 * 86_400, MAX_HISTORY_SECS).unwrap();
    assert!(s.life_curve_rows(m, 0, i64::MAX).unwrap().is_empty() && s.life_scores(m, 0).unwrap().is_empty() && s.life_hour_rows(m, 0, i64::MAX).unwrap().is_empty());
    assert!(s.stats().unwrap().contains_key("auction_life"));
    assert!(s.database_bytes().unwrap() > 0);
}

#[test]
fn what_the_scans_saw_of_own_auctions_is_kept_beside_the_record() {
    use capital_core::record::{Outcome, OwnAuctionRecord};
    let mut s = Store::open_in_memory().unwrap();
    let t0 = 86_400 * 20_000;
    let rec = OwnAuctionRecord {
        id: "C1:42".into(),
        character_id: "C1".into(),
        market: "eu/normal/alliance".into(),
        auction_id: Some(42),
        item_id: 2447,
        quantity: 5,
        unit_price: 100,
        duration: 24,
        deposit: 30,
        ahead: Some(0),
        lowest: Some(101),
        posted_at: t0,
        outcome: None,
        ended_at: None,
        sold: 0,
        source: None,
        advice_id: None,
        previous: None,
    };
    s.upsert_own_auctions(std::slice::from_ref(&rec)).unwrap();
    let trace = ScanTrace { scan_id: Some(42), matched: Some("id".into()), seen: Some(t0 + 3_600), left: Some(5), gone: Some("early".into()), after: Some(t0 + 3_600), gone_at: Some(t0 + 7_200) };
    s.set_own_scan("C1:42", &trace).unwrap();
    s.set_own_id_check("C1:42", 1).unwrap();
    s.set_own_id_check("C1:42", -1).unwrap();
    // The addon's record later says how it ended: the scans' trace stays.
    s.upsert_own_auctions(&[OwnAuctionRecord { outcome: Some(Outcome::Sold), ended_at: Some(t0 + 9_000), sold: 5, source: Some("mail".into()), ..rec }]).unwrap();
    let rows = s.own_scans(Some("eu/normal/alliance"), 0).unwrap();
    assert_eq!(rows.len(), 1);
    assert_eq!((rows[0].outcome, rows[0].id_check, &rows[0].trace), (Some(Outcome::Sold), Some(1), &trace), "the first check stays");
    assert!(s.own_scans(Some("eu/normal/horde"), 0).unwrap().is_empty());
    assert_eq!(s.own_scans(None, 0).unwrap().len(), 1);
    // Forgotten after 30 days; the auction stays in the record.
    s.enforce_retention(t0 + 31 * 86_400, MAX_HISTORY_SECS).unwrap();
    let rows = s.own_scans(None, 0).unwrap();
    assert_eq!((rows[0].trace.clone(), rows[0].id_check, rows[0].outcome), (ScanTrace::default(), None, Some(Outcome::Sold)));
}

#[test]
fn the_scans_sales_survive_the_upgrade_to_sales_by_source() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("v13.sqlite");
    {
        let mut conn = rusqlite::Connection::open(&path).unwrap();
        for (i, sql) in schema::MIGRATIONS.iter().enumerate().take(13) {
            let tx = conn.transaction().unwrap();
            if i + 1 == schema::NO_NAMES {
                rekey_named_invoices(&tx).unwrap();
            }
            tx.execute_batch(sql).unwrap();
            tx.pragma_update(None, "user_version", (i + 1) as i64).unwrap();
            tx.commit().unwrap();
        }
        conn.execute("INSERT INTO sales_intervals(market, at, seconds) VALUES ('eu/normal/alliance', 7200, 3600)", []).unwrap();
        conn.execute("INSERT INTO sales(market, item_id, at, units, value) VALUES ('eu/normal/alliance', 2447, 7200, 6, 60)", []).unwrap();
    }
    let s = Store::open(&path).unwrap();
    let o = s.sales_observed(&market(), 0).unwrap().unwrap();
    assert_eq!((o.source.as_str(), o.seconds), (SCAN_SALES, 3_600), "the old rows are the scans'");
    assert!((o.rates[&2447] - 144.0).abs() < 1e-9);
}

#[test]
fn sales_of_two_sources_are_never_added_together() {
    use capital_core::velocity::SalesEstimate;
    let mut s = Store::open_in_memory().unwrap();
    let h0 = 1_796_936_400;
    // The house's own scans: three hours, 2 units an hour.
    for h in 0..3 {
        s.record_sales(&market(), h0 + h * 3_600, 3_600, &[SalesEstimate { item_id: 2447, units: 2, value: 20 }]).unwrap();
    }
    assert_eq!(s.sales_observed(&market(), 0).unwrap().unwrap().source, SCAN_SALES);
    // The measured hours: 24 of them, 1 unit an hour, and one older hour of
    // the item downloaded on its own, outside the hours observed.
    let hours: Vec<Timestamp> = (0..24).map(|h| h0 - 21 * 3_600 + h * 3_600).collect();
    let mut rows: Vec<(ItemId, Timestamp, u64, i64)> = hours.iter().map(|at| (2447, *at, 1, 10)).collect();
    rows.push((2447, h0 - 300 * 3_600, 500, 5_000));
    rows.push((7909, h0, 0, 0));
    assert_eq!(s.record_hourly_sales(&market(), TK_SOURCE, &hours, &rows).unwrap(), 24 + 25, "units 0 are not rows");
    // Given again (the next overview repeats 23 hours): the same rows.
    s.record_hourly_sales(&market(), TK_SOURCE, &hours, &rows).unwrap();
    let o = s.sales_observed(&market(), 0).unwrap().unwrap();
    assert_eq!((o.source.as_str(), o.seconds), (TK_SOURCE, 24 * 3_600), "the source that observed longest");
    assert!((o.rates[&2447] - 24.0).abs() < 1e-9, "its hours only, never the scans' nor an hour it did not observe: {}", o.rates[&2447]);
    assert_eq!(s.sales_source(&market(), h0).unwrap(), Some((SCAN_SALES.to_string(), 3 * 3_600)), "a tie goes to the scans");
    // Observed first: a week of the house's own scans (sales inferred from
    // two scans) gives way to a day measured by auctionhouse.tk.gg.
    for h in 3..(7 * 24) {
        s.record_sales(&market(), h0 + h * 3_600, 3_600, &[SalesEstimate { item_id: 2447, units: 2, value: 20 }]).unwrap();
    }
    let o = s.sales_observed(&market(), 0).unwrap().unwrap();
    assert_eq!((o.source.as_str(), o.seconds), (TK_SOURCE, 24 * 3_600), "observed, not inferred");
    // Under 20 measured hours, the longest still: here the scans.
    assert_eq!(s.sales_source(&market(), h0 - 10 * 3_600).unwrap().map(|x| x.0), Some(SCAN_SALES.to_string()), "10 hours measured: the scans' week");
    // A reader that needs 72 hours hour by hour: the scans' week beside a
    // day measured.
    assert_eq!(s.sales_source_from(&market(), 0, 72 * 3_600).unwrap().map(|x| x.0), Some(SCAN_SALES.to_string()), "72 hours wanted: the scans' week");
    let by_day = s.sales_by_day(&market(), h0 - 22 * 3_600).unwrap();
    assert_eq!(by_day[&2447].iter().map(|d| d.1).sum::<u64>(), 24);
    assert_eq!(s.scanned_by_day(&market(), h0 - 22 * 3_600).unwrap().iter().map(|d| d.1).sum::<i64>(), 24 * 3_600);
    let (observed, sold) = s.hourly_sales(&market(), TK_SOURCE, h0 - DAY).unwrap();
    assert_eq!((observed.len(), sold[&2447].len()), (24, 24));
    // Turned off: everything it brought goes.
    s.fill_history(&market(), TK_SOURCE, &[(2447, HistoryRow { at: h0, min_buyout: 9, market_value: 9, quantity: 1 })], 3_600).unwrap();
    assert!(s.forget_tk().unwrap() > 24 + 25);
    assert_eq!(s.sales_observed(&market(), 0).unwrap().unwrap().source, SCAN_SALES);
    assert!(s.history(&market(), 2447, 0).unwrap().is_empty());
}

#[test]
fn measured_hours_fill_the_gaps_and_keep_to_thirty_days() {
    let mut s = Store::open_in_memory().unwrap();
    let now = 100 * DAY + 1_800;
    s.insert_snapshot(&snapshot(now - 3_000, 100), now).unwrap();
    let row = |at: Timestamp, p: i64| (2447, HistoryRow { at, min_buyout: p, market_value: p, quantity: 5 });
    // The hour of the snapshot already has its point; two hours do not.
    let n = s.fill_history(&market(), TK_SOURCE, &[row(now - 3_600 - 600, 1), row(now - 2 * 3_600, 7), row(now - 3 * 3_600, 8)], 3_600).unwrap();
    assert_eq!(n, 2);
    let h = s.history(&market(), 2447, 0).unwrap();
    assert_eq!(h.iter().map(|r| r.market_value).collect::<Vec<_>>(), vec![8, 7, snapshot(0, 100).quotes[0].market_value], "never over a point the house has");
    // A day: only a day without any point.
    assert_eq!(s.fill_history(&market(), TK_DAILY_SOURCE, &[row(now - DAY / 2, 3)], DAY).unwrap(), 0);
    assert_eq!(s.fill_history(&market(), TK_DAILY_SOURCE, &[row(now - 40 * DAY, 3), row(now - 5 * DAY, 4)], DAY).unwrap(), 2);
    let candle = capital_core::auctions::DayCandle { day: now - 40 * DAY, close: Some(3), vol: Some(12), sure: Some(4), hours: 20, ..Default::default() };
    s.put_tk_daily(&market(), 2447, &[candle, capital_core::auctions::DayCandle { day: now - 5 * DAY, vol: Some(9), sure: None, hours: 24, ..candle }]).unwrap();
    s.set_tk_item(&market(), 2447, &TkItemState { history_at: Some(now - 5 * DAY), daily_at: Some(now - 5 * DAY), daily_due: false }).unwrap();
    assert_eq!(s.mark_tk_daily_due(&market()).unwrap(), 1);
    assert!(s.tk_items(&market()).unwrap()[&2447].daily_due);
    let (days, sold) = s.tk_daily_sales(&market(), 0).unwrap();
    assert_eq!((days.len(), sold[&2447].clone()), (1, vec![(now - 40 * DAY + DAY / 2, 12)]), "a day before the source's current rules does not count");
    assert_eq!(days[0].1, 20 * 3_600);
    // Ninety days of history kept: the hourly points go at 30 days, the
    // daily candles and their points stay.
    s.fill_history(&market(), TK_SOURCE, &[row(now - 35 * DAY, 2)], 3_600).unwrap();
    s.enforce_retention(now, 90 * DAY).unwrap();
    let kept: Vec<i64> = s.history(&market(), 2447, 0).unwrap().iter().map(|r| r.at).collect();
    assert!(!kept.contains(&(now - 35 * DAY)) && kept.contains(&(now - 40 * DAY)), "{kept:?}");
    assert_eq!(s.tk_daily(&market(), 2447, 0).unwrap().len(), 2);
    // Thirty days: the candles go too.
    s.enforce_retention(now, 30 * DAY).unwrap();
    assert_eq!(s.tk_daily(&market(), 2447, 0).unwrap().len(), 1);
    assert_eq!(s.tk_items(&market()).unwrap().len(), 1);
    s.enforce_retention(now + 26 * DAY, 30 * DAY).unwrap();
    assert!(s.tk_items(&market()).unwrap().is_empty(), "downloaded again when still wanted, after its data has gone");
}

#[test]
fn nameless_ledger_twins_are_removed() {
    use capital_core::ledger::{EntryKind, LedgerEntry};
    let mut db = Store::open_in_memory().unwrap();
    let entry = |id: &str, name: &str, at: i64| LedgerEntry { id: id.into(), at, character_id: "c".into(), kind: EntryKind::Purchase, item_id: None, item_name: name.into(), quantity: 57, amount: -83_700, fee: 0, counterparty: None, note: None };
    db.insert_ledger(&[entry("a", "", 1_000), entry("b", "Firebloom", 1_200), entry("c", "", 9_000)]).unwrap();
    assert_eq!(db.drop_nameless_ledger_twins().unwrap(), 1, "only the twin of a named row");
    assert_eq!(db.drop_nameless_ledger_twins().unwrap(), 0);
}

#[test]
fn the_players_own_disenchants_are_kept_as_counts_that_only_grow() {
    use capital_core::disenchant::ObservedBand;
    let mut db = Store::open_in_memory().unwrap();
    let band = |n: u32, dust: u64| ("2:armor:35".to_string(), ObservedBand { n, results: vec![(11083, dust), (11134, 2)] });
    assert_eq!(db.upsert_disenchant_bands(&[band(20, 70)], 1_000).unwrap(), 1);
    // An older save with fewer of the band leaves it as it is.
    assert_eq!(db.upsert_disenchant_bands(&[band(12, 40)], 2_000).unwrap(), 0);
    assert_eq!(db.disenchant_bands().unwrap()["2:armor:35"], band(20, 70).1);
    db.upsert_disenchant_bands(&[band(21, 74)], 3_000).unwrap();
    assert_eq!(db.disenchant_bands().unwrap()["2:armor:35"].n, 21);
    // One by one: the same disenchant read again is kept once; kept as long
    // as the player's own record, the counts for good.
    let one = capital_savedvars::export::DisenchantRecord { at: 5_000, item_id: 990_101, band: "2:armor:35".into(), quality: Some(2), item_level: Some(33), results: vec![(11083, 3)] };
    assert_eq!(db.insert_disenchant_log(&[one.clone(), one.clone()]).unwrap(), 1);
    assert_eq!(db.disenchant_log(0).unwrap(), vec![one.clone()]);
    let now = 5_000 + MAX_HISTORY_SECS + DAY;
    db.enforce_retention(now, 30 * DAY).unwrap();
    assert!(db.disenchant_log(0).unwrap().is_empty());
    assert_eq!(db.disenchant_bands().unwrap()["2:armor:35"].n, 21);
}

#[test]
fn the_recipes_that_make_no_item_are_kept_by_character() {
    use capital_savedvars::export::KnownEffect;
    let mut db = Store::open_in_memory().unwrap();
    let effect = |id: u32, name: &str| KnownEffect { spell_id: id, name: name.into(), profession: Some("Incantamento".into()), reagents: vec![Reagent { item_id: 10940, quantity: 1 }] };
    db.put_known_effects("Player-1", &[effect(7418, "Enchant Bracer - Minor Health"), effect(7420, "Enchant Chest - Minor Health")], 1_000).unwrap();
    db.put_known_effects("Player-2", &[effect(7418, "Enchant Bracer - Minor Health")], 1_000).unwrap();
    assert_eq!(db.known_effects(None).unwrap().len(), 3);
    // A character's list is replaced whole.
    db.put_known_effects("Player-1", &[effect(7420, "Enchant Chest - Minor Health")], 2_000).unwrap();
    let mine = db.known_effects(Some("Player-1")).unwrap();
    assert_eq!(mine.iter().map(|(_, e)| e.spell_id).collect::<Vec<_>>(), vec![7420]);
    assert_eq!(mine[0].1, effect(7420, "Enchant Chest - Minor Health"));
}

#[test]
fn the_addons_own_price_history_fills_the_gaps_and_keeps_to_thirty_days() {
    let mut db = Store::open_in_memory().unwrap();
    let m = market();
    let now = 100 * DAY;
    db.insert_snapshot(&snapshot(now - 2 * DAY, 150), now).unwrap();
    let day = |d: i64, mv: i64| (2447, HistoryRow { at: d * DAY + DAY / 2, min_buyout: mv - 5, market_value: mv, quantity: 30 });
    // The app's own day stays; the days it lacks come from the addon.
    let added = db.fill_history(&m, ADDON_HISTORY_SOURCE, &[day(98, 999), day(97, 140), day(96, 145)], DAY).unwrap();
    assert_eq!(added, 2);
    let h = db.history(&m, 2447, 0).unwrap();
    assert_eq!(h.iter().filter(|r| r.market_value == 999).count(), 0);
    // Market prices: 30 days, whatever the history setting.
    db.fill_history(&m, ADDON_HISTORY_SOURCE, &[day(60, 130)], DAY).unwrap();
    db.enforce_retention(now, 400 * DAY).unwrap();
    assert!(db.history(&m, 2447, 0).unwrap().iter().all(|r| r.at >= now - BLIZZARD_TTL_SECS), "older than 30 days: gone");
}

#[test]
fn the_world_catalogue_is_kept_and_replaced_whole() {
    use capital_core::world::*;
    let mut db = Store::open_in_memory().unwrap();
    // A file kept per build, replaced by a newer copy of it.
    let f = WorldFile { build: "1.60.1.71346".into(), dataset: "loot".into(), records: 3, collected: Some("2026-12-12".into()), fetched_at: 10, bytes: 0 };
    db.put_world_file(&f, "{}").unwrap();
    db.put_world_file(&WorldFile { records: 4, ..f.clone() }, "{\"sources\":{}}").unwrap();
    let files = db.world_files().unwrap();
    assert_eq!((files.len(), files[0].records, files[0].bytes), (1, 4, 14));
    assert_eq!(db.world_file_bodies().unwrap()[0].2, "{\"sources\":{}}");
    let cat = WorldCatalogue {
        merchants: vec![CatalogueMerchant { npc_id: 5, name: "Merchant (demo)".into(), side: Some("horde".into()), map_id: Some(1411), x: Some(50.5), y: Some(40.25), repairs: true, build: "1.60.1.71346".into() }],
        offers: vec![CatalogueOffer { npc_id: 5, item_id: 2589, costs: vec![(4, 100), (5, 95)], stack: 5, stock: Some(2), build: "1.60.1.71346".into() }],
        sources: vec![CatalogueSource { key: "npc:30".into(), kind: "npc".into(), id: 30, windows: 12, looked: 10, empty: 1, coins: 4, copper: 80, copper_windows: 4, level_min: Some(5), level_max: Some(6), positions: vec![(1429, 41.23, 52.47)], build: "1.60.1.71346".into(), ..Default::default() }],
        drops: vec![CatalogueDrop { source: "npc:30".into(), item_id: 2589, drops: 5, quantity: 7, windows: 12, quest: false }],
        creatures: vec![CatalogueCreature { npc_id: 30, name: "Forest Spider".into(), level_min: Some(5), level_max: Some(6), classification: Some(0) }],
        objects: vec![(1617, "Silverleaf".into())],
        trainers: vec![CatalogueTrainer { npc_id: 6, name: "Trainer (demo)".into(), kind: Some(2), build: "1.60.1.71346".into(), ..Default::default() }],
        trainings: vec![CatalogueTraining { npc_id: 6, spell_id: 2259, level: Some(5), skill: None, cost: Some(100) }],
    };
    db.replace_world(&cat).unwrap();
    assert_eq!(db.world_merchants().unwrap()[&5], cat.merchants[0]);
    assert_eq!(db.world_offers(Some(2589)).unwrap(), cat.offers);
    assert!(db.world_offers(Some(1)).unwrap().is_empty());
    let (s, d) = db.world_sources(Some(2589)).unwrap().pop().unwrap();
    assert_eq!(s.positions, vec![(1429, 41.2, 52.5)], "positions kept to a tenth");
    assert_eq!((s.windows, s.looked, s.level_max), (12, 10, Some(6)));
    assert_eq!(d.unwrap(), cat.drops[0]);
    assert_eq!(db.world_sources(None).unwrap().len(), 1);
    assert_eq!(db.world_drops().unwrap()["npc:30"], cat.drops);
    assert_eq!(db.world_creatures().unwrap()[&30], cat.creatures[0]);
    assert_eq!(db.world_objects().unwrap()[&1617], "Silverleaf");
    assert_eq!(db.world_trainers_teaching(&[2259]).unwrap(), vec![(cat.trainers[0].clone(), cat.trainings[0].clone())]);
    // What trainers teach of a profession, by spell: the skill, and the
    // price of who stands worst with them (a class's spells ask none).
    assert!(db.world_lessons().unwrap().is_empty());
    let lesson = |npc_id: u32, cost: Option<i64>| CatalogueTraining { npc_id, spell_id: 3170, level: Some(5), skill: Some(15), cost };
    let taught = WorldCatalogue { trainings: vec![cat.trainings[0].clone(), lesson(6, Some(45)), lesson(7, Some(50)), lesson(8, None)], ..Default::default() };
    db.replace_world(&taught).unwrap();
    assert_eq!(db.world_lessons().unwrap(), [(3170, capital_core::leveling::TrainerFact { skill: 15, cost: Some(50) })].into_iter().collect());
    assert_eq!(db.world_lessons().unwrap(), capital_core::world::lessons(&taught.trainings));
    // Replaced whole: what the next merge lacks is gone.
    db.replace_world(&WorldCatalogue::default()).unwrap();
    let counts = db.world_counts().unwrap();
    assert_eq!((counts["world_merchant"], counts["world_source"], counts["world_file"]), (0, 0, 1));
}

#[test]
fn farming_sessions_are_kept_as_long_as_the_record_and_their_totals_for_good() {
    use capital_core::session::{FarmSession, FarmTotal, SessionSource};
    let mut s = Store::open_in_memory().unwrap();
    let now = 1_800_000_000;
    let session = |at: i64, repairs: Option<i64>| FarmSession {
        character_id: "Player-1-0000000A".into(),
        started_at: at,
        ended_at: at + 900,
        map_id: 1429,
        active_secs: 840,
        kills: 12,
        coins: 300,
        xp: 0,
        repairs,
        sources: vec![SessionSource { key: "c990701".into(), count: 12, coins: 300, items: vec![(990_502, 9)] }],
        level: Some(38),
        group: Some(true),
    };
    assert_eq!(s.upsert_farm_sessions(&[session(now - 500 * DAY, None), session(now - DAY, None)], "addon").unwrap(), 2);
    assert_eq!(s.upsert_farm_sessions(&[session(now - DAY, None)], "addon").unwrap(), 0, "the same session again: nothing");
    assert_eq!(s.upsert_farm_sessions(&[session(now - DAY, Some(150))], "addon").unwrap(), 1, "a repair noted after it");
    assert_eq!(s.upsert_farm_sessions(&[session(now - DAY, None)], "yield").unwrap(), 0, "another origin never replaces it");
    let kept = s.farm_sessions(None, 0).unwrap();
    assert_eq!(kept.len(), 2);
    assert_eq!((kept[1].0.repairs, kept[1].0.sources[0].items.clone(), kept[1].1.as_str()), (Some(150), vec![(990_502, 9)], "addon"));
    assert_eq!((kept[1].0.level, kept[1].0.group), (Some(38), Some(true)));
    let total = |count| FarmTotal { character_id: "Player-1-0000000A".into(), key: "c990701".into(), count, active_secs: 1_680, sessions: 2, coins: 600, seen_at: now, items: vec![(990_502, 18)] };
    s.upsert_farm_totals(&[total(24)]).unwrap();
    s.upsert_farm_totals(&[total(10)]).unwrap();
    assert_eq!(s.farm_totals("Player-1-0000000A").unwrap()[0].count, 24, "an older save never lowers a count");
    s.enforce_retention(now, 30 * DAY).unwrap();
    assert_eq!(s.farm_sessions(Some("Player-1-0000000A"), 0).unwrap().len(), 1, "past the player's record: gone");
    assert_eq!(s.farm_totals("Player-1-0000000A").unwrap().len(), 1, "the totals stay");
}

#[test]
fn enchanting_services_are_kept_by_id_updated_in_place_and_as_long_as_the_record() {
    use capital_core::services::{derived_id, ServiceRecord, ServiceRemoval};
    let mut s = Store::open_in_memory().unwrap();
    let now = 1_800_000_000;
    let service = |at: i64, spell: Option<u32>, money: i64, tip: Option<i64>| ServiceRecord {
        character_id: "Player-1-0000000A".into(),
        id: derived_id(at, spell),
        at,
        spell_id: spell,
        enchant: Some("Agility +7".into()),
        money,
        received: vec![(11_176, 2)],
        mats: "client".into(),
        own_value: None,
        own_cost: None,
        tip,
        ..Default::default()
    };
    let name = |_: &ServiceRecord| "Agility +7".to_string();
    let old = service(now - 500 * DAY, Some(13_935), 50_000, Some(50_000));
    let recent = service(now - DAY, Some(13_935), 50_000, Some(50_000));
    let unread = ServiceRecord { mats: "own".into(), own_value: Some(4_000), own_cost: Some(2_500), ..service(now - DAY, None, 3_000, None) };
    let w = s.upsert_services(&[old.clone(), recent.clone(), unread.clone()], name).unwrap();
    assert_eq!((w.new, w.updated, w.ledger_new), (3, 0, 3));
    // Read again: kept once, nothing written.
    assert_eq!(s.upsert_services(&[recent.clone(), unread.clone()], name).unwrap(), crate::ServicesWritten::default());
    // Paid after, with an item, at a later time: the same row and the same
    // ledger line, updated.
    let paid = ServiceRecord { money: 60_000, tip: Some(61_200), tip_items: vec![(12_811, 1)], items_value: Some(1_200), updated: Some(now - DAY + 300), fixed: true, ..recent.clone() };
    let w = s.upsert_services(std::slice::from_ref(&paid), name).unwrap();
    assert_eq!((w.new, w.updated, w.ledger_new), (0, 1, 0));
    let kept = s.services(Some("Player-1-0000000A"), 0).unwrap();
    assert_eq!(kept.len(), 3, "no duplicate");
    assert_eq!(kept[0], old);
    assert!(kept.contains(&paid), "every field as the later save says: {kept:?}");
    assert!(kept.contains(&unread), "an enchant not told comes back as none, the value and cost of the own materials as they were");
    let ledger = s.ledger(0, now).unwrap();
    assert_eq!(ledger.len(), 3);
    assert_eq!(ledger.iter().find(|l| l.id == paid.ledger_id()).unwrap().amount, 60_000, "the line's amount follows the money");
    // An older save never takes it back.
    assert_eq!(s.upsert_services(std::slice::from_ref(&recent), name).unwrap().updated, 0);
    assert!(s.services(None, 0).unwrap().contains(&paid));
    // A note written on the line stays when the amount changes.
    s.conn.execute("UPDATE ledger SET note = 'mine' WHERE id = ?1", [paid.ledger_id()]).unwrap();
    s.upsert_services(&[ServiceRecord { money: 61_000, updated: Some(now - DAY + 400), ..paid.clone() }], name).unwrap();
    let line = s.ledger(0, now).unwrap().into_iter().find(|l| l.id == paid.ledger_id()).unwrap();
    assert_eq!((line.amount, line.note.as_deref()), (61_000, Some("mine")));
    assert!(s.services(Some("Player-2"), 0).unwrap().is_empty());
    // Taken off the log in game: the row and its ledger line go.
    assert_eq!(s.remove_services(&[ServiceRemoval { character_id: "Player-1-0000000A".into(), id: unread.id.clone(), at: now }]).unwrap(), 1);
    assert_eq!(s.services(None, 0).unwrap().len(), 2);
    assert!(s.ledger(0, now).unwrap().iter().all(|l| l.id != unread.ledger_id()));
    // Past the player's record (400 days): gone; the rest stays.
    s.enforce_retention(now, 30 * DAY).unwrap();
    assert_eq!(s.services(None, 0).unwrap().len(), 1);
}

/// A database 0.12.0 made, with the service table before
/// ids: rebuilt when it opens, each service with the id the addon gives a
/// service saved before ids, its ledger line keyed by that id.
#[test]
fn a_test_build_service_table_is_rebuilt_with_ids() {
    use capital_core::services::{service_ledger_id, ServiceRecord};
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("v19-test-build.sqlite");
    {
        let mut conn = rusqlite::Connection::open(&path).unwrap();
        for (i, sql) in schema::MIGRATIONS.iter().enumerate() {
            let tx = conn.transaction().unwrap();
            if i + 1 == schema::NO_NAMES {
                rekey_named_invoices(&tx).unwrap();
            }
            let sql = if i + 1 == schema::SERVICES { sql.replace(schema::service_table_sql(), OLD_SERVICE_TABLE) } else { sql.to_string() };
            tx.execute_batch(&sql).unwrap();
            tx.pragma_update(None, "user_version", (i + 1) as i64).unwrap();
            tx.commit().unwrap();
        }
        for (at, spell, money) in [(1_000, 13_935, 0), (1_000, 13_935, 500), (2_000, 0, 100)] {
            conn.execute(
                "INSERT INTO service(character_id, at, spell_id, money, received, mats, own_value, tip) VALUES ('Player-1-0000000A', ?1, ?2, ?3, '[]', 'own', 900, ?4)",
                rusqlite::params![at, spell, money, money - 900],
            )
            .unwrap();
            let old = format!("svc-{:016x}", capital_core::ledger::fnv1a(format!("Player-1-0000000A|{at}|{spell}|{money}").as_bytes()));
            conn.execute(
                "INSERT INTO ledger(id, at, character_id, kind, item_name, quantity, amount) VALUES (?1, ?2, 'Player-1-0000000A', 'service', 'Agility +7', 1, ?3)",
                rusqlite::params![old, at, money],
            )
            .unwrap();
        }
    }
    let mut s = Store::open(&path).unwrap();
    assert_eq!(s.schema_version().unwrap(), schema::MIGRATIONS.len() as i64);
    let kept = s.services(None, 0).unwrap();
    let ids: Vec<&str> = kept.iter().map(|x| x.id.as_str()).collect();
    assert_eq!(ids, vec!["1000-13935", "1000-13935-2", "2000-0"], "the ids the addon gives them");
    assert_eq!((kept[1].money, kept[1].mats.as_str(), kept[1].own_value, kept[1].tip), (500, "own", Some(900), Some(-400)), "each kept as it was");
    let mut ledger: Vec<String> = s.ledger(0, 3_000).unwrap().into_iter().map(|l| l.id).collect();
    ledger.sort();
    let mut want: Vec<String> = ids.iter().map(|id| service_ledger_id("Player-1-0000000A", id)).collect();
    want.sort();
    assert_eq!(ledger, want, "the ledger lines keyed by the ids, none twice");
    // The addon's save then updates them in place.
    let w = s.upsert_services(&[ServiceRecord { money: 5_000, mats: "client".into(), tip: Some(5_000), updated: Some(1_300), ..kept[0].clone() }], |_| "Agility +7".into()).unwrap();
    assert_eq!((w.new, w.updated, w.ledger_new), (0, 1, 0));
    drop(s);
    // Opened again: nothing to rebuild.
    let s = Store::open(&path).unwrap();
    assert_eq!(s.services(None, 0).unwrap()[0].money, 5_000);
}

/// The service table as 0.12.0 made it.
const OLD_SERVICE_TABLE: &str = "CREATE TABLE service (
    character_id TEXT    NOT NULL,
    at           INTEGER NOT NULL,
    spell_id     INTEGER NOT NULL,
    money        INTEGER NOT NULL,
    enchant      TEXT,
    received     TEXT    NOT NULL,
    mats         TEXT    NOT NULL,
    own_value    INTEGER,
    own_cost     INTEGER,
    tip          INTEGER,
    PRIMARY KEY (character_id, at, spell_id, money)
) WITHOUT ROWID;";

#[test]
fn listening_for_requests_is_replaced_by_start_and_kept_like_market_data() {
    use capital_core::services::{DemandBucket, HOUR, WEEK};
    let mut s = Store::open_in_memory().unwrap();
    let now = 1_800_000_000 - 1_800_000_000 % WEEK;
    let hour = |start: i64, listen: i64, asks: u64| DemandBucket {
        character_id: "Player-1-0000000A".into(),
        weekly: false,
        start,
        listen_secs: listen,
        generic: 1,
        unread: 2,
        known: vec![(13_935, asks)],
        unknown: vec![("boots:agi:7".into(), 1)],
        prepared: asks,
        sent: asks / 2,
        opened: 1,
        completed: 1,
    };
    let week = |start: i64| DemandBucket { weekly: true, start, listen_secs: 9_000, ..hour(start, 0, 5) };
    let recent = now - 2 * HOUR;
    assert_eq!(s.put_demand(&[hour(recent, 1_200, 2), hour(now - 40 * DAY, 600, 1), week(now - 10 * WEEK), week(now - 60 * WEEK)]).unwrap(), 4);
    assert_eq!(s.put_demand(&[hour(recent, 1_200, 2)]).unwrap(), 0, "the same hour again: nothing");
    assert_eq!(s.put_demand(&[hour(recent, 1_800, 3)]).unwrap(), 1, "the hour grew: replaced");
    assert_eq!(s.put_demand(&[hour(recent, 900, 1)]).unwrap(), 0, "an older save never lowers it");
    let h = s.demand(None, false, recent).unwrap();
    assert_eq!((h.len(), h[0].listen_secs, h[0].known.clone(), h[0].unknown.clone()), (1, 1_800, vec![(13_935, 3)], vec![("boots:agi:7".to_string(), 1)]));
    assert_eq!((h[0].prepared, h[0].sent, h[0].opened, h[0].completed), (3, 1, 1, 1));
    assert_eq!(s.demand(Some("Player-1-0000000A"), true, 0).unwrap().len(), 2);
    // Hours: 30 days, or the history setting when shorter; weeks: the
    // player's record.
    s.enforce_retention(now, 400 * DAY).unwrap();
    assert_eq!(s.demand(None, false, 0).unwrap().len(), 1, "an hour older than 30 days: gone");
    assert_eq!(s.demand(None, true, 0).unwrap().iter().map(|b| b.start).collect::<Vec<_>>(), vec![now - 10 * WEEK]);
    s.put_demand(&[hour(now - 10 * DAY, 600, 1)]).unwrap();
    s.enforce_retention(now, 7 * DAY).unwrap();
    assert_eq!(s.demand(None, false, 0).unwrap().iter().map(|b| b.start).collect::<Vec<_>>(), vec![recent], "a shorter history: shorter hours");
}

#[test]
fn a_database_with_farming_sessions_upgrades_to_the_services() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("v18.sqlite");
    {
        let mut conn = rusqlite::Connection::open(&path).unwrap();
        for (i, sql) in schema::MIGRATIONS.iter().enumerate().take(18) {
            let tx = conn.transaction().unwrap();
            if i + 1 == schema::NO_NAMES {
                rekey_named_invoices(&tx).unwrap();
            }
            tx.execute_batch(sql).unwrap();
            tx.pragma_update(None, "user_version", (i + 1) as i64).unwrap();
            tx.commit().unwrap();
        }
        conn.execute(
            "INSERT INTO farm_session(character_id, started_at, ended_at, map_id, active, kills, coins, sources) VALUES ('Player-1-0000000A', 1000, 1900, 1429, 840, 12, 300, '[]')",
            [],
        )
        .unwrap();
    }
    let mut s = Store::open(&path).unwrap();
    assert_eq!(s.schema_version().unwrap(), schema::MIGRATIONS.len() as i64);
    let kept = s.farm_sessions(None, 0).unwrap();
    assert_eq!((kept.len(), kept[0].0.level, kept[0].0.group), (1, None, None), "the sessions stay, their level not known");
    let service = capital_core::services::ServiceRecord { character_id: "Player-1-0000000A".into(), id: "2000-0".into(), at: 2_000, money: 100, ..Default::default() };
    assert_eq!(s.upsert_services(&[service], |_| "Service".into()).unwrap().new, 1);
    assert!(s.demand(None, false, 0).unwrap().is_empty());
}

// ------------------------------------------------------------- backups

#[test]
fn a_failed_migration_puts_the_data_back() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("capital.sqlite");
    let n = schema::MIGRATIONS.len() as i64;
    {
        let s = Store::open(&path).unwrap();
        s.set_setting("market", "eu/normal/horde").unwrap();
    }
    // Two more migrations: the first works and commits, the second fails.
    let mut more: Vec<&str> = schema::MIGRATIONS.to_vec();
    more.push("CREATE TABLE added_fine (x INTEGER);");
    more.push("CREATE TABLE half (x INTEGER); INSERT INTO no_such_table VALUES (1);");
    let err = Store::open_with(&path, &more).err().expect("the migration fails");
    match &err {
        StoreError::MigrationFailed { from, to, restored, reason } => {
            assert_eq!((*from, *to), (n, n + 2));
            assert!(restored.as_deref().is_some_and(|c| c.contains("-migration-v")), "{restored:?}");
            assert!(reason.contains("no_such_table"), "{reason}");
        }
        e => panic!("{e}"),
    }
    assert!(err.to_string().contains("restored from the copy taken just before"), "{err}");
    // The data is as it was: its version, its settings, none of the
    // tables the migrations of that run made.
    let s = Store::open(&path).unwrap();
    assert_eq!(s.schema_version().unwrap(), n);
    assert_eq!(s.setting("market").unwrap().as_deref(), Some("eu/normal/horde"));
    let made: i64 = s.conn.query_row("SELECT COUNT(*) FROM sqlite_master WHERE name IN ('added_fine', 'half')", [], |r| r.get(0)).unwrap();
    assert_eq!(made, 0);
    let copies = s.backups();
    assert_eq!(copies.len(), 1, "one copy, before the migrations; none when nothing is to migrate");
    assert_eq!((copies[0].kind, copies[0].schema), (BackupKind::Migration, n));
}

#[test]
fn an_older_database_is_copied_before_it_is_migrated() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("capital.sqlite");
    {
        let old = Store::open_with(&path, &schema::MIGRATIONS[..5]).unwrap();
        old.set_setting("market", "us/pvp/neutral").unwrap();
        assert!(old.backups().is_empty(), "a new database has nothing to copy");
    }
    let s = Store::open(&path).unwrap();
    assert_eq!(s.schema_version().unwrap(), schema::MIGRATIONS.len() as i64);
    let copies = s.backups();
    assert_eq!(copies.len(), 1);
    assert_eq!((copies[0].kind, copies[0].schema), (BackupKind::Migration, 5));
    assert!(copies[0].bytes > 0 && copies[0].path.starts_with(dir.path().join(BACKUP_DIR)));
    // The copy is the data before the migration: a database of its own.
    let copy = Connection::open(&copies[0].path).unwrap();
    let v: i64 = copy.pragma_query_value(None, "user_version", |r| r.get(0)).unwrap();
    let market: String = copy.query_row("SELECT value FROM settings WHERE key = 'market'", [], |r| r.get(0)).unwrap();
    assert_eq!((v, market.as_str()), (5, "us/pvp/neutral"));
}

#[test]
fn backups_keep_the_newest_seven_and_one_a_day() {
    let dir = tempfile::tempdir().unwrap();
    let s = Store::open(&dir.path().join("capital.sqlite")).unwrap();
    assert!(Store::open_in_memory().unwrap().backup(BackupKind::Manual, 0).unwrap().is_none(), "nothing to copy in memory");
    let t0 = 1_800_000_000;
    let first = s.daily_backup(t0).unwrap().expect("the first copy of the day");
    assert_eq!(first.kind, BackupKind::Daily);
    assert!(s.daily_backup(t0 + 3_600).unwrap().is_none(), "one a day");
    assert!(s.daily_backup(t0 + capital_core::DAY).unwrap().is_some(), "the next day, another");
    for k in 0..10 {
        s.backup(BackupKind::Manual, t0 + 2 * capital_core::DAY + k).unwrap();
    }
    let copies = s.backups();
    assert_eq!(copies.len(), BACKUPS_KEPT);
    assert_eq!(copies[0].at, t0 + 2 * capital_core::DAY + 9, "newest first");
    assert!(copies.iter().all(|c| c.kind == BackupKind::Manual), "the oldest went");
    // Two in the same second get distinct names.
    let a = s.backup(BackupKind::Manual, t0 + 5 * capital_core::DAY).unwrap().unwrap();
    let b = s.backup(BackupKind::Manual, t0 + 5 * capital_core::DAY).unwrap().unwrap();
    assert_ne!(a.name, b.name);
    assert!(s.backups().iter().any(|c| c.name == a.name) && s.backups().iter().any(|c| c.name == b.name));
    // The demo's copies are its own: they never push out the real ones.
    let demo = Store::open(&dir.path().join("demo.sqlite")).unwrap();
    for k in 0..3 {
        demo.backup(BackupKind::Daily, t0 + 30 * capital_core::DAY + k).unwrap();
    }
    assert_eq!(demo.backups().len(), 3);
    assert_eq!(s.backups().len(), BACKUPS_KEPT);
    assert!(s.backups().iter().all(|c| c.name.starts_with("capital-")));
    // Files of another kind in the folder are left alone; a copy of these
    // data cut halfway (the computer shut down meanwhile) is not.
    let other = dir.path().join(BACKUP_DIR).join("notes.txt");
    std::fs::write(&other, "mine").unwrap();
    let cut = |name: &str| dir.path().join(BACKUP_DIR).join(name);
    for name in ["capital-1800000000-daily-v2.sqlite.part", "demo-1800000000-daily-v2.sqlite.part", "notes.part"] {
        std::fs::write(cut(name), "half").unwrap();
    }
    s.backup(BackupKind::Manual, t0 + 6 * capital_core::DAY).unwrap();
    assert!(!cut("capital-1800000000-daily-v2.sqlite.part").exists());
    assert!(cut("demo-1800000000-daily-v2.sqlite.part").exists() && cut("notes.part").exists());
    s.backup(BackupKind::Manual, t0 + 9 * capital_core::DAY).unwrap();
    assert!(other.exists() && s.backups().len() == BACKUPS_KEPT);
}

#[test]
fn a_copy_restored_replaces_the_data_and_can_be_undone() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("capital.sqlite");
    let mut s = Store::open(&path).unwrap();
    s.set_setting("market", "eu/normal/alliance").unwrap();
    let copy = s.backup(BackupKind::Manual, 1_800_000_000).unwrap().unwrap();
    s.set_setting("market", "eu/normal/horde").unwrap();
    s.set_setting("later", "yes").unwrap();
    let before = s.restore_backup(&copy.name, 1_800_000_100).unwrap().expect("the data as it was is copied first");
    assert_eq!(before.kind, BackupKind::Restore);
    assert_eq!(s.setting("market").unwrap().as_deref(), Some("eu/normal/alliance"));
    assert_eq!(s.setting("later").unwrap(), None);
    // Writing goes on, on the restored data.
    s.set_setting("after", "1").unwrap();
    // Undone: the copy made before the restore.
    s.restore_backup(&before.name, 1_800_000_200).unwrap();
    assert_eq!(s.setting("market").unwrap().as_deref(), Some("eu/normal/horde"));
    assert_eq!(s.setting("later").unwrap().as_deref(), Some("yes"));
    // Only a copy of the folder, by its name.
    for bad in ["../capital.sqlite", "capital-1-manual-v1.sqlite", ""] {
        assert!(s.restore_backup(bad, 1_800_000_300).is_err(), "{bad}");
    }
    // Reopened later, the data is the restored one.
    drop(s);
    let s = Store::open(&path).unwrap();
    assert_eq!(s.setting("market").unwrap().as_deref(), Some("eu/normal/horde"));
}

#[test]
fn a_copy_restored_never_loses_the_one_restored_to_rotation() {
    let dir = tempfile::tempdir().unwrap();
    let mut s = Store::open(&dir.path().join("capital.sqlite")).unwrap();
    s.set_setting("v", "oldest").unwrap();
    let oldest = s.backup(BackupKind::Manual, 1_800_000_000).unwrap().unwrap();
    s.set_setting("v", "newer").unwrap();
    for k in 1..BACKUPS_KEPT as i64 {
        s.backup(BackupKind::Manual, 1_800_000_000 + k).unwrap();
    }
    assert_eq!(s.backups().len(), BACKUPS_KEPT);
    // The copy made before the restore would push the oldest out: it is
    // spared until it is restored.
    s.restore_backup(&oldest.name, 1_800_100_000).unwrap();
    assert_eq!(s.setting("v").unwrap().as_deref(), Some("oldest"));
}

#[test]
fn the_copy_before_the_last_migration_outlives_the_rotation() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("capital.sqlite");
    {
        let old = Store::open_with(&path, &schema::MIGRATIONS[..5]).unwrap();
        old.set_setting("market", "us/pvp/neutral").unwrap();
    }
    let s = Store::open(&path).unwrap();
    let migration = s.backups()[0].clone();
    assert_eq!(migration.kind, BackupKind::Migration);
    // A fortnight of daily copies and a few by hand: the newest seven are
    // kept, and the copy taken before the migration besides.
    let t0 = migration.at + capital_core::DAY;
    for k in 0..14 {
        s.backup(BackupKind::Daily, t0 + k * capital_core::DAY).unwrap();
    }
    let copies = s.backups();
    assert_eq!(copies.len(), BACKUPS_KEPT + 1);
    assert!(copies.iter().any(|c| c.name == migration.name), "the way back to the previous version's data stays");
    assert_eq!(copies.iter().filter(|c| c.kind == BackupKind::Daily).count(), BACKUPS_KEPT);
}

#[test]
fn a_copy_of_an_older_schema_is_put_in_place_without_migrating_it() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("capital.sqlite");
    assert_eq!(peek_schema(&path).unwrap(), None, "no database yet");
    {
        let old = Store::open_with(&path, &schema::MIGRATIONS[..5]).unwrap();
        old.set_setting("market", "us/pvp/neutral").unwrap();
    }
    let newest = schema::MIGRATIONS.len() as i64;
    let migration = {
        let s = Store::open(&path).unwrap();
        s.set_setting("market", "eu/normal/horde").unwrap();
        s.backups()[0].clone()
    };
    assert_eq!(peek_schema(&path).unwrap(), Some(newest));
    // Going back to the version that read schema 5: its copy, as it is.
    let before = restore_file(&path, &migration.name, 1_900_000_000).unwrap();
    assert_eq!((before.kind, before.schema), (BackupKind::Restore, newest), "the data as the newer version left it");
    assert_eq!(peek_schema(&path).unwrap(), Some(5), "not migrated");
    {
        let old = Store::open_with(&path, &schema::MIGRATIONS[..5]).unwrap();
        assert_eq!(old.setting("market").unwrap().as_deref(), Some("us/pvp/neutral"));
    }
    // And forward again: the newer data back in place.
    restore_file(&path, &before.name, 1_900_000_100).unwrap();
    assert_eq!(peek_schema(&path).unwrap(), Some(newest));
    let s = Store::open(&path).unwrap();
    assert_eq!(s.setting("market").unwrap().as_deref(), Some("eu/normal/horde"));
    // Only a copy of the folder, by its name.
    drop(s);
    for bad in ["../capital.sqlite", "capital-1-manual-v1.sqlite", ""] {
        assert!(restore_file(&path, bad, 1_900_000_200).is_err(), "{bad}");
    }
}
