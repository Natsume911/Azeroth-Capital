//! Crafting economics: the profit of one craft of each recipe in a market.
//!
//! One valuation, written once here and once in the addon
//! (`C.Worth`, Crafting.lua; the shared cases are in `fixtures/parity.lua`):
//! a crafted unit is worth the better of what it nets at auction (today's
//! price after the cut, less the deposits expected to be lost on listings
//! that expire) and what a merchant pays for it; a craft's profit is that
//! times the yield, less its reagents, each at the cheaper of its auction
//! price and a merchant's, at what it is made of when the crafter makes it
//! for less ([`make_pays`], [`Makers`]), or, for the units already held, at
//! what selling them would net. Every page that shows a craft's profit
//! reads it.
//!
//! A piece of gear has a third outlet: disenchanting it, for a character
//! whose Enchanting reaches it ([`craft_value_with`], [`DisenchantOffer`];
//! `C.Worth` with `de` in the addon, the shared cases are
//! `fixtures/parity.lua`'s `craft_de`). The product goes to one outlet, the
//! one worth the most, and is never counted in two.

use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};

use crate::fees::AuctionDuration;
use crate::pricing::{PriceBook, PriceSource};
use crate::recipe::{Reagent, Recipe};
use crate::money::Copper;
use crate::ItemId;

/// Where a crafted unit fetches the most.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Outlet {
    /// At auction, after the cut and the deposits expected to be lost.
    #[default]
    Auction,
    /// A merchant pays more (or the same, at once and for sure).
    Merchant,
    /// Nobody buys it: no merchant price, and the house is known not to.
    None,
    /// Disenchanted, its results sold: worth more than selling it.
    Disenchant,
}

impl Outlet {
    pub fn as_str(self) -> &'static str {
        match self {
            Outlet::Auction => "auction",
            Outlet::Merchant => "merchant",
            Outlet::None => "none",
            Outlet::Disenchant => "disenchant",
        }
    }
}

/// The profession tools of the game (game facts): made or bought once,
/// kept in the bags, never used up, and asked for by later recipes; never
/// disenchanted. The addon's list is `C.TOOLS` (Crafting.lua).
pub const TOOLS: [ItemId; 11] = [6218, 6339, 11130, 11145, 16207, 6219, 10498, 9149, 5956, 2901, 7005];

/// Disenchanting a craft's product: what one unit gives on average, net of
/// the cut (the estimate from the game's rules and the player's own
/// disenchants of its band, [`crate::disenchant::expected_with_observed`]),
/// how many items the results' sales allow a day
/// ([`crate::disenchant::results_cap`]) and who disenchants it.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct DisenchantOffer {
    pub unit: Copper,
    pub cap: u64,
    /// The character with the Enchanting it needs (a name).
    #[serde(default)]
    pub by: Option<String>,
    /// The player's own disenchants of its band counted in the value
    /// (`None`: only the estimate from the game's rules).
    #[serde(default)]
    pub observed: Option<u32>,
    /// The Enchanting skill it needs.
    #[serde(default)]
    pub skill: u32,
}

/// How a reagent's units are counted.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ReagentBasis {
    /// Bought at auction.
    Auction,
    /// Bought from a merchant.
    Merchant,
    /// Made by the crafter, for less than buying it ([`make_pays`]).
    Craft,
    /// Already held: at what selling them would net.
    Held,
}

impl ReagentBasis {
    pub fn as_str(self) -> &'static str {
        match self {
            ReagentBasis::Auction => "auction",
            ReagentBasis::Merchant => "merchant",
            ReagentBasis::Craft => "craft",
            ReagentBasis::Held => "held",
        }
    }
}

/// The product of a craft, as the valuation sees it.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct ProductPrice {
    /// Today's price of a unit at auction, before the cut.
    pub ask: Option<Copper>,
    /// Units the house sells a day: a product known to sell none is not
    /// counted at auction.
    pub sold_per_day: Option<f64>,
    /// The house's cut, in basis points (500 = 5 %).
    pub cut_bps: u32,
    /// Deposits expected to be lost listing one craft's output.
    pub deposits_lost: Copper,
    /// What a merchant pays for a unit.
    pub merchant: Option<Copper>,
    /// Units one craft makes (an average for a random yield).
    pub yield_: f64,
}

/// One reagent of a craft, as the valuation sees it.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct ReagentPrice {
    pub quantity: u64,
    /// What a unit costs at auction.
    pub ask: Option<Copper>,
    /// What a merchant sells a unit for.
    pub buy: Option<Copper>,
    /// What a merchant pays for a unit.
    pub sell: Option<Copper>,
    /// Units already held (counted first, at what selling them would net).
    pub held: u64,
    /// What making a unit costs the crafter, when it can.
    pub make: Option<Copper>,
}

/// How much less than buying it making a reagent must cost, in percent:
/// each unit saved asks for a craft more. The addon's `C.MAKE`.
pub const MAKE_GAIN: Copper = 5;

/// Whether a reagent is made rather than bought: making it costs
/// [`MAKE_GAIN`] percent less at least, or nobody sells it (`buy` none).
/// The addon's `C.MakePays`.
pub fn make_pays(make: Copper, buy: Option<Copper>) -> bool {
    make > 0 && buy.map_or(true, |b| make.saturating_mul(100) <= b.saturating_mul(100 - MAKE_GAIN))
}

/// What one reagent costs the craft.
#[derive(Clone, Debug, PartialEq)]
pub struct ReagentValue {
    /// The cheaper of the auction's and a merchant's price, or what making
    /// one costs, for the units not held, and where they come from.
    pub unit: Option<Copper>,
    pub bought_at: Option<ReagentBasis>,
    /// Units counted as held, and what one nets sold.
    pub held: u64,
    pub held_unit: Option<Copper>,
    pub total: Option<Copper>,
    /// `Held` when every unit is held, else where the others come from.
    pub basis: Option<ReagentBasis>,
}

/// One craft valued: what its output fetches at auction and from a
/// merchant, the better one, its reagents and the profit (each `None`
/// when a price it needs is unknown).
#[derive(Clone, Debug, PartialEq)]
pub struct CraftValue {
    pub auction: Option<Copper>,
    pub merchant: Option<Copper>,
    /// What the output gives disenchanted, net, on average (`None`: no such
    /// outlet).
    pub disenchant: Option<Copper>,
    pub revenue: Option<Copper>,
    pub outlet: Option<Outlet>,
    pub cost: Option<Copper>,
    pub profit: Option<Copper>,
    pub reagents: Vec<ReagentValue>,
}

/// What `gross` nets after a cut of `cut_bps`: the cut is rounded down,
/// as [`crate::fees::FeeSchedule::net_of_cut`] takes it.
pub fn net_of_cut(gross: Copper, cut_bps: u32) -> Copper {
    gross - crate::money::apply_bps(gross.max(0), cut_bps)
}

/// The one valuation of a craft (`C.Worth` in the addon; the shared cases
/// are `fixtures/parity.lua`'s `craft`):
///
/// * at auction: a unit's price after the cut, times the yield (rounded),
///   less the deposits expected to be lost; not counted when the house is
///   known to sell none of it;
/// * from a merchant: what it pays for a unit times the yield (rounded);
/// * the better of the two (a merchant on a tie: it pays at once);
/// * each reagent's held units at what selling one would net (the better
///   of its auction price after the cut and a merchant's, never more than
///   buying it back costs), the rest at the cheaper of its auction price
///   and a merchant's, or at what making them costs when that is less
///   ([`make_pays`]).
pub fn craft_value(product: &ProductPrice, reagents: &[ReagentPrice]) -> CraftValue {
    craft_value_with(product, reagents, None)
}

