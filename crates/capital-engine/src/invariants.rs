//! Invariants of what the engine hands the game (`AppData.lua`), checked on
//! generated houses, characters and saves (property tests) and on the
//! saves of the replay suite: the fixtures' and every file put in
//! `fixtures/replay/` (the owner's own saves, anonymised). Whatever the
//! prices and the save, the payload is made without an error, reads back
//! as Lua, and:
//!
//! * a shopping line's ceiling is never under what the plan pays a unit
//!   (nor over it by more than the headroom it allows);
//! * a character's plan spends no more than its gold less the reserve, and
//!   only on recipes the character knows;
//! * a post's floor nets, after the house's cut and the deposit, at least
//!   what a merchant pays for the item, and asks for no more units than
//!   the bags hold;
//! * every bargain's ceiling stands under what the unit is counted to sell
//!   for, and every resale nets more than it costs.

use std::collections::HashSet;
use std::sync::Arc;

use proptest::collection::vec;
use proptest::option;
use proptest::prelude::*;
use proptest::test_runner::RngSeed;

use capital_core::auctions::{MarketSnapshot, PriceLevel, PriceQuote, SourceKind};
use capital_core::character::Location;
use capital_core::fees::AuctionDuration;
use capital_core::item::ItemInfo;
use capital_core::market::{House, MarketKey, Region};
use capital_core::recipe::{Reagent, Recipe};
use capital_sources::http::MockClient;

use crate::addon_data::{AddonPayload, ShopLine};
use crate::Engine;

const NOW: i64 = 1_796_400_000;

fn cases(n: u32) -> ProptestConfig {
    let base = ProptestConfig::default();
    let rng_seed = match base.rng_seed {
        RngSeed::Random => RngSeed::Fixed(0x0AC0_0018),
        fixed => fixed,
    };
    let cases = if std::env::var_os("PROPTEST_CASES").is_some() { base.cases } else { n };
    ProptestConfig { cases, rng_seed, failure_persistence: None, ..base }
}

/// A shopping line's ceiling holds the plan's own unit price, and no more
/// than 10 % over it (`shop_lines`).
fn check_shopping(who: &str, lines: &[ShopLine]) -> Result<(), String> {
    for l in lines {
        if l.quantity == 0 || l.cost < 0 {
            return Err(format!("{who}: shopping line {} has {} units for {}", l.item_id, l.quantity, l.cost));
        }
        let unit = (l.cost as f64 / l.quantity as f64).ceil() as i64;
        if l.max_unit < unit {
            return Err(format!("{who}: {} bought at {unit} a unit over its ceiling {}", l.item_id, l.max_unit));
        }
        if l.max_unit > ((unit as f64) * 1.10).ceil() as i64 + 1 {
            return Err(format!("{who}: {} ceiling {} far over the plan's {unit}", l.item_id, l.max_unit));
        }
    }
    Ok(())
}

