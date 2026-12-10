//! Portfolio valuation: what a character's (or the whole account's) gold
//! and goods are worth.
//!
//! Two values are reported for goods:
//! * **market value**: units × market value, the "mark to market" number;
//! * **liquidation value**: what selling would realistically net — sale
//!   price after the cut, and only for the units the market can absorb
//!   within the liquidation horizon given the daily volume.
//!
//! Bound items, variants without a price and items without quotes are
//! counted separately and never added to the totals.

use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

use crate::character::{Character, Location};
use crate::money::Copper;
use crate::pricing::PriceBook;
use crate::ItemId;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct PositionValue {
    pub item_id: ItemId,
    pub name: String,
    pub quantity: u64,
    pub locations: Vec<Location>,
    pub unit_market: Copper,
    pub market_value: Copper,
    pub liquidation_value: Copper,
    /// Days needed to sell everything at our share of daily volume.
    pub days_to_liquidate: Option<f64>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize, Default)]
pub struct PortfolioSummary {
    pub gold: Copper,
    pub goods_market_value: Copper,
    pub goods_liquidation_value: Copper,
    pub by_location: BTreeMap<String, Copper>,
    pub positions: Vec<PositionValue>,
    /// Units that could not be valued (no quote, bound or variant).
    pub unvalued_units: u64,
    /// Sections observed more than `stale_after` seconds ago.
    pub stale_sections: Vec<String>,
}

impl PortfolioSummary {
    pub fn net_worth_market(&self) -> Copper {
        self.gold + self.goods_market_value
    }
    pub fn net_worth_liquidation(&self) -> Copper {
        self.gold + self.goods_liquidation_value
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ValuationParams {
    pub locations: Vec<Location>,
    pub liquidation_days: f64,
    /// Share of the daily volume we can sell into (the user's market
    /// share, as on every page: see [`crate::liquidity::days_to_sell`]).
    pub market_share: f64,
    pub now: i64,
    pub stale_after: i64,
}

impl Default for ValuationParams {
    fn default() -> Self {
        ValuationParams {
            locations: vec![Location::Bags, Location::Bank, Location::Mail, Location::Auctions],
            liquidation_days: 7.0,
            market_share: 0.10,
            now: 0,
            stale_after: 3 * crate::DAY,
        }
    }
}

pub fn value_characters(book: &PriceBook, characters: &[&Character], params: &ValuationParams) -> PortfolioSummary {
    let mut summary = PortfolioSummary::default();
    let mut agg: BTreeMap<ItemId, (u64, Vec<Location>)> = BTreeMap::new();
    let mut by_location_units: BTreeMap<(ItemId, Location), u64> = BTreeMap::new();

    for c in characters {
        summary.gold += c.money.max(0);
        for (section, at) in &c.observed {
            let label = format!("{}: {}", c.name, section);
            if params.now > 0 && params.now - at > params.stale_after && !summary.stale_sections.contains(&label) {
                summary.stale_sections.push(label);
            }
        }
        for h in &c.holdings {
            if !params.locations.contains(&h.location) {
                continue;
            }
            if h.bound || !h.variant.is_empty() {
                summary.unvalued_units += h.quantity;
                continue;
            }
            let e = agg.entry(h.item_id).or_insert((0, Vec::new()));
            e.0 += h.quantity;
            if !e.1.contains(&h.location) {
                e.1.push(h.location);
            }
            *by_location_units.entry((h.item_id, h.location)).or_default() += h.quantity;
        }
    }

    for (item, (qty, locations)) in agg {
        let Some(q) = book.quote(item) else {
            summary.unvalued_units += qty;
            continue;
        };
        let unit_market = q.market_value.max(0);
        let market_value = unit_market.saturating_mul(qty as Copper);

        // Days by the rule every page uses; what sells within the
        // liquidation window at that pace counts.
        let (sellable, days) = match crate::liquidity::days_to_sell(qty, book.sold_per_day(item), q.quantity, params.market_share) {
            Some(d) if d > 0.0 => {
                let sellable = if d <= params.liquidation_days { qty } else { (qty as f64 * params.liquidation_days / d).floor() as u64 };
                (sellable.min(qty), Some(d))
            }
            Some(d) => (qty, Some(d)),
            None => (qty / 4, None), // unknown volume: assume a quarter can be sold
        };
        // After the cut and the deposits expected to be lost.
        let liquidation_value = if sellable == 0 { 0 } else { book.net_sale_value(item, sellable).unwrap_or(0).max(0) };
        summary.goods_market_value += market_value;
        summary.goods_liquidation_value += liquidation_value;
        for loc in &locations {
            let units = by_location_units.get(&(item, *loc)).copied().unwrap_or(0);
            *summary.by_location.entry(loc.as_str().to_string()).or_default() +=
                unit_market.saturating_mul(units as Copper);
        }
        summary.positions.push(PositionValue {
            item_id: item,
            name: book.name(item),
            quantity: qty,
            locations,
            unit_market,
            market_value,
            liquidation_value,
            days_to_liquidate: days,
        });
    }
    summary.positions.sort_by_key(|p| std::cmp::Reverse(p.market_value));
    summary
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::character::fixtures::liraen;
    use crate::crafting::fixtures::demo_book;

    #[test]
    fn values_holdings() {
        let c = liraen();
        let s = value_characters(&demo_book(), &[&c], &ValuationParams::default());
        assert_eq!(s.gold, 30_000);
        // herbs 12 × 220 + vials 20 × 20 = 3 040
        assert_eq!(s.goods_market_value, 3_040);
        assert_eq!(s.by_location.get("bags"), Some(&2_640));
        assert_eq!(s.by_location.get("bank"), Some(&400));
        // herbs: 300/day × 10 % × 7 ≫ 12 → all sellable at 190 net; vials 19 net × 20
        assert_eq!(s.goods_liquidation_value, 12 * 190 + 20 * 19);
        assert_eq!(s.unvalued_units, 0, "equipped gear excluded by location");
        assert_eq!(s.net_worth_market(), 33_040);
        // The days to liquidate are those of every other page.
        let herbs = s.positions.iter().find(|p| p.item_id == 1).unwrap();
        assert_eq!(herbs.days_to_liquidate, crate::liquidity::days_to_sell(12, Some(300.0), 1_000, 0.10));
        // A holding larger than a week of the share sells in part.
        let mut big = c.clone();
        big.holdings.retain(|h| h.item_id == 1);
        big.holdings[0].quantity = 5_000;
        let s = value_characters(&demo_book(), &[&big], &ValuationParams::default());
        let days = crate::liquidity::days_to_sell(5_000, Some(300.0), 1_000, 0.10).unwrap();
        assert!((s.positions[0].days_to_liquidate.unwrap() - days).abs() < 1e-9);
        assert_eq!(s.goods_liquidation_value, 190 * (5_000.0 * 7.0 / days).floor() as i64);
    }
}
