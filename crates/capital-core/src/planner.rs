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
//!
//! How many crafts of a recipe ([`QuantityRule`]): the rule in use is the
//! player's share of a day's sales, the price falling 10 % at that cap
//! ([`QuantityRule::Share`]). The liquidity rule counts each unit at its
//! chance of selling within the listings the player makes, from the
//! product's liquidity card ([`crate::liquidity::sells_out`]): the batch
//! stops where one more unit would not pay for itself (`s · M ≥ (1 − s) ·
//! (C − R) + deposits`), and says so ("12, not 40: the thirteenth sells 6
//! times in 10"). Which rule plans is the decision test's to say
//! (`capital backtest --allocation`); without a card (no sales a day) the
//! share and the fall of the price stay.
//!
//! With the house's profit bands ([`crate::calibration::PickBands`]) every
//! batch, and the plan, carries its range ([`crate::outcome::Outcome`]),
//! and the liquidity rule values each craft by the plan's prudent value
//! ([`crate::allocate::Risk`]).
//!
//! **The supply already on sale** ([`SupplyRule`], [`SellTime`]): every
//! batch says how long it takes to sell at this house. A new listing waits
//! behind the units on sale at or under its price (and within 5 % above
//! it, which the next undercut puts under it:
//! [`PriceBook::supply_ahead`]) and behind the player's own units of the
//! product; then come the batch's. `days = (ahead + held + batch) / sold a
//! day` ([`queue_days`]: the one figure of a batch's days to cash, on the
//! production plan, today's plan and in the game), with the sales a day
//! the plan already counts (measured at the
//! house by auctionhouse.tk.gg when the app reads it, a floor; the
//! region's estimate otherwise). With [`SupplyRule::Bound`] the batch also
//! stops where its last unit would wait longer than the longest wait
//! ([`PlannerParams::wait_days`]: [`SUPPLY_WAIT_DAYS`] by default, three
//! long auctions), the share's cap kept (the smaller wins), and a recipe whose
//! first craft would already wait longer is left out ("319 on sale, 198
//! sell a day"). Which rule plans, and the longest wait, are the supply
//! test's to say (`capital backtest --source tk --supply`).
//!
//! **Crafted to disenchant** ([`crate::crafting::Outlet::Disenchant`]): a
//! piece of gear whose one outlet is disenchanting it is planned on what it
//! gives disenchanted ([`CraftEvaluation::plan_revenue`]), as many crafts as
//! the results' sales allow (the offer's cap, at the share the bargains to
//! disenchant use), its value falling with the batch as a listed product's
//! price does; nothing of it is listed, so neither the units on sale nor
//! the product's own sales stop it, and it has no time to sell. Its value
//! is an average of the game's rules (or of the player's own disenchants):
//! a point, never a range.
//!
//! **Essences** (the lesser and greater essence of a tier: one greater
//! splits into three lesser and three lesser make one greater, in the
//! bags, at no cost): `n` of one are bought as they are or as the other
//! one of the tier, whichever costs less ([`crate::disenchant::essence_buy_here`]:
//! only units on sale count); the lesser left over by a split stay in the
//! stock for the next crafts and count, in the profit, at what selling one
//! nets (never above what it cost), the gold paid being what the budget
//! spends. The other essence held covers a need too, split or combined,
//! before anything is bought; the shopping line says which to buy
//! ([`ShoppingLine::convert`]).

use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashMap};

use crate::allocate::Risk;
use crate::calibration::PickBands;
use crate::crafting::{make_pays, CraftEvaluation, Maker, Makers, Outlet};
use crate::liquidity::sells_out;
use crate::money::Copper;
use crate::outcome::{Draws, Evidence, Outcome, Sample, WORST_SHARE};
use crate::pricing::{AheadBasis, PriceBook};
use crate::recipe::Recipe;
use crate::ItemId;

/// How many crafts of a recipe the plan makes ([module docs](self)).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum QuantityRule {
    /// The player's share of a day's sales of the product, its price
    /// falling linearly to 10 % less at that cap (the rule in use).
    #[default]
    Share,
    /// Each unit at its chance of selling within the listings made, from
    /// the product's liquidity card; no fall of the price.
    Liquidity,
}

impl QuantityRule {
    pub fn as_str(self) -> &'static str {
        match self {
            QuantityRule::Share => "share",
            QuantityRule::Liquidity => "liquidity",
        }
    }
}

/// What the units already on sale do to a batch ([module docs](self)).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SupplyRule {
    /// Each batch says how long it takes to sell; the plan is made as
    /// without it (the rule before).
    Shown,
    /// A batch stops where its last unit would wait longer than the
    /// longest wait to sell behind the units on sale (the rule in use,
    /// with [`SUPPLY_WAIT_DAYS`]).
    #[default]
    Bound,
    /// [`SupplyRule::Bound`], and crafts ranked by profit per copper per
    /// day the copper stays tied up, so that at equal return the sooner
    /// sells first.
    Ranked,
}

impl SupplyRule {
    pub fn as_str(self) -> &'static str {
        match self {
            SupplyRule::Shown => "shown",
            SupplyRule::Bound => "bound",
            SupplyRule::Ranked => "ranked",
        }
    }

    fn bounds(self) -> bool {
        self != SupplyRule::Shown
    }
}

/// The longest a batch's last unit waits to sell behind the units on sale
/// and the player's own, under the rule in use: three long auctions (the
/// listings the deposits are counted over, [`crate::fees::MAX_LISTINGS`]).
/// Chosen by the supply test against one day and two: each day from a
/// small budget it kept 98 % or more of the plan before's gold where one
/// day kept 87 to 95 %, and left a sixth to a half as many units unsold on
/// the Roleplay house (a sixth to three quarters on the Normal one).
pub const SUPPLY_WAIT_DAYS: f64 = 3.0;

/// The shortest time a craft's copper counts as tied up when crafts are
/// ranked by return a day ([`SupplyRule::Ranked`]): an hour, so a product
/// that sells within minutes does not outrank one that pays far more
/// within the day by an absurd factor.
pub const MIN_SELL_DAYS: f64 = 1.0 / 24.0;

/// How long a batch takes to sell at this house ([module docs](self)).
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct SellTime {
    /// Units on sale at or under the price counted (and within 5 % above
    /// it), and how they were read.
    pub ahead: u64,
    pub basis: AheadBasis,
    /// Units of the product the player already has to sell.
    pub held: u64,
    /// The sales a day they are set against.
    pub sold_per_day: f64,
    /// Days until the batch's last unit sells ([`SellTime::days_for`] of
    /// the batch's units).
    pub days: f64,
    /// Crafts whose units sell within the longest wait.
    pub cap: u32,
}

impl SellTime {
    /// Days until the last of `units` sells behind the units on sale and
    /// the player's own ([`queue_days`]): a batch's days to cash, the one
    /// figure the production plan, today's plan and the game say. `None`
    /// when nobody is seen buying.
    pub fn days_for(&self, units: f64) -> Option<f64> {
        queue_days((self.ahead + self.held) as f64, units, self.sold_per_day)
    }
}

/// Days until the last of `units` new units sells when `ahead` units stand
/// before them in the queue and the house sells `sold_per_day` a day: the
/// house's buyers take the cheapest units first, so a new listing waits
/// behind the units on sale at or under its price (and within 5 % above
/// it: [`PriceBook::supply_ahead`]) and behind the player's own, then its
/// own units sell. `(ahead + units) / sold a day`. The rule of every
/// batch's days to sell and of today's lines bought and sold at the house
/// (`capital_engine::today`); `None` when nobody is seen buying.
pub fn queue_days(ahead: f64, units: f64, sold_per_day: f64) -> Option<f64> {
    if !(sold_per_day.is_finite() && sold_per_day > 0.0) {
        return None;
    }
    let ahead = if ahead.is_finite() { ahead.max(0.0) } else { 0.0 };
    let units = if units.is_finite() { units.max(0.0) } else { 0.0 };
    Some((ahead + units) / sold_per_day)
}

/// What the plan knows beyond the prices: the quantity rule, the
/// products' liquidity, the profit bands and the risk profile.
#[derive(Clone, Debug, Default)]
pub struct PlanContext<'a> {
    pub quantity: QuantityRule,
    /// What the units already on sale do to a batch.
    pub supply: SupplyRule,
    /// With the liquidity rule, never more than the share's cap: on public
    /// prices the sale of a unit beyond it cannot be checked.
    pub within_share: bool,
    /// The house's profit bands (used only when they ship).
    pub bands: Option<&'a PickBands>,
    pub risk: Risk,
    /// Seed of the draws (a plan's range is the same for the same prices).
    pub seed: u64,
    /// The reagents the crafter can make: made first where that costs less
    /// than buying them ([`crate::crafting::make_pays`]).
    pub makers: Option<&'a Makers>,
}

impl PlanContext<'_> {
    fn ranged(&self) -> Option<&PickBands> {
        self.bands.filter(|b| b.ships)
    }
}

/// Why a batch has the crafts it has.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum QuantityLimit {
    /// The player's share of a day's sales of the product.
    Share,
    /// The units the player sells on a day it sells the product, more than
    /// that share ([`crate::velocity::own_pace`]).
    OwnPace,
    /// The most crafts a recipe may have in a plan.
    Max,
    /// A cooldown: one craft.
    Cooldown,
    /// The gold ran out.
    Cash,
    /// One more would not pay at the price it would fetch (the share rule:
    /// the price falls as more go on sale).
    Price,
    /// One more unit would not sell often enough within the listings made
    /// to pay for itself (the liquidity rule).
    Liquidity,
    /// A material could no longer be bought.
    Materials,
    /// One more would wait longer than the longest wait to sell behind the
    /// units already on sale and the player's own ([`SupplyRule::Bound`]).
    SupplyAhead,
}

impl QuantityLimit {
    pub fn as_str(self) -> &'static str {
        match self {
            QuantityLimit::Share => "share",
            QuantityLimit::OwnPace => "own_pace",
            QuantityLimit::Max => "max",
            QuantityLimit::Cooldown => "cooldown",
            QuantityLimit::Cash => "cash",
            QuantityLimit::Price => "price",
            QuantityLimit::Liquidity => "liquidity",
            QuantityLimit::Materials => "materials",
            QuantityLimit::SupplyAhead => "supply_ahead",
        }
    }
}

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
    /// The units of each product the player sells on a day it sells any
    /// ([`crate::velocity::own_pace`]): the room for a batch when more than
    /// the share of the sales.
    #[serde(default)]
    pub own_pace: BTreeMap<ItemId, f64>,
    /// The longest a batch's last unit may wait to sell behind the units on
    /// sale and the player's own ([`SupplyRule::Bound`]); `None`: the
    /// horizon. [`SUPPLY_WAIT_DAYS`] by default.
    #[serde(default = "default_wait_days")]
    pub wait_days: Option<f64>,
}

fn default_min_batch_profit() -> Copper {
    5_000
}

fn default_wait_days() -> Option<f64> {
    Some(SUPPLY_WAIT_DAYS)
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
            own_pace: BTreeMap::new(),
            wait_days: default_wait_days(),
        }
    }
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct PlannedCraft {
    pub spell_id: u32,
    pub name: String,
    pub product_id: ItemId,
    pub product_name: String,
    pub crafts: u32,
    /// Cash spent on reagents for these crafts.
    pub cash: Copper,
    /// Expected profit including price impact and opportunity cost of owned
    /// reagents, with the product halfway between today's price and its
    /// usual one when that is lower ([`crate::crafting::shown_profit`]): the
    /// figure shown.
    pub expected_profit: Copper,
    /// The same at today's price: what decided the batch.
    #[serde(default)]
    pub today_profit: Copper,
    /// The product's usual price, when `expected_profit` counts it or the
    /// batch pays at today's price only.
    #[serde(default)]
    pub usual_unit: Option<Copper>,
    /// The price `expected_profit` counts the product at, when it is not
    /// today's.
    #[serde(default)]
    pub counted_unit: Option<Copper>,
    /// It pays at today's price only (`expected_profit` is then today's).
    #[serde(default)]
    pub only_today: bool,
    /// Expected units produced.
    pub units: f64,
    /// The batch's range, with the house's profit bands; its point
    /// estimate ("first estimate") without them.
    #[serde(default)]
    pub outcome: Option<Outcome>,
    /// Why it has the crafts it has, and the crafts the player's share of
    /// a day's sales would allow ("12, not 40").
    #[serde(default)]
    pub limit: Option<QuantityLimit>,
    #[serde(default)]
    pub share_cap: u32,
    /// The liquidity rule: the chance the next unit sells within the
    /// listings made.
    #[serde(default)]
    pub next_sells: Option<f64>,
    /// The batch's sample under the bands (empty without): what the plan
    /// of the day sums.
    #[serde(skip)]
    pub sample: Vec<f64>,
    /// The batch's range from the house's tables alone, when the player's
    /// own results tuned the one above (what the tuning is scored against).
    #[serde(default)]
    pub paper: Option<Outcome>,
    /// How long the batch takes to sell behind the units on sale.
    #[serde(default)]
    pub sell_time: Option<SellTime>,
    /// Where the batch's units go: `Auction` (listed), or `Disenchant`
    /// (disenchanted, their results sold; [`CraftEvaluation::to_disenchant`]).
    #[serde(default)]
    pub outlet: Outlet,
    /// Who disenchants them (a character's name), on that outlet.
    #[serde(default)]
    pub disenchanter: Option<String>,
    /// The reagents to make before these crafts, for less than buying them.
    #[serde(default)]
    pub makes: Vec<MakeFirst>,
}

