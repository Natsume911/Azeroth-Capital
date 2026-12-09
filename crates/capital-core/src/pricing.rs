//! The price book: how much it costs to *acquire* an item and how much we
//! can expect to *receive* when selling it, in one market.
//!
//! Buying and selling are priced differently on purpose. A crafter pays the
//! asking prices (walking the order book) but sells into competition,
//! usually slightly below the current minimum. Mixing the two is the most
//! common reason gold-making spreadsheets overestimate profits.

use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashMap};

use crate::auctions::{cost_to_buy, MarketSnapshot, PriceQuote};
use crate::fees::FeeSchedule;
use crate::item::ItemInfo;
use crate::money::{times, Copper};
use crate::ItemId;

/// How far above its usual price a sale is still expected: a listing
/// higher than this is one auction nobody has bought yet (a reset, bait
/// or a mistake), not what a new post of the item sells for.
pub const USUAL_CEILING: f64 = 1.5;

/// A sale price held to [`USUAL_CEILING`] times the item's usual price.
/// The addon holds its asks the same way (`G.CeilToUsual`, checked against
/// the same cases in `fixtures/parity.lua`).
pub fn held_to_usual(price: Copper, usual: Copper) -> Copper {
    price.min((usual as f64 * USUAL_CEILING).round() as Copper).max(1)
}

/// How the expected sale price of an item is derived from its quote. Each
/// is then held to [`USUAL_CEILING`] times the item's usual price, when
/// one is known ([`PriceBook::usual`]).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum SellStrategy {
    /// `min(min_buyout − 1c, market_value)`: assumes we undercut the current
    /// cheapest auction but never price above the robust market value.
    #[default]
    Conservative,
    /// Undercut the current minimum by one copper.
    UndercutMin,
    /// Sell at the market value (patient seller).
    MarketValue,
}

/// Where the acquisition price of an item came from.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PriceSource {
    /// Exact walk of the order book.
    OrderBook,
    /// Estimate from aggregated statistics (no depth available).
    Estimate,
    /// NPC vendor.
    Vendor,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Acquisition {
    pub total: Copper,
    pub unit: Copper,
    pub source: PriceSource,
}

#[derive(Clone, Debug)]
pub struct PriceBook {
    quotes: BTreeMap<ItemId, PriceQuote>,
    items: HashMap<ItemId, ItemInfo>,
    pub fees: FeeSchedule,
    pub sell_strategy: SellStrategy,
    pub taken_at: i64,
    /// What each item usually sold for at this house lately (the engine's
    /// median of the last days), for the items with enough history.
    usual: HashMap<ItemId, Copper>,
}

impl PriceBook {
    pub fn new(snapshot: &MarketSnapshot, items: &[ItemInfo], fees: FeeSchedule) -> PriceBook {
        PriceBook {
            quotes: snapshot.base_quotes().into_iter().map(|(k, v)| (k, v.clone())).collect(),
            items: items.iter().map(|i| (i.id, i.clone())).collect(),
            fees,
            sell_strategy: SellStrategy::default(),
            taken_at: snapshot.taken_at,
            usual: HashMap::new(),
        }
    }

    /// The usual prices of the items, from the house's own history.
    pub fn with_usual(mut self, usual: HashMap<ItemId, Copper>) -> PriceBook {
        self.usual = usual.into_iter().filter(|(_, p)| *p > 0).collect();
        self
    }

    /// What an item usually sells for here: its recent history's median,
    /// else, for an item whose price rose in the last day, the price it
    /// had a day ago (the feed's 24-hour change says it). `None` when
    /// neither is known.
    pub fn usual(&self, item: ItemId) -> Option<Copper> {
        if let Some(p) = self.usual.get(&item) {
            return Some(*p);
        }
        let q = self.quotes.get(&item)?;
        let change = q.change_24h.filter(|c| c.is_finite() && *c > 0.0)?;
        let before = (q.market_value.max(q.min_buyout) as f64 / (1.0 + change / 100.0)).round() as Copper;
        (before > 0).then_some(before)
    }

    pub fn with_strategy(mut self, s: SellStrategy) -> PriceBook {
        self.sell_strategy = s;
        self
    }

    pub fn quote(&self, item: ItemId) -> Option<&PriceQuote> {
        self.quotes.get(&item)
    }

    pub fn item(&self, item: ItemId) -> Option<&ItemInfo> {
        self.items.get(&item)
    }

    pub fn name(&self, item: ItemId) -> String {
        self.items
            .get(&item)
            .map(|i| i.name.clone())
            .unwrap_or_else(|| format!("Item #{item}"))
    }

    pub fn quotes(&self) -> impl Iterator<Item = &PriceQuote> {
        self.quotes.values()
    }

