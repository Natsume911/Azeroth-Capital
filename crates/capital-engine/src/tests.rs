use std::sync::Arc;

use capital_core::auctions::SourceKind;
use capital_core::item::ItemInfo;
use capital_core::ledger::EntryKind;
use capital_core::market::{House, MarketKey, Region};
use capital_sources::blizzard::Credentials;
use capital_sources::http::MockClient;

use super::*;

const NOW: i64 = 1_796_400_000;

fn engine_with(mock: Arc<MockClient>) -> Engine {
    Engine::in_memory(mock).unwrap()
}

fn demo() -> (Engine, MarketKey) {
    demo_with(Arc::new(MockClient::new()))
}

fn demo_with(mock: Arc<MockClient>) -> (Engine, MarketKey) {
    let e = engine_with(mock);
    e.seed_demo(NOW).unwrap();
    let m = e.active_market().unwrap();
    (e, m)
}

#[test]
fn settings_round_trip_and_validation() {
    let e = engine_with(Arc::new(MockClient::new()));
    let mut s = e.settings().unwrap();
    assert_eq!(s.market().id(), "eu/normal/alliance");
    s.ruleset = "RPPVP".into();
    s.house = House::Horde;
    e.save_settings(&s).unwrap();
    assert_eq!(e.active_market().unwrap().id(), "eu/rp-pvp/horde");
    s.planner_reserve = 2.0;
    assert!(e.save_settings(&s).is_err());
    s.planner_reserve = 0.2;
    s.fees_faction.cut_bps = 9_000;
    assert!(e.save_settings(&s).is_err());
}

/// A newer release the app's check finds is kept in the settings and goes
/// into the addon's data (the game says it at login), until a check finds
/// the running version is the latest.
#[test]
fn a_newer_app_goes_into_the_addons_data_until_it_is_the_latest() {
    let mock = Arc::new(MockClient::new());
    let latest = "https://api.github.com/repos/Natsume911/Azeroth-Capital/releases/latest";
    let release = |tag: &str| format!(r#"{{"tag_name":"v{tag}","html_url":"https://github.com/Natsume911/Azeroth-Capital/releases/tag/v{tag}","draft":false,"prerelease":false,"assets":[]}}"#);
    mock.route(latest, 200, release("99.0.0"));
    let (e, m) = demo_with(mock.clone());
    assert!(e.addon_payload(&m, None, &[], NOW).unwrap().update.is_none(), "no check yet: nothing");
    let check = e.check_update("0.9.1").unwrap();
    assert!(check.newer);
    let known = e.known_update().unwrap().expect("kept");
    assert_eq!((known.latest.as_str(), known.current.as_str()), ("99.0.0", "0.9.1"));
    assert!(known.page.ends_with("/v99.0.0") && known.checked_at > 0);
    let payload = e.addon_payload(&m, None, &[], NOW).unwrap();
    assert_eq!(payload.update, Some(("99.0.0".to_string(), "0.9.1".to_string())));
    assert!(crate::addon_data::render(&payload).contains("update = { v = \"99.0.0\", cur = \"0.9.1\" },"));
    // The app updated: its check finds itself the latest, and forgets it.
    let mock2 = Arc::new(MockClient::new());
    mock2.route(latest, 200, release("99.0.0"));
    let e2 = engine_with(mock2);
    e2.keep_update(&crate::updates::UpdateCheck { current: "0.9.1".into(), latest: "99.0.0".into(), newer: true, page: String::new(), published_at: None, files: vec![] }, NOW).unwrap();
    assert!(e2.known_update().unwrap().is_some());
    assert!(!e2.check_update("99.0.0").unwrap().newer);
    assert!(e2.known_update().unwrap().is_none(), "cleared once the running version is the latest");
    // A version this build already is (or passed) is not announced.
    e2.keep_update(&crate::updates::UpdateCheck { current: "0.0.1".into(), latest: "0.0.2".into(), newer: true, page: String::new(), published_at: None, files: vec![] }, NOW).unwrap();
    assert!(e2.known_update().unwrap().is_none(), "this build is past it");
}

/// The release may change between the offer and the click (one withdrawn
/// leaves the one before it as the latest): an older version, which may
/// not read the data, is not installed as an update.
#[test]
fn an_update_never_installs_an_older_version() {
    let answer = |v: &str| {
        let base = format!("https://github.com/Natsume911/Azeroth-Capital/releases/download/v{v}/");
        let mock = MockClient::new();
        mock.route(
            "https://api.github.com/repos/Natsume911/Azeroth-Capital/releases/latest",
            200,
            format!(r#"{{"tag_name":"v{v}","html_url":"https://evil.test/","assets":[{{"name":"Setup.exe","browser_download_url":"{base}Setup.exe"}},{{"name":"SHA256SUMS.txt","browser_download_url":"{base}SHA256SUMS.txt"}}]}}"#),
        );
        mock.route(&format!("{base}Setup.exe"), 200, "hello");
        mock.route(&format!("{base}SHA256SUMS.txt"), 200, "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824  Setup.exe\n");
        engine_with(Arc::new(mock))
    };
    let dir = tempfile::tempdir().unwrap();
    for old in ["0.6.0", env!("CARGO_PKG_VERSION")] {
        assert!(answer(old).download_update("Setup.exe", dir.path()).is_err(), "{old}");
    }
    assert!(!dir.path().join("Setup.exe").exists());
    assert!(answer("99.0.0").download_update("Setup.exe", dir.path()).unwrap().is_file());
    // The page opened for it is this repository's, whatever the answer says.
    assert_eq!(answer("99.0.0").check_update("0.9.1").unwrap().page, "https://github.com/Natsume911/Azeroth-Capital/releases/tag/v99.0.0");
}

/// The net worth counts goods at market value; the apps show beside it the
/// gold the characters actually have («Patrimonio 214g · oro disponibile
/// 3g 5s»): the dashboard's gold is exactly that.
#[test]
fn the_net_worth_comes_with_the_gold_the_characters_have() {
    let (e, m) = demo();
    let d = e.dashboard(&m, NOW).unwrap();
    let held: i64 = d.characters.iter().map(|c| c.money.max(0)).sum();
    assert_eq!(d.gold, held, "the gold available is the characters' own");
    let worth = d.gold + d.goods_market_value;
    assert!(worth > d.gold && d.goods_market_value > 0, "goods make the net worth more than the gold that can be spent");
    let p = e.portfolio(NOW).unwrap();
    assert_eq!((p.gold, p.net_worth_market()), (d.gold, worth), "the Portfolio page says the same");
}

#[test]
fn demo_drives_every_view() {
    let (e, m) = demo();
    let d = e.dashboard(&m, NOW).unwrap();
    assert_eq!(d.source, Some(SourceKind::Demo));
    assert!(d.quote_count >= 10);
    assert!(d.gold > 0 && d.goods_market_value > 0);
    assert!(d.history_days > 20.0);
    assert!(d.net_flow_7d > 0, "demo ledger has profitable sales");
    assert!(e.market_table(&m, "", MarketSort::Name, 3, NOW).unwrap().rows.iter().all(|r| r.change_24h.is_some()));
    assert!(!d.characters.is_empty());

    let table = e.market_table(&m, "", MarketSort::Turnover, 50, NOW).unwrap();
    assert_eq!(table.rows.len(), 14, "eleven goods and three pieces of gear");
    assert!(table.rows[0].watched, "watched items first");
    assert!(table.rows.iter().all(|r| r.sparkline.len() >= 20));
    assert_eq!(e.market_table(&m, "starsilk", MarketSort::Name, 50, NOW).unwrap().rows.len(), 2);
    assert_eq!(e.market_table(&m, "900003", MarketSort::Name, 50, NOW).unwrap().rows.len(), 1);
    // Filters: liquid items only, one item class.
    let liquid = e.market_table_filtered(&m, "", &MarketFilter { liquid_only: true, ..Default::default() }, MarketSort::Name, 50, NOW).unwrap();
    assert!(liquid.rows.iter().all(|r| r.sold_per_day.is_some_and(|s| s >= 1.0)));
    if let Some(cat) = table.categories.first() {
        let only = e.market_table_filtered(&m, "", &MarketFilter { category: cat.to_lowercase(), ..Default::default() }, MarketSort::Name, 50, NOW).unwrap();
        assert!(!only.rows.is_empty() && only.rows.iter().all(|r| r.category.as_deref() == Some(cat.as_str())));
        assert_eq!(only.categories, table.categories, "every class stays offered");
    }

    let detail = e.item_detail(&m, 900_004, NOW).unwrap();
    assert!(detail.quote.is_some());
    assert!(detail.history.len() > 400);
    let f = detail.forecast_24h.expect("hourly forecast");
    assert_eq!(f.points.len(), 24);
    assert!(f.mase.is_some());
    assert!(detail.forecast_7d.is_some());
    assert!(detail.stats_14d.is_some());
    assert_eq!(detail.crafted_by.len(), 1);
    assert!(detail.holdings.iter().any(|h| h.quantity == 15));

    let crafting = e.crafting(&m, None).unwrap();
    assert!(crafting.evaluations.iter().any(|x| x.known && x.complete));
    assert!(crafting.professions.contains(&"alchemy".to_string()));

    let plan = e.production_plan(&m, None, None, true).unwrap();
    assert!(plan.cash_needed <= plan.cash_available);

    let trading = e.trading(&m, Some(5_000_000), NOW).unwrap();
    assert!(trading.history_backed);

    let p = e.portfolio(NOW).unwrap();
    assert!(p.goods_liquidation_value <= p.goods_market_value);

    let alerts = e.alerts(&m, NOW).unwrap();
    assert!(alerts.iter().all(|a| !a.title.is_empty()));

    let route = e.route("Whisperwind Vale (demo)", None).unwrap();
    assert_eq!(route.points.len(), 7);
    assert!(route.way_commands[0].starts_with("/way "));
    assert!(e.maintenance(NOW).is_ok());
}

#[test]
fn imports_saved_variables() {
    let e = engine_with(Arc::new(MockClient::new()));
    let r = e.import_saved_variables(include_str!("../../../fixtures/AzerothCapital.sample.lua"), NOW).unwrap();
    assert_eq!(r.characters_updated, 2);
    assert_eq!(r.ledger_new, 2);
    assert_eq!(r.points, 1);
    assert_eq!(r.recipes, 2);
    let again = e.import_saved_variables(include_str!("../../../fixtures/AzerothCapital.sample.lua"), NOW).unwrap();
    assert_eq!(again.ledger_new, 0, "idempotent");
    assert_eq!(e.characters().unwrap().len(), 2);
    // The newest save becomes the basis of the next exports, and purchases
    // not yet seen in the mailbox count as owned.
    assert_eq!(e.db().setting(crate::addon_data::BASIS_KEY).unwrap().as_deref(), Some("1765003600"));
    let v = e.characters().unwrap().into_iter().find(|c| c.name == "Liraen").unwrap();
    let bags = v.stock(&[capital_core::character::Location::Bags]).get(&2447).copied().unwrap_or(0);
    assert_eq!(v.stock_with_deliveries().get(&2447).copied().unwrap_or(0), bags + 10);
    let market = capital_core::market::MarketKey::new(capital_core::market::Region::Eu, "normal", capital_core::market::House::Alliance);
    let payload = e.addon_payload(&market, None, &[], NOW).unwrap();
    assert_eq!(payload.basis, Some(1_765_003_600));
    assert!(crate::addon_data::render(&payload).contains("\tbasis = 1765003600,\n"));
    assert!(e.import_saved_variables("Foo = 1", NOW).is_err());
}

#[test]
fn refreshes_from_umbral_with_throttling() {
    let mock = Arc::new(MockClient::new());
    mock.route("https://umbralmarket.com/api/forever/v1/items", 200, include_str!("../../../fixtures/umbral/items.json"));
    let e = engine_with(mock.clone());
    let m = MarketKey::new(Region::Us, "pvp", House::Horde);
    let r = e.refresh_market(&m, None, NOW, false).unwrap();
    assert_eq!(r.outcome, RefreshOutcome::Updated);
    assert_eq!(r.source, SourceKind::Umbral);
    assert_eq!(r.quotes, 4);
    assert!(r.items_learned >= 3);
    let again = e.refresh_market(&m, None, NOW + 60, true).unwrap();
    assert!(matches!(again.outcome, RefreshOutcome::Throttled { next_allowed_at } if next_allowed_at == NOW + 3_600), "Umbral: once per hour even when forced");
    assert_eq!(mock.requests.lock().unwrap().iter().filter(|r| r.url.starts_with("https://umbralmarket.com/")).count(), 1);
    // The sales measured per house were asked for beside it (no answer
    // here), once: an error waits a quarter of an hour.
    assert_eq!(mock.requests.lock().unwrap().iter().filter(|r| r.url.starts_with("https://auctionhouse.tk.gg/")).count(), 1);
    let table = e.market_table(&m, "thorium", MarketSort::Name, 10, NOW).unwrap();
    assert_eq!(table.rows[0].name, "Thorium Bar");
    assert_eq!(table.attribution, "Data by Umbral Market");
}

#[test]
fn failed_refresh_backs_off_briefly() {
    let mock = Arc::new(MockClient::new());
    mock.route("https://umbralmarket.com/", 503, "");
    let e = engine_with(mock);
    let m = MarketKey::new(Region::Us, "pvp", House::Horde);
    assert!(e.refresh_market(&m, None, NOW, false).is_err());
    let r = e.refresh_market(&m, None, NOW + 60, false).unwrap();
    assert!(matches!(r.outcome, RefreshOutcome::Throttled { next_allowed_at } if next_allowed_at == NOW + 300));
    assert!(e.refresh_market(&m, None, NOW + 301, false).is_err(), "retried after the backoff");
}

/// The cheapest listing of the fixture's item 2854. While it stands, a
/// dearer one that goes was withdrawn, not bought.
const CHEAPER_SINGLE: &str = r#"{"buyout":500,"id":1441797,"item":{"id":2854},"quantity":1,"time_left":"MEDIUM"},"#;

#[test]
fn refreshes_from_blizzard_and_infers_sales() {
    let mock = Arc::new(MockClient::new());
    mock.route(capital_sources::blizzard::TOKEN_URL, 200, include_str!("../../../fixtures/blizzard/token.json"));
    let base = "https://us.api.blizzard.com/data/wow/ruleset/2/auctions/114";
    mock.route_with_headers(base, 200, include_str!("../../../fixtures/blizzard/auctions.json"), &[("Last-Modified", "Fri, 6 Nov 2026 14:17:20 GMT")]);
    mock.route_with_headers(&format!("{base}/commodities"), 200, include_str!("../../../fixtures/blizzard/commodities.json"), &[("Last-Modified", "Fri, 6 Nov 2026 14:17:15 GMT")]);
    let e = engine_with(mock.clone());
    let m = MarketKey::new(Region::Us, "normal", House::Horde);
    let creds = Credentials { client_id: "abc".into(), client_secret: "def".into() };
    let now = 1_793_978_000;
    assert_eq!(e.market_source(true).unwrap(), SourceKind::Umbral, "automatic: Umbral, even with credentials");
    let mut s = e.settings().unwrap();
    s.source = SourcePreference::Blizzard;
    e.save_settings(&s).unwrap();
    let r = e.refresh_market(&m, Some(&creds), now, false).unwrap();
    assert_eq!(r.outcome, RefreshOutcome::Updated);
    assert_eq!(r.source, SourceKind::Blizzard);
    assert_eq!(r.sales_items, 0, "first scan: nothing to compare");

    // One hour later: the cheapest single is gone (it was MEDIUM, so it
    // could have expired: not counted) and so is the VERY_LONG pair, with
    // nothing cheaper left standing: sold.
    let auctions2 = include_str!("../../../fixtures/blizzard/auctions.json").replace(CHEAPER_SINGLE, "").replace(
        r#"{"buyout":1200,"id":1419762,"item":{"id":2854},"quantity":2,"time_left":"VERY_LONG"},"#,
        "",
    ).replace(r#",{"buyout":1200,"id":1419762,"item":{"id":2854},"quantity":2,"time_left":"VERY_LONG"}"#, "");
    let mock2 = Arc::new(MockClient::new());
    mock2.route(capital_sources::blizzard::TOKEN_URL, 200, include_str!("../../../fixtures/blizzard/token.json"));
    mock2.route_with_headers(base, 200, auctions2, &[("Last-Modified", "Fri, 6 Nov 2026 15:17:20 GMT")]);
    mock2.route_with_headers(&format!("{base}/commodities"), 200, include_str!("../../../fixtures/blizzard/commodities.json"), &[("Last-Modified", "Fri, 6 Nov 2026 15:17:15 GMT")]);
    // Same database, new transport.
    let e2 = Engine { store: e.store, http: mock2.clone(), token: std::sync::Mutex::new(None), link: std::sync::Mutex::new(None), link_cancel: Default::default(), answers: Default::default() };
    let r2 = e2.refresh_market(&m, Some(&creds), now + 3_700, true).unwrap();
    assert_eq!(r2.outcome, RefreshOutcome::Updated);
    assert_eq!(r2.sales_items, 1);
    let ims = mock2.requests.lock().unwrap().iter().filter(|r| r.headers.iter().any(|(k, _)| k == "If-Modified-Since")).count();
    assert_eq!(ims, 2, "validators from the first download are sent back");

    // Blizzard data is purged after 30 days.
    e2.maintenance(now + 31 * capital_core::DAY).unwrap();
    assert!(e2.market_table(&m, "", MarketSort::Name, 10, now).unwrap().rows.is_empty());
}

#[test]
fn blizzard_source_requires_credentials() {
    let e = engine_with(Arc::new(MockClient::new()));
    let mut s = e.settings().unwrap();
    s.source = SourcePreference::Blizzard;
    e.save_settings(&s).unwrap();
    assert!(e.refresh_market(&s.market(), None, NOW, false).is_err());
}

#[test]
fn manual_ledger_and_pnl() {
    let e = engine_with(Arc::new(MockClient::new()));
    e.add_ledger_entry("c", EntryKind::Purchase, "Herb", Some(1), 10, -1_000, NOW - 100, None).unwrap();
    let id = e.add_ledger_entry("c", EntryKind::Sale, "Herb", Some(1), 10, 3_000, NOW, Some("ok".into())).unwrap();
    let r = e.profit_and_loss(NOW - 1_000, NOW).unwrap();
    assert_eq!(r.realized_profit, 2_000);
    assert!(e.delete_ledger_entry(&id).unwrap());
    assert!(e.add_ledger_entry("c", EntryKind::Manual, &"x".repeat(500), None, 1, 1, NOW, None).is_err());
}

/// Typed by hand, a name is the item's: the entry's units meet those the
/// addon recorded. A name of no item stays a name.
#[test]
fn an_entry_typed_by_hand_meets_the_items_own_entries() {
    let e = engine_with(Arc::new(MockClient::new()));
    let named = |id, name: &str| ItemInfo::named(id, name);
    e.db().upsert_items(&[named(1, "Fine Herb"), named(2, "Fine Herb Pouch"), named(3, "Twin"), named(4, "Twin")], NOW).unwrap();
    e.db().put_item_names(&[(1, "it", "Erba Più Fine".to_string())], NOW).unwrap();
    e.add_ledger_entry("c", EntryKind::Purchase, "Fine Herb", Some(1), 10, -1_000, NOW - 100, None).unwrap();
    e.add_ledger_entry("manual", EntryKind::Sale, " fine herb", None, 10, 3_000, NOW, None).unwrap();
    let r = e.profit_and_loss(NOW - 1_000, NOW).unwrap();
    assert_eq!((r.realized_profit, r.items.iter().map(|i| i.units_without_cost).sum::<u64>()), (2_000, 0));
    // Two items of one name, or none: only the name is kept.
    for name in ["Twin", "Fine", "Nothing Known"] {
        e.add_ledger_entry("manual", EntryKind::Sale, name, None, 1, 100, NOW, None).unwrap();
    }
    assert_eq!(e.ledger_entries(0, NOW).unwrap().iter().filter(|x| x.item_id.is_none()).count(), 3);
    // The same entry twice is two entries.
    let one = e.add_ledger_entry("manual", EntryKind::Sale, "Fine Herb", None, 1, 100, NOW, None).unwrap();
    assert_ne!(one, e.add_ledger_entry("manual", EntryKind::Sale, "Fine Herb", None, 1, 100, NOW, None).unwrap());
    // What is refused says which field, in the app's language.
    let mut s = e.settings().unwrap();
    s.language = "it".into();
    s.language_auto = false;
    e.save_settings(&s).unwrap();
    let said = e.add_ledger_entry("manual", EntryKind::Sale, &"x".repeat(121), None, 1, 1, NOW, None).unwrap_err().to_string();
    assert!(said.contains("Il nome dell'oggetto è troppo lungo"), "{said}");
    let said = e.add_ledger_entry("manual", EntryKind::Sale, "x", None, 1, 1, NOW, Some("x".repeat(501))).unwrap_err().to_string();
    assert!(said.contains("La nota è troppo lunga"), "{said}");
    let said = e.add_ledger_entry("manual", EntryKind::Sale, "x", None, 1, 10_000_000_001, NOW, None).unwrap_err().to_string();
    assert!(said.contains("L'importo è troppo alto"), "{said}");
}

/// The names a form offers: the whole one first, then those that begin with
/// it, in the app's language and in English, whoever sells them.
#[test]
fn items_are_found_by_name_the_closest_first() {
    let e = engine_with(Arc::new(MockClient::new()));
    let named = |id, name: &str| ItemInfo::named(id, name);
    e.db().upsert_items(&[named(11, "Wool Cloth"), named(12, "Bolt of Wool Cloth"), named(13, "Wool Cloth Bag"), named(14, "Linen")], NOW).unwrap();
    e.db().put_item_names(&[(11, "it", "Stoffa di Lana".to_string()), (12, "it", "Rotolo di Stoffa di Lana".to_string())], NOW).unwrap();
    let ids = |q: &str| e.find_items(q, 8).unwrap().into_iter().map(|i| (i.item_id, i.exact)).collect::<Vec<_>>();
    assert_eq!(ids("wool cloth"), [(11, true), (13, false), (12, false)]);
    assert_eq!((ids("  "), ids("stoffa")), (vec![], vec![]), "not Italian yet");
    let mut s = e.settings().unwrap();
    s.language = "it".into();
    s.language_auto = false;
    e.save_settings(&s).unwrap();
    assert_eq!(ids("stoffa di lana"), [(11, true), (12, false)]);
    assert_eq!(ids("WOOL CLOTH")[0], (11, true), "English as well");
    assert_eq!(e.find_items("wool", 1).unwrap()[0].name, "Stoffa di Lana");
    assert_eq!(ids("14"), [(14, true)], "an id");
}

/// Battle.net names the professions in English, the addon as the client
/// does: the app says them in its own language.
#[test]
fn professions_are_said_in_the_apps_language() {
    let (e, _) = demo();
    let mut c = e.characters().unwrap().remove(0);
    let skill = |name: &str, rank| capital_core::character::ProfessionSkill { name: name.into(), rank, max_rank: 225, not_levelled: false };
    c.professions = vec![skill("Alchimie", 165), skill("Herbalism", 200), skill("Mining", 90), skill("Kürschnerei", 80), skill("Pesca", 10), skill("Cucito", 1)];
    c.updated_at += 1;
    e.db().upsert_character(&c).unwrap();
    let said = |lang: &str| {
        let mut s = e.settings().unwrap();
        s.language = lang.into();
        s.language_auto = false;
        e.save_settings(&s).unwrap();
        e.character_summaries().unwrap().into_iter().find(|x| x.id == c.id).unwrap().professions
    };
    assert_eq!(said("en"), ["Alchemy 165/225", "Herbalism 200/225", "Mining 90/225", "Skinning 80/225", "Fishing 10/225", "Cucito 1/225"]);
    assert_eq!(said("it")[..2], ["Alchimia 165/225", "Erbalismo 200/225"]);
    assert_eq!(crate::world::gathering_rank(&c, "skinning"), Some(80), "read in German");
}

/// "Out of date" comes after the download the player asked for is late, and
/// says the age as every other page.
#[test]
fn prices_are_out_of_date_only_once_a_download_is_late() {
    let (e, m) = demo();
    let stale = |after: i64| e.alerts(&m, NOW + after).unwrap().into_iter().find(|a| a.kind == AlertKind::StaleMarket).map(|a| a.detail);
    assert_eq!(stale(6 * 3_600), None);
    assert_eq!(stale(7 * 3_600).as_deref(), Some("Prices read 7 hours ago: refresh them before you buy."));
    let mut s = e.settings().unwrap();
    s.refresh_interval_minutes = 12 * 60;
    e.save_settings(&s).unwrap();
    assert_eq!(stale(12 * 3_600), None, "asked for every 12 hours");
    assert_eq!(stale(12 * 86_400).as_deref(), Some("Prices read 12 days ago: refresh them before you buy."));
}

/// Prices hours old lower how far every line can be trusted, and the next
/// move says their age itself.
#[test]
fn old_prices_are_said_on_the_next_move() {
    let (e, m, _) = arbitrage_demo();
    set_enchanting(&e, "demo-liraen", Some(300));
    let day = |after: i64| {
        let t = e.today(&m, Some("demo-liraen"), NOW + after).unwrap();
        let next = t.next.map(|i| t.lines[i].clone());
        (t, next)
    };
    let (t, _) = day(0);
    assert!(t.next.is_some() && !t.next_why.as_deref().unwrap().contains("Prices read"), "{:?}", t.next_why);
    let (t, next) = day(5 * 3_600);
    assert!(t.lines.iter().all(|l| l.reliability != "high"), "3 hours old: medium at most");
    let why = t.next_why.clone().unwrap();
    // (This one buys nothing.)
    assert!(next.is_some_and(|l| l.gold == 0) && why.starts_with("Prices read 5 hours ago: refresh them first. "), "{why}");
    let buys = crate::today_detail::aged_why(&e.settings().unwrap(), Some("Buy.".into()), Some(5 * 3_600), true);
    assert_eq!(buys.as_deref(), Some("Prices read 5 hours ago: refresh them before you buy. Buy."));
    let (t, next) = day(3 * 86_400 + 3_600);
    assert!(!t.lines.is_empty() && t.lines.iter().all(|l| l.reliability == "low"), "a day old: low");
    if let Some(l) = next {
        assert!(l.reliability_text.to_lowercase().contains("prices over a day old"), "{}", l.reliability_text);
        let why = t.next_why.unwrap();
        assert!(why.starts_with("Prices read 3 days ago: "), "{why}");
    }
}

#[test]
fn imports_points_json_safely() {
    let e = engine_with(Arc::new(MockClient::new()));
    let n = e
        .import_map_points_json(r#"[{"zone":"Z","x":10,"y":20,"name":"A"},{"zone":"Z","x":500,"y":20,"name":"bad"}]"#, NOW)
        .unwrap();
    assert_eq!(n, 1);
    assert!(e.import_map_points_json("not json", NOW).is_err());
}

/// A zone with more points than the addon keeps (a save written by hand,
/// another addon's): planning takes the square of their number at every
/// export, so a route goes through the latest marked alone.
#[test]
fn a_route_goes_through_as_many_points_as_the_addon_keeps() {
    let e = engine_with(Arc::new(MockClient::new()));
    let points = |n: usize, name: &str| {
        let one: Vec<String> = (0..n).map(|i| format!(r#"{{"zone":"Z","x":{},"y":{},"name":"{name}"}}"#, i % 100, i / 100)).collect();
        format!("[{}]", one.join(","))
    };
    e.import_map_points_json(&points(1_500, "old"), NOW - 60).unwrap();
    e.import_map_points_json(&points(1_990, "new"), NOW).unwrap();
    let r = e.route("Z", None).unwrap();
    assert_eq!((r.points.len(), r.way_commands.len()), (2_000, 2_000));
    assert_eq!(r.points.iter().filter(|p| p.name == "new").count(), 1_990, "the latest marked first");
    assert_eq!(e.map_points().unwrap().len(), 3_490, "every point stays");
}

#[test]
fn merchants_and_item_facts_from_the_addon_feed_trading() {
    let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
    let now = 1_796_400_000;
    e.seed_demo(now).unwrap();
    let market = e.active_market().unwrap();
    let text = r#"
AzerothCapitalDB = {
    ["schema"] = 2,
    ["characters"] = {},
    ["items"] = {
        [900003] = { ["s"] = 10000, ["c"] = 7, ["st"] = 20, ["b"] = 0, ["t"] = 1 },
        [900005] = { ["r"] = 36, ["c"] = 0, ["b"] = 0, ["t"] = 1 },
    },
    ["merchants"] = {
        [256389] = {
            ["name"] = "Supply Officer (demo)",
            ["faction"] = "Alliance",
            ["at"] = 5,
            ["items"] = {
                { ["i"] = 900011, ["n"] = 1, ["f"] = 100 },
                { ["i"] = 900001, ["n"] = 5, ["p"] = 50 },
                { ["i"] = 900002, ["n"] = 1, ["p"] = 30, ["a"] = 3 },
            },
        },
    },
}
"#;
    let r = e.import_saved_variables(text, now).unwrap();
    assert_eq!(r.merchant_offers, 3);
    assert!(r.items >= 3);
    let db = e.db();
    let vial = db.item(900_003).unwrap().unwrap();
    assert_eq!(vial.vendor_sell, Some(10_000));
    assert!(vial.name.contains("demo"), "the client's facts never erase the name");
    assert_eq!(db.item(900_001).unwrap().unwrap().vendor_price(), Some(10), "unlimited vendor item, price per unit");
    assert_eq!(db.item(900_002).unwrap().unwrap().vendor_price(), None, "limited supply is not a vendor item");
    assert_eq!(db.item(900_005).unwrap().unwrap().required_level, Some(36));
    drop(db);

    let t = e.trading(&market, None, now).unwrap();
    let flip = t.vendor_flips.iter().find(|f| f.item_id == 900_003).expect("vials listed below what a vendor pays");
    // The most worth paying: what still earns the bargains' 20 % on the
    // merchant's 1g.
    assert!(flip.profit > 0 && flip.max_unit == 8_333);
    let favor = t.favor_values.iter().find(|v| v.item_id == 900_011).expect("Favor reward valued");
    assert!(favor.gold_per_favor > 0 && favor.gold_per_favor < 41_000 * 2);

    // Horde quartermasters are not offered to the Alliance market and
    // vice versa.
    let horde = market.with_house(capital_core::market::House::Horde);
    assert!(e.trading(&horde, None, now).unwrap().favor_values.is_empty());
}

#[test]
fn the_overviews_best_crafts_make_a_day_what_professions_says() {
    let e = engine_with(Arc::new(MockClient::new()));
    let now = 1_796_400_000;
    e.seed_demo(now).unwrap();
    let market = e.active_market().unwrap();
    // Few crafts a recipe: what sells in dozens a day is held to them.
    let mut s = e.settings().unwrap();
    s.planner_max_crafts = 2;
    e.save_settings(&s).unwrap();
    let ranked = e.recipe_ranking(&market, None, now).unwrap();
    let daily = |spell: u32| ranked.recipes.iter().find(|r| r.eval.spell_id == spell).and_then(|r| r.daily);
    let top = e.dashboard(&market, now).unwrap().top_crafts;
    assert!(!top.is_empty());
    for c in &top {
        assert_eq!(c.daily_potential, daily(c.spell_id), "{}", c.name);
    }
    assert!(top.windows(2).all(|w| w[0].daily_potential >= w[1].daily_potential), "the best first");
}

#[test]
fn views_follow_the_markets_crafter_not_the_last_alt_played() {
    let e = engine_with(Arc::new(MockClient::new()));
    let now = 1_796_400_000;
    e.seed_demo(now).unwrap();
    let market = e.active_market().unwrap();
    let crafter = e.characters().unwrap().remove(0);
    assert!(!crafter.known_recipe_set().is_empty());
    let before = e.dashboard(&market, now).unwrap().top_crafts.len();
    assert!(before > 0, "the demo has profitable known crafts");

    // A level-8 alt of the other faction, played a minute ago.
    let mut alt = crafter.clone();
    alt.id = "Player-0000-ALT".into();
    alt.name = "Alt".into();
    alt.level = 8;
    alt.faction = if crafter.faction == "horde" { "alliance".into() } else { "horde".into() };
    alt.known_recipes.clear();
    alt.profile_recipes.clear();
    alt.updated_at = now - 60;
    e.db().upsert_character(&alt).unwrap();
    assert_eq!(e.characters().unwrap()[0].id, alt.id, "the alt is the most recent");

    assert_eq!(e.dashboard(&market, now).unwrap().top_crafts.len(), before, "crafts still known by the crafter");
    let view = e.crafting(&market, None).unwrap();
    assert!(view.evaluations.iter().any(|v| v.known));
    assert!(e.crafting(&market, Some("Player-0000-ALT")).unwrap().evaluations.iter().all(|v| !v.known));
    let plan = e.production_plan(&market, None, Some(1_000_000), false).unwrap();
    assert!(!plan.crafts.is_empty(), "planned with the crafter's recipes");
}

#[test]
fn every_planned_batch_says_how_long_it_takes_to_sell_behind_the_units_on_sale() {
    let (e, m) = demo();
    let plan = e.production_plan(&m, None, None, true).unwrap();
    assert!(!plan.crafts.is_empty());
    assert_eq!(plan.supply_rule, crate::analysis::SUPPLY_RULE);
    let settings = e.settings().unwrap();
    let book = crate::analysis::book_for(&e.db(), &settings, &m).unwrap().unwrap().1;
    for c in &plan.crafts {
        let t = c.sell_time.expect("every batch with sales a day has its time to sell");
        // The units a listing at the counted price waits behind: the demo's
        // snapshot keeps its order book, so those at or near that price.
        let counted = book.craft_sale_price(c.product_id).unwrap();
        assert_eq!(Some((t.ahead, t.basis)), book.supply_ahead(c.product_id, counted), "{}", c.name);
        assert_eq!(t.basis, capital_core::pricing::AheadBasis::OrderBook);
        assert!(t.ahead <= book.quote(c.product_id).unwrap().quantity);
        assert!(t.sold_per_day > 0.0 && (t.days - (t.ahead as f64 + t.held as f64 + c.units) / t.sold_per_day).abs() < 1e-9, "{t:?}");
        // The rule in use: no batch waits longer than the longest wait.
        assert!(t.days <= crate::analysis::SUPPLY_WAIT_DAYS + 1e-9, "{} {t:?}", c.name);
    }
    assert_eq!(crate::analysis::wait_words(&crate::Settings { language: "en".into(), ..Default::default() }), "over 3 days");
    assert_eq!(crate::analysis::wait_words(&crate::Settings { language: "it".into(), ..Default::default() }), "oltre 3 giorni");
    // The sentence: when, the units on sale ahead, the sales a day and where
    // they come from (the demo's are the region's estimate).
    let words = e.plan_sell_words(&m, &plan, NOW).unwrap();
    assert_eq!(words.len(), plan.crafts.len());
    let (days, text) = words[0].clone().unwrap();
    let t = plan.crafts[0].sell_time.unwrap();
    assert!((days - t.days).abs() < 1e-9);
    assert!(text.starts_with("Sells ") && text.contains(&format!(": {} on sale, ", t.ahead + t.held)) && text.ends_with(" a day (the region's estimate)."), "{text}");
    // Today's lines of crafts carry the same figure and the same sentence,
    // from the same function: one number of days for a batch on both pages.
    let today = e.today(&m, None, NOW).unwrap();
    let crafts: Vec<_> = today.lines.iter().filter(|l| l.kind == "craft").collect();
    assert!(!crafts.is_empty());
    for l in crafts {
        assert!(l.sell_days.is_some_and(|d| d > 0.0) && l.sell_text.as_deref().is_some_and(|s| s.contains(" on sale, ")), "{l:?}");
        let (i, c) = plan.crafts.iter().enumerate().find(|(_, c)| c.spell_id == l.spell_id).expect("today's batch is the plan's");
        let t = c.sell_time.unwrap();
        let units = l.quantity as f64 * c.units / f64::from(c.crafts.max(1));
        let (days, text) = crate::analysis::sell_time_words(&e.settings().unwrap(), &t, units, &e.sales_origin(&m, NOW).unwrap());
        assert!((l.sell_days.unwrap() - days).abs() < 1e-9 && l.sell_text.as_deref() == Some(text.as_str()), "{l:?} against {days} {text}");
        if u64::from(c.crafts) == l.quantity {
            // The whole batch: Production's very figure and words.
            let (pd, pt) = words[i].clone().unwrap();
            assert!((l.sell_days.unwrap() - pd).abs() < 1e-9 && l.sell_text.as_deref() == Some(pt.as_str()), "{l:?} against {pd} {pt}");
        }
    }
    // And the addon gets the days, the units ahead and the sales a day.
    let lua = crate::addon_data::render(&e.addon_payload(&m, None, &[], NOW).unwrap());
    assert!(lua.contains(" sells = { d = "), "{}", &lua[..lua.len().min(400)]);
    // In Italian too.
    let it = crate::Settings { language: "it".into(), ..Default::default() };
    let (_, text) = crate::analysis::sell_time_words(&it, &capital_core::planner::SellTime { ahead: 289, basis: capital_core::pricing::AheadBasis::Listed, held: 30, sold_per_day: 198.0, days: 0.0, cap: 0 }, 27.0, &crate::tk::SalesOrigin { source: capital_store::TK_SOURCE.into(), hours: 23.0, ..Default::default() });
    assert_eq!(text, "Si vende in ~2 giorni: 319 in vendita, 198 al giorno (misurate qui da auctionhouse.tk.gg, almeno).");
    let (days, text) = crate::analysis::sell_time_words(&crate::Settings { language: "en".into(), ..Default::default() }, &capital_core::planner::SellTime { ahead: 35, basis: capital_core::pricing::AheadBasis::NearAsk, held: 0, sold_per_day: 108.0, days: 0.0, cap: 0 }, 5.0, &Default::default());
    assert!((days - 40.0 / 108.0).abs() < 1e-9);
    assert_eq!(text, "Sells within the day: 35 on sale, 108 a day (the region's estimate).");
}

#[test]
fn planner_notes_are_one_line_per_reason_in_the_users_language() {
    let mut p = capital_core::planner::ProductionPlan {
        crafts: vec![],
        shopping: vec![],
        from_stock: vec![],
        cash_needed: 0,
        cash_available: 0,
        expected_profit: 0,
        notes: vec![],
        no_volume: (1..=6).map(|i| format!("R{i}")).collect(),
        low_demand: vec!["L1".into()],
        saturated: vec!["S1".into()],
        owned: vec![],
        crumbs: vec!["C1".into(), "C2".into()],
        crumbs_below: 5_000,
        ..Default::default()
    };
    let s = crate::Settings { language: "it".into(), ..Default::default() };
    let notes = crate::analysis::plan_notes(&s, &p);
    assert_eq!(notes.len(), 4);
    assert_eq!(notes[3], "2 ricette escluse perché il loro lotto renderebbe meno di 50s (non vale il tempo all'asta): C1, C2.");
    assert_eq!(notes[2], "1 ricetta esclusa perché all'asta c'è già più di una settimana di vendite del prodotto: S1.");
    assert_eq!(notes[0], "6 ricette escluse perché il prodotto non ha dati sui volumi di vendita: R1, R2, R3, R4 e altre 2.");
    assert!(notes[1].starts_with("1 ricetta esclusa perché la domanda") && notes[1].ends_with(": L1."));
    p.no_volume.clear();
    p.low_demand.clear();
    p.saturated.clear();
    p.crumbs.clear();
    let en = crate::Settings { language: "en".into(), ..Default::default() };
    assert_eq!(crate::analysis::plan_notes(&en, &p), vec!["No profitable, known recipe fits the budget with the current prices.".to_string()]);
    p.behind = vec!["Fish Bowl".into()];
    assert_eq!(crate::analysis::plan_notes(&en, &p), vec!["1 recipe left out: it would wait over 3 days behind the units already on sale: Fish Bowl.".to_string()]);
    assert_eq!(crate::analysis::plan_notes(&s, &p), vec!["1 ricetta esclusa perché aspetterebbe oltre 3 giorni dietro quelli già in vendita: Fish Bowl.".to_string()]);
    p.behind.clear();
    p.shared = ["Transmute: Legionite", "Transmute: Earth to Life"].map(|n| capital_core::planner::SharedCooldown { name: n.into(), with: "Arcanite Bar".into(), ..Default::default() }).into();
    assert_eq!(crate::analysis::plan_notes(&en, &p), vec!["2 recipes left out: they share their cooldown with Arcanite Bar, one of them at a time: Transmute: Legionite, Transmute: Earth to Life.".to_string()]);
}

#[test]
fn scans_own_sales_beside_umbral() {
    let routes = |auctions: String, hour: &str| {
        let mock = Arc::new(MockClient::new());
        mock.route(capital_sources::blizzard::TOKEN_URL, 200, include_str!("../../../fixtures/blizzard/token.json"));
        mock.route("https://umbralmarket.com/api/forever/v1/items", 200, include_str!("../../../fixtures/umbral/items.json"));
        let base = "https://us.api.blizzard.com/data/wow/ruleset/1/auctions/113";
        let modified = format!("Fri, 6 Nov 2026 {hour}:17:20 GMT");
        mock.route_with_headers(base, 200, auctions.as_str(), &[("Last-Modified", modified.as_str())]);
        mock.route_with_headers(&format!("{base}/commodities"), 200, include_str!("../../../fixtures/blizzard/commodities.json"), &[("Last-Modified", modified.as_str())]);
        mock
    };
    let m = MarketKey::new(Region::Us, "pvp", House::Horde);
    let creds = Credentials { client_id: "abc".into(), client_secret: "def".into() };
    let first = include_str!("../../../fixtures/blizzard/auctions.json").to_string();
    let mock = routes(first.clone(), "14");
    let e = engine_with(mock.clone());
    let r = e.refresh_market(&m, Some(&creds), NOW, false).unwrap();
    assert_eq!(r.source, SourceKind::Umbral, "prices from Umbral");
    assert!(mock.requests.lock().unwrap().iter().any(|q| q.url.contains("/auctions/113")), "the official feed is scanned too");

    // An hour later the VERY_LONG pair is gone, and nothing cheaper is left
    // standing: sold, in this very house.
    let second = first
        .replace(CHEAPER_SINGLE, "")
        .replace(r#"{"buyout":1200,"id":1419762,"item":{"id":2854},"quantity":2,"time_left":"VERY_LONG"},"#, "")
        .replace(r#",{"buyout":1200,"id":1419762,"item":{"id":2854},"quantity":2,"time_left":"VERY_LONG"}"#, "");
    let mock2 = routes(second, "15");
    let e2 = Engine { store: e.store, http: mock2.clone(), token: std::sync::Mutex::new(None), link: std::sync::Mutex::new(None), link_cancel: Default::default(), answers: Default::default() };
    assert_eq!(e2.scan_sales(&m, &creds, NOW + 3_700).unwrap(), 1);
    let (observed, rates) = e2.db().sales_observation(&m, 0).unwrap();
    assert_eq!(observed, 3_600);
    assert!(rates.get(&2854).is_some_and(|r| *r > 0.0));
    let before = mock2.requests.lock().unwrap().len();
    assert_eq!(e2.scan_sales(&m, &creds, NOW + 3_800).unwrap(), 0, "at most hourly");
    assert_eq!(mock2.requests.lock().unwrap().len(), before);
}

#[test]
fn own_sales_replace_the_estimate_gradually() {
    let e = engine_with(Arc::new(MockClient::new()));
    let m = MarketKey::new(Region::Eu, "normal", House::Alliance);
    let quote = |id: u32, sold: Option<f64>| capital_core::auctions::PriceQuote {
        item_id: id,
        variant: String::new(),
        min_buyout: 100,
        market_value: 100,
        median: 100,
        quantity: 10,
        auctions: 1,
        sold_per_day: sold,
        change_24h: None,
        sale_rate: None,
        avg_sale: None,
        depth: vec![],
    };
    let mut quotes = vec![quote(1, Some(10.0)), quote(2, None)];
    // Under six hours of scans: the estimate stays.
    {
        let mut db = e.db();
        for k in 0..5 {
            db.record_sales(&m, NOW - k * 3_600, 3_600, &[capital_core::velocity::SalesEstimate { item_id: 1, units: 1, value: 100 }]).unwrap();
        }
    }
    crate::refresh::blend_own_sales(&e.db(), &m, &mut quotes, NOW).unwrap();
    assert_eq!(quotes[0].sold_per_day, Some(10.0));
    // 36 hours (1.5 days, 1 unit an hour = 36 units): the estimate counts
    // as two days, so (10 × 2 + 36) / 3.5 = 16.
    {
        let mut db = e.db();
        for k in 5..36 {
            db.record_sales(&m, NOW - k * 3_600, 3_600, &[capital_core::velocity::SalesEstimate { item_id: 1, units: 1, value: 100 }]).unwrap();
        }
    }
    crate::refresh::blend_own_sales(&e.db(), &m, &mut quotes, NOW).unwrap();
    assert!((quotes[0].sold_per_day.unwrap() - 16.0).abs() < 1e-9, "{:?}", quotes[0].sold_per_day);
    assert_eq!(quotes[1].sold_per_day, Some(0.0), "never seen selling in 36 hours");
}

/// Puts the demo's own gear on sale out of every character's reach (a level
/// nobody has): the tests of the sheet count the pieces they add.
fn without_demo_gear(e: &Engine, now: i64) {
    let out_of_reach: Vec<_> = (900_081..=900_083)
        .map(|id| {
            let mut i = capital_core::item::ItemInfo::named(id, "");
            i.required_level = Some(200);
            i
        })
        .collect();
    e.db().upsert_items(&out_of_reach, now).unwrap();
}

#[test]
fn character_sheet_finds_upgrades_on_the_market() {
    let e = engine_with(Arc::new(MockClient::new()));
    let now = NOW;
    e.seed_demo(now).unwrap();
    let market = e.active_market().unwrap();
    e.import_saved_variables(include_str!("../../../fixtures/addon_harness_output.lua"), now).unwrap();
    without_demo_gear(&e, now);
    let priest = e.characters().unwrap().into_iter().find(|c| !c.gear.is_empty() && c.id != "demo-liraen").expect("the harness character has gear");
    assert!(priest.trades_in(&market), "{market:?}");

    // Two demo items become heads: cloth (a priest wears it) and plate (not).
    let mut cloth = capital_core::item::ItemInfo::named(900_004, "");
    cloth.equip_slot = Some("INVTYPE_HEAD".into());
    cloth.item_level = Some(40);
    cloth.required_level = Some(35);
    cloth.class_name = Some("Armor".into());
    cloth.subclass_name = Some("Cloth".into());
    let mut plate = cloth.clone();
    plate.id = 900_005;
    plate.subclass_name = Some("Plate".into());
    // A shirt makes nobody stronger, whatever its level.
    let mut shirt = cloth.clone();
    shirt.id = 900_006;
    shirt.equip_slot = Some("INVTYPE_BODY".into());
    e.db().upsert_items(&[cloth, plate, shirt], now).unwrap();

    let sheet = e.character_sheet(&market, Some(&priest.id), Some(100_000_000), None, now).unwrap().unwrap();
    assert!(sheet.upgrades.iter().all(|u| u.item_id != 900_006), "{:?}", sheet.upgrades);
    assert_eq!(sheet.character_id, priest.id);
    assert_eq!(sheet.spec.as_deref(), Some("Holy"));
    assert_eq!(sheet.unspent_talents, Some(3));
    assert_eq!(sheet.slots.len(), 1);
    assert_eq!(sheet.slots[0].item_level, Some(28));
    assert_eq!(sheet.average_item_level, Some(28.0));
    let heads: Vec<_> = sheet.upgrades.iter().filter(|u| u.slot == 1).collect();
    assert_eq!(heads.len(), 1, "{:?}", sheet.upgrades);
    assert_eq!((heads[0].item_id, heads[0].gain), (900_004, 12));

    assert_eq!(e.last_played_market().unwrap(), priest.home_market(), "the priest saved last");

    // Lists of their own for every character the addon saw here.
    let payload = e.addon_payload(&market, None, &[], now).unwrap();
    assert!(payload.characters.iter().any(|c| c.character_id == priest.id), "{:?}", payload.characters.iter().map(|c| &c.character_id).collect::<Vec<_>>());

    // With a copper of budget the upgrade is still shown, flagged.
    let poor = e.character_sheet(&market, Some(&priest.id), Some(1), None, now).unwrap().unwrap();
    assert!(!poor.upgrades.is_empty() && poor.upgrades.iter().all(|u| !u.within_budget));
    assert_eq!(poor.slots[0].name.as_deref(), Some("Flying Tiger Goggles"), "the name from the game when the catalogue lacks it");
}

#[test]
fn character_sheet_weighs_stats_for_the_role() {
    // The Game Data API previews the stats of one head on sale; it knows not
    // the others.
    let mock = Arc::new(MockClient::new());
    mock.route(capital_sources::blizzard::TOKEN_URL, 200, include_str!("../../../fixtures/blizzard/token.json"));
    for region in ["eu", "us"] {
        mock.route(&format!("https://{region}.api.blizzard.com/data/wow/item/"), 404, "");
        mock.route(
            &format!("https://{region}.api.blizzard.com/data/wow/item/900006"),
            200,
            r#"{"id": 900006, "name": "Hood", "preview_item": {"stats": [{"type": {"type": "INTELLECT"}, "value": 3}], "armor": {"value": 30}}}"#,
        );
    }
    let e = engine_with(mock.clone());
    let now = NOW;
    e.seed_demo(now).unwrap();
    let market = e.active_market().unwrap();
    e.import_saved_variables(include_str!("../../../fixtures/addon_harness_output.lua"), now).unwrap();
    without_demo_gear(&e, now);
    let priest = e.characters().unwrap().into_iter().find(|c| !c.gear.is_empty() && c.id != "demo-liraen").unwrap();
    // The worn head, as the game computed it: Agility 4, Stamina 3, Armor 40.
    assert_eq!(priest.gear[0].stats.get("AGILITY"), Some(&4.0), "{:?}", priest.gear[0].stats);

    // Three cloth heads on sale: one for a healer, one for a fighter, one
    // whose stats the addon has not read.
    let head = |id: u32| {
        let mut i = capital_core::item::ItemInfo::named(id, "");
        i.equip_slot = Some("INVTYPE_HEAD".into());
        i.item_level = Some(30);
        i.required_level = Some(25);
        i.class_name = Some("Armor".into());
        i.subclass_name = Some("Cloth".into());
        i
    };
    e.db().upsert_items(&[head(900_004), head(900_005), head(900_006)], now).unwrap();
    let mut cache = crate::import::item_stats(&e.db()).unwrap();
    cache.insert("900004".into(), [("INTELLECT".to_string(), 12.0), ("SPIRIT".to_string(), 6.0), ("ARMOR".to_string(), 40.0)].into_iter().collect());
    cache.insert("900005".into(), [("STRENGTH".to_string(), 15.0), ("ARMOR".to_string(), 40.0)].into_iter().collect());
    e.db().set_setting(crate::import::ITEM_STATS_KEY, &serde_json::to_string(&cache).unwrap()).unwrap();

    let sheet = e.character_sheet(&market, Some(&priest.id), Some(100_000_000), None, now).unwrap().unwrap();
    assert_eq!((sheet.role.as_deref(), sheet.role_source.as_deref()), (Some("healer"), Some("talents")), "Holy has the most points");
    assert!(sheet.worn_stats_known);
    assert!(sheet.slots[0].score.is_some());
    let heads: Vec<_> = sheet.upgrades.iter().filter(|u| u.slot == 1).collect();
    // Healer: 12 Int + 6 Spi × 0.7 + 40 Armor × 0.01 = 16.6, against the
    // goggles' 3 Sta × 0.5 + 40 × 0.01 = 1.9 (Agility is worth nothing).
    let int = heads.iter().find(|u| u.item_id == 900_004).expect("the healer's head");
    assert!((int.score_gain.unwrap() - 14.7).abs() < 1e-9, "{:?}", int.score_gain);
    assert_eq!(int.stats_source, "game");
    assert_eq!(int.deltas[0].key, "INTELLECT");
    assert!(int.deltas.iter().any(|d| d.key == "STAMINA" && d.value == -3.0), "the stamina lost is said: {:?}", int.deltas);
    assert!(heads.iter().all(|u| u.item_id != 900_005), "strength is no upgrade for a healer");
    let unknown = heads.iter().find(|u| u.item_id == 900_006).expect("unknown stats: by item level");
    assert_eq!((unknown.score_gain, unknown.gain), (None, 2));
    assert_eq!(heads[0].item_id, 900_004, "known points first");
    assert!(sheet.picks.iter().any(|p| p.item_id == 900_004) && int.top_pick, "the best buy");
    assert!(sheet.wanted.contains(&900_006), "the addon is asked to read it");
    // The whole market's best head for a healer, whatever the price.
    let best_head: Vec<_> = sheet.market_best.iter().filter(|u| u.slot == 1).collect();
    assert_eq!(best_head.len(), 1);
    assert_eq!(best_head[0].item_id, 900_004);

    // The API fills what the addon has not read; asked once.
    let creds = capital_sources::blizzard::Credentials { client_id: "abc".into(), client_secret: "def".into() };
    assert_eq!(e.fetch_gear_stats(&market, &creds, now).unwrap(), 1);
    let cache = crate::import::item_stats(&e.db()).unwrap();
    assert_eq!(cache["900006"].get("INTELLECT"), Some(&3.0));
    let asked = mock.requests.lock().unwrap().len();
    assert_eq!(e.fetch_gear_stats(&market, &creds, now).unwrap(), 0);
    assert_eq!(mock.requests.lock().unwrap().len(), asked, "known or unknown to the API: not asked again");
    let filled = e.character_sheet(&market, Some(&priest.id), Some(100_000_000), None, now).unwrap().unwrap();
    let hood = filled.upgrades.iter().find(|u| u.item_id == 900_006).expect("now with points");
    assert!(hood.score_gain.is_some() && hood.stats_source == "game");

    // Chosen as a fighter, the strength head wins.
    e.set_character_role(&priest.id, Some("strength")).unwrap();
    let fighter = e.character_sheet(&market, Some(&priest.id), Some(100_000_000), None, now).unwrap().unwrap();
    assert_eq!(fighter.role_source.as_deref(), Some("chosen"));
    let best = fighter.upgrades.iter().find(|u| u.slot == 1).unwrap();
    assert_eq!(best.item_id, 900_005, "{:?}", fighter.upgrades);
    // The addon gets the same role and weights, and what to read.
    let payload = e.addon_payload(&market, None, &[], now).unwrap();
    let mine = payload.characters.iter().find(|c| c.character_id == priest.id).unwrap();
    assert_eq!(mine.role.as_deref(), Some("strength"));
    assert!(mine.weights.iter().any(|(k, v)| k == "STRENGTH" && *v == 1.0));
    assert!(!mine.want.contains(&900_006), "known from the API: the addon is not asked");
    e.set_character_role(&priest.id, None).unwrap();
    let auto = e.character_sheet(&market, Some(&priest.id), None, None, now).unwrap().unwrap();
    assert_eq!(auto.role_source.as_deref(), Some("talents"), "back to automatic");
}

#[test]
fn calendar_lists_the_raid_opening_and_the_reset() {
    let e = engine_with(Arc::new(MockClient::new()));
    e.seed_demo(NOW).unwrap();
    let market = e.active_market().unwrap();
    // Monday 2026-12-07 12:00 UTC: the raids open in 59 hours.
    let monday = 1_796_644_800;
    let events = e.upcoming_events(&market, monday).unwrap();
    let raid = events.iter().find(|x| x.kind == "raid").expect("the raid opening");
    assert_eq!(raid.starts_at - monday, 59 * 3_600);
    assert!(raid.items.iter().any(|i| i.name == "Black Lotus" && i.expect == crate::events::Expect::Up));
    assert!(raid.items.iter().all(|i| i.item_id.is_none()), "the demo market sells none of them");
    assert!(events.iter().any(|x| x.kind == "reset"));
    assert!(events.windows(2).all(|w| w[0].starts_at <= w[1].starts_at), "soonest first");
    // Three weeks later the opening is history.
    assert!(e.upcoming_events(&market, monday + 30 * 86_400).unwrap().iter().all(|x| x.kind != "raid"));
}

#[test]
fn calendar_is_replaced_by_a_newer_download_only() {
    let url = crate::events::CALENDAR_URL;
    let file = |updated: &str, region: &str| {
        format!(
            r#"{{"version":1,"updated":"{updated}","events":[
            {{"id":"tier-2","kind":"raid","at":"2026-12-20T23:00:00Z","regions":[{region}],"announced":false,"source":"a datamined date","title":{{"it":"Secondo tier","en":"Second tier"}},"detail":{{"it":"D","en":"D"}}}}]}}"#
        )
    };
    let monday = 1_796_644_800;
    // An older file than the built-in one changes nothing.
    let mock = Arc::new(MockClient::new());
    mock.route(url, 200, file("2026-01-01", ""));
    let e = engine_with(mock.clone());
    e.seed_demo(NOW).unwrap();
    let market = e.active_market().unwrap();
    assert_eq!(e.refresh_calendar(monday, false).unwrap(), 1);
    assert!(e.upcoming_events(&market, monday).unwrap().iter().any(|x| x.id == "raids-2026-12"), "the built-in calendar stays");
    assert_eq!(e.refresh_calendar(monday + 3_600, false).unwrap(), 0, "once a day");
    assert_eq!(mock.requests.lock().unwrap().len(), 1);

    // A newer one replaces it, with what it says about each event.
    let mock = Arc::new(MockClient::new());
    mock.route(url, 200, file("2030-01-01", ""));
    let e = engine_with(mock);
    e.seed_demo(NOW).unwrap();
    e.refresh_calendar(monday, false).unwrap();
    let events = e.upcoming_events(&market, monday).unwrap();
    let tier = events.iter().find(|x| x.id == "tier-2").expect("the downloaded event");
    assert!(!tier.announced && tier.source == "a datamined date" && tier.kind == "raid");
    assert!(events.iter().all(|x| x.id != "raids-2026-12"), "the downloaded calendar is the whole calendar");

    // An event of another region is not listed here (the demo market is EU).
    let mock = Arc::new(MockClient::new());
    mock.route(url, 200, file("2030-01-01", r#""us""#));
    let e = engine_with(mock);
    e.seed_demo(NOW).unwrap();
    e.refresh_calendar(monday, false).unwrap();
    assert!(e.upcoming_events(&market, monday).unwrap().iter().all(|x| x.id != "tier-2"));

    // Something that is not a calendar is refused and changes nothing.
    let mock = Arc::new(MockClient::new());
    mock.route(url, 200, "<html>");
    let e = engine_with(mock);
    e.seed_demo(NOW).unwrap();
    assert!(e.refresh_calendar(monday, false).is_err());
    assert!(e.upcoming_events(&market, monday).unwrap().iter().any(|x| x.id == "raids-2026-12"));
    // And so is a server that is down.
    let e = engine_with(Arc::new(MockClient::new()));
    assert!(e.refresh_calendar(monday, false).is_err());
    assert_eq!(e.calendar().updated, crate::events::Calendar::built_in().updated);
}

#[test]
fn calendar_marks_what_blizzard_did_not_announce_and_words_the_reset() {
    let e = engine_with(Arc::new(MockClient::new()));
    e.seed_demo(NOW).unwrap();
    let market = e.active_market().unwrap();
    let monday = 1_796_644_800;
    let events = e.upcoming_events(&market, monday).unwrap();
    let veil = events.iter().find(|x| x.kind == "holiday").expect("Winter Veil");
    assert!(!veil.announced && !veil.source.is_empty() && veil.ends_at.is_some());
    assert!(events.iter().find(|x| x.kind == "raid").unwrap().announced);
    // The faire that started the same day is still listed while it lasts.
    assert!(events.iter().any(|x| x.kind == "faire"));
    // Monday before the opening: the next EU reset (Wednesday 04:00 UTC)
    // comes before the raids open, so it is not "the first since".
    let reset = events.iter().find(|x| x.kind == "reset").unwrap();
    assert!(reset.detail.contains("every Wednesday at 04:00 UTC") && !reset.detail.contains("first since"), "{}", reset.detail);
    // Thursday after the opening: the next one is.
    let thursday = monday + 3 * 86_400;
    let events = e.upcoming_events(&market, thursday).unwrap();
    let reset = events.iter().find(|x| x.kind == "reset").unwrap();
    assert!(reset.detail.starts_with("The first since the raids opened."), "{}", reset.detail);
    assert_eq!(reset.starts_at, 1_797_393_600, "Wednesday 2026-12-16 04:00 UTC");
}

#[test]
fn events_are_studied_and_the_study_is_kept() {
    // An event two days ago that watches a demo item, from a downloaded calendar.
    let at = NOW - 2 * 86_400;
    let (y, m, d) = (2026, 12, 2); // NOW is 2026-12-04 16:00 UTC
    assert_eq!(at, 1_796_227_200, "2026-12-02 16:00 UTC");
    let file = format!(
        r#"{{"version":1,"updated":"2030-01-01","events":[
        {{"id":"demo-raid","kind":"raid","at":"{y}-{m:02}-{d:02}T16:00:00Z","title":{{"it":"Raid demo","en":"Demo raid"}},"detail":{{"it":"D","en":"D"}},
          "watch":[{{"name":"Ember Essence (demo)","expect":"up","why":{{"it":"p","en":"p"}}}}]}},
        {{"id":"demo-raid-2","kind":"raid","at":"2026-12-20T16:00:00Z","title":{{"it":"Raid demo 2","en":"Demo raid 2"}},"detail":{{"it":"D","en":"D"}}}}]}}"#
    );
    let mock = Arc::new(MockClient::new());
    mock.route(crate::events::CALENDAR_URL, 200, file);
    let e = engine_with(mock);
    e.seed_demo(NOW).unwrap();
    let market = e.active_market().unwrap();
    e.refresh_calendar(NOW, true).unwrap();

    assert_eq!(e.update_event_studies(&market, NOW).unwrap(), 1, "the event in its window; the one 16 days ahead is not yet");
    let s = e.event_study(&market, "demo-raid").unwrap().expect("kept");
    assert_eq!((s.kind.as_str(), s.last_day, s.from_day), ("raid", 2, -14));
    assert_eq!((s.title_it.as_str(), s.title_en.as_str()), ("Raid demo", "Demo raid"));
    assert!(s.index_on(0).is_some(), "the market index on the day");
    assert!(s.change(crate::event_study::EXPECTED_UP, 0).is_some(), "the watched item is measured: {:?}", s.groups);
    assert!(s.groups.iter().any(|g| g.key == "tradeskill" && g.items >= 3));
    assert!(s.groups.iter().all(|g| g.key != "consumable"), "two consumables are too few");
    // Not made again while fresh; made again later, with one more day.
    assert_eq!(e.update_event_studies(&market, NOW + 3_600).unwrap(), 0);
    assert_eq!(e.update_event_studies(&market, NOW + 7 * 3_600).unwrap(), 1);

    // The event's panel says it, and the next raid gets a "last time".
    let events = e.upcoming_events(&market, NOW).unwrap();
    let kept = e.event_study(&market, "demo-raid").unwrap().unwrap();
    let settings = e.settings().unwrap();
    let first = events.iter().find(|x| x.id == "demo-raid").unwrap();
    assert_eq!(first.study, crate::event_study::lines(&settings, &kept), "the event says what its study measured");
    let next = events.iter().find(|x| x.id == "demo-raid-2").unwrap();
    assert_eq!(next.study, crate::event_study::last_time(&settings, &kept).into_iter().collect::<Vec<_>>(), "the next raid says what the last did");
    assert_eq!(e.previous_study(&market, "raid", next.starts_at).unwrap().map(|s| s.event_id), Some("demo-raid".to_string()));
    assert_eq!(
        e.previous_study(&market, "raid", at).unwrap().map(|s| s.event_id),
        Some(crate::demo::DEMO_PREVIOUS_STUDY.to_string()),
        "before the first one studied here, only the demo's own"
    );
    assert!(e.previous_study(&market, "holiday", NOW + 90 * 86_400).unwrap().is_none(), "another kind has none");
    // Another house has its own studies.
    let mut horde = market.clone();
    horde.house = House::Horde;
    assert!(e.event_study(&horde, "demo-raid").unwrap().is_none());
}

/// A material the character makes for less than it costs counts at what it is
/// made of, the same on every page, and the plan makes it first: in its words,
/// on its shopping list and in the file the addon reads.
#[test]
fn a_material_made_by_the_crafter_counts_the_same_on_every_page() {
    use capital_core::recipe::{Reagent, Recipe};
    let (e, market) = demo();
    let recipe = |spell_id, name: &str, product_id, reagents: &[(u32, u32)], taught_by: Vec<u32>| Recipe {
        spell_id,
        name: name.into(),
        profession: "alchemy".into(),
        product_id,
        yield_min: 1,
        yield_max: 1,
        reagents: reagents.iter().map(|&(item_id, quantity)| Reagent { item_id, quantity }).collect(),
        recipe_item_id: taught_by.first().copied(),
        taught_by,
        skill_required: Some(120),
        cooldown_secs: None,
        aliases: vec![],
    };
    const BAR: u32 = 900_007;
    const BOLT: u32 = 900_009;
    const ORE: u32 = 900_006;
    const VIAL: u32 = 900_003;
    const MAKES_BAR: u32 = 555_101;
    const MAKES_BOLT: u32 = 555_102;
    const SCROLL: u32 = 800_101;
    e.db()
        .upsert_recipes("addon", &[recipe(MAKES_BAR, "Ironstone Bar (demo)", BAR, &[(ORE, 1), (VIAL, 1)], vec![]), recipe(MAKES_BOLT, "Bolt of Starsilk (demo)", BOLT, &[(BAR, 2)], vec![SCROLL])], NOW)
        .unwrap();
    let mut c = e.db().characters().unwrap().into_iter().find(|c| c.known_recipes.contains(&990_001)).unwrap();
    let lab = |e: &Engine| e.crafting(&market, None).unwrap().evaluations.into_iter().find(|x| x.spell_id == MAKES_BOLT).unwrap();
    // Without its maker the bars are bought.
    c.known_recipes.push(MAKES_BOLT);
    e.db().upsert_character(&c).unwrap();
    let bought = lab(&e);
    assert!(bought.reagents[0].make.is_none());
    // Knowing it, they cost their ore and vials.
    c.known_recipes.push(MAKES_BAR);
    e.db().upsert_character(&c).unwrap();
    let made = lab(&e);
    let line = &made.reagents[0];
    let how = line.make.as_ref().expect("two bars made for less");
    assert_eq!((how.spell_id, how.crafts, how.buy_cost), (MAKES_BAR, 2, bought.reagents[0].total_cost));
    assert_eq!(how.reagents.iter().map(|r| (r.item_id, r.quantity)).collect::<Vec<_>>(), vec![(VIAL, 2), (ORE, 2)]);
    assert!(line.total_cost < how.buy_cost && made.cost < bought.cost && made.profit > bought.profit, "{made:?} against {bought:?}");
    // The ranking and the recipe's scroll say the same profit.
    let ranked = e.recipe_ranking(&market, None, NOW).unwrap().recipes.into_iter().find(|r| r.eval.spell_id == MAKES_BOLT).unwrap();
    assert_eq!((ranked.eval.cost, ranked.eval.profit), (made.cost, made.profit));
    let payload = e.addon_payload(&market, None, &[], NOW).unwrap();
    let scroll = payload.recipe_items.iter().find(|l| l.item_id == SCROLL).expect("the scroll");
    assert_eq!(scroll.profit, Some(made.profit));
    // The words of the Crafting page.
    let words = e.reagent_make_words(std::slice::from_ref(&made)).unwrap();
    let text = &words[&(MAKES_BOLT, BAR)];
    assert!(text.starts_with("You make it yourself, with 2 Glass Vial (demo), 2 Ironstone Ore (demo): ") && text.contains(" instead of "), "{text}");
    // The plan: the bars first, their ore on the list and no bar.
    let plan = e.production_plan(&market, None, None, true).unwrap();
    let batch = plan.crafts.iter().find(|x| x.spell_id == MAKES_BOLT).unwrap_or_else(|| panic!("{:?}", plan.notes));
    assert_eq!(batch.makes.len(), 1);
    let first = &batch.makes[0];
    assert_eq!((first.spell_id, first.item_id, first.units), (MAKES_BAR, BAR, u64::from(batch.crafts) * 2));
    assert_eq!(u64::from(first.crafts), first.units);
    assert!(!plan.shopping.iter().any(|s| s.item_id == BAR), "{:?}", plan.shopping);
    let ore = plan.shopping.iter().find(|s| s.item_id == ORE).expect("the ore");
    assert_eq!(ore.quantity, first.units);
    assert_eq!(ore.used_for, vec![batch.name.clone()], "for the batch, not for the bars");
    let n = plan.crafts.iter().position(|x| x.spell_id == MAKES_BOLT).unwrap();
    assert_eq!(e.plan_make_words(&plan).unwrap()[n].as_deref(), Some(format!("Craft {} Ironstone Bar (demo) first: it costs you less than buying them", first.crafts).as_str()));
    assert!(e.plan_make_words(&plan).unwrap().iter().enumerate().all(|(i, w)| i == n || w.is_none()), "nothing on the others");
    // Today says it on the batch's line, for the crafts it advises.
    let today = e.today(&market, None, NOW).unwrap();
    let l = today.lines.iter().find(|l| l.spell_id == MAKES_BOLT).unwrap_or_else(|| panic!("{:?}", today.lines));
    assert_eq!(l.essence_note.as_deref(), Some(format!("Craft {} Ironstone Bar (demo) first: it costs you less than buying them", l.quantity * 2).as_str()));
    // And the file the addon reads tells it how the bars are made.
    let text = crate::addon_data::render(&payload);
    assert!(text.contains(&format!("mk = {{ s = {MAKES_BAR}, y = 1, n = {}, r = {{ ", first.crafts)), "{}", text.lines().find(|l| l.contains(&MAKES_BOLT.to_string())).unwrap_or("missing"));
}

#[test]
fn recipe_items_are_valued_before_they_are_bought() {
    use capital_core::recipe::{Reagent, Recipe};
    let e = engine_with(Arc::new(MockClient::new()));
    e.seed_demo(NOW).unwrap();
    let market = e.active_market().unwrap();
    let recipe = |spell_id, name: &str, product_id, reagents: Vec<(u32, u32)>, taught_by: Vec<u32>| Recipe {
        spell_id,
        name: name.into(),
        profession: "alchemy".into(),
        product_id,
        yield_min: 1,
        yield_max: 1,
        reagents: reagents.into_iter().map(|(item_id, quantity)| Reagent { item_id, quantity }).collect(),
        recipe_item_id: taught_by.first().copied(),
        taught_by,
        skill_required: Some(120),
        cooldown_secs: None,
        aliases: vec![],
    };
    // A catalogue: a demo craft taught by two scrolls, one whose product is
    // not on sale here, and one a trainer teaches.
    e.db()
        .upsert_recipes(
            "umbral",
            &[
                // Taught by two scrolls: one made up, and (for the test) an item the demo market sells.
                recipe(555_001, "Elixir of Fortitude (demo)", 900_004, vec![(900_001, 2), (900_002, 1), (900_003, 1)], vec![800_001, 900_010]),
                recipe(555_002, "Unsold thing", 987_654, vec![(900_001, 1)], vec![800_003]),
                recipe(555_003, "Trainer taught", 900_005, vec![(900_001, 3)], vec![]),
            ],
            NOW,
        )
        .unwrap();
    let payload = e.addon_payload(&market, None, &[], NOW).unwrap();
    let line = |id: u32| payload.recipe_items.iter().find(|l| l.item_id == id);
    let scroll = line(800_001).expect("the scroll");
    assert_eq!((scroll.product_id, scroll.name.as_str(), scroll.profession.as_str(), scroll.skill), (900_004, "Elixir of Fortitude (demo)", "alchemy", Some(120)));
    // The same craft as the demo's own recipe: valued as the Crafting Lab values it.
    let lab = e.crafting(&market, None).unwrap().evaluations.into_iter().find(|x| x.product_id == 900_004).unwrap();
    assert_eq!(scroll.profit, Some(lab.profit));
    assert!(scroll.sold_per_day.is_some_and(|d| d > 0.0));
    assert!(!scroll.known_by.is_empty(), "the demo character knows this craft (under its own id): {:?}", scroll.known_by);
    let on_sale = line(900_010).expect("the second scroll");
    assert_eq!(on_sale.profit, scroll.profit, "every scroll of a recipe gets its value");
    assert!(on_sale.price.is_some_and(|p| p > 0) && scroll.price.is_none(), "the scroll's own cheapest auction, when it is on sale here");
    let unsold = line(800_003).unwrap();
    assert!(unsold.profit.is_none() && unsold.known_by.is_empty(), "no price for the product: the profit is unknown, not zero");
    assert!(payload.recipe_items.iter().all(|l| l.product_id != 900_005 || l.item_id != 0), "a trainer's recipe has no item");
    assert!(payload.recipe_items.windows(2).all(|w| w[0].item_id < w[1].item_id), "sorted by item");
    // And it reaches the file the addon reads.
    let text = crate::addon_data::render(&payload);
    assert!(text.contains("[800001] = { o = 900004, n = \"Elixir of Fortitude (demo)\", f = \"alchemy\", k = 120, p = "), "{}", text.lines().find(|l| l.contains("800001")).unwrap_or("missing"));
    assert!(text.contains("[800003] = { o = 987654, n = \"Unsold thing\", f = \"alchemy\", k = 120 },"));
}

#[test]
fn the_recipe_catalogue_is_fetched_again_once_after_the_update() {
    let mock = Arc::new(MockClient::new());
    mock.route("https://umbralmarket.com/api/forever/v1/recipes", 200, include_str!("../../../fixtures/umbral/recipes.json"));
    let e = engine_with(mock.clone());
    // As an older version left it: fetched an hour ago, without the format mark.
    e.db().put_fetch_log("umbral", "recipes", &capital_store::FetchLog { last_attempt: Some(NOW - 3_600), last_success: Some(NOW - 3_600), ..Default::default() }).unwrap();
    assert!(e.refresh_recipes(NOW, false).unwrap() > 0, "fetched again although a day has not passed");
    assert_eq!(e.refresh_recipes(NOW + 60, false).unwrap(), 0, "then once a day as before");
    assert_eq!(mock.requests.lock().unwrap().iter().filter(|r| r.url.contains("umbralmarket.com")).count(), 1);
    let stored = e.db().recipes_with_source().unwrap();
    assert!(stored.iter().any(|(r, _)| r.recipe_item_id == Some(12958) && r.taught_by == vec![12958]), "the teaching items are stored");
}

#[test]
fn event_notes_only_for_items_on_sale() {
    let e = engine_with(Arc::new(MockClient::new()));
    e.seed_demo(NOW).unwrap();
    let market = e.active_market().unwrap();
    // The fictional demo market sells none of the watched items.
    assert!(e.event_notes(&market, 1_796_644_800).unwrap().is_empty());
}

#[test]
fn the_path_of_a_profession_in_words_and_in_the_addons_file() {
    let (e, m) = demo();
    // The demo character: Alchemy 210 of 225, level 42, Alliance.
    let v = e.leveling(&m, None, "Alchimia", None).unwrap().expect("a path");
    assert_eq!((v.profession.as_str(), v.skill, v.cap, v.to, v.target), ("alchemy", 210, 225, 300, 300));
    assert!(v.stop.is_empty(), "{}", v.stop);
    let crafts: Vec<&crate::LevelingStep> = v.steps.iter().filter(|s| s.kind == "craft").collect();
    assert_eq!(crafts.first().map(|s| s.from), Some(210));
    assert_eq!(crafts.last().map(|s| s.to), Some(300));
    assert!(crafts.windows(2).all(|w| w[0].to == w[1].from), "the steps follow each other");
    assert_eq!(v.crafts, crafts.iter().map(|s| s.crafts).sum::<u64>());
    assert_eq!(v.net, v.cost_materials + v.cost_recipes - v.recovered);
    // The crafts are averages: each step says how often they are enough and
    // how many make it sure, and the path how many that is in all.
    assert!(crafts.iter().all(|s| s.crafts_95 >= s.crafts && s.crafts_99 >= s.crafts_95 && s.enough > 0.0 && s.enough <= 1.0), "{crafts:#?}");
    assert_eq!(v.spare_crafts, crafts.iter().map(|s| s.crafts_95 - s.crafts).sum::<u64>());
    assert!(v.spare_crafts > 0, "not every stretch is orange all the way");
    for s in crafts.iter().filter(|s| s.crafts_95 > s.crafts) {
        assert!(s.enough < 0.95 && s.lines.iter().any(|l| l.contains("19 volte su 20") || l.contains("19 times in 20")), "{:?}", s.lines);
    }
    assert!(v.notes.iter().any(|n| n.contains("19 volte su 20") || n.contains("19 times in 20")), "{:?}", v.notes);
    assert_eq!(v.rank_costs, 0, "the demo's rank is a trainer's: no book, no quest");
    // The rank comes where the cap is, with where an Alliance character learns it.
    let rank = v.steps.iter().find(|s| s.kind == "rank").expect("the artisan rank");
    assert_eq!((rank.rank.as_str(), rank.from, rank.to, rank.level, rank.how.as_str(), rank.basis.as_str()), ("artisan", 225, 300, 35, "trainer", "guides"));
    assert!(rank.places.iter().all(|p| p.faction != "horde") && rank.places.iter().any(|p| p.npc == "Kylanna Windwhisper"), "{:?}", rank.places);
    assert!(rank.lines.iter().any(|l| l.contains("Feralas")), "{:?}", rank.lines);
    // The bags come first: the first step takes the herbs the character has.
    assert!(crafts[0].reagents.iter().any(|r| r.have > 0), "{:?}", crafts[0].reagents);
    assert!(crafts[0].lines.iter().any(|l| l.contains("li hai") || l.contains("you have")), "{:?}", crafts[0].lines);
    // A trainer's recipe not seen at a trainer is said to be an estimate.
    let philter = crafts.iter().find(|s| s.title.starts_with("Philter")).expect("the philter");
    assert_eq!(philter.learn, "trainer_estimated");
    assert!(v.notes.iter().any(|n| n.contains("stimata") || n.contains("estimated")), "{:?}", v.notes);
    // Every profession the character has and has not finished.
    let all = e.leveling_paths(&m, None).unwrap();
    assert_eq!(all.iter().map(|p| p.profession.as_str()).collect::<Vec<_>>(), vec!["alchemy"], "herbalism has no recipes to level with");
    // "Not levelling this one", said in game: no path by itself, in the app
    // or in the addon's file; asked for by name it is still there.
    let mut c = e.db().characters().unwrap().into_iter().find(|c| c.id == v.character_id).unwrap();
    for p in c.professions.iter_mut().filter(|p| p.name == "Alchemy") {
        p.not_levelled = true;
    }
    e.db().upsert_character(&c).unwrap();
    assert!(e.leveling_paths(&m, None).unwrap().is_empty());
    let quiet = crate::addon_data::render(&e.addon_payload(&m, None, &[], NOW).unwrap());
    assert!(!quiet.contains("[\"alchemy\"] = { name = "));
    assert!(e.leveling(&m, None, "alchemy", None).unwrap().is_some());
    c.professions.iter_mut().for_each(|p| p.not_levelled = false);
    e.db().upsert_character(&c).unwrap();
    // Anyone's path from nothing: the first rank is part of it.
    let fresh = e.leveling(&m, None, "alchemy", Some(0)).unwrap().expect("a path");
    assert!(fresh.character.is_empty() && fresh.steps.first().is_some_and(|s| s.kind == "rank" && s.rank == "apprentice"), "{:?}", fresh.steps.first());
    assert!(e.leveling(&m, None, "herbalism", None).unwrap().is_none());
    // The addon's file carries the path of each character.
    let lua = crate::addon_data::render(&e.addon_payload(&m, None, &[], NOW).unwrap());
    assert!(lua.contains("leveling = {") && lua.contains("[\"alchemy\"] = { name = "), "{}", &lua[..lua.len().min(400)]);
    assert!(lua.contains("k = \"r\", rank = \"artisan\"") && lua.contains("k = \"c\", id = 990002"));
}

#[test]
fn houses_are_compared_for_the_character_that_trades() {
    let (e, m) = demo();
    no_path_left(&e);
    let v = e.cross_market(&m, None, NOW).unwrap();
    assert_eq!((v.region.as_str(), v.ruleset.as_str(), v.home.as_str(), v.character.as_str()), ("eu", "normal", "alliance", "Liraen (demo)"));
    assert_eq!((v.capital, v.other_faction_character), (1_250_000, false));
    assert!(v.missing.is_empty(), "{:?}", v.missing);
    assert_eq!(v.houses.iter().map(|h| (h.house.as_str(), h.access.as_str())).collect::<Vec<_>>(), vec![("alliance", "direct"), ("horde", "none"), ("neutral", "direct")]);
    for h in &v.houses {
        assert!(h.items == 14 && h.units > 0 && h.listed_value > 0 && h.confidence > 50, "{h:?}");
        assert_eq!(h.cut_percent, if h.house == "neutral" { 15.0 } else { 5.0 });
        assert_eq!(h.sales, if h.house == "neutral" { "scaled" } else { "regional" }, "nobody has been watched buying in the demo");
    }
    // The Horde house is not this character's: its trades are listed, never
    // as something to do, and after everything the character can do.
    let horde: Vec<_> = v.opportunities.iter().filter(|o| o.buy == "horde" || o.sell == "horde").collect();
    assert!(!horde.is_empty());
    assert!(horde.iter().all(|o| o.access == "none" && o.class == "inaccessible" && o.score == 0));
    let first_out = v.opportunities.iter().position(|o| o.access == "none").unwrap();
    assert!(v.opportunities[first_out..].iter().all(|o| o.access == "none"));
    // Every sum adds up, and says what it rests on.
    for o in &v.opportunities {
        assert_eq!(o.net_revenue, o.gross - o.cut, "{o:?}");
        assert_eq!(o.net_profit, o.net_revenue - o.buy_total - o.transfer - o.deposit_loss, "{o:?}");
        assert_eq!(o.capital, o.buy_total + o.deposit);
        assert!(o.net_profit > 0 && o.quantity > 0 && o.quantity <= o.max_quantity.max(o.quantity));
        assert!(!o.route.is_empty() && o.lines.len() >= 4);
        if o.access == "direct" {
            assert!((o.reasons.iter().map(|r| r.points).sum::<f64>() - o.score as f64).abs() <= 0.5 + 1e-9, "{o:?}");
        }
    }
    // The plan: only what the character can do itself, within its gold.
    assert!(!v.plan.is_empty(), "Blackwater is a fifth cheaper in the demo");
    assert!(v.plan.iter().all(|o| o.access == "direct" && o.buy != "horde" && o.sell != "horde" && !matches!(o.class.as_str(), "speculative" | "capital_trap" | "saturation_risk")));
    assert!(v.plan.iter().map(|o| o.capital).sum::<i64>() <= v.capital);
    assert!(v.best.starts_with("The best now:") && v.best.contains(&v.plan[0].name), "{}", v.best);
    // Where to sell what is held: bags, bank and mail, not what is on auction.
    let held: Vec<u32> = v.stock.iter().map(|l| l.item_id).collect();
    assert_eq!({ let mut h = held.clone(); h.sort(); h }, vec![900_001, 900_002, 900_003, 900_010]);
    for l in &v.stock {
        assert!(!l.line.is_empty() && l.home_net.is_some() && l.houses[0].house == "alliance", "{l:?}");
        assert!(l.best == "alliance" || l.best == "neutral" || l.vendor_better, "{l:?}");
    }
    assert_eq!(v.stock_gain, v.stock.iter().map(|l| l.gain).sum::<i64>());

    // In Italian the same view speaks Italian.
    let mut s = e.settings().unwrap();
    s.language = "it".into();
    e.save_settings(&s).unwrap();
    let it = e.cross_market(&m, None, NOW).unwrap();
    assert!(it.best.starts_with("La migliore ora:"), "{}", it.best);
    assert_eq!(it.houses[0].name, "Alleanza");
}

#[test]
fn the_other_faction_takes_a_second_character_and_a_hand_off() {
    let (e, m) = demo();
    let mut alt = e.characters().unwrap().remove(0);
    alt.id = "Player-0000-HORDE".into();
    alt.name = "Alt".into();
    alt.faction = "horde".into();
    alt.holdings.clear();
    alt.updated_at = NOW - 86_400;
    e.db().upsert_character(&alt).unwrap();
    let v = e.cross_market(&m, Some("demo-liraen"), NOW).unwrap();
    assert!(v.other_faction_character);
    assert_eq!(v.houses.iter().find(|h| h.house == "horde").unwrap().access, "with_alt");
    let over: Vec<_> = v.opportunities.iter().filter(|o| o.buy == "alliance" && o.sell == "horde").collect();
    assert!(!over.is_empty(), "the Horde pays 18 % more in the demo");
    for o in over {
        assert_eq!(o.access, "with_alt");
        assert_eq!(o.transfer, (o.buy_total as f64 * 0.15).round() as i64, "Blackwater's cut on the hand-off");
        assert!(o.lines.iter().any(|l| l.contains("Hand-off")), "{:?}", o.lines);
    }
    assert!(v.plan.iter().all(|o| o.access == "direct"), "a hand-off anyone can buy is not planned with the character's gold");
    // The stock of the other faction's character is not this one's to sell.
    assert!(v.stock.iter().all(|l| l.houses.iter().find(|s| s.house == "horde").map_or(true, |s| s.access == "with_alt")));

    // By hand: a Horde trader with 50g, whoever is imported.
    let h = e.cross_market_as(&m, None, Some((House::Horde, 500_000)), NOW).unwrap();
    assert_eq!((h.home.as_str(), h.capital, h.character.as_str()), ("horde", 500_000, ""));
    assert!(h.stock.is_empty(), "nobody's bags");
    assert!(h.plan.iter().all(|o| o.buy != "alliance" && o.sell != "alliance"));
    assert!(h.plan.iter().map(|o| o.capital).sum::<i64>() <= 500_000);
}

#[test]
fn one_item_in_every_house() {
    let (e, m) = demo();
    let c = e.cross_item(&m, 900_004, None, NOW).unwrap().expect("the elixir is listed");
    assert_eq!(c.houses.len(), 3);
    let by = |h: &str| c.houses.iter().find(|x| x.house == h).unwrap();
    assert!(by("neutral").market < by("alliance").market && by("alliance").market < by("horde").market);
    for h in &c.houses {
        assert!(h.min > 0 && h.quantity > 0 && h.history.len() >= 20 && h.history_median.is_some(), "{h:?}");
        assert!(h.buy_costs.windows(2).all(|w| w[0].0 < w[1].0 && w[0].1 < w[1].1), "more units cost more: {:?}", h.buy_costs);
        // No lot is cheaper per unit than the lowest price.
        assert!(h.buy_costs.iter().all(|(n, total)| *total >= h.min * *n as i64));
        assert!(h.net_unit < h.market);
    }
    assert_eq!(by("neutral").sales, "scaled");
    assert_eq!((c.buy_at.as_str(), c.sell_at.as_str()), ("neutral", "alliance"), "the character does not reach the Horde house");
    assert!(c.lines[0].contains("Blackwater") && c.lines[0].contains("Alliance"), "{:?}", c.lines);
    assert!(e.cross_item(&m, 123, None, NOW).unwrap().is_none());

    // Prices too old are not compared: the house is named as missing.
    let later = NOW + 3 * 86_400;
    let v = e.cross_market(&m, None, later).unwrap();
    assert!(v.houses.is_empty() && v.missing.len() == 3 && v.opportunities.is_empty() && v.plan.is_empty());
    assert!(v.best.contains("refresh the prices"), "{}", v.best);
}

#[test]
fn the_weights_of_the_score_are_a_setting() {
    let (e, m) = demo();
    let before = e.cross_market(&m, None, NOW).unwrap();
    let mut s = e.settings().unwrap();
    // Only the margin counts.
    s.cross_weights = capital_core::cross::Weights { margin: 1.0, daily_return: 0.0, liquidity: 0.0, confidence: 0.0, time: 0.0, stability: 0.0, room: 0.0 };
    e.save_settings(&s).unwrap();
    let after = e.cross_market(&m, None, NOW).unwrap();
    let o = after.opportunities.iter().find(|o| o.access == "direct").unwrap();
    assert_eq!(o.reasons.iter().filter(|r| r.points > 0.0).map(|r| r.factor.as_str()).collect::<Vec<_>>(), vec!["margin"]);
    assert!(after.opportunities.iter().zip(&before.opportunities).any(|(a, b)| a.score != b.score));
    s.cross_weights.margin = -1.0;
    assert!(e.save_settings(&s).is_err());
}

#[test]
fn the_addon_gets_what_to_buy_at_one_house_and_sell_at_another() {
    let (e, m) = demo();
    let payload = e.addon_payload(&m, None, &[], NOW).unwrap();
    let mine = payload.characters.iter().find(|c| c.character_id == "demo-liraen").unwrap();
    assert!(!mine.carry.is_empty(), "Blackwater is a fifth cheaper in the demo");
    let plan = e.cross_market(&m, None, NOW).unwrap().plan;
    for l in &mine.carry {
        assert!(l.buy != l.sell && l.buy != "horde" && l.sell != "horde", "{l:?}");
        assert!(l.quantity > 0 && l.max_unit > 0 && l.profit > 0 && l.sell_unit > l.max_unit, "{l:?}");
        // The ceiling is the plan's: what still leaves the least margin.
        let o = plan.iter().find(|o| o.item_id == l.item_id && o.buy == l.buy).expect("in the app's plan too");
        assert!(l.max_unit == o.max_buy && o.buy_unit <= l.max_unit, "{l:?} {o:?}");
    }
    let text = crate::addon_data::render(&payload);
    assert!(text.contains("carry = {") && text.contains("at = \"neutral\", to = \"alliance\""));
}

#[test]
fn a_recipe_the_characters_own_trainer_does_not_list_is_left_out() {
    let (e, m) = demo();
    let said = |v: &crate::LevelingView| v.notes.iter().any(|n| n.contains("Philter") && (n.contains("does not have them") || n.contains("non le ha")));
    let on_path = |v: &crate::LevelingView| v.steps.iter().any(|s| s.title.starts_with("Philter"));
    // The character opened an alchemy trainer whose window goes up to skill
    // 300 and does not list the philter. In the demo the philter makes the
    // elixir's item, and two recipes of one item cannot be told apart in a
    // trainer's window: the guess stands.
    let mut me = e.db().characters().unwrap().into_iter().find(|c| c.id == "demo-liraen").unwrap();
    me.trainer_reach.insert("alchemy".into(), 300);
    e.db().upsert_character(&me).unwrap();
    let shared = e.leveling(&m, None, "alchemy", None).unwrap().unwrap();
    assert!(on_path(&shared) && !said(&shared));
    // With an item of its own, the window's silence is an answer: no
    // trainer teaches it. The path no longer counts on it, and says why.
    let mut recipes = e.db().skill_recipes(None).unwrap();
    recipes.iter_mut().find(|r| r.name.starts_with("Philter")).unwrap().product_id = 900_012;
    {
        let mut db = e.db();
        db.replace_skill_recipes(&recipes, NOW).unwrap();
    }
    let unlisted = e.leveling(&m, None, "alchemy", None).unwrap().unwrap();
    assert!(!on_path(&unlisted) && said(&unlisted), "{:?}", unlisted.notes);
    // A window that stops at skill 200 says nothing of what is taught at 280.
    me.trainer_reach.insert("alchemy".into(), 200);
    me.updated_at += 1;
    e.db().upsert_character(&me).unwrap();
    let short = e.leveling(&m, None, "alchemy", None).unwrap().unwrap();
    assert!(on_path(&short) && !said(&short));
    // Asked "as if from skill 1", nobody's window applies.
    me.trainer_reach.insert("alchemy".into(), 300);
    me.updated_at += 1;
    e.db().upsert_character(&me).unwrap();
    let fresh = e.leveling(&m, None, "alchemy", Some(1)).unwrap().unwrap();
    assert!(!said(&fresh), "{:?}", fresh.notes);
}

#[test]
fn what_the_catalogues_trainers_teach_is_a_fact_and_the_rest_is_no_trainers() {
    use capital_core::world::{CatalogueTraining, WorldCatalogue};
    let (e, m) = demo();
    let philter = |v: &crate::LevelingView| v.steps.iter().find(|s| s.title.starts_with("Philter")).map(|s| (s.learn.clone(), s.learn_skill, s.recipe_cost));
    let run = || e.leveling(&m, None, "alchemy", None).unwrap().unwrap();
    // Without the world catalogue the philter, which no item teaches, is
    // taken for a trainer's: a guess, and said as one.
    e.db().replace_world(&WorldCatalogue::default()).unwrap();
    assert_eq!(philter(&run()).unwrap().0, "trainer_estimated");
    // Ten draughts of the trainers' own, the last one yellow after the
    // philter. Nobody in the catalogue teaches the philter.
    let mut recipes = e.db().skill_recipes(None).unwrap();
    let like = recipes.iter().find(|r| r.name.starts_with("Philter")).unwrap().clone();
    for i in 0..10 {
        recipes.push(capital_core::leveling::SkillRecipe { spell_id: 991_000 + i, name: format!("Draught {i} (demo)"), product_id: 0, reagents: vec![capital_core::recipe::Reagent { item_id: 900_001, quantity: 50 }], yellow: 29 * (i + 1), grey: 29 * (i + 1) + 15, ..like.clone() });
    }
    e.db().replace_skill_recipes(&recipes, NOW).unwrap();
    let lesson = |spell_id: u32, skill: u32, cost: i64| CatalogueTraining { npc_id: 990_401, spell_id, level: Some(20), skill: Some(skill), cost: Some(cost) };
    let mut world = WorldCatalogue { trainings: (0..10).map(|i| lesson(991_000 + i, 29 * (i + 1) - 20, 1_000)).collect(), ..Default::default() };
    e.db().replace_world(&world).unwrap();
    let without = run();
    assert!(philter(&without).is_none(), "{:?}", philter(&without));
    assert!(without.notes.iter().all(|n| !n.contains("Philter")), "{:?}", without.notes);
    // A trainer of it at skill 250 for 3g: from there, paid.
    world.trainings.extend([lesson(like.spell_id, 250, 28_500), lesson(like.spell_id, 250, 30_000)]);
    e.db().replace_world(&world).unwrap();
    let with = run();
    assert_eq!(philter(&with), Some(("trainer".into(), 250, 30_000)));
    assert!(with.notes.iter().all(|n| !n.contains("estimated skill") && !n.contains("abilità stimata")), "{:?}", with.notes);
    // What the player's own trainer said comes first.
    e.db().upsert_trainer_lines(&[capital_core::leveling::TrainerLine { profession: "alchemy".into(), name: like.name.clone(), skill: 255, cost: Some(27_000), product_id: Some(900_004), level: None, seen_at: NOW }]).unwrap();
    assert_eq!(philter(&run()), Some(("trainer".into(), 255, 27_000)));
}

#[test]
fn a_trainers_window_read_in_game_replaces_the_estimate() {
    let (e, m) = demo();
    // Before: the philter is a guess.
    let before = e.leveling(&m, None, "alchemy", None).unwrap().unwrap();
    let guessed = before.steps.iter().find(|s| s.title.starts_with("Philter")).unwrap();
    assert_eq!(guessed.learn, "trainer_estimated");
    // The game's save carries a trainer's window (cooking, in the fixture):
    // the import keeps its lines, and how far that character's window went.
    let report = e.import_saved_variables(include_str!("../../../fixtures/addon_harness_output.lua"), NOW).unwrap();
    assert_eq!(report.trainer_lines, 2);
    assert!(e.db().characters().unwrap().iter().any(|c| c.trainer_reach.get("cooking") == Some(&200)), "the reach of the window the fixture's character opened");
    assert_eq!(e.db().trainer_lines("cooking").unwrap().len(), 2);
    assert!(e.db().trainer_lines("alchemy").unwrap().is_empty());
    // An alchemy trainer's window lists the philter at 250 for 3g: the path
    // uses the trainer's word, and pays the trainer.
    let line = capital_core::leveling::TrainerLine { profession: "alchemy".into(), name: "philter of dawn (demo)".into(), skill: 250, cost: Some(30_000), product_id: Some(900_004), level: None, seen_at: NOW };
    e.db().upsert_trainer_lines(std::slice::from_ref(&line)).unwrap();
    let after = e.leveling(&m, None, "alchemy", None).unwrap().unwrap();
    let known = after.steps.iter().find(|s| s.title.starts_with("Philter")).expect("the philter is still on the path");
    assert_eq!((known.learn.as_str(), known.learn_skill, known.recipe_cost), ("trainer", 250, 30_000));
    assert!(known.from >= 250, "not before the trainer teaches it: {}", known.from);
    assert!(known.lines.iter().any(|l| l.contains("250")), "{:?}", known.lines);
    assert!(after.notes.iter().all(|n| !n.contains("estimated skill") && !n.contains("abilità stimata")), "{:?}", after.notes);
    assert_eq!(after.cost_recipes, before.cost_recipes + 30_000);
    // An older reading does not undo a newer one.
    e.db().upsert_trainer_lines(&[capital_core::leveling::TrainerLine { skill: 10, seen_at: NOW - 86_400, ..line }]).unwrap();
    assert_eq!(e.db().trainer_lines("alchemy").unwrap()[0].skill, 250);
}

#[test]
fn a_spell_of_the_game_is_not_the_catalogues_recipe_of_the_same_number() {
    use capital_core::recipe::{Reagent, Recipe};
    // As on a real account: the game numbers recipes by spell, the
    // catalogue by Web API recipe, and the numbers overlap. Spell 990_001 is
    // the demo character's elixir; the catalogue's recipe 990_001 is a
    // cloth with a four-day cooldown it has never learned.
    let (e, m) = demo();
    let cloth = Recipe {
        spell_id: 990_001,
        name: "Mooncloth".into(),
        profession: "tailoring".into(),
        product_id: 900_011,
        yield_min: 1,
        yield_max: 1,
        reagents: vec![Reagent { item_id: 900_008, quantity: 2 }],
        recipe_item_id: None,
        taught_by: vec![],
        skill_required: Some(250),
        cooldown_secs: Some(342_000),
        aliases: vec![],
    };
    e.db().upsert_recipes("umbral", std::slice::from_ref(&cloth), NOW).unwrap();
    let merged = crate::analysis::merged_recipes(&e.db()).unwrap();
    let catalogue = merged.iter().find(|r| r.name == "Mooncloth").expect("the catalogue's recipe is there");
    assert_ne!(catalogue.spell_id, 990_001, "it does not take the number of a spell of the game");
    assert_eq!(merged.iter().filter(|r| r.spell_id == 990_001).count(), 1, "one recipe per number");
    let crafter = e.characters().unwrap().remove(0);
    assert!(crafter.known_recipes.contains(&990_001));
    assert!(!catalogue.is_known_by(&crafter.known_recipe_set()), "knowing spell 990001 is not knowing recipe 990001");
    // The plan and the stock advice stay what the character can make.
    let plan = e.production_plan(&m, None, Some(50_000_000), false).unwrap();
    assert!(plan.crafts.iter().all(|c| c.name != "Mooncloth"), "{:?}", plan.crafts.iter().map(|c| &c.name).collect::<Vec<_>>());
    let view = e.crafting(&m, Some(&crafter.id)).unwrap();
    assert!(view.evaluations.iter().filter(|v| v.name == "Mooncloth").all(|v| !v.known));
    // A Battle.net profile that lists recipe 990_001 does know the cloth,
    // and a cooldown recipe is planned once.
    let mut tailor = crafter.clone();
    tailor.profile_recipes = vec![990_001];
    e.db().upsert_character(&tailor).unwrap();
    assert!(catalogue.is_known_by(&e.characters().unwrap().iter().find(|c| c.id == tailor.id).unwrap().known_recipe_set()));
    let plan = e.production_plan(&m, Some(&tailor.id), Some(50_000_000), false).unwrap();
    assert!(plan.crafts.iter().filter(|c| c.name == "Mooncloth").all(|c| c.crafts == 1), "{:?}", plan.crafts.iter().map(|c| (&c.name, c.crafts)).collect::<Vec<_>>());

    // When the catalogue says which spell its recipe is, it takes that
    // number, and merges with what the game reports under it.
    let mut skills = e.db().skill_recipes(None).unwrap();
    skills.push(capital_core::leveling::SkillRecipe {
        spell_id: 18_560,
        recipe_id: Some(990_001),
        name: "Mooncloth".into(),
        profession: "tailoring".into(),
        product_id: 900_011,
        yield_min: 1,
        yield_max: 1,
        reagents: cloth.reagents.clone(),
        taught_by: vec![],
        learn: None,
        yellow: 250,
        grey: 290,
        cooldown_secs: Some(342_000),
    });
    e.db().replace_skill_recipes(&skills, NOW).unwrap();
    // The client lists it with other materials and in Italian, with no
    // word of the cooldown: one recipe, the client's materials, the
    // catalogue's cooldown.
    let seen = Recipe { spell_id: 18_560, name: "Tessuto Lunare".into(), profession: "sartoria".into(), reagents: vec![Reagent { item_id: 900_008, quantity: 3 }], cooldown_secs: None, ..cloth.clone() };
    e.db().upsert_recipes("addon", &[seen], NOW).unwrap();
    let merged = crate::analysis::merged_recipes(&e.db()).unwrap();
    let both: Vec<_> = merged.iter().filter(|r| r.spell_id == 18_560).collect();
    assert_eq!(both.len(), 1);
    assert_eq!((both[0].name.as_str(), both[0].reagents[0].quantity, both[0].cooldown_secs), ("Tessuto Lunare", 3, Some(342_000)));
    assert!(both[0].has_cooldown() && both[0].aliases.contains(&capital_core::recipe::api_id(990_001)));
}

#[test]
fn dates_in_the_future_from_a_save_freeze_nothing() {
    let (e, _) = demo();
    let future = NOW + 10 * 365 * 86_400;
    let save = |updated: i64, scan_at: i64| {
        format!(
            r#"AzerothCapitalDB = {{ schema = 2,
                characters = {{ ["Player-1-0F"] = {{ guid = "Player-1-0F", name = "Liraen", region = "eu", ruleset = "normal", faction = "Alliance", level = 30, money = 5, updated = {updated} }} }},
                scan = {{ at = {scan_at}, market = "eu/normal/alliance", listings = 1, items = {{ [2447] = {{ 999999999, 5, 1, 999999999 }} }} }},
            }}"#
        )
    };
    let r = e.import_saved_variables(&save(future, future), NOW).unwrap();
    assert!(r.warnings.iter().any(|w| w.contains("future")), "{:?}", r.warnings);
    assert_eq!(r.scanned_items, 0, "a scan from the future is not used");
    let basis: i64 = e.db().setting(crate::addon_data::BASIS_KEY).unwrap().unwrap().parse().unwrap();
    assert!(basis <= NOW + capital_store::MAX_CLOCK_AHEAD, "the export's basis stays in the present: {basis}");
    let stored = e.db().characters().unwrap().into_iter().find(|c| c.id == "Player-1-0F").unwrap();
    assert!(stored.updated_at <= NOW + capital_store::MAX_CLOCK_AHEAD);
    // A later, honest save still updates the character.
    let r = e.import_saved_variables(&save(NOW + 60, NOW + 60).replace("money = 5", "money = 77"), NOW + 120).unwrap();
    assert_eq!(r.characters_updated, 1);
    assert_eq!(e.db().characters().unwrap().into_iter().find(|c| c.id == "Player-1-0F").unwrap().money, 77);
}

/// What a merchant or a trainer asked, a goal, a service and the days of
/// play: a date years ahead in a save would refuse every later sighting,
/// or count in every "last four weeks", for good.
#[test]
fn sightings_goals_and_days_from_the_future_freeze_nothing() {
    let (e, _) = demo();
    let day = NOW.div_euclid(86_400);
    let save = |at: i64, day: i64, price: i64, target: i64, own: i64| {
        format!(
            r#"AzerothCapitalDB = {{ schema = 2, client = {{ build = "1.60.1.71309" }},
                characters = {{ ["Player-1-0F"] = {{ guid = "Player-1-0F", name = "Liraen", region = "eu", ruleset = "normal", faction = "Alliance", level = 30, money = 5, updated = {NOW},
                    play = {{ [{day}] = "3600:600:0:0:2:0:0:0:0" }},
                    ends = {{ "7:2447:1:s:{at}:l" }},
                    services = {{ {{ id = "a-1", at = {NOW} - 60, s = 7, m = 100, v = {own}, u = {at} }} }},
                    goal = {{ t = {target}, d = 14, chip = "long", at = {at} }} }} }},
                merchants = {{ [990001] = {{ name = "Vendor (demo)", at = {at}, b = "1.60.1.71309", items = {{ {{ i = 990002, n = 1, p = {price} }} }} }} }},
                trainers = {{ cooking = {{ at = {at}, lines = {{ ["Line (demo)"] = {{ s = 50, c = {price} }} }} }} }},
            }}"#
        )
        .replace(&format!("{NOW} - 60"), &(NOW - 60).to_string())
    };
    let future = NOW + 10 * 365 * 86_400;
    e.import_saved_variables(&save(future, day + 3_650, 1, 1_000_000, 1), NOW).unwrap();
    let play = e.db().play_days(day - 28).unwrap();
    assert!(play.iter().all(|d| d.character_id != "Player-1-0F"), "a day of play to come counts nowhere: {play:?}");
    assert_eq!(e.zero_goal_spec("Player-1-0F").unwrap(), None, "a goal set in the future is not taken");
    // A later, honest save says otherwise, and is believed.
    e.import_saved_variables(&save(NOW + 60, day, 250, 2_500_000, 900), NOW + 120).unwrap();
    let offers = e.db().merchant_offers().unwrap();
    assert_eq!(offers.iter().find(|o| o.item_id == 990_002).map(|o| o.price), Some(Some(250)));
    assert_eq!(e.db().trainer_lines("cooking").unwrap().iter().find(|l| l.name == "Line (demo)").map(|l| l.cost), Some(Some(250)));
    assert_eq!(e.zero_goal_spec("Player-1-0F").unwrap().map(|g| (g.target, g.set_at)), Some((2_500_000, NOW + 60)));
    assert_eq!(e.db().services(Some("Player-1-0F"), 0).unwrap()[0].own_value, Some(900));
    // A goal cleared in the future clears nothing.
    let off = save(NOW + 90, day, 250, 2_500_000, 900).replace("goal = {", &format!("goalOff = {future}, was = {{"));
    e.import_saved_variables(&off, NOW + 180).unwrap();
    assert!(e.zero_goal_spec("Player-1-0F").unwrap().is_some());
}

/// A build no client has yet (a save another addon wrote into) made every
/// merchant seen since one of an older version: no longer used, for good.
/// The newest save says which client is played.
#[test]
fn a_build_from_nowhere_does_not_outlive_the_next_save() {
    let (e, _) = demo();
    let save = |at: i64, client: &str, build: &str, price: i64| {
        format!(
            r#"AzerothCapitalDB = {{ schema = 2, client = {{ build = "{client}" }},
                characters = {{ ["Player-1-0F"] = {{ guid = "Player-1-0F", name = "Liraen", region = "eu", ruleset = "normal", faction = "Alliance", updated = {at} }} }},
                merchants = {{ [{npc}] = {{ name = "Vendor (demo)", at = {at}, b = "{build}", items = {{ {{ i = 990002, n = 1, p = {price} }} }} }} }},
            }}"#,
            npc = 990_000 + price
        )
    };
    let prices = || e.db().merchant_offers().unwrap().into_iter().filter(|o| o.item_id == 990_002).filter_map(|o| o.price).collect::<Vec<_>>();
    // An offer of a build newer than the client that wrote it.
    e.import_saved_variables(&save(NOW - 300, "1.60.1.71309", "9999.0.0.0", 1), NOW).unwrap();
    e.import_saved_variables(&save(NOW - 200, "1.60.1.71309", "1.60.1.71309", 2), NOW).unwrap();
    assert_eq!(prices(), vec![2]);
    // The client's own build.
    e.import_saved_variables(&save(NOW - 100, "9999.0.0.0", "9999.0.0.0", 3), NOW).unwrap();
    assert_eq!(prices(), vec![3]);
    e.import_saved_variables(&save(NOW, "1.60.1.71309", "1.60.1.71309", 4), NOW).unwrap();
    assert_eq!(prices(), vec![2, 4]);
    // An older save (another account's) changes nothing.
    e.import_saved_variables(&save(NOW - 250, "1.12.0.1", "1.12.0.1", 5), NOW).unwrap();
    assert_eq!(prices(), vec![2, 4]);
}

#[test]
fn a_zones_real_map_is_drawn_from_the_game_installed() {
    use capital_gamefiles::testing;
    let (e, _) = demo();
    // The game: four textures of a zone's art (2 × 2 tiles of 4 pixels) and
    // one explored area, stored as the game stores them.
    let game = tempfile::tempdir().unwrap();
    testing::write(
        game.path(),
        &[
            (101, testing::texture(4, 4, [255, 0, 0, 255])),
            (102, testing::texture(4, 4, [0, 255, 0, 255])),
            (103, testing::texture(4, 4, [0, 0, 255, 255])),
            (104, testing::texture(4, 4, [255, 255, 0, 255])),
            (501, testing::texture(16, 16, [255, 255, 255, 255])),
        ],
        2,
    );
    let cache = tempfile::tempdir().unwrap();
    // What the addon noted (its save): Elwynn's map is made of those files.
    let save = r#"AzerothCapitalDB = { schema = 2,
        mapArt = {
            [1429] = { n = "Elwynn Forest", w = 7, h = 6, tw = 4, th = 4, f = { 101, 102, 103, 104 }, o = { [501] = { w = 2, h = 2, x = 1, y = 1, f = { 501 } } } },
            [1411] = { n = "Durotar", w = 4, h = 4, tw = 4, th = 4, f = { 999 } },
            [77] = { w = "x" },
        },
    }"#;
    assert_eq!(
        e.game_map(game.path(), cache.path(), 1429).unwrap(),
        crate::maps::GameMap::NotNoted,
        "before the addon noted it, nothing is drawn"
    );
    let r = e.import_saved_variables(save, NOW).unwrap();
    assert_eq!(r.maps, 2, "nonsense is not kept");
    let crate::maps::GameMap::Ready(path) = e.game_map(game.path(), cache.path(), 1429).unwrap() else { panic!("drawn") };
    assert!(path.starts_with(cache.path().join("1.60.1.70888")), "kept per build of the game: {}", path.display());
    let png = std::fs::read(&path).unwrap();
    assert_eq!(&png[..8], b"\x89PNG\r\n\x1a\n");
    assert_eq!((u32::from_be_bytes(png[16..20].try_into().unwrap()), u32::from_be_bytes(png[20..24].try_into().unwrap())), (7, 6), "the map's own size");
    // A second ask is the cache: the game is not opened again.
    std::fs::remove_dir_all(game.path().join("Data")).unwrap();
    assert_eq!(e.game_map(game.path(), cache.path(), 1429).unwrap(), crate::maps::GameMap::Ready(path.clone()));
    // A zone whose textures are not in the installation says so.
    let err = e.game_map(game.path(), cache.path(), 1411).unwrap_err().to_string();
    assert!(err.contains("game files") || err.contains("not in the installation"), "{err}");
    // Exploring more draws it again (another file name).
    let more = save.replace(r#"o = { [501]"#, r#"o = { [601] = { w = 2, h = 2, x = 4, y = 4, f = { 601 } }, [501]"#);
    e.import_saved_variables(&more, NOW + 60).unwrap();
    assert_eq!(e.db().map_art(1429).unwrap().unwrap().overlays.len(), 2, "explored areas add up");
}

#[test]
fn a_lone_auction_far_above_the_usual_price_makes_no_profit_in_the_plan() {
    // As at a real house on 8 December 2026: the only Elixir of Fire Power
    // on sale was one seller's 40 at 1g 10s 99c, when it had sold for about
    // 72c all week; the plan counted 1g of profit a craft.
    let (e, m) = demo();
    let elixir = 900_004;
    let before = e.crafting(&m, None).unwrap().evaluations.into_iter().find(|v| v.product_id == elixir).unwrap();
    let mut snap = e.db().latest_snapshot(&m).unwrap().unwrap();
    let usual = *e.db().usual_prices(&m, snap.taken_at + 3_600).unwrap().get(&elixir).expect("three weeks of demo history");
    snap.taken_at += 3_600;
    let lone = usual * 20;
    for q in snap.quotes.iter_mut().filter(|q| q.item_id == elixir) {
        q.min_buyout = lone;
        q.market_value = lone;
        q.median = lone;
        q.quantity = 40;
        q.auctions = 1;
        q.depth = vec![capital_core::auctions::PriceLevel { price: lone, quantity: 40 }];
    }
    e.db().insert_snapshot(&snap, snap.taken_at).unwrap();
    let after = e.crafting(&m, None).unwrap().evaluations.into_iter().find(|v| v.product_id == elixir).unwrap();
    assert!(after.sale_unit <= (usual as f64 * capital_core::pricing::USUAL_CEILING).round() as i64, "{} against a usual {usual}", after.sale_unit);
    assert!(after.profit < before.profit + usual, "{} then {}", before.profit, after.profit);
    // The plan's craft lines agree, and the addon learns the usual price.
    let plan = e.production_plan(&m, None, Some(50_000_000), false).unwrap();
    for c in plan.crafts.iter().filter(|c| c.product_id == elixir) {
        assert!(c.expected_profit / c.crafts.max(1) as i64 <= after.profit.max(0), "{c:?}");
    }
    let payload = e.addon_payload(&m, None, &[], snap.taken_at).unwrap();
    assert_eq!(payload.usual.iter().find(|u| u.0 == elixir).map(|u| u.1), Some(usual));
}

#[test]
fn the_atlas_puts_the_games_facts_beside_each_story() {
    use capital_core::routes::{MapArt, MapLabel, NotedPlace};
    let e = engine_with(Arc::new(MockClient::new()));
    // Before the addon noted anything: the stories alone, in their places.
    let a = e.atlas().unwrap();
    assert_eq!(a.noted, 0);
    assert_eq!(a.world.as_ref().map(|w| w.map_id), Some(947));
    assert_eq!(a.continents.len(), 2);
    let ek = a.continents.iter().find(|c| c.map.map_id == 1415).unwrap();
    assert!(ek.zones.iter().any(|z| z.map_id == 1429 && z.story.is_some() && !z.has_art));
    assert!(a.others.iter().any(|m| m.map_id == 1460), "a battleground belongs to no continent");
    // What the game says of Elwynn Forest (synthetic values), in Italian.
    let art = |id: u32, name: &str, kind: u8, parent: u32| MapArt {
        map_id: id,
        name: name.into(),
        width: 1002,
        height: 668,
        tile_width: 256,
        tile_height: 256,
        files: vec![id * 10],
        parent: Some(parent),
        kind: Some(kind),
        ..Default::default()
    };
    let mut elwynn = art(1429, "Foresta di Elwynn", 3, 1415);
    elwynn.levels = Some((1, 10));
    elwynn.flights = vec![MapLabel { name: "Volo sintetico".into(), x: 41.2, y: 65.4, faction: Some(2) }];
    let mut late = art(1446, "Tanaris", 3, 1414);
    late.levels = Some((40, 50));
    e.db().upsert_map_art(&[art(1415, "Regni Orientali", 2, 947), elwynn, late, art(9001, "Zona nuova", 3, 1414)], NOW).unwrap();
    e.db().upsert_places(&[NotedPlace { key: "npc:90001".into(), kind: "bank".into(), name: "Banker".into(), npc_id: Some(90001), map_id: 1429, x: 40.0, y: 60.0, zone: "Foresta di Elwynn".into(), faction: Some("alliance".into()), house: None, at: NOW }]).unwrap();
    let mut s = e.settings().unwrap();
    s.language = "it".into();
    e.save_settings(&s).unwrap();
    let a = e.atlas().unwrap();
    assert_eq!(a.noted, 4);
    let ek = a.continents.iter().find(|c| c.map.map_id == 1415).unwrap();
    assert_eq!(ek.map.name, "Regni Orientali", "the game's own name");
    let z = ek.zones.iter().find(|z| z.map_id == 1429).unwrap();
    assert_eq!((z.levels, z.has_art, z.flights, z.places), (Some((1, 10)), true, 1, 1));
    assert!(z.story.as_deref().unwrap().contains("Stormwind") && z.story.as_deref().unwrap().contains("fattorie"), "the story in the app's language");
    assert_eq!(ek.zones[0].map_id, 1429, "zones by the levels they are for, the ones without after");
    let kalimdor = a.continents.iter().find(|c| c.map.map_id == 1414).unwrap();
    let new = kalimdor.zones.iter().find(|z| z.map_id == 9001).expect("a zone the game adds is listed under its continent");
    assert!(new.story.is_none());
    assert!(kalimdor.zones.iter().position(|z| z.map_id == 1446) < kalimdor.zones.iter().position(|z| z.map_id == 9001));
    // One zone, in full: its flight points, the places used, the rank
    // trainers of the path who stand there.
    let zone = e.atlas_zone(1429).unwrap().unwrap();
    assert_eq!(zone.parent_name.as_deref(), Some("Regni Orientali"));
    assert_eq!(zone.flights[0].name, "Volo sintetico");
    assert_eq!(zone.places[0].kind, "bank");
    assert!(zone.trainers.iter().any(|t| t.name == "Kitta Firewind" && t.profession == "enchanting"), "{:?}", zone.trainers);
    assert!(e.atlas_zone(123_456).unwrap().is_none());
}

#[test]
fn the_atlas_shows_blizzards_own_dungeons_in_their_zones() {
    let mock = Arc::new(MockClient::new());
    mock.route(capital_sources::blizzard::TOKEN_URL, 200, include_str!("../../../fixtures/blizzard/token.json"));
    let api = "https://eu.api.blizzard.com/data/wow";
    mock.route(&format!("{api}/journal-expansion/index"), 200, r#"{"tiers":[{"name":"Classic","id":68}]}"#);
    mock.route(&format!("{api}/journal-expansion/68"), 200, r#"{"id":68,"dungeons":[{"name":"Deadmines","id":63}],"raids":[{"name":"Molten Core","id":741}]}"#);
    // Synthetic texts; the shapes are the API's.
    mock.route(&format!("{api}/journal-instance/63?locale=it_IT"), 200, r#"{"id":63,"name":"Miniere della Morte","description":"Descrizione di Blizzard.","location":{"name":"Marche Occidentali","id":40},"minimum_level":10,"category":{"type":"DUNGEON"}}"#);
    mock.route(&format!("{api}/journal-instance/63?locale=en_US"), 200, r#"{"id":63,"name":"Deadmines","description":"Blizzard's description.","location":{"name":"Westfall","id":40},"minimum_level":10,"category":{"type":"DUNGEON"}}"#);
    mock.route(&format!("{api}/journal-instance/741"), 200, r#"{"id":741,"name":"Nucleo Fuso","description":"Un'altra.","location":{"name":"Blackrock Mountain","id":25},"minimum_level":60,"category":{"type":"RAID"}}"#);
    mock.route(&format!("{api}/media/journal-instance/63"), 200, r#"{"assets":[{"key":"tile","value":"https://render.worldofwarcraft.com/eu/zones/deadmines-small.jpg"}]}"#);
    mock.route(&format!("{api}/media/journal-instance/741"), 200, r#"{"assets":[{"key":"tile","value":"https://evil.test/x.jpg"}]}"#);
    let e = engine_with(mock.clone());
    let mut s = e.settings().unwrap();
    s.language = "it".into();
    e.save_settings(&s).unwrap();
    let creds = Credentials { client_id: "abc".into(), client_secret: "def".into() };
    assert!(e.atlas().unwrap().instances.is_empty(), "nothing before the guide is fetched");
    assert_eq!(e.refresh_journal_if_due(Region::Eu, &creds, NOW, false).unwrap(), Some(2));
    assert_eq!(e.refresh_journal_if_due(Region::Eu, &creds, NOW + 3_600, false).unwrap(), None, "once a month");
    let a = e.atlas().unwrap();
    assert_eq!(a.instances.len(), 2);
    let dm = &a.instances[0];
    assert_eq!((dm.name.as_str(), dm.zone, dm.raid, dm.forever), ("Miniere della Morte", Some(1436), false, true));
    assert_eq!(dm.tile.as_deref(), Some("https://render.worldofwarcraft.com/eu/zones/deadmines-small.jpg"));
    let mc = &a.instances[1];
    assert!(mc.raid && mc.zone.is_none() && mc.tile.is_none(), "a place that is no zone of the Atlas, and a picture from elsewhere, are left out");
    let westfall = a.continents.iter().flat_map(|c| c.zones.iter()).find(|z| z.map_id == 1436).unwrap();
    assert_eq!(westfall.instances, 1);
    let zone = e.atlas_zone(1436).unwrap().unwrap();
    assert_eq!(zone.instances[0].description, "Descrizione di Blizzard.");
    // In another language, the guide is asked again.
    let mut s = e.settings().unwrap();
    s.language = "en".into();
    e.save_settings(&s).unwrap();
    assert_eq!(e.refresh_journal_if_due(Region::Eu, &creds, NOW + 7_200, false).unwrap(), Some(2));
}

#[test]
fn a_recipes_results_set_what_was_expected_beside_what_it_made() {
    let (e, _) = demo();
    let recipe = capital_core::recipe::Recipe {
        spell_id: 7_001,
        name: "Test Tonic".into(),
        profession: "alchemy".into(),
        product_id: 900_101,
        yield_min: 1,
        yield_max: 1,
        reagents: vec![capital_core::recipe::Reagent { item_id: 900_102, quantity: 2 }],
        recipe_item_id: None,
        taught_by: vec![],
        skill_required: None,
        cooldown_secs: None,
        aliases: vec![],
    };
    let mut entries = vec![capital_core::ledger::LedgerEntry {
        id: "buy".into(),
        at: NOW - 3_000,
        character_id: "c".into(),
        kind: EntryKind::Purchase,
        item_id: Some(900_102),
        item_name: "Herb".into(),
        quantity: 20,
        amount: -200_000,
        fee: 0,
        counterparty: None,
        note: None,
    }];
    // Ten tonics from twenty herbs bought at 1 g each.
    entries.extend(capital_core::ledger::craft_entries("c", NOW - 2_000, NOW - 1_900, &recipe, 10, |_| "Tonic".into()));
    entries.push(capital_core::ledger::LedgerEntry {
        id: "sale".into(),
        at: NOW - 1_000,
        character_id: "c".into(),
        kind: EntryKind::Sale,
        item_id: Some(900_101),
        item_name: "Tonic".into(),
        quantity: 4,
        amount: 120_000,
        fee: 6_000,
        counterparty: None,
        note: None,
    });
    e.db().upsert_ledger(&entries).unwrap();
    let expectation = crate::import::CraftExpectation {
        market: "eu/normal/alliance".into(),
        product_id: 900_101,
        recipe: "Test Tonic".into(),
        expected_yield: 1.0,
        cost: 20_000,
        revenue_net: 35_000,
        profit: 15_000,
        complete: true,
    };
    let batch = capital_core::ledger::craft_batch("c", 7_001, NOW - 2_000);
    e.db().upsert_craft_expectation(&batch, 7_001, "c", NOW - 2_000, 10, &serde_json::to_string(&expectation).unwrap()).unwrap();

    let rows = e.craft_results(NOW - 86_400, NOW).unwrap();
    assert_eq!(rows.len(), 1);
    let r = &rows[0];
    assert_eq!((r.spell_id, r.crafts, r.units_made, r.units_sold), (7_001, 10, 10, 4));
    assert_eq!((r.cost, r.own_reagent_units), (200_000, 0));
    // Four sold for 12 g net: 3 g each against 3.5 g expected; their cost 8 g.
    assert_eq!((r.revenue, r.cost_of_sold, r.realized), (120_000, 80_000, 40_000));
    assert_eq!((r.realized_net_per_unit, r.expected_net_per_unit), (Some(30_000), Some(35_000)));
    assert_eq!(r.expected_profit_of_sold, Some(60_000));
    assert_eq!(r.expected_cost, Some(200_000));
}

#[test]
fn a_recipe_on_sale_is_valued_as_an_investment() {
    use capital_core::recipe::{Reagent, Recipe};
    let (e, market) = demo();
    let mut r = Recipe {
        spell_id: 555_010,
        // A craft the demo's alchemist does not know (a known one would be
        // merged with it as the same recipe).
        name: "Alchemical Starsilk (test)".into(),
        profession: "alchemy".into(),
        product_id: 900_009,
        yield_min: 1,
        yield_max: 1,
        reagents: vec![Reagent { item_id: 900_008, quantity: 4 }],
        recipe_item_id: Some(900_010), // an item the demo market sells, standing in for the recipe
        taught_by: vec![],
        skill_required: Some(200),
        cooldown_secs: None,
        aliases: vec![],
    };
    e.db().upsert_recipes("umbral", &[r.clone()], NOW).unwrap();
    let offers = e.recipe_offers(&market).unwrap();
    let o = offers.iter().find(|o| o.item_id == 900_010).expect("the recipe on sale");
    // The demo's alchemist (skill 210) can learn it; one craft earns what
    // the Crafting Lab says, and it pays back in price / profit crafts.
    assert_eq!(o.learners, vec!["Liraen (demo)".to_string()]);
    // Valued as the addon's recipe tooltip values it (the same evaluation).
    let payload = e.addon_payload(&market, None, &[], NOW).unwrap();
    let tooltip = payload.recipe_items.iter().find(|l| l.item_id == 900_010).unwrap();
    assert_eq!(o.profit, tooltip.profit);
    assert!(o.profit.unwrap() > 0, "{:?}", o.profit);
    let crafts = (o.price as f64 / o.profit.unwrap() as f64).ceil() as u32;
    assert_eq!(o.crafts_to_pay_back, Some(crafts));
    let days = crafts as f64 / (o.sold_per_day.unwrap() * capital_engine_share());
    assert!((o.days_to_pay_back.unwrap() - days).abs() < 1e-9);
    assert_eq!(o.verdict, if days <= 7.0 { "good" } else if days <= 30.0 { "slow" } else { "bad" });
    // The days follow the market share of the settings, as the plan does:
    // a quarter of the sales pays back in two fifths of the days.
    let mut settings = e.settings().unwrap();
    settings.market_share = 0.25;
    e.save_settings(&settings).unwrap();
    let quarter = e.recipe_offers(&market).unwrap().into_iter().find(|o| o.item_id == 900_010).unwrap();
    assert!((quarter.days_to_pay_back.unwrap() - crafts as f64 / (o.sold_per_day.unwrap() * 0.25)).abs() < 1e-9);
    settings.market_share = 0.10;
    e.save_settings(&settings).unwrap();

    // At skill 250 nobody can learn it yet: listed for later.
    r.skill_required = Some(250);
    e.db().upsert_recipes("umbral", &[r], NOW).unwrap();
    let o = e.recipe_offers(&market).unwrap().into_iter().find(|o| o.item_id == 900_010).unwrap();
    assert!(o.learners.is_empty());
    assert_eq!(o.later, vec!["Liraen (demo)".to_string()]);
}

fn capital_engine_share() -> f64 {
    crate::recipe_offers::SHARE
}

#[test]
fn what_you_hold_spiking_or_running_short_is_said() {
    // The demo character holds 64 Moonpetal. An hour later it is worth
    // twice its usual price and only 15 are on sale.
    let (e, m) = demo();
    no_path_left(&e);
    let petal = 900_001;
    let mut snap = e.db().latest_snapshot(&m).unwrap().unwrap();
    snap.taken_at += 3_600;
    let now = snap.taken_at;
    let before = e.alerts(&m, now).unwrap();
    assert!(!before.iter().any(|a| a.item_id == Some(petal) && matches!(a.kind, AlertKind::PriceSpike | AlertKind::SupplyDrop)));
    for q in snap.quotes.iter_mut().filter(|q| q.item_id == petal) {
        q.market_value *= 2;
        q.min_buyout *= 2;
        q.median *= 2;
        q.quantity = 15;
    }
    e.db().insert_snapshot(&snap, now).unwrap();
    let alerts = e.alerts(&m, now).unwrap();
    let spike = alerts.iter().find(|a| a.kind == AlertKind::PriceSpike && a.item_id == Some(petal)).expect("a price spike");
    assert!(spike.detail.contains("64"), "{}", spike.detail);
    assert!(spike.price.unwrap() as f64 >= spike.reference.unwrap() as f64 * SPIKE_RATIO);
    assert!(alerts.iter().any(|a| a.kind == AlertKind::SupplyDrop && a.item_id == Some(petal)), "supply fell to 15");

    // The market value drawn up by a few dear auctions while the first one
    // still asks the usual price: nobody would pay the spike, no alert.
    let mut s = snap.clone();
    s.taken_at = now + 30;
    for q in s.quotes.iter_mut().filter(|q| q.item_id == petal) {
        q.min_buyout /= 2;
    }
    e.db().insert_snapshot(&s, s.taken_at).unwrap();
    let alerts = e.alerts(&m, s.taken_at).unwrap();
    assert!(!alerts.iter().any(|a| a.kind == AlertKind::PriceSpike && a.item_id == Some(petal)), "the first auction asks the usual price");

    // The same drop where nobody is seen buying, or with the price sliding
    // under its usual one, is no seller's market: no alert.
    for (sold, price_factor) in [(None, 2), (Some(0.5), 2), (Some(40.0), 0)] {
        let mut s = snap.clone();
        s.taken_at = now + 60;
        for q in s.quotes.iter_mut().filter(|q| q.item_id == petal) {
            q.sold_per_day = sold;
            if price_factor == 0 {
                q.market_value /= 4;
                q.min_buyout /= 4;
            }
        }
        e.db().insert_snapshot(&s, s.taken_at).unwrap();
        let alerts = e.alerts(&m, s.taken_at).unwrap();
        assert!(!alerts.iter().any(|a| a.kind == AlertKind::SupplyDrop && a.item_id == Some(petal)), "{sold:?} {price_factor}");
    }
}

/// The rules written in both Rust and Lua answer the cases of
/// `fixtures/parity.lua` alike (the addon's side: addon/tests/test_parity.lua).
#[test]
fn the_engine_answers_the_shared_cases_as_the_addon_does() {
    let text = include_str!("../../../fixtures/parity.lua");
    let file = capital_savedvars::lua::parse_file(text).unwrap();
    let parity = file.get("Parity").and_then(|v| v.as_table()).unwrap();
    let cases = |name: &str| parity.get(name).and_then(|v| v.as_table()).unwrap().entries.values().filter_map(|v| v.as_table()).cloned().collect::<Vec<_>>();
    let int = |t: &capital_savedvars::lua::LuaTable, k: &str| t.get(k).and_then(|v| v.as_i64());
    let num = |t: &capital_savedvars::lua::LuaTable, k: &str| t.get(k).and_then(|v| v.as_f64());
    // The hours weighed by the rhythm of the day (the sales a day of a
    // part of a day).
    let rhythm = cases("rhythm_hours");
    assert!(rhythm.len() >= 5);
    for c in &rhythm {
        let hours = capital_core::velocity::rhythm_share(int(c, "from").unwrap(), int(c, "to").unwrap()) * 24.0;
        assert!((hours - num(c, "hours").unwrap()).abs() < 1e-9, "{c:?}: {hours}");
    }
    // Sales a day observed first: the player's own week a floor.
    let own = cases("own_floor");
    assert!(own.len() >= 6);
    for c in &own {
        let (out, raised) = capital_core::velocity::own_floor(num(c, "sold"), int(c, "units").unwrap() as u64);
        assert_eq!(raised, c.get("raised").and_then(|v| v.as_bool()).unwrap(), "{c:?}");
        match (out, num(c, "out")) {
            (Some(a), Some(b)) => assert!((a - b).abs() < 1e-9, "{c:?}: {a}"),
            (a, b) => assert_eq!(a, b, "{c:?}"),
        }
    }
    // What the player sells on a selling day, and the room it makes.
    let pace = cases("own_pace");
    assert!(pace.len() >= 5);
    for c in &pace {
        let days: Vec<u64> = c.get("days").and_then(|v| v.as_table()).unwrap().entries.values().filter_map(|v| v.as_i64()).map(|n| n as u64).collect();
        assert_eq!(capital_core::velocity::own_pace(&days), num(c, "out"), "{c:?}");
    }
    let paces = cases("pace_at");
    assert!(paces.len() >= 9);
    for c in &paces {
        let hour = |h: f64| (h * 3_600.0) as i64;
        let now = 1_797_465_600 + hour(num(c, "now").unwrap());
        let sales: Vec<(i64, u64)> = c
            .get("sales")
            .and_then(|v| v.as_table())
            .unwrap()
            .entries
            .values()
            .map(|s| {
                let pair: Vec<f64> = s.as_table().unwrap().entries.values().filter_map(|v| v.as_f64()).collect();
                (now - hour(pair[0]), pair[1] as u64)
            })
            .collect();
        let region = c.get("region").and_then(|v| v.as_str()).unwrap().parse().unwrap();
        assert_eq!(capital_core::velocity::own_pace_at(&sales, now, region), num(c, "out"), "{c:?}");
    }
    let room = cases("day_room");
    assert!(room.len() >= 5);
    for c in &room {
        let got = capital_core::velocity::day_room(num(c, "sold").unwrap(), num(c, "share").unwrap(), num(c, "pace"));
        assert!((got - num(c, "out").unwrap()).abs() < 1e-9, "{c:?}: {got}");
    }
    let ceiling = cases("ceiling");
    assert!(ceiling.len() >= 5);
    for c in &ceiling {
        assert_eq!(capital_core::pricing::held_to_usual(int(c, "ask").unwrap(), int(c, "usual").unwrap()), int(c, "held").unwrap(), "{c:?}");
    }
    // What the next raid nights take.
    let nights = cases("raid_nights");
    assert!(nights.len() >= 4);
    for c in &nights {
        assert_eq!(crate::raid_night::nights_need(num(c, "per").unwrap()) as i64, int(c, "need").unwrap(), "{c:?}");
    }
    // Never following a dump down.
    let dips = cases("dip");
    assert!(dips.len() >= 10);
    for c in &dips {
        assert_eq!(capital_core::dip::hold_price(int(c, "first").unwrap(), int(c, "usual").unwrap(), int(c, "expired").unwrap() as u32), int(c, "hold"), "{c:?}");
    }
    // What the units cost, and the whole rule of a held price.
    let evens = cases("break_even");
    assert!(evens.len() >= 5);
    for c in &evens {
        assert_eq!(Some(capital_core::dip::break_even(int(c, "cost").unwrap(), c.get("cut").and_then(|v| v.as_f64()).unwrap())), int(c, "even"), "{c:?}");
    }
    // How long a bargain stays.
    let stays = cases("still_there");
    assert!(stays.len() >= 8);
    for c in &stays {
        let there = capital_core::trading::still_there(num(c, "hours").unwrap(), int(c, "days").unwrap() as u8);
        assert_eq!((there * 1000.0).round() as i64, int(c, "there").unwrap(), "{c:?}");
    }
    // The price expected in three days, for the bargains' order.
    let later = cases("in_three_days");
    assert!(later.len() >= 10);
    for c in &later {
        let price = capital_core::pricing::toward_usual(int(c, "today").unwrap(), int(c, "usual").unwrap(), capital_core::pricing::COMEBACK_DAYS, None);
        assert_eq!(price, int(c, "price").unwrap(), "{c:?}");
    }
    // What a bargain is worth to a purse.
    let worths = cases("purse_worth");
    assert!(worths.len() >= 7);
    for c in &worths {
        let w = capital_core::trading::purse_worth(int(c, "gain").unwrap(), int(c, "cost").unwrap(), int(c, "purse").unwrap());
        assert_eq!((w * 10_000.0).round() as i64, int(c, "worth").unwrap(), "{c:?}");
    }
    let holds = cases("hold");
    assert!(holds.len() >= 12);
    for c in &holds {
        use capital_core::dip::HeldBy;
        let held = capital_core::dip::hold(int(c, "first").unwrap(), int(c, "usual").unwrap(), int(c, "even"), int(c, "expired").unwrap() as u32);
        let by = match held.map(|h| h.1) {
            Some(HeldBy::Dip) => Some("dip"),
            Some(HeldBy::Cost) => Some("cost"),
            None => None,
        };
        assert_eq!((held.map(|h| h.0), by), (int(c, "hold"), c.get("by").and_then(|v| v.as_str())), "{c:?}");
    }
    // The first real price of a book, the bait skipped.
    let firsts = cases("first_price");
    assert!(firsts.len() >= 10);
    for c in &firsts {
        let levels = c.get("levels").and_then(|v| v.as_table()).unwrap();
        let depth: Vec<capital_core::auctions::PriceLevel> = (1..=levels.len() as i64)
            .filter_map(|i| {
                let l = levels.get_index(i)?.as_table()?;
                Some(capital_core::auctions::PriceLevel { price: l.get_index(1)?.as_i64()?, quantity: l.get_index(2)?.as_i64()? as u64 })
            })
            .collect();
        let value = capital_core::auctions::market_value(&depth);
        let quote = capital_core::auctions::PriceQuote {
            item_id: 1,
            variant: String::new(),
            min_buyout: depth[0].price,
            market_value: value,
            median: value,
            quantity: int(c, "total").unwrap() as u64,
            auctions: depth.len() as u32,
            sold_per_day: num(c, "sold"),
            change_24h: None,
            sale_rate: None,
            avg_sale: None,
            depth,
        };
        assert_eq!(capital_core::pricing::first_price(&quote), int(c, "first").unwrap(), "{c:?}");
    }
    let levels = cases("dip_level");
    assert!(levels.len() >= 7);
    for c in &levels {
        let days = c.get("days").and_then(|v| v.as_table()).unwrap();
        let days: Vec<i64> = (1..=days.len() as i64).filter_map(|i| days.get_index(i)?.as_i64()).collect();
        assert_eq!(Some(capital_core::dip::settled(&days, int(c, "usual").unwrap())), c.get("level").and_then(|v| v.as_bool()), "{c:?}");
    }
    let tries = cases("dip_tries");
    assert!(tries.len() >= 10);
    for c in &tries {
        let now = 1_797_465_600;
        let spans = c.get("spans").and_then(|v| v.as_table()).unwrap();
        let spans: Vec<(i64, i64)> = (1..=spans.len() as i64)
            .filter_map(|i| {
                let s = spans.get_index(i)?.as_table()?;
                Some((now - s.get_index(1)?.as_i64()? * 3_600, now - s.get_index(2)?.as_i64()? * 3_600))
            })
            .collect();
        assert_eq!(i64::from(capital_core::dip::tries(&spans, int(c, "sold").map(|h| now - h * 3_600), now)), int(c, "n").unwrap(), "{c:?}");
    }
    // A market reset: the rule and its line.
    use capital_core::anomaly::{own_sales_text, reset, Seen};
    let reset_cases = cases("reset");
    assert!(reset_cases.len() >= 20);
    for c in &reset_cases {
        let levels: Vec<capital_core::auctions::PriceLevel> = c
            .get("levels")
            .and_then(|v| v.as_table())
            .map(|t| {
                (1..=t.len() as i64)
                    .filter_map(|i| {
                        let l = t.get_index(i)?.as_table()?;
                        Some(capital_core::auctions::PriceLevel { price: l.get_index(1)?.as_i64()?, quantity: l.get_index(2)?.as_i64()? as u64 })
                    })
                    .collect()
            })
            .unwrap();
        let seen = Seen {
            now: int(c, "now").unwrap(),
            normal_at: int(c, "normal"),
            since: int(c, "since"),
            sold: int(c, "sold").unwrap_or(0) as u64,
            secs: int(c, "secs").unwrap_or(0),
        };
        let moved = c.get("moved").and_then(|v| v.as_bool()).unwrap_or(false);
        let commodity = c.get("commodity").and_then(|v| v.as_bool());
        let got = reset(int(c, "usual"), moved, &levels, int(c, "total").unwrap() as u64, commodity, &seen);
        match (got, c.get("state").and_then(|v| v.as_str())) {
            (None, None) => {}
            (Some(r), Some(state)) => {
                assert_eq!((r.state.as_str(), r.wall, r.units as i64, r.since, r.cap as i64), (state, int(c, "wall").unwrap(), int(c, "units").unwrap(), int(c, "from").unwrap(), int(c, "cap").unwrap()), "{c:?}");
                assert!((r.per_day - num(c, "per_day").unwrap()).abs() < 1e-9, "{c:?}: {}", r.per_day);
                for lang in ["it", "en"] {
                    assert_eq!(capital_core::anomaly::text(lang, &r), c.get(lang).and_then(|v| v.as_str()).unwrap(), "{c:?}");
                }
            }
            (got, want) => panic!("{c:?}: {got:?}, not {want:?}"),
        }
    }
    for c in &cases("reset_own") {
        for lang in ["it", "en"] {
            assert_eq!(own_sales_text(lang, int(c, "units").unwrap() as u64, int(c, "net").unwrap()), c.get(lang).and_then(|v| v.as_str()).unwrap(), "{c:?}");
        }
    }
    let payback_cases = cases("payback");
    assert!(payback_cases.len() >= 10);
    for c in &payback_cases {
        let cd = c.get("cd").and_then(|v| v.as_bool()).unwrap_or(false);
        let (crafts, days, level) = crate::recipe_offers::payback(int(c, "price"), int(c, "profit"), num(c, "sold"), cd);
        assert_eq!(crafts.map(i64::from), int(c, "crafts"), "crafts of {c:?}");
        match (days, num(c, "days")) {
            (Some(a), Some(b)) => assert!((a - b).abs() < 1e-9, "days of {c:?}: {a}"),
            (a, b) => assert_eq!(a.is_some(), b.is_some(), "days of {c:?}: {a:?}"),
        }
        assert_eq!(level, c.get("level").and_then(|v| v.as_str()).unwrap(), "verdict of {c:?}");
    }
    // Today's head line.
    let headline_cases = cases("headline");
    assert!(headline_cases.len() >= 4);
    for c in &headline_cases {
        let o = capital_core::outcome::Outcome { p10: int(c, "p10"), p50: int(c, "p50"), p90: int(c, "p90"), mean: int(c, "mean").unwrap_or(0), ..Default::default() };
        for lang in ["it", "en"] {
            let lines = int(c, "lines").unwrap_or(1) as usize;
            assert_eq!(crate::today::headline_in(lang, &o, lines), c.get(lang).and_then(|v| v.as_str()).unwrap(), "{c:?}");
        }
    }
    // The hours a player lists at.
    let hour_cases = cases("hours");
    assert!(hour_cases.len() >= 8);
    let ints = |t: &capital_savedvars::lua::LuaTable, k: &str| -> Option<Vec<i64>> {
        let l = t.get(k)?.as_table()?;
        Some((1..=l.len() as i64).filter_map(|i| l.get_index(i).and_then(|v| v.as_i64())).collect())
    };
    for c in &hour_cases {
        let n = int(c, "n").unwrap() as u32;
        if let Some(want) = ints(c, "regional") {
            let got: Vec<i64> = capital_core::duration::regional_session_hours(c.get("region").and_then(|v| v.as_str()).unwrap_or(""), n).into_iter().map(i64::from).collect();
            assert_eq!(got, want, "{c:?}");
        }
        if let Some(days) = ints(c, "days") {
            let days: Vec<u32> = days.into_iter().map(|d| d as u32).collect();
            let got = capital_core::duration::measured_session_hours(&days, n).map(|v| v.into_iter().map(i64::from).collect::<Vec<_>>());
            assert_eq!(got, ints(c, "hours"), "{c:?}");
        }
    }
    // The length of an auction.
    use capital_core::duration::{pick_duration, session_hours, LotToSell, FACTION_RATES, NEUTRAL_RATES};
    let duration_cases = cases("duration");
    assert!(duration_cases.len() >= 8);
    let list = |t: &capital_savedvars::lua::LuaTable, k: &str| -> Vec<f64> { (1..=3).map(|i| t.get(k).and_then(|v| v.as_table()).and_then(|l| l.get_index(i)).and_then(|v| v.as_f64()).unwrap()).collect() };
    for c in &duration_cases {
        let sessions = session_hours(int(c, "sessions").unwrap() as u32);
        let neutral = c.get("neutral").and_then(|v| v.as_bool()).unwrap();
        let lot = LotToSell {
            margin: num(c, "margin").unwrap(),
            vendor: num(c, "vendor").unwrap(),
            rates: if neutral { NEUTRAL_RATES } else { FACTION_RATES },
            quantity: int(c, "qty").unwrap() as u64,
            ahead: num(c, "ahead").unwrap(),
            above: num(c, "above").unwrap(),
            sold_per_day: num(c, "sold").unwrap(),
            sessions: &sessions,
            now_hour: int(c, "hour").unwrap() as u32,
            correction: num(c, "correction").unwrap(),
        };
        let a = pick_duration(&lot);
        assert_eq!(i64::from(a.best), int(c, "best").unwrap(), "{c:?}");
        assert_eq!(a.reason.as_str(), c.get("reason").and_then(|v| v.as_str()).unwrap(), "{c:?}");
        let (p, net) = (list(c, "p"), list(c, "net"));
        for k in 0..3 {
            assert!((a.per_duration[k].p_first - p[k]).abs() < 1e-6, "{c:?}");
            assert!((a.per_duration[k].net_per_unit - net[k]).abs() < 1e-3, "{c:?}");
        }
    }
    // A lot's chance within a day, and the hours it takes.
    let lots = cases("lot_sells");
    assert!(lots.len() >= 8);
    for c in &lots {
        let p = capital_core::liquidity::lot_sells(int(c, "units").unwrap() as u64, num(c, "sold").unwrap());
        assert!((p - num(c, "p").unwrap()).abs() < 1e-4, "{c:?}: {p}");
    }
    let hours = cases("hours_to_sell");
    assert!(hours.len() >= 5);
    for c in &hours {
        let of = |k: &str| num(c, k).unwrap();
        let h = capital_core::liquidity::hours_to_sell(int(c, "units").unwrap() as u64, of("ahead"), of("above"), of("per_hour"), of("d"), of("p"));
        match (h, num(c, "hours")) {
            (Some(h), Some(want)) => assert!((h - want).abs() < 0.01, "{c:?}: {h}"),
            (h, want) => assert_eq!(h, want, "{c:?}"),
        }
    }
    // One craft valued: the one valuation every page shows.
    use capital_core::crafting::{craft_value, ProductPrice, ReagentPrice};
    let craft_cases = cases("craft");
    assert!(craft_cases.len() >= 8);
    for c in &craft_cases {
        let reagents: Vec<ReagentPrice> = c
            .get("r")
            .and_then(|v| v.as_table())
            .map(|l| {
                (1..=l.len() as i64)
                    .filter_map(|i| l.get_index(i).and_then(|v| v.as_table()))
                    .map(|r| ReagentPrice {
                        quantity: int(r, "n").unwrap_or(1) as u64,
                        ask: int(r, "ask"),
                        buy: int(r, "buy"),
                        sell: int(r, "sell"),
                        held: int(r, "held").unwrap_or(0) as u64,
                        make: int(r, "make"),
                    })
                    .collect()
            })
            .unwrap_or_default();
        let v = craft_value(
            &ProductPrice {
                ask: int(c, "ask"),
                sold_per_day: num(c, "sold"),
                cut_bps: int(c, "cut").unwrap() as u32,
                deposits_lost: int(c, "lost").unwrap_or(0),
                merchant: int(c, "vendor"),
                yield_: num(c, "yield").unwrap(),
            },
            &reagents,
        );
        assert_eq!(v.auction, int(c, "auction"), "auction of {c:?}");
        assert_eq!(v.merchant, int(c, "merchant"), "merchant of {c:?}");
        assert_eq!(v.revenue, int(c, "revenue"), "revenue of {c:?}");
        assert_eq!(v.outlet.map(|o| o.as_str()), c.get("outlet").and_then(|o| o.as_str()), "outlet of {c:?}");
        assert_eq!(v.cost, int(c, "cost"), "cost of {c:?}");
        assert_eq!(v.profit, int(c, "profit"), "profit of {c:?}");
        let basis: Vec<&str> = v.reagents.iter().filter_map(|r| r.basis.map(|b| b.as_str())).collect();
        let want: Vec<&str> = c.get("basis").and_then(|v| v.as_table()).map(|l| (1..=l.len() as i64).filter_map(|i| l.get_index(i).and_then(|v| v.as_str())).collect()).unwrap_or_default();
        assert_eq!(basis, want, "bases of {c:?}");
        if let Some(held) = ints(c, "held") {
            assert_eq!(v.reagents.iter().map(|r| r.held as i64).collect::<Vec<_>>(), held, "held of {c:?}");
        }
    }
    // The profit shown: the product halfway to its usual price when lower.
    let shown_cases = cases("craft_shown");
    assert!(shown_cases.len() >= 9);
    for c in &shown_cases {
        let reagents: Vec<ReagentPrice> = c.get("r").and_then(|v| v.as_table()).and_then(|l| l.get_index(1)).and_then(|v| v.as_table()).map(|r| ReagentPrice { quantity: int(r, "n").unwrap_or(1) as u64, ask: int(r, "ask"), ..Default::default() }).into_iter().collect();
        let product = ProductPrice { ask: int(c, "ask"), sold_per_day: num(c, "sold"), cut_bps: int(c, "cut").unwrap() as u32, deposits_lost: int(c, "lost").unwrap_or(0), merchant: int(c, "vendor"), yield_: num(c, "yield").unwrap() };
        let v = capital_core::crafting::craft_value_with(&product, &reagents, int(c, "de"));
        assert_eq!(v.profit, int(c, "today"), "today's profit of {c:?}");
        let shown = capital_core::crafting::shown_profit(&product, int(c, "de"), int(c, "usual"), &v);
        assert_eq!(shown.map(|s| s.profit), int(c, "profit"), "shown profit of {c:?}");
        assert_eq!(shown.is_some_and(|s| s.only_today), c.get("only").and_then(|v| v.as_bool()).unwrap_or(false), "only today of {c:?}");
        assert_eq!(shown.is_some_and(|s| s.usual), int(c, "profit") != int(c, "today"), "the halfway price counted in {c:?}");
    }
    // Disenchanting: the rules, the one valuation, the essences.
    use capital_core::disenchant::{conversion, disenchant_value, essence_buy, essence_each, essence_held, essence_value, purchase, required_skill, result_unit, yields, Conversion, EssenceBuy, Gear, Yield, YieldPrice};
    use capital_core::item::Quality;
    let rule_cases = cases("disenchant_rules");
    assert!(rule_cases.len() >= 37);
    let list = |t: &capital_savedvars::lua::LuaTable, k: &str| -> Vec<capital_savedvars::lua::LuaTable> {
        t.get(k).and_then(|v| v.as_table()).map(|l| (1..=l.len() as i64).filter_map(|i| l.get_index(i).and_then(|v| v.as_table()).cloned()).collect()).unwrap_or_default()
    };
    for c in &rule_cases {
        let ilvl = int(c, "ilvl").unwrap() as u32;
        let gear = if c.get("gear").and_then(|v| v.as_str()) == Some("weapon") { Gear::Weapon } else { Gear::Armor };
        let got = Quality::from_index(int(c, "q").unwrap() as u8).map_or(&[][..], |q| yields(q, gear, ilvl));
        assert_eq!(i64::from(required_skill(ilvl)), int(c, "skill").unwrap(), "skill of {c:?}");
        let want: Vec<Yield> = list(c, "r")
            .iter()
            .map(|y| Yield {
                item_id: y.get_index(1).and_then(|v| v.as_i64()).unwrap() as u32,
                chance: y.get_index(2).and_then(|v| v.as_f64()).unwrap(),
                min: y.get_index(3).and_then(|v| v.as_i64()).unwrap() as u32,
                max: y.get_index(4).and_then(|v| v.as_i64()).unwrap() as u32,
            })
            .collect();
        assert_eq!(got.len(), want.len(), "results of {c:?}");
        for (g, w) in got.iter().zip(&want) {
            assert!(g.item_id == w.item_id && (g.chance - w.chance).abs() < 1e-12 && g.min == w.min && g.max == w.max, "{g:?} of {c:?}");
        }
    }
    let value_cases = cases("disenchant");
    assert!(value_cases.len() >= 10);
    for c in &value_cases {
        let results = list(c, "r");
        let rules: Vec<Yield> = results
            .iter()
            .map(|y| Yield { item_id: int(y, "i").unwrap_or(0) as u32, chance: num(y, "p").unwrap(), min: int(y, "min").unwrap() as u32, max: int(y, "max").unwrap() as u32 })
            .collect();
        let prices: Vec<YieldPrice> = results.iter().map(|y| YieldPrice { ask: int(y, "ask"), merchant: int(y, "vendor"), other_ask: int(y, "oa"), other_merchant: int(y, "ov") }).collect();
        let item = ProductPrice {
            ask: int(c, "ask"),
            sold_per_day: num(c, "sold"),
            cut_bps: int(c, "cut").unwrap() as u32,
            deposits_lost: int(c, "lost").unwrap_or(0),
            merchant: int(c, "vendor"),
            yield_: 1.0,
        };
        let v = disenchant_value(&item, &rules, &prices);
        assert_eq!(v.expected, int(c, "de"), "value of {c:?}");
        assert_eq!(v.auction, int(c, "auction"), "auction of {c:?}");
        assert_eq!(v.merchant, int(c, "merchant"), "merchant of {c:?}");
        assert_eq!(v.best.as_str(), c.get("best").and_then(|b| b.as_str()).unwrap(), "best of {c:?}");
        let units = c.get("units").and_then(|v| v.as_table()).unwrap();
        for (k, y) in v.yields.iter().enumerate() {
            assert_eq!(y.unit, units.get_index(k as i64 + 1).and_then(|v| v.as_i64()), "unit {k} of {c:?}");
        }
        let bought = int(c, "price").and_then(|p| purchase(v.expected, p));
        assert_eq!(bought.map(|b| b.profit), int(c, "profit"), "profit of {c:?}");
        match (bought, num(c, "roi")) {
            (Some(b), Some(r)) => assert!((b.roi - r).abs() < 1e-9, "roi of {c:?}: {}", b.roi),
            (b, r) => assert_eq!(b.is_some(), r.is_some(), "roi of {c:?}"),
        }
    }
    let essence_cases = cases("essence");
    assert!(essence_cases.len() >= 5);
    for c in &essence_cases {
        let cut = int(c, "cut").unwrap() as u32;
        let got = conversion(result_unit(int(c, "la"), int(c, "lv"), cut), result_unit(int(c, "ga"), int(c, "gv"), cut));
        assert_eq!(got.map(|(w, _)| w.as_str()), c.get("way").and_then(|v| v.as_str()), "way of {c:?}");
        assert_eq!(got.map(|(_, g)| g), int(c, "gain"), "gain of {c:?}");
    }
    // An essence's value counting what converting it fetches, and buying
    // one by way of the other one of its tier.
    let flag = |c: &capital_savedvars::lua::LuaTable, k: &str| c.get(k).and_then(|v| v.as_bool()).unwrap_or(false);
    let value_cases = cases("essence_value");
    assert!(value_cases.len() >= 8);
    for c in &value_cases {
        let cut = int(c, "cut").unwrap() as u32;
        let got = essence_value(result_unit(int(c, "a"), int(c, "v"), cut), result_unit(int(c, "oa"), int(c, "ov"), cut), flag(c, "greater"));
        assert_eq!(got, int(c, "value"), "value of {c:?}");
    }
    let buy_cases = cases("essence_buy");
    assert!(buy_cases.len() >= 10);
    for c in &buy_cases {
        let got = essence_buy(int(c, "n").unwrap() as u64, flag(c, "greater"), int(c, "own"), int(c, "other"), int(c, "spare"));
        let want = int(c, "units").map(|u| (u as u64, int(c, "extra").unwrap() as u64, int(c, "worth").unwrap()));
        assert_eq!(got, want, "essence purchase of {c:?}");
    }
    let held_cases = cases("essence_held");
    assert!(held_cases.len() >= 8);
    for c in &held_cases {
        let got = essence_held(int(c, "n").unwrap() as u64, flag(c, "greater"), int(c, "held").unwrap() as u64, int(c, "sells"), int(c, "costs"), int(c, "left"), || flag(c, "buys"));
        let want = int(c, "units").map(|u| (u as u64, int(c, "made").unwrap() as u64, int(c, "covers").unwrap() as u64));
        assert_eq!(got.map(|h| (h.units, h.made, h.covers)), want, "essences held for {c:?}");
    }
    let each_cases = cases("essence_each");
    assert!(each_cases.len() >= 5);
    for c in &each_cases {
        let way = if c.get("way").and_then(|v| v.as_str()) == Some("join") { Conversion::Join } else { Conversion::Split };
        let units = int(c, "n").unwrap() as u64;
        let b = EssenceBuy { way, item_id: 0, units, wanted: int(c, "wanted").unwrap() as u64, extra: 0, cost: int(c, "cost").unwrap(), worth: 0, direct: int(c, "direct") };
        assert_eq!(essence_each(&b), (int(c, "each").unwrap(), int(c, "own")), "a unit's price of {c:?}");
    }
    // Buying from a merchant to sell at auction: a unit's price, net and
    // profit.
    let resale_cases = cases("resale");
    assert!(resale_cases.len() >= 5);
    for c in &resale_cases {
        let u = capital_core::merchant::resale_unit(int(c, "price").unwrap(), int(c, "stack").unwrap() as u32, int(c, "sell_unit").unwrap(), int(c, "cut_bps").unwrap() as u32, int(c, "deposit_loss").unwrap());
        let want = c.get("expect").and_then(|v| v.as_table()).unwrap();
        assert_eq!((Some(u.buy_unit), Some(u.net_unit), Some(u.profit_unit)), (int(want, "buy_unit"), int(want, "net_unit"), int(want, "profit_unit")), "{c:?}");
    }
    // The minutes of an action and the chance of an unknown sale: the addon's.
    let minutes = parity.get("action_minutes").and_then(|v| v.as_table()).unwrap();
    for (k, m) in crate::today::ACTION_MINUTES {
        assert_eq!(num(minutes, k), Some(m), "action minutes {k}");
    }
    assert_eq!((num(minutes, "unknown_sale"), num(minutes, "horizon")), (Some(crate::today::UNKNOWN_SALE), Some(capital_core::liquidity::SALE_HORIZON_DAYS)));
    // The chance the units posted sell in time, and the units a buyer
    // takes first.
    {
        use capital_core::liquidity as l;
        let all = parity.get("sale_chance").and_then(|v| v.as_table()).unwrap();
        for (k, v) in [("reach", l::SALE_REACH), ("reach_held", l::SALE_REACH_HELD), ("spread", l::SALE_SPREAD), ("unseen", l::SALE_UNSEEN), ("bargain", l::SALE_BARGAIN)] {
            assert_eq!(num(all, k), Some(v), "{k}");
        }
        let chances = cases("sale_chance");
        assert!(chances.len() >= 11);
        for c in &chances {
            let held = c.get("held").and_then(|v| v.as_bool()).unwrap_or(false);
            let p = l::sale_chance(num(c, "sold").unwrap(), num(c, "units").unwrap(), num(c, "ahead").unwrap_or(0.0), held, num(c, "seen"));
            assert!((p - num(c, "p").unwrap()).abs() < 1e-4, "{c:?}: {p}");
        }
        let fronts = cases("front");
        assert!(fronts.len() >= 5);
        for c in &fronts {
            let levels = c.get("levels").and_then(|v| v.as_table()).unwrap();
            let depth: Vec<capital_core::auctions::PriceLevel> = (1..=levels.len() as i64)
                .map(|k| levels.get_index(k).and_then(|l| l.as_table()).unwrap())
                .map(|l| capital_core::auctions::PriceLevel { price: l.get_index(1).and_then(|v| v.as_i64()).unwrap(), quantity: l.get_index(2).and_then(|v| v.as_i64()).unwrap() as u64 })
                .collect();
            let quote = capital_core::auctions::PriceQuote {
                item_id: 7,
                variant: String::new(),
                min_buyout: depth[0].price,
                market_value: depth[0].price,
                median: depth[0].price,
                quantity: int(c, "total").unwrap() as u64,
                auctions: depth.len() as u32,
                sold_per_day: None,
                change_24h: None,
                sale_rate: None,
                avg_sale: None,
                depth: if c.get("flat").and_then(|v| v.as_bool()).unwrap_or(false) { Vec::new() } else { depth },
            };
            let market = MarketKey::new(Region::Eu, "normal", House::Alliance);
            let snapshot = capital_core::auctions::MarketSnapshot { market, source: SourceKind::Demo, taken_at: NOW, quotes: vec![quote] };
            let book = capital_core::pricing::PriceBook::new(&snapshot, &[], capital_core::fees::FeeSchedule::FACTION);
            assert_eq!(Some(book.front(7, int(c, "price").unwrap())), num(c, "expect"), "{c:?}");
        }
    }
    // One trip to a merchant: the units a resale line may ask for.
    let trips = cases("resale_trip");
    assert!(trips.len() >= 5);
    for c in &trips {
        assert_eq!(Some(capital_core::merchant::trip_units(int(c, "stack").map(|s| s as u32)) as i64), int(c, "expect"), "{c:?}");
    }
    // The units a resale may add behind those on sale at its price.
    let waits = cases("resale_wait");
    assert!(waits.len() >= 5);
    for c in &waits {
        assert_eq!(Some(capital_core::merchant::within_wait(num(c, "sold").unwrap(), int(c, "ahead").unwrap() as u64) as i64), int(c, "expect"), "{c:?}");
    }
    // The most a merchant good is counted on to fetch.
    let markups = cases("resale_markup");
    assert!(markups.len() >= 5);
    for c in &markups {
        assert_eq!(Some(capital_core::merchant::resale_ceiling(int(c, "sell").unwrap(), int(c, "buy_unit").unwrap())), int(c, "expect"), "{c:?}");
    }
    // Buying gear to disenchant: the ceiling, and the items the results'
    // sales allow.
    let de = parity.get("de_deal").and_then(|v| v.as_table()).unwrap();
    let group = |k: &str| -> Vec<capital_savedvars::lua::LuaTable> {
        let l = de.get(k).and_then(|v| v.as_table()).unwrap();
        (1..=l.len() as i64).filter_map(|i| l.get_index(i).and_then(|v| v.as_table()).cloned()).collect()
    };
    let ceilings = group("ceiling");
    assert!(ceilings.len() >= 6);
    for c in &ceilings {
        let got = capital_core::disenchant::deal_ceiling(int(c, "expected"), int(c, "min_profit").unwrap(), num(c, "min_discount").unwrap());
        assert_eq!(got, c.get("expect").and_then(|v| v.as_table()).and_then(|w| int(w, "max_unit")), "{c:?}");
    }
    let caps = group("cap");
    assert!(caps.len() >= 5);
    for c in &caps {
        let lines = list(c, "r");
        let rules: Vec<Yield> = lines.iter().map(|y| Yield { item_id: int(y, "item").unwrap() as u32, chance: num(y, "p").unwrap(), min: int(y, "min").unwrap() as u32, max: int(y, "max").unwrap() as u32 }).collect();
        let sold = |item: u32| lines.iter().find(|y| int(y, "item") == Some(i64::from(item))).and_then(|y| num(y, "sold"));
        let got = capital_core::disenchant::results_cap(&rules, sold, num(c, "share").unwrap());
        assert_eq!(got.map(|n| n as i64), c.get("expect").and_then(|v| v.as_table()).and_then(|w| int(w, "units")), "{c:?}");
    }
    // Deals that make the same dust share its sales.
    let shares = group("share");
    assert!(shares.len() >= 5);
    for c in &shares {
        let deals: Vec<capital_core::disenchant::DisenchantDeal> = list(c, "deals")
            .iter()
            .enumerate()
            .map(|(k, d)| {
                let n = int(d, "n").unwrap() as u64;
                let cost = int(d, "cost").unwrap();
                let expected = int(d, "expected").unwrap();
                let results: Vec<capital_core::disenchant::DealResult> = list(d, "r")
                    .iter()
                    .map(|r| capital_core::disenchant::DealResult { item_id: int(r, "item").unwrap() as u32, name: String::new(), units: num(r, "units").unwrap(), unit: 0, sold_per_day: num(r, "sold").unwrap_or(0.0) })
                    .collect();
                capital_core::disenchant::DisenchantDeal {
                    item_id: k as u32 + 1,
                    name: String::new(),
                    quality: capital_core::item::Quality::Uncommon,
                    item_level: 20,
                    skill: 1,
                    expected,
                    buy_unit: cost / n as i64,
                    max_unit: expected,
                    quantity: n,
                    cost,
                    profit: expected * n as i64 - cost,
                    roi: 0.0,
                    binding: results[0].item_id,
                    results,
                    evidence: String::new(),
                    observed: None,
                }
            })
            .collect();
        let sold: std::collections::HashMap<u32, f64> = deals.iter().flat_map(|d| d.results.iter().map(|r| (r.item_id, r.sold_per_day))).collect();
        let used: std::collections::HashMap<u32, f64> = if c.get("used").is_some() { list(c, "used").iter().map(|u| (int(u, "item").unwrap() as u32, num(u, "units").unwrap())).collect() } else { Default::default() };
        let kept = capital_core::disenchant::share_results(deals, &used, |id| sold.get(&id).copied(), num(c, "share").unwrap());
        let want = c.get("expect").and_then(|v| v.as_table()).unwrap();
        let ints = |k: &str| -> Vec<i64> {
            let l = want.get(k).and_then(|v| v.as_table()).unwrap();
            (1..=l.len() as i64).filter_map(|i| l.get_index(i).and_then(|v| v.as_i64())).collect()
        };
        assert_eq!(kept.iter().map(|d| d.quantity as i64).collect::<Vec<_>>(), ints("n"), "{c:?}");
        assert_eq!(kept.iter().map(|d| d.cost).collect::<Vec<_>>(), ints("cost"), "{c:?}");
    }
    // Crafting to disenchant: the third outlet, and the player's own
    // disenchants beside the estimate.
    let craft_de = parity.get("craft_de").and_then(|v| v.as_table()).unwrap();
    let de_group = |k: &str| -> Vec<capital_savedvars::lua::LuaTable> {
        let l = craft_de.get(k).and_then(|v| v.as_table()).unwrap();
        (1..=l.len() as i64).filter_map(|i| l.get_index(i).and_then(|v| v.as_table()).cloned()).collect()
    };
    let outlets = de_group("outlet");
    assert!(outlets.len() >= 8);
    for c in &outlets {
        let reagents: Vec<ReagentPrice> = list(c, "r")
            .iter()
            .map(|r| ReagentPrice { quantity: int(r, "n").unwrap_or(1) as u64, ask: int(r, "ask"), buy: int(r, "buy"), sell: int(r, "sell"), held: int(r, "held").unwrap_or(0) as u64, make: int(r, "make") })
            .collect();
        let v = capital_core::crafting::craft_value_with(
            &ProductPrice { ask: int(c, "ask"), sold_per_day: num(c, "sold"), cut_bps: int(c, "cut").unwrap() as u32, deposits_lost: int(c, "lost").unwrap_or(0), merchant: int(c, "vendor"), yield_: num(c, "yield").unwrap() },
            &reagents,
            int(c, "de"),
        );
        assert_eq!((v.auction, v.merchant, v.disenchant), (int(c, "auction"), int(c, "merchant"), int(c, "disenchant")), "outlets of {c:?}");
        assert_eq!(v.outlet.map(|o| o.as_str()), c.get("outlet").and_then(|o| o.as_str()), "outlet of {c:?}");
        assert_eq!((v.revenue, v.cost, v.profit), (int(c, "revenue"), int(c, "cost"), int(c, "profit")), "figures of {c:?}");
    }
    let observed = de_group("observed");
    assert!(observed.len() >= 16);
    for c in &observed {
        let cut = int(c, "cut").unwrap() as u32;
        let lines = list(c, "r");
        let band = capital_core::disenchant::ObservedBand { n: int(c, "n").unwrap() as u32, results: lines.iter().map(|r| (int(r, "item").unwrap() as u32, int(r, "units").unwrap() as u64)).collect() };
        let unit = |item: u32| lines.iter().find(|r| int(r, "item") == Some(i64::from(item))).and_then(|r| capital_core::disenchant::result_unit(int(r, "ask"), int(r, "vendor"), cut));
        let own = capital_core::disenchant::observed_value(&band, unit);
        assert_eq!(own, int(c, "own"), "average of {c:?}");
        let quality = match int(c, "q") {
            Some(2) => Some(capital_core::item::Quality::Uncommon),
            Some(3) => Some(capital_core::item::Quality::Rare),
            Some(4) => Some(capital_core::item::Quality::Epic),
            _ => None,
        };
        let gear = if c.get("gear").and_then(|g| g.as_str()) == Some("weapon") { capital_core::disenchant::Gear::Weapon } else { capital_core::disenchant::Gear::Armor };
        let rules = quality.map_or(&[][..], |q| capital_core::disenchant::yields(q, gear, int(c, "ilvl").unwrap_or(0) as u32));
        let dropped = capital_core::disenchant::contradicted(rules, &band);
        assert_eq!(dropped, c.get("dropped").and_then(|d| d.as_bool()).unwrap_or(false), "rules contradicted in {c:?}");
        let (value, n) = capital_core::disenchant::expected_with_observed(int(c, "estimate"), own, band.n, dropped);
        assert_eq!((value, n.map(i64::from)), (int(c, "value"), int(c, "observed")), "value of {c:?}");
    }
}

/// `fixtures/parity.lua`'s `bargain`: the most worth paying for a unit of
/// a bargain, and whether a line earns enough to be offered (History.lua
/// answers the same).
#[test]
fn bargains_earn_their_share_as_in_the_addon() {
    use capital_core::trading::{bargain_ceiling, bargain_worth};
    use capital_savedvars::lua::LuaTable;
    let file = capital_savedvars::lua::parse_file(include_str!("../../../fixtures/parity.lua")).unwrap();
    let parity = file.get("Parity").and_then(|v| v.as_table()).unwrap();
    let left = parity.get("share_left").and_then(|v| v.as_table()).unwrap();
    assert!(left.len() >= 6);
    for c in (1..=left.len() as i64).filter_map(|i| left.get_index(i).and_then(|v| v.as_table())) {
        let n = |k: &str| c.get(k).and_then(|v| v.as_i64()).unwrap() as u64;
        assert_eq!(capital_core::trading::share_left(n("cap"), n("waiting")), n("n"), "{c:?}");
    }
    let bargain = parity.get("bargain").and_then(|v| v.as_table()).unwrap();
    let group = |k: &str| -> Vec<LuaTable> {
        let l = bargain.get(k).and_then(|v| v.as_table()).unwrap();
        (1..=l.len() as i64).filter_map(|i| l.get_index(i).and_then(|v| v.as_table()).cloned()).collect()
    };
    let int = |t: &LuaTable, k: &str| t.get(k).and_then(|v| v.as_i64());
    let num = |t: &LuaTable, k: &str| t.get(k).and_then(|v| v.as_f64());
    let ceilings = group("ceiling");
    assert!(ceilings.len() >= 6);
    for c in &ceilings {
        assert_eq!(bargain_ceiling(int(c, "net").unwrap(), int(c, "threshold").unwrap(), num(c, "share").unwrap()), int(c, "max"), "{c:?}");
    }
    let worth = group("worth");
    assert!(worth.len() >= 6);
    for c in &worth {
        assert_eq!(bargain_worth(int(c, "profit").unwrap(), int(c, "cost").unwrap(), num(c, "share").unwrap()), c.get("ok").and_then(|v| v.as_bool()).unwrap(), "{c:?}");
    }
}

/// `fixtures/parity.lua`'s `moved` and `line_even`: where a price stands
/// and how often such a one comes back, and the price a line breaks even
/// at (Why.lua answers the same).
#[test]
fn a_price_that_moved_reads_as_in_the_addon() {
    use capital_savedvars::lua::LuaTable;
    let file = capital_savedvars::lua::parse_file(include_str!("../../../fixtures/parity.lua")).unwrap();
    let parity = file.get("Parity").and_then(|v| v.as_table()).unwrap();
    let list = |k: &str| -> Vec<LuaTable> {
        let l = parity.get(k).and_then(|v| v.as_table()).unwrap();
        (1..=l.len() as i64).filter_map(|i| l.get_index(i).and_then(|v| v.as_table()).cloned()).collect()
    };
    let int = |t: &LuaTable, k: &str| t.get(k).and_then(|v| v.as_i64());
    let cases = list("moved");
    assert!(cases.len() >= 20);
    for c in &cases {
        let before = c.get("before").and_then(|v| v.as_table()).unwrap();
        let before: Vec<u64> = (1..=before.len() as i64).filter_map(|i| before.get_index(i).and_then(|v| v.as_i64())).map(|v| v as u64).collect();
        let m = capital_core::moves::moved(int(c, "value").unwrap(), int(c, "usual"), int(c, "on_sale").unwrap() as u64, &before, c.get("sold").and_then(|v| v.as_f64()));
        let Some(want) = c.get("expect").and_then(|v| v.as_table()) else {
            assert_eq!(m, None, "{c:?}");
            continue;
        };
        let m = m.unwrap();
        assert_eq!(m.away(), want.get("away").and_then(|v| v.as_bool()).unwrap(), "{c:?}");
        assert_eq!(m.usually_on_sale, want.get("usually").and_then(|v| v.as_f64()), "{c:?}");
        assert_eq!(m.offer.map(|o| o.as_str().to_string()), want.get("offer").and_then(|v| v.as_str()).map(str::to_string), "{c:?}");
        assert_eq!(m.back.map(i64::from), int(want, "back"), "{c:?}");
    }
    let fail = parity.get("crowded_fail").and_then(|v| v.as_table()).unwrap();
    assert_eq!([1, 2].map(|i| fail.get_index(i).and_then(|v| v.as_i64()).unwrap()), capital_core::moves::CROWDED_FAIL.map(i64::from));
    let paid = parity.get("ahead_paid").and_then(|v| v.as_table()).unwrap();
    assert_eq!([1, 2].map(|i| paid.get_index(i).and_then(|v| v.as_i64()).unwrap()), capital_core::trading::AHEAD_PAID.map(i64::from));
    let evens = list("line_even");
    assert!(evens.len() >= 7);
    for c in &evens {
        let cut = int(c, "cut").unwrap();
        let even = crate::today::break_even(int(c, "price").unwrap(), int(c, "gain").unwrap(), int(c, "units").unwrap() as u64, |g| g - g * cut / 100);
        assert_eq!(even, int(c, "even"), "{c:?}");
    }
}

/// `fixtures/parity.lua`'s `level_profile` and `level_forecast`: the levels
/// of who buys and where they go (Levels.lua answers the same).
#[test]
fn the_levels_of_who_buys_read_as_in_the_addon() {
    use capital_core::demand::{forecast, level_outlook, profile};
    use capital_savedvars::lua::LuaTable;
    use std::collections::{BTreeMap, HashMap};
    let file = capital_savedvars::lua::parse_file(include_str!("../../../fixtures/parity.lua")).unwrap();
    let parity = file.get("Parity").and_then(|v| v.as_table()).unwrap();
    let nums = |t: &LuaTable| -> Vec<f64> { (1..=t.len() as i64).filter_map(|i| t.get_index(i).and_then(|v| v.as_f64())).collect() };
    let rows = |t: &LuaTable| -> Vec<LuaTable> { (1..=t.len() as i64).filter_map(|i| t.get_index(i).and_then(|v| v.as_table()).cloned()).collect() };
    let table = |t: &LuaTable, k: &str| t.get(k).and_then(|v| v.as_table()).cloned();
    let num = |t: &LuaTable, k: &str| t.get(k).and_then(|v| v.as_f64());
    let cases = rows(&table(parity, "level_profile").unwrap());
    assert!(cases.len() >= 3);
    for c in &cases {
        let sales = rows(&table(c, "sales").unwrap());
        let mut items = HashMap::new();
        let mut sold = Vec::new();
        for (i, s) in sales.iter().enumerate() {
            let mut info = capital_core::item::ItemInfo::named(i as u32 + 1, "x");
            info.required_level = Some(nums(s)[0] as u32);
            items.insert(info.id, info);
            sold.push((i as u32 + 1, nums(s)[1]));
        }
        let p = profile(&sold, &items);
        let units: Vec<f64> = (0..7).map(|b| p.get(&format!("lvl:{b}")).copied().unwrap_or(0.0)).collect();
        assert_eq!(units, nums(&table(c, "units").unwrap()), "{c:?}");
        assert_eq!(p.get("median_level").copied(), num(c, "median"), "{c:?}");
    }
    let of = |units: Vec<f64>, median: Option<f64>| -> BTreeMap<String, f64> {
        let mut p: BTreeMap<String, f64> = units.iter().enumerate().filter(|(_, u)| **u > 0.0).map(|(i, u)| (format!("lvl:{i}"), *u)).collect();
        p.insert("total".into(), units.iter().sum());
        if let Some(m) = median {
            p.insert("median_level".into(), m);
        }
        p
    };
    let cases = rows(&table(parity, "level_forecast").unwrap());
    assert!(cases.len() >= 4);
    let tenk = |x: f64| (x * 10_000.0).round();
    for c in &cases {
        let now = of(nums(&table(c, "now").unwrap()), num(c, "median"));
        let before = table(c, "before").map(|b| (of(nums(&b), num(c, "was")), num(c, "days").unwrap()));
        let f = forecast(&now, before.as_ref().map(|(p, d)| (p, *d)), num(c, "ahead").unwrap_or(14.0));
        let later: Vec<f64> = f.brackets.iter().map(|b| tenk(b.projected_share)).collect();
        assert_eq!(later, nums(&table(c, "later").unwrap()), "{c:?}");
        assert_eq!(tenk(f.total_factor), num(c, "total").unwrap(), "{c:?}");
        assert_eq!(f.projected_median.map(|m| (m * 100.0).round()), num(c, "to"), "{c:?}");
        for g in table(c, "grow").map(|g| rows(&g)).unwrap_or_default() {
            let g = nums(&g);
            assert_eq!(level_outlook(g[0] as u32, &f).map(tenk), g.get(1).copied(), "level {} of {c:?}", g[0]);
        }
    }
}

/// `fixtures/parity.lua`'s `offers`: a merchant's offer of the newest
/// build, at the character's own price (Resale.lua answers the same).
#[test]
fn merchant_offers_hold_by_build_and_character_as_in_the_addon() {
    use capital_core::merchant::{compare_builds, current_offers, MerchantOffer, SeenOffer};
    let file = capital_savedvars::lua::parse_file(include_str!("../../../fixtures/parity.lua")).unwrap();
    let offers = file.get("Parity").and_then(|v| v.as_table()).and_then(|p| p.get("offers")).and_then(|v| v.as_table()).unwrap();
    let list = |t: &capital_savedvars::lua::LuaTable, k: &str| t.get(k).and_then(|v| v.as_table()).map(|l| l.entries.values().filter_map(|v| v.as_table()).cloned().collect::<Vec<_>>()).unwrap_or_default();
    let text = |t: &capital_savedvars::lua::LuaTable, k: &str| t.get(k).and_then(|v| v.as_str()).map(str::to_string);
    let int = |t: &capital_savedvars::lua::LuaTable, k: &str| t.get(k).and_then(|v| v.as_i64());
    let builds = list(offers, "builds");
    assert!(builds.len() >= 5);
    for c in &builds {
        let want = match int(c, "cmp").unwrap() {
            -1 => std::cmp::Ordering::Less,
            0 => std::cmp::Ordering::Equal,
            _ => std::cmp::Ordering::Greater,
        };
        assert_eq!(compare_builds(&text(c, "a").unwrap(), &text(c, "b").unwrap()), want, "{c:?}");
    }
    let picks = list(offers, "pick");
    assert!(picks.len() >= 5);
    for c in &picks {
        let rows: Vec<SeenOffer> = list(c, "rows")
            .iter()
            .map(|r| SeenOffer {
                offer: MerchantOffer { npc_id: int(r, "npc").unwrap() as u32, merchant: "Merchant (demo)".into(), faction: None, item_id: int(r, "i").unwrap() as u32, price: int(r, "p"), stack: 1, available: None, favor: None, seen_at: int(r, "at").unwrap() },
                build: text(r, "b"),
                character: text(r, "by"),
            })
            .collect();
        let got: std::collections::BTreeMap<String, i64> = current_offers(&rows, text(c, "client").as_deref(), text(c, "me").as_deref()).into_iter().map(|o| (format!("{}:{}", o.npc_id, o.item_id), o.price.unwrap())).collect();
        let want: std::collections::BTreeMap<String, i64> = c
            .get("expect")
            .and_then(|v| v.as_table())
            .map(|t| t.entries.iter().filter_map(|(k, v)| match k {
                capital_savedvars::lua::LuaKey::Str(k) => Some((k.clone(), v.as_i64()?)),
                _ => None,
            }).collect())
            .unwrap_or_default();
        assert_eq!(got, want, "{c:?}");
    }
}

/// `fixtures/parity.lua`'s `farm_worth`, `farm_order` and `farm_nearness`:
/// what a kill is shown as worth with few loot windows, the order of the
/// spots and what a session of another level weighs (the addon's World.lua
/// and Goal.lua answer the same).
#[test]
fn farm_spots_are_weighed_and_ordered_as_in_the_addon() {
    use capital_core::world::{level_average, order_spots, shrunk_worth};
    let file = capital_savedvars::lua::parse_file(include_str!("../../../fixtures/parity.lua")).unwrap();
    let parity = file.get("Parity").and_then(|v| v.as_table()).unwrap();
    let list = |v: Option<&capital_savedvars::lua::LuaValue>| -> Vec<capital_savedvars::lua::LuaTable> { v.and_then(|v| v.as_table()).map(|t| (1..=t.len() as i64).filter_map(|i| t.get_index(i).and_then(|v| v.as_table())).cloned().collect()).unwrap_or_default() };
    let worth = list(parity.get("farm_worth"));
    assert!(worth.len() >= 8);
    for c in &worth {
        let average = c.get("average").and_then(|v| v.as_f64());
        if c.get("list").is_some() {
            let rows: Vec<(i64, u64)> = list(c.get("list")).iter().map(|r| (r.get_index(1).and_then(|v| v.as_i64()).unwrap(), r.get_index(2).and_then(|v| v.as_i64()).unwrap() as u64)).collect();
            let got = level_average(&rows);
            assert!(got.is_some() == average.is_some() && (got.unwrap_or(0.0) - average.unwrap_or(0.0)).abs() < 1e-9, "{c:?}: {got:?}");
        } else {
            let int = |k: &str| c.get(k).and_then(|v| v.as_i64()).unwrap();
            assert_eq!(shrunk_worth(int("own"), int("windows") as u64, average), int("worth"), "{c:?}");
        }
    }
    let orders = list(parity.get("farm_order"));
    assert!(orders.len() >= 4);
    for c in &orders {
        let rows: Vec<(f64, Option<u32>, String)> = list(c.get("rows"))
            .iter()
            .map(|r| (r.get_index(1).and_then(|v| v.as_f64()).unwrap(), r.get_index(2).and_then(|v| v.as_i64()).map(|l| l as u32), r.get_index(3).and_then(|v| v.as_str()).unwrap().to_string()))
            .collect();
        let given: Vec<(f64, Option<u32>, &str)> = rows.iter().map(|(r, l, k)| (*r, *l, k.as_str())).collect();
        let got: Vec<&str> = order_spots(&given, c.get("level").and_then(|v| v.as_i64()).unwrap() as u32).into_iter().map(|i| given[i].2).collect();
        assert_eq!(got.join(","), c.get("order").and_then(|v| v.as_str()).unwrap(), "{c:?}");
    }
    let near = list(parity.get("farm_nearness"));
    assert!(near.len() >= 4);
    for c in &near {
        let got = capital_core::session::nearness(c.get("was").and_then(|v| v.as_i64()).map(|l| l as u32), c.get("level").and_then(|v| v.as_i64()).unwrap() as u32);
        assert!((got - c.get("weight").and_then(|v| v.as_f64()).unwrap()).abs() < 1e-9, "{c:?}: {got}");
    }
}

/// `fixtures/parity.lua`'s `world_chance`, `farm_value` and `node_skill`:
/// a drop chance from the world catalogue, what a kill is worth and the
/// skill a node needs (the addon's World.lua answers the same).
#[test]
fn world_chances_and_farm_values_answer_as_in_the_addon() {
    use capital_core::world::{chance_text, drop_chance, farm_value, FarmItem};
    use capital_savedvars::lua::LuaTable;
    let file = capital_savedvars::lua::parse_file(include_str!("../../../fixtures/parity.lua")).unwrap();
    let parity = file.get("Parity").and_then(|v| v.as_table()).unwrap();
    let cases = |name: &str| parity.get(name).and_then(|v| v.as_table()).unwrap().entries.values().filter_map(|v| v.as_table()).cloned().collect::<Vec<_>>();
    let int = |t: &LuaTable, k: &str| t.get(k).and_then(|v| v.as_i64());
    let num = |t: &LuaTable, k: &str| t.get(k).and_then(|v| v.as_f64());
    let chances = cases("world_chance");
    assert!(chances.len() >= 10);
    for c in &chances {
        let d = drop_chance(int(c, "drops").unwrap() as u64, int(c, "windows").unwrap() as u64, int(c, "looked").unwrap_or(0) as u64, int(c, "empty").unwrap_or(0) as u64);
        assert!((d.chance - num(c, "chance").unwrap()).abs() < 1e-9, "{c:?}: {}", d.chance);
        for lang in ["it", "en"] {
            assert_eq!(chance_text(lang, &d), c.get(lang).and_then(|v| v.as_str()).unwrap(), "{c:?}");
        }
    }
    let farms = cases("farm_value");
    assert!(farms.len() >= 6);
    for c in &farms {
        let items: Vec<FarmItem> = c
            .get("items")
            .and_then(|v| v.as_table())
            .map(|l| {
                (1..=l.len() as i64)
                    .filter_map(|i| l.get_index(i).and_then(|v| v.as_table()))
                    .map(|r| FarmItem {
                        quantity: int(r, "q").unwrap() as u64,
                        ask: int(r, "ask"),
                        sold_per_day: num(r, "sold"),
                        merchant: int(r, "vendor"),
                        deposits_lost: int(r, "lost").unwrap_or(0),
                        bound: r.get("bound").and_then(|v| v.as_bool()).unwrap_or(false),
                        quest: r.get("quest").and_then(|v| v.as_bool()).unwrap_or(false),
                        ..Default::default()
                    })
                    .collect()
            })
            .unwrap_or_default();
        let v = farm_value(
            int(c, "windows").unwrap() as u64,
            int(c, "looked").unwrap_or(0) as u64,
            int(c, "empty").unwrap_or(0) as u64,
            num(c, "copper").unwrap_or(0.0),
            &items,
            int(c, "cut").unwrap() as u32,
            num(c, "max_share").unwrap(),
        );
        let expect = c.get("expect").and_then(|v| v.as_table()).unwrap();
        let values: Vec<Option<i64>> = expect.get("values").and_then(|v| v.as_table()).map(|l| (1..=items.len() as i64).map(|i| l.get_index(i).and_then(|v| v.as_i64())).collect()).unwrap();
        assert_eq!(v.values, values, "{c:?}");
        assert_eq!(v.per_kill, int(expect, "per_kill").unwrap(), "{c:?}");
        assert_eq!(v.cap_kills.map(|k| k as i64), int(expect, "cap_kills"), "{c:?}");
        assert_eq!(v.after_cap, int(expect, "after_cap"), "{c:?}");
        assert_eq!(i64::from(v.unpriced), int(expect, "unpriced").unwrap(), "{c:?}");
    }
    let zones = cases("zone_reach");
    assert!(zones.len() >= 8);
    for c in &zones {
        let ints = |k: &str| -> Vec<u32> { c.get(k).and_then(|v| v.as_table()).map(|t| (1..=t.len() as i64).filter_map(|i| t.get_index(i).and_then(|v| v.as_i64())).map(|v| v as u32).collect()).unwrap_or_default() };
        let game = ints("game");
        let floor = capital_core::world::zone_floor((game.len() == 2).then(|| (game[0], game[1])), &ints("mins"));
        assert_eq!(floor.map(i64::from), int(c, "floor"), "{c:?}");
        assert_eq!(capital_core::world::zone_in_reach(int(c, "level").unwrap() as u32, floor), c.get("reach").and_then(|v| v.as_bool()).unwrap(), "{c:?}");
    }
    let trips = cases("blackwater");
    assert!(trips.len() >= 6);
    for c in &trips {
        let floors: Vec<Option<u32>> = c.get("floors").and_then(|v| v.as_table()).map(|t| (1..=t.len() as i64).map(|i| t.get_index(i).and_then(|v| v.as_i64()).map(|v| v as u32)).collect()).unwrap();
        assert_eq!(capital_core::world::blackwater_in_reach(int(c, "level").unwrap() as u32, &floors), c.get("reach").and_then(|v| v.as_bool()).unwrap(), "{c:?}");
    }
    let lands = cases("zone_land");
    assert!(lands.len() >= 20);
    for c in &lands {
        let faction = c.get("faction").and_then(|v| v.as_str()).unwrap();
        assert_eq!(capital_core::world::their_land(int(c, "map").unwrap() as u32, faction), c.get("theirs").and_then(|v| v.as_bool()).unwrap(), "{c:?}");
    }
    let nodes = cases("node_skill");
    assert!(nodes.len() >= 10);
    for c in &nodes {
        let name = c.get("name").and_then(|v| v.as_str()).unwrap();
        assert_eq!(capital_core::world::node_skill(name).map(i64::from), int(c, "skill"), "{c:?}");
    }
}

#[test]
fn a_gold_goal_is_measured_against_the_accounts_own_pace() {
    let (e, _) = demo();
    // The demo's gold history rises over its weeks.
    let points = e.gold_history(NOW - 7 * 86_400, NOW, 200).unwrap();
    let now_gold = points.last().unwrap().1;
    let g = e.gold_goal(now_gold + 1_000_000, NOW + 10 * 86_400, NOW).unwrap();
    assert_eq!((g.current, g.remaining), (now_gold, 1_000_000));
    assert!((g.days_left - 10.0).abs() < 1e-9);
    assert_eq!(g.needed_per_day, Some(100_000));
    let pace = g.pace_per_day.expect("a week of history");
    assert!(g.pace_days >= 1.0);
    // The pace is a range too, and the date with it.
    let (low, high) = (g.pace_low.expect("a week of days"), g.pace_high.expect("a week of days"));
    assert!(low <= pace && pace <= high, "{low} {pace} {high}");
    if low > 0 {
        assert!(g.eta_early.unwrap() <= g.eta.unwrap() && g.eta.unwrap() <= g.eta_late.unwrap());
    }
    if pace > 0 {
        let eta = g.eta.unwrap();
        assert!((eta - NOW) as f64 >= 1_000_000.0 / pace as f64 * 86_400.0 - 1.0);
    } else {
        assert!(g.eta.is_none());
    }
    // A goal already reached: nothing left, reached now.
    let done = e.gold_goal(now_gold - 1, NOW + 86_400, NOW).unwrap();
    assert_eq!((done.remaining, done.needed_per_day, done.eta), (0, None, Some(NOW)));
}

#[test]
fn the_backtest_scores_the_forecasts_on_the_markets_own_history() {
    use capital_core::backtest::BacktestSpec;
    // Three weeks of hourly demo prices: a week of daily origins after the
    // first two.
    let (e, m) = demo();
    let r = e.backtest(&m, &BacktestSpec::daily(), 30, NOW + 3_600).unwrap();
    assert!(r.items >= 10 && r.forecasts > 0, "{r:?}");
    let h1 = r.horizons.iter().find(|h| h.horizon == 1).expect("one day ahead");
    assert!(h1.errors.cells >= r.items && h1.origins >= 5, "{h1:?}");
    assert!(h1.errors.forecast_vs_naive().is_some() && h1.errors.sale_vs_naive().is_some());
    // The demo prices carry sales a day: every item has its tier.
    assert!(!r.by_liquidity.iter().any(|g| g.group == "unknown"), "{:?}", r.by_liquidity);
    // As of three days earlier, nothing after that moment is used.
    let early = e.backtest(&m, &BacktestSpec::daily(), 30, NOW - 3 * capital_core::DAY).unwrap();
    assert!(early.partial_period.unwrap() < NOW - 3 * capital_core::DAY);
    assert!(early.horizons[0].errors.cells < h1.errors.cells);
}

#[test]
fn references_count_days_not_points() {
    use capital_store::HistoryRow;
    let e = engine_with(Arc::new(MockClient::new()));
    let m = MarketKey::new(Region::Eu, "normal", House::Alliance);
    let day = capital_core::DAY;
    let row = |at, mv| HistoryRow { at, min_buyout: mv, market_value: mv, quantity: 10 };
    // A fresh install: fifteen daily prices imported from the feed, too few
    // points for the old rule (24) and plenty of days.
    let mut rows: Vec<(u32, HistoryRow)> = (1..=15).map(|d| (2447, row(NOW - d * day, 100 + d))).collect();
    // Four days only: no reference.
    rows.extend((1..=4).map(|d| (2449, row(NOW - d * day, 50))));
    // Ten days at 1g, then two days the app ran every hour at 2g: the two
    // days are two days among twelve, not 48 points among 58.
    rows.extend((3..=12).map(|d| (2450, row(NOW - d * day, 10_000))));
    rows.extend((1..48).map(|h| (2450, row(NOW - h * 3_600, 20_000))));
    e.db().import_history(&m, SourceKind::Umbral, &rows).unwrap();
    let refs = crate::analysis::references(&e.db(), &m, NOW).unwrap();
    assert_eq!(refs.get(&2447).map(|r| r.price), Some(107), "the median of the 14 days in the window");
    assert!(!refs.contains_key(&2449));
    assert_eq!(refs.get(&2450).map(|r| r.price), Some(10_000));
}

#[test]
fn the_regions_sales_are_sized_to_the_house() {
    // The feed's sales a day are the region's average for a house. This
    // Horde house holds twice the listings of the region's average faction
    // house: its figure doubles, until its own sales are measured.
    let houses = r#"{"region":"us","sets":[
        {"set":"A","empty":false,"houses":{"alliance":110,"horde":113,"neutral":116},"listings":{"alliance":100000,"horde":200000,"neutral":9000}},
        {"set":"B","empty":false,"houses":{"alliance":111,"horde":114,"neutral":117},"listings":{"alliance":50000,"horde":50000,"neutral":5000}}]}"#;
    let mock = Arc::new(MockClient::new());
    mock.route("https://umbralmarket.com/api/forever/v1/items", 200, include_str!("../../../fixtures/umbral/items.json"));
    mock.route("https://umbralmarket.com/api/forever/v1/houses", 200, houses);
    let e = engine_with(mock.clone());
    let m = MarketKey::new(Region::Us, "pvp", House::Horde);
    assert_eq!(e.refresh_house_sizes(Region::Us, NOW, false).unwrap(), 6);
    assert_eq!(e.refresh_house_sizes(Region::Us, NOW + 60, false).unwrap(), 0, "once a day");
    assert!(mock.requests.lock().unwrap()[0].url.ends_with("/houses?region=us"));
    e.refresh_market(&m, None, NOW, false).unwrap();
    let snap = e.db().latest_snapshot(&m).unwrap().unwrap();
    let bar = snap.quotes.iter().find(|q| q.item_id == 12359).unwrap();
    assert!((bar.sold_per_day.unwrap() - 1839.74 * 2.0).abs() < 1e-6, "{:?}", bar.sold_per_day);
    // Blackwater is left to the comparison of the houses, item by item.
    let settings = e.settings().unwrap();
    assert_eq!(crate::refresh::house_factor(&e.db(), &settings, &m.with_house(House::Neutral)).unwrap(), None);
}

/// The record of the player's own auctions on a save built for it: a post
/// sold (the house's list), one sold by an invoice, one sold in part and
/// the rest returned, one expired (a letter), one cancelled, a lot posted
/// again after it expired, an advice followed and one not; no other
/// player's name after the import.
#[test]
fn own_auctions_are_followed_from_post_to_outcome_and_matched_to_advice() {
    use capital_core::record::{AdviceForecast, AdviceRecord, Outcome};
    let e = engine_with(Arc::new(MockClient::new()));
    let now = NOW;
    let h = 3_600;
    // Two advice the app gave that morning: sell 20 Peacebloom, sell 5
    // Silverleaf (never posted).
    let advice = |item: u32, quantity: f64| AdviceRecord {
        id: 0,
        made_at: now - 30 * h,
        market: "eu/normal/alliance".into(),
        character_id: "Player-1403-0A1B2C3D".into(),
        kind: "sell".into(),
        item_id: item,
        spell_id: 0,
        quantity,
        price: Some(150),
        duration: Some(24),
        gold: None,
        forecast: AdviceForecast { p_first: Some(0.8), speed: Some("within_day".into()), ..Default::default() },
        state: "open".into(),
    };
    let k = e.log_advice(advice(2447, 20.0), None).unwrap();
    let k2 = e.log_advice(advice(765, 5.0), None).unwrap();
    assert_ne!(k, k2);
    let post = |id: i64, item: u32, qty: u32, price: i64, at: i64, hours: u32, dep: i64, k: Option<i64>| format!("\"{id}:{item}:{qty}:{price}:{at}:{hours}:{dep}:3:{price}:{}:f\"", k.map(|k| k.to_string()).unwrap_or_default());
    let posts = [
        post(501, 2447, 20, 150, now - 28 * h, 24, 120, Some(k)),
        post(502, 2449, 10, 90, now - 27 * h, 8, 40, None),
        post(503, 2450, 10, 80, now - 26 * h, 24, 60, None),
        post(504, 3820, 4, 300, now - 50 * h, 8, 20, None),
        post(0, 3820, 4, 280, now - 40 * h, 8, 20, None),
        post(505, 118, 5, 400, now - 10 * h, 24, 30, None),
    ];
    let ends = [
        format!("\"0:2449:10:s:{}:m\"", now - 25 * h),
        format!("\"503:2450:6:s:{}:m\"", now - 20 * h),
        format!("\"503:2450:4:e:{}:m\"", now - 2 * h),
        format!("\"504:3820:4:e:{}:m\"", now - 42 * h),
        format!("\"0:3820:4:e:{}:m\"", now - 31 * h),
        format!("\"505:118:5:c:{}:x\"", now - 9 * h),
    ];
    let text = format!(
        r#"AzerothCapitalDB = {{
    ["schema"] = 2,
    ["client"] = {{ ["region"] = "eu" }},
    ["characters"] = {{
        ["Player-1403-0A1B2C3D"] = {{
            ["guid"] = "Player-1403-0A1B2C3D", ["name"] = "Liraen", ["surname"] = "Ashwood", ["region"] = "eu", ["ruleset"] = "normal",
            ["faction"] = "Alliance", ["updated"] = {now},
            ["seen"] = {{ ["auctions"] = {seen} }},
            ["auctions"] = {{ {{ ["i"] = 2447, ["n"] = 20, ["p"] = 150, ["a"] = 501, ["s"] = 1 }} }},
            ["posts"] = {{ {posts} }},
            ["ends"] = {{ {ends} }},
            ["play"] = {{ [{day}] = "5400:1800:300:900:6:2:10:1:2097152" }},
            ["invoices"] = {{
                {{ ["kind"] = "sale", ["item"] = "Fadeleaf", ["itemId"] = 2449, ["n"] = 10, ["amount"] = 855, ["cut"] = 45, ["who"] = "Somebuyer", ["at"] = {inv}, ["id"] = "sale|Fadeleaf|10|855|Somebuyer|{hour}#1" }},
            }},
        }},
    }},
    ["under"] = {{ ["eu/normal/alliance"] = {{ [2447] = "12:5" }} }},
    ["depositRates"] = {{ ["faction"] = {{ 0.05, 0.2, 0.6 }} }},
}}"#,
        seen = now - 3 * h,
        posts = posts.join(", "),
        ends = ends.join(", "),
        day = now / 86_400,
        inv = now - 25 * h,
        hour = (now - 25 * h) / 3_600,
    );
    e.import_saved_variables(&text, now).unwrap();
    let rows = e.db().own_auction_records(0).unwrap();
    assert_eq!(rows.len(), 6, "{rows:?}");
    let by = |id: &str| rows.iter().find(|r| r.id == format!("Player-1403-0A1B2C3D:{id}")).unwrap_or_else(|| panic!("{id} in {rows:?}"));
    // Sold: the house listed it sold (all units), and it answers the advice.
    let a = by("501");
    assert_eq!((a.outcome, a.sold, a.source.as_deref(), a.advice_id), (Some(Outcome::Sold), 20, Some("list"), Some(k)));
    // Sold by an invoice that did not name the auction: the open one of
    // that item running when it sold.
    assert_eq!((by("502").outcome, by("502").sold), (Some(Outcome::Sold), 10));
    // Sold in part, the rest came back: sold in part.
    let part = by("503");
    assert_eq!((part.outcome, part.sold, part.ended_at), (Some(Outcome::Sold), 6, Some(now - 2 * h)));
    assert_eq!(part.deposit_lost(), 24, "four tenths of the deposit");
    // Expired, then posted again (no id yet) and expired again: a chain.
    assert_eq!(by("504").outcome, Some(Outcome::Expired));
    let again = rows.iter().find(|r| r.auction_id.is_none()).unwrap();
    assert_eq!((again.outcome, again.previous.as_deref()), (Some(Outcome::Expired), Some("Player-1403-0A1B2C3D:504")));
    assert_eq!(by("505").outcome, Some(Outcome::Cancelled));
    // The advice: the followed one closed (all its units sold), the other
    // not followed yet (a day old).
    e.import_saved_variables(&text, now).unwrap();
    let outcomes = e.db().advice_outcomes(0).unwrap();
    let o = outcomes.iter().find(|o| o.advice_id == k).unwrap();
    assert_eq!((o.posted, o.sold, o.first_sold_out), (20, 20, Some(true)));
    let states: std::collections::HashMap<i64, String> = e.db().advice_records(0).unwrap().into_iter().map(|a| (a.id, a.state)).collect();
    assert_eq!(states[&k], "closed");
    assert_eq!(states[&k2], "open");
    // The record: by length, said within the day and came true.
    let t = e.track_record(now).unwrap();
    assert_eq!((t.auctions, t.closed, t.open), (6, 6, 0));
    assert_eq!(t.level, "few");
    let d24 = t.by_duration.iter().find(|d| d.hours == 24).unwrap();
    assert_eq!((d24.posted, d24.sold, d24.partly, d24.cancelled), (3, 1, 1, 1));
    let d8 = t.by_duration.iter().find(|d| d.hours == 8).unwrap();
    assert_eq!((d8.posted, d8.sold, d8.expired, d8.deposits_lost), (3, 1, 2, 40));
    assert_eq!((t.said_within_day, t.came_true), (1, 1));
    assert_eq!(t.price_realised, Some(1.0));
    // Time played, undercuts counted between scans, deposit rates.
    let days = e.db().play_days(0).unwrap();
    assert_eq!((days[0].seconds, days[0].auction, days[0].posts, days[0].hours), (5_400, 1_800, 6, 1 << 21));
    let market: MarketKey = "eu/normal/alliance".parse().unwrap();
    let stats = e.db().front_stats(&market, 2447).unwrap().unwrap();
    assert_eq!((stats.4, stats.5), (Some(12), Some(5)));
    assert_eq!(e.db().calibration("deposit_rate:faction:8").unwrap().map(|c| c.1), Some(0.2));
    // No other player's name: not in the ledger, not in its ids.
    let ledger = e.db().ledger(0, i64::MAX).unwrap();
    assert_eq!(ledger.len(), 1);
    assert!(ledger.iter().all(|l| l.counterparty.is_none()));
    assert_eq!(ledger[0].id, capital_core::ledger::invoice_id_from_key("Player-1403-0A1B2C3D", &format!("sale|Fadeleaf|10|855||{}#1", (now - 25 * h) / 3_600)));
}

/// The settings' sessions a day stand until the addon has measured a week
/// of play.
#[test]
fn sessions_a_day_come_from_the_setting_until_a_week_is_measured() {
    use capital_core::record::PlayDay;
    let e = engine_with(Arc::new(MockClient::new()));
    assert_eq!(e.sessions_per_day(NOW).unwrap(), (1, crate::SessionsSource::Default));
    let mut s = e.settings().unwrap();
    s.sessions_per_day = 3;
    e.save_settings(&s).unwrap();
    assert_eq!(e.sessions_per_day(NOW).unwrap(), (3, crate::SessionsSource::Setting));
    s.sessions_per_day = 4;
    assert!(e.save_settings(&s).is_err());
    // Seven days with the auction house open twice a day (13 and 21 h).
    let days: Vec<PlayDay> = (0..7).map(|d| PlayDay { character_id: "c".into(), day: NOW / 86_400 - d, seconds: 3_600, auction: 600, hours: (1 << 13) | (1 << 21), ..Default::default() }).collect();
    e.db().upsert_play_time(&days).unwrap();
    assert_eq!(e.sessions_per_day(NOW).unwrap(), (2, crate::SessionsSource::Measured));
}

// ------------------------------------------------- today's plan and ranges

/// Tables that pass on every class: price errors and plan picks with a
/// known spread, kept for `market` as a measurement would keep them.
fn store_passing_tables(e: &Engine, market: &MarketKey) {
    use capital_core::calibration::{MarginPersistence, PersistPair, Pick, PickBands, PriceBands, PriceError, ANY, PERSIST_DAYS};
    use capital_core::outcome::{Draws, Quantiles3};
    let d = Draws::new(6_000, 3, 0.0);
    let q = Quantiles3::new(-0.25, 0.0, 0.3);
    let errors: Vec<PriceError> = (0..6_000).map(|i| PriceError { t: i % 20, h: if i % 2 == 0 { 1 } else { 3 }, tier: (i % 5) as u8, rel: (i % 8) as u8, offer: ANY, dear: false, r: q.at_z(d.z(i, 1)) }).collect();
    let mut price = PriceBands::fit(&errors);
    price.ships = true;
    let picks: Vec<Pick> = (0..600)
        .map(|i| Pick { day: i / 30, budget: 1, product: 1, counted: 1_000, units: 10.0, cost: 5_000, deposits: 0, expected: 4_000, next: Some((1_000.0 * (-0.04 + 0.12 * d.z(i, 2)).exp()) as i64), cut_bps: 500 })
        .collect();
    let mut bands = PickBands::fit(&picks.iter().collect::<Vec<_>>(), false);
    bands.ships = true;
    let pairs: Vec<PersistPair> = PERSIST_DAYS.iter().flat_map(|h| (0..300).map(move |i| PersistPair { h: *h, ratio: 0.9 - 0.03 * f64::from(*h) + (i as f64 / 300.0 - 0.5) * 0.6 })).collect();
    let persistence = MarginPersistence::fit(&pairs);
    let mut rows = price.to_rows(&crate::calibrate::prefix(market, "price"));
    rows.extend(bands.to_rows(&crate::calibrate::prefix(market, "pick")));
    rows.extend(persistence.to_rows(&crate::calibrate::prefix(market, "persist")));
    let rows: Vec<(String, f64, i64)> = rows.into_iter().map(|r| (r.key, r.value, r.cases)).collect();
    e.db().put_calibrations(&rows, NOW, None).unwrap();
}

#[test]
fn missing_tables_give_no_range_never_an_invented_one() {
    // The demo's market without the demo's invented tables.
    let e = engine_with(Arc::new(MockClient::new()));
    e.seed_demo_data(NOW).unwrap();
    let m = e.active_market().unwrap();
    assert_eq!(e.bands(&m).unwrap(), crate::calibrate::Bands::default());
    let t = e.today(&m, None, NOW).unwrap();
    assert_eq!(t.outcome.evidence, capital_core::outcome::Evidence::FirstEstimate);
    assert_eq!((t.outcome.p10, t.outcome.p50, t.outcome.p90, t.outcome.p_loss), (None, None, None, None));
    // The plan's mean, said to have no range.
    let mean = capital_core::outcome::whole_gold(t.outcome.mean);
    assert_eq!(t.headline, format!("Today: about {mean}g (no range)"));
    assert_eq!(t.evidence_text, "the range comes after two weeks of saved prices");
    assert!(!t.lines.is_empty(), "the plan is there, without its range");
    assert!(t.lines.iter().all(|l| l.outcome.p50.is_none()), "no line has a range either");
    // Without measured times: counts, the addon's estimated minutes, no
    // gold an hour, and the time choice's stated minutes.
    assert!(!t.minutes_measured && t.per_hour.is_none() && t.minutes.is_some());
    assert_eq!((t.time_limit, t.time_measured), (Some(45.0), false));
    assert!(t.counts_text.contains("purchases") && t.counts_text.contains("crafts"), "{}", t.counts_text);
    assert!(t.gold <= t.cash, "never more than the gold to spend");
    assert!(t.lines.iter().all(|l| ["craft", "flip", "carry", "sell"].contains(&l.kind.as_str())));
    assert!(t.lines.iter().filter(|l| l.kind == "craft").all(|l| !l.why.is_empty()), "every batch says why it has its quantity");
    // Nor anywhere else: the plan, the bargains, the stock, the path.
    let p = e.production_plan(&m, None, None, true).unwrap();
    assert!(p.outcome.as_ref().is_some_and(|o| o.p50.is_none()));
    let tv = e.trading(&m, None, NOW).unwrap();
    assert!(tv.flips.iter().all(|f| f.outcome.as_ref().is_some_and(|o| o.p50.is_none())));
    assert!(e.stock_advice(&m, NOW).unwrap().iter().filter_map(|a| a.outcome.as_ref()).all(|o| o.p50.is_none()));
    assert!(e.recipe_offers(&m).unwrap().iter().all(|o| o.payback_tenths.is_none()));
    // In Italian.
    let mut s = e.settings().unwrap();
    s.language = "it".into();
    e.save_settings(&s).unwrap();
    assert_eq!(e.today(&m, None, NOW).unwrap().headline, format!("Oggi circa {mean} g (senza fascia)"));
}

#[test]
fn with_tables_that_passed_today_has_its_number_and_band() {
    let (e, m) = demo();
    for h in House::ALL {
        store_passing_tables(&e, &m.with_house(h));
    }
    let t = e.today(&m, None, NOW).unwrap();
    let o = &t.outcome;
    assert_eq!(o.evidence, capital_core::outcome::Evidence::Market, "{:?}", t.lines.iter().map(|l| (&l.kind, l.outcome.evidence)).collect::<Vec<_>>());
    assert!(o.p10.unwrap() <= o.p50.unwrap() && o.p50.unwrap() <= o.p90.unwrap(), "{o:?}");
    let (lo, mid, hi) = (capital_core::outcome::whole_gold(o.p10.unwrap()), capital_core::outcome::whole_gold(o.p50.unwrap()), capital_core::outcome::whole_gold(o.p90.unwrap()));
    assert_eq!(t.headline, format!("Today: about {mid}g ({lo} to {hi})"));
    // The demo's own batches checked the ranges of its crafts.
    assert!(t.evidence_text.contains("market prices") || t.evidence_text == "checked: 25 of 32 inside the range", "{}", t.evidence_text);
    // The plan of the crafts carries its band too, and the record keeps
    // it with the day's plan.
    let p = e.addon_plan(&m, None).unwrap();
    assert!(p.outcome.as_ref().is_some_and(|o| o.p50.is_some()));
    assert!(p.crafts.iter().all(|c| c.outcome.as_ref().is_some_and(|o| o.p10.is_some())));
    // Recipes to buy: when they pay for themselves, in tenths.
    let offers = e.recipe_offers(&m).unwrap();
    assert!(offers.iter().filter(|o| o.profit.is_some_and(|p| p > 0)).all(|o| o.payback_tenths.is_some()), "{offers:?}");
    // The path to 300: its cost as a range.
    for v in e.leveling_paths(&m, None).unwrap() {
        let c = v.cost_outcome.unwrap();
        assert!(c.p10.is_none() || c.p10 <= c.p90, "{c:?}");
    }
    // The addon gets the number with its band.
    let payload = e.addon_payload(&m, None, &[], NOW).unwrap();
    let mine = payload.characters.iter().find_map(|c| c.today.clone()).expect("today's number for the addon");
    assert!(mine.0.p50.is_some() && mine.1 > 0);
    let lua = crate::addon_data::render(&payload);
    assert!(lua.contains("today = { mean = ") && lua.contains("ev = \"market\""), "{}", &lua[..lua.len().min(400)]);
}

#[test]
fn the_risk_profile_and_the_time_are_choices_never_numbers() {
    let e = engine_with(Arc::new(MockClient::new()));
    let mut s = e.settings().unwrap();
    assert_eq!((s.risk_profile.as_str(), s.time_choice.as_str()), ("auto", "usual"));
    assert_eq!(s.risk(), (capital_core::allocate::Risk::Bold, false), "auto: the mean, never more risk than that");
    s.risk_profile = "prudent".into();
    s.time_choice = "short".into();
    e.save_settings(&s).unwrap();
    assert_eq!(e.settings().unwrap().risk(), (capital_core::allocate::Risk::Prudent, true));
    s.risk_profile = "0.3".into();
    assert!(e.save_settings(&s).is_err());
    s.risk_profile = "balanced".into();
    s.time_choice = "45".into();
    assert!(e.save_settings(&s).is_err());
    // An older database without the two fields reads them as their defaults.
    e.db().set_setting("settings.v1", r#"{"language":"it"}"#).unwrap();
    let old = e.settings().unwrap();
    assert_eq!((old.risk_profile.as_str(), old.time_choice.as_str(), old.language.as_str()), ("auto", "usual", "it"));
}

#[test]
fn the_prudent_profile_is_used_when_chosen_and_time_limits_once_measured() {
    let (e, m) = demo();
    let mut s = e.settings().unwrap();
    s.risk_profile = "prudent".into();
    e.save_settings(&s).unwrap();
    let t = e.today(&m, None, NOW).unwrap();
    // Chosen, kept, and said: until the prudent plan loses less on the
    // worst days of the decision test, the plan weighs the mean.
    assert_eq!((t.risk_setting.as_str(), t.risk_chosen), ("prudent", true));
    if crate::analysis::RISK_PROFILES_IN_USE {
        assert_eq!((t.risk.as_str(), t.risk_note.is_none()), ("prudent", true));
    } else {
        assert_eq!(t.risk, "bold");
        assert!(t.risk_note.as_deref().is_some_and(|n| n.contains("not in use yet")), "{:?}", t.risk_note);
    }
    assert_eq!((t.time_limit, t.time_measured), (Some(45.0), false), "no sessions measured: the usual's stated minutes");
    assert!(!t.left_out.iter().any(|o| o.why_code == "untimed"), "an estimated time leaves no trip out");
    assert!(t.lines.iter().filter(|l| l.minutes.is_some()).all(|l| l.minutes_why.as_deref().is_some_and(|w| w.starts_with("estimate"))), "the addon's minutes, said an estimate");
    // The time choice moves the stated minutes.
    for (choice, stated) in crate::today::DECLARED_MINUTES {
        let mut s = e.settings().unwrap();
        s.time_choice = choice.into();
        e.save_settings(&s).unwrap();
        assert_eq!(e.today(&m, None, NOW).unwrap().time_limit, Some(stated), "{choice}");
    }
    let mut s = e.settings().unwrap();
    s.time_choice = "usual".into();
    e.save_settings(&s).unwrap();
    // A week of play with the house and the professions open: minutes per
    // action and a time limit from the sessions.
    let days: Vec<capital_core::record::PlayDay> = (0..8)
        .map(|i| capital_core::record::PlayDay { character_id: "demo-liraen".into(), day: NOW.div_euclid(capital_core::DAY) - i, seconds: 3_600, auction: 900, craft: 600, posts: 6, buys: 6, crafts: 20, hours: 1 << 21, ..Default::default() })
        .collect();
    e.db().upsert_play_time(&days).unwrap();
    let mins = e.action_minutes(NOW).unwrap().unwrap();
    assert!((mins.at_house - 1.25).abs() < 1e-9 && (mins.craft - 0.5).abs() < 1e-9, "{mins:?}");
    let t = e.today(&m, None, NOW).unwrap();
    assert!(t.minutes_measured && t.time_measured);
    assert_eq!(t.time_limit, Some(60.0), "the usual session: an hour");
    assert!(t.lines.iter().all(|l| l.minutes.is_none() || l.minutes_why.is_none()), "measured minutes need no words");
    assert!(t.minutes.is_some_and(|x| x <= 60.0 + 1e-9), "{:?}", t.minutes);
}

#[test]
fn the_demo_shows_its_ranges_from_invented_tables_that_pass() {
    let (e, m) = demo();
    // Every house of the demo has its tables, measured before the demo
    // started, and they pass their tests.
    for h in House::ALL {
        let b = e.bands(&m.with_house(h)).unwrap();
        assert!(b.at.is_some_and(|at| at < NOW), "{h:?}");
        assert!(b.price_ok().is_some() && b.picks_ok().is_some() && b.persistence_ok().is_some(), "{h:?}: {b:?}");
        let p = b.price.unwrap();
        assert!(p.test.iter().all(|t| (0.77..=0.83).contains(&t.coverage)), "{:?}", p.test);
        // A week ahead too, on its own flag; two weeks ahead the same.
        assert!(p.week_ships && p.week_state() == "passed" && p.week_test().is_some_and(|t| t.cases >= 1_000), "{h:?}: {:?}", p.week_test());
        assert!(p.two_weeks_ships && p.two_weeks_state() == "passed" && p.two_weeks_test().is_some_and(|t| t.cases >= 1_000), "{h:?}: {:?}", p.two_weeks_test());
        let class = capital_core::calibration::Class { tier: 2, rel: 3, offer: capital_core::calibration::ANY };
        let (q7, _) = p.week_band(class).unwrap();
        let (q14, _) = p.two_weeks_band(class).unwrap();
        assert!(q14.p90 - q14.p10 > q7.p90 - q7.p10, "wider two weeks ahead: {q7:?} {q14:?}");
        let picks = b.picks.unwrap();
        assert!(picks.test.tested >= 200 && (0.75..=0.85).contains(&picks.test.coverage()) && picks.test.plan_days > 0, "{:?}", picks.test);
    }
    // Today's plan has its number with its band.
    let t = e.today(&m, None, NOW).unwrap();
    let o = &t.outcome;
    assert_eq!(o.evidence, capital_core::outcome::Evidence::Market, "{:?}", t.lines.iter().map(|l| (&l.kind, l.outcome.evidence)).collect::<Vec<_>>());
    assert!(!t.lines.is_empty());
    let (lo, mid, hi) = (capital_core::outcome::whole_gold(o.p10.unwrap()), capital_core::outcome::whole_gold(o.p50.unwrap()), capital_core::outcome::whole_gold(o.p90.unwrap()));
    assert!(lo <= mid && mid <= hi);
    assert_eq!(t.headline, format!("Today: about {mid}g ({lo} to {hi})"));
    // The demo's own batches checked the ranges of its crafts.
    assert!(t.evidence_text.contains("market prices") || t.evidence_text == "checked: 25 of 32 inside the range", "{}", t.evidence_text);
    assert!(t.lines.iter().all(|l| l.outcome.p50.is_some()), "every line has its band");
    // And so have the bargains, the sales from stock and the plan's batches.
    assert!(e.trading(&m, None, NOW).unwrap().flips.iter().all(|f| f.outcome.as_ref().is_some_and(|o| o.p50.is_some() && o.loss_tenths().is_some())));
    assert!(e.stock_advice(&m, NOW).unwrap().iter().filter_map(|a| a.outcome.as_ref()).all(|o| o.p50.is_some()));
    let p = e.production_plan(&m, None, None, true).unwrap();
    assert!(p.outcome.as_ref().is_some_and(|o| o.p50.is_some()));
    // The same bargain shows the same range on Today and on its own page.
    let wealth = t.cash.max(1);
    let flips = e.trading(&m, Some(wealth), NOW).unwrap().flips;
    let mut compared = 0;
    for l in t.lines.iter().filter(|l| l.kind == "flip" && l.stop == "whole") {
        let f = flips.iter().find(|f| f.item_id == l.item_id && f.quantity == l.quantity).expect("the bargain on its page");
        let o = f.outcome.as_ref().unwrap();
        let near = |a: Option<i64>, b: Option<i64>| a.zip(b).is_some_and(|(a, b)| (a - b).abs() <= 1);
        assert!(near(o.p10, l.outcome.p10) && near(o.p50, l.outcome.p50) && near(o.p90, l.outcome.p90), "{o:?} vs {:?}", l.outcome);
        compared += 1;
    }
    assert!(compared > 0, "a bargain in the demo's plan");
}

#[test]
fn calibrating_the_demo_keeps_the_tables_and_only_what_passes_is_used() {
    let (e, m) = demo();
    // A measurement made in the demo replaces its invented tables.
    let r = e.calibrate(&m, NOW).unwrap();
    assert!(r.days >= crate::calibrate::MIN_DAYS, "{}", r.days);
    let b = e.bands(&m).unwrap();
    assert_eq!(b.at, Some(NOW));
    assert_eq!(b.price.as_ref().map(|p| p.ships), Some(r.price.ships));
    // The demo's dozen items are too few for a price table: no range.
    assert!(!r.price.ships && b.price_ok().is_none());
    assert_eq!(e.trading(&m, None, NOW).unwrap().flips.iter().filter(|f| f.outcome.as_ref().is_some_and(|o| o.p50.is_some())).count(), 0);
    // Measured again within the day: nothing to do.
    assert!(!e.calibrate_if_due(&m, NOW + 3_600).unwrap());
    assert!(e.calibrate_if_due(&m, NOW + 2 * capital_core::DAY).unwrap());
}

#[test]
fn the_seven_day_spread_is_drawn_toward_its_category_once_measured() {
    let (e, m) = demo();
    let item = e.db().market_value_series(&m, NOW - 30 * capital_core::DAY).unwrap().into_iter().find(|(_, v)| v.len() > 20).map(|(i, _)| i).expect("a demo item with history");
    let info = e.db().item(item).unwrap().unwrap();
    // Not measured yet: the item's own spread.
    assert!(e.spread_prior(&m, &info).unwrap().is_none());
    let own = e.item_detail(&m, item, NOW).unwrap().forecast_7d.expect("a forecast");
    e.calibrate(&m, NOW).unwrap();
    let prior = e.spread_prior(&m, &info).unwrap().expect("a level for the demo's items");
    assert!(prior.mean.is_finite() && prior.tau2 >= 0.0, "{prior:?}");
    let pooled = e.item_detail(&m, item, NOW).unwrap().forecast_7d.unwrap();
    let want = capital_core::forecast::pooled_spread(own.spread, own.observations, &prior);
    assert!((pooled.spread - want).abs() < 1e-12, "{} {want}", pooled.spread);
    // The path is the item's own: only the bands move.
    assert_eq!(pooled.points.iter().map(|p| p.mean).collect::<Vec<_>>(), own.points.iter().map(|p| p.mean).collect::<Vec<_>>());
    assert!(pooled.points.iter().all(|p| p.lo95 <= p.lo80 && p.lo80 <= p.mean && p.mean <= p.hi80 && p.hi80 <= p.hi95));
}

#[test]
fn the_players_own_sales_are_a_floor_of_the_houses_and_say_so() {
    let (e, m) = demo();
    let db = e.db();
    let c = db.characters().unwrap().into_iter().find(|c| c.trades_in(&m) && c.house() == Some(m.house)).expect("a demo character of the house");
    let mut snap = db.latest_snapshot(&m).unwrap().unwrap();
    let q = snap.quotes.iter().find(|q| q.is_base() && q.sold_per_day.is_some_and(|s| s > 0.0)).unwrap().clone();
    let other = snap.quotes.iter().find(|x| x.is_base() && x.item_id != q.item_id && x.sold_per_day.is_some_and(|s| s > 1.0)).unwrap().clone();
    // This week the player sold three a day more than the house's figure;
    // of another item, one unit (under its figure); and an old sale.
    let units = ((q.sold_per_day.unwrap() + 3.0) * 7.0).ceil() as u64;
    let sale = |id: &str, item: u32, n: u64, at: i64| capital_core::ledger::LedgerEntry {
        id: id.into(),
        at,
        character_id: c.id.clone(),
        kind: EntryKind::Sale,
        item_id: Some(item),
        item_name: "x".into(),
        quantity: n,
        amount: 1_000,
        fee: 50,
        counterparty: None,
        note: None,
    };
    drop(db);
    e.db().insert_ledger(&[sale("a", q.item_id, units, NOW - 86_400), sale("b", other.item_id, 1, NOW - 86_400), sale("c", q.item_id, 10_000, NOW - 9 * 86_400)]).unwrap();
    crate::refresh::own_sales_floor(&e.db(), &m, &mut snap.quotes, NOW).unwrap();
    let get = |id: u32| snap.quotes.iter().find(|x| x.item_id == id).unwrap().sold_per_day.unwrap();
    assert!((get(q.item_id) - units as f64 / 7.0).abs() < 1e-9, "raised to the player's own week: {}", get(q.item_id));
    assert_eq!(get(other.item_id), other.sold_per_day.unwrap(), "the house's figure when higher");
    let origin = e.sales_origin(&m, NOW).unwrap();
    assert_eq!(origin.own.get(&q.item_id), Some(&units));
    assert!(!origin.own.contains_key(&other.item_id));
    let settings = e.settings().unwrap();
    let words = crate::analysis::item_origin_words(&settings, &origin, q.item_id);
    assert_eq!(words, format!(" (at least your own sales here: {units} in 7 days)"));
    assert_eq!(crate::analysis::item_origin_words(&settings, &origin, other.item_id), crate::analysis::origin_words(&settings, &origin));
    // At the other faction's house the player's sales count for nothing.
    let horde = m.with_house(if m.house == House::Alliance { House::Horde } else { House::Alliance });
    let mut snap2 = snap.clone();
    crate::refresh::own_sales_floor(&e.db(), &horde, &mut snap2.quotes, NOW).unwrap();
    assert!(e.sales_origin(&horde, NOW).unwrap().own.is_empty());
}

#[test]
fn the_players_own_pace_makes_the_plans_batch() {
    let (e, m) = demo();
    let plan = e.addon_plan_at(&m, None, NOW).unwrap();
    let c = plan.crafts.iter().find(|c| c.limit == Some(capital_core::planner::QuantityLimit::Share)).expect("a batch its share stops").clone();
    let ranked = |e: &Engine| e.recipe_ranking(&m, None, NOW).unwrap().recipes.into_iter().find(|r| r.eval.spell_id == c.spell_id).expect("ranked");
    let before = ranked(&e);
    let who = plan.character_id.clone().unwrap();
    let db = e.db();
    let sold = db.latest_snapshot(&m).unwrap().unwrap().quotes.iter().find(|q| q.is_base() && q.item_id == c.product_id).unwrap().sold_per_day.unwrap();
    drop(db);
    // Four selling days in two weeks, of twice the share each: the house
    // sells them all the same.
    let n = (sold * 0.2).ceil() as u64;
    let sale = |k: i64, item: Option<u32>| capital_core::ledger::LedgerEntry {
        id: format!("pace{k}"),
        at: NOW - k * 86_400 - 3_600,
        character_id: who.clone(),
        kind: EntryKind::Sale,
        item_id: item,
        item_name: c.product_name.clone(),
        quantity: n,
        amount: 1_000,
        fee: 50,
        counterparty: None,
        note: None,
    };
    // Three of the letters say the name alone: no pace from one day.
    e.db().insert_ledger(&[sale(1, Some(c.product_id)), sale(3, None), sale(6, None), sale(9, None)]).unwrap();
    assert!(!crate::refresh::own_paces(&e.db(), &m, NOW).unwrap().contains_key(&c.product_id));
    // Their number comes from the letter that has it (one item bears it).
    assert_eq!(e.db().name_ledger_items(&[]).unwrap(), 3);
    assert_eq!(e.db().name_ledger_items(&[]).unwrap(), 0);
    assert_eq!(crate::refresh::own_paces(&e.db(), &m, NOW).unwrap().get(&c.product_id), Some(&(n as f64)));
    let paced = e.addon_plan_at(&m, None, NOW).unwrap();
    let p = paced.crafts.iter().find(|x| x.spell_id == c.spell_id).expect("still planned");
    assert!(p.crafts > c.crafts, "{} crafts at the player's pace, {} at its share", p.crafts, c.crafts);
    // The recipe's own figures follow, and say why.
    let after = ranked(&e);
    assert!(after.daily > before.daily, "{:?} a day, {:?} before", after.daily, before.daily);
    assert!(after.daily_why.starts_with("Quante ne vendi di solito") || after.daily_why.starts_with("As many as you usually sell"), "{}", after.daily_why);
    assert!(after.weekly_crafts >= before.weekly_crafts);
    // At the other faction's house the player's sales count for nothing.
    let horde = m.with_house(if m.house == House::Alliance { House::Horde } else { House::Alliance });
    assert!(crate::refresh::own_paces(&e.db(), &horde, NOW).unwrap().is_empty());
}

/// A crafter's own market: goods quests ask for, made at 75 silver a piece
/// and 15g 50s (on a cooldown), and one that pays at today's price only.
fn quest_crafts() -> (Engine, MarketKey, u32) {
    use capital_core::auctions::{MarketSnapshot, PriceQuote, SourceKind};
    use capital_core::item::ItemInfo;
    use capital_core::recipe::{Reagent, Recipe};
    let (d, m) = demo();
    let mut who = d.characters().unwrap().into_iter().find(|c| c.id == "demo-liraen").unwrap();
    let e = engine_with(Arc::new(MockClient::new()));
    e.save_settings(&d.settings().unwrap()).unwrap();
    let risen = crate::quests::goods(m.house).into_iter().map(|g| g.0).find(|i| ![12_810, 12_360].contains(i)).unwrap();
    let names = [(12_810, "Enchanted Leather"), (12_360, "Arcanite Bar"), (risen, "Risen"), (990_801, "Leather"), (990_802, "Crystal")];
    e.db().upsert_items(&names.iter().map(|(i, n)| ItemInfo { max_stack: Some(20), ..ItemInfo::named(*i, *n) }).collect::<Vec<_>>(), NOW).unwrap();
    let quote = |id: u32, price: i64, sold: f64| PriceQuote {
        item_id: id,
        variant: String::new(),
        min_buyout: price,
        market_value: price,
        median: price,
        quantity: 100,
        auctions: 20,
        sold_per_day: Some(sold),
        change_24h: None,
        sale_rate: None,
        avg_sale: None,
        depth: Vec::new(),
    };
    for d in (0..10).rev() {
        let at = NOW - d * capital_core::DAY;
        let quotes = vec![quote(12_810, 19_000, 120.0), quote(12_360, 250_000, 1_100.0), quote(risen, if d == 0 { 12_000 } else { 6_000 }, 200.0), quote(990_801, 7_500, 300.0), quote(990_802, 155_000, 300.0)];
        e.db().insert_snapshot(&MarketSnapshot { market: m.clone(), source: SourceKind::Umbral, taken_at: at, quotes }, at).unwrap();
    }
    let recipe = |spell_id: u32, name: &str, product_id: u32, with: u32| Recipe {
        spell_id,
        name: name.into(),
        profession: "Alchemy".into(),
        product_id,
        yield_min: 1,
        yield_max: 1,
        reagents: vec![Reagent { item_id: with, quantity: 1 }],
        recipe_item_id: None,
        taught_by: vec![],
        skill_required: None,
        cooldown_secs: None,
        aliases: vec![],
    };
    e.db().upsert_recipes("addon", &[recipe(17_181, "Enchanted Leather", 12_810, 990_801), recipe(17_187, "Transmute: Arcanite", 12_360, 990_802), recipe(990_803, "Risen", risen, 990_801)], NOW).unwrap();
    who.known_recipes = [17_181, 17_187, 990_803].into_iter().collect();
    who.holdings.clear();
    who.cooldowns.clear();
    e.db().upsert_character(&who).unwrap();
    (e, m, risen)
}

#[test]
fn goods_quests_ask_for_earn_what_can_be_made_of_them_in_a_day() {
    let (e, m, risen) = quest_crafts();
    e.db().insert_demand_profile(&m, NOW, &[("lvl:3", 1.0), ("total", 1.0), ("median_level", 35.0)].into_iter().map(|(k, v)| (k.to_string(), v)).collect()).unwrap();
    let goods = e.demand_view(&m, NOW).unwrap().quest_goods;
    let at = |id: u32| goods.iter().position(|g| g.item_id == id).unwrap();
    let (leather, bar) = (&goods[at(12_810)], &goods[at(12_360)]);
    assert!(leather.craft_profit.unwrap() > 0 && bar.craft_profit.unwrap() > leather.craft_profit.unwrap());
    // One bar every two days earns less than a dozen pieces of leather a
    // day, however many bars the house sells.
    assert!(at(12_810) < at(12_360), "{:?}", goods.iter().map(|g| (&g.name, g.craft_profit)).collect::<Vec<_>>());
    // Halfway to its usual price it loses: no gain is promised.
    assert_eq!(goods[at(risen)].craft_profit, None);
}

#[test]
fn stock_is_crafted_at_the_players_own_pace_as_in_the_plan() {
    use capital_core::character::{Holding, Location};
    let (e, m, _) = quest_crafts();
    let mut who = e.characters().unwrap().remove(0);
    who.holdings = vec![Holding { item_id: 990_801, variant: String::new(), quantity: 500, location: Location::Bags, bound: false, listed_unit_price: None, expires_at: None, listed_house: None, auction_id: None }];
    e.db().upsert_character(&who).unwrap();
    let crafts = || e.stock_advice(&m, NOW).unwrap().into_iter().find(|a| a.item_id == 990_801).unwrap().craft.expect("worth crafting").crafts;
    let window = capital_core::planner::SELL_WINDOW_DAYS;
    assert_eq!(crafts(), (120.0 * 0.1 * window).floor() as u64, "a tenth of the sales");
    let sale = |k: i64| capital_core::ledger::LedgerEntry {
        id: format!("own{k}"),
        at: NOW - k * capital_core::DAY - 3_600,
        character_id: who.id.clone(),
        kind: EntryKind::Sale,
        item_id: Some(12_810),
        item_name: "Enchanted Leather".into(),
        quantity: 40,
        amount: 1_000,
        fee: 50,
        counterparty: None,
        note: None,
    };
    e.db().insert_ledger(&[sale(1), sale(3), sale(6), sale(9)]).unwrap();
    assert_eq!(crafts(), (40.0 * window).floor() as u64, "as many as the player sells");
}

// ------------------------------------------------- the goal as odds

#[test]
fn the_gold_goal_says_its_odds_in_tenths_and_remembers_them() {
    let (e, _) = demo();
    let now_gold = e.gold_history(NOW - 7 * 86_400, NOW, 200).unwrap().last().unwrap().1;
    // The demo's own goal removed: no goal yet.
    e.set_goal(None, None).unwrap();
    assert!(e.goal(NOW).unwrap().is_none());
    // A goal of 100g more in ten days: three weeks of the account's gold
    // say how likely.
    e.set_goal(Some(now_gold + 1_000_000), Some(NOW + 10 * 86_400)).unwrap();
    let s = e.settings().unwrap();
    assert_eq!((s.goal_gold, s.goal_deadline), (Some(now_gold + 1_000_000), Some(NOW + 10 * 86_400)));
    let g = e.goal(NOW).unwrap().expect("a goal");
    assert_eq!(g.odds, "odds", "{g:?}");
    let tenths = g.reach_tenths.unwrap();
    assert!(tenths <= 10);
    assert_eq!(g.reach_word.as_deref(), Some(capital_core::goal::GoalWord::of(tenths).as_str()));
    assert!(g.sentence.starts_with("You reach ") && g.sentence.ends_with(", if you make no extraordinary purchase."), "{}", g.sentence);
    assert!(g.need_text.starts_with("You need 10g a day"), "{}", g.need_text);
    assert!(g.headline.contains(" in 10 · ") || g.headline.contains(" than "), "{}", g.headline);
    assert!(!g.trend_used, "the trend enters only when it passes its gate");
    assert!(g.history_days >= 3 && g.notes.iter().any(|n| n.contains("trend")), "{g:?}");
    if let (Some(a), Some(b)) = (g.eta_p10, g.eta_p50) {
        assert!(NOW <= a && a <= b && g.eta_p90.map_or(true, |c| b <= c));
    }
    // No percentage, no "sure": tenths and words.
    for text in [&g.headline, &g.sentence, &g.need_text] {
        assert!(!text.contains('%') && !text.contains(" sure.") && !text.contains("guarantee"), "{text}");
    }
    // Twelve days of the plan's value halving every week: its trend is
    // measured, kept out of the odds (it failed its gate), and said.
    let c = e.db().characters().unwrap()[0].id.clone();
    for d in 0..12i64 {
        let v = (400_000.0 * 0.5f64.powf(d as f64 / 7.0)) as i64;
        e.db().put_plan_value(NOW / 86_400 - 12 + d, &c, "eu/normal/alliance", v, None, None, 1_000_000, None).unwrap();
    }
    let falling = e.gold_goal(now_gold + 1_000_000, NOW + 10 * 86_400, NOW).unwrap();
    assert!(falling.trend_measured && !falling.trend_used);
    assert!(falling.notes.iter().any(|n| n.starts_with("The plan's value has been falling for 12 days")), "{:?}", falling.notes);
    // The same day, the same odds kept once.
    e.goal(NOW + 600).unwrap();
    let log = e.goal_log(NOW + 600).unwrap();
    assert_eq!(log.len(), 1);
    assert_eq!(log[0].tenths, Some(tenths));
    assert!(log[0].text.contains(" the app said "), "{}", log[0].text);
    // In Italian.
    let mut it = e.settings().unwrap();
    it.language = "it".into();
    e.save_settings(&it).unwrap();
    let g = e.goal(NOW).unwrap().unwrap();
    assert!(g.sentence.starts_with("Arrivi a ") && g.sentence.ends_with(", se non fai spese straordinarie."), "{}", g.sentence);
    assert!(g.need_text.starts_with("Ti servono 10 g al giorno"), "{}", g.need_text);
    // At the deadline, the outcome: the gold then against the goal.
    let after = e.goal_log(NOW + 11 * 86_400).unwrap();
    assert_eq!(after[0].reached, Some(false), "the demo's gold does not move after now");
    // Removed: no goal, and a goal must be positive.
    e.set_goal(None, None).unwrap();
    assert!(e.goal(NOW).unwrap().is_none());
    let mut bad = e.settings().unwrap();
    bad.goal_gold = Some(-5);
    bad.goal_deadline = Some(NOW);
    assert!(e.save_settings(&bad).is_err());
}

#[test]
fn a_goal_without_a_record_says_not_measurable_and_a_big_purchase_is_left_out() {
    // No character, no record: no number.
    let e = engine_with(Arc::new(MockClient::new()));
    let g = e.gold_goal(1_000_000, NOW + 5 * 86_400, NOW).unwrap();
    assert_eq!((g.odds.as_str(), g.reach_tenths), ("not_measurable", None));
    assert!(g.sentence.starts_with("Not measurable yet"), "{}", g.sentence);
    // The demo's character with a mount bought five days ago (outside the
    // auction house): left out of the pace and said apart.
    let (e, _) = demo();
    let mut c = e.db().characters().unwrap().into_iter().find(|c| !c.money_log.is_empty()).unwrap();
    let cut = NOW - 5 * 86_400;
    for p in c.money_log.iter_mut().filter(|p| p.0 >= cut) {
        p.1 -= 900_000;
    }
    c.money -= 900_000;
    e.db().upsert_character(&c).unwrap();
    let gold = e.gold_history(NOW - 86_400, NOW, 10).unwrap().last().unwrap().1;
    let g = e.gold_goal(gold + 500_000, NOW + 7 * 86_400, NOW).unwrap();
    assert_eq!(g.odds, "odds");
    assert!(g.goal_one_off >= 800_000, "{}", g.goal_one_off);
    assert!(g.notes.iter().any(|n| n.starts_with("Extraordinary spending left out of the pace")), "{:?}", g.notes);
    // A goal already reached.
    let done = e.gold_goal(gold - 1, NOW + 86_400, NOW).unwrap();
    assert_eq!((done.odds.as_str(), done.reach_tenths), ("reached", Some(10)));
}

// ------------------------------------------- the record and the tuning

/// A closed batch of crafts as the record keeps it: an advice with its
/// range, crafted, its units posted and sold.
fn closed_batch(e: &Engine, made_at: i64, band: (i64, i64, i64), realised: i64) -> i64 {
    use capital_core::record::{AdviceForecast, AdviceOutcome, AdviceRecord};
    let a = AdviceRecord {
        id: 0,
        made_at,
        market: "eu/normal/alliance".into(),
        character_id: "Player-1403-0A1B2C3D".into(),
        kind: "craft".into(),
        item_id: 3_820 + (made_at % 97) as u32,
        spell_id: 7,
        quantity: 10.0,
        price: None,
        duration: None,
        gold: Some(10_000),
        forecast: AdviceForecast { profit: Some(band.1), p10: Some(band.0), p50: Some(band.1), p90: Some(band.2), cost: Some(10_000), units: Some(10.0), ..Default::default() },
        state: "open".into(),
    };
    let k = e.log_advice(a, None).unwrap();
    let o = AdviceOutcome { advice_id: k, done: 10.0, posted: 10, sold: 10, realised: Some(realised), closed_at: Some(made_at + 86_400), ..Default::default() };
    e.db().set_advice_outcome(&o, "closed", made_at + 86_400).unwrap();
    k
}

#[test]
fn the_record_says_only_what_its_cases_allow() {
    let e = engine_with(Arc::new(MockClient::new()));
    // Nothing yet.
    let t = e.track_record(NOW).unwrap();
    assert_eq!(t.batches, 0);
    assert_eq!(t.today_line, "The first results come after your first auctions end.");
    // Seven batches: only how many.
    for i in 0..7 {
        closed_batch(&e, NOW - (20 - i) * 86_400, (1_000, 2_000, 3_000), 2_100);
    }
    let t = e.track_record(NOW).unwrap();
    assert_eq!((t.batches, t.batches_inside, t.batches_level.as_str()), (7, 7, "few"));
    assert_eq!(t.sentences, vec!["Still few results: 7.".to_string()]);
    assert_eq!(t.today_line, "Still few results: 7. Open the record.");
    // Eighteen: the counts, no verdict.
    for i in 0..11 {
        closed_batch(&e, NOW - (19 - i) * 86_400 + 3_600, (1_000, 2_000, 3_000), if i % 3 == 0 { 4_000 } else { 1_500 });
    }
    let t = e.track_record(NOW).unwrap();
    assert_eq!(t.batches_level, "counts");
    assert!(t.sentences[0].starts_with("Closed batches: 18; inside the range we gave: "), "{}", t.sentences[0]);
    assert!(!t.sentences.iter().any(|s| s.contains("is normal")));
    // Thirty, 17 inside: the sentence with what is normal, and the alarm.
    for i in 0..12 {
        closed_batch(&e, NOW - (18 - i) * 86_400 + 7_200, (1_000, 2_000, 3_000), 6_000);
    }
    let t = e.track_record(NOW).unwrap();
    assert_eq!((t.batches, t.batches_level.as_str()), (30, "sentences"));
    assert_eq!((t.batches_normal_low, t.batches_normal_high, t.alarm_at), (20, 27, Some(19)));
    assert!(t.batches_inside <= 19 && t.narrow_alarm, "{t:?}");
    assert!(t.sentences[0].starts_with("Of your last 30 closed batches, ") && t.sentences[0].ends_with("(20 to 27 is normal)."), "{}", t.sentences[0]);
    assert!(t.sentences[1].starts_with("Our ranges are too narrow: only "), "{}", t.sentences[1]);
    // The profit's ratio with its interval: above what was expected.
    let (r, lo, hi) = (t.profit_ratio.unwrap(), t.profit_low.unwrap(), t.profit_high.unwrap());
    assert!(lo <= r && r <= hi && t.profit_cases == 30, "{r} {lo} {hi}");
    assert!(t.sentences.iter().any(|s| s.starts_with("Profit: ")), "{:?}", t.sentences);
    assert!(t.today_line.starts_with("So far ") && t.today_line.ends_with(" batches inside the range. Open the record."));
    // No "thanks to the app", no gold earned "more".
    for s in &t.sentences {
        assert!(!s.contains("thanks to") && !s.contains("earned"), "{s}");
    }
}

#[test]
fn the_tuning_widens_the_ranges_once_it_beats_the_paper_bands_and_says_so() {
    let (e, m) = demo();
    store_passing_tables(&e, &m);
    let before = e.production_plan(&m, None, None, true).unwrap();
    let width = |p: &capital_core::planner::ProductionPlan| p.outcome.as_ref().and_then(|o| o.width()).unwrap_or(0);
    // The demo's own batches checked its ranges.
    assert!(before.outcome.as_ref().is_some_and(|o| o.own.level == capital_core::outcome::OwnLevel::Checked));
    // Forty batches over three weeks, landing far outside the paper band
    // (it was half as wide as the truth).
    for i in 0..44 {
        let swing = if i % 2 == 0 { 1 } else { -1 } * (900 + 60 * (i % 7));
        closed_batch(&e, NOW - 24 * 86_400 + i * 12 * 3_600, (1_000, 2_000, 3_000), 2_000 + swing);
    }
    let t = e.recalibrate(NOW).unwrap();
    assert!(t.width.in_use && t.width.value > 1.0, "{:?}", t.width);
    assert!(!t.psi.in_use && !t.sell.in_use, "no sales nor auctions to tune them on");
    // The plan is the same; its ranges are wider and say on what.
    let after = e.production_plan(&m, None, None, true).unwrap();
    assert_eq!(after.crafts.iter().map(|c| (c.spell_id, c.crafts)).collect::<Vec<_>>(), before.crafts.iter().map(|c| (c.spell_id, c.crafts)).collect::<Vec<_>>());
    assert!(width(&after) > width(&before), "{} {}", width(&after), width(&before));
    let own = &after.outcome.as_ref().unwrap().own;
    assert_eq!((own.level, own.unit.as_str()), (capital_core::outcome::OwnLevel::Tuned, "batches"));
    assert_eq!(own.words(false), format!("tuned on {} of your batches", own.cases));
    assert_eq!(own.words(true), format!("tarato su {} tuoi lotti", own.cases));
    assert!(after.crafts.iter().all(|c| c.paper.is_some()), "the paper band kept for the record");
    let today = e.today(&m, None, NOW).unwrap();
    if today.lines.iter().any(|l| l.kind == "craft") && today.outcome.evidence.ranged() {
        assert!(today.evidence_text.starts_with("tuned on "), "{}", today.evidence_text);
    }
    // The record says it, week by week.
    let r = e.track_record(NOW).unwrap();
    let line = r.tuning.iter().find(|l| l.param == "width").unwrap();
    assert_eq!(line.state, "in_use");
    assert!(line.text.starts_with("Tuned on your results: the width of the ranges"), "{}", line.text);
    assert!(line.tuned_score < line.prior_score);
    let weeks = e.db().track_weeks(0).unwrap();
    assert!(weeks.iter().any(|w| w.1 == "craft") && weeks.iter().any(|w| w.1 == "guard:width"), "{weeks:?}");
}

#[test]
fn a_batch_of_crafts_is_followed_to_its_auctions_and_closed_at_the_merchants_price() {
    use capital_core::record::{AdviceForecast, AdviceRecord};
    let e = engine_with(Arc::new(MockClient::new()));
    let now = NOW;
    let h = 3_600;
    let c = "Player-1403-0A1B2C3D";
    // The advice: 10 crafts of a recipe making Elixirs (item 3820),
    // 10 units, 50s of materials.
    let a = AdviceRecord {
        id: 0,
        made_at: now - 9 * 86_400,
        market: "eu/normal/alliance".into(),
        character_id: c.into(),
        kind: "craft".into(),
        item_id: 3_820,
        spell_id: 7,
        quantity: 10.0,
        price: None,
        duration: None,
        gold: Some(5_000),
        forecast: AdviceForecast { profit: Some(2_000), p10: Some(500), p50: Some(1_900), p90: Some(3_500), cost: Some(5_000), units: Some(10.0), ..Default::default() },
        state: "open".into(),
    };
    let k = e.log_advice(a, None).unwrap();
    // Crafted from the line; 6 posted and sold, 4 posted and expired, not
    // posted again: closed after 48 quiet hours, 4 left at the merchant's.
    let posts = [format!("\"601:3820:6:1000:{}:24:30:0:1000::f\"", now - 8 * 86_400), format!("\"602:3820:4:1100:{}:24:20:0:1000::f\"", now - 8 * 86_400 + h)];
    let ends = [format!("\"601:3820:6:s:{}:m\"", now - 8 * 86_400 + 5 * h), format!("\"602:3820:4:e:{}:m\"", now - 7 * 86_400 + h)];
    let text = format!(
        r#"AzerothCapitalDB = {{
    ["schema"] = 2,
    ["characters"] = {{
        ["{c}"] = {{
            ["guid"] = "{c}", ["name"] = "Liraen", ["region"] = "eu", ["ruleset"] = "normal", ["faction"] = "Alliance", ["updated"] = {now},
            ["posts"] = {{ {posts} }},
            ["ends"] = {{ {ends} }},
        }},
    }},
    ["produced"] = {{ {{ ["t"] = {crafted}, ["at"] = {crafted}, ["c"] = "{c}", ["s"] = 7, ["n"] = 10, ["k"] = {k} }} }},
}}"#,
        posts = posts.join(", "),
        ends = ends.join(", "),
        crafted = now - 8 * 86_400 - h,
    );
    e.import_saved_variables(&text, now).unwrap();
    let o = e.db().advice_outcomes(0).unwrap().into_iter().find(|o| o.advice_id == k).expect("an outcome");
    let state = e.db().advice_records(0).unwrap().into_iter().find(|a| a.id == k).unwrap().state;
    assert_eq!((state.as_str(), o.done), ("closed", 10.0), "{o:?}");
    assert_eq!((o.posted, o.sold, o.expired, o.left_units), (10, 6, 4, 4));
    // 6 sold at 10s less the 5 % cut, the 20c deposit lost, 4 left at the
    // merchant's price (none known here), 50s of materials.
    assert_eq!(o.realised, Some(5_700 - 20 - 5_000));
    // An advice crafted but never posted is followed, open: neither a
    // success nor a failure.
    let open = AdviceRecord { made_at: now - 3 * 86_400, item_id: 3_821, spell_id: 8, ..e.db().advice_records(0).unwrap()[0].clone() };
    let k2 = e.log_advice(open, None).unwrap();
    let text2 = text.replace(&format!("[\"k\"] = {k}"), &format!("[\"k\"] = {k2}")).replace("[\"s\"] = 7", "[\"s\"] = 8");
    e.import_saved_variables(&text2, now).unwrap();
    let state2 = e.db().advice_records(0).unwrap().into_iter().find(|a| a.id == k2).unwrap().state;
    assert_eq!(state2, "followed");
    let t = e.track_record(now).unwrap();
    assert_eq!((t.batches, t.batches_open), (1, 1));
    assert_eq!(t.open_text.as_deref(), Some("1 batch is still on sale: not counted."));
}

#[test]
fn the_hours_a_player_lists_at_are_his_regions_until_a_week_is_measured() {
    use capital_core::record::PlayDay;
    let e = engine_with(Arc::new(MockClient::new()));
    assert_eq!(e.list_hours(NOW).unwrap(), (vec![20], false), "a European evening");
    let mut s = e.settings().unwrap();
    s.region = capital_core::market::Region::Us;
    e.save_settings(&s).unwrap();
    assert_eq!(e.list_hours(NOW).unwrap(), (vec![2], false), "an American evening");
    // A week at the house from 17 to 19 UTC.
    let days: Vec<PlayDay> = (0..7).map(|d| PlayDay { character_id: "c".into(), day: NOW / 86_400 - d, seconds: 3_600, auction: 600, hours: (1 << 17) | (1 << 18) | (1 << 19), ..Default::default() }).collect();
    e.db().upsert_play_time(&days).unwrap();
    assert_eq!(e.list_hours(NOW).unwrap(), (vec![17], true));
    assert_eq!(e.list_hours_text(NOW).unwrap().2, "You list at 17:00 UTC, measured on your days at the auction house.");
}

#[test]
fn the_apps_plan_against_a_naive_one_on_paper() {
    let (e, m) = demo();
    let r = e.measure_paper(&m, NOW).unwrap();
    assert_eq!(r.lines.len(), 3);
    let l = r.lines.iter().find(|l| l.reading == "asked_within_sales").unwrap();
    assert!(l.app_better <= l.days);
    if l.days as usize >= crate::paper::PAPER_MIN_DAYS {
        // One verdict when the two ways of counting agree; both and no
        // verdict when they do not.
        let all = r.lines.iter().find(|l| l.reading == "asked").unwrap();
        if (2 * all.app_better < all.days) != (2 * l.app_better < l.days) {
            assert!(r.text.starts_with("On paper, on your market's prices of the last 30 days, the comparison with a naive plan rests on how many units the market really buys"), "{}", r.text);
        } else {
            assert!(r.text.starts_with("On your market's prices of the last 30 days, the app's plan would have made more than the naive plan on "), "{}", r.text);
        }
        assert!(r.text.contains("It is a sum on asked prices, not on sales."));
    } else {
        assert!(r.text.is_empty());
    }
    assert_eq!(e.paper_record().unwrap().map(|p| p.lines.len()), Some(3), "kept");
    assert!(e.track_record(NOW).unwrap().paper.is_some());
}

#[test]
fn the_stock_for_the_reset_plans_the_raid_week() {
    let (e, m) = demo();
    let s = e.reset_stock(&m, NOW).unwrap();
    // NOW is Friday 2026-12-04 16:00 UTC: the next EU reset is Wednesday
    // 2026-12-09 04:00 UTC, day 0 its 24 hours.
    assert_eq!(s.reset_at, 1_796_788_800);
    assert_eq!(s.days.len(), 7);
    assert_eq!((s.days[0].starts_at, s.days[0].weekday.as_str(), s.days[6].weekday.as_str()), (s.reset_at, "Wednesday", "Tuesday"));
    assert_eq!((s.when.as_str(), s.when_short.as_str()), ("Wednesday 9 December, 04:00 UTC", "Wed 9 Dec, 04:00 UTC"));
    assert_eq!(s.not_added, "Not added to today's number: it is the stock for the reset's week, with the gold today's plan leaves free.");
    // The demo's consumables, not its transmute (a trade good no raid
    // watches) nor its materials.
    let ids: Vec<u32> = s.lines.iter().map(|l| l.item_id).collect();
    assert!(ids.contains(&900_004) && ids.contains(&900_005), "{ids:?}");
    assert!(ids.iter().all(|id| [900_004, 900_005].contains(id)), "{ids:?}");
    let settings = e.settings().unwrap();
    let today = e.today(&m, None, NOW).unwrap();
    // The gold today's plan leaves free: the character's less the reserve
    // (today's own cash), less what today's other lines spend: its
    // bargains, its trades (one of them of a product of the stock: not a
    // craft of it), not its crafts of the stock's products.
    let other: i64 = today.lines.iter().filter(|t| !(t.kind == "craft" && ids.contains(&t.item_id))).map(|t| t.gold.max(0)).sum();
    assert!(other > 0 && today.lines.iter().any(|t| t.kind == "carry" && ids.contains(&t.item_id)), "{:?}", today.lines);
    assert_eq!((s.today_gold, s.cash), (other, today.cash - other));
    assert!(s.gold <= s.cash, "{} of {}", s.gold, s.cash);
    let to_reset = (s.reset_at - NOW) as f64 / 86_400.0;
    for l in &s.lines {
        // The planner's rule over seven days of the user's share.
        assert_eq!(l.target, (l.sold_per_day * settings.market_share * 7.0).round() as u64, "{}", l.name);
        assert!(l.to_make + l.held + l.listed <= l.target.max(l.held + l.listed) + 1, "{}: {} to make, {} held, {} listed, target {}", l.name, l.to_make, l.held, l.listed, l.target);
        assert_eq!(l.left, l.to_make - l.in_today);
        assert_eq!(l.units, l.held + l.to_make);
        // What today's plan crafts of it counts toward the stock.
        let crafted: u64 = today.lines.iter().filter(|t| t.kind == "craft" && t.item_id == l.item_id).map(|t| t.quantity).sum();
        assert_eq!(l.in_today, crafted.min(l.to_make), "{}", l.name);
        if l.in_today > 0 {
            assert!(l.why.contains(&format!(", {} of them in today's plan.", l.in_today)), "{}", l.why);
        }
        // In lots a day's share takes, one a day, seven at most.
        assert!(l.lots >= 1 && l.lots <= 7 && l.lot_size >= 1 && l.lots * l.lot_size >= l.units, "{l:?}");
        assert!((l.absorb_per_day - l.sold_per_day * settings.market_share).abs() < 1e-9);
        assert!(l.post_text.starts_with(&format!("In {} lots of about {}, one a day", l.lots, l.lot_size)) || l.lots == 1, "{}", l.post_text);
        // No day without the rhythm's gate: three weeks of demo history are
        // too few.
        assert!(l.best_day.is_none() && l.day_text.is_none() && !l.post_text.contains("first on"), "{l:?}");
        // It sells on average the days to the reset, the middle of its lots
        // and half a day on: the band of seven days up to a week, else of
        // fourteen.
        assert!((l.sale_days - (to_reset + (l.lots - 1) as f64 / 2.0 + 0.5)).abs() < 1e-9, "{l:?}");
        assert_eq!(l.band_days, if l.sale_days <= 7.0 { 7 } else { 14 }, "{l:?}");
        // A range at that horizon from the demo's tables, and what
        // falling back to before the raids' run-up would cost.
        assert!(l.outcome.p50.is_some() && l.outcome.evidence == capital_core::outcome::Evidence::Market, "{:?}", l.outcome);
        let (b, x) = (l.base_price.unwrap(), l.expected_price.unwrap());
        let keep = 1.0 - f64::from(settings.fees_faction.cut_bps) / 10_000.0;
        assert_eq!(l.risk, Some((l.units as f64 * (x - b).max(0) as f64 * keep).round() as i64), "{}", l.name);
        assert!(l.risk_text.starts_with("If prices go back to where they stood before the raid run-up (25 November), this stock would bring about "), "{}", l.risk_text);
        // Under a gold, never "0g less".
        if capital_core::outcome::whole_gold(l.risk.unwrap()) == 0 {
            assert!(l.risk_text.ends_with("would bring about the same (under 1g less)."), "{}", l.risk_text);
        }
        assert!(!l.risk_text.contains(" 0g less"), "{}", l.risk_text);
    }
    let elixir = s.lines.iter().find(|l| l.item_id == 900_004).unwrap();
    assert_eq!(elixir.listed, 15, "the elixirs still on auction count");
    assert!(elixir.why.contains("You have 15, 15 of them on auction."), "{}", elixir.why);
    // The plan's band is its lines' sum, and its head line says the reset.
    assert!(s.outcome.p10.unwrap() <= s.outcome.p50.unwrap() && s.outcome.p50.unwrap() <= s.outcome.p90.unwrap());
    assert!(s.headline.starts_with("For the reset on Wednesday 9 December (04:00 UTC): about "), "{}", s.headline);
    assert!(s.amount.starts_with("About ") && s.headline.ends_with(&s.amount[6..]), "{} / {}", s.amount, s.headline);
    // The ranges are a week and two weeks ahead: the demo's (invented)
    // tables passed their own tests. Four and a half days from the reset,
    // the elixir's three lots sell within a week, the draught's seven
    // after it.
    let band_of = |id: u32| s.lines.iter().find(|l| l.item_id == id).map(|l| (l.lots, l.band_days));
    assert_eq!((band_of(900_004), band_of(900_005)), (Some((3, 7)), Some((7, 14))));
    assert_eq!((s.week_band.as_str(), s.band_days), ("passed", 14));
    assert!(s.evidence_text.starts_with("first estimate (market prices one and two weeks ahead, "), "{}", s.evidence_text);
    assert_eq!(s.risk, Some(s.lines.iter().filter_map(|l| l.risk).sum()));
    assert_eq!(s.base_at, Some(1_796_857_200 - 14 * 86_400), "the run-up of the raid opening");
    // The rhythm: the raids have not opened yet, so no week is tested.
    assert_eq!((s.rhythm.state.as_str(), s.rhythm.cases, s.rhythm.tested_weeks), ("few", 0, 0), "{:?}", s.rhythm);
    assert!(s.rhythm.weeks_used >= 1 && s.rhythm.after_raid == 0);
    assert_eq!(s.rhythm.text, "Weekly rhythm: not measurable yet (tested only on weeks after the raids opened: it needs 2, so far 0). The lots carry no day.");
    assert_eq!(e.db().calibration(&format!("weekly:{}:state", m.id())).unwrap().map(|c| c.1), Some(0.0), "kept with the other gates");
    // Measured at most once a day.
    assert_eq!(e.reset_stock(&m, NOW + 3_600).unwrap().rhythm.measured_at, Some(NOW));
    assert_eq!(e.reset_stock(&m, NOW + 86_400).unwrap().rhythm.measured_at, Some(NOW + 86_400));
    // In Italian.
    let mut it = e.settings().unwrap();
    it.language = "it".into();
    e.save_settings(&it).unwrap();
    let s = e.reset_stock(&m, NOW).unwrap();
    assert!(s.headline.starts_with("Per il reset di mercoledì 9 dicembre (04:00 UTC): circa "), "{}", s.headline);
    assert_eq!(s.not_added, "Non si somma al numero di oggi: è la scorta per la settimana del reset, con l'oro che il piano di oggi lascia libero.");
    assert_eq!(s.rhythm.text, "Ritmo della settimana: non ancora misurabile (si prova solo sulle settimane dopo l'apertura dei raid: ne servono 2, finora 0). I lotti non hanno un giorno.");
    assert!(s.evidence_text.starts_with("stima iniziale (prezzi del mercato a una e a due settimane, "), "{}", s.evidence_text);
    for l in &s.lines {
        let under = capital_core::outcome::whole_gold(l.risk.unwrap()) == 0;
        let tail = if under { "renderebbe quasi lo stesso (meno di 1 g in meno).".to_string() } else { format!("renderebbe circa {} g in meno.", capital_core::outcome::whole_gold(l.risk.unwrap())) };
        assert_eq!(l.risk_text, format!("Se i prezzi tornano a quelli di prima della rincorsa ai raid (25 novembre), questa scorta {tail}"));
    }
    assert!(s.lines.iter().all(|l| l.why.starts_with("Obiettivo della settimana: ")), "{:?}", s.lines[0].why);
    // Another house without prices: nothing to prepare.
    let horde = m.with_house(House::Horde);
    let h = e.reset_stock(&MarketKey::new(Region::Us, "normal", House::Alliance), NOW).unwrap();
    assert_eq!((h.headline.as_str(), h.lines.len()), ("Per il reset: niente da preparare", 0));
    assert_eq!(h.amount, "Niente da preparare");
    assert!(e.reset_stock(&horde, NOW).is_ok());
}

/// A weekly rhythm measured an hour before `NOW` that passed its gate:
/// the group's day 2 (Friday after a Wednesday reset) about 10 % over its
/// week.
fn store_passing_rhythm(e: &Engine, m: &MarketKey) {
    use capital_core::weekly::{Profile, RhythmGate, RhythmState};
    let g = RhythmGate {
        state: RhythmState::On,
        cases: 160,
        tested_weeks: 4,
        weeks_used: 6,
        after_raid: 4,
        items: 40,
        mean_gain: Some(0.05),
        low: Some(0.02),
        group: Profile { days: [0.0, 0.0, 0.1, 0.0, 0.0, 0.0, 0.0], weeks: 240 },
    };
    let prefix = format!("weekly:{}:", m.id());
    let rows: Vec<(String, f64, i64)> = g.to_rows(&prefix).into_iter().map(|r| (r.key, r.value, r.cases)).collect();
    e.db().put_calibrations(&rows, NOW - 3_600, None).unwrap();
}

#[test]
fn a_rhythm_that_passed_its_gate_names_the_day() {
    let (e, m) = demo();
    store_passing_rhythm(&e, &m);
    let s = e.reset_stock(&m, NOW).unwrap();
    assert_eq!(s.rhythm.state, "on");
    assert_eq!(s.rhythm.text, "Weekly rhythm: the day picked gains +5.1 % on average (lower bound +2.0 %, over 160 cases in 4 weeks).");
    for l in &s.lines {
        assert_eq!((l.best_day, l.best_weekday.as_deref(), l.day_sales_share), (Some(2), Some("Friday"), None), "{l:?}");
        // The demo has no scans of its own: the sales by day are not
        // measured, and the day says so.
        let d = l.day_text.as_deref().unwrap();
        assert!(d.starts_with("Usually Friday costs about ") && d.ends_with(" % more than the week's average (measured over 6 weeks) (sales by day not measured)."), "{d}");
        assert!(l.post_text.ends_with(", the first on Friday.") || l.post_text.ends_with(", on Friday."), "{}", l.post_text);
        assert!(l.why.contains(d));
    }
    let mut it = e.settings().unwrap();
    it.language = "it".into();
    e.save_settings(&it).unwrap();
    for l in &e.reset_stock(&m, NOW).unwrap().lines {
        let d = l.day_text.as_deref().unwrap();
        assert!(d.starts_with("Di solito il venerdì costa circa ") && d.ends_with(" più della media della settimana (misurato su 6 settimane) (vendite per giorno non misurate)."), "{d}");
    }
}

/// Two complete raid weeks before `NOW` scanned hourly, the elixir
/// selling a unit an hour, and `friday` an hour on day 2 (the Friday after
/// a Wednesday reset): the house's own sales by day.
fn scan_two_weeks(e: &Engine, m: &MarketKey, friday: u64) {
    use capital_core::velocity::SalesEstimate;
    let reset = e.reset_stock(m, NOW).unwrap().reset_at;
    let start = reset - 3 * 7 * 86_400;
    let mut db = e.db();
    for h in 0..14 * 24 {
        let units = if (h / 24) % 7 == 2 { friday } else { 1 };
        db.record_sales(m, start + (h + 1) * 3_600, 3_600, &[SalesEstimate { item_id: 900_004, units, value: units as i64 * 1_000 }]).unwrap();
    }
}

#[test]
fn a_day_is_named_only_when_it_sells_at_least_as_much_as_the_average_day() {
    // Friday sells three times the other days: a third of the week, over
    // the average day's seventh. The draught has no sales of its own: its
    // group's (the elixir's) stand for it.
    let (e, m) = demo();
    store_passing_rhythm(&e, &m);
    scan_two_weeks(&e, &m, 3);
    let s = e.reset_stock(&m, NOW).unwrap();
    assert_eq!(s.lines.len(), 2);
    for l in &s.lines {
        assert_eq!(l.best_day, Some(2), "{l:?}");
        assert!((l.day_sales_share.unwrap() - 72.0 / 216.0).abs() < 1e-9, "{l:?}");
        let d = l.day_text.as_deref().unwrap();
        assert!(d.starts_with("Usually Friday costs about ") && d.ends_with(" % more than the week's average and sells at least as much as the average day (measured over 6 weeks)."), "{d}");
        // The lots stay sized on the average day's share.
        assert!((l.absorb_per_day - l.sold_per_day * e.settings().unwrap().market_share).abs() < 1e-9);
    }
    let mut it = e.settings().unwrap();
    it.language = "it".into();
    e.save_settings(&it).unwrap();
    let d = e.reset_stock(&m, NOW).unwrap().lines[0].day_text.clone().unwrap();
    assert!(d.ends_with(" più della media della settimana e si vende almeno quanto la media (misurato su 6 settimane)."), "{d}");

    // Friday dear because few buy: it sells nothing on that day. No day.
    let (e, m) = demo();
    store_passing_rhythm(&e, &m);
    scan_two_weeks(&e, &m, 0);
    let s = e.reset_stock(&m, NOW).unwrap();
    for l in &s.lines {
        assert_eq!((l.best_day, l.day_text.as_deref(), l.day_sales_share), (None, None, Some(0.0)), "{l:?}");
        assert!(!l.post_text.contains("Friday") && !l.why.contains("Usually"), "{}", l.why);
    }
}

#[test]
fn an_items_page_gives_the_median_day_of_its_measured_week() {
    // The demo measures no sales: no week.
    let (e, m) = demo();
    assert_eq!(e.item_detail(&m, 900_004, NOW).unwrap().sales_week, None);
    // Seven days scanned hourly, the elixir selling 2 an hour (48 a day),
    // except one hour of the third day when a buyer takes 1,000: the
    // median day is a usual one, the bulk day only the top of the range
    // past the second-highest.
    {
        use capital_core::velocity::SalesEstimate;
        let mut db = e.db();
        for h in 0..7 * 24 {
            let units = if h == 2 * 24 + 20 { 1_000 } else { 2 };
            db.record_sales(&m, NOW - 7 * 86_400 + (h + 1) * 3_600, 3_600, &[SalesEstimate { item_id: 900_004, units, value: units as i64 * 1_000 }]).unwrap();
        }
    }
    let w = e.item_detail(&m, 900_004, NOW).unwrap().sales_week.expect("a measured week");
    // Inferred from the house's own scans, not observed: the range is
    // wider by the check's band (0.75 to 1.25 of the observed units).
    assert_eq!((w.median, w.low, w.high, w.days), (48.0, Some(36.0), Some(60.0), 7));
    assert_eq!(e.item_detail(&m, 900_003, NOW).unwrap().sales_week.map(|w| (w.median, w.days)), Some((0.0, 7)), "measured, never seen selling");
    // The same week observed by auctionhouse.tk.gg: its own range, and its
    // figures first (observed first).
    let hours: Vec<i64> = (0..7 * 24).map(|h| NOW - 7 * 86_400 + h * 3_600).collect();
    let rows: Vec<(u32, i64, u64, i64)> = hours.iter().map(|at| (900_004, *at, 3, 3_000)).collect();
    e.db().record_hourly_sales(&m, capital_store::TK_SOURCE, &hours, &rows).unwrap();
    let w = e.item_detail(&m, 900_004, NOW).unwrap().sales_week.expect("an observed week");
    assert_eq!((w.median, w.low, w.high), (72.0, Some(72.0), Some(72.0)));
}

/// An item's page says where its price stands, what is on sale beside the
/// usual, what its kind did and how often such a price comes back; the same
/// facts go to the addon.
#[test]
fn an_items_page_says_why_its_price_moved_and_whether_it_lasts() {
    use capital_core::auctions::{MarketSnapshot, PriceQuote, SourceKind};
    use capital_core::item::ItemInfo;
    let e = Engine::in_memory(Arc::new(capital_sources::http::MockClient::new())).unwrap();
    let mut settings = e.settings().unwrap();
    settings.language = "en".into();
    e.save_settings(&settings).unwrap();
    let m = e.active_market().unwrap();
    // Ten herbs, all sold 12 a day, at 1g with 250 on sale for five days;
    // today the first stands at 1g 40s with 480 on sale, the others stay.
    let herbs: Vec<ItemInfo> = (1..=10)
        .map(|i| ItemInfo { class_name: Some("Tradeskill".into()), subclass_name: Some("Herb".into()), max_stack: Some(20), ..ItemInfo::named(i, format!("Herb {i}")) })
        .collect();
    e.db().upsert_items(&herbs, NOW).unwrap();
    let put = |at: i64, first: (i64, u64)| {
        let quote = |id: u32, (price, quantity): (i64, u64)| PriceQuote {
            item_id: id,
            variant: String::new(),
            min_buyout: price,
            market_value: price,
            median: price,
            quantity,
            auctions: 30,
            sold_per_day: Some(12.0),
            change_24h: None,
            sale_rate: None,
            avg_sale: None,
            depth: Vec::new(),
        };
        let quotes = (1..=10).map(|id| quote(id, if id == 1 { first } else { (10_000, 250) })).collect();
        e.db().insert_snapshot(&MarketSnapshot { market: m.clone(), source: SourceKind::Umbral, taken_at: at, quotes }, at).unwrap();
    };
    for d in (1..=5).rev() {
        put(NOW - d * capital_core::DAY, (10_000, 250));
    }
    put(NOW, (14_000, 480));
    let moved = |id| e.item_detail(&m, id, NOW).unwrap().moved.expect("a usual price");
    let v = moved(1);
    assert_eq!(v.headline, "The market price is 40% above the usual: 1g 40s, usually 1g.");
    assert_eq!(v.facts, ["More on sale than usual: 480, usually 250.", "It moved on its own: the rest (herbs) stands still."]);
    assert_eq!(v.moved.back, Some(8));
    assert!(v.outlook.unwrap().starts_with("Rises like this: 8 times in 10") && v.so.unwrap().starts_with("If you have some to sell, better now"));
    let still = moved(2);
    assert_eq!((still.headline.as_str(), still.facts.len(), still.outlook), ("The market price is the usual one: 1g.", 0, None));
    // In game: the prices that moved alone.
    let lua = e.addon_payload(&m, None, &[], NOW).unwrap();
    assert_eq!(lua.moves, [crate::why::MoveExport { item_id: 1, on_sale: 480, usually: 250, kind: Some(0) }]);
}

/// A bargain on goods with much more on sale than usual says what became
/// of the ones like it: in the apps, in Today's detail and in the game.
#[test]
fn a_bargain_among_a_flood_of_units_says_so() {
    use capital_core::auctions::{MarketSnapshot, PriceQuote, SourceKind};
    use capital_core::item::ItemInfo;
    let e = Engine::in_memory(Arc::new(capital_sources::http::MockClient::new())).unwrap();
    let mut settings = e.settings().unwrap();
    settings.language = "en".into();
    e.save_settings(&settings).unwrap();
    let m = e.active_market().unwrap();
    let herbs: Vec<ItemInfo> = (1..=2).map(|i| ItemInfo { max_stack: Some(20), ..ItemInfo::named(i, format!("Herb {i}")) }).collect();
    e.db().upsert_items(&herbs, NOW).unwrap();
    let put = |at: i64, low: i64, first: u64| {
        let quote = |id: u32, quantity: u64| PriceQuote {
            item_id: id,
            variant: String::new(),
            min_buyout: low,
            market_value: 10_000,
            median: 10_000,
            quantity,
            auctions: 30,
            sold_per_day: Some(40.0),
            change_24h: None,
            sale_rate: None,
            avg_sale: None,
            depth: Vec::new(),
        };
        let snapshot = MarketSnapshot { market: m.clone(), source: SourceKind::Umbral, taken_at: at, quotes: vec![quote(1, first), quote(2, 260)] };
        e.db().insert_snapshot(&snapshot, at).unwrap();
    };
    for d in (1..=5).rev() {
        put(NOW - d * capital_core::DAY, 9_900, 250);
    }
    put(NOW, 5_000, 480);
    let t = e.trading(&m, Some(1_000_000), NOW).unwrap();
    let of = |id| t.flips.iter().find(|f| f.item_id == id).expect("half price: a bargain");
    let said = "Much more on sale than usual: of 100 bargains like this 12 did not pay, against 4 of the others.";
    assert_eq!((of(1).crowded, of(1).warning.as_deref()), (Some(1.92), Some(said)));
    assert_eq!((of(2).crowded, of(2).warning.as_deref()), (None, None));
    // (To the game go the bargains its characters' gold can buy.)
    let mut who = demo().0.db().characters().unwrap().into_iter().find(|c| c.id == "demo-liraen").unwrap();
    (who.region, who.ruleset, who.money) = (m.region, m.ruleset.clone(), 1_000_000);
    who.faction = if m.house == capital_core::market::House::Horde { "horde" } else { "alliance" }.into();
    who.holdings.clear();
    e.db().upsert_character(&who).unwrap();
    let lua = e.addon_payload(&m, Some("demo-liraen"), &[], NOW).unwrap();
    let crowded: Vec<(u32, bool)> = lua.deals.iter().map(|d| (d.item_id, d.crowded)).collect();
    assert!(crowded.contains(&(1, true)) && crowded.contains(&(2, false)), "{crowded:?}");
}

#[test]
fn an_items_chart_can_draw_what_the_last_raid_did() {
    let (e, m) = demo();
    // Five days before the raids open, the demo's own study of the last
    // opening: a consumable followed as consumables moved then.
    let p = e.last_time_path(&m, 900_004, NOW).unwrap().expect("a path");
    assert_eq!((p.event_id.as_str(), p.previous_id.as_str(), p.group.as_str()), ("raids-2026-12", crate::demo::DEMO_PREVIOUS_STUDY, "consumable"));
    assert!(p.label.starts_with("like last time (Previous raid opening (demo), "), "{}", p.label);
    assert_eq!(p.note, "not a forecast: it is what the previous event did");
    // From now, a point a day, to two weeks after the event.
    let today = e.item_detail(&m, 900_004, NOW).unwrap().quote.unwrap().market_value;
    assert_eq!((p.points[0].at, p.points[0].value), (NOW, today));
    assert_eq!(p.points.len(), 20, "day -5 to day 14");
    assert!(p.points.windows(2).all(|w| w[1].at - w[0].at == 86_400));
    assert!(p.points.last().unwrap().at >= p.event_at + 13 * 86_400);
    // The study's consumables rose to +22 % on the day: from day -5 the
    // path climbs to the opening, then falls back part of the way.
    let at_event = p.points.iter().find(|x| x.at >= p.event_at).unwrap().value;
    assert!(at_event > today && p.points.last().unwrap().value < at_event, "{p:?}");
    // No quote, no path; another house has no study of its own.
    assert!(e.last_time_path(&m, 1, NOW).unwrap().is_none());
    assert!(e.last_time_path(&m.with_house(House::Horde), 900_004, NOW).unwrap().is_none());
    // Nothing within two weeks: none.
    assert!(e.last_time_path(&m, 900_004, NOW + 60 * 86_400).unwrap().is_none());
}

#[test]
fn the_stock_for_the_reset_says_what_the_raids_did_since_they_opened() {
    use crate::event_study::{EventStudy, StudyGroup};
    let (e, m) = demo();
    // Three days after the raids opened, their study: consumables +12 %
    // since the opening.
    let opened = 1_796_857_200;
    let change = |at_open: f64, after: f64| (-14..=3).map(|d| Some(if d <= 0 { at_open } else { (100.0 + at_open) * (1.0 + after / 100.0 * d as f64 / 3.0) - 100.0 })).collect();
    let study = EventStudy {
        event_id: "raids-2026-12".into(),
        kind: "raid".into(),
        title_it: "Aprono i raid".into(),
        title_en: "Raids open".into(),
        market: m.id(),
        event_at: opened,
        computed_at: opened + 3 * 86_400,
        from_day: -14,
        last_day: 3,
        index: change(0.0, 0.0),
        groups: vec![StudyGroup { key: "consumable".into(), items: 5, change: change(20.0, 12.0) }],
    };
    e.keep_study(&m, &study).unwrap();
    let s = e.reset_stock(&m, opened + 3 * 86_400).unwrap();
    assert_eq!(s.context.as_deref(), Some("In the 3 days after: consumables +12 %."));
    // Before the opening there is nothing since.
    assert_eq!(e.reset_stock(&m, NOW).unwrap().context, None);
}

#[test]
fn the_stock_for_the_reset_has_no_range_without_a_weeks_band_that_passed() {
    let (e, m) = demo();
    // Tables that pass at one and three days, with nothing a week or two
    // ahead: the lines keep their mean, the head line says "no range" and
    // why (the longest band needed that did not pass: two weeks). With the
    // 30 days of prices kept by default, two weeks ahead never can be
    // measured: it says so, and where to keep more.
    store_passing_tables(&e, &m);
    let s = e.reset_stock(&m, NOW).unwrap();
    assert!(!s.lines.is_empty());
    assert_eq!((s.week_band.as_str(), s.band_days), ("not_measured", 14));
    assert!(s.lines.iter().all(|l| l.outcome.p50.is_none() && l.outcome.evidence == capital_core::outcome::Evidence::FirstEstimate), "{:?}", s.lines[0].outcome);
    assert!(s.headline.ends_with("g (no range)"), "{}", s.headline);
    assert_eq!(e.settings().unwrap().history_days, 30);
    assert_eq!(s.evidence_text, "no range: the two-week range needs about 48 days of prices and the app keeps 30 (Settings › Data)");
    // Keeping 48 days or more, it is only not measured yet; Blizzard's own
    // prices are kept 30 days whatever the setting says.
    let mut more = e.settings().unwrap();
    more.history_days = 90;
    e.save_settings(&more).unwrap();
    assert_eq!(e.reset_stock(&m, NOW).unwrap().evidence_text, "no range: the two-week range is not measured yet");
    more.source = crate::SourcePreference::Blizzard;
    e.save_settings(&more).unwrap();
    assert_eq!(e.reset_stock(&m, NOW).unwrap().evidence_text, "no range: the two-week range needs about 48 days of prices and the app keeps 30 (Settings › Data)");
    // Today's plan still has its range: the bands ahead ask nothing of it.
    assert!(e.today(&m, None, NOW).unwrap().outcome.p50.is_some());

    // The demo's tables, with the band two weeks ahead measured on enough
    // cases and failing its test: the draught (seven lots, sold after the
    // week) has no range, the elixir keeps its week's; the plan has none.
    let (e, m) = demo();
    let store = |price: &capital_core::calibration::PriceBands, at: i64| {
        let rows: Vec<(String, f64, i64)> = price.to_rows(&crate::calibrate::prefix(&m, "price")).into_iter().map(|r| (r.key, r.value, r.cases)).collect();
        e.db().put_calibrations(&rows, at, None).unwrap();
    };
    let mut price = e.bands(&m).unwrap().price.unwrap();
    price.two_weeks_ships = false;
    price.test.iter_mut().filter(|t| t.h == 14).for_each(|t| t.coverage = 0.66);
    store(&price, NOW + 60);
    let s = e.reset_stock(&m, NOW + 120).unwrap();
    let ranged = |s: &crate::ResetStock, id: u32| s.lines.iter().find(|l| l.item_id == id).map(|l| (l.band_days, l.outcome.p50.is_some()));
    assert_eq!((ranged(&s, 900_004), ranged(&s, 900_005)), (Some((7, true)), Some((14, false))));
    assert!(s.outcome.p50.is_none() && s.headline.ends_with("g (no range)"), "{}", s.headline);
    assert_eq!((s.week_band.as_str(), s.band_days), ("failed", 14));
    assert_eq!(s.evidence_text, "no range: the two-week range does not pass its coverage test");
    // The other way round: a week ahead fails, two weeks pass.
    let mut price = e.bands(&m).unwrap().price.unwrap();
    price.two_weeks_ships = true;
    price.week_ships = false;
    price.test.iter_mut().for_each(|t| t.coverage = if t.h == 7 { 0.66 } else { 0.8 });
    store(&price, NOW + 180);
    let s = e.reset_stock(&m, NOW + 240).unwrap();
    assert_eq!((ranged(&s, 900_004), ranged(&s, 900_005)), (Some((7, false)), Some((14, true))));
    assert_eq!((s.week_band.as_str(), s.band_days), ("failed", 7));
    assert_eq!(s.evidence_text, "no range: the one-week range does not pass its coverage test");
    let mut it = e.settings().unwrap();
    it.language = "it".into();
    e.save_settings(&it).unwrap();
    let s = e.reset_stock(&m, NOW + 240).unwrap();
    assert_eq!(s.evidence_text, "senza fascia: la fascia a una settimana non passa la prova di copertura");
    assert!(s.headline.ends_with(" g (senza fascia)"), "{}", s.headline);
    price.two_weeks_ships = false;
    price.week_ships = true;
    price.test.retain(|t| t.h != 14);
    store(&price, NOW + 300);
    assert_eq!(e.reset_stock(&m, NOW + 360).unwrap().evidence_text, "senza fascia: la fascia a due settimane richiede circa 48 giorni di prezzi e l'app ne tiene 30 (Impostazioni › Dati)");
    let mut more = e.settings().unwrap();
    more.history_days = 60;
    e.save_settings(&more).unwrap();
    assert_eq!(e.reset_stock(&m, NOW + 360).unwrap().evidence_text, "senza fascia: la fascia a due settimane non è ancora misurata");
}

/// A house whose 100 busiest items climb day after day while the others'
/// prices spike and come back: the daily check of the 7-day forecast's pull
/// keeps the price as it is for the busiest ones only, the item page shows
/// it, and Settings › Data says so with the intervals. A group with too few
/// items keeps the last check's choice, read back from the store (not one
/// older than the check's window).
#[test]
fn the_busiest_items_keep_their_price_where_the_pull_lost_on_the_last_days() {
    use capital_core::auctions::{MarketSnapshot, PriceQuote};
    use capital_core::forecast::ModelKind;
    use capital_store::HistoryRow;
    let e = engine_with(Arc::new(MockClient::new()));
    let m = e.active_market().unwrap();
    let now = (NOW / capital_core::DAY) * capital_core::DAY + 15 * 3_600;
    let first = now / capital_core::DAY - 29;
    let mut seed = 7u64;
    let mut unit = move || {
        seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        ((seed >> 11) as f64) / ((1u64 << 53) as f64)
    };
    let mut normal = move || (-2.0 * unit().max(1e-12).ln()).sqrt() * (2.0 * std::f64::consts::PI * unit()).cos();
    // 320 items: the 100 busiest, the next 200, and 20 in the rest (fewer
    // than the check needs for an interval).
    let (mut history, mut quotes, mut turnover) = (Vec::new(), Vec::new(), Vec::new());
    for item in 1..=320u32 {
        let busy = item <= 100;
        let mut v = 50_000.0f64;
        let mut price = 0i64;
        for d in 0..30i64 {
            price = if busy {
                v *= (0.03 + 0.03 * normal()).exp();
                v.round() as i64
            } else {
                let spike = if normal() > 1.0 { 0.6 } else { 0.0 };
                (20_000.0 * (spike + 0.05 * normal()).exp()).round() as i64
            };
            history.push((item, HistoryRow { at: (first + d) * capital_core::DAY, min_buyout: price, market_value: price, quantity: 100 }));
        }
        let sold = if busy { 400.0 } else { 3.0 };
        turnover.push((item, sold * price as f64));
        quotes.push(PriceQuote {
            item_id: item,
            variant: String::new(),
            min_buyout: price,
            market_value: price,
            median: price,
            quantity: 100,
            auctions: 10,
            sold_per_day: Some(sold),
            change_24h: None,
            sale_rate: None,
            avg_sale: None,
            depth: Vec::new(),
        });
    }
    let groups = capital_core::backtest::busy_groups(turnover);
    let in_rest = *groups.iter().find(|(_, g)| **g == "rest").unwrap().0;
    {
        let mut db = e.db();
        db.import_history(&m, SourceKind::Umbral, &history).unwrap();
        db.insert_snapshot(&MarketSnapshot { market: m.clone(), source: SourceKind::Umbral, taken_at: now - 3_600, quotes }, now).unwrap();
    }
    // Never checked: every item is drawn back toward its week, and the
    // sentence says when the check comes.
    assert!(e.pull_gate(&m).unwrap().is_none());
    assert_eq!(e.item_detail(&m, 1, now).unwrap().forecast_7d.unwrap().model, ModelKind::Reverting);
    let said = e.lives_state(&m, now).unwrap().sentences.last().unwrap().clone();
    assert!(said.starts_with("Forecasts a week ahead: each price is drawn back toward its week's median. Once there are two weeks"), "{said}");
    // A choice kept by a check older than the window is not carried over.
    let key = format!("band:{}:pull:", m.id());
    let rest_stays = |at: i64| {
        let rows: Vec<(String, f64, i64)> = [("pull", 1.0), ("stay", 1.0), ("stays", 1.0), ("kept", 1.0)].iter().map(|(k, v)| (format!("{key}2:{k}"), *v, 0)).collect();
        e.db().put_calibrations(&rows, at, None).unwrap();
    };
    rest_stays(now - 8 * capital_core::DAY);
    // Checked with the other tables of the day, and kept.
    let r = e.calibrate(&m, now).unwrap();
    assert!(r.pull.stays("top 100") && !r.pull.stays("101-300") && !r.pull.stays("rest"), "{:?}", r.pull);
    let [top, next, rest] = [&r.pull.groups[0], &r.pull.groups[1], &r.pull.groups[2]];
    assert!(top.ci.unwrap().0 > 1.0 && !top.kept && (top.items, top.days) == (100, 7), "{top:?}");
    assert!(next.ci.unwrap().1 < 1.0 && !next.kept, "{next:?}");
    assert!(rest.ci.is_none() && rest.kept && (rest.items, rest.days) == (20, 7), "{rest:?}");
    assert_eq!(e.bands(&m).unwrap().pull.as_ref(), Some(&r.pull));
    // The item page: the busiest item's price stays, in bands as wide; the
    // others are still drawn back.
    let busy = e.item_detail(&m, 1, now).unwrap().forecast_7d.unwrap();
    assert_eq!(busy.model, ModelKind::Naive);
    assert!(busy.points.iter().all(|p| p.mean == busy.last_price && p.lo80 < p.mean && p.mean < p.hi80), "{busy:?}");
    assert_eq!(e.item_detail(&m, 200, now).unwrap().forecast_7d.unwrap().model, ModelKind::Reverting);
    assert_eq!(e.item_detail(&m, in_rest, now).unwrap().forecast_7d.unwrap().model, ModelKind::Reverting);
    // Settings › Data says which and why, with the intervals, in both
    // languages.
    let said = e.lives_state(&m, now).unwrap().sentences.last().unwrap().clone();
    assert!(said.starts_with("Forecasts a week ahead, checked every day on the last 7 days against “the price stays” (error of the pull toward the median over that of the price staying, with its 95 % interval resampling items and days; the choice changes only when the whole interval is above 1 or below 1): the 100 busiest items (gold traded a day): the price stays as it is, 1."), "{said}");
    assert!(said.contains("; the next 200: drawn back toward the median, 0.") && said.contains("; the rest: drawn back toward the median, 0."), "{said}");
    assert!(said.ends_with(", kept for lack of evidence (20 items over 7 days; the check needs 30 over 5)."), "{said}");
    let (lo, hi) = top.ci.unwrap();
    assert!(said.contains(&format!("{:.3} ({lo:.3}–{hi:.3}); the next 200", top.ratio().unwrap())), "{said}");
    // The next check keeps the last one's choice where its interval does
    // not settle it: the rest's, here set to the price staying.
    rest_stays(now + 60);
    let r = e.calibrate(&m, now + 120).unwrap();
    assert!(r.pull.stays("top 100") && !r.pull.stays("101-300") && r.pull.stays("rest") && r.pull.groups[2].kept, "{:?}", r.pull);
    assert_eq!(e.item_detail(&m, in_rest, now + 120).unwrap().forecast_7d.unwrap().model, ModelKind::Naive);
    let said = e.lives_state(&m, now + 120).unwrap().sentences.last().unwrap().clone();
    assert!(said.contains("; the rest: the price stays as it is, 0.") && said.ends_with(", kept for lack of evidence (20 items over 7 days; the check needs 30 over 5)."), "{said}");
    let mut it = e.settings().unwrap();
    it.language = "it".into();
    e.save_settings(&it).unwrap();
    let said = e.lives_state(&m, now + 120).unwrap().sentences.last().unwrap().clone();
    assert!(said.starts_with("Previsioni a una settimana, verificate ogni giorno sugli ultimi 7 giorni contro “il prezzo resta com'è”"), "{said}");
    assert!(said.contains(": i 100 oggetti più scambiati (oro al giorno): il prezzo resta com'è, 1,") && said.contains("; gli altri: il prezzo resta com'è, 0,"), "{said}");
    assert!(said.ends_with(", scelta tenuta per mancanza di prove (20 oggetti su 7 giorni; la verifica ne vuole 30 su 5)."), "{said}");
}

/// The chance of a lot is the one real auctions had at every house: the
/// item's page says so, an item undercut every hour or never has the same
/// one, and its own hours at the front are shown beside it. The sentence of
/// Settings › Data says where the chance comes from, in the app's language.
#[test]
fn the_chance_of_selling_is_the_one_real_auctions_had() {
    use capital_core::auctions::{MarketSnapshot, PriceQuote};
    use capital_core::liquidity::sells_out;
    use capital_store::HistoryRow;
    let e = engine_with(Arc::new(MockClient::new()));
    let m = e.active_market().unwrap();
    let now = (NOW / 3_600) * 3_600;
    let start = now - 14 * capital_core::DAY;
    // One item nobody undercuts, one undercut every hour; 48 sales a day both.
    let (steady, fought) = (700_001u32, 700_002u32);
    let (mut history, mut quotes) = (Vec::new(), Vec::new());
    for item in [steady, fought] {
        for h in 0..14 * 24i64 {
            let price = if item == steady { 10_000 } else { 10_000 - 5 * h };
            history.push((item, HistoryRow { at: start + h * 3_600, min_buyout: price, market_value: 10_000, quantity: 50 }));
        }
        quotes.push(PriceQuote {
            item_id: item,
            variant: String::new(),
            min_buyout: 10_000,
            market_value: 10_000,
            median: 10_000,
            quantity: 50,
            auctions: 5,
            sold_per_day: Some(48.0),
            change_24h: None,
            sale_rate: None,
            avg_sale: None,
            depth: Vec::new(),
        });
    }
    {
        let mut db = e.db();
        db.fill_history(&m, capital_store::TK_SOURCE, &history, 3_600).unwrap();
        db.insert_snapshot(&MarketSnapshot { market: m.clone(), source: SourceKind::Import, taken_at: now - 3_600, quotes }, now).unwrap();
    }
    assert_eq!(e.update_front_stats(&m, now).unwrap(), 2);
    let of = |item: u32| e.item_liquidity(&m, item, Some(2), now).unwrap().unwrap();
    let (a, b) = (of(steady), of(fought));
    assert!(a.front_share > 0.75 && b.front_share < 0.35 && a.front_hours >= 300, "{} {}", a.front_share, b.front_share);
    let (a, b) = (a.advice.unwrap(), b.advice.unwrap());
    assert_eq!((a.p24, a.duration_hours), (b.p24, b.duration_hours));
    assert_eq!((a.odds_source.as_str(), a.odds_text.as_str()), ("houses", "chance: from real auctions followed at every house"));
    // Two units, nobody ahead, over a whole day's sales.
    assert!((a.p24 - sells_out(0.0, 2.0 / 48.0, 48.0, 1.0)).abs() < 1e-9, "{a:?}");
    let last = |e: &Engine| e.lives_state(&m, now).unwrap().sentences.iter().rev().nth(1).unwrap().clone();
    assert!(last(&e).starts_with("Chance of selling: measured on 284,000 real auctions"), "{}", last(&e));
    let mut s = e.settings().unwrap();
    s.language = "it".into();
    e.save_settings(&s).unwrap();
    assert!(last(&e).starts_with("Probabilità di vendita: misurata su 284.000 aste vere"), "{}", last(&e));
}

/// An item's page says whether to disenchant it, sell it to a merchant or
/// at auction; an item that cannot be disenchanted has no such part.
#[test]
fn an_items_page_says_whether_to_disenchant_it() {
    use capital_core::auctions::PriceQuote;
    use capital_core::disenchant::{Choice, SMALL_GLOWING};
    use capital_core::item::{ItemInfo, Quality};
    let (e, m) = demo();
    assert!(e.item_detail(&m, 900_004, NOW).unwrap().disenchant.is_none(), "a consumable");
    let mut helm = ItemInfo::named(990_101, "Demo Scaled Helm");
    helm.quality = Some(Quality::Rare);
    helm.class_name = Some("Armor".into());
    helm.item_level = Some(33);
    helm.equip_slot = Some("INVTYPE_HEAD".into());
    helm.vendor_sell = Some(900);
    let shard = ItemInfo::named(SMALL_GLOWING, "Small Glowing Shard");
    let quote = |item_id: u32, price: i64, sold: f64| PriceQuote {
        item_id,
        variant: String::new(),
        min_buyout: price,
        market_value: price,
        median: price,
        quantity: 5,
        auctions: 1,
        sold_per_day: Some(sold),
        change_24h: None,
        sale_rate: None,
        avg_sale: None,
        depth: Vec::new(),
    };
    {
        let mut db = e.db();
        db.upsert_items(&[helm, shard], NOW).unwrap();
        let mut snap = db.latest_snapshot(&m).unwrap().unwrap();
        snap.taken_at += 60;
        snap.quotes.push(quote(990_101, 3_000, 1.0));
        snap.quotes.push(quote(SMALL_GLOWING, 4_000, 20.0));
        db.insert_snapshot(&snap, snap.taken_at).unwrap();
    }
    let d = e.item_detail(&m, 990_101, NOW + 60).unwrap().disenchant.expect("a blue helm can be disenchanted");
    assert_eq!(d.skill, 75);
    assert_eq!(d.names, vec!["Small Glowing Shard".to_string()]);
    assert_eq!(d.value.merchant, Some(900));
    assert!(d.value.expected.unwrap() > d.value.auction.unwrap(), "{:?}", d.value);
    assert_eq!(d.value.best, Choice::Disenchant);
}

/// The demo with a merchant of each side selling `item` (a demo good that
/// sells at auction) for a third of its value, and a blue helm of 33 on
/// sale below what its Small Glowing Shard is worth, in prices taken just
/// after the demo's. Returns the engine, the market, the good.
fn arbitrage_demo() -> (Engine, MarketKey, u32) {
    use capital_core::disenchant::SMALL_GLOWING;
    use capital_core::item::{ItemInfo, Quality};
    use capital_core::merchant::MerchantOffer;
    let (e, m) = demo();
    let mut snap = e.db().latest_snapshot(&m).unwrap().unwrap();
    let good = snap.quotes.iter().filter(|q| q.sold_per_day.unwrap_or(0.0) >= 8.0 && q.market_value >= 1_000).max_by_key(|q| q.market_value).unwrap();
    let (item, value) = (good.item_id, good.market_value);
    // Nobody holds the good: what waits to be sold would take its share.
    let holders = e.db().characters().unwrap();
    for mut c in holders {
        c.holdings.retain(|h| h.item_id != item);
        c.updated_at += 1;
        e.db().upsert_character(&c).unwrap();
    }
    let mut helm = ItemInfo::named(990_500, "Demo Helm");
    helm.quality = Some(Quality::Rare);
    helm.class_name = Some("Armor".into());
    helm.item_level = Some(33);
    helm.equip_slot = Some("INVTYPE_HEAD".into());
    helm.vendor_sell = Some(900);
    let shard = ItemInfo::named(SMALL_GLOWING, "Small Glowing Shard");
    e.db().upsert_items(&[helm, shard], NOW).unwrap();
    let q = |item_id, price, quantity: u64, sold| capital_core::auctions::PriceQuote {
        item_id,
        variant: String::new(),
        min_buyout: price,
        market_value: price,
        median: price,
        quantity,
        auctions: quantity as u32,
        sold_per_day: sold,
        change_24h: None,
        sale_rate: None,
        avg_sale: None,
        depth: vec![],
    };
    let mut h = q(990_500, 2_000, 1, Some(1.0));
    h.market_value = 3_000;
    h.median = 3_000;
    snap.quotes.push(h);
    snap.quotes.push(q(SMALL_GLOWING, 4_000, 30, Some(20.0)));
    snap.taken_at = NOW + 1;
    e.db().insert_snapshot(&snap, NOW + 1).unwrap();
    let offer = |npc_id, faction: &str| MerchantOffer {
        npc_id,
        merchant: format!("Supplier {npc_id} (demo)"),
        faction: Some(faction.into()),
        item_id: item,
        price: Some(value / 3),
        stack: 1,
        available: Some(1),
        favor: None,
        seen_at: NOW - 3_600,
    };
    e.db().upsert_merchant_offers(&[offer(4242, "alliance"), offer(4343, "horde")]).unwrap();
    (e, m, item)
}

/// The demo character at the end of its professions: no path to 300 keeps
/// its herbs and vials from sale.
fn no_path_left(e: &Engine) {
    let mut c = e.characters().unwrap().into_iter().find(|c| c.id == "demo-liraen").unwrap();
    for p in c.professions.iter_mut() {
        (p.rank, p.max_rank) = (300, 300);
    }
    c.updated_at += 1;
    e.db().upsert_character(&c).unwrap();
}

fn set_enchanting(e: &Engine, id: &str, rank: Option<u32>) {
    let mut c = e.db().characters().unwrap().into_iter().find(|c| c.id == id).unwrap();
    c.professions.retain(|p| p.name != "Enchanting");
    if let Some(rank) = rank {
        c.professions.push(capital_core::character::ProfessionSkill { name: "Enchanting".into(), rank, max_rank: 300, not_levelled: false });
    }
    c.updated_at += 1;
    e.db().upsert_character(&c).unwrap();
}

#[test]
fn the_trading_view_buys_from_this_sides_merchants_and_gear_to_disenchant() {
    let (e, m, item) = arbitrage_demo();
    let t = e.trading(&m, None, NOW).unwrap();
    assert_eq!(t.merchants_seen, 2);
    // The Alliance house: the Alliance merchant only, one left in stock.
    assert_eq!(t.merchant_resales.len(), 1, "{:?}", t.merchant_resales);
    let r = &t.merchant_resales[0];
    assert_eq!((r.item_id, r.npc_id, r.quantity, r.available), (item, 4242, 1, Some(1)));
    assert!(r.profit_unit > 0 && r.net_unit < r.sell_unit && r.profit == r.profit_unit);
    assert!(r.evidence.starts_with("Sales: ") && r.evidence.contains(" a day"), "{}", r.evidence);
    // The neutral house: either side's merchant.
    let neutral = e.trading(&m.with_house(House::Neutral), None, NOW).unwrap();
    assert!(neutral.merchant_resales.iter().all(|r| r.item_id == item));
    // The helm: its shard sells 20 a day, the player's share 5.
    let d = t.disenchant_deals.iter().find(|d| d.item_id == 990_500).expect("a deal to disenchant");
    assert_eq!((d.skill, d.item_level, d.quantity, d.cost, d.binding), (75, 33, 1, 2_000, capital_core::disenchant::SMALL_GLOWING));
    assert!(d.expected > d.max_unit && d.max_unit >= 2_000 && d.profit == d.expected - 2_000, "{d:?}");
    assert!(d.evidence.starts_with("Small Glowing Shard sales: 20 a day"), "{}", d.evidence);
    // Every deal is on the page whatever the characters' Enchanting.
    assert_eq!(t.enchanting, None);
}

#[test]
fn no_deal_to_disenchant_on_old_prices() {
    let (e, m, _) = arbitrage_demo();
    assert!(!e.trading(&m, None, NOW + 2 * 86_400).unwrap().disenchant_deals.is_empty());
    assert!(e.trading(&m, None, NOW + 2 * 86_400 + 60).unwrap().disenchant_deals.is_empty(), "the shard's price is over two days old");
}

#[test]
fn the_addon_gets_the_deals_its_character_can_disenchant_and_the_resales_apart() {
    let (e, m, item) = arbitrage_demo();
    let p = e.addon_payload(&m, Some("demo-liraen"), &[], NOW).unwrap();
    assert!(!p.deals.iter().any(|d| d.de), "no Enchanting, no deal to disenchant");
    assert!(!p.deals.iter().any(|d| d.item_id == item), "a merchant's good is never an auction purchase");
    assert_eq!(p.resales.iter().map(|r| (r.item_id, r.npc_id, r.quantity, r.available)).collect::<Vec<_>>(), vec![(item, 4242, 1, Some(1))]);
    let mine = p.characters.iter().find(|c| c.character_id == "demo-liraen").unwrap();
    assert_eq!(mine.resales, p.resales);
    set_enchanting(&e, "demo-liraen", Some(50));
    assert!(!e.addon_payload(&m, Some("demo-liraen"), &[], NOW).unwrap().deals.iter().any(|d| d.de), "skill 50, the helm needs 75");
    set_enchanting(&e, "demo-liraen", Some(75));
    let p = e.addon_payload(&m, Some("demo-liraen"), &[], NOW).unwrap();
    let de = p.deals.iter().find(|d| d.de).expect("skill 75 can");
    let t = e.trading(&m, None, NOW).unwrap();
    let d = t.disenchant_deals.iter().find(|d| d.item_id == 990_500).unwrap();
    assert_eq!((de.item_id, de.quantity, de.max_unit, de.sell_unit, de.vendor), (990_500, d.quantity, d.max_unit, d.expected, false));
    assert_eq!(t.enchanting, Some(75));
    let text = crate::addon_data::render(&p);
    assert!(text.contains(" de = true,") && text.contains("resales = {"), "{text}");
}

#[test]
fn todays_plan_names_the_resale_and_the_disenchant() {
    let (e, m, item) = arbitrage_demo();
    set_enchanting(&e, "demo-liraen", Some(300));
    let t = e.today(&m, Some("demo-liraen"), NOW).unwrap();
    let kinds: Vec<(&str, u32)> = t.lines.iter().map(|l| (l.kind.as_str(), l.item_id)).chain(t.left_out.iter().map(|l| (l.kind.as_str(), l.item_id))).collect();
    assert!(kinds.contains(&("resale", item)), "{kinds:?}");
    assert!(kinds.contains(&("disenchant", 990_500)), "{kinds:?}");
    let en = crate::settings::Settings::default();
    for l in t.lines.iter().filter(|l| l.kind == "resale" || l.kind == "disenchant") {
        assert!(l.why.starts_with(if l.kind == "resale" { "Buy from the merchant, sell at auction" } else { "Buy at auction and disenchant" }) || l.stop != "whole", "{}", l.why);
    }
    assert_eq!(crate::today::deal_why_for_test(&en), ("Buy from the merchant, sell at auction.".to_string(), "Buy at auction and disenchant: the value is an average.".to_string()));
    let it = crate::settings::Settings { language: "it".into(), ..Default::default() };
    assert_eq!(crate::today::deal_why_for_test(&it), ("Compra dal mercante, rivendi all'asta.".to_string(), "Compra all'asta e disincanta: il valore è una media.".to_string()));
    // Without Enchanting, no deal to disenchant in the plan.
    set_enchanting(&e, "demo-liraen", None);
    let t = e.today(&m, Some("demo-liraen"), NOW).unwrap();
    assert!(!t.lines.iter().any(|l| l.kind == "disenchant") && !t.left_out.iter().any(|l| l.kind == "disenchant"));
}

/// A SavedVariables file of the addon holding only `body` (the fictional
/// demo account's), as the client writes it.
fn addon_save(body: &str) -> String {
    format!("AzerothCapitalDB = {{ schema = 2, addon = \"0.28.0\", client = {{ interface = 16001, locale = \"enUS\", region = \"eu\" }},\n  {body}\n}}\n")
}

/// Whether today's plan (its lines and those left out) has a line of
/// `kind` for `item`.
fn planned(e: &Engine, m: &MarketKey, kind: &str, item: u32) -> bool {
    let t = e.today(m, Some("demo-liraen"), NOW).unwrap();
    t.lines.iter().map(|l| (l.kind.as_str(), l.item_id)).chain(t.left_out.iter().map(|l| (l.kind.as_str(), l.item_id))).any(|l| l == (kind, item))
}

/// The game client's word that a piece of gear cannot be disenchanted,
/// read by the addon in game and imported from its SavedVariables, takes
/// it out of the gear to buy and disenchant everywhere: the trading page,
/// today's plan, the addon's lists, the item's page. A catalogue writing
/// the item again later does not bring it back.
#[test]
fn gear_the_game_says_cannot_be_disenchanted_is_never_offered() {
    use capital_core::item::{ItemInfo, Quality};
    let (e, m, _) = arbitrage_demo();
    set_enchanting(&e, "demo-liraen", Some(300));
    let helm = 990_500;
    let offered = |e: &Engine| e.trading(&m, None, NOW).unwrap().disenchant_deals.iter().any(|d| d.item_id == helm);
    let sent = |e: &Engine| e.addon_payload(&m, Some("demo-liraen"), &[], NOW).unwrap().deals.iter().any(|d| d.de && d.item_id == helm);
    // By the engine's own tables, a blue helm to buy and disenchant.
    assert!(offered(&e) && sent(&e) && planned(&e, &m, "disenchant", helm));
    assert!(e.item_detail(&m, helm, NOW).unwrap().disenchant.is_some());
    // In game, its tooltip says it cannot be disenchanted.
    let save = addon_save(&format!("noDisenchant = {{ [{helm}] = \"1.60.1.71309\" }},"));
    e.import_saved_variables(&save, NOW).unwrap();
    assert!(!offered(&e), "not on the trading page");
    assert!(!planned(&e, &m, "disenchant", helm), "not in today's plan");
    assert!(!sent(&e), "not in the addon's lists");
    assert!(e.item_detail(&m, helm, NOW).unwrap().disenchant.is_none(), "no disenchant part on its page");
    // A catalogue writes it again, as gear: the game's word stays.
    let mut again = ItemInfo::named(helm, "Demo Helm");
    again.quality = Some(Quality::Rare);
    again.class_name = Some("Armor".into());
    again.item_level = Some(33);
    e.db().upsert_items(&[again], NOW).unwrap();
    assert!(!offered(&e) && !planned(&e, &m, "disenchant", helm));
    // The other items are as before: the merchant's good is still resold.
    assert!(!e.trading(&m, None, NOW).unwrap().merchant_resales.is_empty());
}

/// A catalogue of three merchants without a side noted: the first two sell
/// the same good, a copper apart.
fn three_merchants() -> capital_core::world::WorldCatalogue {
    use capital_core::world::{CatalogueMerchant, CatalogueOffer, WorldCatalogue};
    let build = "1.60.1.71346".to_string();
    let merchant = |npc_id, name: &str, map| CatalogueMerchant { npc_id, name: name.into(), side: None, map_id: Some(map), x: Some(61.0), y: Some(37.0), repairs: false, build: build.clone() };
    let offer = |npc_id, item_id, price| CatalogueOffer { npc_id, item_id, costs: vec![(5, price)], stack: 1, stock: None, build: build.clone() };
    WorldCatalogue {
        merchants: vec![merchant(77, "Everlook Vendor (demo)", 1452), merchant(78, "Elwynn Vendor (demo)", 1429), merchant(79, "Orgrimmar Vendor (demo)", 1454)],
        offers: vec![offer(77, 900_006, 59), offer(78, 900_006, 60), offer(79, 900_011, 300)],
        ..Default::default()
    }
}

/// Every character buys from the merchants it can be sent to: not from one
/// whose zone is over its level, nor in the other faction's land, and a
/// nearer one a copper dearer is not hidden by them; the one it has met,
/// wherever it stands. The game gets as many as the house takes, with a
/// purchase's price (its gold is counted there).
#[test]
fn a_character_is_sent_to_the_merchants_it_can_reach() {
    let (e, m) = demo();
    let mut c = e.characters().unwrap().into_iter().find(|c| c.id == "demo-liraen").unwrap();
    c.race = Some("Dwarf".into());
    c.money = 1_000;
    c.updated_at += 1;
    e.db().upsert_character(&c).unwrap();
    e.db().replace_world(&three_merchants()).unwrap();
    let art = |map_id, lo, hi| capital_core::routes::MapArt { map_id, levels: Some((lo, hi)), ..Default::default() };
    e.db().upsert_map_art(&[art(1452, 55, 60), art(1429, 1, 10)], NOW).unwrap();
    let merchants = |e: &Engine| {
        let p = e.addon_payload(&m, Some("demo-liraen"), &[], NOW).unwrap();
        let mine = p.characters.into_iter().find(|c| c.character_id == "demo-liraen").unwrap().resales;
        assert_eq!(p.resales, mine, "the list for a character the app does not know: the one in use's");
        let mut today: Vec<u32> = e.today(&m, Some("demo-liraen"), NOW).unwrap().lines.iter().filter(|l| l.kind == "resale").map(|l| l.item_id).collect();
        today.sort();
        (mine, today)
    };
    let of = |level| {
        let mut c = c.clone();
        c.level = level;
        c.updated_at += i64::from(level);
        e.db().upsert_character(&c).unwrap();
        merchants(&e)
    };
    // At 8: Elwynn's, a copper dearer, never Everlook's nor Orgrimmar's.
    let (mine, today) = of(8);
    assert_eq!(mine.iter().map(|r| (r.item_id, r.npc_id, r.spot, r.unmet)).collect::<Vec<_>>(), [(900_006, 78, Some((1429, 61.0, 37.0)), true)]);
    assert_eq!(today, [900_006]);
    // As many as the house takes, not as its gold pays: the game cuts them
    // with the gold it holds then, a purchase at a time.
    assert!(mine[0].lot == 60 && mine[0].stack == 1 && mine[0].quantity * 60 > 1_000, "{:?}", mine[0]);
    // At 55 Everlook is in reach; Orgrimmar never is for the Alliance.
    let (mine, _) = of(55);
    assert_eq!(mine.iter().map(|r| r.npc_id).collect::<Vec<_>>(), [77]);
    // The page of the bargains: any character of the house.
    assert_eq!(e.trading(&m, None, NOW).unwrap().merchant_resales.iter().map(|r| r.npc_id).collect::<Vec<_>>(), [77]);
    // One it has met counts wherever it stands, for it alone.
    use capital_core::merchant::{MerchantOffer, SeenOffer};
    let build = Some("1.60.1.71346".to_string());
    let offer = MerchantOffer { npc_id: 79, merchant: "Orgrimmar Vendor (demo)".into(), faction: None, item_id: 900_011, price: Some(300), stack: 1, available: None, favor: None, seen_at: NOW };
    e.db().upsert_merchant_offers(&[SeenOffer { offer: offer.clone(), build: build.clone(), character: Some("someone-else".into()) }]).unwrap();
    assert!(merchants(&e).0.iter().all(|r| r.npc_id != 79));
    e.db().upsert_merchant_offers(&[SeenOffer { offer, build, character: Some("demo-liraen".into()) }]).unwrap();
    assert!(merchants(&e).0.iter().any(|r| r.npc_id == 79 && !r.unmet), "{:?}", merchants(&e).0);
}

/// The game client's word that an item binds when picked up, read by the
/// addon (its `items`, with the client build) and imported, takes it out of
/// the merchant resales and the bargains, in the trading page, today's plan
/// and the addon's lists, whatever a catalogue said or says later. Its
/// stack size, read the same way, is the item's.
#[test]
fn an_item_the_game_says_binds_when_picked_up_is_never_resold_nor_a_bargain() {
    use capital_core::item::{Binding, ItemInfo};
    let (e, m, good) = arbitrage_demo();
    let plan = e.today(&m, Some("demo-liraen"), NOW).unwrap();
    let bargain = plan.lines.iter().map(|l| (l.kind.as_str(), l.item_id)).chain(plan.left_out.iter().map(|l| (l.kind.as_str(), l.item_id))).find(|l| l.0 == "flip" && l.1 != good).map(|l| l.1).expect("a bargain in today's plan");
    let t = e.trading(&m, None, NOW).unwrap();
    assert!(t.merchant_resales.iter().any(|r| r.item_id == good), "resold from the merchant");
    assert!(t.flips.iter().any(|f| f.item_id == bargain), "a bargain on the trading page");
    assert!(planned(&e, &m, "resale", good));
    let p = e.addon_payload(&m, Some("demo-liraen"), &[], NOW).unwrap();
    assert!(p.resales.iter().any(|r| r.item_id == good) && p.deals.iter().any(|d| d.item_id == bargain && !d.de));
    // The catalogue says both trade freely.
    let free = |id| ItemInfo { binding: Some(Binding::None), max_stack: Some(20), ..ItemInfo::named(id, "") };
    e.db().upsert_items(&[free(good), free(bargain)], NOW).unwrap();
    // In game, the client says both bind when picked up, the good stacks to 5.
    let save = addon_save(&format!("items = {{ [{good}] = {{ v = 71309, b = 1, st = 5, t = {NOW} }}, [{bargain}] = {{ v = 71309, b = 1, st = 20, t = {NOW} }} }},"));
    e.import_saved_variables(&save, NOW).unwrap();
    let t = e.trading(&m, None, NOW).unwrap();
    assert!(!t.merchant_resales.iter().any(|r| r.item_id == good), "never resold");
    assert!(!t.flips.iter().any(|f| f.item_id == bargain), "never a bargain");
    assert!(!planned(&e, &m, "resale", good) && !planned(&e, &m, "flip", bargain), "nor in today's plan");
    let p = e.addon_payload(&m, Some("demo-liraen"), &[], NOW).unwrap();
    assert!(!p.resales.iter().any(|r| r.item_id == good) && !p.deals.iter().any(|d| d.item_id == bargain), "nor in the addon's lists");
    // A catalogue writes them again as free to trade: the game's word stays.
    e.db().upsert_items(&[free(good), free(bargain)], NOW).unwrap();
    assert!(e.trading(&m, None, NOW).unwrap().merchant_resales.iter().all(|r| r.item_id != good));
    let info = e.db().item(good).unwrap().unwrap();
    assert_eq!((info.binding, info.max_stack), (Some(Binding::OnPickup), Some(5)), "the client's stack size, one trip of {} units", capital_core::merchant::trip_units(info.max_stack));
    // A later client says the good no longer binds: resold again.
    let later = addon_save(&format!("items = {{ [{good}] = {{ v = 72000, b = 0, st = 5, t = {NOW} }} }},"));
    e.import_saved_variables(&later, NOW).unwrap();
    assert!(e.trading(&m, None, NOW).unwrap().merchant_resales.iter().any(|r| r.item_id == good), "a later client corrects it");
}

/// The demo's batch of Draught of Clarity made a recipe on a cooldown of
/// `secs` (as a cooldown read from the table would be), for a character
/// with 4g: one craft of it is no crumb for such a purse.
fn draught_on_a_cooldown(e: &Engine, secs: u32) {
    let mut r = e.db().recipes().unwrap().into_iter().find(|r| r.spell_id == 990_002).unwrap();
    r.cooldown_secs = Some(secs);
    e.db().upsert_recipes("demo", &[r], NOW).unwrap();
    let mut c = e.characters().unwrap().into_iter().find(|c| c.id == "demo-liraen").unwrap();
    c.money = 40_000;
    c.updated_at += 1;
    e.db().upsert_character(&c).unwrap();
}

/// Every line of today's plan, whatever its kind, carries the same
/// figures: the gold it ties up, its net with a band and a chance of a
/// loss or the evidence that says why not, its minutes or why they are
/// not measured, its days to cash or why not, its evidence in words.
#[test]
fn every_kind_of_line_has_every_figure_or_says_why_not() {
    // The resale and the gear to disenchant beside the demo's batch,
    // bargains, trades and sales.
    let (e, m, _) = arbitrage_demo();
    no_path_left(&e);
    set_enchanting(&e, "demo-liraen", Some(300));
    let mut plans = vec![e.today(&m, Some("demo-liraen"), NOW).unwrap()];
    // The batch on a cooldown: a line of its own.
    draught_on_a_cooldown(&e, 342_000);
    plans.push(e.today(&m, Some("demo-liraen"), NOW).unwrap());
    // And with the player's minutes measured (a long session: time does
    // not bind).
    let days: Vec<capital_core::record::PlayDay> = (0..8)
        .map(|i| capital_core::record::PlayDay { character_id: "demo-liraen".into(), day: NOW.div_euclid(capital_core::DAY) - i, seconds: 36_000, auction: 900, craft: 600, posts: 6, buys: 6, crafts: 20, hours: 1 << 21, ..Default::default() })
        .collect();
    e.db().upsert_play_time(&days).unwrap();
    plans.push(e.today(&m, Some("demo-liraen"), NOW).unwrap());
    let mut kinds = std::collections::BTreeSet::new();
    for (n, t) in plans.iter().enumerate() {
        for l in &t.lines {
            kinds.insert(l.kind.clone());
            let what = format!("plan {n}, {} {}: {l:?}", l.kind, l.name);
            // The gold it ties up.
            assert!(l.gold >= 0, "{what}");
            // Its net: the band and the chance of a loss with it, else the
            // mean and the evidence that says why there is none.
            let o = &l.outcome;
            if o.evidence.ranged() {
                assert!(o.p10.is_some() && o.p50.is_some() && o.p90.is_some() && o.p_loss.is_some(), "{what}");
            } else {
                assert!(o.p10.is_none() && o.p50.is_none() && o.p_loss.is_none(), "{what}");
            }
            assert!(!l.evidence_text.is_empty(), "{what}");
            // Its minutes, or the words that say why they are not measured;
            // the addon's estimated ones said so.
            assert!(l.minutes.is_some() || l.minutes_why.is_some(), "{what}");
            if let Some(why) = &l.minutes_why {
                let estimated = l.minutes.is_some();
                assert!(why.starts_with(if estimated { "estimate" } else { "not measured" }), "{what}");
            }
            if n < 2 && l.minutes.is_some() {
                assert!(l.minutes_why.is_some(), "no minutes measured yet, an estimate: {what}");
            }
            // Its days to cash, as the page that owns the line says them:
            // the wait behind the units on sale for what is listed here, the
            // stock advice's and the trades' days for theirs (said so), or
            // why not.
            let text = l.sell_text.as_deref().unwrap_or("");
            match l.kind.as_str() {
                "sell" => assert!(text.starts_with("Cash back") && text.contains("as in «Your stock»"), "{what}"),
                "carry" => assert!(text.starts_with("Cash back") && text.contains("as in «Cross-market»"), "{what}"),
                _ => assert!(text.starts_with("Sells ") || text.starts_with("Cash back: "), "{what}"),
            }
            assert!(l.sell_days.is_some() || text.contains("unknown") || text.contains("depend"), "{what}");
            // A cooldown: its value a day and its length, said an estimate.
            if l.kind == "cooldown" {
                assert!(l.per_day.is_some() && l.cooldown_secs == Some(342_000) && l.cooldown_estimated && l.why.starts_with("Cooldown ready: one craft every 95 h (estimated length), about "), "{what}");
            }
        }
    }
    // Where the minutes are measured, the trip and the merchant are not.
    for l in &plans[2].lines {
        assert_eq!(l.minutes.is_some(), !matches!(l.kind.as_str(), "carry" | "resale" | "disenchant"), "{} {:?}", l.kind, l.minutes_why);
    }
    for k in ["craft", "cooldown", "flip", "resale", "disenchant", "carry", "sell"] {
        assert!(kinds.contains(k), "{k} in {kinds:?}");
    }
    // A sale's days are the stock advice's, a trade's the cross-market's:
    // the figure of the page that owns the line.
    let stock = e.stock_advice(&m, NOW).unwrap();
    for l in plans[0].lines.iter().filter(|l| l.kind == "sell") {
        let a = stock.iter().find(|a| a.item_id == l.item_id).unwrap();
        assert_eq!(l.sell_days, a.days_to_sell);
    }
    // A bargain bought here waits behind the units on sale at the price it
    // is listed at, less those it buys, and the player's own: a batch's
    // rule.
    let settings = e.settings().unwrap();
    let book = crate::analysis::book_for(&e.db(), &settings, &m).unwrap().unwrap().1;
    let tv = e.trading(&m, None, NOW).unwrap();
    let mut checked = 0;
    for l in plans[0].lines.iter().filter(|l| l.kind == "flip") {
        let f = tv.flips.iter().find(|f| f.item_id == l.item_id).unwrap();
        let (ahead, _) = book.supply_ahead(l.item_id, f.sell_unit).unwrap();
        let own = e.planning_character(&m, None).unwrap().map_or(0, |c| {
            use capital_core::character::Location;
            c.stock(&[Location::Bags, Location::Bank, Location::Mail, Location::Auctions]).get(&l.item_id).copied().unwrap_or(0)
        });
        let ahead = ahead.saturating_sub(l.quantity) + own;
        let want = capital_core::planner::queue_days(ahead as f64, l.quantity as f64, book.sold_per_day(l.item_id).unwrap()).unwrap();
        assert!((l.sell_days.unwrap() - want).abs() < 1e-9, "{l:?}: {want}");
        assert!(l.sell_text.as_deref().unwrap().contains(&format!(": {ahead} on sale, ")), "{l:?}");
        checked += 1;
    }
    assert!(checked > 0, "a bargain in the demo's plan");
}

#[test]
fn a_ready_cooldown_is_an_action_of_its_own_and_one_on_its_way_says_when() {
    let (e, m) = demo();
    draught_on_a_cooldown(&e, 342_000);
    let t = e.today(&m, None, NOW).unwrap();
    let cd: Vec<_> = t.lines.iter().filter(|l| l.spell_id == 990_002).collect();
    assert_eq!(cd.len(), 1, "never counted as a batch as well: {:?}", t.lines.iter().map(|l| (&l.kind, l.spell_id)).collect::<Vec<_>>());
    let l = cd[0];
    assert_eq!((l.kind.as_str(), l.quantity), ("cooldown", 1));
    let profit = l.outcome.p50.unwrap_or(l.outcome.mean);
    let per_day = l.per_day.unwrap();
    assert!((per_day - (profit as f64 * 86_400.0 / 342_000.0).round() as i64).abs() <= 1, "a craft's profit over 95 hours: {per_day} of {profit}");
    assert!(l.cooldown_estimated && l.why.contains("(estimated length)"), "{}", l.why);
    // The length the game gave: no estimate.
    crate::terminal::keep_cooldown_lengths(&e.db(), &[(990_002, 172_800)].into_iter().collect()).unwrap();
    let t = e.today(&m, None, NOW).unwrap();
    let l = t.lines.iter().find(|l| l.spell_id == 990_002).unwrap();
    assert!(!l.cooldown_estimated && l.cooldown_secs == Some(172_800) && l.why.contains("one craft every 48 h (length read from the game)"), "{}", l.why);
    let it = Settings { language: "it".into(), ..e.settings().unwrap() };
    let t_it = e.today_with(&it, &m, None, NOW, false).unwrap();
    let l = t_it.lines.iter().find(|l| l.spell_id == 990_002).unwrap();
    assert!(l.why.starts_with("Cooldown pronto: una creazione ogni 48 h (durata letta dal gioco), circa "), "{}", l.why);
    // On its way: not an action today, it says when.
    let mut c = e.characters().unwrap().remove(0);
    c.cooldowns.insert(990_002, NOW + 14 * 3_600 - 100);
    c.updated_at += 1;
    e.db().upsert_character(&c).unwrap();
    let t = e.today(&m, None, NOW).unwrap();
    assert!(!t.lines.iter().any(|l| l.spell_id == 990_002));
    let out = t.left_out.iter().find(|o| o.kind == "cooldown" && o.name == "Draught of Clarity (demo)").expect("said when");
    assert_eq!((out.why_code.as_str(), out.why.as_str()), ("cooldown", "Cooldown ready in 14 hours."));
}

#[test]
fn when_time_binds_a_line_without_measured_minutes_is_left_out_and_said_so() {
    let (e, m) = demo();
    // Five minutes a session, the house's actions and the crafts timed.
    let days: Vec<capital_core::record::PlayDay> = (0..8)
        .map(|i| capital_core::record::PlayDay { character_id: "demo-liraen".into(), day: NOW.div_euclid(capital_core::DAY) - i, seconds: 300, auction: 900, craft: 600, posts: 6, buys: 6, crafts: 20, hours: 1 << 21, ..Default::default() })
        .collect();
    e.db().upsert_play_time(&days).unwrap();
    let t = e.today(&m, None, NOW).unwrap();
    assert!(t.binding == "time" || t.binding == "both", "{}", t.binding);
    assert!(t.lines.iter().all(|l| l.minutes.is_some()), "{:?}", t.lines.iter().map(|l| (&l.kind, l.minutes)).collect::<Vec<_>>());
    assert!(!t.lines.iter().any(|l| l.kind == "carry"));
    let out = t.left_out.iter().find(|o| o.kind == "carry").expect("the trades between houses are left out");
    assert_eq!(out.why_code, "untimed");
    assert!(out.why.starts_with("Minutes not measured (the trip between auction houses): "), "{}", out.why);
    assert!(t.per_hour.is_some(), "every line timed: gold an hour");
    // With time to spare, the trades are in, and the plan gives no gold an hour.
    let lots: Vec<capital_core::record::PlayDay> = days.into_iter().map(|d| capital_core::record::PlayDay { seconds: 36_000, ..d }).collect();
    e.db().upsert_play_time(&lots).unwrap();
    let t = e.today(&m, None, NOW).unwrap();
    assert!(t.lines.iter().any(|l| l.kind == "carry" && l.minutes.is_none()), "{:?}", t.lines.iter().map(|l| (&l.kind, l.minutes)).collect::<Vec<_>>());
    assert_eq!(t.per_hour, None, "a line whose minutes are not measured: no gold an hour");
}

/// A material of today's crafts never to be offered: no list of the app
/// offers a recipe that asks for it, nor the material itself; what a craft
/// already made was worth is still known.
#[test]
fn a_material_never_to_be_offered_leaves_every_list_made_of_recipes() {
    let (e, m) = demo();
    let who = Some("demo-liraen");
    let plan = e.production_plan(&m, who, None, true).unwrap();
    let spells_of = |i: u32| -> std::collections::HashSet<u32> { e.crafting_all(&m, who).unwrap().evaluations.iter().filter(|v| v.product_id == i || v.reagents.iter().any(|r| r.item_id == i)).map(|v| v.spell_id).collect() };
    let made: Vec<u32> = plan.crafts.iter().map(|c| c.spell_id).collect();
    let all = e.crafting_all(&m, who).unwrap();
    let herb = all.evaluations.iter().filter(|v| made.contains(&v.spell_id)).flat_map(|v| v.reagents.iter()).map(|r| r.item_id).find(|i| spells_of(*i).len() > 1).unwrap();
    let spells = spells_of(herb);
    // (Before: the plan, today, the recipes, their ranking and the reset's
    // stock craft with it.)
    let offered = |spell: u32| spells.contains(&spell);
    let lists = || {
        let plan = e.production_plan(&m, who, None, true).unwrap();
        let advice = e.stock_advice(&m, NOW).unwrap();
        let trades = e.cross_market(&m, who, NOW).unwrap();
        [
            ("production", plan.crafts.iter().filter(|c| offered(c.spell_id)).count() + plan.shopping.iter().filter(|s| s.item_id == herb).count()),
            ("today", e.today(&m, who, NOW).unwrap().lines.iter().filter(|l| offered(l.spell_id) || l.item_id == herb).count()),
            ("recipes", e.crafting(&m, who).unwrap().evaluations.iter().filter(|v| offered(v.spell_id)).count()),
            ("ranking", e.recipe_ranking(&m, who, NOW).unwrap().recipes.iter().filter(|r| offered(r.eval.spell_id)).count()),
            ("reset", e.reset_stock(&m, NOW).unwrap().lines.iter().filter(|l| offered(l.spell_id)).count()),
            ("stock", advice.iter().filter(|a| a.item_id == herb || a.craft.as_ref().is_some_and(|c| offered(c.spell_id))).count()),
            ("trades", trades.opportunities.iter().filter(|o| o.item_id == herb).count() + trades.stock.iter().filter(|o| o.item_id == herb).count()),
        ]
    };
    let before = lists();
    assert!(before.iter().filter(|(_, n)| *n > 0).count() >= 5, "{before:?}");
    e.set_item_excluded(herb, true).unwrap();
    assert_eq!(lists().iter().filter(|(_, n)| *n > 0).collect::<Vec<_>>(), Vec::<&(&str, usize)>::new());
    assert!(e.crafting_all(&m, who).unwrap().evaluations.iter().any(|v| offered(v.spell_id)), "what a craft made was worth");
    e.set_item_excluded(herb, false).unwrap();
    assert_eq!(lists(), before);
}

#[test]
fn a_next_move_can_be_skipped_for_today_or_its_item_never_offered() {
    let (e, m) = demo();
    let t = e.today(&m, Some("demo-liraen"), NOW).unwrap();
    let first = t.lines[t.next.unwrap()].clone();
    // Skipped for today: another line is the next move; tomorrow it may
    // come back.
    e.skip_move(&first.key, NOW).unwrap();
    let t = e.today(&m, Some("demo-liraen"), NOW).unwrap();
    assert_ne!(t.next.map(|i| t.lines[i].key.clone()), Some(first.key.clone()));
    assert!(t.lines.iter().any(|l| l.key == first.key), "still in the plan");
    let tomorrow = e.today(&m, Some("demo-liraen"), NOW + 86_400).unwrap();
    assert_eq!(tomorrow.next.map(|i| tomorrow.lines[i].key.clone()), Some(first.key.clone()));
    // Never this item: out of the plan, listed with its name, and out of
    // the addon's lists; allowed again, back.
    e.set_item_excluded(first.item_id, true).unwrap();
    let t = e.today(&m, Some("demo-liraen"), NOW + 86_400).unwrap();
    assert!(t.lines.iter().all(|l| l.item_id != first.item_id));
    assert_eq!(t.excluded.iter().map(|x| (x.item_id, x.name.as_str())).collect::<Vec<_>>(), vec![(first.item_id, first.name.as_str())]);
    let p = e.addon_payload(&m, Some("demo-liraen"), &[], NOW).unwrap();
    assert_eq!(p.excluded, vec![first.item_id]);
    e.set_item_excluded(first.item_id, false).unwrap();
    let t = e.today(&m, Some("demo-liraen"), NOW + 86_400).unwrap();
    assert!(t.lines.iter().any(|l| l.item_id == first.item_id) && t.excluded.is_empty());
}

/// "Never this item" in game and in the app are one list: of the two
/// choices on an item, the latest wins, and the addon is told when each was
/// made.
#[test]
fn never_this_item_in_game_and_in_the_app_are_one_list() {
    let (e, m) = demo();
    let now = crate::analysis::wall_clock();
    let save = |list: &str| format!("AzerothCapitalDB = {{ schema = 2, never = {{ {list} }}, characters = {{}} }}");
    // Left out in game, and one allowed again that was never left out.
    e.import_saved_variables(&save(&format!("[2447] = {}, [765] = {}", now - 100, -(now - 100))), now).unwrap();
    assert_eq!(e.settings().unwrap().excluded_items, vec![2447]);
    let p = e.addon_payload(&m, Some("demo-liraen"), &[], now).unwrap();
    assert_eq!((p.excluded.clone(), p.excluded_at.clone()), (vec![2447], vec![(765, now - 100), (2447, now - 100)]));
    // Allowed again in the app: the same save, read again, changes nothing.
    e.set_item_excluded(2447, false).unwrap();
    e.import_saved_variables(&save(&format!("[2447] = {}", now - 100)), now).unwrap();
    assert!(e.settings().unwrap().excluded_items.is_empty(), "the app's later choice stands");
    // Left out in the app, allowed again in game later.
    e.set_item_excluded(765, true).unwrap();
    let at = e.excluded_at().unwrap()[&765];
    e.import_saved_variables(&save(&format!("[765] = {}", -(at + 5))), at + 10).unwrap();
    assert!(e.settings().unwrap().excluded_items.is_empty(), "the game's later choice stands");
    // A clock years ahead does not win for ever.
    e.import_saved_variables(&save("[2447] = 99999999999"), at + 20).unwrap();
    assert_eq!(e.excluded_at().unwrap()[&2447], at + 20);
}

#[test]
fn the_next_step_is_the_line_that_earns_most_and_the_game_gets_its_words() {
    let (e, m) = demo();
    let t = e.today(&m, Some("demo-liraen"), NOW).unwrap();
    let i = t.next.unwrap();
    // Of the lines with no sign of doubt, the most gold for each minute.
    let rate = |l: &crate::TodayLine| crate::today::move_rate(l).filter(|_| l.doubt.is_empty()).unwrap_or(f64::MIN);
    assert!(t.lines[i].doubt.is_empty());
    assert!(t.lines.iter().all(|l| rate(l) <= rate(&t.lines[i])));
    assert!(t.lines[..i].iter().all(|l| rate(l) < rate(&t.lines[i])), "the first of equals");
    let l = &t.lines[i];
    let facts = t.next_facts.as_deref().unwrap();
    assert!(facts.contains("loses") || facts.contains("first estimate"), "{facts}");
    let en = e.settings().unwrap();
    assert_eq!(t.next_text.as_deref(), Some(crate::today::move_words(&en, l).as_str()));
    if l.kind == "sell" {
        assert_eq!(t.next_text.as_deref(), Some(format!("Sell {}× {}", l.quantity, l.name).as_str()));
    }
    let p = e.addon_payload(&m, Some("demo-liraen"), &[], NOW).unwrap();
    let mine = p.characters.iter().find(|c| c.character_id == "demo-liraen").unwrap();
    let step = mine.next.as_ref().unwrap();
    assert_eq!((step.kind.as_str(), step.item_id, step.quantity, step.text.as_str()), (l.kind.as_str(), l.item_id, l.quantity, t.next_text.as_deref().unwrap()));
    let text = crate::addon_data::render(&p);
    assert!(text.contains(&format!("first = {{ k = \"{}\", i = {}, ", l.kind, l.item_id)), "{text}");
    // In Italian, the app's words.
    let it = Settings { language: "it".into(), ..e.settings().unwrap() };
    let t = e.today_with(&it, &m, Some("demo-liraen"), NOW, false).unwrap();
    assert_eq!(t.next_text.as_deref(), Some(crate::today::move_words(&it, &t.lines[t.next.unwrap()]).as_str()));
    // Nothing to do: no step.
    let empty = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
    let t = empty.today(&empty.settings().unwrap().market(), None, NOW).unwrap();
    assert_eq!((t.next, t.next_text), (None, None));
}

#[test]
fn a_merchants_offer_holds_under_the_newest_build_at_the_characters_own_price() {
    use capital_core::merchant::{MerchantOffer, SeenOffer};
    let (e, m, item) = arbitrage_demo();
    let resale = |e: &Engine| e.today(&m, Some("demo-liraen"), NOW).unwrap().lines.into_iter().find(|l| l.kind == "resale");
    let latest = resale(&e).expect("the resale");
    // The demo character saw that merchant itself, earlier, for less
    // (a reputation discount): its own price.
    let base = e.db().merchant_offers().unwrap().into_iter().find(|o| o.npc_id == 4242).unwrap();
    let own = SeenOffer { offer: MerchantOffer { price: Some(base.price.unwrap() - 500), seen_at: NOW - 7_200, ..base.clone() }, build: None, character: Some("demo-liraen".into()) };
    e.db().upsert_merchant_offers(&[SeenOffer::from(base.clone()), own]).unwrap();
    assert_eq!(e.db().merchant_offers().unwrap().iter().find(|o| o.npc_id == 4242).unwrap().price, base.price, "for nobody in particular: the latest");
    assert_eq!(e.db().merchant_offers_of("demo-liraen").unwrap().iter().find(|o| o.npc_id == 4242).unwrap().price, Some(base.price.unwrap() - 500));
    let mine = resale(&e).expect("the resale at its own price");
    assert_eq!((mine.item_id, mine.quantity), (item, latest.quantity));
    assert_eq!(mine.gold, latest.gold - 500 * latest.quantity as i64, "{} {}", mine.gold, latest.gold);
    // A newer client build than the one the offers were seen under: the
    // merchant's prices may have changed, nothing is used until seen again.
    e.db().note_client_build("1.60.1").unwrap();
    assert!(resale(&e).is_none(), "offers seen before builds were kept");
    let again = SeenOffer { offer: MerchantOffer { seen_at: NOW - 60, ..base.clone() }, build: Some("1.60.1.71309".into()), character: Some("demo-liraen".into()) };
    e.db().upsert_merchant_offers(&[again]).unwrap();
    assert!(resale(&e).is_some(), "seen again under this build");
    e.db().note_client_build("1.60.0").unwrap();
    assert!(resale(&e).is_some(), "an older client noted later changes nothing");
    e.db().note_client_build("1.60.2").unwrap();
    assert!(resale(&e).is_none(), "the client moved on");
    assert!(e.trading(&m, None, NOW).unwrap().merchant_resales.is_empty() && e.db().merchant_offers().unwrap().is_empty(), "nor on the Bargains page, nor for the path's recipes");
}


/// `fixtures/parity.lua`'s `farm_hour`: a measured pace and the gold an
/// hour it makes, and a session's loot at a house (the addon's
/// Sessions.lua and World.lua answer the same).
#[test]
fn gold_an_hour_answers_as_in_the_addon() {
    use capital_core::session::{gold_per_hour, loot_value, pace, per_hour, PacedSource};
    use capital_core::world::FarmItem;
    use capital_savedvars::lua::LuaTable;
    let file = capital_savedvars::lua::parse_file(include_str!("../../../fixtures/parity.lua")).unwrap();
    let parity = file.get("Parity").and_then(|v| v.as_table()).unwrap();
    let cases: Vec<LuaTable> = parity.get("farm_hour").and_then(|v| v.as_table()).unwrap().entries.values().filter_map(|v| v.as_table()).cloned().collect();
    assert!(cases.len() >= 10);
    let int = |t: &LuaTable, k: &str| t.get(k).and_then(|v| v.as_i64());
    let num = |t: &LuaTable, k: &str| t.get(k).and_then(|v| v.as_f64());
    let rows = |t: &LuaTable, k: &str| -> Vec<LuaTable> { t.get(k).and_then(|v| v.as_table()).map(|l| (1..=l.len() as i64).filter_map(|i| l.get_index(i).and_then(|v| v.as_table()).cloned()).collect()).unwrap_or_default() };
    for c in &cases {
        if c.get("sources").is_some() {
            let sources: Vec<PacedSource> = rows(c, "sources")
                .iter()
                .map(|s| {
                    let p = pace(int(s, "n").unwrap() as u64, int(s, "seconds").unwrap());
                    match (p, num(s, "pace")) {
                        (Some(a), Some(b)) => assert!((a - b).abs() < 1e-9, "{c:?}: {a}"),
                        (a, b) => assert_eq!(a, b, "{c:?}"),
                    }
                    PacedSource { count: int(s, "n").unwrap() as u64, active_secs: int(s, "seconds").unwrap(), per_kill: int(s, "per_kill").unwrap(), cap_kills: int(s, "cap_kills").map(|k| k as u64), after_cap: int(s, "after_cap") }
                })
                .collect();
            assert_eq!(gold_per_hour(&sources), int(c, "per_hour"), "{c:?}");
        } else {
            let items: Vec<FarmItem> = rows(c, "loot")
                .iter()
                .map(|r| FarmItem {
                    quantity: int(r, "units").unwrap() as u64,
                    ask: int(r, "ask"),
                    sold_per_day: num(r, "sold"),
                    merchant: int(r, "vendor"),
                    deposits_lost: int(r, "lost").unwrap_or(0),
                    bound: r.get("bound").and_then(|v| v.as_bool()).unwrap_or(false),
                    quest: r.get("quest").and_then(|v| v.as_bool()).unwrap_or(false),
                    ..Default::default()
                })
                .collect();
            let v = loot_value(&items, int(c, "coins").unwrap(), int(c, "cut").unwrap() as u32, num(c, "max_share").unwrap());
            assert_eq!((v.value, i64::from(v.unpriced)), (int(c, "value").unwrap(), int(c, "unpriced").unwrap()), "{c:?}");
            assert_eq!(per_hour(v.value, int(c, "seconds").unwrap()), int(c, "per_hour"), "{c:?}");
        }
    }
}

/// Vendor flipping (capital-core vendor_flip.rs) answers the cases of
/// `fixtures/parity.lua`'s `vendor_flip` as the addon's Vendor.lua does
/// (addon/tests/test_parity.lua): the opportunities, their order, the
/// purchases the gold pays for, whether the search finished.
#[test]
fn vendor_flipping_answers_the_shared_cases_as_the_addon_does() {
    use capital_core::vendor_flip::{optimize, opportunities, Kind, Listing};
    use capital_savedvars::lua::{LuaTable, LuaValue};
    let text = include_str!("../../../fixtures/parity.lua");
    let file = capital_savedvars::lua::parse_file(text).unwrap();
    let parity = file.get("Parity").and_then(|v| v.as_table()).unwrap();
    let cases: Vec<LuaTable> = parity.get("vendor_flip").and_then(|v| v.as_table()).unwrap().entries.values().filter_map(|v| v.as_table()).cloned().collect();
    assert!(cases.len() >= 8);
    let at = |t: &LuaTable, i: i64| t.get_index(i).and_then(LuaValue::as_i64);
    let text_at = |t: &LuaTable, i: i64| t.get_index(i).and_then(LuaValue::as_str).unwrap_or("").to_string();
    let list = |t: &LuaTable, k: &str| t.get(k).and_then(|v| v.as_table()).map(|t| t.entries.values().filter_map(|v| v.as_table()).cloned().collect::<Vec<_>>()).unwrap_or_default();
    for (n, c) in cases.iter().enumerate() {
        let listings: Vec<Listing> = list(c, "listings")
            .iter()
            .map(|l| Listing { item_id: at(l, 1).unwrap() as u32, variant: text_at(l, 2), units: at(l, 3).unwrap() as u64, buyout: at(l, 4).unwrap() })
            .collect();
        let prices = c.get("prices").and_then(|v| v.as_table()).unwrap();
        let commodity = c.get("commodity").and_then(|v| v.as_table()).unwrap();
        let stack = c.get("stack").and_then(|v| v.as_table()).unwrap();
        let groups = opportunities(
            &listings,
            |i, k| prices.get(&format!("{i}|{k}")).and_then(LuaValue::as_i64),
            |i, k| k.is_empty() && commodity.get_index(i64::from(i)).and_then(LuaValue::as_bool) == Some(true),
        );
        let expect = c.get("expect").and_then(|v| v.as_table()).unwrap();
        let want = list(expect, "groups");
        assert_eq!(groups.len(), want.len(), "case {n}: groups");
        for (g, w) in groups.iter().zip(&want) {
            let kind = if g.kind == Kind::Commodity { "commodity" } else { "item" };
            assert_eq!(
                (i64::from(g.item_id), g.variant.clone(), kind.to_string(), g.units as i64, g.cost, g.profit, g.roi_bps, g.cheapest),
                (at(w, 1).unwrap(), text_at(w, 2), text_at(w, 3), at(w, 4).unwrap(), at(w, 5).unwrap(), at(w, 6).unwrap(), at(w, 7).unwrap(), at(w, 8).unwrap()),
                "case {n}"
            );
        }
        let budget = c.get("budget").and_then(LuaValue::as_i64).unwrap();
        let slots = c.get("slots").and_then(LuaValue::as_i64).map(|s| s as u64);
        let nodes = c.get("nodes").and_then(LuaValue::as_i64).map(|s| s as u32);
        let plan = optimize(&groups, budget, slots, |i| stack.get_index(i64::from(i)).and_then(LuaValue::as_i64).unwrap_or(1) as u64, nodes);
        let ep = expect.get("plan").and_then(|v| v.as_table()).unwrap();
        let b = |k: &str| ep.get(k).and_then(LuaValue::as_bool).unwrap();
        let i = |k: &str| ep.get(k).and_then(LuaValue::as_i64).unwrap();
        assert_eq!((plan.units as i64, plan.cost, plan.profit, plan.optimal, plan.all), (i("n"), i("c"), i("p"), b("optimal"), b("all")), "case {n}: plan");
        let picks: Vec<(i64, String, i64, i64, i64)> = plan.picks.iter().map(|(gi, pk)| (i64::from(groups[*gi].item_id), groups[*gi].variant.clone(), pk.units as i64, pk.cost, pk.profit)).collect();
        let want: Vec<(i64, String, i64, i64, i64)> = list(ep, "picks").iter().map(|w| (at(w, 1).unwrap(), text_at(w, 2), at(w, 3).unwrap(), at(w, 4).unwrap(), at(w, 5).unwrap())).collect();
        assert_eq!(picks, want, "case {n}: purchases");
        assert!(plan.cost <= budget.max(0) && plan.profit >= 0);
    }
}

#[test]
fn a_plan_line_says_how_the_last_advice_of_its_item_went() {
    let (e, m) = demo();
    let t = e.today(&m, None, NOW).unwrap();
    // The demo's batch of Draught of Clarity closed on 30 November: its
    // line says what it forecast and what it made.
    let craft = t.lines.iter().find(|l| l.kind == "craft" && l.item_id == 900_005).expect("the demo's batch");
    assert_eq!(craft.last_time.as_deref(), Some("Last time (30 November): expected +1g 22s, made +1g 49s; sold 8 of 8"));
    // Only from the player's own closed advice of the same kind and item.
    let last = e.last_times(&m.id(), "en", NOW).unwrap();
    for l in &t.lines {
        let kind = if l.kind == "cooldown" { "craft" } else { l.kind.as_str() };
        assert_eq!(l.last_time.as_ref(), last.get(&(kind.to_string(), l.item_id)), "{} {}", l.kind, l.name);
    }
    assert!(t.lines.iter().any(|l| l.last_time.is_none()), "a line with no past says nothing");
    // Another market has no past.
    let other = m.with_house(capital_core::market::House::ALL.into_iter().find(|h| *h != m.house).unwrap());
    assert!(e.last_times(&other.id(), "en", NOW).unwrap().is_empty());
    // In Italian.
    let it = e.last_times(&m.id(), "it", NOW).unwrap();
    assert_eq!(it.get(&("craft".to_string(), 900_005)).map(String::as_str), Some("L'ultima volta (30 novembre): previsti +1g 22s, fatti +1g 49s; venduti 8 su 8"));
}

#[test]
fn the_last_time_words_say_a_loss_the_time_and_nothing_when_nothing_is_known() {
    use capital_core::record::{AdviceForecast, AdviceOutcome, AdviceRecord};
    use crate::advice_log::last_time_words;
    let at = 20_808 * capital_core::DAY; // 21 December 2026
    let a = AdviceRecord {
        id: 1,
        made_at: at,
        market: String::new(),
        character_id: String::new(),
        kind: "craft".into(),
        item_id: 1,
        spell_id: 0,
        quantity: 10.0,
        price: None,
        duration: None,
        gold: None,
        forecast: AdviceForecast { p50: Some(30_000), ..Default::default() },
        state: "closed".into(),
    };
    // Half the crafts done: half the forecast; a loss written with its sign.
    let o = AdviceOutcome { done: 5.0, posted: 10, sold: 6, hours_to_sell: Some(9.4), realised: Some(-4_520), ..Default::default() };
    assert_eq!(last_time_words(&a, &o, "en").as_deref(), Some("Last time (21 December): expected +1g 50s, made −45s 20c; sold 6 of 10 in about 9 h"));
    assert_eq!(last_time_words(&a, &o, "it").as_deref(), Some("L'ultima volta (21 dicembre): previsti +1g 50s, fatti −45s 20c; venduti 6 su 10 in circa 9 h"));
    // Days, a sale with no profit known, nothing at all.
    let sell = AdviceRecord { kind: "sell".into(), forecast: AdviceForecast::default(), ..a.clone() };
    let o = AdviceOutcome { posted: 4, sold: 4, hours_to_sell: Some(50.0), ..Default::default() };
    assert_eq!(last_time_words(&sell, &o, "en").as_deref(), Some("Last time (21 December): sold 4 of 4 in about 2 days"));
    let o = AdviceOutcome { posted: 4, sold: 4, hours_to_sell: Some(30.0), ..Default::default() };
    assert_eq!(last_time_words(&sell, &o, "it").as_deref(), Some("L'ultima volta (21 dicembre): venduti 4 su 4 in circa un giorno"));
    assert_eq!(last_time_words(&sell, &AdviceOutcome::default(), "en"), None);
}

/// Every line of today's plan says, for both levels of detail, the action
/// in a few words, how far to trust it (by the one rule) and why, the panel
/// behind it in four parts, and each advanced figure or why it is not
/// known: never a figure made up for what is sold elsewhere.
#[test]
fn todays_lines_answer_in_words_and_say_why_a_figure_is_unknown() {
    use crate::today_detail::reliability;
    let (e, m, _) = arbitrage_demo();
    set_enchanting(&e, "demo-liraen", Some(300));
    let t = e.today(&m, Some("demo-liraen"), NOW).unwrap();
    assert!(t.lines.len() >= 3, "{:?}", t.lines.iter().map(|l| &l.kind).collect::<Vec<_>>());
    for l in &t.lines {
        let at = format!("{} {}", l.kind, l.name);
        assert!(!l.advice.is_empty() && !l.sell_when.is_empty() && !l.reliability_text.is_empty(), "{at}");
        assert_eq!(l.reliability, reliability(&l.outcome, &l.doubt, l.sell_days).0.as_str(), "{at}");
        if !l.doubt.is_empty() {
            assert_eq!(l.reliability, "low", "{at}: a line to check is never trusted");
        }
        let x = &l.explain;
        assert!(!x.why.is_empty() && !x.earn.is_empty() && !x.reliable.is_empty() && !x.fresh.is_empty(), "{at}");
        assert!(x.reliable[0].starts_with(&format!("Reliability {}: ", l.reliability)), "{at}: {}", x.reliable[0]);
        assert!(x.fresh[0].starts_with("This house's prices: updated "), "{at}: {:?}", x.fresh);
        // A figure, or why not: never both, never neither.
        assert!(l.roi.is_some() != l.roi_why.is_some() && l.roi.is_some() == (l.gold > 0), "{at}");
        assert!(l.sold_per_day.is_some() != l.sold_per_day_why.is_some(), "{at}");
        assert!(l.on_sale.is_some() != l.on_sale_why.is_some(), "{at}");
        assert!(l.sell_24h.is_some() != l.sell_24h_why.is_some(), "{at}");
        assert!(l.sell_24h.map_or(true, |p| (0.0..=1.0).contains(&p)), "{at}");
        // What is sold at the other house, or as dust, has no figure of this one.
        if l.kind == "carry" || l.kind == "disenchant" {
            assert!(l.sold_per_day.is_none() && l.on_sale.is_none() && l.sell_24h.is_none(), "{at}");
        }
        // What would change it: the price it counts on and where it stops
        // paying, for what is sold here; the most to pay for a purchase.
        assert_eq!(l.sell_at.is_some(), l.on_sale.is_some(), "{at}");
        if let (Some(price), Some(even)) = (l.sell_at, l.even) {
            let coins = |c| crate::analysis::coins("en", c);
            assert!(0 < even && even < price, "{at}: {even} {price}");
            assert!(x.change.iter().any(|c| c.contains(&format!("counts on {} each; under about {} ", coins(price), coins(even)))), "{at}: {:?}", x.change);
        }
        assert_eq!(l.buy_max.is_some(), x.change.iter().any(|c| c.starts_with("The purchase price: above ")), "{at}: {:?}", x.change);
        if l.kind == "flip" || l.kind == "resale" {
            assert!(l.buy_max.is_some() && l.advice.contains(&crate::analysis::coins("en", l.buy_max.unwrap())), "{at}: {}", l.advice);
        }
    }
    assert!(t.lines.iter().any(|l| l.sell_24h.is_some() && l.sold_per_day.is_some() && l.on_sale.is_some()), "a line sold here has its figures");
    if let Some(i) = t.next {
        assert!(t.lines[i].explain.why.iter().any(|w| w.starts_with("It is the next move")), "{:?}", t.lines[i].explain.why);
    }
    // The data under the plan: the demo's, said so.
    let d = &t.data;
    assert!(d.demo && d.price_source == "demo" && d.sales_source == "demo", "{d:?}");
    assert_eq!(d.market, "EU · Normal · Alliance");
    assert!(d.updated_at.is_some() && d.own_at.is_some() && d.word == "fair", "{d:?}");
    assert!(d.sources.iter().any(|s| s.starts_with("Prices: demo data")) && d.own_text.starts_with("Liraen (demo): read by the addon"), "{:?}", d.sources);
    // A fresh engine: no prices, no character, said so.
    let fresh = Engine::in_memory(Arc::new(capital_sources::http::MockClient::new())).unwrap();
    let m = fresh.settings().unwrap().market();
    let d = fresh.today(&m, None, NOW).unwrap().data;
    assert_eq!((d.word.as_str(), d.updated_at, d.age_text.as_str()), ("poor", None, "never"));
    assert_eq!(d.reasons[0], "no prices of this house");
    assert_eq!(d.own_text, "Your character: not read by the addon yet");
}

/// A published market data index (plain JSON: the reader takes it gzipped
/// or not) naming item `id` in English and the given languages.
fn names_index(id: u32, english: &str, it: Option<&str>, de: Option<&str>) -> String {
    let mut index = capital_sources::marketdata::Index { version: capital_sources::marketdata::VERSION, ..Default::default() };
    index.items.insert(
        id,
        capital_sources::marketdata::ItemMeta {
            name: Some(english.into()),
            name_it: it.map(Into::into),
            name_de: de.map(Into::into),
            name_fr: Some("Étoffe de lin".into()),
            ..Default::default()
        },
    );
    serde_json::to_string(&index).unwrap()
}

#[test]
fn item_names_in_other_languages_come_from_the_published_market_data_once_a_day() {
    use capital_sources::marketdata::PUBLISHED_INDEX;
    let mock = Arc::new(MockClient::new());
    mock.route(PUBLISHED_INDEX, 200, names_index(2589, "Linen Cloth", Some("Stoffa di Lino"), Some("Leinenstoff")));
    let e = engine_with(mock.clone());
    assert_eq!(e.refresh_item_names(NOW, false).unwrap(), 3, "Italian, German and French; English stays the catalogue's");
    assert_eq!(e.db().item_names("de").unwrap()[&2589], "Leinenstoff");
    assert_eq!(e.db().item_names("fr").unwrap()[&2589], "Étoffe de lin");
    assert!(e.db().item_names("es").unwrap().is_empty());
    assert_eq!(e.refresh_item_names(NOW + 3_600, false).unwrap(), 0, "once a day");
    assert_eq!(e.refresh_item_names(NOW + capital_core::DAY + 1, false).unwrap(), 3);
    assert_eq!(mock.requests.lock().unwrap().len(), 2);
    // A failure is tried again a few minutes later, not at once.
    let down = Arc::new(MockClient::new());
    down.route(PUBLISHED_INDEX, 500, "");
    let e = engine_with(down.clone());
    assert!(e.refresh_item_names(NOW, false).is_err());
    assert_eq!(e.refresh_item_names(NOW + 60, false).unwrap(), 0);
    assert!(e.refresh_item_names(NOW + 3_600, false).is_err());
    assert_eq!(down.requests.lock().unwrap().len(), 2);
    // The recipes' daily round brings them along.
    let mock = Arc::new(MockClient::new());
    mock.route("https://umbralmarket.com/api/forever/v1/recipes", 200, include_str!("../../../fixtures/umbral/recipes.json"));
    mock.route(PUBLISHED_INDEX, 200, names_index(2589, "Linen Cloth", Some("Stoffa di Lino"), None));
    let e = engine_with(mock);
    assert!(e.refresh_recipes(NOW, false).unwrap() > 0);
    assert_eq!(e.db().item_names("it").unwrap()[&2589], "Stoffa di Lino");
}

#[test]
fn the_market_search_matches_the_app_language_and_english() {
    let (e, m) = demo();
    let rows = e.market_table(&m, "", MarketSort::Name, 50, NOW).unwrap().rows;
    let item = rows.iter().find(|r| r.name.starts_with("Starsilk")).cloned().expect("a demo item");
    let english = item.name.clone();
    let index: capital_sources::marketdata::Index =
        serde_json::from_str(&names_index(item.item_id, &english, Some("Seta più fine (prova)"), Some("Feinste Sternenseide (Probe)"))).unwrap();
    assert_eq!(e.import_item_names(&index, NOW).unwrap(), 3);
    let find = |q: &str| e.market_table(&m, q, MarketSort::Name, 50, NOW).unwrap().rows.into_iter().find(|r| r.item_id == item.item_id);
    // English: as before, English names only.
    let mut s = e.settings().unwrap();
    s.language = "en".into();
    s.language_auto = false;
    e.save_settings(&s).unwrap();
    assert_eq!(find("starsilk").map(|r| r.name), Some(english.clone()));
    assert!(find("seta").is_none(), "an Italian name is not searched in English");
    // Italian: the Italian name shown, both searched, accents folded.
    s.language = "it".into();
    e.save_settings(&s).unwrap();
    assert_eq!(find("").map(|r| r.name).as_deref(), Some("Seta più fine (prova)"));
    assert!(find("seta").is_some() && find("PIU FINE").is_some() && find("starsilk").is_some(), "the player's language and English");
    assert!(find("sternenseide").is_none(), "not a third language");
    assert_eq!(find(&item.item_id.to_string()).map(|r| r.item_id), Some(item.item_id), "an id as before");
    // An item with no name in the language: its English one.
    assert!(e.market_table(&m, "", MarketSort::Name, 50, NOW).unwrap().rows.iter().any(|r| r.item_id != item.item_id && r.name.ends_with("(demo)")));
    // German, when the engine speaks it (its catalogue built in).
    if crate::i18n::is_language("de") {
        s.language = "de".into();
        e.save_settings(&s).unwrap();
        assert_eq!(find("feinste sternenseide").map(|r| r.name).as_deref(), Some("Feinste Sternenseide (Probe)"));
        assert!(find("starsilk").is_some());
    }
    assert_eq!(crate::views::fold("Étoffe Königsblut Größe Paño Œil"), "etoffe konigsblut grosse pano oeil");
}

/// The diagnostics file: what helps a diagnosis is there; no secret and
/// nothing personal is, on a store seeded with both.
#[test]
fn the_diagnostics_hold_no_secret_and_no_name() {
    let dir = tempfile::tempdir().unwrap();
    let e = Engine::open_with_http(&dir.path().join("capital.sqlite"), Arc::new(MockClient::new())).unwrap();
    e.seed_demo(NOW).unwrap();
    // The game's folder, with an account folder named after its owner.
    let forever = dir.path().join("Games").join("_forever_");
    let sv = forever.join("WTF").join("Account").join("JOHNSMITH77").join("SavedVariables");
    std::fs::create_dir_all(&sv).unwrap();
    std::fs::create_dir_all(forever.join("Interface").join("AddOns")).unwrap();
    let fixture = include_str!("../../../fixtures/addon_harness_output.lua");
    std::fs::write(sv.join("AzerothCapital.lua"), fixture).unwrap();
    let mut s = e.settings().unwrap();
    s.wow_path = Some(forever.display().to_string());
    s.notifications = true;
    e.save_settings(&s).unwrap();
    e.import_saved_variables(fixture, NOW).unwrap();
    let names: Vec<String> = e.characters().unwrap().into_iter().map(|c| c.name).collect();
    assert!(names.iter().any(|n| n == "Liraen Ashwood"), "{names:?}");

    // Secrets the app holds, and errors that carried them (and names,
    // paths, addresses) into the log.
    let client_id = "0a1b2c3d4e5f60718293a4b5c6d7e8f9";
    let client_secret = "Zx9Yw8Vu7Ts6Rq5Po4Nm3Lk2Ji1Hg0F";
    let webhook = "https://discord.com/api/webhooks/123456789012345678/AbCdEfGhIjKlMnOpQrStUvWxYz0123456789";
    let ntfy = "https://ntfy.sh/my-private-topic-42";
    let feedback = "https://azerothcapital.com/feedback/?v=0.14.3&p=windows";
    let sv_path = sv.join("AzerothCapital.lua").display().to_string();
    for msg in [
        format!("Battle.net refused client {client_id} with secret {client_secret}"),
        format!("notification failed: POST {webhook} answered 404"),
        format!("ntfy: {ntfy} timed out"),
        format!("could not open {feedback}"),
        "token expired: Bearer eyJhbGciOiJIUzI1NiJ9abcdefghijklmnop1234".to_string(),
        format!("cannot read {sv_path}: Liraen Ashwood's record is newer"),
        "Liraen undercut by Player-1403-0A1B2C3D; write to liraen@example.com".to_string(),
    ] {
        e.log_error(&msg, NOW - 60).unwrap();
    }
    e.log_error("the same twice", NOW - 30).unwrap();
    e.log_error("the same twice", NOW - 20).unwrap();

    let ctx = diagnostics::DiagnosticsContext {
        app_version: "0.14.3".into(),
        app_build: "321 · abc1234".into(),
        platform: "Windows 10.0.22631 (x86_64)".into(),
        addon_state: Some("current".into()),
        last_game_sync: Some(NOW - 600),
        secrets: vec![client_id.into(), client_secret.into(), webhook.into(), ntfy.into()],
    };
    let text = e.diagnostics_report(&ctx, NOW).unwrap();
    for secret in [client_id, client_secret, "discord.com", "AbCdEfGhIjKl", "ntfy.sh", "my-private-topic", "azerothcapital.com", "eyJhbGci", "example.com"] {
        assert!(!text.contains(secret), "a secret is in the diagnostics: {secret}\n{text}");
    }
    for personal in ["Liraen", "Ashwood", "JOHNSMITH77", "0A1B2C3D", "Games/_forever_", dir.path().to_str().unwrap()] {
        assert!(!text.contains(personal), "something personal is in the diagnostics: {personal}\n{text}");
    }
    // What helps a diagnosis is there.
    for wanted in [
        "Version: 0.14.3 (build 321 · abc1234)",
        "System: Windows 10.0.22631 (x86_64)",
        "Market: eu / normal / alliance",
        "Level of detail: simple",
        "Game folder: set",
        "Addon: current",
        "Characters: ",
        "Character 1",
        "== Market data's freshness",
        "demo: prices of",
        "== Errors the app logged",
        "the same twice",
        " ×2 ",
        "Self-test: ",
        "== Addon performance (/ac perf)",
        "Memory: ",
        "CPU: not measured (scriptProfile off)",
        "files: 1 ×",
        "Last game import: 10 min ago",
    ] {
        assert!(text.contains(wanted), "missing from the diagnostics: {wanted}\n{text}");
    }
    let sep = std::path::MAIN_SEPARATOR;
    let account = format!("[game folder]{sep}WTF{sep}Account{sep}Account 1{sep}SavedVariables");
    assert!(text.contains(&account), "the account folder in a path: {account}\n{text}");
    // The same characters get the same numbers every time.
    assert_eq!(text, e.diagnostics_report(&ctx, NOW).unwrap());
}

/// The copies of the database through the engine: one a day with the
/// maintenance, by hand, and one restored, with its way back.
#[test]
fn the_engine_keeps_copies_and_restores_one() {
    let dir = tempfile::tempdir().unwrap();
    let e = Engine::open_with_http(&dir.path().join("capital.sqlite"), Arc::new(MockClient::new())).unwrap();
    let mut s = e.settings().unwrap();
    s.house = House::Horde;
    e.save_settings(&s).unwrap();
    e.maintenance(NOW).unwrap();
    assert_eq!(e.backups().len(), 1, "the copy of the day");
    e.maintenance(NOW + 3_600).unwrap();
    assert_eq!(e.backups().len(), 1, "one a day");
    let copy = e.backups()[0].clone();
    // A "no" to sharing results given after the copy was made holds when
    // the copy goes back in.
    e.share_answer(true).unwrap();
    let before_no = e.backup_now(NOW + 3_700).unwrap().unwrap();
    assert!(e.share_delete().is_err(), "the site did not answer: off all the same");
    e.restore_backup(&before_no.name, NOW + 3_800).unwrap();
    assert!(!e.share_status().unwrap().on && e.share_status().unwrap().asked);
    s.house = House::Neutral;
    e.save_settings(&s).unwrap();
    let back = e.restore_backup(&copy.name, NOW + 7_200).unwrap().expect("the way back");
    assert_eq!(e.settings().unwrap().house, House::Horde);
    e.restore_backup(&back.name, NOW + 7_300).unwrap();
    assert_eq!(e.settings().unwrap().house, House::Neutral);
    assert!(e.backup_now(NOW + 8_000).unwrap().is_some());
    assert!(e.restore_backup("../capital.sqlite", NOW).is_err());
    // A copy of the day that cannot be made is said, until one is.
    let m = e.settings().unwrap().market();
    let told = |e: &Engine, at: i64| e.alerts(&m, at).unwrap().into_iter().find(|a| a.kind == AlertKind::NoBackup);
    assert!(told(&e, NOW + 8_000).is_none());
    let copies = dir.path().join("backups");
    std::fs::rename(&copies, dir.path().join("elsewhere")).unwrap();
    std::fs::write(&copies, "not a folder").unwrap();
    e.maintenance(NOW + 2 * capital_core::DAY).unwrap();
    assert_eq!(told(&e, NOW + 2 * capital_core::DAY).map(|a| a.severity), Some(3));
    std::fs::remove_file(&copies).unwrap();
    e.maintenance(NOW + 2 * capital_core::DAY).unwrap();
    assert!(told(&e, NOW + 2 * capital_core::DAY).is_none());
    // The first copy after one that failed has that inside it: put back, it
    // says nothing.
    e.db().set_setting(crate::diagnostics::NO_BACKUP_KEY, "refused").unwrap();
    let copy = e.backup_now(NOW + 2 * capital_core::DAY + 60).unwrap().unwrap();
    e.restore_backup(&copy.name, NOW + 2 * capital_core::DAY + 120).unwrap();
    assert!(told(&e, NOW + 2 * capital_core::DAY + 120).is_none());
    // In memory there is nothing to copy.
    let m = engine_with(Arc::new(MockClient::new()));
    assert!(m.backup_now(NOW).unwrap().is_none() && m.backups().is_empty());
    m.maintenance(NOW).unwrap();
}

/// The errors the addon caught, counted by place, reach the diagnostics
/// (the count, the version, the places the most first), the places only
/// as the addon names them (a file and a line, or a loop's name).
#[test]
fn the_addons_errors_by_place_reach_the_diagnostics() {
    let e = engine_with(Arc::new(MockClient::new()));
    let save = r#"AzerothCapitalDB = {
	["schema"] = 2,
	["errorCount"] = {
		["v"] = "0.18.0",
		["n"] = 7,
		["at"] = {
			["Guard.lua:12"] = 4,
			["Sets.lua:40"] = 1,
			["craft:watch"] = 2,
			["C:\\Users\\Mario\\x.lua:1"] = 9,
		},
	},
	["errors"] = {
		{ ["at"] = 1796399000, ["m"] = "Guard.lua:12: boom", ["n"] = 4, ["v"] = "0.18.0", ["t"] = { "-2.0s page sell" } },
		{ ["at"] = 1796398000, ["m"] = "blocked: UseContainerItem() (combat)", ["n"] = 1, ["v"] = "0.17.0" },
	},
	["addon"] = "0.18.0",
	["check"] = { ["at"] = 1796399100, ["v"] = "0.18.0", ["n"] = 1, ["look"] = { "sell: nil x1" }, ["l"] = { "== pages", "sell: 1.2 ms", "!! sell: nil x1" } },
	["selftest"] = { ["at"] = 1796399100, ["v"] = "0.17.0", ["b"] = "50-abc", ["ok"] = 2, ["total"] = 2, ["r"] = {}, ["notes"] = {} },
}
"#;
    e.import_saved_variables(save, NOW).unwrap();
    let d = e.addon_diagnostics().unwrap().expect("kept");
    assert_eq!(d.error_total, 7);
    assert_eq!(d.error_version.as_deref(), Some("0.18.0"));
    assert_eq!(d.error_places, vec![("Guard.lua:12".to_string(), 4), ("craft:watch".to_string(), 2), ("Sets.lua:40".to_string(), 1)], "a path is no place");
    let text = e.diagnostics_report(&diagnostics::DiagnosticsContext::default(), NOW).unwrap();
    assert!(text.contains("  7 in all under addon 0.18.0, by place: Guard.lua:12 ×4, craft:watch ×2, Sets.lua:40 ×1"), "{text}");
    assert!(!text.contains("Mario"), "{text}");
    // The addon's full check, whole, and the steps before an error.
    assert!(text.contains("== Addon full check (/ac check)\n") && text.contains("addon 0.18.0: 1 to look at\n  !! sell: nil x1\n  -- pages\n  sell: 1.2 ms\n"), "{text}");
    assert!(text.contains("Guard.lua:12: boom\n      -2.0s page sell\n"), "{text}");
    // Another version's error is listed as such: its cause may be gone.
    assert_eq!(d.errors.iter().map(|x| d.older(x)).collect::<Vec<_>>(), vec![false, true]);
    assert!(text.contains("Errors recorded: 2 (1 by another version of the addon)") && text.contains("(addon 0.17.0)  blocked: UseContainerItem() (combat)"), "{text}");
}

/// `fixtures/parity.lua`'s `goal_*` cases: the goal from nothing
/// (capital-core ladder.rs) answers as the addon's Goal.lua does
/// (addon/tests/test_parity.lua): a day's plan, the mean path, the odds
/// with the same draws, the levers, the next steps, the checkpoints, a farm
/// spot as an activity, the time chips. With `GOAL_PARITY_PRINT` set it
/// prints what it computes instead (to write the cases' `expect`).
#[test]
fn the_goal_from_nothing_answers_the_shared_cases_as_the_addon_does() {
    use capital_core::ladder::{self as l, Activity, Basis, Chip, LadderInput, Repeat};
    use capital_savedvars::lua::{LuaTable, LuaValue};
    let file = capital_savedvars::lua::parse_file(include_str!("../../../fixtures/parity.lua")).unwrap();
    let parity = file.get("Parity").and_then(|v| v.as_table()).unwrap();
    let print = std::env::var("GOAL_PARITY_PRINT").is_ok();
    let list = |t: &LuaTable| -> Vec<LuaTable> { (1..=t.len() as i64).filter_map(|i| t.get_index(i).and_then(LuaValue::as_table).cloned()).collect() };
    let cases = |name: &str| list(parity.get(name).and_then(|v| v.as_table()).unwrap());
    let num = |t: &LuaTable, k: &str| t.get(k).and_then(LuaValue::as_f64);
    let text = |t: &LuaTable, k: &str| t.get(k).and_then(LuaValue::as_str).map(str::to_string);
    let flag = |t: &LuaTable, k: &str| t.get(k).and_then(LuaValue::as_bool).unwrap_or(false);
    let near = |a: f64, b: f64| (a - b).abs() <= 1e-6 * a.abs().max(b.abs()).max(1.0);
    let opt = |v: Option<f64>| v.map_or("nil".to_string(), |x| format!("{x:?}"));
    let sets = parity.get("goal_sets").and_then(|v| v.as_table()).unwrap();
    let acts_of = |name: &str| -> Vec<Activity> {
        list(sets.get(name).and_then(|v| v.as_table()).unwrap())
            .iter()
            .map(|a| {
                let key = text(a, "key").unwrap();
                let kind = text(a, "kind").unwrap();
                let mut x = if flag(a, "hourly") {
                    Activity::hourly(&key, &kind, num(a, "per"))
                } else {
                    let rep = match text(a, "rep").as_deref() {
                        Some("once") => Repeat::Once,
                        Some("hourly") => Repeat::Hourly,
                        _ => Repeat::Daily,
                    };
                    Activity::batch(&key, &kind, rep, num(a, "gold").unwrap(), num(a, "minutes").unwrap(), num(a, "capital").unwrap_or(0.0), num(a, "unit").unwrap_or(0.0))
                };
                if flag(a, "hourly") {
                    x.cap_minutes = num(a, "cap").or(x.cap_minutes);
                    x.after_hour = num(a, "after").unwrap_or(x.after_hour);
                }
                x.cash_days = num(a, "days").map_or(x.cash_days, |d| d as u32);
                x.market = num(a, "market").unwrap_or(x.market);
                x.needs = text(a, "needs");
                x.doubt = num(a, "counted").map_or(0.0, l::pace_doubt);
                x
            })
            .collect()
    };
    let mut out: Vec<String> = Vec::new();

    // A day's plan.
    for (i, c) in cases("goal_day").iter().enumerate() {
        let acts = acts_of(&text(c, "set").unwrap());
        let day = l::plan_day(&acts, num(c, "cash").unwrap(), num(c, "reserve").unwrap_or(0.0), num(c, "minutes").unwrap(), flag(c, "first"), text(c, "with").as_deref(), num(c, "left").map(|d| d as u32));
        if print {
            let b: Vec<String> = day.iter().map(|b| format!("{{ \"{}\", {:?}, {:?}, {:?} }}", b.key, b.minutes, b.gold.unwrap(), b.capital)).collect();
            out.push(format!("goal_day {} expect = {{ {} }}", i + 1, b.join(", ")));
            continue;
        }
        let want = list(c.get("expect").and_then(|v| v.as_table()).expect("expect"));
        assert_eq!(day.len(), want.len(), "goal_day {}", i + 1);
        for (b, w) in day.iter().zip(&want) {
            let f = |k: i64| w.get_index(k).and_then(LuaValue::as_f64).unwrap();
            assert_eq!(Some(b.key.as_str()), w.get_index(1).and_then(LuaValue::as_str), "goal_day {}", i + 1);
            assert!(near(b.minutes, f(2)) && near(b.gold.unwrap(), f(3)) && near(b.capital, f(4)), "goal_day {}: {b:?}", i + 1);
        }
    }

    // The mean path, the odds, the levers.
    let input_of = |c: &LuaTable| -> LadderInput {
        let mut s = LadderInput::new(acts_of(&text(c, "set").unwrap()), num(c, "cash").unwrap(), num(c, "target").unwrap(), num(c, "days").unwrap() as u32, num(c, "minutes").unwrap());
        s.paths = num(c, "paths").map_or(l::PATHS, |p| p as usize);
        s.play_share = num(c, "share").unwrap_or(1.0);
        s.reserve = num(c, "reserve").unwrap_or(0.0);
        s.realised = num(c, "realised").unwrap_or(1.0);
        s.active = num(c, "active").unwrap_or(1.0);
        s.day_sd = num(c, "sd").unwrap_or(l::DAY_SD);
        s.played_today = num(c, "played").unwrap_or(0.0);
        s.on_sale = num(c, "on_sale").unwrap_or(0.0);
        s
    };
    for (i, c) in cases("goal_odds").iter().enumerate() {
        let s = input_of(c);
        let o = l::odds(&s);
        let ladder = l::ladder(&s);
        let levers = text(c, "up").map(|up| l::levers(&s, Some((Chip::parse(&up).unwrap(), num(c, "up_minutes").unwrap()))));
        let best = levers.as_ref().and_then(|e| l::best_lever(&o, e));
        if print {
            let stages: Vec<String> = ladder.stages.iter().map(|x| format!("{{ {}, {} }}", x.rung.index(), x.day)).collect();
            let mut line = format!(
                "goal_odds {} expect = {{ measurable = {}, p = {:?}, tenths = {}, likely = {}, median = {}, n = {}, mean_day = {}, today = {:?}, stages = {{ {} }}",
                i + 1,
                o.measurable,
                o.p,
                o.tenths,
                o.likely_day.map_or("nil".into(), |d| d.to_string()),
                o.median_day.map_or("nil".into(), |d| d.to_string()),
                o.by_day.len(),
                ladder.mean_day.map_or("nil".into(), |d| d.to_string()),
                ladder.today_gold,
                stages.join(", ")
            );
            if let Some(e) = &levers {
                let v: Vec<String> = e.iter().map(|x| format!("{{ \"{}\", \"{}\", {}, {} }}", x.lever, x.profession.clone().unwrap_or_default(), x.odds.tenths, x.odds.likely_day.map_or(-1, i64::from))).collect();
                line += &format!(", levers = {{ {} }}, best = {}", v.join(", "), best.as_ref().map_or("nil".into(), |b| format!("\"{}\"", b.lever)));
            }
            out.push(line + " }");
            continue;
        }
        let w = c.get("expect").and_then(|v| v.as_table()).expect("expect");
        let int = |k: &str| w.get(k).and_then(LuaValue::as_i64);
        assert_eq!(o.measurable, flag(w, "measurable"), "goal_odds {}", i + 1);
        assert!(near(o.p, num(w, "p").unwrap()), "goal_odds {}: p {}", i + 1, o.p);
        assert_eq!(i64::from(o.tenths), int("tenths").unwrap(), "goal_odds {}", i + 1);
        assert_eq!((o.likely_day.map(i64::from), o.median_day.map(i64::from), o.by_day.len() as i64), (int("likely"), int("median"), int("n").unwrap()), "goal_odds {}", i + 1);
        assert_eq!(ladder.mean_day.map(i64::from), int("mean_day"), "goal_odds {}", i + 1);
        assert!(near(ladder.today_gold, num(w, "today").unwrap()), "goal_odds {}: today {}", i + 1, ladder.today_gold);
        let stages: Vec<(i64, i64)> = ladder.stages.iter().map(|x| (i64::from(x.rung.index()), i64::from(x.day))).collect();
        let want: Vec<(i64, i64)> = list(w.get("stages").and_then(|v| v.as_table()).unwrap()).iter().map(|t| (t.get_index(1).and_then(LuaValue::as_i64).unwrap(), t.get_index(2).and_then(LuaValue::as_i64).unwrap())).collect();
        assert_eq!(stages, want, "goal_odds {}: stages", i + 1);
        if let Some(e) = &levers {
            let got: Vec<(String, String, i64, i64)> = e.iter().map(|x| (x.lever.clone(), x.profession.clone().unwrap_or_default(), i64::from(x.odds.tenths), x.odds.likely_day.map_or(-1, i64::from))).collect();
            let want: Vec<(String, String, i64, i64)> = list(w.get("levers").and_then(|v| v.as_table()).unwrap())
                .iter()
                .map(|t| (t.get_index(1).and_then(LuaValue::as_str).unwrap().to_string(), t.get_index(2).and_then(LuaValue::as_str).unwrap().to_string(), t.get_index(3).and_then(LuaValue::as_i64).unwrap(), t.get_index(4).and_then(LuaValue::as_i64).unwrap()))
                .collect();
            assert_eq!(got, want, "goal_odds {}: levers", i + 1);
            assert_eq!(best.map(|b| b.lever), text(w, "best"), "goal_odds {}: best", i + 1);
        }
    }

    // The next steps.
    for (i, c) in cases("goal_steps").iter().enumerate() {
        let acts = acts_of(&text(c, "set").unwrap());
        let blocks = if flag(c, "ladder") {
            l::ladder(&input_of(c)).today
        } else {
            l::plan_day(&acts, num(c, "cash").unwrap(), num(c, "reserve").unwrap_or(0.0), num(c, "minutes").unwrap(), true, None, None)
        };
        // The place at hand where the character stands.
        let here: Vec<l::Place> = match text(c, "here").as_deref() {
            Some("auction") => vec![l::Place::Auction],
            Some("merchant") => vec![l::Place::Merchant],
            _ => Vec::new(),
        };
        let steps = l::next_steps(&blocks, &acts, Chip::parse(&text(c, "chip").unwrap()).unwrap(), num(c, "progress").unwrap_or(0.0), num(c, "n").unwrap() as usize, &here);
        if print {
            let v: Vec<String> = steps.iter().map(|s| format!("{{ place = \"{}\", keys = \"{}\", minutes = {:?}, gold = {}, capital = {:?}, measure = {} }}", s.place.as_str(), s.keys.join(","), s.minutes, opt(s.gold), s.capital, s.measure)).collect();
            out.push(format!("goal_steps {} expect = {{ {} }}", i + 1, v.join(", ")));
            continue;
        }
        let want = list(c.get("expect").and_then(|v| v.as_table()).expect("expect"));
        assert_eq!(steps.len(), want.len(), "goal_steps {}", i + 1);
        for (s, w) in steps.iter().zip(&want) {
            assert_eq!((s.place.as_str().to_string(), s.keys.join(","), s.measure), (text(w, "place").unwrap(), text(w, "keys").unwrap(), flag(w, "measure")), "goal_steps {}", i + 1);
            assert!(near(s.minutes, num(w, "minutes").unwrap()) && near(s.capital, num(w, "capital").unwrap()), "goal_steps {}: {s:?}", i + 1);
            match (s.gold, num(w, "gold")) {
                (Some(a), Some(b)) => assert!(near(a, b), "goal_steps {}: {s:?}", i + 1),
                (a, b) => assert_eq!(a, b, "goal_steps {}", i + 1),
            }
        }
    }

    // The goal that is likely when the one chosen is not.
    for (i, c) in cases("goal_longer").iter().enumerate() {
        let s = input_of(c);
        let base = l::odds(&s);
        let alt = l::longer(&s, &base, num(c, "preset").unwrap() as u32, num(c, "salt").unwrap_or(0.0) as u64);
        let amounts = l::smaller_amounts(num(c, "cash").unwrap(), num(c, "target").unwrap());
        let shown = |v: &[f64]| v.iter().map(|a| format!("{a:?}")).collect::<Vec<_>>().join(", ");
        if print {
            let e = match &alt {
                Some(a) => format!("days = {}, target = {:?}, p = {:?}, likely = {}", a.days, a.target, a.odds.p, a.odds.likely_day.map_or("nil".into(), |d| d.to_string())),
                None => "none = true".into(),
            };
            out.push(format!("goal_longer {} base p = {:?} expect = {{ {e}, amounts = {{ {} }} }}", i + 1, base.p, shown(&amounts)));
            continue;
        }
        let w = c.get("expect").and_then(|v| v.as_table()).expect("expect");
        let t = w.get("amounts").and_then(|v| v.as_table()).unwrap();
        let want: Vec<f64> = (1..=t.len() as i64).filter_map(|k| t.get_index(k).and_then(LuaValue::as_f64)).collect();
        assert_eq!(amounts, want, "goal_longer {}: amounts", i + 1);
        match &alt {
            Some(a) => {
                assert!(!flag(w, "none"), "goal_longer {}: {a:?}", i + 1);
                assert_eq!((f64::from(a.days), a.target), (num(w, "days").unwrap(), num(w, "target").unwrap()), "goal_longer {}", i + 1);
                assert!(near(a.odds.p, num(w, "p").unwrap()), "goal_longer {}: p {}", i + 1, a.odds.p);
                assert_eq!(a.odds.likely_day.map(f64::from), num(w, "likely"), "goal_longer {}", i + 1);
            }
            None => assert!(flag(w, "none"), "goal_longer {}: none", i + 1),
        }
    }

    // The checkpoints.
    for (i, c) in cases("goal_realised").iter().enumerate() {
        let cps: Vec<l::Checkpoint> = list(c.get("cps").and_then(|v| v.as_table()).unwrap())
            .iter()
            .map(|t| l::Checkpoint { at: num(t, "at").unwrap() as i64, minutes: num(t, "minutes").unwrap(), gold: num(t, "gold").unwrap() as i64, planned: num(t, "planned").map(|p| p as i64), planned_minutes: num(t, "pm").unwrap_or(0.0) })
            .collect();
        let r = l::realisation(&cps);
        if print {
            out.push(format!(
                "goal_realised {} expect = {{ factor = {:?}, observed = {}, sessions = {}, pace = {}, spread = {:?}, time_ratio = {}, minutes = {:?} }}",
                i + 1,
                r.factor,
                opt(r.observed),
                r.sessions,
                opt(r.pace_hour),
                r.spread,
                opt(r.time_ratio),
                r.minutes
            ));
            continue;
        }
        let w = c.get("expect").and_then(|v| v.as_table()).expect("expect");
        let same = |a: Option<f64>, b: Option<f64>| match (a, b) {
            (Some(a), Some(b)) => near(a, b),
            (a, b) => a == b,
        };
        assert!(near(r.factor, num(w, "factor").unwrap()) && same(r.observed, num(w, "observed")) && same(r.pace_hour, num(w, "pace")), "goal_realised {}: {r:?}", i + 1);
        assert!(near(r.spread, num(w, "spread").unwrap()) && same(r.time_ratio, num(w, "time_ratio")) && near(r.minutes, num(w, "minutes").unwrap()), "goal_realised {}: {r:?}", i + 1);
        assert_eq!(f64::from(r.sessions), num(w, "sessions").unwrap(), "goal_realised {}", i + 1);
    }

    // The share of the minutes really farmed.
    for (i, c) in cases("goal_active").iter().enumerate() {
        assert!(near(l::active_share(num(c, "active").unwrap(), num(c, "span").unwrap()), num(c, "expect").unwrap()), "goal_active {}", i + 1);
    }

    // A farm spot as an activity.
    for (i, c) in cases("goal_farm").iter().enumerate() {
        let a = l::farm_activity("farm:x", "farm", num(c, "pace"), num(c, "per_kill").unwrap() as i64, num(c, "cap_kills").map(|k| k as u64), num(c, "after_cap").map(|k| k as i64), Basis::MeasuredHere, num(c, "counted").map_or(0, |k| k as u64));
        if print {
            out.push(format!("goal_farm {} expect = {{ per = {}, cap = {}, after = {:?}, market = {:?}, days = {}, basis = \"{}\" }}", i + 1, opt(a.per_hour), opt(a.cap_minutes), a.after_hour, a.market, a.cash_days, a.basis.as_str()));
            continue;
        }
        let w = c.get("expect").and_then(|v| v.as_table()).expect("expect");
        let same = |x: Option<f64>, y: Option<f64>| match (x, y) {
            (Some(x), Some(y)) => near(x, y),
            (x, y) => x == y,
        };
        assert!(near(a.doubt, num(w, "doubt").unwrap_or(0.0)) && same(a.per_hour, num(w, "per")) && same(a.cap_minutes, num(w, "cap")) && near(a.after_hour, num(w, "after").unwrap()) && near(a.market, num(w, "market").unwrap()), "goal_farm {}: {a:?}", i + 1);
        assert_eq!((f64::from(a.cash_days), a.basis.as_str().to_string()), (num(w, "days").unwrap(), text(w, "basis").unwrap()), "goal_farm {}", i + 1);
    }

    // The chips, the share of days played, the next round amount.
    for (i, c) in cases("goal_chip").iter().enumerate() {
        let line = if let Some(chip) = text(c, "chip") {
            let days: Vec<f64> = c.get("days").and_then(|v| v.as_table()).map(|t| (1..=t.len() as i64).filter_map(|k| t.get_index(k).and_then(LuaValue::as_f64)).collect()).unwrap_or_default();
            let (m, own) = l::chip_minutes(Chip::parse(&chip).unwrap(), &days);
            (format!("minutes = {m:?}, own = {own}"), Some((m, own)), None, None)
        } else if let Some(known) = num(c, "known") {
            let share = l::play_share(known as usize, num(c, "played").unwrap() as usize);
            (format!("share = {}", opt(share)), None, Some(share), None)
        } else {
            let r = l::next_round(num(c, "gold").unwrap() as i64);
            (format!("round = {r}"), None, None, Some(r))
        };
        if print {
            out.push(format!("goal_chip {} expect = {{ {} }}", i + 1, line.0));
            continue;
        }
        let w = c.get("expect").and_then(|v| v.as_table()).expect("expect");
        if let Some((m, own)) = line.1 {
            assert!(near(m, num(w, "minutes").unwrap()) && own == flag(w, "own"), "goal_chip {}", i + 1);
        }
        if let Some(share) = line.2 {
            assert_eq!(share, num(w, "share"), "goal_chip {}", i + 1);
        }
        if let Some(r) = line.3 {
            assert_eq!(Some(r as f64), num(w, "round"), "goal_chip {}", i + 1);
        }
    }
    if print {
        println!("{}", out.join("\n"));
    }
}

/// What went wrong between the source of the prices and the player: a
/// clock put right, a house cut short, two accounts of the game.
mod sources_and_saves {
    use super::*;

    const UMBRAL: &str = "https://umbralmarket.com/api/forever/v1/items";

    fn umbral(ts: i64) -> String {
        include_str!("../../../fixtures/umbral/items.json").replace("\"ts\":1796400000", &format!("\"ts\":{ts}"))
    }

    fn horde() -> MarketKey {
        MarketKey::new(Region::Us, "pvp", House::Horde)
    }

    fn with(store: std::sync::Mutex<capital_store::Store>, http: Arc<MockClient>) -> Engine {
        Engine { store, http, token: std::sync::Mutex::new(None), link: std::sync::Mutex::new(None), link_cancel: Default::default(), answers: Default::default() }
    }

    fn downloads(mock: &MockClient) -> usize {
        mock.requests.lock().unwrap().iter().filter(|r| r.url.starts_with(UMBRAL)).count()
    }

    #[test]
    fn a_clock_once_ahead_does_not_stop_the_downloads() {
        let mock = Arc::new(MockClient::new());
        mock.route(UMBRAL, 200, umbral(NOW));
        let e = engine_with(mock.clone());
        assert_eq!(e.refresh_market(&horde(), None, NOW + 3 * 86_400, false).unwrap().outcome, RefreshOutcome::Updated);
        // The clock put right: the attempt of three days from now is none.
        let r = e.refresh_market(&horde(), None, NOW + 60, false).unwrap();
        assert!(!matches!(r.outcome, RefreshOutcome::Throttled { .. }), "{:?}", r.outcome);
        assert_eq!(downloads(&mock), 2);
        // And from here the source's own hour holds again.
        assert_eq!(e.refresh_market(&horde(), None, NOW + 120, true).unwrap().outcome, RefreshOutcome::Throttled { next_allowed_at: NOW + 60 + 3_600 });
        assert!(crate::refresh::too_soon(Some(NOW - 10), 60, NOW) && !crate::refresh::too_soon(Some(NOW + 10), 60, NOW) && !crate::refresh::too_soon(None, 60, NOW));
    }

    #[test]
    fn a_clock_behind_is_named_and_not_downloaded_again_by_itself() {
        let mock = Arc::new(MockClient::new());
        mock.route(UMBRAL, 200, umbral(NOW));
        let e = engine_with(mock.clone());
        let mut s = e.settings().unwrap();
        s.language = "en".into();
        e.save_settings(&s).unwrap();
        let behind = NOW - 2 * 3_600;
        let error = e.refresh_market(&horde(), None, behind, false).unwrap_err().to_string();
        assert_eq!(error, "This computer's clock is about 2 h behind: set it right, then refresh again.");
        assert_eq!(e.db().fetch_log("umbral", &horde().id()).unwrap().last_error, Some(error));
        assert!(matches!(e.refresh_market(&horde(), None, behind + 60, false).unwrap().outcome, RefreshOutcome::Throttled { .. }));
        assert_eq!(downloads(&mock), 1);
        // Set right, the player's own refresh works at once.
        assert_eq!(e.refresh_market(&horde(), None, NOW + 5, true).unwrap().outcome, RefreshOutcome::Updated);
    }

    #[test]
    fn a_refresh_asked_for_waits_only_when_the_source_says_so() {
        let e = engine_with(Arc::new(MockClient::new()));
        for (status, tried) in [(500, true), (503, false), (429, false)] {
            let mock = Arc::new(MockClient::new());
            mock.route(UMBRAL, status, "");
            let e = with(std::sync::Mutex::new(capital_store::Store::open_in_memory().unwrap()), mock.clone());
            assert!(e.refresh_market(&horde(), None, NOW, true).is_err());
            assert!(matches!(e.refresh_market(&horde(), None, NOW + 60, false).unwrap().outcome, RefreshOutcome::Throttled { .. }), "{status}: by itself, in a few minutes");
            assert_eq!(e.refresh_market(&horde(), None, NOW + 60, true).is_err(), tried, "{status}: asked for");
            assert_eq!(downloads(&mock), if tried { 2 } else { 1 }, "{status}");
        }
        // Without a network the source was never reached.
        let down = capital_store::FetchLog { last_attempt: Some(NOW), last_error: Some("network error: connection refused".into()), ..Default::default() };
        e.db().put_fetch_log("umbral", &horde().id(), &down).unwrap();
        assert!(!matches!(e.refresh_market(&horde(), None, NOW + 10, true), Ok(r) if matches!(r.outcome, RefreshOutcome::Throttled { .. })));
        assert!(e.prices_cut_off(&horde()).unwrap());
    }

    /// The official feed's answer at an hour of 6 November 2026.
    fn feed(id: u32, auctions: &str, commodities: &str, hour: u32) -> Arc<MockClient> {
        let mock = Arc::new(MockClient::new());
        let base = format!("https://us.api.blizzard.com/data/wow/ruleset/{}/auctions/{id}", if id == 114 { 2 } else { 1 });
        mock.route(capital_sources::blizzard::TOKEN_URL, 200, include_str!("../../../fixtures/blizzard/token.json"));
        let modified = format!("Fri, 6 Nov 2026 {hour}:17:20 GMT");
        mock.route_with_headers(&base, 200, auctions.to_string(), &[("Last-Modified", modified.as_str())]);
        mock.route_with_headers(&format!("{base}/commodities"), 200, commodities.to_string(), &[("Last-Modified", modified.as_str())]);
        mock
    }

    fn key() -> Credentials {
        Credentials { client_id: "abc".into(), client_secret: "def".into() }
    }

    const COMMODITIES: &str = include_str!("../../../fixtures/blizzard/commodities.json");

    #[test]
    fn part_of_a_house_does_not_replace_its_prices() {
        let m = MarketKey::new(Region::Us, "normal", House::Horde);
        let now = 1_793_978_000;
        // (A house of a few auctions can halve by itself: SMALL_HOUSE.)
        let list: Vec<String> = (0..120).map(|id| format!(r#"{{"buyout":1200,"id":{id},"item":{{"id":{}}},"quantity":2,"time_left":"VERY_LONG"}}"#, if id % 2 == 0 { 2854 } else { 4238 })).collect();
        let e = engine_with(feed(114, &format!(r#"{{"auctions":[{}]}}"#, list.join(",")), COMMODITIES, 14));
        let mut s = e.settings().unwrap();
        s.source = SourcePreference::Blizzard;
        e.save_settings(&s).unwrap();
        e.refresh_market(&m, Some(&key()), now, false).unwrap();
        let items = |e: &Engine, at: i64| e.market_table(&m, "", MarketSort::Name, 1_000, at).unwrap().rows.len();
        let whole = items(&e, now);
        assert!(whole > 1);
        // An empty answer never counts, however often it comes.
        let mut e = e;
        for (k, body) in [r#"{"auctions":[]}"#, "{}", r#"{"auctions":[]}"#].into_iter().enumerate() {
            let at = now + 3_700 * (k as i64 + 1);
            e = with(e.store, feed(114, body, body, 15 + k as u32));
            assert!(e.refresh_market(&m, Some(&key()), at, true).is_err(), "{body}");
            assert_eq!(items(&e, at), whole, "the prices known stay");
            assert!(e.prices_cut_off(&m).unwrap(), "and the game is told");
        }
        // One auction of the whole house: left out once; the next hour's is
        // of the same size, so the house did shrink.
        let one = r#"{"auctions":[{"buyout":1200,"id":77,"item":{"id":2854},"quantity":2,"time_left":"VERY_LONG"}]}"#;
        let none = r#"{"auctions":[]}"#;
        let at = now + 5 * 3_700;
        e = with(e.store, feed(114, one, none, 19));
        assert!(e.refresh_market(&m, Some(&key()), at, true).is_err());
        assert!(e.refresh_market(&m, Some(&key()), at + 700, true).is_err(), "the same answer again says nothing new");
        assert_eq!(items(&e, at), whole);
        e = with(e.store, feed(114, one, none, 20));
        assert_eq!(e.refresh_market(&m, Some(&key()), at + 3_700, true).unwrap().outcome, RefreshOutcome::Updated);
        assert_eq!(items(&e, at + 3_700), 1);
        assert!(!e.prices_cut_off(&m).unwrap());
    }

    #[test]
    fn the_sales_scan_starts_again_after_a_night_off() {
        let m = horde();
        let document = |ids: std::ops::Range<u64>| {
            let list: Vec<String> = ids.map(|id| format!(r#"{{"buyout":1200,"id":{id},"item":{{"id":2854}},"quantity":2,"time_left":"VERY_LONG"}}"#)).collect();
            format!(r#"{{"auctions":[{}]}}"#, list.join(","))
        };
        let none = r#"{"auctions":[]}"#;
        let now = 1_793_978_000;
        let e = engine_with(feed(113, &document(0..60), none, 3));
        e.scan_sales(&m, &key(), now).unwrap();
        // Hours later most of the house is another: nothing is inferred.
        let e = with(e.store, feed(113, &document(50..110), none, 14));
        assert_eq!(e.scan_sales(&m, &key(), now + 11 * 3_600).unwrap(), 0);
        assert!(e.db().setting(&crate::refresh::skipped_key(&m)).unwrap().unwrap().starts_with("reset@"));
        // An hour on, two auctions are gone: compared with the last one,
        // not with the one of the night before for ever.
        let e = with(e.store, feed(113, &document(52..110), none, 15));
        assert_eq!(e.scan_sales(&m, &key(), now + 12 * 3_600).unwrap(), 1, "the sales are seen again");
    }

    fn save(guid: &str, updated: i64, version: &str) -> String {
        format!(
            r#"AzerothCapitalDB = {{ schema = 2, addon = "{version}", errors = {{ {{ at = {updated}, m = "err of {version}", n = 1, v = "{version}" }} }},
                characters = {{ ["{guid}"] = {{ guid = "{guid}", name = "A", region = "eu", ruleset = "normal", faction = "Alliance", level = 30, money = 5, updated = {updated} }} }} }}"#
        )
    }

    #[test]
    fn two_accounts_each_speak_for_themselves() {
        let e = engine_with(Arc::new(MockClient::new()));
        e.import_saved_variables(&save("Player-1-01", NOW, "0.20.0"), NOW).unwrap();
        e.import_saved_variables(&save("Player-1-02", NOW + 900, "0.20.0"), NOW + 900).unwrap();
        let mut p = e.addon_payload(&MarketKey::new(Region::Eu, "normal", House::Alliance), None, &[], NOW + 910).unwrap();
        p.saves.sort();
        assert_eq!(p.saves, vec![("Player-1-01".to_string(), NOW), ("Player-1-02".to_string(), NOW + 900)], "each character's own last save");
        // An account not played for months does not speak of the addon's
        // health for the one in use.
        e.import_saved_variables(&save("Player-1-03", NOW - 90 * 86_400, "0.12.0"), NOW + 920).unwrap();
        let d = serde_json::to_string(&e.addon_diagnostics().unwrap().unwrap()).unwrap();
        assert!(d.contains("err of 0.20.0") && !d.contains("0.12.0"), "{d}");
    }

    #[test]
    fn the_file_says_when_its_prices_were_read() {
        let mock = Arc::new(MockClient::new());
        mock.route(UMBRAL, 200, umbral(NOW));
        let e = engine_with(mock);
        e.refresh_market(&horde(), None, NOW, false).unwrap();
        let p = e.addon_payload(&horde(), None, &[], NOW + 30 * 3_600).unwrap();
        assert_eq!((p.generated, p.priced, p.cut_off), (NOW + 30 * 3_600, Some(NOW), false));
    }
}
