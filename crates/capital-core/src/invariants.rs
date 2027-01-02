//! Invariants of the advice, checked on generated markets, characters and
//! books (property tests). Each test states a rule the advice must never
//! break, whatever the prices: never buy a unit above its ceiling, never
//! post under what a merchant pays once the house has its cut, never more
//! units than the house's demand allows, never a craft the character does
//! not know, never a fee or a deposit below zero, never more gold than the
//! gold less the reserve, essences bought the other way only when that
//! costs less. The cases are drawn by `proptest` from a fixed seed, so a
//! failure is the same on every run; the case that broke a rule is shrunk
//! to the smallest one and printed. `PROPTEST_RNG_SEED=<n>` and
//! `PROPTEST_CASES=<n>` draw other and more cases (a longer search).

use std::collections::{BTreeMap, HashMap, HashSet};

use proptest::collection::vec;
use proptest::option;
use proptest::prelude::*;
use proptest::test_runner::{RngSeed, TestCaseError};

use crate::allocate::{allocate, Action, ActionKind, Limits, Risk, Step};
use crate::auctions::{MarketSnapshot, PriceLevel, PriceQuote, SourceKind};
use crate::crafting::{evaluate_all, evaluate_all_with, make_pays, CraftingParams, Makers};
use crate::disenchant::{self, GREATER_ETERNAL, LESSER_ETERNAL};
use crate::fees::{AuctionDuration, FeeSchedule};
use crate::item::{ItemInfo, Quality};
use crate::market::{House, MarketKey, Region};
use crate::money::{apply_bps, format_money, parse_money, times, Copper};
use crate::outcome::{Evidence, Sample};
use crate::planner::{self, PlanContext, PlannerParams, QuantityRule, SupplyRule};
use crate::pricing::{PriceBook, SellStrategy, USUAL_CEILING};
use crate::recipe::{Reagent, Recipe};
use crate::trading::{find_flips, FlipParams, Reference, ReferenceKind};
use crate::vendor_flip;
use crate::ItemId;

/// Cases per property: enough to cover the shapes of a market, few enough
/// that the whole set runs in seconds.
fn cases(n: u32) -> ProptestConfig {
    let base = ProptestConfig::default();
    let rng_seed = match base.rng_seed {
        RngSeed::Random => RngSeed::Fixed(0x0AC0_0018),
        fixed => fixed,
    };
    let cases = if std::env::var_os("PROPTEST_CASES").is_some() { base.cases } else { n };
    ProptestConfig { cases, rng_seed, failure_persistence: None, ..base }
}

/// The materials and products of the generated books, and the essences of
/// one tier (bought either way: 3 lesser = 1 greater).
const GOODS: [ItemId; 6] = [1, 2, 3, 4, 5, 6];
const ESSENCES: [ItemId; 2] = [LESSER_ETERNAL, GREATER_ETERNAL];

fn all_items() -> Vec<ItemId> {
    GOODS.iter().chain(ESSENCES.iter()).copied().collect()
}

/// A quote as a house's feed or a scan gives it: an order book that
/// starts at the cheapest price (sometimes unknown), a market value near
/// it, sales a day, the region's figures.
fn arb_quote(item: ItemId) -> impl Strategy<Value = PriceQuote> {
    arb_quote_in(item, 1..300_000, 0..3_000)
}

prop_compose! {
    /// [`arb_quote`] with the cheapest price and the units listed beyond
    /// the order book kept within ranges (cheap materials, dear products).
    fn arb_quote_in(item: ItemId, prices: std::ops::Range<i64>, listed: std::ops::Range<u64>)(
        min in prices,
        mv_pct in 40u32..400,
        extra in listed,
        auctions in 1u32..60,
        sold in option::weighted(0.85, prop_oneof![1 => Just(0.0f64), 9 => 0.01f64..600.0]),
        sale_rate in option::of(0.0f64..1.0),
        avg_sale in option::of(1i64..400_000),
        change in option::of(-60.0f64..300.0),
        steps in vec((1i64..20_000, 1u64..400), 0..8),
    ) -> PriceQuote {
        let mv = ((min as f64) * f64::from(mv_pct) / 100.0).round().max(1.0) as Copper;
        let mut depth = Vec::new();
        let mut price = min;
        for (i, (step, q)) in steps.iter().enumerate() {
            if i > 0 {
                price += step;
            }
            depth.push(PriceLevel { price, quantity: *q });
        }
        let kept: u64 = depth.iter().map(|l| l.quantity).sum();
        PriceQuote {
            item_id: item,
            variant: String::new(),
            min_buyout: min,
            market_value: mv,
            median: mv,
            quantity: kept + extra,
            auctions,
            sold_per_day: sold,
            change_24h: change,
            sale_rate,
            avg_sale,
            depth,
        }
    }
}

prop_compose! {
    /// What the catalogues know of an item: what a merchant pays, and
    /// sometimes what one sells it for.
    fn arb_info(item: ItemId)(
        vendor_sell in option::of(1i64..60_000),
        vendor_buy in option::of(1i64..300_000),
        sold_by_vendor in any::<bool>(),
        max_stack in option::of(1u32..200),
    ) -> ItemInfo {
        let mut i = ItemInfo::named(item, format!("Item {item}"));
        i.vendor_sell = vendor_sell;
        i.vendor_buy = vendor_buy;
        i.sold_by_vendor = sold_by_vendor && vendor_buy.is_some();
        i.max_stack = max_stack;
        i
    }
}

fn arb_fees() -> impl Strategy<Value = FeeSchedule> {
    prop_oneof![
        Just(FeeSchedule::FACTION),
        Just(FeeSchedule::NEUTRAL),
        // Any schedule the settings accept (cut up to 50 %, deposits up to
        // ten times the merchant's price).
        (0u32..=5_000, [0u32..=100_000, 0u32..=100_000, 0u32..=100_000])
            .prop_map(|(cut_bps, deposit_bps)| FeeSchedule { cut_bps, duration_hours: [2, 8, 24], deposit_bps }),
    ]
}

fn arb_strategy() -> impl Strategy<Value = SellStrategy> {
    prop_oneof![Just(SellStrategy::Conservative), Just(SellStrategy::UndercutMin), Just(SellStrategy::MarketValue)]
}

/// A house: some items quoted, every item described, some usual prices.
#[derive(Clone, Debug)]
struct Market {
    quotes: Vec<PriceQuote>,
    items: Vec<ItemInfo>,
    usual: HashMap<ItemId, Copper>,
    fees: FeeSchedule,
    strategy: SellStrategy,
}

impl Market {
    fn book(&self) -> PriceBook {
        let snapshot = MarketSnapshot {
            market: MarketKey::new(Region::Eu, "normal", House::Alliance),
            source: SourceKind::Demo,
            taken_at: 1_000,
            quotes: self.quotes.clone(),
        };
        PriceBook::new(&snapshot, &self.items, self.fees.clone()).with_usual(self.usual.clone()).with_strategy(self.strategy)
    }
}