    /// Cheapest way to obtain `quantity` units: NPC vendor if the item is
    /// sold by one, otherwise the auction house (exact order book walk when
    /// depth is known, else `quantity × max(min, market value)`).
    /// `None` when the item cannot be bought in that quantity.
    pub fn acquire(&self, item: ItemId, quantity: u64) -> Option<Acquisition> {
        if quantity == 0 {
            return Some(Acquisition { total: 0, unit: 0, source: PriceSource::Estimate });
        }
        let vendor = self.items.get(&item).and_then(|i| i.vendor_price());
        let ah = self.quotes.get(&item).and_then(|q| {
            if !q.depth.is_empty() {
                let depth_units: u64 = q.depth.iter().map(|l| l.quantity).sum();
                if let Some(total) = cost_to_buy(&q.depth, quantity) {
                    return Some((total, PriceSource::OrderBook));
                }
                // The kept depth is truncated; beyond it fall back to the
                // estimate, but only if the book itself is deep enough.
                if q.quantity >= quantity && depth_units < q.quantity {
                    let known = cost_to_buy(&q.depth, depth_units).unwrap_or(0);
                    let last = q.depth.last().map(|l| l.price).unwrap_or(q.market_value);
                    let rest = times(last.max(q.market_value), quantity - depth_units);
                    return Some((known.saturating_add(rest), PriceSource::Estimate));
                }
                return None;
            }
            if q.quantity < quantity || q.min_buyout <= 0 {
                return None;
            }
            Some((times(q.min_buyout.max(q.market_value), quantity), PriceSource::Estimate))
        });
        let best = match (vendor, ah) {
            (Some(v), Some((a, src))) => {
                let vt = times(v, quantity);
                if vt <= a { (vt, PriceSource::Vendor) } else { (a, src) }
            }
            (Some(v), None) => (times(v, quantity), PriceSource::Vendor),
            (None, Some((a, src))) => (a, src),
            (None, None) => return None,
        };
        Some(Acquisition {
            total: best.0,
            unit: (best.0 as f64 / quantity as f64).round() as Copper,
            source: best.1,
        })
    }

    /// Expected gross sale price for one unit, before the auction house
    /// cut. Never above [`USUAL_CEILING`] times the usual price: a lone
    /// auction far above it says what one seller asks, not what the item
    /// sells for (the house's only Elixir of Fire Power listed at 1g 11s,
    /// when it sells for 72c, is no 1g of profit a craft).
    pub fn sell_price(&self, item: ItemId) -> Option<Copper> {
        let q = self.quotes.get(&item)?;
        let undercut = (q.min_buyout - 1).max(1);
        let p = match self.sell_strategy {
            SellStrategy::Conservative => undercut.min(q.market_value.max(1)),
            SellStrategy::UndercutMin => undercut,
            SellStrategy::MarketValue => q.market_value.max(1),
        };
        Some(match self.usual(item) {
            Some(usual) => held_to_usual(p, usual),
            None => p,
        })
    }

    /// Whether today's sale price of an item stands above what it usually
    /// sells for (and is held down to it).
    pub fn above_usual(&self, item: ItemId) -> bool {
        let Some(q) = self.quotes.get(&item) else { return false };
        let Some(usual) = self.usual(item) else { return false };
        q.min_buyout.min(q.market_value.max(1)) as f64 > usual as f64 * USUAL_CEILING
    }

    /// Net proceeds for one unit after the cut.
    pub fn net_sell_price(&self, item: ItemId) -> Option<Copper> {
        self.sell_price(item).map(|p| self.fees.net_of_cut(p))
    }

    /// Opportunity value of one unit already owned: what we would net by
    /// selling it, or what it would cost to buy if it cannot be sold. A unit
    /// a vendor sells is never worth more than the vendor's price: it can be
    /// bought back there.
    pub fn opportunity_value(&self, item: ItemId) -> Option<Copper> {
        let value = self.net_sell_price(item).or_else(|| self.acquire(item, 1).map(|a| a.unit));
        match (value, self.items.get(&item).and_then(|i| i.vendor_price())) {
            (Some(v), Some(vendor)) => Some(v.min(vendor)),
            (v, vendor) => v.or(vendor),
        }
    }

    /// Estimated units sold per day, if any source provides it.
    pub fn sold_per_day(&self, item: ItemId) -> Option<f64> {
        self.quotes.get(&item).and_then(|q| q.sold_per_day).filter(|v| v.is_finite() && *v >= 0.0)
    }

