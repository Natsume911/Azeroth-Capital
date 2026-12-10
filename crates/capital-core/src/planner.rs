//! Production planner: how to spend a limited budget across recipes.
//!
//! The planner allocates crafts one at a time to the recipe with the best
//! *marginal* return on cash, so budget, owned reagents and order-book depth
//! are shared between recipes instead of being counted once per recipe.
//!
//! Two effects make each extra craft less attractive, which keeps the plan
//! realistic:
//! * **Price impact on the output**: every unit we add to the market lowers
//!   the price we can expect. We model it as a linear decay of the sale
//!   price, reaching `impact_at_cap` when we reach our demand cap.
//! * **Walking the reagent book**: buying more reagents costs more per unit
//!   when depth is known.
//!
//! Owned reagents are consumed first and are valued at their opportunity
//! cost (what we would get by selling them), so the plan never pretends
//! they are free; but they don't consume cash.

use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashMap};

use crate::crafting::CraftEvaluation;
use crate::money::Copper;
use crate::pricing::PriceBook;
use crate::recipe::Recipe;
use crate::ItemId;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct PlannerParams {
    /// Cash the player is willing to spend.
    pub budget: Copper,
    /// Fraction of the budget always kept in reserve (0.25 = 25 %).
    pub reserve: f64,
    /// Planning horizon in days: how much of the daily volume we target.
    pub horizon_days: f64,
    /// Maximum share of the product's daily volume we plan to supply.
    pub max_market_share: f64,
    /// Hard cap on crafts per recipe.
    pub max_crafts_per_recipe: u32,
    /// Price decay at the demand cap (0.10 = −10 %).
    pub impact_at_cap: f64,
    /// Minimum expected profit per craft to consider a recipe.
    pub min_profit: Copper,
    /// Only plan recipes the character knows.
    pub known_only: bool,
    /// A recipe whose whole batch would earn less than this is left out
    /// (its materials are not bought): crumbs cost more time at the auction
    /// house than they earn. Capped at 5 % of the cash available, so a small
    /// budget still gets a plan.
    #[serde(default = "default_min_batch_profit")]
    pub min_batch_profit: Copper,
    /// Units of each product the player already has to sell (bags, bank,
    /// mail, on auction): they take their share of the demand first.
    #[serde(default)]
    pub own_supply: BTreeMap<ItemId, u64>,
}

fn default_min_batch_profit() -> Copper {
    5_000
}