fn arb_market() -> impl Strategy<Value = Market> {
    let items = all_items();
    let per_item: Vec<_> = items
        .iter()
        .map(|id| {
            // Materials (1 to 3) cheap and plenty, products (4 to 6) dearer
            // and fewer, essences between: crafts that pay, and some that
            // do not.
            let quote = match id {
                1..=3 => arb_quote_in(*id, 1..3_000, 0..3_000),
                4..=6 => arb_quote_in(*id, 500..400_000, 0..120),
                _ => arb_quote_in(*id, 100..60_000, 0..200),
            };
            // The usual price: from a third to three times today's.
            (option::weighted(0.85, quote), arb_info(*id), option::of(30u32..300))
        })
        .collect();
    (per_item, arb_fees(), arb_strategy()).prop_map(move |(rows, fees, strategy)| {
        let mut quotes = Vec::new();
        let mut infos = Vec::new();
        let mut usual = HashMap::new();
        for (q, info, u) in rows {
            if let Some(q) = q {
                if let Some(u) = u {
                    usual.insert(q.item_id, ((q.min_buyout as f64) * f64::from(u) / 100.0).round().max(1.0) as Copper);
                }
                quotes.push(q);
            }
            infos.push(info);
        }
        Market { quotes, items: infos, usual, fees, strategy }
    })
}

/// Recipes over the generated items: a product, one to three other
/// reagents (essences among them), sometimes a random yield or a cooldown.
fn arb_recipes() -> impl Strategy<Value = Vec<Recipe>> {
    let items = all_items();
    let products = vec![4, 5, 6, 4, 5, 6, LESSER_ETERNAL, GREATER_ETERNAL, 1];
    let materials = vec![1, 2, 3, LESSER_ETERNAL, GREATER_ETERNAL];
    vec(
        (
            prop::sample::select(products),
            prop_oneof![4 => prop::sample::subsequence(materials, 1..=3), 1 => prop::sample::subsequence(items, 1..=3)],
            vec(1u32..6, 3),
            1u32..3,
            0u32..3,
            option::weighted(0.15, Just(3_600u32)),
        ),
        1..5,
    )
    .prop_map(|rows| {
        rows.into_iter()
            .enumerate()
            .filter_map(|(i, (product, reagents, qty, ymin, yextra, cooldown))| {
                let reagents: Vec<Reagent> =
                    reagents.into_iter().filter(|r| *r != product).zip(qty).map(|(item_id, quantity)| Reagent { item_id, quantity }).collect();
                (!reagents.is_empty()).then(|| Recipe {
                    spell_id: 100 + i as u32,
                    name: format!("Recipe {i}"),
                    profession: "alchemy".into(),
                    product_id: product,
                    yield_min: ymin,
                    yield_max: ymin + yextra,
                    reagents,
                    recipe_item_id: None,
                    taught_by: vec![],
                    skill_required: None,
                    cooldown_secs: cooldown,
                    aliases: Vec::new(),
                })
            })
            .collect()
    })
}

/// Recipes in a chain: two products that take a piece (6) and other
/// materials, one of which (3) can be made too, and the recipes of both, of
/// one to three units a craft.
fn arb_chain() -> impl Strategy<Value = Vec<Recipe>> {
    (vec(1u32..6, 8), 1u32..4, 1u32..4, any::<bool>()).prop_map(|(q, y6, y3, essence)| {
        let recipe = |i: u32, product: ItemId, yields: u32, reagents: Vec<(ItemId, u32)>| Recipe {
            spell_id: 200 + i,
            name: format!("Chain {i}"),
            profession: "alchemy".into(),
            product_id: product,
            yield_min: yields,
            yield_max: yields,
            reagents: reagents.into_iter().map(|(item_id, quantity)| Reagent { item_id, quantity }).collect(),
            recipe_item_id: None,
            taught_by: vec![],
            skill_required: None,
            cooldown_secs: None,
            aliases: Vec::new(),
        };
        let mut piece = vec![(1, q[0]), (2, q[1])];
        if essence {
            piece.push((LESSER_ETERNAL, 1));
        }
        vec![recipe(0, 4, 1, vec![(6, q[2]), (1, q[3])]), recipe(1, 5, 1, vec![(6, q[4]), (3, q[5]), (LESSER_ETERNAL, q[6])]), recipe(2, 6, y6, piece), recipe(3, 3, y3, vec![(1, q[7])])]
    })
}

fn arb_stock() -> impl Strategy<Value = BTreeMap<ItemId, u64>> {
    vec((prop::sample::select(all_items()), 0u64..60), 0..6).prop_map(|v| v.into_iter().collect())
}

fn arb_params() -> impl Strategy<Value = PlannerParams> {
    (
        prop_oneof![Just(0i64), 1i64..50_000, 50_000i64..20_000_000, 20_000_000i64..2_000_000_000],
        prop_oneof![4 => Just(0.25f64), 4 => 0.0f64..0.95, 1 => -0.5f64..1.5, 1 => Just(f64::NAN)],
        0.1f64..3.0,
        0.0f64..1.0,
        1u32..60,
        prop::bool::weighted(0.8),
        vec((prop::sample::select(all_items()), 0u64..40), 0..3),
        option::of(0.5f64..6.0),
        vec((prop::sample::select(all_items()), 0.0f64..400.0), 0..3),
    )
        .prop_map(|(budget, reserve, horizon_days, share, max_crafts, known_only, own, wait, pace)| PlannerParams {
            budget,
            reserve,
            horizon_days,
            max_market_share: share,
            max_crafts_per_recipe: max_crafts,
            known_only,
            own_supply: own.into_iter().collect(),
            own_pace: pace.into_iter().collect(),
            wait_days: wait,
            ..PlannerParams::default()
        })
}

fn arb_rules() -> impl Strategy<Value = (QuantityRule, SupplyRule, bool)> {
    (
        prop_oneof![Just(QuantityRule::Share), Just(QuantityRule::Liquidity)],
        prop_oneof![Just(SupplyRule::Shown), Just(SupplyRule::Bound), Just(SupplyRule::Ranked)],
        any::<bool>(),
    )
}

// ---------------------------------------------------------------- money

