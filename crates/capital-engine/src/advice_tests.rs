//! What the advice never says: to buy one's own auctions, to buy more of
//! what waits to be sold, to sell what another character holds as the next
//! move, to travel where a low level cannot.

use std::sync::Arc;

use capital_core::character::{Character, GearPiece, Holding, Location};
use capital_core::item::ItemInfo;
use capital_core::market::MarketKey;
use capital_sources::http::MockClient;

use crate::Engine;

const NOW: i64 = 1_796_400_000;
const ME: &str = "demo-liraen";

fn demo() -> (Engine, MarketKey) {
    let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
    e.seed_demo(NOW).unwrap();
    let mut s = e.settings().unwrap();
    s.language = "en".into();
    e.save_settings(&s).unwrap();
    let m = e.active_market().unwrap();
    (e, m)
}

fn me(e: &Engine) -> Character {
    e.characters().unwrap().into_iter().find(|c| c.id == ME).unwrap()
}

fn save(e: &Engine, c: &mut Character) {
    c.updated_at += 1;
    e.db().upsert_character(c).unwrap();
}

fn hold(item: u32, n: u64, location: Location) -> Holding {
    Holding { item_id: item, variant: String::new(), quantity: n, location, bound: false, listed_unit_price: None, expires_at: None, listed_house: None, auction_id: None }
}

fn listed(m: &MarketKey, item: u32, n: u64, price: i64) -> Holding {
    Holding { listed_unit_price: Some(price), expires_at: Some(NOW + 40_000), listed_house: Some(m.house.as_str().into()), ..hold(item, n, Location::Auctions) }
}

/// The game does not let a player buy its own auctions: where the cheap
/// units are the player's, there is no bargain, on no page and not in game,
/// and the materials of a plan cost what the others ask.
#[test]
fn ones_own_auctions_are_no_bargain() {
    let (e, m) = demo();
    let f = e.trading(&m, None, NOW).unwrap().flips[0].clone();
    let price = |e: &Engine, n: u64| {
        let settings = e.settings().unwrap();
        let db = e.db();
        crate::analysis::book_for(&db, &settings, &m).unwrap().unwrap().1.acquire(f.item_id, n).map(|a| a.total)
    };
    let others = price(&e, f.quantity).unwrap();
    let mut c = me(&e);
    c.holdings.push(listed(&m, f.item_id, f.quantity, f.buy_unit));
    save(&e, &mut c);
    assert!(e.trading(&m, None, NOW).unwrap().flips.iter().all(|x| x.item_id != f.item_id || x.buy_unit > f.buy_unit));
    let t = e.today(&m, Some(ME), NOW).unwrap();
    assert!(t.lines.iter().all(|l| !(l.item_id == f.item_id && l.kind == "flip")));
    assert!(e.addon_payload(&m, Some(ME), &[], NOW).unwrap().deals.iter().all(|d| d.item_id != f.item_id));
    assert!(price(&e, f.quantity).is_some_and(|now| now > others), "the units left are dearer");
}

/// What waits to be sold takes the player's share of the sales first: three
/// thousand in the bank leave no room for one more, a few leave the rest.
#[test]
fn no_more_is_bought_of_what_waits_to_be_sold() {
    let (e, m) = demo();
    let f = e.trading(&m, None, NOW).unwrap().flips.iter().find(|f| f.max_quantity > 1).unwrap().clone();
    let found = |e: &Engine| e.trading(&m, None, NOW).unwrap().flips.iter().find(|x| x.item_id == f.item_id).map(|x| x.max_quantity);
    let mut c = me(&e);
    let before = c.holdings.clone();
    assert!(before.iter().all(|h| h.item_id != f.item_id), "the demo holds none");
    c.holdings.push(hold(f.item_id, 1, Location::Bank));
    save(&e, &mut c);
    assert_eq!(found(&e), Some(f.max_quantity - 1));
    c.holdings = before;
    c.holdings.push(hold(f.item_id, 3_000, Location::Bank));
    save(&e, &mut c);
    assert_eq!(found(&e), None);
    let t = e.today(&m, Some(ME), NOW).unwrap();
    assert!(t.lines.iter().all(|l| !(l.item_id == f.item_id && l.kind == "flip")), "never to buy and to sell on one page");
}

