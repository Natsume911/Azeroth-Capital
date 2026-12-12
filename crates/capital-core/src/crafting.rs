//! Crafting economics: the profit of one craft of each recipe in a market.
//!
//! One valuation, written once here and once in the addon
//! (`C.Worth`, Crafting.lua; the shared cases are in `fixtures/parity.lua`):
//! a crafted unit is worth the better of what it nets at auction (today's
//! price after the cut, less the deposits expected to be lost on listings
//! that expire) and what a merchant pays for it; a craft's profit is that
//! times the yield, less its reagents, each at the cheaper of its auction
//! price and a merchant's, or, for the units already held, at what selling
//! them would net. Every page that shows a craft's profit reads it.

use serde::{Deserialize, Serialize};
use std::collections::HashSet;

use crate::fees::AuctionDuration;
use crate::pricing::{PriceBook, PriceSource};
use crate::recipe::Recipe;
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
}

impl Outlet {
    pub fn as_str(self) -> &'static str {
        match self {
            Outlet::Auction => "auction",
            Outlet::Merchant => "merchant",
            Outlet::None => "none",
        }
    }
}

/// How a reagent's units are counted.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ReagentBasis {
    /// Bought at auction.
    Auction,
    /// Bought from a merchant.
    Merchant,
    /// Already held: at what selling them would net.
    Held,
}

impl ReagentBasis {
    pub fn as_str(self) -> &'static str {
        match self {
            ReagentBasis::Auction => "auction",
            ReagentBasis::Merchant => "merchant",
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
}

/// What one reagent costs the craft.
#[derive(Clone, Debug, PartialEq)]
pub struct ReagentValue {
    /// The cheaper of the auction's and a merchant's price, for the units
    /// bought, and where.
    pub unit: Option<Copper>,
    pub bought_at: Option<ReagentBasis>,
    /// Units counted as held, and what one nets sold.
    pub held: u64,
    pub held_unit: Option<Copper>,
    pub total: Option<Copper>,
    /// `Held` when every unit is held, else where the units are bought.
    pub basis: Option<ReagentBasis>,
}

/// One craft valued: what its output fetches at auction and from a
/// merchant, the better one, its reagents and the profit (each `None`
/// when a price it needs is unknown).
#[derive(Clone, Debug, PartialEq)]
pub struct CraftValue {
    pub auction: Option<Copper>,
    pub merchant: Option<Copper>,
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
///   and a merchant's.
pub fn craft_value(product: &ProductPrice, reagents: &[ReagentPrice]) -> CraftValue {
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
    CraftValue { auction, merchant, revenue, outlet, cost, profit, reagents: lines }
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
    /// The better of `revenue_net` and `merchant_net`, less `cost`.
    pub profit: Copper,
    /// `profit / cost`.
    pub margin: f64,
    pub sold_per_day: Option<f64>,
    pub sell_through: f64,
    /// Expected profit per day at the configured market share; `None`
    /// without volume data.
    pub daily_potential: Option<Copper>,
    pub known: bool,
    pub warnings: Vec<CraftWarning>,
}

impl CraftEvaluation {
    /// The profit of one craft sold at auction, whatever a merchant pays:
    /// what the production plan, which lists its products, weighs.
    pub fn auction_profit(&self) -> Copper {
        if self.complete {
            self.revenue_net - self.cost
        } else {
            0
        }
    }
}

/// Evaluates one craft of each recipe. Recipes whose product has no market
/// quote are skipped (we cannot price the output). Results are sorted by
/// daily potential, then profit.
pub fn evaluate_all(
    book: &PriceBook,
    recipes: &[Recipe],
    known: &HashSet<u32>,
    params: &CraftingParams,
) -> Vec<CraftEvaluation> {
    let mut out: Vec<CraftEvaluation> =
        recipes.iter().filter_map(|r| evaluate(book, r, known.contains(&r.spell_id) || r.is_known_by(known), params)).collect();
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
        let acq = book.acquire(r.item_id, r.quantity as u64).or_else(|| {
            let q = book.quote(r.item_id).filter(|q| q.market_value > 0)?;
            let total = q.market_value.saturating_mul(r.quantity as Copper);
            Some(crate::pricing::Acquisition { total, unit: q.market_value, source: PriceSource::Estimate })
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

    let sell_through = book.sell_through(recipe.product_id);
    let vendor_sell = book.item(recipe.product_id).and_then(|i| i.vendor_sell).filter(|v| *v > 0);
    let deposit_loss = book.fees.expected_deposit_loss(
        vendor_sell,
        expected_yield.round().max(1.0) as u64,
        params.duration,
        sell_through,
    );
    // The one valuation. Each reagent comes in as the whole quantity's
    // cost (an order book walked is no single unit price); nothing is
    // held at the market's scale.
    let value = craft_value(
        &ProductPrice {
            ask: Some(sale_unit),
            sold_per_day: book.sold_per_day(recipe.product_id),
            cut_bps: book.fees.cut_bps,
            deposits_lost: deposit_loss,
            merchant: vendor_sell,
            yield_: expected_yield,
        },
        &reagents
            .iter()
            .map(|r| {
                let vendor = r.source == Some(PriceSource::Vendor);
                ReagentPrice {
                    quantity: 1,
                    ask: r.total_cost.filter(|_| !vendor),
                    buy: r.total_cost.filter(|_| vendor),
                    sell: None,
                    held: 0,
                }
            })
            .collect::<Vec<_>>(),
    );
    // At auction whatever the sales (the plan's own allocation counts it).
    let revenue_net = (net_of_cut(sale_unit, book.fees.cut_bps) as f64 * expected_yield).round() as Copper - deposit_loss;
    let merchant_net = value.merchant;
    let outlet = value.outlet.unwrap_or_default();
    let profit = value.revenue.unwrap_or(revenue_net) - cost;
    let margin = if cost > 0 { profit as f64 / cost as f64 } else { 0.0 };

    let sold_per_day = book.sold_per_day(recipe.product_id);
    let daily_potential = match sold_per_day {
        None => {
            warnings.push(CraftWarning::NoVolumeData);
            None
        }
        Some(sold) => {
            if sold < 1.0 {
                warnings.push(CraftWarning::Illiquid);
            }
            let mut crafts_per_day = sold * params.market_share.clamp(0.0, 1.0) / expected_yield.max(1e-9);
            if recipe.has_cooldown() {
                let per_day = recipe
                    .cooldown_secs
                    .filter(|c| *c > 0)
                    .map(|c| crate::DAY as f64 / c as f64)
                    .unwrap_or(1.0);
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
        profit: if complete { profit } else { 0 },
        margin: if complete { margin } else { 0.0 },
        sold_per_day,
        sell_through,
        daily_potential: if complete { daily_potential } else { None },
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
        // deposit 60 % of vendor sell 100 = 60, sell-through 400/(180+400)
        // ≈ 0.69: an expiry 0.31 of the time, listed again up to three
        // times: 0.310 + 0.096 + 0.030 = 0.4365 deposits → 26
        assert_eq!(e.expected_deposit_loss, 26);
        assert_eq!(e.revenue_net, 855 - 26);
        assert_eq!(e.profit, 855 - 26 - 460);
        assert!(e.known && e.complete);
        // 400 sold/day × 10 % = 40 crafts/day
        assert_eq!(e.daily_potential, Some(e.profit * 40));
        assert!(e.warnings.contains(&CraftWarning::EstimatedPrices));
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