proptest! {
    #![proptest_config(cases(2_000))]

    /// A share of an amount never wraps around: within the range of
    /// copper, never below zero for an amount that is not.
    #[test]
    fn a_share_of_an_amount_never_wraps(amount in 0i64..=i64::MAX, bps in any::<u32>()) {
        let v = apply_bps(amount, bps);
        prop_assert!(v >= 0, "{amount} × {bps} bps = {v}");
        let exact = (i128::from(amount) * i128::from(bps)) / 10_000;
        prop_assert_eq!(i128::from(v), exact.min(i128::from(i64::MAX)));
    }

    #[test]
    fn a_unit_price_times_a_quantity_never_wraps(unit in 0i64..=i64::MAX, quantity in any::<u64>()) {
        let v = times(unit, quantity);
        prop_assert!(v >= 0);
        prop_assert_eq!(i128::from(v), (i128::from(unit) * i128::from(quantity)).min(i128::from(i64::MAX)));
    }

    /// What the apps write is what they read back.
    #[test]
    fn money_written_reads_back(amount in 0i64..1_000_000_000_000_000) {
        prop_assert_eq!(parse_money(&format_money(amount)), Some(amount));
    }

    /// The cut and the deposits: never below zero, the cut never more than
    /// the sale, the deposits lost never more than three listings' worth.
    #[test]
    fn fees_and_deposits_are_never_negative(
        fees in arb_fees(),
        gross in prop_oneof![0i64..1_000_000_000, 0i64..=i64::MAX],
        vendor in option::of(prop_oneof![-100i64..100_000, 0i64..=i64::MAX]),
        quantity in prop_oneof![0u64..10_000, any::<u64>()],
        p in prop_oneof![0.0f64..1.0, Just(f64::NAN), -1.0f64..2.0],
    ) {
        let cut = fees.cut(gross);
        prop_assert!(cut >= 0 && cut <= gross, "cut {cut} of {gross}");
        let net = fees.net_of_cut(gross);
        prop_assert!(net >= 0 && net <= gross, "net {net} of {gross}");
        prop_assert_eq!(crate::crafting::net_of_cut(gross, fees.cut_bps), net, "the crafts' net is the fees' net");
        for d in AuctionDuration::ALL {
            let deposit = fees.deposit(vendor, quantity, d);
            prop_assert!(deposit >= 0, "deposit {deposit} for {vendor:?} × {quantity}");
            let lost = fees.expected_deposit_loss(vendor, quantity, d, p);
            prop_assert!(lost >= 0, "deposits lost {lost}");
            prop_assert!(lost as f64 <= deposit as f64 * 3.0 + 1.0, "deposits lost {lost} > three of {deposit}");
        }
    }
}

// --------------------------------------------------------------- prices

proptest! {
    #![proptest_config(cases(400))]

    /// Buying: never below zero, never cheaper for more units, the unit
    /// price the total's share; a merchant's item never dearer than the
    /// merchant.
    #[test]
    fn buying_costs_more_for_more_units(m in arb_market(), n in 1u64..400, more in 0u64..400) {
        let book = m.book();
        for item in all_items() {
            let (Some(a), Some(b)) = (book.acquire(item, n), book.acquire(item, n + more)) else { continue };
            prop_assert!(a.total >= 0 && a.unit >= 0, "{item}: {a:?}");
            prop_assert!(b.total >= a.total, "{item}: {} units cost {} but {} cost {}", n + more, b.total, n, a.total);
            prop_assert!((a.unit as f64 - a.total as f64 / n as f64).abs() <= 0.5 + 1e-9, "{item}: unit {} of {}", a.unit, a.total);
            if let Some(v) = book.item(item).and_then(|i| i.vendor_price()) {
                prop_assert!(a.total <= times(v, n), "{item}: {} over the merchant's {}", a.total, times(v, n));
            }
        }
    }

    /// Selling: never under a copper, never over the usual ceiling (1.5
    /// times what the item usually sells for), the net after the cut no
    /// more than the price; the chance of a sale within its bounds.
    #[test]
    fn sale_prices_stay_under_the_usual_ceiling(m in arb_market(), days in 0.0f64..10.0) {
        let book = m.book();
        for item in all_items() {
            let usual = book.usual(item);
            let ceiling = usual.map(|u| ((u as f64) * USUAL_CEILING).round().max(1.0) as Copper);
            for p in [book.sell_price(item), book.sell_price_within(item, days), book.craft_sale_price(item), book.list_price(item)].into_iter().flatten() {
                prop_assert!(p >= 1, "{item}: {p}");
                if let Some(c) = ceiling {
                    prop_assert!(p <= c, "{item}: {p} over the ceiling {c} (usual {usual:?})");
                }
            }
            if let (Some(s), Some(n)) = (book.sell_price(item), book.net_sell_price(item)) {
                prop_assert!(n <= s && n >= 0, "{item}: net {n} of {s}");
            }
            let st = book.sell_through(item, 1);
            prop_assert!((0.05..=0.95).contains(&st), "{item}: sell-through {st}");
            if let Some(v) = book.craft_material_value(item) {
                if let Some(vendor) = book.item(item).and_then(|i| i.vendor_price()) {
                    prop_assert!(v <= vendor, "{item}: an owned unit counted {v}, over the merchant's {vendor}");
                }
            }
        }
    }
}

// ------------------------------------------------------------- essences

proptest! {
    #![proptest_config(cases(600))]

    /// An essence bought the other way (a greater split into three lesser,
    /// three lesser combined into a greater) only when it costs less than
    /// buying it as it is, and in the 3:1 ratio of the game.
    #[test]
    fn essences_bought_the_other_way_cost_less(m in arb_market(), n in 1u64..60) {
        let book = m.book();
        for item in ESSENCES {
            let direct = book.acquire(item, n).map(|a| a.total);
            let Some(b) = disenchant::essence_buy_here(&book, item, n, direct) else { continue };
            if let Some(d) = direct {
                prop_assert!(b.worth < d, "{item} ×{n}: counted {} by way of {}, {} bought as it is", b.worth, b.item_id, d);
            }
            prop_assert!(b.worth >= 0 && b.worth <= b.cost, "{b:?}");
            prop_assert_eq!(Some(b.cost), book.acquire(b.item_id, b.units).map(|a| a.total));
            prop_assert_eq!(b.wanted, n);
            if item == GREATER_ETERNAL {
                prop_assert_eq!((b.item_id, b.units, b.extra), (LESSER_ETERNAL, 3 * n, 0));
            } else {
                prop_assert_eq!((b.item_id, b.units), (GREATER_ETERNAL, n.div_ceil(3)));
                prop_assert_eq!(b.extra, 3 * b.units - n);
            }
            // The plan's price of the units: never more than as they are.
            let (gold, worth) = planner::buy_cost(&book, item, n).expect("a way to buy them");
            prop_assert!(gold >= 0 && worth <= gold);
            if let Some(d) = direct {
                prop_assert!(worth <= d, "{item} ×{n}: the plan counts {worth}, buying them as they are {d}");
            }
        }
    }

    /// The craft's evaluation counts a reagent bought the other way at no
    /// more than buying it as it is.
    #[test]
    fn a_craft_counts_an_essence_at_its_cheaper_form(m in arb_market(), recipes in arb_recipes()) {
        let book = m.book();
        let known: HashSet<u32> = recipes.iter().map(|r| r.spell_id).collect();
        for e in evaluate_all(&book, &recipes, &known, &CraftingParams::default()) {
            for r in &e.reagents {
                let Some(c) = &r.convert else { continue };
                if let Some(d) = c.direct {
                    prop_assert!(r.total_cost.is_some_and(|t| t < d), "{}: {:?} counted, {} as it is", e.name, r.total_cost, d);
                }
            }
            if e.complete {
                prop_assert!(e.cost >= 0, "{}: cost {}", e.name, e.cost);
                prop_assert!(e.expected_deposit_loss >= 0);
            }
        }
    }

    /// A reagent the crafter makes is counted at no more than buying it,
    /// less what making it must save; the others as without makers. So a
    /// craft never costs more for what its crafter can make.
    #[test]
    fn a_reagent_is_made_only_for_less(m in arb_market(), recipes in prop_oneof![arb_recipes(), arb_chain()]) {
        let book = m.book();
        let known: HashSet<u32> = recipes.iter().map(|r| r.spell_id).collect();
        let makers = Makers::new(&recipes, [known.clone()]);
        let bought: HashMap<u32, _> = evaluate_all(&book, &recipes, &known, &CraftingParams::default()).into_iter().map(|e| (e.spell_id, e)).collect();
        for e in evaluate_all_with(&book, &recipes, &known, &CraftingParams::default(), Some(&makers), |_| None) {
            let b = &bought[&e.spell_id];
            for (r, was) in e.reagents.iter().zip(&b.reagents) {
                let Some(m) = &r.make else {
                    prop_assert_eq!(r, was);
                    continue;
                };
                let total = r.total_cost.expect("what is made has a cost");
                prop_assert!(make_pays(total, m.buy_cost), "{}: made for {total}, bought for {:?}", r.name, m.buy_cost);
                prop_assert!(m.crafts * m.yields >= r.quantity && (m.crafts - 1) * m.yields < r.quantity);
                let maker = recipes.iter().find(|x| x.spell_id == m.spell_id).unwrap();
                prop_assert!(m.spell_id != e.spell_id && maker.product_id == r.item_id && !maker.has_cooldown() && maker.yield_min == maker.yield_max);
                prop_assert!(maker.reagents.iter().all(|g| g.item_id != e.product_id), "never from the product itself");
                if let Some(t) = was.total_cost.filter(|_| m.buy_cost.is_some()) {
                    prop_assert!(total <= t, "{}: {total} made, {t} bought", r.name);
                }
            }
        }
    }
}