/// [`craft_value`] with disenchanting as a third outlet (`C.Worth` with
/// `de` in the addon; the shared cases are `fixtures/parity.lua`'s
/// `craft_de.outlet`): `disenchant` is what one unit gives disenchanted,
/// net, on average; the output's worth it is that times the yield
/// (rounded). It is the outlet only when it gives strictly more than
/// selling (a tie sells: no cast to make), and only where selling is known:
/// with an auction price, or at a house known to sell none (no price at a
/// house that may sell it leaves the sale the better-known outlet, as
/// [`crate::disenchant::disenchant_value`] never guesses). One outlet: the
/// revenue and the profit count that one alone.
pub fn craft_value_with(product: &ProductPrice, reagents: &[ReagentPrice], disenchant: Option<Copper>) -> CraftValue {
    let y = if product.yield_.is_finite() && product.yield_ > 0.0 { product.yield_ } else { 1.0 };
    let sells = product.sold_per_day.map_or(true, |s| !(s.is_finite() && s <= 0.0));
    let auction = product
        .ask
        .filter(|a| *a > 0 && sells)
        .map(|a| (net_of_cut(a, product.cut_bps) as f64 * y).round() as Copper - product.deposits_lost.max(0));
    let merchant = product.merchant.filter(|m| *m > 0).map(|m| (m as f64 * y).round() as Copper);
    let (revenue, outlet) = match (auction, merchant) {
        (Some(a), Some(m)) if m >= a => (Some(m), Some(Outlet::Merchant)),
        (Some(a), _) => (Some(a), Some(Outlet::Auction)),
        (None, Some(m)) => (Some(m), Some(Outlet::Merchant)),
        (None, None) if !sells => (Some(0), Some(Outlet::None)),
        (None, None) => (None, None),
    };
    let disenchant = disenchant.filter(|d| *d > 0).map(|d| (d as f64 * y).round() as Copper);
    let (revenue, outlet) = match disenchant {
        Some(d) if (auction.is_some() || !sells) && revenue.map_or(true, |r| d > r) => (Some(d), Some(Outlet::Disenchant)),
        _ => (revenue, outlet),
    };
    let mut cost: Option<Copper> = Some(0);
    let mut lines = Vec::with_capacity(reagents.len());
    for r in reagents {
        let ask = r.ask.filter(|v| *v > 0);
        let buy = r.buy.filter(|v| *v > 0);
        let (unit, bought_at) = match (ask, buy) {
            (Some(a), Some(b)) if b <= a => (Some(b), Some(ReagentBasis::Merchant)),
            (Some(a), _) => (Some(a), Some(ReagentBasis::Auction)),
            (None, Some(b)) => (Some(b), Some(ReagentBasis::Merchant)),
            (None, None) => (None, None),
        };
        let (unit, bought_at) = match r.make.filter(|m| make_pays(*m, unit)) {
            Some(m) => (Some(m), Some(ReagentBasis::Craft)),
            None => (unit, bought_at),
        };
        let resale = match (ask.map(|a| net_of_cut(a, product.cut_bps)), r.sell.filter(|v| *v > 0)) {
            (Some(a), Some(s)) => Some(a.max(s)),
            (a, s) => a.or(s),
        };
        let held_unit = match (resale, unit) {
            (Some(v), Some(u)) => Some(v.min(u)),
            (v, u) => v.or(u),
        };
        let held = r.held.min(r.quantity);
        let rest = r.quantity - held;
        let total = match (held, rest) {
            (0, 0) => Some(0),
            (0, _) => unit.map(|u| u.saturating_mul(rest as Copper)),
            (_, 0) => held_unit.map(|v| v.saturating_mul(held as Copper)),
            _ => match (held_unit, unit) {
                (Some(v), Some(u)) => Some(v.saturating_mul(held as Copper).saturating_add(u.saturating_mul(rest as Copper))),
                _ => None,
            },
        };
        cost = match (cost, total) {
            (Some(c), Some(t)) => Some(c.saturating_add(t)),
            _ => None,
        };
        let basis = if held > 0 && rest == 0 { Some(ReagentBasis::Held) } else { bought_at };
        lines.push(ReagentValue { unit, bought_at, held, held_unit, total, basis });
    }
    let profit = match (revenue, cost) {
        (Some(r), Some(c)) => Some(r - c),
        _ => None,
    };
    CraftValue { auction, merchant, disenchant, revenue, outlet, cost, profit, reagents: lines }
}

/// The profit a craft is shown with ([`shown_profit`]).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Shown {
    pub profit: Copper,
    /// It counts the product halfway between today's price and its usual
    /// one, which is lower ([`counted_unit`]).
    pub usual: bool,
    /// It pays at today's price only: halfway to the usual one it does not.
    pub only_today: bool,
}

/// The price a product is counted at when today's is over its usual one:
/// halfway. Measured on the craft products of 36 houses (14 to 30 December
/// 2026, items that sell at least five a day, today 3 to 50 % over the
/// median of the week before, 29,500 cases): what the next one, two and
/// three days asked was 1.00, 0.99 and 1.00 of the halfway price in the
/// middle case, 0.94, 0.93 and 0.94 of today's and 1.07 of the usual one;
/// the mean error 15, 16 and 17 % against 17, 19 and 19 of today's and 18,
/// 18 and 19 of the usual one. It holds on each half of the houses and for
/// gaps of 3 to 6, 6 to 12, 12 to 20 and 20 to 50 %. Under the usual price,
/// today's stays (1.00 the next day).
pub fn counted_unit(today: Copper, usual: Copper) -> Copper {
    if usual > 0 && usual < today {
        usual + (today - usual) / 2
    } else {
        today
    }
}

/// What a craft's profit is shown as: the product halfway between today's
/// price and the usual one (`usual`) when that is lower ([`counted_unit`]),
/// since a price over the usual one has come down by about half by the time
/// the units sell. Only the figure and the order read it: whether a craft is
/// made is weighed at today's price (`value`, [`craft_value_with`] at
/// `product`), so one that would not pay halfway keeps today's profit and
/// says so. (Same days and houses, the crafts valued whole: those that pay
/// halfway and not at the usual price, 4,100 cases, earned something 71 % of
/// the time, a middle 9 % of their cost where halfway says 7; those that pay
/// at today's price only 46 %, a middle 2 % lost.) The addon's `G.Shown`;
/// the shared cases are `fixtures/parity.lua`'s `craft_shown`. `None` where
/// the profit is unknown.
pub fn shown_profit(product: &ProductPrice, disenchant: Option<Copper>, usual: Option<Copper>, value: &CraftValue) -> Option<Shown> {
    let today = value.profit?;
    let low = match (product.ask, usual) {
        (Some(ask), Some(u)) if u > 0 && u < ask => craft_value_with(&ProductPrice { ask: Some(counted_unit(ask, u)), ..product.clone() }, &[], disenchant).revenue.map(|r| r - value.cost.unwrap_or(0)),
        _ => None,
    };
    Some(shown_of(today, low))
}