/// A reagent of a planned batch the crafter makes itself.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct MakeFirst {
    pub spell_id: u32,
    /// The recipe's name, and what it makes.
    pub name: String,
    pub item_id: ItemId,
    pub item_name: String,
    /// Crafts to make, and the units of them the batch's crafts take as they
    /// make them (one left over, taken by the next craft, is not among them).
    pub crafts: u32,
    pub units: u64,
    /// Units one craft of the batch takes, and one craft of this makes.
    pub per_craft: u32,
    pub yields: u32,
}

impl MakeFirst {
    /// The crafts to make for `crafts` of the batch's `whole`, the units
    /// held used first (the others are all made: a craft's leftover goes to
    /// the next of the batch).
    pub fn for_part(&self, crafts: u64, whole: u32) -> u32 {
        let made = u64::from(self.crafts) * u64::from(self.yields.max(1));
        let held = (u64::from(self.per_craft) * u64::from(whole)).saturating_sub(made);
        let units = (u64::from(self.per_craft) * crafts).saturating_sub(held);
        (units.div_ceil(u64::from(self.yields.max(1))) as u32).min(self.crafts)
    }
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
    /// The same, by spell, with the units bought for each: what lets the
    /// addon keep a craft's reagents together (never half a recipe).
    #[serde(default)]
    pub for_crafts: Vec<(u32, u64)>,
    /// An essence bought by way of the other essence of its tier (split or
    /// combined in the bags), when that costs less: `cost` is its gold.
    #[serde(default)]
    pub convert: Option<crate::disenchant::EssenceBuy>,
}

/// What buying `n` units of `item` costs: the gold paid and what it counts
/// for, the cheaper of buying them as they are and, for an essence, by way
/// of the other one of its tier ([`crate::disenchant::essence_buy_here`]:
/// a lesser left over by a split counts at its value, never above what it
/// cost). `None` when it cannot be bought in that quantity.
pub fn buy_cost(book: &PriceBook, item: ItemId, n: u64) -> Option<(Copper, Copper)> {
    if n == 0 {
        return Some((0, 0));
    }
    let direct = book.acquire(item, n);
    match crate::disenchant::essence_buy_here(book, item, n, direct.as_ref().map(|a| a.total)) {
        Some(c) => Some((c.cost, c.worth)),
        None => direct.map(|a| (a.total, a.total)),
    }
}

/// [`buy_cost`] of the item as it is, never converted.
fn direct_cost(book: &PriceBook, item: ItemId, n: u64) -> Option<(Copper, Copper)> {
    if n == 0 {
        return Some((0, 0));
    }
    book.acquire(item, n).map(|a| (a.total, a.total))
}

/// One reagent of a craft: the units taken from the stock, those bought,
/// and those put back in the stock (lesser essences left over by a split
/// of greater ones held); `as_is`: an essence bought as it is from now on
/// (the other way took more gold at once than there was).
struct Use {
    item: ItemId,
    from_stock: u64,
    to_buy: u64,
    back: u64,
    as_is: bool,
    how: How,
}

/// Where the units of a reagent short come from.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum How {
    /// Bought: the crafter makes none.
    Plain,
    /// Bought, though the crafter could make them.
    Bought,
    /// Made with this recipe: its crafts, for these units (what is left
    /// over goes back in the stock).
    Made { spell: u32, crafts: u32, units: u64 },
}

/// The units of `item` a craft weighed so far takes from the stock, and
/// those it buys.
fn spoken(usage: &[Use], item: ItemId) -> (u64, u64) {
    usage.iter().filter(|u| u.item == item).fold((0, 0), |(s, b), u| (s + u.from_stock, b + u.to_buy))
}

/// A recipe whose cooldown another of the plan takes.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct SharedCooldown {
    pub name: String,
    pub product_id: ItemId,
    pub product_name: String,
    /// The product of the craft that takes the cooldown.
    pub with: String,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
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
    /// Recipes left out because one of the plan takes the cooldown they
    /// share.
    #[serde(default)]
    pub shared: Vec<SharedCooldown>,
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
    /// Recipes left out by the liquidity rule: not even the first craft's
    /// units sell often enough within the listings made to pay.
    #[serde(default)]
    pub slow: Vec<String>,
    /// Recipes left out by the supply on sale ([`SupplyRule::Bound`]): even
    /// the first craft's units would wait longer than the longest wait.
    #[serde(default)]
    pub behind: Vec<String>,
    #[serde(default)]
    pub supply_rule: SupplyRule,
    /// The plan's range (the sum of its batches, scenario by scenario).
    #[serde(default)]
    pub outcome: Option<Outcome>,
    #[serde(default)]
    pub quantity_rule: QuantityRule,
    /// The gold the plan was made with, before the reserve, and the share
    /// of it kept back: the addon weighs the player's gold of the moment
    /// against them before suggesting a purchase.
    #[serde(default)]
    pub budget: Copper,
    #[serde(default)]
    pub reserve: f64,
    /// The character whose gold and stock the plan was made with.
    #[serde(default)]
    pub character_id: Option<String>,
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
    plan_with(book, recipes, evaluations, stock, params, &PlanContext::default())
}

/// [`plan`] with a quantity rule, the products' liquidity, the profit
/// bands and a risk profile.
pub fn plan_with(
    book: &PriceBook,
    recipes: &[Recipe],
    evaluations: &[CraftEvaluation],
    stock: &BTreeMap<ItemId, u64>,
    params: &PlannerParams,
    ctx: &PlanContext,
) -> ProductionPlan {
    let mut p = plan_once(book, recipes, evaluations, stock, params, ctx);
    let below = params.min_batch_profit.min((p.cash_available as f64 * 0.05) as Copper).max(0);
    let mut crumbs: Vec<String> = Vec::new();
    let mut excluded: std::collections::HashSet<u32> = std::collections::HashSet::new();
    let sharing: std::collections::HashSet<u32> = recipes.iter().filter(|r| r.shared_cooldown().is_some()).map(|r| r.spell_id).collect();
    // Freed budget can bring in other small recipes: a few rounds at most
    // (one that held a shared cooldown brings in the next of its own, which
    // is no such round).
    let mut rounds = 0;
    while rounds < 4 {
        let small: Vec<&PlannedCraft> = p.crafts.iter().filter(|c| c.today_profit < below).collect();
        if small.is_empty() {
            break;
        }
        if !small.iter().any(|c| sharing.contains(&c.spell_id)) {
            rounds += 1;
        }
        for c in small {
            excluded.insert(c.spell_id);
            crumbs.push(c.name.clone());
        }
        let kept: Vec<CraftEvaluation> = evaluations.iter().filter(|e| !excluded.contains(&e.spell_id)).cloned().collect();
        p = plan_once(book, recipes, &kept, stock, params, ctx);
    }
    p.crumbs = crumbs;
    p.crumbs_below = below;
    p
}

/// The chance the `j`-th unit of a product (counted from the first of the
/// player's own, those already held included) sells within the listings
/// the player makes, and the listings it is expected to lose: on a 24-hour
/// listing it sells as often as a lot of `j` units does ([`sells_out`]),
/// again at each of up to [`crate::fees::MAX_LISTINGS`] listings.
pub fn unit_sells(j: f64, sold_per_day: f64) -> (f64, f64) {
    if !(sold_per_day.is_finite() && sold_per_day > 0.0) {
        return (0.0, crate::fees::MAX_LISTINGS as f64);
    }
    let p = sells_out(0.0, j.max(0.0) / sold_per_day, sold_per_day, 1.0);
    let miss = (1.0 - p).clamp(0.0, 1.0);
    (1.0 - miss.powi(crate::fees::MAX_LISTINGS), crate::fees::expected_lost_listings(p))
}

/// What one craft adds under the liquidity rule, as `a · net + b` for the
/// net unit price of a scenario: each unit made sells with its chance at
/// that price (net of the cut), else it is worth what a merchant pays,
/// less the deposits of the listings it loses; less the materials.
fn craft_terms(units_from: f64, y: f64, sold: f64, vendor: f64, deposit: f64, cost: f64) -> (f64, f64) {
    // The units of the craft, at the middle of their positions.
    let (s, lost) = unit_sells(units_from + y / 2.0, sold);
    (y * s, y * ((1.0 - s) * vendor - deposit * lost) - cost)
}