// ------------------------------------------------------------ the plan

/// What a plan holds to, with or without the reagents the crafter makes: its
/// purchases within the gold less the reserve, only recipes the character
/// knows (unless asked otherwise), never more units than the player's share
/// of the sales nor than sell behind the units on sale, a cooldown crafted
/// once, the stock used no more than held, every quantity whole and above
/// zero, and no unit missing or bought for nothing. How many of its batches
/// make a reagent first.
fn plan_holds(
    m: &Market,
    recipes: &[Recipe],
    known: &HashSet<u32>,
    stock: &BTreeMap<ItemId, u64>,
    params: &PlannerParams,
    (quantity, supply, within_share): (QuantityRule, SupplyRule, bool),
    making: bool,
) -> Result<usize, TestCaseError> {
    let book = m.book();
    let makers = Makers::new(recipes, [known.clone()]);
    let makers = making.then_some(&makers);
    let evals = evaluate_all_with(&book, recipes, known, &CraftingParams::default(), makers, |_| None);
    let ctx = PlanContext { quantity, supply, within_share, makers, ..PlanContext::default() };
    let p = planner::plan_with(&book, recipes, &evals, stock, params, &ctx);

    let reserve = if params.reserve.is_finite() { params.reserve.clamp(0.0, 0.95) } else { 0.25 };
    prop_assert!(p.cash_available <= params.budget.max(0), "{} available of {}", p.cash_available, params.budget);
    prop_assert!(p.cash_available as f64 <= params.budget.max(0) as f64 * (1.0 - reserve) + 1.0, "the reserve is kept");
    prop_assert!(p.cash_needed >= 0 && p.cash_needed <= p.cash_available, "spends {} of {}", p.cash_needed, p.cash_available);
    prop_assert_eq!(p.cash_needed, p.shopping.iter().map(|s| s.cost).sum::<Copper>());
    let by_spell: HashMap<u32, &Recipe> = recipes.iter().map(|r| (r.spell_id, r)).collect();
    for c in &p.crafts {
        let r = by_spell[&c.spell_id];
        if params.known_only {
            prop_assert!(known.contains(&c.spell_id), "{}: planned, not known", c.name);
        }
        prop_assert!(c.crafts >= 1 && c.crafts <= params.max_crafts_per_recipe, "{}: {} crafts", c.name, c.crafts);
        if r.has_cooldown() {
            prop_assert!(c.crafts <= 1, "{}: {} crafts on a cooldown", c.name, c.crafts);
        }
        prop_assert!(c.cash >= 0);
        let sold = book.sold_per_day(c.product_id).unwrap_or(0.0);
        let have = params.own_supply.get(&c.product_id).copied().unwrap_or(0) as f64;
        let room = crate::velocity::day_room(sold, params.max_market_share, params.own_pace.get(&c.product_id).copied()) * params.horizon_days.max(0.0) - have;
        if quantity == QuantityRule::Share || within_share {
            prop_assert!(c.units <= room.max(0.0) + 1e-6, "{}: {} units for a share of {:.2}", c.name, c.units, room);
        }
        if supply != SupplyRule::Shown {
            let t = c.sell_time.expect("a batch sold at auction says when");
            let wait = params.wait_days.filter(|w| w.is_finite()).unwrap_or(params.horizon_days).max(0.0);
            let behind = sold * wait - t.ahead as f64 - have;
            prop_assert!(c.units <= behind.max(0.0) + 1e-6, "{}: {} units behind {} on sale", c.name, c.units, t.ahead);
        }
    }
    for s in &p.shopping {
        prop_assert!(s.quantity > 0 && s.cost >= 0, "{s:?}");
        prop_assert_eq!(s.for_crafts.iter().map(|(_, n)| n).sum::<u64>(), s.quantity, "each unit is for a craft");
        if let (Some(c), Some(d)) = (&s.convert, book.acquire(s.item_id, s.quantity)) {
            prop_assert!(c.worth < d.total, "{}: {} the other way, {} as it is", s.name, c.worth, d.total);
        }
    }
    // A reagent is made or bought, one way for every batch that could make it.
    for k in p.crafts.iter().flat_map(|c| &c.makes) {
        for (spell, n) in p.shopping.iter().filter(|s| s.item_id == k.item_id).flat_map(|s| &s.for_crafts) {
            let ways = makers.map_or(0, |m| m.of(by_spell[spell], k.item_id).iter().filter(|m| m.recipe.spell_id == k.spell_id).count());
            prop_assert!(ways == 0, "{}: made for one batch, {n} bought for {spell}", k.item_name);
        }
    }
    for (item, used) in &p.from_stock {
        prop_assert!(*used <= stock.get(item).copied().unwrap_or(0), "{item}: {used} used from the stock");
    }
    // Every unit the crafts take (those that make their reagents first
    // included) is held, bought or made; and nothing is bought over
    // that. (Essences change form on the way: not counted here.)
    let mut left: BTreeMap<ItemId, i64> = BTreeMap::new();
    let mut spare: BTreeMap<ItemId, i64> = BTreeMap::new();
    for (item, n) in p.from_stock.iter().copied().chain(p.shopping.iter().map(|s| (s.item_id, s.quantity))) {
        *left.entry(item).or_default() += n as i64;
    }
    for c in &p.crafts {
        for g in by_spell[&c.spell_id].normalized_reagents() {
            *left.entry(g.item_id).or_default() -= i64::from(g.quantity) * i64::from(c.crafts);
        }
        for k in &c.makes {
            let r = by_spell[&k.spell_id];
            prop_assert!(making && known.contains(&k.spell_id) && r.product_id == k.item_id && r.yield_min == r.yield_max && !r.has_cooldown(), "{k:?}");
            prop_assert!(k.crafts >= 1 && k.units >= 1 && k.units <= u64::from(k.crafts) * u64::from(r.yield_min), "{k:?}");
            *left.entry(k.item_id).or_default() += i64::from(k.crafts) * i64::from(r.yield_min);
            *spare.entry(k.item_id).or_default() += i64::from(k.crafts) * i64::from(r.yield_min - 1);
            for g in r.normalized_reagents() {
                *left.entry(g.item_id).or_default() -= i64::from(g.quantity) * i64::from(k.crafts);
            }
        }
    }
    for (item, n) in left.iter().filter(|(i, _)| GOODS.contains(i)) {
        prop_assert!(*n >= 0 && *n <= spare.get(item).copied().unwrap_or(0), "{item}: {n} left over, {:?} could be", spare.get(item));
    }
    Ok(p.crafts.iter().filter(|c| !c.makes.is_empty()).count())
}