/// [`shown_profit`] from the two profits: at today's price and, when the
/// usual one is lower, halfway to it.
pub(crate) fn shown_of(today: Copper, halfway: Option<Copper>) -> Shown {
    match halfway.filter(|h| *h < today) {
        Some(h) if h > 0 => Shown { profit: h, usual: true, only_today: false },
        Some(_) if today > 0 => Shown { profit: today, usual: false, only_today: true },
        _ => Shown { profit: today, ..Default::default() },
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct CraftingParams {
    /// Listing duration assumed for the product (affects the deposit).
    pub duration: AuctionDuration,
    /// Share of the estimated daily volume we can realistically capture,
    /// used for the "profit per day" potential. 0.10 = 10 %.
    pub market_share: f64,
}

impl Default for CraftingParams {
    fn default() -> Self {
        CraftingParams { duration: AuctionDuration::Long, market_share: 0.10 }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ReagentLine {
    pub item_id: ItemId,
    pub name: String,
    pub quantity: u32,
    /// Acquisition cost per unit; `None` when the reagent cannot be priced.
    pub unit_cost: Option<Copper>,
    pub total_cost: Option<Copper>,
    pub source: Option<PriceSource>,
    /// An essence bought by way of the other essence of its tier, split or
    /// combined, when that costs less ([`crate::disenchant::essence_buy_here`]):
    /// the cost above is what that purchase counts for.
    #[serde(default)]
    pub convert: Option<crate::disenchant::EssenceBuy>,
    /// Made by the crafter first, for less than buying it: the cost above
    /// is what it is made of.
    #[serde(default)]
    pub make: Option<MadeHere>,
}

/// How a reagent is made by the crafter of the recipe that takes it.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct MadeHere {
    pub spell_id: u32,
    pub name: String,
    /// Units one craft of it makes, and the crafts one of the recipe asks.
    pub yields: u32,
    pub crafts: u32,
    /// What those crafts take.
    pub reagents: Vec<Reagent>,
    /// What buying the reagent would cost instead (`None`: not on sale).
    pub buy_cost: Option<Copper>,
}

/// A recipe a reagent is made with.
#[derive(Clone, Debug, PartialEq)]
pub struct Maker {
    pub recipe: Recipe,
    /// What one craft takes, and the units it makes (never left to chance).
    pub reagents: Vec<Reagent>,
    pub yields: u32,
}

/// The recipes the player's characters can make a reagent with (the
/// addon's `C.Makers`): known, on no cooldown, giving the same units every
/// time. A reagent is made only by the character that crafts the recipe
/// taking it; where nobody knows that recipe yet, by one that has its
/// profession.
#[derive(Clone, Debug, Default)]
pub struct Makers {
    by_product: HashMap<ItemId, Vec<Maker>>,
    /// What each character knows, and the professions of it.
    crafters: Vec<(HashSet<u32>, HashSet<String>)>,
}

impl Makers {
    /// From the recipes offered (what the player never wants left out of
    /// them) and what each character knows.
    pub fn new<'a>(recipes: impl IntoIterator<Item = &'a Recipe> + Clone, crafters: impl IntoIterator<Item = HashSet<u32>>) -> Makers {
        Makers::named(recipes, crafters, str::to_string)
    }

    /// [`Makers::new`] where a profession goes by several names (the game
    /// client's language, the catalogue's): `key` is the same for all of one.
    pub fn named<'a>(recipes: impl IntoIterator<Item = &'a Recipe> + Clone, crafters: impl IntoIterator<Item = HashSet<u32>>, key: impl Fn(&str) -> String) -> Makers {
        let mut names: HashMap<&str, String> = HashMap::new();
        for r in recipes.clone() {
            names.entry(r.profession.as_str()).or_insert_with(|| key(&r.profession));
        }
        let crafters: Vec<(HashSet<u32>, HashSet<String>)> = crafters
            .into_iter()
            .filter(|k| !k.is_empty())
            .map(|k| {
                let has: HashSet<&String> = recipes.clone().into_iter().filter(|r| r.is_known_by(&k)).map(|r| &names[r.profession.as_str()]).collect();
                let has = names.iter().filter(|(_, key)| has.contains(key)).map(|(name, _)| name.to_string()).collect();
                (k, has)
            })
            .collect();
        let mut by_product: HashMap<ItemId, Vec<Maker>> = HashMap::new();
        for r in recipes.into_iter().filter(|r| !r.has_cooldown() && r.yield_max.max(1) <= r.yield_min.max(1) && crafters.iter().any(|(k, _)| r.is_known_by(k))) {
            let reagents = r.normalized_reagents();
            if reagents.is_empty() || reagents.iter().any(|g| g.item_id == r.product_id) {
                continue;
            }
            by_product.entry(r.product_id).or_default().push(Maker { recipe: r.clone(), reagents, yields: r.yield_min.max(1) });
        }
        for list in by_product.values_mut() {
            list.sort_by_key(|m| m.recipe.spell_id);
        }
        Makers { by_product, crafters }
    }

    /// The recipes the crafter of `recipe` can make its reagent `item`
    /// with (none that asks for the recipe's own product).
    pub fn of(&self, recipe: &Recipe, item: ItemId) -> Vec<&Maker> {
        let Some(list) = self.by_product.get(&item) else { return Vec::new() };
        let known = self.crafters.iter().any(|(k, _)| recipe.is_known_by(k));
        list.iter()
            .filter(|m| m.recipe.spell_id != recipe.spell_id && m.reagents.iter().all(|g| g.item_id != recipe.product_id))
            .filter(|m| self.crafters.iter().any(|(k, has)| m.recipe.is_known_by(k) && if known { recipe.is_known_by(k) } else { has.contains(&recipe.profession) }))
            .collect()
    }

    /// The cheapest way to make `quantity` units of `item` for `recipe` with
    /// everything bought: what they cost, how, and the kind of its prices.
    pub(crate) fn cheapest(&self, book: &PriceBook, recipe: &Recipe, item: ItemId, quantity: u32) -> Option<(crate::pricing::Acquisition, MadeHere)> {
        let mut best: Option<(crate::pricing::Acquisition, MadeHere)> = None;
        for m in self.of(recipe, item) {
            let crafts = quantity.div_ceil(m.yields);
            let mut total: Copper = 0;
            let mut source = PriceSource::Vendor;
            let mut reagents = Vec::with_capacity(m.reagents.len());
            let all = m.reagents.iter().all(|g| {
                let n = g.quantity.saturating_mul(crafts);
                let Some(a) = book.acquire(g.item_id, u64::from(n)) else { return false };
                total = total.saturating_add(a.total);
                source = match (source, a.source) {
                    (PriceSource::Estimate, _) | (_, PriceSource::Estimate) => PriceSource::Estimate,
                    (PriceSource::OrderBook, _) | (_, PriceSource::OrderBook) => PriceSource::OrderBook,
                    _ => PriceSource::Vendor,
                };
                reagents.push(Reagent { item_id: g.item_id, quantity: n });
                true
            });
            if !all || total <= 0 {
                continue;
            }
            let units = Copper::from(crafts.saturating_mul(m.yields).max(1));
            let unit = (total + units - 1) / units;
            if best.as_ref().map_or(true, |b| unit < b.0.unit) {
                let made = MadeHere { spell_id: m.recipe.spell_id, name: m.recipe.name.clone(), yields: m.yields, crafts, reagents, buy_cost: None };
                best = Some((crate::pricing::Acquisition { total: unit.saturating_mul(Copper::from(quantity)), unit, source }, made));
            }
        }
        best
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case", tag = "kind", content = "item")]
pub enum CraftWarning {
    /// A reagent has no price: the evaluation is incomplete.
    MissingReagentPrice(ItemId),
    /// The product has no estimated daily volume.
    NoVolumeData,
    /// The product sells less than once a day.
    Illiquid,
    /// Limited by a cooldown: one craft per cooldown period.
    Cooldown,
    /// Random yield: profit is an average.
    RandomYield,
    /// Price based on aggregated statistics, not exact order book depth.
    EstimatedPrices,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct CraftEvaluation {
    pub spell_id: u32,
    pub name: String,
    pub profession: String,
    pub product_id: ItemId,
    pub product_name: String,
    pub expected_yield: f64,
    pub reagents: Vec<ReagentLine>,
    /// True when every reagent could be priced.
    pub complete: bool,
    /// Total acquisition cost of the reagents for one craft.
    pub cost: Copper,
    /// Gross sale price per produced unit.
    pub sale_unit: Copper,
    /// Expected deposit lost per craft (auctions that expire).
    pub expected_deposit_loss: Copper,
    /// What we receive for one craft's output at auction, after cut and
    /// expected deposit loss.
    pub revenue_net: Copper,
    /// What a merchant pays for one craft's output (`None`: merchants do
    /// not buy it).
    #[serde(default)]
    pub merchant_net: Option<Copper>,
    /// Where the output fetches the most ([`craft_value`]): the profit
    /// counts that.
    #[serde(default)]
    pub outlet: Outlet,
    /// What one craft's output gives disenchanted, net, on average, when a
    /// character can disenchant it ([`craft_value_with`]); and the offer it
    /// comes from (who, the results' cap, observed or estimated).
    #[serde(default)]
    pub disenchant_net: Option<Copper>,
    #[serde(default)]
    pub disenchant: Option<DisenchantOffer>,
    /// The best of `revenue_net`, `merchant_net` and `disenchant_net`, less
    /// `cost`, with the product halfway between today's price and its usual
    /// one when that is lower ([`shown_profit`]): the figure shown.
    pub profit: Copper,
    /// The same at today's price: what says whether the craft pays.
    #[serde(default)]
    pub today_profit: Copper,
    /// The product's usual price, when it is under today's and `profit`
    /// counts it or the craft pays at today's price only.
    #[serde(default)]
    pub usual_unit: Option<Copper>,
    /// The price `profit` counts the product at, when it is not today's.
    #[serde(default)]
    pub counted_unit: Option<Copper>,
    /// It pays at today's price only (`profit` is then today's).
    #[serde(default)]
    pub only_today: bool,
    /// `profit / cost`.
    pub margin: f64,
    pub sold_per_day: Option<f64>,
    pub sell_through: f64,
    /// Expected profit per day at the configured market share (none, 0,
    /// for a craft that pays at today's price only); `None` without volume
    /// data.
    pub daily_potential: Option<Copper>,
    pub known: bool,
    pub warnings: Vec<CraftWarning>,
}

impl CraftEvaluation {
    /// What the output brings at auction as `profit` counts it
    /// ([`shown_profit`]).
    pub fn shown_takings(&self) -> Copper {
        if self.complete && self.outlet == Outlet::Auction && !self.only_today && self.usual_unit.is_some() {
            self.profit + self.cost
        } else {
            self.revenue_net
        }
    }

    /// The profit of one craft sold at auction, whatever a merchant pays:
    /// what the production plan, which lists its products, weighs.
    pub fn auction_profit(&self) -> Copper {
        if self.complete {
            self.revenue_net - self.cost
        } else {
            0
        }
    }

    /// Whether the output goes to be disenchanted (its one outlet).
    pub fn to_disenchant(&self) -> bool {
        self.outlet == Outlet::Disenchant && self.disenchant_net.is_some()
    }

    /// What one craft's output brings the production plan: disenchanted
    /// when that is its outlet, else at auction (the plan lists its
    /// products there).
    pub fn plan_revenue(&self) -> Copper {
        match self.disenchant_net {
            Some(d) if self.to_disenchant() => d,
            _ => self.revenue_net,
        }
    }

    /// The profit of one craft as the plan weighs it ([`Self::plan_revenue`]).
    pub fn plan_profit(&self) -> Copper {
        if self.complete {
            self.plan_revenue() - self.cost
        } else {
            0
        }
    }
}

/// Evaluates one craft of each recipe. Recipes whose product has no market
/// quote are skipped (we cannot price the output). Results are sorted by
/// daily potential, then profit; those that pay at today's price only come
/// after the others that pay.
pub fn evaluate_all(
    book: &PriceBook,
    recipes: &[Recipe],
    known: &HashSet<u32>,
    params: &CraftingParams,
) -> Vec<CraftEvaluation> {
    evaluate_all_with(book, recipes, known, params, None, |_| None)
}

/// [`evaluate_all`] with the reagents the characters can make (`makers`),
/// and disenchanting offered for the products `disenchant` says (a piece
/// of gear a character can disenchant).
pub fn evaluate_all_with(
    book: &PriceBook,
    recipes: &[Recipe],
    known: &HashSet<u32>,
    params: &CraftingParams,
    makers: Option<&Makers>,
    disenchant: impl Fn(&Recipe) -> Option<DisenchantOffer>,
) -> Vec<CraftEvaluation> {
    let mut out: Vec<CraftEvaluation> = recipes
        .iter()
        .filter_map(|r| evaluate_with(book, r, known.contains(&r.spell_id) || r.is_known_by(known), params, makers, disenchant(r).as_ref()))
        .collect();
    out.sort_by(|a, b| {
        b.complete
            .cmp(&a.complete)
            .then_with(|| b.daily_potential.unwrap_or(Copper::MIN).cmp(&a.daily_potential.unwrap_or(Copper::MIN)))
            .then_with(|| b.profit.cmp(&a.profit))
            .then_with(|| a.spell_id.cmp(&b.spell_id))
    });
    out
}

pub fn evaluate(book: &PriceBook, recipe: &Recipe, known: bool, params: &CraftingParams) -> Option<CraftEvaluation> {
    evaluate_with(book, recipe, known, params, None, None)
}

/// [`evaluate`] with the reagents the characters can make for less than
/// they cost (`makers`), and disenchanting the product offered (`offer`: what a
/// unit gives disenchanted, the items the results' sales allow a day, who
/// disenchants it): the third outlet of [`craft_value_with`]. A recipe on
/// that outlet has its daily potential from the results' cap, not from the
/// product's sales.
pub fn evaluate_with(book: &PriceBook, recipe: &Recipe, known: bool, params: &CraftingParams, makers: Option<&Makers>, offer: Option<&DisenchantOffer>) -> Option<CraftEvaluation> {
    let offer = offer.filter(|o| o.unit > 0 && o.cap > 0);
    // A recipe with no materials is one the source read badly: its whole
    // price would pass for profit.
    if recipe.normalized_reagents().is_empty() {
        return None;
    }
    // Today's price held to the usual ceiling: the craft rule
    // ([`PriceBook::craft_sale_price`] says why).
    let sale_unit = book.craft_sale_price(recipe.product_id)?;
    let mut warnings = Vec::new();
    let mut reagents = Vec::new();
    let mut cost: Copper = 0;
    let mut complete = true;

    for r in recipe.normalized_reagents() {
        // Fewer units on sale than one craft needs (owned ones may cover
        // it): priced at the market value, as an estimate, rather than
        // leaving the recipe out.
        let direct = book.acquire(r.item_id, r.quantity as u64);
        let mut buyable = direct.is_some();
        let mut acq = direct.or_else(|| {
            let q = book.quote(r.item_id).filter(|q| q.market_value > 0)?;
            let total = q.market_value.saturating_mul(r.quantity as Copper);
            Some(crate::pricing::Acquisition { total, unit: q.market_value, source: PriceSource::Estimate })
        });
        // An essence: the other one of its tier split or combined, when
        // that costs less (and is on sale).
        let mut convert = acq.as_ref().and_then(|a| crate::disenchant::essence_buy_here(book, r.item_id, r.quantity as u64, Some(a.total)));
        if let Some(c) = &convert {
            let source = book.acquire(c.item_id, c.units).map_or(PriceSource::Estimate, |a| a.source);
            acq = Some(crate::pricing::Acquisition { total: c.worth, unit: (c.worth as f64 / f64::from(r.quantity.max(1))).round() as Copper, source });
            buyable = true;
        }
        // One the crafter makes for less, or that nobody sells (a few on
        // sale, less than a craft takes, are compared at the estimate).
        let some = book.quote(r.item_id).is_some_and(|q| q.quantity > 0);
        let buy_cost = acq.as_ref().filter(|_| buyable || some).map(|a| a.total);
        let make = makers.and_then(|m| m.cheapest(book, recipe, r.item_id, r.quantity)).filter(|(a, _)| make_pays(a.total, buy_cost)).map(|(a, m)| {
            acq = Some(a);
            convert = None;
            MadeHere { buy_cost, ..m }
        });
        if acq.is_none() {
            complete = false;
            warnings.push(CraftWarning::MissingReagentPrice(r.item_id));
        }
        if let Some(a) = &acq {
            cost = cost.saturating_add(a.total);
            if a.source == PriceSource::Estimate && !warnings.contains(&CraftWarning::EstimatedPrices) {
                warnings.push(CraftWarning::EstimatedPrices);
            }
        }
        reagents.push(ReagentLine {
            item_id: r.item_id,
            name: book.name(r.item_id),
            quantity: r.quantity,
            unit_cost: acq.as_ref().map(|a| a.unit),
            total_cost: acq.as_ref().map(|a| a.total),
            source: acq.map(|a| a.source),
            convert,
            make,
        });
    }
    if reagents.is_empty() {
        return None;
    }

    let expected_yield = recipe.expected_yield();
    if recipe.yield_max > recipe.yield_min {
        warnings.push(CraftWarning::RandomYield);
    }
    if recipe.has_cooldown() {
        warnings.push(CraftWarning::Cooldown);
    }

    let made = expected_yield.round().max(1.0) as u64;
    let sell_through = book.sell_through(recipe.product_id, made);
    let vendor_sell = book.item(recipe.product_id).and_then(|i| i.vendor_sell).filter(|v| *v > 0);
    let deposit_loss = book.fees.expected_deposit_loss(
        vendor_sell,
        made,
        params.duration,
        sell_through,
    );
    // The one valuation. Each reagent comes in as the whole quantity's
    // cost (an order book walked is no single unit price); nothing is
    // held at the market's scale.
    let product = ProductPrice {
        ask: Some(sale_unit),
        sold_per_day: book.sold_per_day(recipe.product_id),
        cut_bps: book.fees.cut_bps,
        deposits_lost: deposit_loss,
        merchant: vendor_sell,
        yield_: expected_yield,
    };
    let value = craft_value_with(
        &product,
        &reagents
            .iter()
            .map(|r| {
                let (made, vendor) = (r.make.is_some(), r.source == Some(PriceSource::Vendor));
                ReagentPrice {
                    quantity: 1,
                    ask: r.total_cost.filter(|_| !made && !vendor),
                    buy: r.total_cost.filter(|_| !made && vendor),
                    make: r.total_cost.filter(|_| made),
                    ..Default::default()
                }
            })
            .collect::<Vec<_>>(),
        offer.map(|o| o.unit),
    );
    // At auction whatever the sales (the plan's own allocation counts it).
    let revenue_net = (net_of_cut(sale_unit, book.fees.cut_bps) as f64 * expected_yield).round() as Copper - deposit_loss;
    let merchant_net = value.merchant;
    let outlet = value.outlet.unwrap_or_default();
    let disenchant_net = value.disenchant.filter(|_| offer.is_some());
    // The figure shown counts the product halfway to its usual price when
    // that is lower; whether the craft pays is weighed at today's.
    let today_profit = value.revenue.unwrap_or(revenue_net) - cost;
    let usual = book.level_price(recipe.product_id).filter(|u| *u < sale_unit);
    let shown = shown_profit(&product, offer.map(|o| o.unit), usual, &value).unwrap_or(Shown { profit: today_profit, ..Default::default() });
    let profit = shown.profit;
    let margin = if cost > 0 { profit as f64 / cost as f64 } else { 0.0 };

    let sold_per_day = book.sold_per_day(recipe.product_id);
    // Disenchanted, the units a day are the items the results' sales allow.
    let to_disenchant = outlet == Outlet::Disenchant;
    let daily_potential = match (offer.filter(|_| to_disenchant), sold_per_day) {
        (Some(o), _) => {
            let mut crafts_per_day = o.cap as f64 / expected_yield.max(1e-9);
            if recipe.has_cooldown() {
                let per_day = recipe.cooldown().map(|c| crate::DAY as f64 / c as f64).unwrap_or(1.0);
                crafts_per_day = crafts_per_day.min(per_day);
            }
            Some((profit as f64 * crafts_per_day).round() as Copper)
        }
        (None, None) => {
            warnings.push(CraftWarning::NoVolumeData);
            None
        }
        (None, Some(sold)) => {
            if sold < 1.0 {
                warnings.push(CraftWarning::Illiquid);
            }
            let mut crafts_per_day = sold * params.market_share.clamp(0.0, 1.0) / expected_yield.max(1e-9);
            if recipe.has_cooldown() {
                let per_day = recipe.cooldown().map(|c| crate::DAY as f64 / c as f64).unwrap_or(1.0);
                crafts_per_day = crafts_per_day.min(per_day);
            }
            Some((profit as f64 * crafts_per_day).round() as Copper)
        }
    };

    Some(CraftEvaluation {
        spell_id: recipe.spell_id,
        name: recipe.name.clone(),
        profession: recipe.profession.clone(),
        product_id: recipe.product_id,
        product_name: book.name(recipe.product_id),
        expected_yield,
        reagents,
        complete,
        cost,
        sale_unit,
        expected_deposit_loss: deposit_loss,
        revenue_net,
        merchant_net,
        outlet,
        disenchant_net,
        disenchant: offer.filter(|_| disenchant_net.is_some()).cloned(),
        profit: if complete { profit } else { 0 },
        today_profit: if complete { today_profit } else { 0 },
        usual_unit: usual.filter(|_| complete && (shown.usual || shown.only_today)),
        counted_unit: usual.filter(|_| complete && shown.usual).map(|u| counted_unit(sale_unit, u)),
        only_today: complete && shown.only_today,
        margin: if complete { margin } else { 0.0 },
        sold_per_day,
        sell_through,
        daily_potential: if complete { daily_potential.map(|p| if shown.only_today { 0 } else { p }) } else { None },
        known,
        warnings,
    })
}

#[cfg(test)]
pub(crate) mod fixtures {
    use super::*;
    use crate::auctions::{MarketSnapshot, PriceQuote, SourceKind};
    use crate::fees::FeeSchedule;
    use crate::item::ItemInfo;
    use crate::market::{House, MarketKey, Region};
    use crate::recipe::Reagent;

    pub fn quote(item: ItemId, min: Copper, mv: Copper, qty: u64, sold: Option<f64>) -> PriceQuote {
        PriceQuote {
            item_id: item,
            variant: String::new(),
            min_buyout: min,
            market_value: mv,
            median: mv,
            quantity: qty,
            auctions: 1,
            sold_per_day: sold,
            change_24h: None,
            sale_rate: None,
            avg_sale: None,
            depth: vec![],
        }
    }

    /// Herb (1) ×2 + Vial (2) ×1 → Elixir (3). Herb 200/220, vial 20, elixir
    /// sells 900 min / 950 market, 400 sold per day.
    pub fn demo_book() -> PriceBook {
        let s = MarketSnapshot {
            market: MarketKey::new(Region::Eu, "normal", House::Alliance),
            source: SourceKind::Demo,
            taken_at: 1_000,
            quotes: vec![
                quote(1, 200, 220, 1_000, Some(300.0)),
                quote(2, 20, 20, 500, Some(500.0)),
                quote(3, 900, 950, 180, Some(400.0)),
            ],
        };
        let mut elixir = ItemInfo::named(3, "Demo Elixir");
        elixir.vendor_sell = Some(100);
        let items = vec![ItemInfo::named(1, "Demo Herb"), ItemInfo::named(2, "Demo Vial"), elixir];
        PriceBook::new(&s, &items, FeeSchedule::FACTION)
    }

    pub fn elixir_recipe() -> Recipe {
        Recipe {
            spell_id: 11,
            name: "Demo Elixir".into(),
            profession: "alchemy".into(),
            product_id: 3,
            yield_min: 1,
            yield_max: 1,
            reagents: vec![Reagent { item_id: 1, quantity: 2 }, Reagent { item_id: 2, quantity: 1 }],
            recipe_item_id: Some(10),
            taught_by: vec![],
            skill_required: None,
            cooldown_secs: None,
            aliases: Vec::new(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::fixtures::*;
    use super::*;

    #[test]
    fn evaluates_a_profitable_recipe() {
        let book = demo_book();
        let known: HashSet<u32> = [11].into_iter().collect();
        let e = evaluate_all(&book, &[elixir_recipe()], &known, &CraftingParams::default()).remove(0);
        // cost: herbs 2 × max(200,220) + vial max(20,20) = 460
        assert_eq!(e.cost, 460);
        // sale: min(899, 950) = 899; cut 5 % → 855 (floor 44.95 = 44 → 855)
        assert_eq!(e.sale_unit, 899);
        // deposit 60 % of vendor sell 100 = 60; at 400 a day a unit sells
        // within the day 0.753 of the times: an expiry 0.247 of them, listed
        // again up to three times: 0.247 + 0.061 + 0.015 = 0.324 → 19
        assert_eq!(e.expected_deposit_loss, 19);
        assert_eq!(e.revenue_net, 855 - 19);
        assert_eq!(e.profit, 855 - 19 - 460);
        assert!(e.known && e.complete);
        // 400 sold/day × 10 % = 40 crafts/day
        assert_eq!(e.daily_potential, Some(e.profit * 40));
        assert!(e.warnings.contains(&CraftWarning::EstimatedPrices));
    }

    #[test]
    fn the_profit_shown_counts_the_product_halfway_to_a_lower_usual_price() {
        use std::collections::HashMap;
        let known: HashSet<u32> = [11].into_iter().collect();
        let at = |usual: Copper| evaluate_all(&demo_book().with_usual(HashMap::from([(3, usual)])), &[elixir_recipe()], &known, &CraftingParams::default()).remove(0);
        // 899 today, 700 usually: a craft (460 of materials, 19 of deposits)
        // earns 376 at today's price; halfway, at 799, 760 - 19 - 460 = 281
        // is what comes.
        let e = at(700);
        assert_eq!((e.sale_unit, e.today_profit, e.profit), (899, 376, 281));
        assert_eq!((e.usual_unit, e.counted_unit, e.only_today), (Some(700), Some(799), false));
        assert_eq!(e.shown_takings(), 741);
        assert_eq!(e.daily_potential, Some(281 * 40), "and the order counts it too");
        // Usually dearer than today: today's.
        let e = at(1_200);
        assert_eq!((e.profit, e.today_profit, e.usual_unit, e.counted_unit, e.only_today), (376, 376, None, None, false));
        // 500 usually, where it would lose 11: the asked price is held to
        // half again the usual one, 750, and halfway, at 625, it earns
        // 594 - 19 - 460 = 115.
        let e = at(500);
        assert_eq!((e.profit, e.counted_unit, e.only_today), (115, Some(625), false));
        // 400 usually, 600 today: halfway, at 500, it loses, so it pays at
        // today's price only: that figure, said, and nothing to count on
        // each day.
        let e = at(400);
        assert!(e.only_today && e.profit == e.today_profit && e.profit > 0, "{e:?}");
        assert_eq!((e.usual_unit, e.counted_unit, e.daily_potential), (Some(400), None, Some(0)));
        // A week a reset moved tells nothing.
        let b = demo_book().with_usual(HashMap::from([(3, 700)])).with_unsettled(HashSet::from([3]));
        assert_eq!(evaluate_all(&b, &[elixir_recipe()], &known, &CraftingParams::default())[0].profit, 376);
    }

    #[test]
    fn a_product_is_counted_at_todays_price_held_to_its_usual_ceiling() {
        // The elixir usually sold for 6s 25c this week; today it lists at
        // 9s, within half again the usual price: a craft counts today's
        // price, not the expected sale price a trade would count (half-way
        // back, √(899 × 625) ≈ 750). The decision test found the latter
        // leaves out batches that pay.
        let book = demo_book().with_usual(std::collections::HashMap::from([(3, 625)]));
        let e = evaluate(&book, &elixir_recipe(), true, &CraftingParams::default()).unwrap();
        assert_eq!(e.sale_unit, 899);
        assert_eq!(e.sale_unit, book.craft_sale_price(3).unwrap());
        assert_eq!(book.sell_price(3), Some(750), "what a trade or a sale of goods counts");
        // Far above its week, the ceiling holds it: 1.5 × 500 = 750.
        let book = demo_book().with_usual(std::collections::HashMap::from([(3, 500)]));
        let e = evaluate(&book, &elixir_recipe(), true, &CraftingParams::default()).unwrap();
        assert_eq!(e.sale_unit, 750);
    }

    #[test]
    fn a_wand_that_loses_at_auction_loses_less_at_a_merchant() {
        // Simple Wood from a merchant (41c, 60c at auction), a Greater Magic
        // Essence at auction (2s 80c); the wand lists at 1s 90c and a
        // merchant pays 2s 5c for it.
        let wand = ProductPrice { ask: Some(190), sold_per_day: Some(3.0), cut_bps: 500, deposits_lost: 6, merchant: Some(205), yield_: 1.0 };
        let reagents = [ReagentPrice { quantity: 1, ask: Some(60), buy: Some(41), ..Default::default() }, ReagentPrice { quantity: 1, ask: Some(280), ..Default::default() }];
        let v = craft_value(&wand, &reagents);
        assert_eq!(v.auction, Some(190 - 9 - 6), "the price less the cut and the deposits expected to be lost");
        assert_eq!((v.merchant, v.revenue, v.outlet), (Some(205), Some(205), Some(Outlet::Merchant)));
        assert_eq!(v.cost, Some(41 + 280));
        // The three numbers agree: cost, what it fetches, the profit.
        assert_eq!(v.profit, Some(v.revenue.unwrap() - v.cost.unwrap()));
        assert_eq!(v.profit, Some(-116));
        assert_eq!(v.reagents.iter().map(|r| r.basis).collect::<Vec<_>>(), vec![Some(ReagentBasis::Merchant), Some(ReagentBasis::Auction)]);
        // The essence held: counted at what selling it would net (2s 66c).
        let held = [reagents[0].clone(), ReagentPrice { held: 1, ..reagents[1].clone() }];
        let v = craft_value(&wand, &held);
        assert_eq!(v.cost, Some(41 + 266));
        assert_eq!(v.reagents[1].basis, Some(ReagentBasis::Held));
    }

    #[test]
    fn an_essence_reagent_costs_the_cheaper_of_itself_and_the_other_one_converted() {
        use crate::auctions::{MarketSnapshot, PriceLevel, SourceKind};
        use crate::disenchant::{Conversion, GREATER_ETERNAL, LESSER_ETERNAL};
        use crate::fees::FeeSchedule;
        use crate::item::ItemInfo;
        use crate::market::{House, MarketKey, Region};
        use crate::recipe::Reagent;
        let book = |greater: Copper| {
            let mut l = quote(LESSER_ETERNAL, 15_000, 15_000, 40, Some(30.0));
            l.depth = vec![PriceLevel { price: 15_000, quantity: 40 }];
            let mut g = quote(GREATER_ETERNAL, greater, greater, 4, Some(10.0));
            g.depth = vec![PriceLevel { price: greater, quantity: 4 }];
            let s = MarketSnapshot { market: MarketKey::new(Region::Eu, "normal", House::Alliance), source: SourceKind::Demo, taken_at: 1_000, quotes: vec![l, g, quote(900, 80_000, 80_000, 5, Some(4.0))] };
            PriceBook::new(&s, &[ItemInfo::named(LESSER_ETERNAL, "Lesser Eternal Essence"), ItemInfo::named(GREATER_ETERNAL, "Greater Eternal Essence"), ItemInfo::named(900, "Demo Enchant")], FeeSchedule::FACTION)
        };
        let recipe = Recipe { spell_id: 90, name: "Demo Enchant".into(), product_id: 900, reagents: vec![Reagent { item_id: LESSER_ETERNAL, quantity: 3 }], ..elixir_recipe() };
        // Three Lesser at 1g 50s (4g 50s), or one Greater at 3g 60s split.
        let e = evaluate(&book(36_000), &recipe, true, &CraftingParams::default()).unwrap();
        assert_eq!(e.cost, 36_000);
        let c = e.reagents[0].convert.expect("split a Greater");
        assert_eq!((c.way, c.item_id, c.units, c.cost, c.direct), (Conversion::Split, GREATER_ETERNAL, 1, 36_000, Some(45_000)));
        assert_eq!((e.reagents[0].total_cost, e.reagents[0].unit_cost), (Some(36_000), Some(12_000)));
        // A Greater at 5g: the Lesser as they are.
        let e = evaluate(&book(50_000), &recipe, true, &CraftingParams::default()).unwrap();
        assert_eq!((e.cost, e.reagents[0].convert), (45_000, None));
    }

    #[test]
    fn a_product_a_merchant_pays_more_for_is_counted_at_the_merchant() {
        use crate::auctions::{MarketSnapshot, SourceKind};
        use crate::fees::FeeSchedule;
        use crate::item::ItemInfo;
        use crate::market::{House, MarketKey, Region};
        let mut book = demo_book();
        // A merchant pays 9s 50c for the elixir; the house nets 8s 29c.
        let mut elixir = ItemInfo::named(3, "Demo Elixir");
        elixir.vendor_sell = Some(950);
        book = PriceBook::new(
            &MarketSnapshot {
                market: MarketKey::new(Region::Eu, "normal", House::Alliance),
                source: SourceKind::Demo,
                taken_at: 1_000,
                quotes: book.quotes().cloned().collect(),
            },
            &[ItemInfo::named(1, "Demo Herb"), ItemInfo::named(2, "Demo Vial"), elixir],
            FeeSchedule::FACTION,
        );
        let e = evaluate(&book, &elixir_recipe(), true, &CraftingParams::default()).unwrap();
        assert_eq!((e.outlet, e.merchant_net), (Outlet::Merchant, Some(950)));
        assert_eq!(e.profit, 950 - 460);
        // The plan lists its products: it weighs the auction's figure.
        assert_eq!(e.auction_profit(), e.revenue_net - 460);
        assert!(e.auction_profit() < e.profit);
    }

    #[test]
    fn gear_disenchanted_for_more_than_it_sells_goes_to_that_outlet_alone() {
        // Bracers list at 5s (4s 65c net), a merchant pays 1s 20c; disenchanted they give 7s.
        let bracers = ProductPrice { ask: Some(500), sold_per_day: Some(4.0), cut_bps: 500, deposits_lost: 10, merchant: Some(120), yield_: 1.0 };
        let leather = [ReagentPrice { quantity: 2, ask: Some(150), ..Default::default() }];
        let v = craft_value_with(&bracers, &leather, Some(700));
        assert_eq!((v.auction, v.merchant, v.disenchant), (Some(465), Some(120), Some(700)));
        assert_eq!((v.revenue, v.outlet, v.profit), (Some(700), Some(Outlet::Disenchant), Some(400)), "one outlet: the revenue counts it alone");
        // Worth less disenchanted, or the same: sold.
        assert_eq!(craft_value_with(&bracers, &leather, Some(465)).outlet, Some(Outlet::Auction), "a tie sells");
        assert_eq!(craft_value_with(&bracers, &leather, Some(300)).revenue, Some(465));
        // No price at a house that may sell it: the sale is not known, the disenchant is not chosen.
        let unpriced = ProductPrice { ask: None, sold_per_day: None, ..bracers.clone() };
        assert_eq!(craft_value_with(&unpriced, &leather, Some(700)).outlet, Some(Outlet::Merchant));
        // Without the outlet, the valuation every page had.
        assert_eq!(craft_value_with(&bracers, &leather, None), craft_value(&bracers, &leather));
    }

    #[test]
    fn an_offer_to_disenchant_moves_the_profit_and_the_days_potential() {
        let book = demo_book();
        // The elixir (8s 55c net at auction) disenchanted for 12s a unit,
        // 15 a day as the results' sales allow.
        let offer = DisenchantOffer { unit: 1_200, cap: 15, by: Some("Liraen Ashwood".into()), observed: None, skill: 75 };
        let e = evaluate_with(&book, &elixir_recipe(), true, &CraftingParams::default(), None, Some(&offer)).unwrap();
        assert_eq!((e.outlet, e.disenchant_net, e.profit), (Outlet::Disenchant, Some(1_200), 1_200 - 460));
        assert!(e.to_disenchant() && e.plan_revenue() == 1_200 && e.plan_profit() == 740);
        assert_eq!(e.daily_potential, Some(740 * 15), "the results' cap, not the product's sales");
        assert_eq!(e.disenchant.as_ref().and_then(|o| o.by.as_deref()), Some("Liraen Ashwood"));
        // Worth less than the auction's: offered, not the outlet; the plan lists it.
        let low = DisenchantOffer { unit: 500, ..offer.clone() };
        let e = evaluate_with(&book, &elixir_recipe(), true, &CraftingParams::default(), None, Some(&low)).unwrap();
        assert_eq!((e.outlet, e.disenchant_net), (Outlet::Auction, Some(500)));
        assert!(!e.to_disenchant() && e.plan_profit() == e.auction_profit());
        // Nothing the results' sales allow: no offer at all.
        let none = DisenchantOffer { cap: 0, ..offer };
        let e = evaluate_with(&book, &elixir_recipe(), true, &CraftingParams::default(), None, Some(&none)).unwrap();
        assert_eq!((e.outlet, e.disenchant_net, e.disenchant), (Outlet::Auction, None, None));
    }

    /// A bag of four bolts (item 21) and a vial (2); a bolt of five herbs (1).
    fn bag_and_bolt() -> Vec<Recipe> {
        let bag = Recipe { spell_id: 31, name: "Demo Bag".into(), reagents: vec![Reagent { item_id: 21, quantity: 4 }, Reagent { item_id: 2, quantity: 1 }], ..elixir_recipe() };
        let bolt = Recipe { spell_id: 32, name: "Demo Bolt".into(), product_id: 21, reagents: vec![Reagent { item_id: 1, quantity: 5 }], ..elixir_recipe() };
        vec![bag, bolt]
    }

    #[test]
    fn a_reagent_the_crafter_makes_for_less_counts_what_it_is_made_of() {
        let book_at = |bolt: Option<Copper>| {
            let base = demo_book();
            let mut quotes = vec![quote(1, 10, 10, 1_000, Some(300.0)), quote(2, 20, 20, 500, Some(500.0)), quote(3, 900, 950, 180, Some(400.0))];
            quotes.extend(bolt.map(|b| quote(21, b, b, 100, Some(50.0))));
            let s = crate::auctions::MarketSnapshot { market: crate::market::MarketKey::new(crate::market::Region::Eu, "normal", crate::market::House::Alliance), source: crate::auctions::SourceKind::Demo, taken_at: 1_000, quotes };
            PriceBook::new(&s, &[1, 2, 3].iter().filter_map(|i| base.item(*i).cloned()).collect::<Vec<_>>(), crate::fees::FeeSchedule::FACTION)
        };
        let recipes = bag_and_bolt();
        let both: HashSet<u32> = [31, 32].into_iter().collect();
        let eval = |bolt: Option<Copper>, makers: &Makers| evaluate_with(&book_at(bolt), &recipes[0], true, &CraftingParams::default(), Some(makers), None).unwrap();
        let makers = Makers::new(&recipes, [both.clone()]);
        // Five herbs at 10 a bolt, 60 at auction.
        let e = eval(Some(60), &makers);
        let m = e.reagents.iter().find(|r| r.item_id == 21).unwrap();
        assert_eq!((m.unit_cost, m.total_cost, e.cost), (Some(50), Some(200), 220));
        assert_eq!(m.make, Some(MadeHere { spell_id: 32, name: "Demo Bolt".into(), yields: 1, crafts: 4, reagents: vec![Reagent { item_id: 1, quantity: 20 }], buy_cost: Some(240) }));
        // 5 % less: made. Less than that: bought. Not on sale: made.
        assert!(eval(Some(53), &makers).reagents.iter().any(|r| r.make.is_some()));
        assert!(eval(Some(52), &makers).reagents.iter().all(|r| r.make.is_none()), "4 % is not worth a craft");
        let none = eval(None, &makers);
        assert!(none.complete && none.cost == 220);
        // A few on sale, less than a bag takes: compared at their price.
        let few = |bolt: Copper| {
            let s = crate::auctions::MarketSnapshot {
                market: crate::market::MarketKey::new(crate::market::Region::Eu, "normal", crate::market::House::Alliance),
                source: crate::auctions::SourceKind::Demo,
                taken_at: 1_000,
                quotes: vec![quote(1, 10, 10, 1_000, Some(300.0)), quote(2, 20, 20, 500, Some(500.0)), quote(3, 900, 950, 180, Some(400.0)), quote(21, bolt, bolt, 3, Some(50.0))],
            };
            evaluate_with(&PriceBook::new(&s, &[], crate::fees::FeeSchedule::FACTION), &recipes[0], true, &CraftingParams::default(), Some(&makers), None).unwrap()
        };
        assert!(few(60).cost == 220 && few(60).reagents.iter().any(|r| r.make.is_some()));
        assert!(few(40).cost == 180 && few(40).reagents.iter().all(|r| r.make.is_none()), "three bolts at 40: no reason to make them at 50");
        assert!(!evaluate(&book_at(None), &recipes[0], true, &CraftingParams::default()).unwrap().complete, "nobody else can price it");
        // The same character has to know both; one who does not know the bag
        // yet has to have its profession.
        let other = Makers::new(&recipes, [[31].into_iter().collect(), [32].into_iter().collect()]);
        assert!(eval(Some(60), &other).reagents.iter().all(|r| r.make.is_none()));
        assert!(eval(Some(60), &Makers::new(&recipes, [[32].into_iter().collect()])).reagents.iter().any(|r| r.make.is_some()));
        // (Whatever language each source names the profession in.)
        let mut named = recipes.clone();
        named[1].profession = "alchimia".into();
        let one = |p: &str| if p == "alchimia" { "alchemy".to_string() } else { p.to_string() };
        assert!(Makers::new(&named, [[32].into_iter().collect()]).of(&named[0], 21).is_empty());
        assert_eq!(Makers::named(&named, [[32].into_iter().collect()], one).of(&named[0], 21).len(), 1);
        // A cooldown, a yield left to chance: never counted on.
        for change in [|r: &mut Recipe| r.cooldown_secs = Some(3_600), |r: &mut Recipe| r.yield_max = 2] {
            let mut list = recipes.clone();
            change(&mut list[1]);
            assert!(Makers::new(&list, [both.clone()]).of(&list[0], 21).is_empty());
        }
    }

    #[test]
    fn missing_reagent_marks_incomplete() {
        let book = demo_book();
        let mut r = elixir_recipe();
        r.reagents.push(crate::recipe::Reagent { item_id: 777, quantity: 1 });
        let e = evaluate(&book, &r, false, &CraftingParams::default()).unwrap();
        assert!(!e.complete);
        assert_eq!(e.profit, 0);
        assert!(e.warnings.contains(&CraftWarning::MissingReagentPrice(777)));
    }

    #[test]
    fn unpriced_product_is_skipped() {
        let book = demo_book();
        let mut r = elixir_recipe();
        r.product_id = 4242;
        assert!(evaluate(&book, &r, true, &CraftingParams::default()).is_none());
    }

    #[test]
    fn cooldown_caps_daily_potential() {
        let book = demo_book();
        let mut r = elixir_recipe();
        r.cooldown_secs = Some(2 * crate::DAY as u32);
        let e = evaluate(&book, &r, true, &CraftingParams::default()).unwrap();
        assert_eq!(e.daily_potential, Some((e.profit as f64 * 0.5).round() as Copper));
    }
}