impl Default for PlannerParams {
    fn default() -> Self {
        PlannerParams {
            budget: 0,
            reserve: 0.25,
            horizon_days: SELL_WINDOW_DAYS,
            max_market_share: 0.10,
            max_crafts_per_recipe: 50,
            impact_at_cap: 0.10,
            min_profit: 1,
            known_only: true,
            min_batch_profit: default_min_batch_profit(),
            own_supply: BTreeMap::new(),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct PlannedCraft {
    pub spell_id: u32,
    pub name: String,
    pub product_id: ItemId,
    pub product_name: String,
    pub crafts: u32,
    /// Cash spent on reagents for these crafts.
    pub cash: Copper,
    /// Expected profit including price impact and opportunity cost of owned
    /// reagents.
    pub expected_profit: Copper,
    /// Expected units produced.
    pub units: f64,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ShoppingLine {
    pub item_id: ItemId,
    pub name: String,
    pub quantity: u64,
    pub cost: Copper,
    pub from_vendor: bool,
    /// The planned crafts this purchase is for, the biggest share first.
    #[serde(default)]
    pub used_for: Vec<String>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ProductionPlan {
    pub crafts: Vec<PlannedCraft>,
    pub shopping: Vec<ShoppingLine>,
    /// Owned reagents the plan consumes.
    pub from_stock: Vec<(ItemId, u64)>,
    pub cash_needed: Copper,
    pub cash_available: Copper,
    pub expected_profit: Copper,
    /// Human-readable reasons why some candidates were excluded.
    pub notes: Vec<String>,
    /// Recipes left out because their product has no sales volume data.
    #[serde(default)]
    pub no_volume: Vec<String>,
    /// Recipes left out because demand allows not even one craft.
    #[serde(default)]
    pub low_demand: Vec<String>,
    /// Recipes left out because the market already lists more of the
    /// product than it buys in [`MAX_LISTED_DAYS`].
    #[serde(default)]
    pub saturated: Vec<String>,
    /// Recipes left out because the player already has enough of the
    /// product to sell.
    #[serde(default)]
    pub owned: Vec<String>,
    /// Recipes left out because their batch would earn less than
    /// `crumbs_below`.
    #[serde(default)]
    pub crumbs: Vec<String>,
    #[serde(default)]
    pub crumbs_below: Copper,
}

/// A product with more than this many days of sales already on sale is no
/// place for more: ours would wait behind the rest.
pub const MAX_LISTED_DAYS: f64 = 7.0;

/// The days of sales a batch aims at, at the player's share of the market:
/// one long auction (24 h on this client, `FeeSchedule`'s long duration),
/// so the batch can sell before its listings expire and nothing waits for
/// a second deposit. The planner and the stock advice use the same rule.
pub const SELL_WINDOW_DAYS: f64 = 1.0;

/// Builds a plan from the evaluations produced by
/// [`crate::crafting::evaluate_all`]. Recipes whose batch would earn crumbs
/// are left out and the plan is made again without them, so their
/// materials are not bought and the budget goes to the others.
pub fn plan(
    book: &PriceBook,
    recipes: &[Recipe],
    evaluations: &[CraftEvaluation],
    stock: &BTreeMap<ItemId, u64>,
    params: &PlannerParams,
) -> ProductionPlan {
    let mut p = plan_once(book, recipes, evaluations, stock, params);
    let below = params.min_batch_profit.min((p.cash_available as f64 * 0.05) as Copper).max(0);
    let mut crumbs: Vec<String> = Vec::new();
    let mut excluded: std::collections::HashSet<u32> = std::collections::HashSet::new();
    // Freed budget can bring in other small recipes: a few rounds at most.
    for _ in 0..4 {
        let small: Vec<&PlannedCraft> = p.crafts.iter().filter(|c| c.expected_profit < below).collect();
        if small.is_empty() {
            break;
        }
        for c in small {
            excluded.insert(c.spell_id);
            crumbs.push(c.name.clone());
        }
        let kept: Vec<CraftEvaluation> = evaluations.iter().filter(|e| !excluded.contains(&e.spell_id)).cloned().collect();
        p = plan_once(book, recipes, &kept, stock, params);
    }
    p.crumbs = crumbs;
    p.crumbs_below = below;
    p
}

fn plan_once(
    book: &PriceBook,
    recipes: &[Recipe],
    evaluations: &[CraftEvaluation],
    stock: &BTreeMap<ItemId, u64>,
    params: &PlannerParams,
) -> ProductionPlan {
    let reserve = if params.reserve.is_finite() { params.reserve.clamp(0.0, 0.95) } else { 0.25 };
    let cash_available = ((params.budget.max(0) as f64) * (1.0 - reserve)).floor() as Copper;
    let recipes_by_spell: HashMap<u32, &Recipe> = recipes.iter().map(|r| (r.spell_id, r)).collect();
    let mut notes = Vec::new();
    let mut no_volume = Vec::new();
    let mut low_demand = Vec::new();
    let mut saturated = Vec::new();
    let mut owned = Vec::new();

    struct Candidate<'a> {
        eval: &'a CraftEvaluation,
        recipe: &'a Recipe,
        cap: u32,
        done: u32,
        cash: Copper,
        profit: Copper,
    }

    let mut candidates: Vec<Candidate> = Vec::new();
    for e in evaluations {
        if !e.complete || e.profit < params.min_profit {
            continue;
        }
        if params.known_only && !e.known {
            continue;
        }
        let Some(recipe) = recipes_by_spell.get(&e.spell_id) else { continue };
        let Some(sold) = e.sold_per_day.filter(|s| *s > 0.0) else {
            notes.push(format!("{}: no sales volume data, excluded", e.name));
            no_volume.push(e.name.clone());
            continue;
        };
        let listed = book.quote(e.product_id).map(|q| q.quantity as f64).unwrap_or(0.0);
        if listed / sold > MAX_LISTED_DAYS {
            notes.push(format!("{}: {:.0} days of sales already listed, excluded", e.name, listed / sold));
            saturated.push(e.name.clone());
            continue;
        }
        let share = params.max_market_share.clamp(0.0, 1.0);
        // What the player already has to sell takes its share first.
        let have = params.own_supply.get(&e.product_id).copied().unwrap_or(0) as f64;
        let room = sold * share * params.horizon_days.max(0.0);
        if have > 0.0 && room - have < e.expected_yield.max(1e-9) {
            notes.push(format!("{}: {} already owned or on sale, excluded", e.name, have));
            owned.push(e.name.clone());
            continue;
        }
        let mut cap = ((room - have) / e.expected_yield.max(1e-9)).floor() as u32;
        // A recipe on a cooldown is crafted once, then waits (an hour for
        // Iron to Gold, days for Arcanite): a plan is what to do now.
        if recipe.has_cooldown() {
            cap = cap.min(1);
        }
        cap = cap.min(params.max_crafts_per_recipe);
        if cap == 0 {
            notes.push(format!("{}: demand too low for even one craft at the chosen market share", e.name));
            low_demand.push(e.name.clone());
            continue;
        }
        candidates.push(Candidate { eval: e, recipe, cap, done: 0, cash: 0, profit: 0 });
    }

    let mut stock = stock.clone();
    let mut bought: BTreeMap<ItemId, u64> = BTreeMap::new();
    let mut used_stock: BTreeMap<ItemId, u64> = BTreeMap::new();
    // Units bought for each candidate: what each purchase is for.
    let mut bought_for: BTreeMap<ItemId, BTreeMap<usize, u64>> = BTreeMap::new();
    let mut cash_left = cash_available;

    // Marginal cost of the next craft of a candidate, given current state.
    let marginal = |c: &Candidate, stock: &BTreeMap<ItemId, u64>, bought: &BTreeMap<ItemId, u64>| -> Option<(Copper, Copper, Vec<(ItemId, u64, u64)>)> {
        let mut cash: Copper = 0;
        let mut opportunity: Copper = 0;
        let mut usage = Vec::new(); // (item, from_stock, to_buy)
        for r in c.recipe.normalized_reagents() {
            let need = r.quantity as u64;
            let have = stock.get(&r.item_id).copied().unwrap_or(0);
            let from_stock = need.min(have);
            let to_buy = need - from_stock;
            if from_stock > 0 {
                let v = book.craft_material_value(r.item_id)?;
                opportunity = opportunity.saturating_add(v.saturating_mul(from_stock as Copper));
            }
            if to_buy > 0 {
                let already = bought.get(&r.item_id).copied().unwrap_or(0);
                let before = book.acquire(r.item_id, already)?.total;
                let after = book.acquire(r.item_id, already + to_buy)?.total;
                cash = cash.saturating_add(after - before);
            }
            usage.push((r.item_id, from_stock, to_buy));
        }
        Some((cash, opportunity, usage))
    };

    loop {
        let mut best: Option<(usize, f64, Copper, Copper, Vec<(ItemId, u64, u64)>)> = None;
        for (idx, c) in candidates.iter().enumerate() {
            if c.done >= c.cap {
                continue;
            }
            let Some((cash, opportunity, usage)) = marginal(c, &stock, &bought) else { continue };
            if cash > cash_left {
                continue;
            }
            // Price impact: the k-th craft sells at a price reduced linearly.
            let progress = (c.done as f64 + 0.5) / c.cap as f64;
            let impact = 1.0 - params.impact_at_cap.clamp(0.0, 0.9) * progress;
            let revenue = (c.eval.revenue_net as f64 * impact).round() as Copper;
            let profit = revenue - cash - opportunity;
            if profit < params.min_profit {
                continue;
            }
            // Rank by profit per copper of total economic cost (cash +
            // opportunity), so stock-backed crafts are not treated as free.
            let cost = (cash + opportunity).max(1) as f64;
            let ratio = profit as f64 / cost;
            if best.as_ref().map(|b| ratio > b.1).unwrap_or(true) {
                best = Some((idx, ratio, cash, profit, usage));
            }
        }
        let Some((idx, _, cash, profit, usage)) = best else { break };
        for (item, from_stock, to_buy) in usage {
            if from_stock > 0 {
                *stock.get_mut(&item).expect("item in stock") -= from_stock;
                *used_stock.entry(item).or_default() += from_stock;
            }
            if to_buy > 0 {
                *bought.entry(item).or_default() += to_buy;
                *bought_for.entry(item).or_default().entry(idx).or_default() += to_buy;
            }
        }
        cash_left -= cash;
        let c = &mut candidates[idx];
        c.done += 1;
        c.cash += cash;
        c.profit += profit;
    }

    let crafts: Vec<PlannedCraft> = candidates
        .iter()
        .filter(|c| c.done > 0)
        .map(|c| PlannedCraft {
            spell_id: c.eval.spell_id,
            name: c.eval.name.clone(),
            product_id: c.eval.product_id,
            product_name: c.eval.product_name.clone(),
            crafts: c.done,
            cash: c.cash,
            expected_profit: c.profit,
            units: c.eval.expected_yield * c.done as f64,
        })
        .collect();

    let shopping: Vec<ShoppingLine> = bought
        .iter()
        .filter_map(|(item, qty)| {
            let a = book.acquire(*item, *qty)?;
            let mut uses: Vec<(usize, u64)> = bought_for.get(item).map(|m| m.iter().map(|(i, n)| (*i, *n)).collect()).unwrap_or_default();
            uses.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0)));
            Some(ShoppingLine {
                item_id: *item,
                name: book.name(*item),
                quantity: *qty,
                cost: a.total,
                from_vendor: a.source == crate::pricing::PriceSource::Vendor,
                used_for: uses.into_iter().map(|(i, _)| candidates[i].eval.name.clone()).collect(),
            })
        })
        .collect();

    let cash_needed = shopping.iter().map(|s| s.cost).sum();
    let expected_profit = crafts.iter().map(|c| c.expected_profit).sum();
    if crafts.is_empty() && notes.is_empty() {
        notes.push("No profitable, known recipe fits the budget with the current prices.".into());
    }
    ProductionPlan {
        crafts,
        shopping,
        from_stock: used_stock.into_iter().collect(),
        cash_needed,
        cash_available,
        expected_profit,
        notes,
        no_volume,
        low_demand,
        saturated,
        owned,
        crumbs: Vec::new(),
        crumbs_below: 0,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::crafting::fixtures::*;
    use crate::crafting::{evaluate_all, CraftingParams};
    use std::collections::HashSet;

    #[test]
    fn cooldown_recipes_are_planned_once() {
        let book = demo_book();
        let mut recipe = elixir_recipe();
        recipe.cooldown_secs = Some(3_600);
        let recipes = vec![recipe];
        let known: HashSet<u32> = [11].into_iter().collect();
        let evals = evaluate_all(&book, &recipes, &known, &CraftingParams::default());
        let p = plan(&book, &recipes, &evals, &BTreeMap::new(), &PlannerParams { budget: 10_000_000, ..Default::default() });
        assert!(p.crafts.iter().all(|c| c.crafts <= 1), "{:?}", p.crafts);
    }

    fn run(budget: Copper, stock: &[(ItemId, u64)], tweak: impl Fn(&mut PlannerParams)) -> ProductionPlan {
        let book = demo_book();
        let recipes = vec![elixir_recipe()];
        let known: HashSet<u32> = [11].into_iter().collect();
        let evals = evaluate_all(&book, &recipes, &known, &CraftingParams::default());
        let mut p = PlannerParams { budget, ..Default::default() };
        tweak(&mut p);
        plan(&book, &recipes, &evals, &stock.iter().copied().collect(), &p)
    }

    #[test]
    fn respects_budget_and_reserve() {
        let p = run(10_000, &[], |_| {});
        assert_eq!(p.cash_available, 7_500);
        assert!(p.cash_needed <= 7_500, "{}", p.cash_needed);
        assert_eq!(p.crafts.len(), 1);
        // 460 per craft → 16 crafts fit in 7 500
        assert_eq!(p.crafts[0].crafts, 16);
        assert_eq!(p.cash_needed, 16 * 460);
        let herbs = p.shopping.iter().find(|s| s.item_id == 1).unwrap();
        assert_eq!(herbs.quantity, 32);
        assert_eq!(herbs.used_for, vec![p.crafts[0].name.clone()], "each purchase says what it is for");
    }

    #[test]
    fn a_batch_aims_at_one_long_auction() {
        // The window must not outlast the listing it is sold through.
        let long = crate::fees::FeeSchedule::FACTION.hours(crate::fees::AuctionDuration::Long) as f64;
        assert_eq!(SELL_WINDOW_DAYS * 24.0, long);
        assert_eq!(crate::fees::FeeSchedule::NEUTRAL.hours(crate::fees::AuctionDuration::Long) as f64, long);
    }

    #[test]
    fn respects_demand_cap() {
        // 400 sold/day × 10 % × 1 day (one long auction) = 40 crafts; over
        // two days 80, capped at 50 a recipe.
        let p = run(10_000_000, &[], |_| {});
        assert_eq!(p.crafts[0].crafts, 40);
        let p = run(10_000_000, &[], |p| p.horizon_days = 2.0);
        assert_eq!(p.crafts[0].crafts, 50);
        let p = run(10_000_000, &[], |p| {
            p.max_crafts_per_recipe = 5;
            p.min_batch_profit = 0;
        });
        assert_eq!(p.crafts[0].crafts, 5);
    }

    #[test]
    fn uses_stock_first_without_spending_cash() {
        let p = run(0, &[(1, 4), (2, 2)], |_| {});
        assert_eq!(p.crafts[0].crafts, 2, "two crafts from stock, no cash");
        assert_eq!(p.cash_needed, 0);
        assert_eq!(p.from_stock, vec![(1, 4), (2, 2)]);
    }

    #[test]
    fn unknown_recipes_excluded_by_default() {
        let book = demo_book();
        let recipes = vec![elixir_recipe()];
        let evals = evaluate_all(&book, &recipes, &HashSet::new(), &CraftingParams::default());
        let p = plan(&book, &recipes, &evals, &BTreeMap::new(), &PlannerParams { budget: 100_000, ..Default::default() });
        assert!(p.crafts.is_empty());
        assert!(!p.notes.is_empty());
    }

    #[test]
    fn saturated_products_are_left_out() {
        use crate::auctions::{MarketSnapshot, SourceKind};
        use crate::fees::FeeSchedule;
        use crate::item::ItemInfo;
        use crate::market::{House, MarketKey, Region};
        // 5 000 elixirs listed, 400 sold a day: 12 days of sales on sale.
        let s = MarketSnapshot {
            market: MarketKey::new(Region::Eu, "normal", House::Alliance),
            source: SourceKind::Demo,
            taken_at: 1_000,
            quotes: vec![quote(1, 200, 220, 1_000, Some(300.0)), quote(2, 20, 20, 500, Some(500.0)), quote(3, 900, 950, 5_000, Some(400.0))],
        };
        let book = PriceBook::new(&s, &[ItemInfo::named(1, "Demo Herb"), ItemInfo::named(2, "Demo Vial"), ItemInfo::named(3, "Demo Elixir")], FeeSchedule::FACTION);
        let recipes = vec![elixir_recipe()];
        let known: HashSet<u32> = [11].into_iter().collect();
        let evals = evaluate_all(&book, &recipes, &known, &CraftingParams::default());
        let p = plan(&book, &recipes, &evals, &BTreeMap::new(), &PlannerParams { budget: 10_000_000, ..Default::default() });
        assert!(p.crafts.is_empty(), "{:?}", p.crafts);
        assert_eq!(p.saturated, vec![evals[0].name.clone()]);
        // The demo book lists less than half a day: planned as usual.
        assert!(run(10_000_000, &[], |_| {}).saturated.is_empty());
    }

    #[test]
    fn crumbs_are_left_out_and_their_materials_not_bought() {
        // Five elixirs earn about 17s: crumbs next to a 50s floor.
        let p = run(10_000_000, &[], |p| p.max_crafts_per_recipe = 5);
        assert!(p.crafts.is_empty(), "{:?}", p.crafts);
        assert!(p.shopping.is_empty(), "no materials bought for crumbs");
        assert_eq!((p.crumbs.len(), p.crumbs_below), (1, 5_000));
        // Forty of them earn over a gold: planned.
        let big = run(10_000_000, &[], |p| p.horizon_days = 1.0);
        assert_eq!(big.crafts[0].crafts, 40);
        assert!(big.crumbs.is_empty());
        // A small budget lowers the floor to 5 % of the cash (75 copper of
        // 1 500): its plan stays.
        let small = run(2_000, &[], |p| p.max_crafts_per_recipe = 5);
        assert_eq!(small.crafts.len(), 1, "{:?}", small);
        assert_eq!(small.crumbs_below, 75);
    }

    #[test]
    fn products_already_owned_take_their_share_first() {
        // 400 sold a day at 10 % over one day: room for 40. With 30 elixirs in the bags
        // and on sale, 10 more; with 40, none.
        let p = run(10_000_000, &[], |p| {
            p.own_supply.insert(3, 30);
            p.min_batch_profit = 0;
            p.horizon_days = 1.0;
        });
        assert_eq!(p.crafts[0].crafts, 10);
        let p = run(10_000_000, &[], |p| {
            p.own_supply.insert(3, 40);
            p.horizon_days = 1.0;
        });
        assert!(p.crafts.is_empty() && p.owned.len() == 1, "{:?}", p.owned);
    }

    #[test]
    fn price_impact_reduces_marginal_profit() {
        let p = run(10_000_000, &[], |_| {});
        let c = &p.crafts[0];
        let base = demo_book();
        let evals = evaluate_all(&base, &[elixir_recipe()], &[11].into_iter().collect(), &CraftingParams::default());
        assert!(c.expected_profit < evals[0].profit * c.crafts as Copper);
    }
}