/// What another character holds is said with who has it, and is the next
/// move only when nothing else is left; the guide in game, which plays one
/// character, never opens on it.
#[test]
fn the_next_move_is_one_the_character_can_do() {
    let (e, m) = demo();
    // The same goods, first in the character's bank, then in another's.
    let mut c = me(&e);
    let goods: Vec<Holding> = c.holdings.iter().filter(|h| !h.bound && h.listed_unit_price.is_none()).cloned().collect();
    c.holdings.retain(|h| h.listed_unit_price.is_some());
    save(&e, &mut c);
    let mut twin = me(&e);
    twin.id = "demo-twin".into();
    twin.name = "Twin (demo)".into();
    twin.professions.clear();
    twin.known_recipes.clear();
    twin.holdings = goods;
    save(&e, &mut twin);
    let t = e.today(&m, Some(ME), NOW).unwrap();
    let theirs: Vec<_> = t.lines.iter().filter(|l| l.held_by.is_some()).collect();
    assert!(theirs.iter().any(|l| l.kind == "sell" && l.held_by.as_deref() == Some("Twin (demo)") && l.why.starts_with("Twin (demo) has them")), "{:?}", t.lines);
    // Said on its own too, for the pages that show no `why` on a sale, and
    // behind "Why?".
    assert!(theirs.iter().all(|l| l.held_text.as_deref() == Some("Twin (demo) has them: log in with that character.") && l.explain.why.iter().any(|w| w.starts_with("Twin (demo) has them"))), "{theirs:?}");
    assert!(t.lines.iter().filter(|l| l.kind != "sell").all(|l| l.held_text.is_none()));
    assert!(t.lines[t.next.unwrap()].held_by.is_none(), "{:?}", t.next_text);
    // Nothing else left: the move is to log in as the other.
    let mut skipped: Vec<String> = t.lines.iter().filter(|l| l.held_by.is_none()).map(|l| l.key.clone()).collect();
    let next = crate::today::next_line_skipping(&t.lines, &skipped).unwrap();
    let l = &t.lines[next];
    assert_eq!(crate::today::move_words(&e.settings().unwrap(), l), format!("Log in as Twin (demo) and sell {}× {}", l.quantity, l.name));
    let alone = crate::TodayPlan { next: Some(next), ..t.clone() };
    assert_eq!(crate::addon_data::NextStep::of(&alone), None);
    skipped.extend(t.lines.iter().map(|l| l.key.clone()));
    assert_eq!(crate::today::next_line_skipping(&t.lines, &skipped), None);
}

/// Blackwater's houses stand in Stranglethorn, Tanaris and Winterspring: a
/// low level is not sent there, on no page and not in game, unless it has
/// auctions there already.
#[test]
fn a_low_level_is_not_sent_to_blackwater() {
    let (e, m) = demo();
    let trips = |e: &Engine| {
        let t = e.today(&m, Some(ME), NOW).unwrap().lines.iter().filter(|l| l.kind == "carry").count();
        let p = e.cross_market(&m, Some(ME), NOW).unwrap();
        let game = e.addon_payload(&m, Some(ME), &[], NOW).unwrap().characters.iter().find(|c| c.character_id == ME).unwrap().carry.len();
        (t, p.plan.iter().filter(|o| o.buy != o.sell).count(), game)
    };
    let mut c = me(&e);
    c.level = 45;
    save(&e, &mut c);
    let grown = trips(&e);
    assert!(grown.0 > 0 && grown.1 > 0 && grown.2 > 0, "{grown:?}");
    c.level = 8;
    save(&e, &mut c);
    assert_eq!(trips(&e), (0, 0, 0));
    let page = e.cross_market(&m, Some(ME), NOW).unwrap();
    assert!(page.houses.iter().filter(|h| h.house == "neutral").all(|h| h.access == "none"));
    let there = m.with_house(capital_core::market::House::Neutral);
    c.holdings.push(listed(&there, 900_001, 1, 90_000));
    save(&e, &mut c);
    assert!(trips(&e).1 > 0, "it stands there already");
}

