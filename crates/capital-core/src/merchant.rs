//! What merchants sell, as the addon saw it, and the two trades it enables:
//! auction listings below what a vendor pays (instant, no auction cut) and
//! the gold value of a Merchant's Favor point.

use serde::{Deserialize, Serialize};

use crate::money::Copper;
use crate::pricing::PriceBook;
use crate::{ItemId, Timestamp};

/// One line of a merchant's inventory.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct MerchantOffer {
    pub npc_id: u32,
    pub merchant: String,
    /// `alliance` / `horde` of the character who saw it.
    pub faction: Option<String>,
    pub item_id: ItemId,
    /// Gold price of one purchase (`stack` units).
    pub price: Option<Copper>,
    pub stack: u32,
    /// Limited supply; `None` when unlimited.
    pub available: Option<u32>,
    /// Merchant's Favor cost of one purchase.
    pub favor: Option<u32>,
    pub seen_at: Timestamp,
}

/// Auction listings cheaper than what a vendor pays for the item.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct VendorFlip {
    pub item_id: ItemId,
    pub name: String,
    pub vendor_sell: Copper,
    /// Units listed below the vendor price (at least the cheapest auction
    /// when the order book's depth is unknown).
    pub quantity: u64,
    pub cost: Copper,
    pub profit: Copper,
    /// Highest unit price worth paying.
    pub max_unit: Copper,
}

/// Finds listings to buy and sell straight to a vendor. `vendor_sell`
/// gives the vendor price of an item; `min_profit` filters out crumbs.
pub fn vendor_flips(book: &PriceBook, vendor_sell: impl Fn(ItemId) -> Option<Copper>, min_profit: Copper) -> Vec<VendorFlip> {
    let mut out = Vec::new();
    for q in book.quotes().filter(|q| q.is_base()) {
        let Some(vs) = vendor_sell(q.item_id).filter(|v| *v > 0) else { continue };
        if q.min_buyout >= vs {
            continue;
        }
        let (mut quantity, mut cost) = (0u64, 0i64);
        if q.depth.is_empty() {
            // Only the cheapest price is known: count one auction's worth.
            let units = (q.quantity / u64::from(q.auctions.max(1))).max(1);
            quantity = units;
            cost = q.min_buyout.saturating_mul(units as i64);
        } else {
            for level in q.depth.iter().filter(|l| l.price < vs) {
                quantity += level.quantity;
                cost = cost.saturating_add(level.price.saturating_mul(level.quantity as i64));
            }
        }
        let profit = vs.saturating_mul(quantity as i64) - cost;
        if quantity == 0 || profit < min_profit {
            continue;
        }
        out.push(VendorFlip { item_id: q.item_id, name: book.name(q.item_id), vendor_sell: vs, quantity, cost, profit, max_unit: vs - 1 });
    }
    out.sort_by_key(|f| std::cmp::Reverse(f.profit));
    out
}

/// How much gold one Favor point is worth through each tradeable reward.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct FavorValue {
    pub item_id: ItemId,
    pub name: String,
    pub favor: u32,
    pub stack: u32,
    /// What selling the reward fetches, after the auction cut.
    pub sale_value: Copper,
    pub gold_per_favor: Copper,
    pub sold_per_day: Option<f64>,
    pub merchant: String,
}

/// Values the Favor rewards that can be sold (`tradeable`) at their
/// conservative sale price, best first.
pub fn favor_values(book: &PriceBook, offers: &[MerchantOffer], tradeable: impl Fn(ItemId) -> bool) -> Vec<FavorValue> {
    let mut out: Vec<FavorValue> = Vec::new();
    for o in offers {
        let Some(favor) = o.favor.filter(|f| *f > 0) else { continue };
        if !tradeable(o.item_id) || out.iter().any(|v| v.item_id == o.item_id) {
            continue;
        }
        let Some(net) = book.net_sell_price(o.item_id) else { continue };
        let sale_value = net.saturating_mul(i64::from(o.stack.max(1)));
        out.push(FavorValue {
            item_id: o.item_id,
            name: book.name(o.item_id),
            favor,
            stack: o.stack.max(1),
            sale_value,
            gold_per_favor: sale_value / i64::from(favor),
            sold_per_day: book.quote(o.item_id).and_then(|q| q.sold_per_day),
            merchant: o.merchant.clone(),
        });
    }
    out.sort_by_key(|v| std::cmp::Reverse(v.gold_per_favor));
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::auctions::{aggregate, Listing, MarketSnapshot, SourceKind};
    use crate::fees::FeeSchedule;
    use crate::item::ItemInfo;
    use crate::market::{House, MarketKey, Region};

    fn book() -> PriceBook {
        let l = |item_id, quantity, unit_buyout| Listing { item_id, variant: String::new(), quantity, unit_buyout };
        let listings = vec![l(1, 5, 80), l(1, 3, 95), l(1, 10, 130), l(2, 1, 5_000), l(3, 20, 400)];
        let snap = MarketSnapshot { market: MarketKey::new(Region::Eu, "normal", House::Alliance), source: SourceKind::Blizzard, taken_at: 0, quotes: aggregate(&listings) };
        let items: Vec<ItemInfo> = [(1, "Linen Shirt"), (2, "Goggles"), (3, "Receipt")].into_iter().map(|(i, n)| ItemInfo::named(i, n)).collect();
        PriceBook::new(&snap, &items, FeeSchedule::FACTION)
    }

    #[test]
    fn listings_below_the_vendor_price() {
        let b = book();
        let flips = vendor_flips(&b, |id| (id == 1).then_some(100).or((id == 2).then_some(1_000)), 1);
        assert_eq!(flips.len(), 1, "the goggles sell to the vendor for less than their price");
        let f = &flips[0];
        assert_eq!((f.quantity, f.cost, f.profit, f.max_unit), (8, 5 * 80 + 3 * 95, 8 * 100 - (5 * 80 + 3 * 95), 99));
        assert!(vendor_flips(&b, |_| Some(100), 1_000).is_empty(), "crumbs filtered");
    }

    #[test]
    fn favor_is_worth_the_best_tradeable_reward() {
        let b = book();
        let offer = |item_id, favor, stack| MerchantOffer {
            npc_id: 1,
            merchant: "Supply Officer".into(),
            faction: None,
            item_id,
            price: None,
            stack,
            available: None,
            favor: Some(favor),
            seen_at: 0,
        };
        let v = favor_values(&b, &[offer(3, 15, 1), offer(2, 1_000, 1), offer(1, 0, 1), offer(3, 15, 1)], |id| id != 2);
        assert_eq!(v.len(), 1, "bound rewards and zero costs skipped, duplicates once");
        assert_eq!(v[0].item_id, 3);
        assert_eq!(v[0].gold_per_favor, b.net_sell_price(3).unwrap() / 15);
    }
}
