//! Trading desk: buy-low/relist opportunities and cross-faction arbitrage.
//!
//! Nothing here places orders: the player buys and sells manually in game.
//! These functions only rank candidates and explain the numbers.

use serde::{Deserialize, Serialize};
use std::collections::HashMap;

use crate::fees::{AuctionDuration, FeeSchedule};
use crate::market::House;
use crate::money::{apply_bps, Copper};
use crate::pricing::PriceBook;
use crate::ItemId;

/// What the "normal" price of an item is, to decide whether the current
/// minimum is a bargain.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Reference {
    pub price: Copper,
    pub kind: ReferenceKind,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ReferenceKind {
    /// Median of the local price history (preferred).
    HistoryMedian,
    /// Median of the current order book (weak: no history yet).
    SnapshotMedian,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct FlipParams {
    pub budget: Copper,
    /// Minimum discount of the buy price versus the reference (0.20 = 20 %).
    pub min_discount: f64,
    /// Minimum estimated units sold per day.
    pub min_sold_per_day: f64,
    /// Minimum net profit per unit.
    pub min_profit_per_unit: Copper,
    /// Maximum share of daily volume we plan to resell.
    pub max_share: f64,
    pub duration: AuctionDuration,
}

impl Default for FlipParams {
    fn default() -> Self {
        FlipParams {
            budget: 0,
            min_discount: 0.20,
            min_sold_per_day: 5.0,
            min_profit_per_unit: 1,
            max_share: 0.25,
            duration: AuctionDuration::Long,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct FlipOpportunity {
    pub item_id: ItemId,
    pub name: String,
    pub buy_unit: Copper,
    /// Units available at or below the bargain threshold (from depth when
    /// known, otherwise our volume-based suggestion).
    pub quantity: u64,
    pub quantity_estimated: bool,
    pub reference: Reference,
    pub sell_unit: Copper,
    /// Highest unit price worth paying (the bargain threshold).
    #[serde(default)]
    pub max_buy: Copper,
    pub net_per_unit: Copper,
    pub total_cost: Copper,
    pub total_profit: Copper,
    pub roi: f64,
    pub discount: f64,
    pub sold_per_day: f64,
}

/// Items whose current minimum is well below their reference price.
pub fn find_flips(
    book: &PriceBook,
    references: &HashMap<ItemId, Reference>,
    params: &FlipParams,
) -> Vec<FlipOpportunity> {
    let mut out = Vec::new();
    for q in book.quotes() {
        let Some(sold) = q.sold_per_day.filter(|s| s.is_finite() && *s >= params.min_sold_per_day) else { continue };
        if q.min_buyout <= 0 {
            continue;
        }
        let reference = references
            .get(&q.item_id)
            .copied()
            .unwrap_or(Reference { price: q.median, kind: ReferenceKind::SnapshotMedian });
        if reference.price <= 0 {
            continue;
        }
        // A market sliding below its own history is no bargain: the discount
        // and the resale are measured on the lower of the reference and
        // today's market value.
        let base = if q.market_value > 0 { reference.price.min(q.market_value) } else { reference.price };
        let discount = 1.0 - q.min_buyout as f64 / base as f64;
        if discount < params.min_discount {
            continue;
        }
        // Resell slightly under it.
        let sell_unit = ((base as f64) * 0.98).floor() as Copper;
        let threshold = ((base as f64) * (1.0 - params.min_discount)).floor() as Copper;
        let vendor_sell = book.item(q.item_id).and_then(|i| i.vendor_sell);
        let deposit_loss_unit = book.fees.expected_deposit_loss(vendor_sell, 1, params.duration, book.sell_through(q.item_id));
        let net_per_unit = book.fees.net_of_cut(sell_unit) - deposit_loss_unit - q.min_buyout;
        if net_per_unit < params.min_profit_per_unit {
            continue;
        }

        let demand_cap = (sold * params.max_share.clamp(0.0, 1.0)).floor() as u64;
        let (available, estimated) = if q.depth.is_empty() {
            (demand_cap, true)
        } else {
            (q.depth.iter().filter(|l| l.price <= threshold).map(|l| l.quantity).sum(), false)
        };
        let mut quantity = available.min(demand_cap.max(1));

        // Fit the budget, walking the book when possible.
        let mut total_cost = cost_of(book, q.item_id, quantity, q.min_buyout);
        while quantity > 0 && total_cost > params.budget {
            quantity = quantity * 3 / 4;
            total_cost = cost_of(book, q.item_id, quantity, q.min_buyout);
        }
        if quantity == 0 {
            continue;
        }
        let total_profit = net_per_unit.saturating_mul(quantity as Copper)
            - (total_cost - q.min_buyout.saturating_mul(quantity as Copper));
        out.push(FlipOpportunity {
            item_id: q.item_id,
            name: book.name(q.item_id),
            buy_unit: q.min_buyout,
            quantity,
            quantity_estimated: estimated,
            reference,
            sell_unit,
            max_buy: threshold,
            net_per_unit,
            total_cost,
            total_profit,
            roi: if total_cost > 0 { total_profit as f64 / total_cost as f64 } else { 0.0 },
            discount,
            sold_per_day: sold,
        });
    }
    out.sort_by(|a, b| b.total_profit.cmp(&a.total_profit).then(a.item_id.cmp(&b.item_id)));
    out
}

fn cost_of(book: &PriceBook, item: ItemId, quantity: u64, fallback_unit: Copper) -> Copper {
    book.acquire(item, quantity)
        .map(|a| a.total)
        .unwrap_or_else(|| fallback_unit.saturating_mul(quantity as Copper))
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ArbitrageOpportunity {
    pub item_id: ItemId,
    pub name: String,
    pub buy_house: House,
    pub sell_house: House,
    pub buy_unit: Copper,
    /// Cost of moving one unit to the other faction through the neutral
    /// auction house (its cut on a listing at `buy_unit`).
    pub transfer_unit: Copper,
    pub sell_unit_net: Copper,
    pub profit_unit: Copper,
    pub margin: f64,
    pub sold_per_day_at_destination: Option<f64>,
}

/// Cross-faction spreads. Moving goods between factions requires a
/// character on each side and a hand-off through the neutral auction house,
/// which takes its (high) cut. The transfer is modelled as listing at the
/// purchase price, the lowest price that does not lose value to the cut
/// itself; the risk that a third party buys the transfer listing is not
/// priced and is shown as a warning in the UI. Only items the destination
/// is seen buying at least once a day are listed: a spread nobody buys
/// into is no trade.
/// Units a day the destination must be seen buying.
const MIN_SOLD_AT_DESTINATION: f64 = 1.0;

pub fn cross_faction(from: &PriceBook, to: &PriceBook, from_house: House, to_house: House, min_margin: f64) -> Vec<ArbitrageOpportunity> {
    let neutral = FeeSchedule::NEUTRAL;
    let mut out = Vec::new();
    for q in from.quotes() {
        let Some(buy) = from.acquire(q.item_id, 1) else { continue };
        let Some(sell_net) = to.net_sell_price(q.item_id) else { continue };
        let Some(sold) = to.sold_per_day(q.item_id).filter(|s| s.is_finite() && *s >= MIN_SOLD_AT_DESTINATION) else { continue };
        let transfer = apply_bps(buy.unit, neutral.cut_bps);
        let profit = sell_net - buy.unit - transfer;
        let margin = if buy.unit > 0 { profit as f64 / buy.unit as f64 } else { 0.0 };
        if profit <= 0 || margin < min_margin {
            continue;
        }
        out.push(ArbitrageOpportunity {
            item_id: q.item_id,
            name: from.name(q.item_id),
            buy_house: from_house,
            sell_house: to_house,
            buy_unit: buy.unit,
            transfer_unit: transfer,
            sell_unit_net: sell_net,
            profit_unit: profit,
            margin,
            sold_per_day_at_destination: Some(sold),
        });
    }
    out.sort_by(|a, b| {
        let score = |o: &ArbitrageOpportunity| o.profit_unit as f64 * o.sold_per_day_at_destination.unwrap_or(0.0).min(50.0);
        score(b).partial_cmp(&score(a)).unwrap_or(std::cmp::Ordering::Equal)
    });
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::auctions::{MarketSnapshot, PriceLevel, SourceKind};
    use crate::crafting::fixtures::quote;
    use crate::market::{MarketKey, Region};

    fn book(house: House, quotes: Vec<crate::auctions::PriceQuote>) -> PriceBook {
        let s = MarketSnapshot { market: MarketKey::new(Region::Eu, "normal", house), source: SourceKind::Demo, taken_at: 0, quotes };
        PriceBook::new(&s, &[], FeeSchedule::for_house(house))
    }

    #[test]
    fn finds_flip_with_history_reference() {
        // Today's market value is still 10s: one cheap batch is the bargain.
        let mut q = quote(1, 600, 1_000, 100, Some(40.0));
        q.depth = vec![PriceLevel { price: 600, quantity: 6 }, PriceLevel { price: 1_000, quantity: 94 }];
        let b = book(House::Alliance, vec![q, quote(2, 100, 100, 10, Some(40.0))]);
        let refs: HashMap<ItemId, Reference> =
            [(1, Reference { price: 1_000, kind: ReferenceKind::HistoryMedian })].into_iter().collect();
        let flips = find_flips(&b, &refs, &FlipParams { budget: 1_000_000, ..Default::default() });
        assert_eq!(flips.len(), 1);
        let f = &flips[0];
        assert_eq!(f.item_id, 1);
        assert_eq!(f.quantity, 6, "only the units under the bargain threshold");
        assert!(!f.quantity_estimated);
        assert_eq!(f.sell_unit, 980);
        assert_eq!(f.net_per_unit, 980 - 49 - 600);
        assert_eq!(f.total_cost, 3_600);
    }

    #[test]
    fn a_market_sliding_below_its_history_is_no_bargain() {
        // History median 1g, market value today 60s, cheapest 58s: buying at
        // 58s to resell at 98s is a loss, not a bargain.
        let mut q = quote(7, 5_800, 6_000, 300, Some(100.0));
        q.median = 6_000;
        let b = book(House::Alliance, vec![q]);
        let mut refs = HashMap::new();
        refs.insert(7, Reference { price: 10_000, kind: ReferenceKind::HistoryMedian });
        let flips = find_flips(&b, &refs, &FlipParams { budget: 10_000_000, ..Default::default() });
        assert!(flips.is_empty(), "{flips:?}");
        // The same listing at 40s under a 60s market is one, resold under 60s.
        let mut q = quote(7, 4_000, 6_000, 300, Some(100.0));
        q.median = 6_000;
        let b = book(House::Alliance, vec![q]);
        let f = &find_flips(&b, &refs, &FlipParams { budget: 10_000_000, ..Default::default() })[0];
        assert!(f.sell_unit <= 6_000 && f.max_buy <= 4_800, "{f:?}");
    }

    #[test]
    fn flips_fit_budget() {
        let b = book(House::Alliance, vec![quote(1, 600, 1_000, 100, Some(40.0))]);
        let refs: HashMap<ItemId, Reference> =
            [(1, Reference { price: 1_000, kind: ReferenceKind::HistoryMedian })].into_iter().collect();
        let flips = find_flips(&b, &refs, &FlipParams { budget: 2_000, ..Default::default() });
        assert!(flips[0].total_cost <= 2_000);
        assert!(flips[0].quantity_estimated);
    }

    #[test]
    fn cross_faction_spread() {
        let a = book(House::Alliance, vec![quote(1, 1_000, 1_000, 50, Some(10.0))]);
        let h = book(House::Horde, vec![quote(1, 2_001, 2_500, 5, Some(10.0))]);
        let arb = cross_faction(&a, &h, House::Alliance, House::Horde, 0.1);
        assert_eq!(arb.len(), 1);
        // buy 1000, transfer 15 % = 150, sell 2000 − 5 % = 1900 → +750
        assert_eq!(arb[0].transfer_unit, 150);
        assert_eq!(arb[0].sell_unit_net, 1_900);
        assert_eq!(arb[0].profit_unit, 750);
        assert!(cross_faction(&h, &a, House::Horde, House::Alliance, 0.0).is_empty());
        // The same spread where the destination is not seen buying.
        for sold in [None, Some(0.3)] {
            let h = book(House::Horde, vec![quote(1, 2_001, 2_500, 5, sold)]);
            assert!(cross_faction(&a, &h, House::Alliance, House::Horde, 0.1).is_empty(), "{sold:?}");
        }
    }
}