/// Everything the payload must hold for `market` at `now` (the replay
/// suite's check too). Returns the payload made.
pub(crate) fn check_payload(e: &Engine, market: &MarketKey, now: i64) -> Result<AddonPayload, String> {
    let payload = e.addon_payload(market, None, &[], now).map_err(|err| format!("the payload failed: {err}"))?;
    let text = crate::addon_data::render(&payload);
    capital_savedvars::lua::parse_file(&text).map_err(|err| format!("AppData.lua does not read back: {err:?}"))?;
    let settings = e.settings().map_err(|err| err.to_string())?;
    let db = e.db();
    let characters = db.characters().map_err(|err| err.to_string())?;
    let recipes = crate::analysis::merged_recipes(&db).map_err(|err| err.to_string())?;
    let book = crate::analysis::book_for(&db, &settings, market).map_err(|err| err.to_string())?.map(|(_, b)| b);
    drop(db);

    check_shopping("default", &payload.shopping)?;
    for list in &payload.characters {
        let who = list.character_id.as_str();
        check_shopping(who, &list.shopping)?;
        let c = characters.iter().find(|c| c.id == list.character_id).ok_or_else(|| format!("{who}: lists for a character the store does not have"))?;
        let cash: i64 = list.shopping.iter().map(|s| s.cost).sum();
        if cash != list.plan_cash {
            return Err(format!("{who}: the plan says {} of gold, its lines {cash}", list.plan_cash));
        }
        let spendable = ((list.plan_gold.max(0) as f64) * (1.0 - list.plan_reserve)).floor() as i64;
        if list.plan_cash > spendable {
            return Err(format!("{who}: spends {} of {} gold less the reserve {}", list.plan_cash, list.plan_gold, list.plan_reserve));
        }
        if list.plan_gold > c.money.max(0) {
            return Err(format!("{who}: plans with {} gold, has {}", list.plan_gold, c.money));
        }
        let known = c.known_recipe_set();
        for craft in &list.crafts {
            let recipe = recipes.iter().find(|r| r.spell_id == craft.spell_id);
            if !known.contains(&craft.spell_id) && !recipe.is_some_and(|r| r.is_known_by(&known)) {
                return Err(format!("{who}: {} crafts of {} ({}), a recipe it does not know", craft.crafts, craft.name, craft.spell_id));
            }
            if craft.crafts == 0 {
                return Err(format!("{who}: a craft line of none"));
            }
        }
        let bags = c.stock(&[Location::Bags]);
        for post in &list.posts {
            check_post(who, post, bags.get(&post.item_id).copied().unwrap_or(0), book.as_deref())?;
        }
        for carry in &list.carry {
            if carry.quantity == 0 || carry.max_unit <= 0 || carry.max_unit >= carry.sell_unit {
                return Err(format!("{who}: carry {} bought up to {} to sell at {}", carry.item_id, carry.max_unit, carry.sell_unit));
            }
        }
        for r in &list.resales {
            check_resale(who, r)?;
        }
        // Today's plan: its gold within the gold to spend, which is no more
        // than the character's; its crafts known; every line something.
        let today = e.today(market, Some(who), now).map_err(|err| format!("{who}: today's plan failed: {err}"))?;
        let used: i64 = today.lines.iter().map(|l| l.gold.max(0)).sum();
        if today.gold > today.cash || used > today.cash.max(0) {
            return Err(format!("{who}: today's plan uses {} ({used} in its lines) of {} to spend", today.gold, today.cash));
        }
        if today.cash > c.money.max(0) {
            return Err(format!("{who}: today's plan spends {} of {} gold", today.cash, c.money));
        }
        for l in &today.lines {
            if l.quantity == 0 {
                return Err(format!("{who}: today's line {} of nothing", l.name));
            }
            if l.kind == "craft" || l.kind == "cooldown" {
                let recipe = recipes.iter().find(|r| r.spell_id == l.spell_id);
                if !known.contains(&l.spell_id) && !recipe.is_some_and(|r| r.is_known_by(&known)) {
                    return Err(format!("{who}: today's plan crafts {} ({}), a recipe it does not know", l.name, l.spell_id));
                }
            }
        }
    }
    for d in &payload.deals {
        if d.quantity == 0 || d.max_unit <= 0 || d.max_unit >= d.sell_unit {
            return Err(format!("deal {}: up to {} a unit, counted to sell at {} ({} units)", d.item_id, d.max_unit, d.sell_unit, d.quantity));
        }
    }
    for r in &payload.resales {
        check_resale("default", r)?;
    }
    Ok(payload)
}

fn check_post(who: &str, post: &crate::addon_data::PostLine, held: u64, book: Option<&capital_core::pricing::PriceBook>) -> Result<(), String> {
    if post.quantity == 0 || post.quantity > held {
        return Err(format!("{who}: posts {} of {} holding {held}", post.quantity, post.item_id));
    }
    if !(1 <= post.min_unit && post.min_unit <= post.normal_unit && post.normal_unit <= post.max_unit) {
        return Err(format!("{who}: post {} band {} / {} / {}", post.item_id, post.min_unit, post.normal_unit, post.max_unit));
    }
    if let Some(book) = book {
        let vendor = book.item(post.item_id).and_then(|i| i.vendor_sell);
        let deposit = book.fees.deposit(vendor, 1, AuctionDuration::Long);
        let net = book.fees.net_of_cut(post.min_unit) - deposit;
        if net < vendor.unwrap_or(0) {
            return Err(format!("{who}: post {} floor {} nets {net}, a merchant pays {}", post.item_id, post.min_unit, vendor.unwrap_or(0)));
        }
    }
    Ok(())
}