proptest! {
    #![proptest_config(cases(1_000))]

    /// The production plan ([`plan_holds`]) on any recipes.
    #[test]
    fn the_plan_keeps_to_gold_demand_and_known_recipes(
        m in arb_market(),
        recipes in arb_recipes(),
        known_mask in vec(prop::bool::weighted(0.75), 5),
        stock in arb_stock(),
        params in arb_params(),
        (quantity, supply, within_share) in arb_rules(),
        making in any::<bool>(),
    ) {
        let known: HashSet<u32> = recipes.iter().zip(known_mask.iter().cycle()).filter(|(_, k)| **k).map(|(r, _)| r.spell_id).collect();
        plan_holds(&m, &recipes, &known, &stock, &params, (quantity, supply, within_share), making)?;
    }

    /// And on recipes that take something their crafter can make, often for
    /// less than it costs.
    #[test]
    fn a_plan_that_makes_its_reagents_keeps_to_the_same(
        m in arb_market(),
        recipes in arb_chain(),
        stock in arb_stock(),
        budget in 100_000i64..200_000_000,
        crafts in 1u32..40,
        (quantity, supply, within_share) in arb_rules(),
    ) {
        let known: HashSet<u32> = recipes.iter().map(|r| r.spell_id).collect();
        // Products that sell, so that there is a plan to look at.
        let mut m = m;
        for q in &mut m.quotes {
            if q.item_id == 4 || q.item_id == 5 {
                (q.min_buyout, q.market_value, q.median, q.sold_per_day) = (q.min_buyout * 4, q.market_value * 4, q.median * 4, Some(200.0));
                q.depth.clear();
            }
        }
        let params = PlannerParams { budget, max_crafts_per_recipe: crafts, ..PlannerParams::default() };
        let made = plan_holds(&m, &recipes, &known, &stock, &params, (quantity, supply, within_share), true)?;
        MADE.fetch_add(made, std::sync::atomic::Ordering::Relaxed);
    }
}

/// Batches of [`plan_holds`] that made a reagent.
static MADE: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);

/// The plans above do make reagents: a check of the check.
#[test]
fn the_random_plans_do_make_reagents() {
    a_plan_that_makes_its_reagents_keeps_to_the_same();
    let made = MADE.load(std::sync::atomic::Ordering::Relaxed);
    assert!(made >= 50, "{made} batches made a reagent");
}

// ------------------------------------------------------------ bargains