fn plan_once(
    book: &PriceBook,
    recipes: &[Recipe],
    evaluations: &[CraftEvaluation],
    stock: &BTreeMap<ItemId, u64>,
    params: &PlannerParams,
    ctx: &PlanContext,
) -> ProductionPlan {
    let reserve = if params.reserve.is_finite() { params.reserve.clamp(0.0, 0.95) } else { 0.25 };
    let cash_available = ((params.budget.max(0) as f64) * (1.0 - reserve)).floor() as Copper;
    let recipes_by_spell: HashMap<u32, &Recipe> = recipes.iter().map(|r| (r.spell_id, r)).collect();
    let mut notes = Vec::new();
    let mut no_volume = Vec::new();
    let mut low_demand = Vec::new();
    let mut saturated = Vec::new();
    let mut owned = Vec::new();
    let mut slow = Vec::new();
    let mut behind = Vec::new();
    let liquidity = ctx.quantity == QuantityRule::Liquidity;
    let bound = ctx.supply.bounds();
    let ranked = ctx.supply == SupplyRule::Ranked;
    let bands = ctx.ranged();
    let draws = bands.map(|_| Draws::new(crate::outcome::SCENARIOS, ctx.seed ^ 0x9_1A_77, 0.0));
    let rho = ctx.risk.rho();

    struct Candidate<'a> {
        eval: &'a CraftEvaluation,
        recipe: &'a Recipe,
        cap: u32,
        /// The cap of the player's share of the sales (0: none counted).
        share_cap: u32,
        /// Units of the product the player already has to sell.
        have: f64,
        done: u32,
        cash: Copper,
        profit: Copper,
        /// Cash and owned materials at their value.
        spent: Copper,
        /// The batch's own sample (the bands), and the unit's net price
        /// per scenario under them (a point without).
        sample: Sample,
        net: Vec<f64>,
        /// The mean of `net`, and of its worst fifth.
        net_mean: f64,
        net_low: f64,
        sold: f64,
        vendor: f64,
        deposit: f64,
        next_sells: Option<f64>,
        /// Units on sale ahead of the player's (and how they were read),
        /// and the crafts whose units sell within the horizon behind them.
        ahead: f64,
        basis: AheadBasis,
        supply_cap: u32,
        /// The cap the price's fall is reckoned on.
        impact_cap: u32,
        /// Crafted to disenchant: valued on its results, never listed.
        de: bool,
        /// The player's own pace gives it its room, not the share.
        paced: bool,
        /// The reagents made for it: their recipe, the crafts and the units
        /// so far.
        makes: BTreeMap<ItemId, (u32, u32, u64)>,
        /// What another unit of a reagent costs to make, where making pays:
        /// one held is never worth more to the craft.
        again: BTreeMap<ItemId, Copper>,
    }

    let again_of = |recipe: &Recipe| -> BTreeMap<ItemId, Copper> {
        let Some(makers) = ctx.makers else { return BTreeMap::new() };
        let pays = |g: crate::recipe::Reagent| {
            let (a, _) = makers.cheapest(book, recipe, g.item_id, g.quantity)?;
            let buy = buy_cost(book, g.item_id, u64::from(g.quantity)).map(|b| b.1);
            make_pays(a.total, buy).then_some((g.item_id, a.unit))
        };
        recipe.normalized_reagents().into_iter().filter_map(pays).collect()
    };
    let mut candidates: Vec<Candidate> = Vec::new();
    for e in evaluations {
        // The plan lists its products at auction: what they net there counts,
        // not a merchant's price (the profit every page shows); gear whose
        // outlet is disenchanting counts what its results give.
        if !e.complete || e.plan_profit() < params.min_profit {
            continue;
        }
        if params.known_only && !e.known {
            continue;
        }
        let Some(recipe) = recipes_by_spell.get(&e.spell_id) else { continue };
        if e.to_disenchant() {
            // The items the results' sales allow a day, at the share the
            // bargains to disenchant use: the crafts they make.
            let items = e.disenchant.as_ref().map_or(0, |o| o.cap);
            let share_cap = (items as f64 / e.expected_yield.max(1e-9) + 1e-9).floor().min(f64::from(u32::MAX)) as u32;
            let mut cap = share_cap;
            if recipe.has_cooldown() {
                cap = cap.min(1);
            }
            cap = cap.min(params.max_crafts_per_recipe);
            if cap == 0 {
                notes.push(format!("{}: its results' sales allow not even one craft to disenchant", e.name));
                low_demand.push(e.name.clone());
                continue;
            }
            let unit = e.plan_revenue() as f64 / e.expected_yield.max(1e-9);
            candidates.push(Candidate {
                eval: e,
                recipe,
                cap,
                share_cap,
                have: 0.0,
                done: 0,
                cash: 0,
                profit: 0,
                spent: 0,
                sample: Sample::zeros(draws.as_ref().map_or(0, |d| d.scenarios)),
                net: vec![unit],
                net_mean: unit,
                net_low: unit,
                sold: items as f64,
                vendor: 0.0,
                deposit: 0.0,
                next_sells: None,
                ahead: 0.0,
                basis: AheadBasis::Listed,
                supply_cap: cap,
                impact_cap: cap,
                de: true,
                paced: false,
                makes: BTreeMap::new(),
                again: again_of(recipe),
            });
            continue;
        }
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
        // A share of the house's sales, or what the player is seen selling.
        let pace = params.own_pace.get(&e.product_id).copied();
        let day = crate::velocity::day_room(sold, share, pace);
        let paced = day > sold * share;
        let room = day * params.horizon_days.max(0.0);
        // (The liquidity rule without the share's bound puts them ahead of
        // the batch in the queue instead.)
        if have > 0.0 && room - have < e.expected_yield.max(1e-9) && !(liquidity && !ctx.within_share) {
            notes.push(format!("{}: {} already owned or on sale, excluded", e.name, have));
            owned.push(e.name.clone());
            continue;
        }
        let share_cap = ((room - have).max(0.0) / e.expected_yield.max(1e-9)).floor() as u32;
        // The liquidity rule without the share's bound: as many as pay.
        let mut cap = if liquidity && !ctx.within_share { params.max_crafts_per_recipe } else { share_cap };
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
        let counted = book.craft_sale_price(e.product_id).unwrap_or(e.sale_unit);
        // The units a new listing at the counted price waits behind, then
        // the player's own: what sells within the horizon is left.
        let (ahead, basis) = book.supply_ahead(e.product_id, counted).unwrap_or((listed as u64, AheadBasis::Listed));
        let ahead = ahead as f64;
        let wait = params.wait_days.filter(|w| w.is_finite()).unwrap_or(params.horizon_days).max(0.0);
        let supply_room = sold * wait - ahead - have;
        let supply_cap = if supply_room > 0.0 { (supply_room / e.expected_yield.max(1e-9)).floor().min(f64::from(u32::MAX)) as u32 } else { 0 };
        // The price falls with the player's share of the sales, whatever
        // else stops the batch.
        let impact_cap = cap;
        if bound {
            if supply_cap == 0 {
                notes.push(format!("{}: {:.0} already on sale ahead and {:.0} sold a day, excluded", e.name, ahead + have, sold));
                behind.push(e.name.clone());
                continue;
            }
            cap = cap.min(supply_cap);
        }
        let unit_net = book.fees.net_of_cut(counted) as f64;
        // The unit's net price per scenario under the bands (its size
        // class: a batch at the share's cap), else the counted one.
        let net: Vec<f64> = match (bands, &draws) {
            (Some(b), Some(d)) => {
                let revenue = counted as f64 * e.expected_yield * f64::from(share_cap.max(1));
                let key = crate::outcome::key(e.product_id, 1);
                (0..d.scenarios).map(|i| book.fees.net_of_cut((counted as f64 * b.draw(i, d.z(i, key), revenue, d).exp()).round() as Copper) as f64).collect()
            }
            _ => vec![unit_net],
        };
        let vendor = book.item(e.product_id).and_then(|i| i.vendor_sell).unwrap_or(0).max(0) as f64;
        let deposit = book.item(e.product_id).map_or(0, |i| book.fees.deposit(i.vendor_sell, 1, crate::fees::AuctionDuration::Long)) as f64;
        candidates.push(Candidate {
            eval: e,
            recipe,
            cap,
            share_cap,
            have,
            done: 0,
            cash: 0,
            profit: 0,
            spent: 0,
            sample: Sample::zeros(draws.as_ref().map_or(0, |d| d.scenarios)),
            net_mean: Sample(net.clone()).mean(),
            net_low: Sample(net.clone()).worst_mean(WORST_SHARE),
            net,
            sold,
            vendor,
            deposit,
            next_sells: None,
            ahead,
            basis,
            supply_cap,
            impact_cap,
            de: false,
            paced,
            makes: BTreeMap::new(),
            again: again_of(recipe),
        });
    }

    let mut stock = stock.clone();
    let mut bought: BTreeMap<ItemId, u64> = BTreeMap::new();
    let mut used_stock: BTreeMap<ItemId, u64> = BTreeMap::new();
    // Lesser essences in the stock that came from a split of greater ones
    // held (counted once, as the greater ones, among the stock used).
    let mut split_back: BTreeMap<ItemId, u64> = BTreeMap::new();
    // Units bought for each candidate: what each purchase is for.
    let mut bought_for: BTreeMap<ItemId, BTreeMap<usize, u64>> = BTreeMap::new();
    let mut cash_left = cash_available;
    // The reagents that could be made and their recipe (none: bought), as
    // the first craft that ran short settled it: the whole plan gets each of
    // them one way, so that what is bought makes whole crafts, and the units
    // bought for a batch are not used by one that makes them.
    let mut hows: BTreeMap<ItemId, Option<u32>> = BTreeMap::new();
    // Essences bought as they are (never by way of the other one of their
    // tier) since a craft fitted the gold only so.
    let mut as_is: std::collections::BTreeSet<ItemId> = std::collections::BTreeSet::new();

    // Marginal cost of the next craft of a candidate, given current state.
    let marginal = |c: &Candidate, stock: &BTreeMap<ItemId, u64>, bought: &BTreeMap<ItemId, u64>, as_is: &std::collections::BTreeSet<ItemId>, hows: &BTreeMap<ItemId, Option<u32>>, cash_left: Copper| -> Option<(Copper, Copper, Vec<Use>)> {
        let mut cash: Copper = 0;
        let mut opportunity: Copper = 0;
        let mut usage = Vec::new();
        // The essences bought the other way, and what buying them as they
        // are would take instead: (their use, gold, opportunity) each way.
        let mut plain: Vec<(usize, Copper, Copper, Copper, Copper)> = Vec::new();
        let reagents = c.recipe.normalized_reagents();
        // What a unit held is worth to the craft: what selling it nets or
        // buying it costs, and never more than making another.
        let worth = |item: ItemId| -> Option<Copper> { book.craft_material_value(item).map(|v| c.again.get(&item).map_or(v, |a| v.min(*a))) };
        // Those short the crafter can make come last: they get what the
        // recipe itself leaves.
        let mut short: Vec<(ItemId, u64, Vec<&Maker>)> = Vec::new();
        for r in &reagents {
            if u64::from(r.quantity) > stock.get(&r.item_id).copied().unwrap_or(0) {
                let makers = ctx.makers.map(|m| m.of(c.recipe, r.item_id)).unwrap_or_default();
                if !makers.is_empty() {
                    short.push((r.item_id, u64::from(r.quantity), makers));
                    continue;
                }
            }
            let need = r.quantity as u64;
            let have = stock.get(&r.item_id).copied().unwrap_or(0);
            let from_stock = need.min(have);
            let mut to_buy = need - from_stock;
            let mut back = 0;
            if from_stock > 0 {
                opportunity = opportunity.saturating_add(worth(r.item_id)?.saturating_mul(from_stock as Copper));
            }
            // An essence short: the other one of its tier held, split or
            // combined (not when the recipe takes that one too).
            if let Some((other, greater)) = crate::disenchant::essence_pair(r.item_id).filter(|_| to_buy > 0) {
                let held = stock.get(&other).copied().unwrap_or(0);
                if !reagents.iter().any(|g| g.item_id == other) && held > 0 {
                    let v = book.craft_material_value(other)?;
                    // Greater made of three lesser each, or lesser split
                    // from greater: the units of the other one taken and
                    // those of this one they cover.
                    let (taken, covered) = if greater {
                        let k = to_buy.min(held / 3);
                        (k * 3, k)
                    } else {
                        let k = held.min(to_buy.div_ceil(3));
                        (k, to_buy.min(k * 3))
                    };
                    if taken > 0 {
                        // The other one's value, for the units it covers
                        // (a lesser a third of a greater, rounded up).
                        let value = if greater { v.saturating_mul(taken as Copper) } else { (v as f64 * covered as f64 / 3.0).ceil() as Copper };
                        opportunity = opportunity.saturating_add(value);
                        if !greater {
                            back = taken * 3 - covered;
                        }
                        to_buy -= covered;
                        usage.push(Use { item: other, from_stock: taken, to_buy: 0, back: 0, as_is: false, how: How::Plain });
                    }
                }
            }
            if to_buy > 0 {
                let already = bought.get(&r.item_id).copied().unwrap_or(0);
                let cost = |n: u64| if as_is.contains(&r.item_id) { direct_cost(book, r.item_id, n) } else { buy_cost(book, r.item_id, n) };
                let before = cost(already)?;
                let after = cost(already + to_buy)?;
                // The gold, never less for more units; the rest of what it
                // counts for (a lesser left over, worth less) goes with the
                // owned reagents' value.
                let gold = (after.0 - before.0).max(0);
                cash = cash.saturating_add(gold);
                opportunity = opportunity.saturating_add(after.1 - before.1 - gold);
                if crate::disenchant::essence_pair(r.item_id).is_some() && !as_is.contains(&r.item_id) {
                    if let Some(d) = direct_cost(book, r.item_id, already + to_buy) {
                        let g = (d.0 - before.0).max(0);
                        plain.push((usage.len(), gold, after.1 - before.1 - gold, g, d.1 - before.1 - g));
                    }
                }
            }
            usage.push(Use { item: r.item_id, from_stock, to_buy, back, as_is: false, how: How::Plain });
        }
        for (item, need, makers) in short {
            // What buying `n` more units of an item takes: gold, and the rest
            // of what it counts for (as above).
            let buying = |usage: &[Use], item: ItemId, n: u64| -> Option<(Copper, Copper)> {
                let already = bought.get(&item).copied().unwrap_or(0) + spoken(usage, item).1;
                let cost = |n: u64| if as_is.contains(&item) { direct_cost(book, item, n) } else { buy_cost(book, item, n) };
                let (before, after) = (cost(already)?, cost(already + n)?);
                let gold = (after.0 - before.0).max(0);
                Some((gold, after.1 - before.1 - gold))
            };
            let left = |usage: &[Use], item: ItemId| stock.get(&item).copied().unwrap_or(0).saturating_sub(spoken(usage, item).0);
            let from_stock = need.min(left(&usage, item));
            if from_stock > 0 {
                opportunity = opportunity.saturating_add(worth(item)?.saturating_mul(from_stock as Copper));
            }
            let rest = need - from_stock;
            if rest == 0 {
                usage.push(Use { item, from_stock, to_buy: 0, back: 0, as_is: false, how: How::Plain });
                continue;
            }
            // Made: what it is made of taken from the stock, then bought; a
            // unit left over counts at what it cost, never above its value.
            let making = |m: &Maker| -> Option<(Copper, Copper, Copper, Vec<Use>)> {
                let crafts = rest.div_ceil(u64::from(m.yields));
                let mut raws: Vec<Use> = Vec::with_capacity(m.reagents.len());
                let (mut gold, mut other): (Copper, Copper) = (0, 0);
                for g in &m.reagents {
                    let n = u64::from(g.quantity) * crafts;
                    let own = n.min(left(&usage, g.item_id));
                    if own > 0 {
                        other = other.saturating_add(book.craft_material_value(g.item_id)?.saturating_mul(own as Copper));
                    }
                    if n > own {
                        let (a, b) = buying(&usage, g.item_id, n - own)?;
                        gold = gold.saturating_add(a);
                        other = other.saturating_add(b);
                    }
                    raws.push(Use { item: g.item_id, from_stock: own, to_buy: n - own, back: 0, as_is: false, how: How::Plain });
                }
                let units = crafts * u64::from(m.yields);
                let unit = (gold + other) as f64 / units as f64;
                let over = units - rest;
                if over > 0 {
                    let kept = unit.min(worth(item).unwrap_or(0) as f64);
                    other -= (kept * over as f64).floor() as Copper;
                }
                raws.push(Use { item, from_stock, to_buy: 0, back: over, as_is: false, how: How::Made { spell: m.recipe.spell_id, crafts: crafts as u32, units: rest } });
                Some(((unit * rest as f64).ceil() as Copper, gold, other, raws))
            };
            let buy = buying(&usage, item, rest);
            let how = hows.get(&item).filter(|h| h.map_or(true, |s| makers.iter().any(|m| m.recipe.spell_id == s)));
            let made = match how {
                Some(None) => None,
                Some(Some(spell)) => Some(makers.iter().find(|m| m.recipe.spell_id == *spell).and_then(|m| making(m))?),
                None => makers.iter().filter_map(|m| making(m)).min_by_key(|m| m.0).filter(|m| make_pays(m.0, buy.map(|b| b.0 + b.1))),
            };
            match made {
                Some((_, gold, other, uses)) => {
                    cash = cash.saturating_add(gold);
                    opportunity = opportunity.saturating_add(other);
                    usage.extend(uses);
                }
                None => {
                    let (gold, other) = buy?;
                    cash = cash.saturating_add(gold);
                    opportunity = opportunity.saturating_add(other);
                    usage.push(Use { item, from_stock, to_buy: rest, back: 0, as_is: false, how: How::Bought });
                }
            }
        }
        // An essence bought the other way can take more gold at once than
        // as it is (a lesser left over aside): as it is, when only so the
        // gold pays the craft (Sets.lua does the same).
        for (i, gold, opp, g, o) in plain {
            if cash > cash_left && g < gold {
                cash = cash - gold + g;
                opportunity = opportunity - opp + o;
                usage[i].as_is = true;
            }
        }
        Some((cash, opportunity, usage))
    };

    // Recipes on one cooldown (an alchemist's transmutes of a day): one of
    // them can be made, the one worth the most a day that the gold pays.
    // The others wait in that order: when the gold left no longer pays it
    // (it went to other crafts first), or the plan ends without it, the next
    // one has its turn.
    let mut groups: BTreeMap<&str, Vec<usize>> = BTreeMap::new();
    for (i, c) in candidates.iter().enumerate() {
        if let Some(g) = c.recipe.shared_cooldown() {
            groups.entry(g).or_default().push(i);
        }
    }
    // Each group's members, best first (those the gold cannot pay now last),
    // with the crafts each may have, and whose turn it is.
    let mut turns: Vec<(Vec<(usize, u32)>, usize)> = Vec::new();
    for members in groups.into_values().filter(|m| m.len() > 1) {
        let mut order: Vec<(usize, Option<f64>)> = members
            .into_iter()
            .map(|i| {
                let c = &candidates[i];
                let a_day = marginal(c, &stock, &bought, &as_is, &hows, cash_left).filter(|m| m.0 <= cash_left).map(|(cash, opportunity, _)| {
                    let secs = c.recipe.cooldown().unwrap_or(0);
                    (c.eval.plan_revenue() - cash - opportunity) as f64 / f64::from(secs).max(crate::DAY as f64)
                });
                (i, a_day)
            })
            .collect();
        order.sort_by(|a, b| b.1.is_some().cmp(&a.1.is_some()).then(b.1.unwrap_or(0.0).total_cmp(&a.1.unwrap_or(0.0))));
        let order: Vec<(usize, u32)> = order.into_iter().map(|(i, _)| (i, candidates[i].cap)).collect();
        for (i, _) in &order[1..] {
            candidates[*i].cap = 0;
        }
        turns.push((order, 0));
    }

    // The plan's own sample, and its worst fifth (the prudent value).
    let mut plan_sample = Sample::zeros(draws.as_ref().map_or(0, |d| d.scenarios));
    let mut worst: Vec<usize> = Vec::new();
    loop {
        for (order, turn) in &mut turns {
            while *turn + 1 < order.len()
                && candidates[order[*turn].0].done == 0
                && marginal(&candidates[order[*turn].0], &stock, &bought, &as_is, &hows, cash_left).map_or(true, |m| m.0 > cash_left)
            {
                candidates[order[*turn].0].cap = 0;
                *turn += 1;
                let (i, cap) = order[*turn];
                candidates[i].cap = cap;
            }
        }
        let mut best: Option<(usize, f64, Copper, Copper, Vec<Use>, Option<(f64, f64)>, Copper)> = None;
        for (idx, c) in candidates.iter().enumerate() {
            if c.done >= c.cap {
                continue;
            }
            let Some((cash, opportunity, usage)) = marginal(c, &stock, &bought, &as_is, &hows, cash_left) else { continue };
            if cash > cash_left {
                continue;
            }
            let (profit, value, step) = if liquidity && !c.de {
                // The craft's value is `a · net + b` in every scenario:
                // its mean and its worst cases follow from the net price's.
                let y = c.eval.expected_yield.max(1e-9);
                let (a, b) = craft_terms(c.have + f64::from(c.done) * y, y, c.sold, c.vendor, c.deposit, (cash + opportunity) as f64);
                let mean = a * c.net_mean + b;
                // The prudent value against the plan's worst fifth.
                let value = if rho > 0.0 && c.net.len() > 1 {
                    let tail = if worst.is_empty() { a * c.net_low + b } else { a * worst.iter().map(|i| c.net[*i]).sum::<f64>() / worst.len() as f64 + b };
                    (1.0 - rho) * mean + rho * tail
                } else {
                    mean
                };
                (mean.round() as Copper, value, (c.net.len() > 1).then_some((a, b)))
            } else {
                // Price impact: the k-th craft sells at a price reduced linearly.
                let progress = (c.done as f64 + 0.5) / c.impact_cap.max(1) as f64;
                let impact = 1.0 - params.impact_at_cap.clamp(0.0, 0.9) * progress;
                let revenue = (c.eval.plan_revenue() as f64 * impact).round() as Copper;
                let profit = revenue - cash - opportunity;
                (profit, profit as f64, None)
            };
            if profit < params.min_profit || value < params.min_profit as f64 {
                continue;
            }
            // Rank by profit per copper of total economic cost (cash +
            // opportunity), so stock-backed crafts are not treated as free.
            let cost = (cash + opportunity).max(1) as f64;
            let mut ratio = value / cost;
            if ranked {
                // ... per day that copper stays tied up: the days until
                // this craft's units sell (at the middle of their place in
                // the queue, behind the units on sale and those planned
                // before), never under an hour. At equal return the sooner
                // sells first; a slow product needs a return as many times
                // higher as it is slower. Within the horizon every craft
                // sells, so the order only moves the gold between them.
                let y = c.eval.expected_yield.max(1e-9);
                let days = (c.ahead + c.have + (f64::from(c.done) + 0.5) * y) / c.sold;
                ratio /= days.max(MIN_SELL_DAYS);
            }
            if best.as_ref().map(|b| ratio > b.1).unwrap_or(true) {
                best = Some((idx, ratio, cash, profit, usage, step, opportunity));
            }
        }
        let Some((idx, _, cash, profit, usage, step, opportunity)) = best else {
            let mut next = false;
            for (order, turn) in &mut turns {
                if candidates[order[*turn].0].done == 0 && *turn + 1 < order.len() {
                    candidates[order[*turn].0].cap = 0;
                    *turn += 1;
                    let (i, cap) = order[*turn];
                    candidates[i].cap = cap;
                    next = true;
                }
            }
            if next {
                continue;
            }
            break;
        };
        if let Some((a, b)) = step {
            let v = Sample(candidates[idx].net.iter().map(|n| a * n + b).collect());
            plan_sample.add(&v);
            candidates[idx].sample.add(&v);
            if rho > 0.0 {
                worst = plan_sample.worst_indices(WORST_SHARE);
            }
        }
        for Use { item, from_stock, to_buy, back, as_is: plain, how } in usage {
            match how {
                How::Plain => {}
                How::Bought => {
                    hows.insert(item, None);
                }
                How::Made { spell, crafts, units } => {
                    hows.insert(item, Some(spell));
                    let m = candidates[idx].makes.entry(item).or_insert((spell, 0, 0));
                    (m.1, m.2) = (m.1 + crafts, m.2 + units);
                }
            }
            if plain {
                as_is.insert(item);
            }
            if from_stock > 0 {
                *stock.get_mut(&item).expect("item in stock") -= from_stock;
                // (Lesser left over by a split were counted as the greater.)
                let split = split_back.entry(item).or_default();
                let counted = from_stock - from_stock.min(*split);
                *split -= from_stock.min(*split);
                if counted > 0 {
                    *used_stock.entry(item).or_default() += counted;
                }
            }
            if back > 0 {
                *stock.entry(item).or_default() += back;
                *split_back.entry(item).or_default() += back;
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
        c.spent += cash + opportunity;
    }

    // The recipes whose cooldown one of the plan takes. (With none of them
    // made, it is not their cooldown that leaves them out.)
    let mut shared: Vec<SharedCooldown> = Vec::new();
    for (order, turn) in &turns {
        let made = &candidates[order[*turn].0];
        if made.done == 0 {
            continue;
        }
        for (i, _) in order.iter().filter(|o| o.0 != order[*turn].0) {
            let (e, with) = (candidates[*i].eval, made.eval.product_name.clone());
            notes.push(format!("{}: shares its cooldown with {with}, excluded", e.name));
            shared.push(SharedCooldown { name: e.name.clone(), product_id: e.product_id, product_name: e.product_name.clone(), with });
        }
    }

    // Why each batch stops where it does, and what the next unit would do.
    let mut limits: Vec<Option<QuantityLimit>> = vec![None; candidates.len()];
    for (idx, c) in candidates.iter_mut().enumerate() {
        let y = c.eval.expected_yield.max(1e-9);
        if liquidity && !c.de {
            c.next_sells = Some(unit_sells(c.have + f64::from(c.done) * y + y / 2.0, c.sold).0);
        }
        limits[idx] = Some(if c.done >= c.cap {
            if c.recipe.has_cooldown() && c.cap <= 1 {
                QuantityLimit::Cooldown
            } else if bound && c.supply_cap == c.cap && c.cap < c.impact_cap {
                QuantityLimit::SupplyAhead
            } else if c.cap >= params.max_crafts_per_recipe && (c.share_cap > c.cap || liquidity && !ctx.within_share) {
                QuantityLimit::Max
            } else if c.paced {
                QuantityLimit::OwnPace
            } else {
                QuantityLimit::Share
            }
        } else {
            match marginal(c, &stock, &bought, &as_is, &hows, cash_left) {
                None => QuantityLimit::Materials,
                Some((cash, _, _)) if cash > cash_left => QuantityLimit::Cash,
                _ if liquidity && !c.de => QuantityLimit::Liquidity,
                _ => QuantityLimit::Price,
            }
        });
        if liquidity && c.done == 0 && limits[idx] == Some(QuantityLimit::Liquidity) {
            notes.push(format!("{}: not sold within the listings you make, excluded", c.eval.name));
            slow.push(c.eval.name.clone());
        }
    }
    // The ranges: each batch at its own draws, the plan their sum.
    let mut total = Sample::zeros(draws.as_ref().map_or(0, |d| d.scenarios));
    let crafts: Vec<PlannedCraft> = candidates
        .iter()
        .enumerate()
        .filter(|(_, c)| c.done > 0)
        .map(|(idx, c)| {
            let units = c.eval.expected_yield * f64::from(c.done);
            // A product dearer today than usual: the batch was weighed at
            // today's price, its figure counts it halfway to the usual one
            // (never less than a merchant pays), with the same fall as it
            // grows.
            let counted = book.craft_sale_price(c.eval.product_id).unwrap_or(c.eval.sale_unit);
            let usual = book.level_price(c.eval.product_id).filter(|u| !c.de && *u < counted);
            let over = |unit: Copper| (book.fees.net_of_cut(counted) as f64 - (book.fees.net_of_cut(unit) as f64).max(c.vendor)).max(0.0) * units;
            let halfway = usual.map(|u| crate::crafting::counted_unit(counted, u));
            let fall = if liquidity { 1.0 } else { 1.0 - params.impact_at_cap.clamp(0.0, 0.9) * f64::from(c.done) / 2.0 / f64::from(c.impact_cap.max(1)) };
            let at = |unit: Copper| c.profit - (over(unit) * fall).round() as Copper;
            let shown = crate::crafting::shown_of(c.profit, halfway.map(at));
            let less = halfway.filter(|_| shown.usual).map_or(0.0, over);
            let outcome = match (bands, &draws) {
                // An average of the rules: a point, in the plan's sum as such.
                (Some(_), Some(_)) if c.de => {
                    total.add(&Sample(vec![c.profit as f64; total.len()]));
                    (Outcome::point(c.profit, Evidence::FirstEstimate), Vec::new())
                }
                (Some(b), Some(_)) => {
                    let s = if liquidity && c.sample.len() == total.len() {
                        Sample(c.sample.0.iter().map(|v| v - less).collect())
                    } else {
                        // The share rule: every unit at the batch's draw,
                        // less the materials (bought and owned) and the
                        // deposits it expects to lose.
                        let deposits = c.eval.expected_deposit_loss as f64 * f64::from(c.done);
                        Sample(c.net.iter().map(|n| units * n - deposits - c.spent as f64 - less).collect())
                    };
                    total.add(&s);
                    (s.outcome(Evidence::Market, b.cases), s.0)
                }
                _ => (Outcome::point(shown.profit, Evidence::FirstEstimate), Vec::new()),
            };
            let (outcome, sample) = outcome;
            // Nothing of a batch to disenchant is listed: no time to sell.
            let sell_time = (!c.de).then(|| SellTime {
                ahead: c.ahead.round() as u64,
                basis: c.basis,
                held: c.have.round() as u64,
                sold_per_day: c.sold,
                days: queue_days(c.ahead + c.have, units, c.sold).unwrap_or(f64::INFINITY),
                cap: c.supply_cap,
            });
            PlannedCraft {
                spell_id: c.eval.spell_id,
                name: c.eval.name.clone(),
                product_id: c.eval.product_id,
                product_name: c.eval.product_name.clone(),
                crafts: c.done,
                cash: c.cash,
                expected_profit: shown.profit,
                today_profit: c.profit,
                usual_unit: usual.filter(|_| shown.usual || shown.only_today),
                counted_unit: halfway.filter(|_| shown.usual),
                only_today: shown.only_today,
                units,
                outcome: Some(outcome),
                limit: limits[idx],
                share_cap: c.share_cap,
                next_sells: c.next_sells,
                sample,
                paper: None,
                sell_time,
                outlet: if c.de { Outlet::Disenchant } else { Outlet::Auction },
                disenchanter: c.eval.disenchant.as_ref().and_then(|o| o.by.clone()).filter(|_| c.de),
                makes: c
                    .makes
                    .iter()
                    .map(|(item, (spell, crafts, units))| MakeFirst {
                        spell_id: *spell,
                        name: recipes_by_spell.get(spell).map(|r| r.name.clone()).unwrap_or_default(),
                        item_id: *item,
                        item_name: book.name(*item),
                        crafts: *crafts,
                        units: *units,
                        per_craft: c.recipe.normalized_reagents().iter().find(|g| g.item_id == *item).map_or(0, |g| g.quantity),
                        yields: recipes_by_spell.get(spell).map_or(1, |r| r.yield_min.max(1)),
                    })
                    .collect(),
            }
        })
        .collect();

    let shopping: Vec<ShoppingLine> = bought
        .iter()
        .filter_map(|(item, qty)| {
            let a = book.acquire(*item, *qty);
            let convert = crate::disenchant::essence_buy_here(book, *item, *qty, a.as_ref().map(|a| a.total)).filter(|_| !as_is.contains(item));
            let (cost, from_vendor) = match &convert {
                Some(c) => (c.cost, false),
                None => a.map(|a| (a.total, a.source == crate::pricing::PriceSource::Vendor))?,
            };
            let mut uses: Vec<(usize, u64)> = bought_for.get(item).map(|m| m.iter().map(|(i, n)| (*i, *n)).collect()).unwrap_or_default();
            uses.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0)));
            Some(ShoppingLine {
                item_id: *item,
                name: book.name(*item),
                quantity: *qty,
                cost,
                from_vendor,
                used_for: uses.iter().map(|(i, _)| candidates[*i].eval.name.clone()).collect(),
                for_crafts: uses.iter().map(|(i, n)| (candidates[*i].eval.spell_id, *n)).collect(),
                convert,
            })
        })
        .collect();

    let cash_needed = shopping.iter().map(|s| s.cost).sum();
    let expected_profit = crafts.iter().map(|c| c.expected_profit).sum();
    if crafts.is_empty() && notes.is_empty() {
        notes.push("No profitable, known recipe fits the budget with the current prices.".into());
    }
    let outcome = match bands {
        Some(b) if !crafts.is_empty() => total.outcome(Evidence::Market, b.cases),
        _ => Outcome::point(expected_profit, Evidence::FirstEstimate),
    };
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
        shared,
        owned,
        crumbs: Vec::new(),
        crumbs_below: 0,
        slow,
        behind,
        supply_rule: ctx.supply,
        outcome: Some(outcome),
        quantity_rule: ctx.quantity,
        budget: params.budget.max(0),
        reserve,
        character_id: None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::crafting::fixtures::*;
    use crate::auctions::{MarketSnapshot, SourceKind};
    use crate::crafting::{evaluate_all, CraftingParams};
    use crate::fees::FeeSchedule;
    use crate::market::{House, MarketKey, Region};
    use crate::outcome::Draws;
    use crate::recipe::Reagent;
    use std::collections::HashSet;

    /// A bag of four bolts (21) and a vial (2); a bolt of five herbs (1).
    fn bag_and_bolt(yields: u32) -> Vec<Recipe> {
        let bag = Recipe { spell_id: 31, name: "Demo Bag".into(), reagents: vec![Reagent { item_id: 21, quantity: 4 }, Reagent { item_id: 2, quantity: 1 }], ..elixir_recipe() };
        let bolt = Recipe { spell_id: 32, name: "Demo Bolt".into(), product_id: 21, yield_min: yields, yield_max: yields, reagents: vec![Reagent { item_id: 1, quantity: 5 * yields }], ..elixir_recipe() };
        vec![bag, bolt]
    }

    #[test]
    fn what_the_crafter_makes_for_less_is_made_first() {
        let house = |herb: i64, herbs: u64, bolts: u64| {
            let s = MarketSnapshot {
                market: MarketKey::new(Region::Eu, "normal", House::Alliance),
                source: SourceKind::Demo,
                taken_at: 1_000,
                quotes: vec![quote(1, herb, herb, herbs, Some(300.0)), quote(2, 20, 20, 5_000, Some(500.0)), quote(3, 900, 950, 180, Some(400.0)), quote(21, 60, 60, bolts, Some(50.0))],
            };
            PriceBook::new(&s, &[], FeeSchedule::FACTION)
        };
        let run = |book: &PriceBook, recipes: &[Recipe], stock: &[(ItemId, u64)], most: u32| {
            let known: std::collections::HashSet<u32> = [31, 32].into_iter().collect();
            let makers = Makers::new(recipes, [known.clone()]);
            let evals: Vec<CraftEvaluation> =
                crate::crafting::evaluate_all_with(book, recipes, &known, &CraftingParams::default(), Some(&makers), |_| None).into_iter().filter(|e| e.spell_id == 31).collect();
            let params = PlannerParams { budget: 1_000_000, max_crafts_per_recipe: most, min_batch_profit: 0, ..Default::default() };
            plan_with(book, recipes, &evals, &stock.iter().copied().collect(), &params, &PlanContext { makers: Some(&makers), ..Default::default() })
        };
        let line = |p: &ProductionPlan, item: ItemId| p.shopping.iter().find(|l| l.item_id == item).map(|l| (l.quantity, l.cost, l.for_crafts.clone()));
        let recipes = bag_and_bolt(1);
        let p = run(&house(10, 1_000, 100), &recipes, &[], 3);
        assert_eq!(p.crafts[0].crafts, 3);
        assert_eq!(p.crafts[0].makes, vec![MakeFirst { spell_id: 32, name: "Demo Bolt".into(), item_id: 21, item_name: "Item #21".into(), crafts: 12, units: 12, per_craft: 4, yields: 1 }]);
        assert_eq!((p.crafts[0].makes[0].for_part(3, 3), p.crafts[0].makes[0].for_part(1, 3)), (12, 4));
        assert_eq!(line(&p, 1), Some((60, 600, vec![(31, 60)])), "the herbs, for the bag");
        assert_eq!(line(&p, 21), None, "and no bolt");
        assert_eq!(p.crafts[0].cash, 660);
        // Bolts held first, then herbs held, then herbs bought.
        let p = run(&house(10, 1_000, 100), &recipes, &[(21, 5), (1, 7)], 3);
        assert_eq!((p.crafts[0].makes[0].crafts, line(&p, 1).map(|l| l.0)), (7, Some(28)));
        assert_eq!(p.from_stock, vec![(1, 7), (21, 5)]);
        assert_eq!((p.crafts[0].makes[0].for_part(1, 3), p.crafts[0].makes[0].for_part(2, 3)), (0, 3), "the bolts held go first");
        // Making saves too little: bought.
        let p = run(&house(12, 1_000, 100), &recipes, &[], 3);
        assert!(p.crafts[0].makes.is_empty() && line(&p, 21).map(|l| l.0) == Some(12) && line(&p, 1).is_none());
        // Not enough herbs for one bag, or for the third: bought instead, or it stops there.
        let p = run(&house(10, 19, 100), &recipes, &[], 3);
        assert!(p.crafts[0].makes.is_empty() && line(&p, 21).map(|l| l.0) == Some(12));
        let p = run(&house(10, 45, 100), &recipes, &[], 3);
        assert_eq!((p.crafts[0].crafts, p.crafts[0].limit, line(&p, 21)), (2, Some(QuantityLimit::Materials), None));
        // Three at a time: what the last one leaves goes to the next bag,
        // counted once.
        let p = run(&house(10, 1_000, 100), &bag_and_bolt(3), &[], 3);
        assert_eq!((p.crafts[0].makes[0].crafts, line(&p, 1).map(|l| l.0), p.from_stock.len()), (4, Some(60), 0));
        let part = |n: u64| p.crafts[0].makes[0].for_part(n, 3);
        assert_eq!((part(1), part(2), part(3)), (2, 3, 4), "none was held: a part of the batch is made for too");
        // Bolts held (or left over) count at what making them again costs
        // (50), not at what they would sell for (57).
        let one = run(&house(10, 1_000, 100), &recipes, &[], 1).crafts[0].expected_profit;
        for held in [2, 4] {
            let p = run(&house(10, 1_000, 100), &recipes, &[(21, held)], 1);
            assert_eq!(p.crafts[0].expected_profit, one, "{held} bolts held");
        }
        // A bag that pays only with bolts made: three a craft, the leftover
        // does not stop the batch.
        let s = MarketSnapshot {
            market: MarketKey::new(Region::Eu, "normal", House::Alliance),
            source: SourceKind::Demo,
            taken_at: 1_000,
            quotes: vec![quote(1, 10, 10, 5_000, Some(300.0)), quote(2, 20, 20, 5_000, Some(500.0)), quote(3, 260, 260, 180, Some(400.0)), quote(21, 90, 90, 100, Some(50.0))],
        };
        let thin = PriceBook::new(&s, &[], FeeSchedule::FACTION);
        for (yields, held) in [(1, 0), (3, 0), (1, 12), (3, 5)] {
            let p = run(&thin, &bag_and_bolt(yields), &[(21, held)], 3);
            assert_eq!((p.crafts.len(), p.crafts.first().map(|c| c.crafts)), (1, Some(3)), "{yields} a craft, {held} held");
        }
        // Two bags of the same bolts: made for one, made for the other too,
        // and the plan stops where the herbs do (bolts bought for the second
        // would be used by the first).
        let mut two = bag_and_bolt(1);
        two.push(Recipe { spell_id: 33, name: "Demo Purse".into(), product_id: 4, ..two[0].clone() });
        let s = MarketSnapshot {
            market: MarketKey::new(Region::Eu, "normal", House::Alliance),
            source: SourceKind::Demo,
            taken_at: 1_000,
            quotes: vec![quote(1, 10, 10, 65, Some(300.0)), quote(2, 20, 20, 5_000, Some(500.0)), quote(3, 900, 950, 180, Some(400.0)), quote(4, 850, 900, 180, Some(400.0)), quote(21, 60, 60, 100, Some(50.0))],
        };
        let book = PriceBook::new(&s, &[], FeeSchedule::FACTION);
        let known: std::collections::HashSet<u32> = [31, 32, 33].into_iter().collect();
        let makers = Makers::new(&two, [known.clone()]);
        let evals: Vec<CraftEvaluation> =
            crate::crafting::evaluate_all_with(&book, &two, &known, &CraftingParams::default(), Some(&makers), |_| None).into_iter().filter(|e| e.spell_id != 32).collect();
        let params = PlannerParams { budget: 1_000_000, max_crafts_per_recipe: 2, min_batch_profit: 0, ..Default::default() };
        let p = plan_with(&book, &two, &evals, &BTreeMap::new(), &params, &PlanContext { makers: Some(&makers), ..Default::default() });
        assert_eq!(p.crafts.iter().map(|c| (c.spell_id, c.crafts, c.makes[0].crafts)).collect::<Vec<_>>(), vec![(31, 2, 8), (33, 1, 4)]);
        assert_eq!((line(&p, 1).map(|l| l.0), line(&p, 21)), (Some(60), None));
        // Without makers, as ever.
        let evals = evaluate_all(&house(10, 1_000, 100), &recipes, &[31, 32].into_iter().collect(), &CraftingParams::default());
        assert!(evals.iter().all(|e| e.reagents.iter().all(|r| r.make.is_none())));
    }

    #[test]
    fn cooldown_recipes_are_planned_once() {
        let book = demo_book();
        let mut recipe = elixir_recipe();
        recipe.cooldown_secs = Some(3_600);
        let recipes = vec![recipe];
        let known: HashSet<u32> = [11].into_iter().collect();
        let evals = evaluate_all(&book, &recipes, &known, &CraftingParams::default());
        let p = plan(&book, &recipes, &evals, &BTreeMap::new(), &PlannerParams { budget: 10_000_000, min_batch_profit: 0, ..Default::default() });
        assert_eq!(p.crafts.iter().map(|c| c.crafts).collect::<Vec<_>>(), vec![1]);
    }

    #[test]
    fn recipes_on_one_cooldown_are_planned_once_between_them() {
        let book = demo_book();
        let named = |spell_id: u32, name: &str, herbs: u32, cooldown: u32| {
            let mut r = elixir_recipe();
            (r.spell_id, r.name, r.cooldown_secs) = (spell_id, name.into(), Some(cooldown));
            r.reagents[0].quantity += herbs;
            r
        };
        // The dearer one of the day's, one on two days, and one of its own.
        let recipes = vec![named(11, "Transmute: Water to Air", 1, 82_800), named(12, "Transmute: Arcanite", 0, 169_200), named(13, "Transmute: Air to Fire", 0, 82_800), named(14, "Transmute: Iron to Gold", 0, 3_600)];
        let known: HashSet<u32> = [11, 12, 13, 14].into_iter().collect();
        let evals = evaluate_all(&book, &recipes, &known, &CraftingParams::default());
        let p = plan(&book, &recipes, &evals, &BTreeMap::new(), &PlannerParams { budget: 10_000_000, min_batch_profit: 0, ..Default::default() });
        let mut made: Vec<(u32, u32)> = p.crafts.iter().map(|c| (c.spell_id, c.crafts)).collect();
        made.sort();
        assert_eq!(made, vec![(13, 1), (14, 1)], "the one worth the most a day, and the one with its own cooldown");
        let mut left: Vec<&str> = p.shared.iter().map(|s| s.name.as_str()).collect();
        left.sort();
        assert_eq!(left, vec!["Transmute: Arcanite", "Transmute: Water to Air"]);
        assert!(p.shopping.iter().flat_map(|s| &s.for_crafts).all(|(spell, _)| *spell == 13 || *spell == 14), "nothing bought for the others");
    }

    /// Transmutes by their spell alone (names in German), each with as many
    /// more herbs as said.
    fn transmutes(more: &[(u32, u32)]) -> (PriceBook, Vec<Recipe>, Vec<CraftEvaluation>) {
        let book = demo_book();
        let recipes: Vec<Recipe> = more
            .iter()
            .map(|(spell, herbs)| {
                let mut r = elixir_recipe();
                (r.spell_id, r.name, r.cooldown_secs) = (*spell, format!("Transmutieren: {spell}"), None);
                r.reagents[0].quantity += herbs;
                r
            })
            .collect();
        let known: HashSet<u32> = more.iter().map(|m| m.0).collect();
        let evals = evaluate_all(&book, &recipes, &known, &CraftingParams::default());
        (book, recipes, evals)
    }

    #[test]
    fn a_shared_cooldown_is_known_by_its_spells_in_every_language() {
        // The same craft: a day's transmute is worth more a day than one of
        // two days.
        let (book, recipes, evals) = transmutes(&[(17_187, 0), (17_559, 0), (17_561, 1)]);
        let p = plan(&book, &recipes, &evals, &BTreeMap::new(), &PlannerParams { budget: 10_000_000, min_batch_profit: 0, ..Default::default() });
        assert_eq!(p.crafts.iter().map(|c| (c.spell_id, c.crafts)).collect::<Vec<_>>(), vec![(17_559, 1)]);
        assert_eq!(p.shared.len(), 2);
    }

    /// A quote's worth of products beside the elixir's 900: one at 200 made
    /// of a vial, one at 500 made of a herb.
    fn shared_market(transmutes: &[(u32, bool)]) -> (PriceBook, Vec<Recipe>, Vec<CraftEvaluation>) {
        let book = PriceBook::new(
            &MarketSnapshot {
                market: MarketKey::new(Region::Eu, "normal", House::Alliance),
                source: SourceKind::Demo,
                taken_at: 1_000,
                quotes: vec![quote(1, 200, 220, 1_000, Some(300.0)), quote(2, 20, 20, 500, Some(500.0)), quote(3, 900, 950, 180, Some(400.0)), quote(4, 200, 200, 180, Some(200.0)), quote(5, 500, 500, 180, Some(400.0)), quote(6, 500, 500, 180, Some(400.0))],
            },
            &[],
            FeeSchedule::FACTION,
        );
        let mut recipes: Vec<Recipe> = vec![elixir_recipe()];
        (recipes[0].spell_id, recipes[0].product_id) = (11, 4);
        recipes[0].reagents.remove(0);
        for (spell, dear) in transmutes {
            let mut r = elixir_recipe();
            (r.spell_id, r.name) = (*spell, format!("Transmutieren: {spell}"));
            r.reagents.truncate(1);
            (r.product_id, r.reagents[0].quantity) = if *dear { (3, 2) } else { (5, 1) };
            recipes.push(r);
        }
        let known: HashSet<u32> = recipes.iter().map(|r| r.spell_id).collect();
        let evals = evaluate_all(&book, &recipes, &known, &CraftingParams::default());
        (book, recipes, evals)
    }

    #[test]
    fn a_shared_cooldown_goes_to_the_next_when_the_gold_ran_out_for_the_best() {
        // The vials' product takes 400 first: with 700 the best transmute
        // (two herbs) cannot be paid any more, the other one can.
        let (book, recipes, evals) = shared_market(&[(17_559, true), (17_561, false)]);
        let at = |budget: Copper| {
            let p = plan(&book, &recipes, &evals, &BTreeMap::new(), &PlannerParams { budget, reserve: 0.0, min_batch_profit: 0, ..Default::default() });
            let mut made: Vec<u32> = p.crafts.iter().map(|c| c.spell_id).collect();
            made.sort();
            (made, p.shared.iter().map(|s| s.name.clone()).collect::<Vec<_>>())
        };
        assert_eq!(at(100_000), (vec![11, 17_559], vec!["Transmutieren: 17561".to_string()]));
        assert_eq!(at(700), (vec![11, 17_561], vec!["Transmutieren: 17559".to_string()]));
        // With gold for neither, no cooldown is said to be taken.
        assert_eq!(at(450), (vec![11], vec![]));
    }

    #[test]
    fn a_shared_cooldown_passes_on_before_other_crafts_take_the_gold_left() {
        // With 790 the vials' product leaves 390: too little for the best
        // transmute (400), enough for the other one (200) or for a craft
        // that earns less on more gold (300). The transmute comes first.
        let (book, mut recipes, _) = shared_market(&[(17_559, true), (17_561, false)]);
        let mut r = elixir_recipe();
        (r.spell_id, r.product_id, r.name) = (12, 6, "Tonic".into());
        r.reagents[0].quantity = 1;
        r.reagents[1].quantity = 5;
        recipes.push(r);
        let known: HashSet<u32> = recipes.iter().map(|r| r.spell_id).collect();
        let evals = evaluate_all(&book, &recipes, &known, &CraftingParams::default());
        let p = plan(&book, &recipes, &evals, &BTreeMap::new(), &PlannerParams { budget: 790, reserve: 0.0, min_batch_profit: 0, ..Default::default() });
        let mut made: Vec<u32> = p.crafts.iter().map(|c| c.spell_id).collect();
        made.sort();
        assert_eq!(made, vec![11, 17_561], "{}", p.cash_needed);
        assert_eq!(p.shared.iter().map(|s| s.name.as_str()).collect::<Vec<_>>(), vec!["Transmutieren: 17559"]);
    }

    #[test]
    fn transmutes_too_small_to_list_do_not_use_up_the_turns_of_a_good_one() {
        // Six that earn more a day, each under the least a batch is listed
        // for, before the one of two days that is over it.
        let (book, recipes, evals) = shared_market(&[(17_559, false), (17_560, false), (17_561, false), (17_562, false), (17_563, false), (17_564, false), (17_187, true)]);
        let profit = |spell: u32| evals.iter().find(|e| e.spell_id == spell).unwrap().profit;
        let (small, good) = (profit(17_559), profit(17_187));
        assert!(small < good && small as f64 > good as f64 * 86_400.0 / 169_200.0, "{small} {good}");
        let p = plan(&book, &recipes, &evals, &BTreeMap::new(), &PlannerParams { budget: 10_000_000, min_batch_profit: (small + good) / 2, ..Default::default() });
        assert!(p.crafts.iter().any(|c| c.spell_id == 17_187), "{:?}", p.crafts.iter().map(|c| c.spell_id).collect::<Vec<_>>());
        assert_eq!(p.crumbs.iter().filter(|c| c.starts_with("Transmutieren")).count(), 6);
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
        assert_eq!(herbs.for_crafts, vec![(p.crafts[0].spell_id, 32)], "and how many units for each craft");
        assert_eq!((p.budget, p.reserve), (10_000, 0.25), "the gold it was made with and the reserve kept");
    }

    #[test]
    fn a_batch_is_decided_at_todays_price_and_shown_halfway_to_the_usual_one() {
        let recipes = vec![elixir_recipe()];
        let known: HashSet<u32> = [11].into_iter().collect();
        let at = |usual: Option<Copper>| {
            let mut book = demo_book();
            if let Some(u) = usual {
                book = book.with_usual([(3, u)].into_iter().collect());
            }
            let evals = evaluate_all(&book, &recipes, &known, &CraftingParams::default());
            plan(&book, &recipes, &evals, &BTreeMap::new(), &PlannerParams { budget: 10_000, ..Default::default() }).crafts.remove(0)
        };
        let plain = at(None);
        assert_eq!((plain.expected_profit, plain.usual_unit, plain.counted_unit, plain.only_today), (plain.today_profit, None, None, false));
        // Usually 7s, 8s 99c today: the same batch, a smaller figure.
        let dear = at(Some(700));
        assert_eq!((dear.crafts, dear.today_profit, dear.usual_unit, dear.counted_unit), (plain.crafts, plain.today_profit, Some(700), Some(799)));
        assert!(dear.expected_profit > 0 && dear.expected_profit < dear.today_profit, "{dear:?}");
        assert_eq!(dear.outcome.as_ref().map(|o| o.mean), Some(dear.expected_profit));
        // It would lose halfway to the usual price: kept, and it says so.
        let only = at(Some(400));
        assert!(only.only_today && only.crafts > 0 && only.expected_profit == only.today_profit, "{only:?}");
    }

    #[test]
    fn a_reagent_two_crafts_share_says_how_many_units_each_takes() {
        use crate::auctions::{MarketSnapshot, SourceKind};
        use crate::fees::FeeSchedule;
        use crate::item::ItemInfo;
        use crate::market::{House, MarketKey, Region};
        use crate::recipe::Reagent;
        // The elixir takes 2 herbs and a vial; the tonic 3 herbs.
        let s = MarketSnapshot {
            market: MarketKey::new(Region::Eu, "normal", House::Alliance),
            source: SourceKind::Demo,
            taken_at: 1_000,
            quotes: vec![quote(1, 200, 220, 5_000, Some(300.0)), quote(2, 20, 20, 500, Some(500.0)), quote(3, 900, 950, 180, Some(400.0)), quote(4, 1_500, 1_600, 50, Some(300.0))],
        };
        let items = vec![ItemInfo::named(1, "Demo Herb"), ItemInfo::named(2, "Demo Vial"), ItemInfo::named(3, "Demo Elixir"), ItemInfo::named(4, "Demo Tonic")];
        let book = PriceBook::new(&s, &items, FeeSchedule::FACTION);
        let tonic = Recipe { spell_id: 12, name: "Demo Tonic".into(), product_id: 4, reagents: vec![Reagent { item_id: 1, quantity: 3 }], ..elixir_recipe() };
        let recipes = vec![elixir_recipe(), tonic];
        let evals = evaluate_all(&book, &recipes, &[11, 12].into_iter().collect(), &CraftingParams::default());
        let p = plan(&book, &recipes, &evals, &BTreeMap::new(), &PlannerParams { budget: 10_000_000, ..Default::default() });
        assert_eq!(p.crafts.len(), 2, "{:?}", p.crafts);
        let herbs = p.shopping.iter().find(|l| l.item_id == 1).unwrap();
        let crafts = |spell: u32| u64::from(p.crafts.iter().find(|c| c.spell_id == spell).unwrap().crafts);
        let mut units: Vec<(u32, u64)> = herbs.for_crafts.clone();
        units.sort_unstable();
        assert_eq!(units, vec![(11, 2 * crafts(11)), (12, 3 * crafts(12))], "each craft's share of the herbs");
        assert_eq!(herbs.for_crafts.iter().map(|(_, n)| n).sum::<u64>(), herbs.quantity);
        let vials = p.shopping.iter().find(|l| l.item_id == 2).unwrap();
        assert_eq!(vials.for_crafts, vec![(11, crafts(11))], "the vials are the elixir's alone");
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

    /// An enchant of two Lesser Eternal Essence (1g 50s each, forty on
    /// sale; the Greater at 3g 60s, ten on sale), sold at 8g.
    fn essence_plan(budget: Copper, stock: &[(ItemId, u64)]) -> ProductionPlan {
        use crate::auctions::{MarketSnapshot, PriceLevel, SourceKind};
        use crate::disenchant::{GREATER_ETERNAL, LESSER_ETERNAL};
        use crate::fees::FeeSchedule;
        use crate::item::ItemInfo;
        use crate::market::{House, MarketKey, Region};
        use crate::recipe::Reagent;
        let mut l = quote(LESSER_ETERNAL, 15_000, 15_000, 40, Some(30.0));
        l.depth = vec![PriceLevel { price: 15_000, quantity: 40 }];
        let mut g = quote(GREATER_ETERNAL, 36_000, 36_000, 10, Some(10.0));
        g.depth = vec![PriceLevel { price: 36_000, quantity: 10 }];
        let s = MarketSnapshot { market: MarketKey::new(Region::Eu, "normal", House::Alliance), source: SourceKind::Demo, taken_at: 1_000, quotes: vec![l, g, quote(900, 80_000, 80_000, 5, Some(400.0))] };
        let items = vec![ItemInfo::named(LESSER_ETERNAL, "Lesser Eternal Essence"), ItemInfo::named(GREATER_ETERNAL, "Greater Eternal Essence"), ItemInfo::named(900, "Demo Enchant")];
        let book = PriceBook::new(&s, &items, FeeSchedule::FACTION);
        let recipes = vec![Recipe { spell_id: 90, name: "Demo Enchant".into(), product_id: 900, reagents: vec![Reagent { item_id: LESSER_ETERNAL, quantity: 2 }], ..elixir_recipe() }];
        let evals = evaluate_all(&book, &recipes, &[90].into_iter().collect(), &CraftingParams::default());
        plan(&book, &recipes, &evals, &stock.iter().copied().collect(), &PlannerParams { budget, ..Default::default() })
    }

    #[test]
    fn essences_are_bought_and_held_in_whichever_form_costs_less() {
        use crate::disenchant::{Conversion, GREATER_ETERNAL, LESSER_ETERNAL};
        // 7g 50s to spend: two Greater (7g 20s) split make six Lesser,
        // three crafts; a third Greater does not fit.
        let p = essence_plan(100_000, &[]);
        assert_eq!(p.crafts[0].crafts, 3, "{:?}", p.crafts);
        let line = &p.shopping[0];
        assert_eq!((line.item_id, line.quantity, line.cost, line.from_vendor), (LESSER_ETERNAL, 6, 72_000, false));
        let c = line.convert.expect("bought as Greater");
        assert_eq!((c.way, c.item_id, c.units, c.extra, c.direct), (Conversion::Split, GREATER_ETERNAL, 2, 0, Some(90_000)));
        assert_eq!(p.cash_needed, 72_000, "the gold paid");
        // Two Greater held: split, they make the three crafts, nothing bought.
        let p = essence_plan(0, &[(GREATER_ETERNAL, 2)]);
        assert_eq!(p.crafts[0].crafts, 3);
        assert!(p.shopping.is_empty(), "{:?}", p.shopping);
        assert_eq!(p.from_stock, vec![(GREATER_ETERNAL, 2)], "the Greater used, once");
    }

    #[test]
    fn an_essence_is_bought_as_it_is_when_only_so_the_gold_pays_the_craft() {
        use crate::disenchant::LESSER_ETERNAL;
        // 3g to spend: a craft's two Lesser cost 3g as they are; split from
        // a Greater they count for less (the third one kept) but take 3g
        // 60s at once, more than there is.
        let p = essence_plan(40_000, &[]);
        assert_eq!(p.crafts.first().map(|c| c.crafts), Some(1), "{:?} {:?}", p.crafts, p.notes);
        let line = &p.shopping[0];
        assert_eq!((line.item_id, line.quantity, line.cost, line.convert), (LESSER_ETERNAL, 2, 30_000, None));
        assert_eq!(p.cash_needed, 30_000);
        assert!(p.cash_needed <= 30_000, "never more than the gold less the reserve");
        // With the gold for it, the Greater split, as before.
        let p = essence_plan(48_000, &[]);
        assert_eq!((p.crafts[0].crafts, p.shopping[0].cost, p.shopping[0].convert.map(|c| c.units)), (1, 36_000, Some(1)));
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
    fn the_players_own_pace_makes_room_beyond_the_share() {
        // A tenth of 400 a day is 40; the player sells 48 on a selling day:
        // 48, and said to be its pace. With 40 in the bags, 8 more, where
        // the share alone left the recipe out for good.
        let at = |pace: f64, have: u64| {
            run(10_000_000, &[], |p| {
                p.own_pace.insert(3, pace);
                if have > 0 {
                    p.own_supply.insert(3, have);
                }
                p.min_batch_profit = 0;
            })
        };
        let p = at(48.0, 0);
        assert_eq!((p.crafts[0].crafts, p.crafts[0].limit), (48, Some(QuantityLimit::OwnPace)));
        assert_eq!(at(48.0, 40).crafts[0].crafts, 8);
        assert!(at(48.0, 48).crafts.is_empty());
        // A slower pace never takes the share away.
        let slow = at(5.0, 0);
        assert_eq!((slow.crafts[0].crafts, slow.crafts[0].limit), (40, Some(QuantityLimit::Share)));
    }

    fn run_with(budget: Copper, ctx: &PlanContext) -> ProductionPlan {
        run_at(950, 400.0, budget, ctx)
    }

    /// The same with the elixir at `price`, `sold` of it a day.
    fn run_at(price: Copper, sold: f64, budget: Copper, ctx: &PlanContext) -> ProductionPlan {
        use crate::auctions::{MarketSnapshot, SourceKind};
        let s = MarketSnapshot {
            market: crate::market::MarketKey::new(crate::market::Region::Eu, "normal", crate::market::House::Alliance),
            source: SourceKind::Demo,
            taken_at: 1_000,
            quotes: vec![quote(1, 200, 220, 1_000, Some(300.0)), quote(2, 20, 20, 500, Some(500.0)), quote(3, price - price / 19, price, (sold * 0.45) as u64, Some(sold))],
        };
        let mut elixir = crate::item::ItemInfo::named(3, "Demo Elixir");
        elixir.vendor_sell = Some(100);
        let book = PriceBook::new(&s, &[crate::item::ItemInfo::named(1, "Demo Herb"), crate::item::ItemInfo::named(2, "Demo Vial"), elixir], crate::fees::FeeSchedule::FACTION);
        let recipes = vec![elixir_recipe()];
        let known: HashSet<u32> = [11].into_iter().collect();
        let evals = evaluate_all(&book, &recipes, &known, &CraftingParams::default());
        // (No floor on a batch's profit: the slow product's crafts earn
        // little.)
        plan_with(&book, &recipes, &evals, &BTreeMap::new(), &PlannerParams { budget, min_batch_profit: 0, ..Default::default() }, ctx)
    }

    #[test]
    fn the_liquidity_rule_stops_where_one_more_unit_would_not_pay() {
        // Twenty a day sell: the elixir's units past the day's sales stay
        // unsold after three listings four times in ten, and a unit that
        // stays costs its materials less the merchant's 1s.
        let ctx = PlanContext { quantity: QuantityRule::Liquidity, ..Default::default() };
        let p = run_at(950, 20.0, 10_000_000, &ctx);
        let c = &p.crafts[0];
        assert_eq!((c.crafts, c.limit, c.share_cap), (23, Some(QuantityLimit::Liquidity), 2));
        let s = c.next_sells.unwrap();
        // The newsvendor's threshold: (C − R + deposits) / (M + C − R).
        assert!((s - 0.6).abs() < 0.01, "{s}");
        assert_eq!(p.quantity_rule, QuantityRule::Liquidity);
        // At 400 a day a tenth of a day's sales sells almost surely: the
        // share's cap binds, and no price falls on the way.
        let class = run_with(10_000_000, &PlanContext { quantity: QuantityRule::Liquidity, within_share: true, ..Default::default() });
        assert_eq!((class.crafts[0].crafts, class.crafts[0].limit), (40, Some(QuantityLimit::Share)));
        assert!(class.crafts[0].expected_profit > run(10_000_000, &[], |_| {}).crafts[0].expected_profit, "no fall of the price");
        // Without the share's bound, a liquid product takes up to the most a
        // recipe may have.
        let free = run_with(10_000_000, &PlanContext { quantity: QuantityRule::Liquidity, ..Default::default() });
        assert_eq!((free.crafts[0].crafts, free.crafts[0].limit), (50, Some(QuantityLimit::Max)));
        // The share rule says why it stops too.
        let share = run(10_000_000, &[], |_| {});
        assert_eq!(share.crafts[0].limit, Some(QuantityLimit::Share));
        assert_eq!(run(10_000, &[], |_| {}).crafts[0].limit, Some(QuantityLimit::Cash));
    }

    #[test]
    fn a_product_that_would_not_sell_is_left_out_with_its_reason() {
        // Two a day sell, and a sale leaves little over the materials: one
        // left unsold costs more than the sales bring.
        let p = run_at(620, 2.0, 10_000_000, &PlanContext { quantity: QuantityRule::Liquidity, ..Default::default() });
        assert!(p.crafts.is_empty());
        assert_eq!(p.slow, vec!["Demo Elixir".to_string()]);
    }

    fn bands() -> PickBands {
        use crate::calibration::Pick;
        let d = Draws::new(600, 4, 0.0);
        let picks: Vec<Pick> = (0..600)
            .map(|i| Pick { day: i / 30, budget: 1, product: 1, counted: 1_000, units: 10.0, cost: 5_000, deposits: 0, expected: 4_000, next: Some((1_000.0 * (-0.04 + 0.12 * d.z(i, 2)).exp()) as Copper), cut_bps: 500 })
            .collect();
        let mut b = PickBands::fit(&picks.iter().collect::<Vec<_>>(), false);
        b.ships = true;
        b
    }

    /// The elixir crafted to disenchant: 12s a unit, the results' sales
    /// allowing `cap` a day.
    fn run_de(cap: u64, ctx: &PlanContext) -> ProductionPlan {
        let book = demo_book();
        let recipes = vec![elixir_recipe()];
        let offer = crate::crafting::DisenchantOffer { unit: 1_200, cap, by: Some("Liraen Ashwood".into()), observed: None, skill: 75 };
        let evals = vec![crate::crafting::evaluate_with(&book, &recipes[0], true, &CraftingParams::default(), None, Some(&offer)).unwrap()];
        plan_with(&book, &recipes, &evals, &BTreeMap::new(), &PlannerParams { budget: 10_000_000, ..Default::default() }, ctx)
    }

    #[test]
    fn gear_crafted_to_disenchant_is_planned_on_its_results_never_listed() {
        let p = run_de(15, &PlanContext::default());
        let c = &p.crafts[0];
        assert_eq!((c.outlet, c.disenchanter.as_deref()), (Outlet::Disenchant, Some("Liraen Ashwood")));
        // As many as the results' sales allow (the elixir's own 40 do not
        // count), its value falling with the batch as a price does.
        assert_eq!((c.crafts, c.share_cap, c.limit), (15, 15, Some(QuantityLimit::Share)));
        let impact: f64 = (0..15).map(|k| 1.0 - 0.10 * (k as f64 + 0.5) / 15.0).map(|f| (1_200.0 * f).round() - 460.0).sum();
        assert_eq!(c.expected_profit, impact as Copper);
        assert!(c.sell_time.is_none(), "nothing listed: no time to sell");
        // The same craft sold at auction is planned as ever.
        assert_eq!(run(10_000_000, &[], |_| {}).crafts[0].outlet, Outlet::Auction);
        // Nothing the results' sales allow is no offer: the craft is sold.
        assert_eq!(run_de(0, &PlanContext::default()).crafts[0].outlet, Outlet::Auction);
        // An average of the rules is a point, never a range; the plan's sum keeps it.
        let b = bands();
        let p = run_de(15, &PlanContext { bands: Some(&b), ..Default::default() });
        let o = p.crafts[0].outcome.clone().unwrap();
        assert_eq!((o.p50, o.evidence, o.mean), (None, Evidence::FirstEstimate, p.crafts[0].expected_profit));
        assert_eq!(p.outcome.unwrap().mean, p.expected_profit);
        // The liquidity rule leaves it to the results' cap too.
        let p = run_de(15, &PlanContext { quantity: QuantityRule::Liquidity, within_share: true, ..Default::default() });
        assert_eq!((p.crafts[0].crafts, p.crafts[0].next_sells), (15, None));
    }

    #[test]
    fn missing_bands_give_a_first_estimate_never_an_invented_range() {
        let p = run(10_000_000, &[], |_| {});
        let o = p.outcome.as_ref().unwrap();
        assert_eq!((o.p10, o.p50, o.p90, o.evidence), (None, None, None, Evidence::FirstEstimate));
        assert_eq!(o.mean, p.expected_profit);
        assert!(p.crafts.iter().all(|c| c.outcome.as_ref().is_some_and(|o| o.p50.is_none())));
        // Bands that did not pass their test are no bands.
        let mut b = bands();
        b.ships = false;
        let p = run_with(10_000_000, &PlanContext { bands: Some(&b), ..Default::default() });
        assert_eq!(p.outcome.unwrap().evidence, Evidence::FirstEstimate);
    }

    #[test]
    fn with_bands_each_batch_and_the_plan_carry_a_range() {
        let b = bands();
        for rule in [QuantityRule::Share, QuantityRule::Liquidity] {
            let p = run_with(10_000_000, &PlanContext { quantity: rule, within_share: true, bands: Some(&b), ..Default::default() });
            let o = p.outcome.clone().unwrap();
            assert_eq!(o.evidence, Evidence::Market);
            assert!(o.p10.unwrap() < o.p50.unwrap() && o.p50.unwrap() < o.p90.unwrap(), "{o:?}");
            assert_eq!(o.cases, b.cases);
            let c = p.crafts[0].outcome.clone().unwrap();
            assert_eq!((c.p10, c.p90), (o.p10, o.p90), "one batch: the plan's range is its own");
            // The batch's median sits near the counted profit shaded by
            // what past picks fetched (about 4 % under what was counted).
            assert!((c.p50.unwrap() as f64) < p.crafts[0].expected_profit as f64 * 1.1, "{c:?} {}", p.crafts[0].expected_profit);
        }
    }

    #[test]
    fn the_prudent_profile_values_crafts_by_the_worst_cases_too() {
        let b = bands();
        let bold = run_with(10_000_000, &PlanContext { quantity: QuantityRule::Liquidity, within_share: true, bands: Some(&b), risk: Risk::Bold, ..Default::default() });
        let prudent = run_at(950, 20.0, 10_000_000, &PlanContext { quantity: QuantityRule::Liquidity, bands: Some(&b), risk: Risk::Prudent, ..Default::default() });
        let bold_slow = run_at(950, 20.0, 10_000_000, &PlanContext { quantity: QuantityRule::Liquidity, bands: Some(&b), risk: Risk::Bold, ..Default::default() });
        assert_eq!(bold.crafts[0].crafts, 40);
        assert!(prudent.crafts[0].crafts <= bold_slow.crafts[0].crafts, "{} {}", prudent.crafts[0].crafts, bold_slow.crafts[0].crafts);
    }

    /// The demo book with the elixir's units on sale set to `listed`, and a
    /// second elixir (product 4, recipe 12) as good, `listed_4` on sale.
    fn queue_book(listed: u64, listed_4: u64) -> (PriceBook, Vec<Recipe>) {
        use crate::auctions::{MarketSnapshot, SourceKind};
        use crate::fees::FeeSchedule;
        use crate::item::ItemInfo;
        use crate::market::{House, MarketKey, Region};
        let s = MarketSnapshot {
            market: MarketKey::new(Region::Eu, "normal", House::Alliance),
            source: SourceKind::Demo,
            taken_at: 1_000,
            quotes: vec![quote(1, 200, 220, 5_000, Some(300.0)), quote(2, 20, 20, 5_000, Some(500.0)), quote(3, 900, 950, listed, Some(400.0)), quote(4, 900, 950, listed_4, Some(400.0))],
        };
        let items = vec![ItemInfo::named(1, "Demo Herb"), ItemInfo::named(2, "Demo Vial"), ItemInfo::named(3, "Demo Elixir"), ItemInfo::named(4, "Other Elixir")];
        let other = Recipe { spell_id: 12, name: "Other Elixir".into(), product_id: 4, ..elixir_recipe() };
        (PriceBook::new(&s, &items, FeeSchedule::FACTION), vec![elixir_recipe(), other])
    }

    fn run_queue(book: &PriceBook, recipes: &[Recipe], budget: Copper, supply: SupplyRule, tweak: impl Fn(&mut PlannerParams)) -> ProductionPlan {
        let evals = evaluate_all(book, recipes, &recipes.iter().map(|r| r.spell_id).collect(), &CraftingParams::default());
        let mut p = PlannerParams { budget, min_batch_profit: 0, ..Default::default() };
        tweak(&mut p);
        plan_with(book, recipes, &evals, &BTreeMap::new(), &p, &PlanContext { supply, ..Default::default() })
    }

    #[test]
    fn every_batch_says_how_long_it_takes_to_sell_behind_the_units_on_sale() {
        // 180 elixirs on sale, 400 sold a day: the 40 of the share's cap
        // sell in (180 + 40) / 400 = 0.55 days; the plan is the same.
        let p = run(10_000_000, &[], |_| {});
        let t = p.crafts[0].sell_time.unwrap();
        assert_eq!((t.ahead, t.basis, t.held, t.sold_per_day), (180, AheadBasis::Listed, 0, 400.0));
        assert!((t.days - 0.55).abs() < 1e-9, "{t:?}");
        assert_eq!(t.cap, 1_020, "three days of 400 less the 180 ahead sell within the wait");
        assert_eq!(p.supply_rule, SupplyRule::Bound, "the rule in use");
        // What the player holds waits ahead of the batch too.
        let p = run(10_000_000, &[], |p| {
            p.own_supply.insert(3, 30);
            p.min_batch_profit = 0;
        });
        let t = p.crafts[0].sell_time.unwrap();
        assert_eq!((t.held, p.crafts[0].crafts), (30, 10));
        assert!((t.days - (180.0 + 30.0 + 10.0) / 400.0).abs() < 1e-9);
        // One function says the batch's days wherever they are shown, for
        // the whole batch or part of it.
        assert_eq!(t.days_for(p.crafts[0].units), Some(t.days));
        assert_eq!(t.days_for(4.0), Some((180.0 + 30.0 + 4.0) / 400.0));
        assert_eq!(queue_days(210.0, 10.0, 400.0), Some(0.55));
        assert_eq!(queue_days(210.0, 10.0, 0.0), None, "nobody seen buying");
        assert_eq!(queue_days(-5.0, f64::NAN, 100.0), Some(0.0));
    }

    #[test]
    fn a_product_with_a_long_queue_gets_fewer_crafts() {
        // 1 180 elixirs on sale and 400 sold a day: twenty more sell within
        // the three days of the wait in use, not the forty of the share.
        // Shown only, the forty stay.
        let (book, recipes) = queue_book(1_180, 0);
        let recipes = &recipes[..1];
        let shown = run_queue(&book, recipes, 10_000_000, SupplyRule::Shown, |_| {});
        assert_eq!((shown.crafts[0].crafts, shown.crafts[0].limit), (40, Some(QuantityLimit::Share)));
        assert!(shown.crafts[0].sell_time.unwrap().days > 3.0, "the forty would wait over three days");
        let bound = run_queue(&book, recipes, 10_000_000, SupplyRule::Bound, |_| {});
        let c = &bound.crafts[0];
        assert_eq!((c.crafts, c.limit, c.share_cap), (20, Some(QuantityLimit::SupplyAhead), 40));
        let t = c.sell_time.unwrap();
        assert_eq!((t.ahead, t.cap), (1_180, 20));
        assert!((t.days - SUPPLY_WAIT_DAYS).abs() < 1e-9, "the last one sells at the end of the wait");
        // The price falls with the share of the sales, not with the queue:
        // the twenty earn as the first twenty of the forty do.
        let first_twenty: Copper = run_queue(&book, recipes, 10_000_000, SupplyRule::Shown, |p| p.max_crafts_per_recipe = 20).crafts[0].expected_profit;
        assert!(c.expected_profit >= first_twenty, "{} {first_twenty}", c.expected_profit);
        // Over three days' sales already on sale: not even one; said why.
        let (book, recipes) = queue_book(1_250, 0);
        let p = run_queue(&book, &recipes[..1], 10_000_000, SupplyRule::Bound, |_| {});
        assert!(p.crafts.is_empty());
        assert_eq!(p.behind, vec!["Demo Elixir".to_string()]);
        assert!(p.notes.iter().any(|n| n.contains("1250 already on sale ahead and 400 sold a day")), "{:?}", p.notes);
        // Without a wait of its own, the horizon is the wait: over four
        // days the share binds again (at the most a recipe may have).
        let p = run_queue(&book, &recipes[..1], 10_000_000, SupplyRule::Bound, |p| {
            p.wait_days = None;
            p.horizon_days = 4.0;
        });
        assert_eq!((p.crafts[0].crafts, p.crafts[0].limit), (50, Some(QuantityLimit::Max)));
        // A wait of one day: behind 380, the twenty that sell within it;
        // behind 450, none. The share stays a day's (40).
        let (book, recipes) = queue_book(380, 0);
        let p = run_queue(&book, &recipes[..1], 10_000_000, SupplyRule::Bound, |p| p.wait_days = Some(1.0));
        assert_eq!((p.crafts[0].crafts, p.crafts[0].limit, p.crafts[0].share_cap), (20, Some(QuantityLimit::SupplyAhead), 40));
        assert!((p.crafts[0].sell_time.unwrap().days - 1.0).abs() < 1e-9);
        let (book, recipes) = queue_book(450, 0);
        assert!(run_queue(&book, &recipes[..1], 10_000_000, SupplyRule::Bound, |p| p.wait_days = Some(1.0)).crafts.is_empty());
        // A wait of two days: 800 − 450 sell within it, the share's 40 bind.
        let p = run_queue(&book, &recipes[..1], 10_000_000, SupplyRule::Bound, |p| p.wait_days = Some(2.0));
        assert_eq!((p.crafts[0].crafts, p.crafts[0].limit, p.crafts[0].sell_time.unwrap().cap), (40, Some(QuantityLimit::Share), 350));
    }

    #[test]
    fn at_equal_return_the_sooner_sold_comes_first() {
        // Two elixirs as good, one behind 50 units, the other behind 300;
        // gold for about fifty crafts. Ranked by return alone the slower
        // one (listed first) gets as many; by return a day the quicker
        // one fills its share first.
        let (book, recipes) = queue_book(300, 50);
        let crafts = |p: &ProductionPlan, spell: u32| p.crafts.iter().find(|c| c.spell_id == spell).map_or(0, |c| c.crafts);
        let bound = run_queue(&book, &recipes, 31_000, SupplyRule::Bound, |_| {});
        let ranked = run_queue(&book, &recipes, 31_000, SupplyRule::Ranked, |_| {});
        assert!(crafts(&bound, 11) >= crafts(&bound, 12), "{:?}", bound.crafts);
        assert_eq!(crafts(&ranked, 12), 40, "{:?}", ranked.crafts);
        assert!(crafts(&ranked, 11) < crafts(&bound, 11));
        assert_eq!(crafts(&ranked, 11) + crafts(&ranked, 12), crafts(&bound, 11) + crafts(&bound, 12), "the same gold, spent sooner");
        // An hour is the floor: two products that both sell within it rank
        // by return alone.
        let (book, recipes) = queue_book(0, 1);
        let ranked = run_queue(&book, &recipes, 31_000, SupplyRule::Ranked, |p| p.max_market_share = 0.01);
        assert_eq!((crafts(&ranked, 11), crafts(&ranked, 12)), (4, 4));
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