fn check_resale(who: &str, r: &crate::addon_data::ResaleLine) -> Result<(), String> {
    if r.quantity == 0 || r.buy_unit <= 0 || r.net_unit <= r.buy_unit || r.net_unit > r.sell_unit {
        return Err(format!("{who}: resale {} bought at {} nets {} sold at {}", r.item_id, r.buy_unit, r.net_unit, r.sell_unit));
    }
    Ok(())
}

// ------------------------------------------------------ generated houses

/// Materials (cheap), products (dear) and one of each sold by a merchant.
const MATERIALS: [u32; 3] = [910_001, 910_002, 910_003];
const PRODUCTS: [u32; 3] = [910_011, 910_012, 910_013];

#[derive(Clone, Debug)]
struct World {
    items: Vec<ItemInfo>,
    quotes: Vec<PriceQuote>,
    recipes: Vec<Recipe>,
    known: Vec<u32>,
    bags: Vec<(u32, u64)>,
    money: i64,
}

prop_compose! {
    fn arb_quote(item: u32, lo: i64, hi: i64, listed: u64)(
        min in lo..hi,
        mv_pct in 50u32..250,
        extra in 0..listed,
        sold in option::weighted(0.9, 0.2f64..400.0),
        steps in vec((1i64..5_000, 1u64..200), 0..5),
    ) -> PriceQuote {
        let mut depth = Vec::new();
        let mut price = min;
        for (i, (step, q)) in steps.iter().enumerate() {
            if i > 0 {
                price += step;
            }
            depth.push(PriceLevel { price, quantity: *q });
        }
        let kept: u64 = depth.iter().map(|l| l.quantity).sum();
        let mv = ((min as f64) * f64::from(mv_pct) / 100.0).round().max(1.0) as i64;
        PriceQuote {
            item_id: item,
            variant: String::new(),
            min_buyout: min,
            market_value: mv,
            median: mv,
            quantity: (kept + extra).max(1),
            auctions: 3,
            sold_per_day: sold,
            change_24h: None,
            sale_rate: None,
            avg_sale: None,
            depth,
        }
    }
}

fn arb_house() -> impl Strategy<Value = World> {
    let quotes: Vec<_> = MATERIALS
        .iter()
        .map(|id| arb_quote(*id, 5, 3_000, 2_000).boxed())
        .chain(PRODUCTS.iter().map(|id| arb_quote(*id, 1_000, 200_000, 60).boxed()))
        .collect();
    let infos = vec((option::of(1i64..20_000), option::of(1i64..2_000), 1u32..100), MATERIALS.len() + PRODUCTS.len());
    let recipes = vec((0usize..3, vec((0usize..3, 1u32..5), 1..3), prop::bool::weighted(0.7)), 1..4);
    let bags = vec((0usize..6, 1u64..60), 0..6);
    (quotes, infos, recipes, bags, prop_oneof![Just(0i64), 1i64..10_000, 10_000i64..5_000_000]).prop_map(|(quotes, infos, recipes, bags, money)| {
        let ids: Vec<u32> = MATERIALS.iter().chain(PRODUCTS.iter()).copied().collect();
        let items = ids
            .iter()
            .zip(infos)
            .map(|(id, (vendor_sell, vendor_buy, stack))| {
                let mut i = ItemInfo::named(*id, format!("Good {id}"));
                i.vendor_sell = vendor_sell;
                // The first material a merchant sells too.
                i.sold_by_vendor = *id == MATERIALS[0] && vendor_buy.is_some();
                i.vendor_buy = vendor_buy;
                i.max_stack = Some(stack);
                i
            })
            .collect();
        let mut known = Vec::new();
        let recipes = recipes
            .into_iter()
            .enumerate()
            .map(|(i, (product, reagents, is_known))| {
                let spell = 920_001 + i as u32;
                if is_known {
                    known.push(spell);
                }
                let mut seen = HashSet::new();
                Recipe {
                    spell_id: spell,
                    name: format!("Recipe {i}"),
                    profession: "alchemy".into(),
                    product_id: PRODUCTS[product],
                    yield_min: 1,
                    yield_max: 1,
                    reagents: reagents.into_iter().filter(|(m, _)| seen.insert(*m)).map(|(m, q)| Reagent { item_id: MATERIALS[m], quantity: q }).collect(),
                    recipe_item_id: None,
                    taught_by: vec![],
                    skill_required: None,
                    cooldown_secs: None,
                    aliases: vec![],
                }
            })
            .collect();
        World { items, quotes, recipes, known, bags: bags.into_iter().map(|(i, n)| (ids[i], n)).collect(), money }
    })
}