proptest! {
    #![proptest_config(cases(400))]

    /// Bargains: no unit bought above the line's ceiling, the line within
    /// the budget and the player's share of the sales, earning at least
    /// the least profit a unit.
    #[test]
    fn bargains_never_buy_above_their_ceiling(
        m in arb_market(),
        refs in vec(option::of(1i64..400_000), GOODS.len()),
        budget in 0i64..50_000_000,
        discount in 0.0f64..0.6,
        min_sold in 0.0f64..20.0,
        min_profit in 1i64..500,
        share in 0.0f64..1.0,
        world in vec(option::of(-1.5f64..1.5), GOODS.len()),
    ) {
        let book = m.book().with_world_moves(GOODS.iter().zip(world).filter_map(|(id, w)| Some((*id, w?))).collect());
        let references: HashMap<ItemId, Reference> = GOODS
            .iter()
            .zip(refs)
            .filter_map(|(id, p)| Some((*id, Reference { price: p?, kind: ReferenceKind::HistoryMedian })))
            .collect();
        let params = FlipParams { budget, min_discount: discount, min_sold_per_day: min_sold, min_profit_per_unit: min_profit, max_share: share, ..FlipParams::default() };
        for f in find_flips(&book, &references, &params) {
            prop_assert!(f.quantity >= 1, "{f:?}");
            prop_assert!(f.buy_unit <= f.max_buy, "{}: buys at {} over its ceiling {}", f.name, f.buy_unit, f.max_buy);
            prop_assert!(f.total_cost <= budget, "{}: {} over the budget {budget}", f.name, f.total_cost);
            prop_assert!(f.total_cost <= times(f.max_buy, f.quantity), "{}: {} for {} units at most {} each", f.name, f.total_cost, f.quantity, f.max_buy);
            prop_assert!(f.quantity <= f.max_quantity, "{}: {} units, the share of the sales {}", f.name, f.quantity, f.max_quantity);
            prop_assert!(f.net_per_unit >= min_profit && f.total_profit > 0, "{f:?}");
            // One that counts on the days ahead: twice today's price at most.
            prop_assert!(f.ahead || !f.comeback);
            let today = book.quote(f.item_id).map_or(0, |q| q.market_value);
            prop_assert!(f.sell_unit <= today.max(1) * if f.comeback { 2 } else { 1 }, "{f:?} at {today}");
        }
    }

    /// Buying at auction to sell to a merchant: only under what the
    /// merchant pays, the gold within reach.
    #[test]
    fn merchant_bargains_buy_under_what_the_merchant_pays(m in arb_market(), min_profit in 1i64..500) {
        let book = m.book();
        let vendor = |id: ItemId| book.item(id).and_then(|i| i.vendor_sell);
        for f in crate::merchant::vendor_flips(&book, vendor, min_profit) {
            prop_assert!(f.max_unit < f.vendor_sell, "{}: ceiling {} at the merchant's {}", f.name, f.max_unit, f.vendor_sell);
            prop_assert!(f.quantity >= 1 && f.cost <= times(f.max_unit, f.quantity), "{f:?}");
            prop_assert!(f.profit >= min_profit && f.profit > 0, "{f:?}");
        }
    }

    /// The scan's purchases to sell to a merchant: every lot under the
    /// merchant's price; the plan within the gold and the bag slots, whole
    /// auctions of an item, the cheapest units of a commodity.
    #[test]
    fn vendor_flips_stay_within_gold_and_bags(
        listings in vec((1u32..6, 1u64..40, 1i64..20_000), 0..40),
        prices in vec(option::of(1i64..2_000), 6),
        commodity in vec(any::<bool>(), 6),
        stack in vec(1u64..40, 6),
        budget in prop_oneof![Just(0i64), 0i64..200_000, 0i64..5_000_000],
        slots in option::of(0u64..30),
    ) {
        let ls: Vec<vendor_flip::Listing> = listings
            .iter()
            .map(|(item, units, buyout)| vendor_flip::Listing { item_id: *item, variant: String::new(), units: *units, buyout: *buyout })
            .collect();
        let groups = vendor_flip::opportunities(&ls, |id, _| prices[id as usize], |id, _| commodity[id as usize]);
        for g in &groups {
            prop_assert!(!g.lots.is_empty() && g.profit > 0);
            for lot in &g.lots {
                prop_assert!(lot.units >= 1 && lot.profit > 0, "{lot:?}");
                prop_assert!(lot.cost < times(g.vendor_unit, lot.units), "a lot of {} for {} at the merchant's {}", lot.units, lot.cost, g.vendor_unit);
            }
        }
        let plan = vendor_flip::optimize(&groups, budget, slots, |id| stack[id as usize], Some(2_000));
        prop_assert!(plan.cost >= 0 && plan.cost <= budget.max(0), "spends {} of {budget}", plan.cost);
        prop_assert!(plan.profit >= 0);
        let mut used = 0u64;
        for (gi, pk) in &plan.picks {
            let g = &groups[*gi];
            let s = stack[g.item_id as usize];
            prop_assert!(pk.units > 0 && pk.units == pk.lot_units.values().sum::<u64>(), "{pk:?}");
            for (li, n) in &pk.lot_units {
                let lot = &g.lots[*li];
                prop_assert!(*n <= lot.units, "{n} of a lot of {}", lot.units);
                if g.kind == vendor_flip::Kind::Item {
                    prop_assert_eq!(*n, lot.units, "an auction is bought whole");
                    used += lot.units.div_ceil(s);
                }
            }
            if g.kind == vendor_flip::Kind::Commodity {
                used += pk.units.div_ceil(s);
            }
        }
        if let Some(sl) = slots {
            prop_assert!(used <= sl, "{used} slots of {sl}");
        }
    }
}

// ------------------------------------------------------ disenchanting

/// Gear on sale to disenchant, and the dusts, essences and shards it gives.
fn arb_gear_market() -> impl Strategy<Value = Market> {
    let results = [
        disenchant::STRANGE_DUST,
        disenchant::SOUL_DUST,
        disenchant::VISION_DUST,
        disenchant::DREAM_DUST,
        disenchant::ILLUSION_DUST,
        disenchant::LESSER_MAGIC,
        disenchant::GREATER_MAGIC,
        disenchant::LESSER_ASTRAL,
        disenchant::GREATER_ASTRAL,
        disenchant::LESSER_MYSTIC,
        disenchant::GREATER_MYSTIC,
        disenchant::LESSER_NETHER,
        disenchant::GREATER_NETHER,
        LESSER_ETERNAL,
        GREATER_ETERNAL,
        disenchant::SMALL_GLIMMERING,
        disenchant::LARGE_GLIMMERING,
        disenchant::SMALL_GLOWING,
        disenchant::LARGE_GLOWING,
        disenchant::SMALL_RADIANT,
        disenchant::LARGE_RADIANT,
        disenchant::SMALL_BRILLIANT,
        disenchant::LARGE_BRILLIANT,
        disenchant::NEXUS_CRYSTAL,
    ];
    let gear: Vec<_> = (0..6u32)
        .map(|i| {
            let id = 70_000 + i;
            (
                arb_quote(id),
                prop_oneof![Just(Quality::Uncommon), Just(Quality::Rare), Just(Quality::Epic)],
                any::<bool>(),
                5u32..80,
                option::of(1i64..20_000),
            )
        })
        .collect();
    let results: Vec<_> = results.iter().map(|id| (option::weighted(0.9, arb_quote(*id)), arb_info(*id))).collect();
    (gear, results, arb_fees()).prop_map(|(gear, results, fees)| {
        let mut quotes = Vec::new();
        let mut items = Vec::new();
        for (q, quality, weapon, level, vendor) in gear {
            let mut info = ItemInfo::named(q.item_id, format!("Gear {}", q.item_id));
            info.quality = Some(quality);
            info.class_name = Some(if weapon { "Weapon" } else { "Armor" }.into());
            info.item_level = Some(level);
            info.vendor_sell = vendor;
            items.push(info);
            quotes.push(q);
        }
        for (q, info) in results {
            quotes.extend(q);
            items.push(info);
        }
        Market { quotes, items, usual: HashMap::new(), fees, strategy: SellStrategy::default() }
    })
}

proptest! {
    #![proptest_config(cases(300))]

    /// Gear bought to disenchant: never above the ceiling (the bargains'
    /// least profit and discount under what it gives), within the budget,
    /// no more pieces than the results' sales allow, all the deals
    /// together within each result's share of its sales.
    #[test]
    fn gear_to_disenchant_never_buys_above_its_ceiling(
        m in arb_gear_market(),
        budget in 0i64..20_000_000,
        discount in 0.0f64..0.6,
        min_profit in 1i64..2_000,
        share in 0.01f64..1.0,
    ) {
        let book = m.book();
        let params = FlipParams { budget, min_discount: discount, min_profit_per_unit: min_profit, max_share: share, ..FlipParams::default() };
        let deals = disenchant::disenchant_deals(&book, &params, 1_000, 86_400);
        let mut made: HashMap<ItemId, f64> = HashMap::new();
        for d in &deals {
            prop_assert!(d.quantity >= 1 && d.profit > 0, "{d:?}");
            prop_assert!(d.buy_unit <= d.max_unit, "{}: buys at {} over its ceiling {}", d.name, d.buy_unit, d.max_unit);
            prop_assert!(d.max_unit < d.expected, "{}: ceiling {} for {} expected", d.name, d.max_unit, d.expected);
            prop_assert!(d.cost <= budget, "{}: {} over {budget}", d.name, d.cost);
            prop_assert!(d.cost <= times(d.max_unit, d.quantity), "{}: {} for {} at most {} each", d.name, d.cost, d.quantity, d.max_unit);
            for r in &d.results {
                *made.entry(r.item_id).or_default() += r.units;
            }
        }
        let share = params.max_share.clamp(0.0, 1.0);
        for (item, units) in made {
            let Some(sold) = book.sold_per_day(item).filter(|s| *s > 0.0) else { continue };
            let cap = (sold * share).floor().max(1.0);
            prop_assert!(units <= cap + 1e-6, "{item}: {units:.2} made, {cap} sold a day at the share");
        }
    }
}