/// A two-hander takes the place of both hands: its points and what changes
/// are against the two pieces worn together.
#[test]
fn a_two_hander_is_weighed_against_both_hands() {
    let (e, m) = demo();
    let piece = |id: u32, name: &str, equip: &str, class: &str, sub: &str, ilvl: u32| {
        let mut i = ItemInfo::named(id, name);
        i.equip_slot = Some(equip.into());
        i.class_name = Some(class.into());
        i.subclass_name = Some(sub.into());
        i.item_level = Some(ilvl);
        i.required_level = Some(30);
        i.quality = Some(capital_core::item::Quality::Uncommon);
        i
    };
    let staff = 900_081;
    e.db()
        .upsert_items(
            &[
                piece(900_077, "Worn Mace (demo)", "INVTYPE_WEAPON", "Weapon", "Mace (1H)", 36),
                piece(900_078, "Worn Orb (demo)", "INVTYPE_HOLDABLE", "Armor", "Miscellaneous", 36),
                piece(staff, "Staff on sale (demo)", "INVTYPE_2HWEAPON", "Weapon", "Staff", 40),
            ],
            NOW,
        )
        .unwrap();
    let stats = |v: f64| std::collections::BTreeMap::from([("INTELLECT".to_string(), v)]);
    let mut cache = crate::import::item_stats(&e.db()).unwrap();
    cache.insert(staff.to_string(), stats(12.0));
    e.db().set_setting(crate::import::ITEM_STATS_KEY, &serde_json::to_string(&cache).unwrap()).unwrap();
    let mut c = me(&e);
    c.gear.retain(|g| g.slot != 16 && g.slot != 17);
    let worn = |slot, id: u32, v: f64| GearPiece { slot, item_id: id, name: None, item_level: Some(36), enchant: None, gems: Vec::new(), quality: Some(2), stats: stats(v) };
    c.gear.push(worn(16, 900_077, 6.0));
    save(&e, &mut c);
    let found = |e: &Engine| e.character_sheet(&m, Some(ME), None, None, NOW).unwrap().unwrap().upgrades.into_iter().find(|u| u.item_id == staff);
    let alone = found(&e).expect("better than the mace alone");
    assert!(alone.score_gain.unwrap() > 0.0);
    c.gear.push(worn(17, 900_078, 10.0));
    save(&e, &mut c);
    // Sixteen worn, twelve on sale.
    assert!(found(&e).map_or(true, |u| u.score_gain.unwrap() < 0.0 && u.deltas.iter().any(|d| d.key == "INTELLECT" && d.value == -4.0) && !u.top_pick));
}

/// The game writes its data when the player leaves: a goal reached on its
/// last evening is closed from the save that says so, or a day later.
#[test]
fn a_goal_waits_for_the_save_of_its_last_evening() {
    const DAY: i64 = 86_400;
    let end = (NOW.div_euclid(DAY) + 1) * DAY;
    let start = || {
        let (e, _) = demo();
        let mut c = me(&e);
        c.money = 1_250_000;
        c.money_log.push((end - 8 * 3_600, 1_250_000));
        c.updated_at = end - 8 * 3_600;
        e.db().upsert_character(&c).unwrap();
        for back in [2, 1] {
            e.db().put_goal_day(&capital_store::GoalLogRow { day: end.div_euclid(DAY) - back, goal: 1_300_000, deadline: end, gold: 1_250_000, tenths: Some(9), ..Default::default() }).unwrap();
        }
        (e, c)
    };
    let log = |e: &Engine, now: i64| -> Vec<(Option<bool>, Option<i64>, bool)> { e.goal_log(now).unwrap().iter().filter(|g| g.goal == 1_300_000).map(|g| (g.reached, g.final_gold, g.text.contains("next save"))).collect() };
    let (e, mut c) = start();
    assert_eq!(log(&e, end + 60), [(None, None, false), (None, None, true)], "the last day says what it waits for");
    c.money = 1_400_000;
    c.money_log.push((end - 1_800, 1_400_000));
    c.updated_at = end + 600;
    e.db().upsert_character(&c).unwrap();
    assert_eq!(log(&e, end + 1_200), [(Some(true), Some(1_400_000), false); 2]);
    // Nobody plays again: closed a day later on what is known.
    let (e, _) = start();
    assert_eq!(log(&e, end + DAY), [(Some(false), Some(1_250_000), false); 2]);
}

/// How often something drops, and why an estimate holds, in the app's own
/// language, German nouns with their capital.
#[test]
fn the_words_of_the_apps_language() {
    let (e, m) = demo();
    let words = |lang: &str| {
        let mut s = e.settings().unwrap();
        s.language = lang.into();
        e.save_settings(&s).unwrap();
        let t = e.today(&m, Some(ME), NOW).unwrap();
        t.lines.iter().map(|l| (l.reliability_text.trim_end_matches('.').to_string(), l.explain.reliable.join(" "))).collect::<Vec<_>>()
    };
    let german = words("de");
    assert!(!german.is_empty() && german.iter().all(|(text, explained)| explained.contains(text.as_str())), "{german:?}");
    assert!(words("en").iter().all(|(text, explained)| !explained.contains(text.as_str())), "a small letter after the colon");
}