/// The character as the addon saves it.
fn save_text(h: &World) -> String {
    let bags: String = h.bags.iter().map(|(i, n)| format!("\t\t\t\t{{ [\"i\"] = {i}, [\"n\"] = {n} }},\n")).collect();
    let recipes: String = h.known.iter().map(|s| format!("\t\t\t\t[{s}] = true,\n")).collect();
    let updated = NOW - 600;
    format!(
        "AzerothCapitalDB = {{\n\t[\"schema\"] = 2,\n\t[\"addon\"] = \"0.17.0\",\n\t[\"client\"] = {{ [\"interface\"] = 16001, [\"build\"] = \"1.60.1\", [\"locale\"] = \"enUS\", [\"region\"] = \"eu\" }},\n\t[\"settings\"] = {{ [\"ruleset\"] = \"normal\" }},\n\t[\"characters\"] = {{\n\t\t[\"Player-1403-0A1B2C3D\"] = {{\n\t\t\t[\"guid\"] = \"Player-1403-0A1B2C3D\",\n\t\t\t[\"name\"] = \"Liraen\",\n\t\t\t[\"faction\"] = \"Alliance\",\n\t\t\t[\"race\"] = \"Human\",\n\t\t\t[\"class\"] = \"MAGE\",\n\t\t\t[\"level\"] = 40,\n\t\t\t[\"money\"] = {money},\n\t\t\t[\"updated\"] = {updated},\n\t\t\t[\"seen\"] = {{ [\"bags\"] = {updated}, [\"money\"] = {updated}, [\"professions\"] = {updated} }},\n\t\t\t[\"bags\"] = {{\n{bags}\t\t\t}},\n\t\t\t[\"professions\"] = {{ {{ [\"name\"] = \"Alchemy\", [\"rank\"] = 200, [\"max\"] = 225 }} }},\n\t\t\t[\"recipes\"] = {{\n{recipes}\t\t\t}},\n\t\t}},\n\t}},\n}}\n",
        money = h.money,
    )
}

fn engine_for(h: &World) -> (Engine, MarketKey) {
    let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
    let market = MarketKey::new(Region::Eu, "normal", House::Alliance);
    {
        let mut db = e.db();
        db.upsert_items(&h.items, NOW).unwrap();
        db.replace_recipes("demo", &h.recipes, NOW).unwrap();
        db.insert_snapshot(&MarketSnapshot { market: market.clone(), source: SourceKind::Demo, taken_at: NOW - 900, quotes: h.quotes.clone() }, NOW - 900).unwrap();
    }
    e.import_saved_variables(&save_text(h), NOW).unwrap();
    (e, market)
}

proptest! {
    #![proptest_config(cases(48))]

    /// Whatever the house and the character, the game's lists keep to the
    /// rules above.
    #[test]
    fn the_games_lists_keep_to_the_rules(h in arb_house()) {
        let (e, market) = engine_for(&h);
        let payload = check_payload(&e, &market, NOW).map_err(TestCaseError::fail)?;
        prop_assert_eq!(payload.characters.len(), 1, "the character trades here");
    }
}