// ------------------------------------------------------- today's plan

fn arb_action(i: usize) -> impl Strategy<Value = Action> {
    (
        vec((prop_oneof![Just(0i64), 1i64..200_000, -1_000i64..0], 0.0f64..30.0, vec(-50_000.0f64..100_000.0, 1..6)), 1..6),
        prop_oneof![Just(ActionKind::Craft), Just(ActionKind::Flip), Just(ActionKind::Carry), Just(ActionKind::Sell)],
    )
        .prop_map(move |(steps, kind)| {
            let n = steps.iter().map(|s| s.2.len()).max().unwrap_or(1);
            Action {
                kind,
                item_id: i as ItemId,
                key: format!("a{i}"),
                name: format!("Action {i}"),
                steps: steps
                    .into_iter()
                    .map(|(gold, minutes, mut v)| {
                        v.resize(n, *v.last().unwrap_or(&0.0));
                        Step { gold, minutes, value: Sample(v) }
                    })
                    .collect(),
                evidence: Evidence::FirstEstimate,
                cases: 0,
            }
        })
}

proptest! {
    #![proptest_config(cases(300))]

    /// Today's plan: its gold within the gold less the reserve, its minutes
    /// within the time, each line as many steps as its action has.
    #[test]
    fn todays_plan_spends_no_more_than_the_gold_and_time(
        actions in (0usize..6).prop_flat_map(|n| (0..n).map(arb_action).collect::<Vec<_>>()),
        cash in prop_oneof![Just(0i64), 0i64..1_000_000],
        minutes in option::of(0.0f64..120.0),
        wealth in 0i64..5_000_000,
        risk in prop_oneof![Just(Risk::Bold), Just(Risk::Balanced), Just(Risk::Prudent)],
        previous in vec((0usize..6, 1usize..6), 0..4),
    ) {
        let limits = Limits { cash, minutes, wealth };
        let prev: Vec<(String, usize)> = previous.into_iter().map(|(a, s)| (format!("a{a}"), s)).collect();
        for prev in [None, Some(prev.as_slice())] {
            let a = allocate(&actions, &limits, risk, prev);
            prop_assert!(a.gold <= cash.max(0), "spends {} of {cash}", a.gold);
            if let Some(m) = minutes {
                prop_assert!(a.minutes <= m + 1e-6, "takes {} minutes of {m}", a.minutes);
            }
            let mut spent = 0;
            for l in &a.lines {
                let act = &actions[l.action];
                prop_assert!(l.steps >= 1 && l.steps <= act.steps.len());
                let gold: Copper = act.steps[..l.steps].iter().map(|s| s.gold).sum();
                prop_assert_eq!(l.gold, gold);
                spent += l.gold;
            }
            prop_assert_eq!(spent, a.gold);
        }
    }
}

// ------------------------------------------------------- the stock sold

proptest! {
    #![proptest_config(cases(400))]

    /// Essences held, sold converted: only when that nets more, in whole
    /// conversions of the game's 3:1.
    #[test]
    fn essences_are_sold_converted_only_when_it_pays(m in arb_market(), quantity in 1u64..80) {
        let book = m.book();
        let net = |id: ItemId, n: u64| book.net_sale_value(id, n);
        for item in ESSENCES {
            let Some(s) = disenchant::essence_sale(item, quantity, net) else { continue };
            let as_is = net(item, quantity).expect("priced");
            prop_assert!(s.net > as_is && s.gain == s.net - as_is, "{s:?} against {as_is}");
            if item == GREATER_ETERNAL {
                prop_assert_eq!(s.made, quantity * 3);
            } else {
                prop_assert_eq!(s.made, quantity / 3);
                prop_assert!(s.made >= 1);
            }
        }
    }
}

// ------------------------------------------------ resales and chances

proptest! {
    #![proptest_config(cases(400))]

    /// Goods bought from a merchant to sell at auction: each unit nets more
    /// than it costs by the least profit, never counted above ten times the
    /// merchant's price, in whole purchases, within the gold, one trip and
    /// the player's share of the sales.
    #[test]
    fn merchant_resales_net_more_than_they_cost(
        m in arb_market(),
        offers in vec((prop::sample::select(all_items()), 1i64..50_000, 1u32..20, option::of(0u32..30)), 0..8),
        budget in 0i64..5_000_000,
        min_profit in 1i64..500,
        share in 0.0f64..1.0,
    ) {
        let book = m.book();
        let offers: Vec<crate::merchant::MerchantOffer> = offers
            .into_iter()
            .enumerate()
            .map(|(i, (item, price, stack, available))| crate::merchant::MerchantOffer {
                npc_id: 500 + i as u32,
                merchant: format!("Merchant {i}"),
                faction: None,
                item_id: item,
                price: Some(price),
                stack,
                available,
                favor: None,
                seen_at: 1_000,
            })
            .collect();
        let params = FlipParams { budget, min_profit_per_unit: min_profit, max_share: share, min_sold_per_day: 0.0, ..FlipParams::default() };
        for r in crate::merchant::merchant_resales(&book, &HashMap::new(), &offers, &params, None, |_| true, 0) {
            prop_assert!(r.profit_unit >= min_profit && r.net_unit - r.buy_unit == r.profit_unit, "{r:?}");
            prop_assert!(r.net_unit <= r.sell_unit, "{r:?}");
            prop_assert!(r.sell_unit <= r.buy_unit.max(1) * crate::merchant::RESALE_MARKUP, "{r:?}");
            prop_assert!(r.quantity >= 1 && r.quantity % u64::from(r.stack) == 0, "{r:?}");
            prop_assert!(r.cost <= budget, "{}: {} over {budget}", r.name, r.cost);
            prop_assert!(r.quantity <= crate::merchant::trip_units(book.item(r.item_id).and_then(|i| i.max_stack)), "{r:?}");
            let cap = crate::merchant::share_cap(book.sold_per_day(r.item_id), share).unwrap_or(0);
            prop_assert!(r.quantity <= cap, "{}: {} units, the share of the sales {cap}", r.name, r.quantity);
            if let Some(left) = r.available {
                prop_assert!(r.quantity <= u64::from(left) * u64::from(r.stack));
            }
        }
    }

    /// Chances are chances: between 0 and 1 whatever goes in.
    #[test]
    fn chances_stay_between_zero_and_one(
        quantity in 0u64..10_000,
        ahead in prop_oneof![0.0f64..10_000.0, Just(f64::NAN), Just(f64::INFINITY), -10.0f64..0.0],
        above in prop_oneof![0.0f64..20.0, Just(1.0f64), Just(f64::NAN), Just(f64::INFINITY)],
        per_hour in prop_oneof![0.0f64..500.0, Just(f64::NAN), -5.0f64..0.0],
        hours in prop_oneof![Just(2.0f64), Just(8.0), Just(24.0), 0.0f64..100.0, Just(f64::NAN)],
        correction in prop_oneof![0.1f64..5.0, Just(f64::NAN), Just(0.0)],
        lambda in prop_oneof![0.0f64..2_000.0, Just(f64::NAN)],
        k in 0u64..3_000,
        z in -50.0f64..50.0,
        p in prop_oneof![0.0f64..1.0, -1.0f64..2.0, Just(f64::NAN)],
    ) {
        let unit = |x: f64| (0.0..=1.0).contains(&x);
        prop_assert!(unit(crate::liquidity::sell_chance(quantity, ahead, above, per_hour, hours)));
        let o = crate::liquidity::sell_odds(quantity, ahead, per_hour, hours, correction);
        prop_assert!(unit(o.p_first) && unit(o.frac_sold), "{o:?}");
        prop_assert!(o.listings >= 1.0 && o.listings <= crate::fees::MAX_LISTINGS as f64 + 1e-9, "{o:?}");
        prop_assert!(unit(crate::liquidity::poisson_at_least(lambda, k)));
        prop_assert!(unit(crate::liquidity::normal_cdf(z)));
        let lost = crate::fees::expected_lost_listings(p);
        prop_assert!((0.0..=crate::fees::MAX_LISTINGS as f64).contains(&lost), "{lost}");
        let (s, l) = planner::unit_sells(quantity as f64, per_hour * 24.0);
        prop_assert!(unit(s) && (0.0..=crate::fees::MAX_LISTINGS as f64).contains(&l), "{s} {l}");
    }
}