    /// Probability that one more listing sells within its duration, from
    /// daily volume and current supply. Heuristic and deliberately
    /// pessimistic: `sold_per_day / (supply + sold_per_day)`, bounded to
    /// [0.05, 0.95]. Unknown volume → 0.5.
    pub fn sell_through(&self, item: ItemId) -> f64 {
        match (self.sold_per_day(item), self.quotes.get(&item)) {
            (Some(sold), Some(q)) => {
                let supply = q.quantity as f64;
                (sold / (supply + sold).max(1.0)).clamp(0.05, 0.95)
            }
            _ => 0.5,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::auctions::{PriceLevel, SourceKind};
    use crate::market::{House, MarketKey, Region};

    fn quote(item: ItemId, min: Copper, mv: Copper, qty: u64) -> PriceQuote {
        PriceQuote {
            item_id: item,
            variant: String::new(),
            min_buyout: min,
            market_value: mv,
            median: mv,
            quantity: qty,
            auctions: 1,
            sold_per_day: Some(100.0),
            change_24h: None,
            depth: vec![],
        }
    }

    fn book(quotes: Vec<PriceQuote>, items: Vec<ItemInfo>) -> PriceBook {
        let s = MarketSnapshot {
            market: MarketKey::new(Region::Eu, "normal", House::Alliance),
            source: SourceKind::Demo,
            taken_at: 0,
            quotes,
        };
        PriceBook::new(&s, &items, FeeSchedule::FACTION)
    }

    #[test]
    fn acquisition_prefers_vendor_when_cheaper() {
        let mut vial = ItemInfo::named(3371, "Empty Vial");
        vial.sold_by_vendor = true;
        vial.vendor_buy = Some(4);
        let b = book(vec![quote(3371, 10, 12, 100)], vec![vial]);
        let a = b.acquire(3371, 10).unwrap();
        assert_eq!(a.total, 40);
        assert_eq!(a.source, PriceSource::Vendor);
    }

    #[test]
    fn owned_vendor_reagents_are_worth_at_most_the_vendor_price() {
        // Vials sell for 30c at auction but a vendor sells them for 4c: one
        // in the bank is worth 4c to a craft, not 30c.
        let mut vial = ItemInfo::named(3371, "Empty Vial");
        vial.vendor_buy = Some(4);
        vial.sold_by_vendor = true;
        let b = book(vec![quote(3371, 30, 30, 500)], vec![vial]);
        assert_eq!(b.opportunity_value(3371), Some(4));
        let b = book(vec![quote(1, 30, 30, 500)], vec![]);
        assert!(b.opportunity_value(1).unwrap() > 4, "no vendor: what selling nets");
    }

    #[test]
    fn acquisition_walks_depth() {
        let mut q = quote(1, 10, 12, 10);
        q.depth = vec![PriceLevel { price: 10, quantity: 5 }, PriceLevel { price: 20, quantity: 5 }];
        let b = book(vec![q], vec![]);
        assert_eq!(b.acquire(1, 7).unwrap().total, 90);
        assert_eq!(b.acquire(1, 7).unwrap().source, PriceSource::OrderBook);
        assert!(b.acquire(1, 11).is_none());
    }

    #[test]
    fn acquisition_without_depth_is_conservative() {
        let b = book(vec![quote(1, 10, 12, 10)], vec![]);
        assert_eq!(b.acquire(1, 5).unwrap().total, 60);
        assert!(b.acquire(1, 50).is_none());
        assert!(b.acquire(2, 1).is_none());
    }

    #[test]
    fn sell_price_strategies() {
        let b = book(vec![quote(1, 100, 90, 10), quote(2, 100, 150, 10)], vec![]);
        assert_eq!(b.sell_price(1), Some(90));
        assert_eq!(b.sell_price(2), Some(99));
        assert_eq!(b.net_sell_price(2), Some(95));
        let b = b.with_strategy(SellStrategy::MarketValue);
        assert_eq!(b.sell_price(2), Some(150));
    }

    #[test]
    fn a_lone_listing_far_above_the_usual_price_is_not_the_sale_price() {
        // The house's only Elixir of Fire Power: 40 at 1g 10s 99c, when it
        // sold for about 72c all week (seen live on 8 December 2026).
        let mut q = quote(6373, 11_099, 11_099, 40);
        q.change_24h = Some(21_662.7);
        let b = book(vec![q.clone()], vec![]);
        assert_eq!(b.usual(6373), Some(51), "a day ago, from the 24-hour change");
        assert_eq!(b.sell_price(6373), Some(77));
        assert!(b.above_usual(6373));
        let b = b.with_usual(HashMap::from([(6373, 72)]));
        assert_eq!(b.usual(6373), Some(72), "the house's own history first");
        assert_eq!(b.sell_price(6373), Some(108));
        assert_eq!(b.net_sell_price(6373), Some(103));
        // Within half again the usual price, today's price stands.
        let b = book(vec![quote(1, 100, 100, 10)], vec![]).with_usual(HashMap::from([(1, 80)]));
        assert_eq!(b.sell_price(1), Some(99));
        assert!(!b.above_usual(1));
        // A price that fell, or no history at all, changes nothing.
        let mut q = quote(2, 100, 100, 10);
        q.change_24h = Some(-40.0);
        assert_eq!(book(vec![q], vec![]).sell_price(2), Some(99));
        assert_eq!(book(vec![quote(3, 100, 100, 10)], vec![]).usual(3), None);
    }

    #[test]
    fn sell_through_is_bounded() {
        let b = book(vec![quote(1, 10, 10, 0)], vec![]);
        assert!((b.sell_through(1) - 0.95).abs() < 1e-9);
        assert!((b.sell_through(42) - 0.5).abs() < 1e-9);
    }
}