/// The generated houses do make plans: the property above is not checked
/// on empty lists only.
#[test]
fn the_generated_houses_make_plans() {
    use proptest::strategy::ValueTree;
    let mut runner = proptest::test_runner::TestRunner::new(cases(48));
    let mut planned = 0;
    for _ in 0..48 {
        let h = arb_house().new_tree(&mut runner).unwrap().current();
        let (e, market) = engine_for(&h);
        let p = check_payload(&e, &market, NOW).unwrap();
        if p.characters.iter().any(|c| !c.crafts.is_empty()) {
            planned += 1;
        }
    }
    assert!(planned >= 5, "only {planned} of 48 houses gave a plan");
}

// --------------------------------------------------------------- replay

/// The saves the replay suite plays: the fixtures', then every `.lua`
/// file in `fixtures/replay/` (the owner's own saves, anonymised: dropped
/// there, they are played by this test and by the addon's
/// `test_replay.lua`).
pub(crate) fn replay_saves() -> Vec<(String, String)> {
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures");
    let mut files: Vec<std::path::PathBuf> =
        ["AzerothCapital.sample.lua", "addon_harness_output.lua", "vendor_harness_output.lua"].iter().map(|f| root.join(f)).collect();
    let mut dropped: Vec<std::path::PathBuf> = std::fs::read_dir(root.join("replay"))
        .map(|d| d.filter_map(|e| e.ok().map(|e| e.path())).filter(|p| p.extension().is_some_and(|x| x == "lua")).collect())
        .unwrap_or_default();
    dropped.sort();
    files.extend(dropped);
    files
        .into_iter()
        .map(|p| {
            let text = String::from_utf8_lossy(&std::fs::read(&p).unwrap_or_else(|e| panic!("{}: {e}", p.display()))).into_owned();
            (p.file_name().unwrap().to_string_lossy().into_owned(), text)
        })
        .collect()
}

/// The newest moment a save speaks of (its scan, its characters): the
/// replay's "now".
fn save_now(text: &str) -> i64 {
    let e = capital_savedvars::decode_file(text).expect("a save");
    let newest = e.characters.iter().map(|c| c.updated_at).chain(e.scan.iter().map(|s| s.at)).max().unwrap_or(NOW);
    newest + 3_600
}

/// Every save of the replay suite goes in, alone and on the demo market,
/// without an error, and what the game is handed from it keeps to the
/// rules.
#[test]
fn every_save_of_the_replay_suite_keeps_to_the_rules() {
    let saves = replay_saves();
    assert!(saves.len() >= 3, "the fixtures at least");
    for (name, text) in &saves {
        let now = save_now(text);
        // Alone: the save's own scan (when it has one) is the market.
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        e.import_saved_variables(text, now).unwrap_or_else(|err| panic!("{name}: {err}"));
        let market = e.active_market().unwrap();
        check_payload(&e, &market, now).unwrap_or_else(|err| panic!("{name}: {err}"));
        // Beside the demo market: every list has prices to work with.
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        e.seed_demo(now).unwrap();
        e.import_saved_variables(text, now).unwrap_or_else(|err| panic!("{name} on the demo market: {err}"));
        let market = e.active_market().unwrap();
        check_payload(&e, &market, now).unwrap_or_else(|err| panic!("{name} on the demo market: {err}"));
        // And again: a second import of the same save changes nothing that
        // breaks a rule.
        e.import_saved_variables(text, now).unwrap_or_else(|err| panic!("{name} again: {err}"));
        check_payload(&e, &market, now).unwrap_or_else(|err| panic!("{name} again: {err}"));
    }
}

/// The demo market itself keeps to the rules (the apps' screenshots and
/// the first run show it).
#[test]
fn the_demo_market_keeps_to_the_rules() {
    let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
    e.seed_demo(NOW).unwrap();
    let market = e.active_market().unwrap();
    let p = check_payload(&e, &market, NOW).unwrap();
    assert!(!p.characters.is_empty());
}