// --------------------------------------------------- the path to 300

fn arb_skill_recipes() -> impl Strategy<Value = Vec<crate::leveling::SkillRecipe>> {
    let items = all_items();
    vec(
        (
            1u32..290,
            1u32..60,
            prop::sample::subsequence(items.clone(), 1..=3),
            vec(1u32..5, 3),
            prop::sample::select(vec![0, 4, 5, 6, LESSER_ETERNAL]),
            option::weighted(0.2, 1u32..300),
            any::<bool>(),
        ),
        1..10,
    )
    .prop_map(|rows| {
        rows.into_iter()
            .enumerate()
            .map(|(i, (yellow, span, reagents, qty, product, learn, item))| crate::leveling::SkillRecipe {
                spell_id: 300 + i as u32,
                recipe_id: None,
                name: format!("Step {i}"),
                profession: "tailoring".into(),
                product_id: product,
                yield_min: 1,
                yield_max: 1,
                reagents: reagents.into_iter().zip(qty).map(|(item_id, quantity)| Reagent { item_id, quantity }).collect(),
                taught_by: if item { vec![900 + i as u32] } else { Vec::new() },
                learn: learn.filter(|_| item),
                yellow,
                grey: (yellow + span).min(400),
                cooldown_secs: None,
            })
            .collect()
    })
}

proptest! {
    #![proptest_config(cases(1_000))]

    /// The path to 300: every craft it counts gives points where it is
    /// made (never grey), each stretch starts where the last ended, a
    /// recipe not known is learned on the way, and every figure is a
    /// quantity or an amount of gold, never below zero.
    #[test]
    fn the_path_gives_points_and_never_counts_below_zero(
        m in arb_market(),
        recipes in arb_skill_recipes(),
        known_mask in vec(any::<bool>(), 10),
        skill in 1u32..250,
        stock in arb_stock(),
    ) {
        use crate::leveling::{plan, LevelingInput, LevelingParams, RecipeSource, Step as LStep};
        let book = m.book();
        let known: HashSet<u32> = recipes.iter().zip(known_mask.iter().cycle()).filter(|(_, k)| **k).map(|(r, _)| r.spell_id).collect();
        let none = HashSet::new();
        let trainer = HashMap::new();
        let merchants = HashMap::new();
        let stock: HashMap<ItemId, u64> = stock.into_iter().collect();
        let input = LevelingInput {
            profession: "tailoring", skill, cap: 300, level: 60, recipes: &recipes, known: &known, known_recipes: &none,
            ranks: &[], trainer: &trainer, trainer_reach: None, untaught: &HashSet::new(), stock: &stock, own_supply: &stock, merchants: &merchants,
        };
        let p = plan(&book, &input, &LevelingParams { min_sold_per_day: 0.5, ..LevelingParams::default() });
        prop_assert!(p.from == skill && p.to >= p.from && p.to <= p.target, "{} → {} of {}", p.from, p.to, p.target);
        prop_assert!(p.cost_materials >= 0 && p.cost_recipes >= 0 && p.recovered >= 0 && p.cost_spare >= 0, "{p:?}");
        let mut at = skill;
        let mut learned = HashSet::new();
        for s in &p.steps {
            let LStep::Craft(c) = s else { continue };
            prop_assert_eq!(c.from, at, "a stretch starts where the last ended");
            prop_assert!(c.to > c.from && c.to <= c.grey, "{}: {} → {} turns grey at {}", c.name, c.from, c.to, c.grey);
            prop_assert!(c.crafts >= 1 && c.crafts as f64 >= c.expected_crafts - 1e-9, "{c:?}");
            prop_assert!(c.cost >= 0 && c.recipe_cost >= 0 && c.recovered >= 0 && c.spare_cost >= 0, "{c:?}");
            match c.source {
                RecipeSource::Known => prop_assert!(known.contains(&c.spell_id) || learned.contains(&c.spell_id), "{}: counted known, never learned", c.name),
                RecipeSource::Trainer { .. } | RecipeSource::Item { .. } => {
                    prop_assert!(!known.contains(&c.spell_id), "{}: learned again", c.name);
                    learned.insert(c.spell_id);
                }
            }
            for r in &c.reagents {
                prop_assert!(r.have + r.converted + r.buy <= r.quantity + r.have && r.short <= r.buy && r.cost >= 0, "{r:?}");
            }
            at = c.to;
        }
        for s in &p.shopping {
            prop_assert!(s.quantity > 0 && s.short <= s.quantity && s.total >= 0, "{s:?}");
            if let (Some(c), Some(d)) = (&s.convert, book.acquire(s.item_id, s.quantity)) {
                prop_assert!(c.worth < d.total, "{}: {} the other way, {} as it is", s.item_id, c.worth, d.total);
            }
        }
    }
}
