//! Auction listings, price quotes and market snapshots.
//!
//! Sources deliver either raw listings (the official API: one record per
//! auction) or pre-aggregated statistics (community APIs). Both end up as a
//! [`MarketSnapshot`]: one [`PriceQuote`] per item and variant.
//!
//! When raw listings are available the engine computes its own statistics
//! with [`aggregate`], so the numbers are reproducible and independent of
//! any third party.

use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

use crate::market::MarketKey;
use crate::money::Copper;
use crate::{ItemId, Timestamp};

/// One auction as seen in a scan: `quantity` units at `unit_buyout` each.
/// Bid-only auctions (no buyout) are not listings for our purposes.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Listing {
    pub item_id: ItemId,
    /// Empty for the base item; otherwise a stable key for random-suffix or
    /// bonus variants ("of the Bear"…), which must never be priced as the
    /// base item.
    #[serde(default)]
    pub variant: String,
    pub quantity: u64,
    pub unit_buyout: Copper,
}

/// A price level of the order book: `quantity` units available at `price`.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct PriceLevel {
    pub price: Copper,
    pub quantity: u64,
}

/// Market statistics for one item (and variant) in one snapshot.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct PriceQuote {
    pub item_id: ItemId,
    #[serde(default)]
    pub variant: String,
    /// Lowest buyout per unit.
    pub min_buyout: Copper,
    /// Robust "fair" price per unit: weighted mean of the cheapest part of
    /// the order book with outliers removed (see [`market_value`]).
    pub market_value: Copper,
    /// Quantity-weighted median of all listed units.
    pub median: Copper,
    /// Total units listed.
    pub quantity: u64,
    /// Number of auctions.
    pub auctions: u32,
    /// Estimated units sold per day, when a source provides it.
    #[serde(default)]
    pub sold_per_day: Option<f64>,
    /// Change of the minimum price over 24 h, percent, when provided.
    #[serde(default)]
    pub change_24h: Option<f64>,
    /// Share of the listings that sell (0 to 1), from sales the source
    /// knows of (the region's, through the price feed), when provided.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub sale_rate: Option<f64>,
    /// Average price actually paid per unit in the region lately, when
    /// provided: the one price in the feed that comes from sales rather
    /// than from what sellers ask.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub avg_sale: Option<Copper>,
    /// Cheapest price levels (at most [`DEPTH_LEVELS`]), when raw listings
    /// were available. Lets the planner price large purchases exactly.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub depth: Vec<PriceLevel>,
}

impl PriceQuote {
    pub fn is_base(&self) -> bool {
        self.variant.is_empty()
    }

    /// The quote without the units of `others` (the player's own listings
    /// of the item: price and units). With the order book's depth they are
    /// taken out level by level; without it, a cheapest price that is one
    /// of the player's is no competitor to a listing at `ours`, so the
    /// market's minimum becomes that price.
    pub fn without_own(&self, others: &[(Copper, u64)], ours: Copper) -> PriceQuote {
        let mut q = self.clone();
        if others.is_empty() {
            return q;
        }
        if q.depth.is_empty() {
            if others.iter().any(|(p, _)| *p == q.min_buyout) && q.min_buyout < ours {
                q.min_buyout = ours;
            }
            return q;
        }
        for (price, n) in others {
            if let Some(level) = q.depth.iter_mut().find(|l| l.price == *price) {
                level.quantity = level.quantity.saturating_sub(*n);
            }
        }
        q.depth.retain(|l| l.quantity > 0);
        if let Some(first) = q.depth.iter().map(|l| l.price).min() {
            q.min_buyout = first;
        }
        q
    }
}

/// Where a snapshot came from.
#[derive(Clone, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SourceKind {
    /// Official Blizzard Game Data API, raw listings aggregated locally.
    Blizzard,
    /// Umbral Market community API (pre-aggregated).
    Umbral,
    /// The player's own in-game scan through the addon.
    AddonScan,
    /// Imported from a file.
    Import,
    /// Synthetic demonstration data.
    Demo,
}

impl SourceKind {
    pub fn as_str(&self) -> &'static str {
        match self {
            SourceKind::Blizzard => "blizzard",
            SourceKind::Umbral => "umbral",
            SourceKind::AddonScan => "addon_scan",
            SourceKind::Import => "import",
            SourceKind::Demo => "demo",
        }
    }

    pub fn parse(s: &str) -> Option<SourceKind> {
        Some(match s {
            "blizzard" => SourceKind::Blizzard,
            "umbral" => SourceKind::Umbral,
            "addon_scan" => SourceKind::AddonScan,
            "import" => SourceKind::Import,
            "demo" => SourceKind::Demo,
            _ => return None,
        })
    }

    /// Human attribution line shown next to the data, as required by the
    /// sources' terms.
    pub fn attribution(&self) -> &'static str {
        match self {
            SourceKind::Blizzard => "Data: Blizzard Entertainment Game Data API",
            SourceKind::Umbral => "Data by Umbral Market",
            SourceKind::AddonScan => "Data: your in-game scan",
            SourceKind::Import => "Data: imported file",
            SourceKind::Demo => "DEMO — synthetic data",
        }
    }
}

/// One UTC day of an item at a house, as a source that keeps daily candles
/// gives it (auctionhouse.tk.gg): prices per unit in copper.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct DayCandle {
    /// The start of the day (00:00 UTC).
    pub day: Timestamp,
    pub open: Option<Copper>,
    pub high: Option<Copper>,
    pub low: Option<Copper>,
    pub close: Option<Copper>,
    /// Units traded (`None`: no hour of the day could be compared).
    pub vol: Option<u64>,
    pub value: Option<Copper>,
    /// Mean units listed.
    pub listed: Option<u64>,
    /// Hourly snapshots of the day with the item listed.
    pub hours: u32,
    /// Confirmed units (`None` for the days before the source's current
    /// rules of inference).
    pub sure: Option<u64>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct MarketSnapshot {
    pub market: MarketKey,
    pub source: SourceKind,
    /// When the source produced the data (not when we downloaded it).
    pub taken_at: Timestamp,
    pub quotes: Vec<PriceQuote>,
}

impl MarketSnapshot {
    /// Base-item quotes indexed by item id (variants excluded).
    pub fn base_quotes(&self) -> BTreeMap<ItemId, &PriceQuote> {
        let mut map = BTreeMap::new();
        for q in self.quotes.iter().filter(|q| q.is_base()) {
            map.entry(q.item_id)
                .and_modify(|old: &mut &PriceQuote| {
                    if q.min_buyout < old.min_buyout {
                        *old = q;
                    }
                })
                .or_insert(q);
        }
        map
    }

    pub fn age(&self, now: Timestamp) -> i64 {
        (now - self.taken_at).max(0)
    }
}

/// How many price levels are kept per item in [`PriceQuote::depth`].
pub const DEPTH_LEVELS: usize = 24;

/// Aggregates raw listings into one quote per (item, variant).
/// Listings with zero quantity or non-positive price are ignored.
pub fn aggregate(listings: &[Listing]) -> Vec<PriceQuote> {
    let mut books: BTreeMap<(ItemId, &str), BTreeMap<Copper, (u64, u32)>> = BTreeMap::new();
    for l in listings {
        if l.quantity == 0 || l.unit_buyout <= 0 {
            continue;
        }
        let level = books
            .entry((l.item_id, l.variant.as_str()))
            .or_default()
            .entry(l.unit_buyout)
            .or_insert((0, 0));
        level.0 = level.0.saturating_add(l.quantity);
        level.1 = level.1.saturating_add(1);
    }
    books
        .into_iter()
        .map(|((item_id, variant), book)| {
            let levels: Vec<PriceLevel> =
                book.iter().map(|(p, (q, _))| PriceLevel { price: *p, quantity: *q }).collect();
            let quantity: u64 = levels.iter().map(|l| l.quantity).sum();
            let auctions: u32 = book.values().map(|(_, n)| *n).sum();
            PriceQuote {
                item_id,
                variant: variant.to_string(),
                min_buyout: levels[0].price,
                market_value: market_value(&levels),
                median: weighted_percentile(&levels, 0.5),
                quantity,
                auctions,
                sold_per_day: None,
                change_24h: None,
                sale_rate: None,
                avg_sale: None,
                depth: levels.into_iter().take(DEPTH_LEVELS).collect(),
            }
        })
        .collect()
}

/// Robust fair price from an ascending order book.
///
/// 1. Take the cheapest 15 % of listed units (at least one unit); keep
///    extending up to 30 % while each next price is within +20 % of the
///    previous one. This ignores the long tail of overpriced listings.
/// 2. Compute the weighted mean and standard deviation of that slice and
///    drop units priced above mean + 1.5 σ (a lone cheap-then-expensive
///    jump).
/// 3. Return the weighted mean of what remains, rounded to copper.
///
/// The result is always between the minimum price and the most expensive
/// price included in the slice.
pub fn market_value(levels: &[PriceLevel]) -> Copper {
    if levels.is_empty() {
        return 0;
    }
    let total: u64 = levels.iter().map(|l| l.quantity).sum();
    if total == 0 {
        return levels[0].price;
    }
    let floor_units = ((total as f64) * 0.15).ceil().max(1.0) as u64;
    let cap_units = ((total as f64) * 0.30).ceil().max(1.0) as u64;

    let mut slice: Vec<(f64, f64)> = Vec::new(); // (price, units)
    let mut taken = 0u64;
    let mut prev_price: Option<Copper> = None;
    for l in levels {
        if taken >= cap_units {
            break;
        }
        if taken >= floor_units {
            if let Some(p) = prev_price {
                if (l.price as f64) > (p as f64) * 1.2 {
                    break;
                }
            }
        }
        let units = l.quantity.min(cap_units - taken);
        slice.push((l.price as f64, units as f64));
        taken += units;
        prev_price = Some(l.price);
    }

    let (mean, sd) = weighted_mean_sd(&slice);
    let limit = mean + 1.5 * sd;
    let kept: Vec<(f64, f64)> = slice.iter().copied().filter(|(p, _)| *p <= limit + 1e-9).collect();
    let (mean, _) = weighted_mean_sd(if kept.is_empty() { &slice } else { &kept });
    mean.round() as Copper
}

fn weighted_mean_sd(points: &[(f64, f64)]) -> (f64, f64) {
    let w: f64 = points.iter().map(|(_, u)| u).sum();
    if w <= 0.0 {
        return (0.0, 0.0);
    }
    let mean = points.iter().map(|(p, u)| p * u).sum::<f64>() / w;
    let var = points.iter().map(|(p, u)| u * (p - mean).powi(2)).sum::<f64>() / w;
    (mean, var.sqrt())
}

/// Quantity-weighted percentile (0.0–1.0) of an ascending order book.
pub fn weighted_percentile(levels: &[PriceLevel], pct: f64) -> Copper {
    let total: u64 = levels.iter().map(|l| l.quantity).sum();
    if total == 0 {
        return levels.first().map(|l| l.price).unwrap_or(0);
    }
    let target = ((total as f64) * pct.clamp(0.0, 1.0)).ceil().max(1.0) as u64;
    let mut seen = 0u64;
    for l in levels {
        seen += l.quantity;
        if seen >= target {
            return l.price;
        }
    }
    levels.last().map(|l| l.price).unwrap_or(0)
}

/// Exact cost of buying `quantity` units by walking the order book from the
/// cheapest level. Returns `None` if the book is too thin.
pub fn cost_to_buy(levels: &[PriceLevel], quantity: u64) -> Option<Copper> {
    let mut remaining = quantity;
    let mut cost: Copper = 0;
    for l in levels {
        if remaining == 0 {
            break;
        }
        let take = remaining.min(l.quantity);
        cost = cost.saturating_add(crate::money::times(l.price, take));
        remaining -= take;
    }
    (remaining == 0).then_some(cost)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn l(item: ItemId, q: u64, p: Copper) -> Listing {
        Listing { item_id: item, variant: String::new(), quantity: q, unit_buyout: p }
    }

    #[test]
    fn aggregates_listings() {
        let quotes = aggregate(&[
            l(1, 20, 100),
            l(1, 20, 100),
            l(1, 10, 120),
            l(1, 50, 400),
            l(2, 0, 50),
            l(2, 5, 0),
            Listing { item_id: 1, variant: "suffix:5".into(), quantity: 1, unit_buyout: 9_999 },
        ]);
        assert_eq!(quotes.len(), 2, "item 2 has no valid listing");
        let base = quotes.iter().find(|q| q.is_base()).unwrap();
        assert_eq!(base.min_buyout, 100);
        assert_eq!(base.quantity, 100);
        assert_eq!(base.auctions, 4);
        assert_eq!(base.median, 120);
        assert_eq!(base.market_value, 100, "cheap slice only: 30 units of 100");
        assert_eq!(base.depth.len(), 3);
        let variant = quotes.iter().find(|q| !q.is_base()).unwrap();
        assert_eq!(variant.min_buyout, 9_999);
    }

    #[test]
    fn market_value_ignores_expensive_tail() {
        let levels = vec![
            PriceLevel { price: 100, quantity: 10 },
            PriceLevel { price: 110, quantity: 10 },
            PriceLevel { price: 115, quantity: 10 },
            PriceLevel { price: 10_000, quantity: 70 },
        ];
        let mv = market_value(&levels);
        assert!((100..=115).contains(&mv), "{mv}");
    }

    #[test]
    fn market_value_single_unit() {
        assert_eq!(market_value(&[PriceLevel { price: 42, quantity: 1 }]), 42);
        assert_eq!(market_value(&[]), 0);
    }

    #[test]
    fn walks_the_book() {
        let levels = vec![PriceLevel { price: 10, quantity: 5 }, PriceLevel { price: 20, quantity: 5 }];
        assert_eq!(cost_to_buy(&levels, 7), Some(90));
        assert_eq!(cost_to_buy(&levels, 10), Some(150));
        assert_eq!(cost_to_buy(&levels, 11), None);
        assert_eq!(cost_to_buy(&levels, 0), Some(0));
    }

    #[test]
    fn base_quotes_prefers_cheapest_duplicate() {
        let m = MarketKey::new(crate::market::Region::Eu, "normal", crate::market::House::Alliance);
        let mut a = aggregate(&[l(1, 1, 50)]).remove(0);
        let mut b = a.clone();
        b.min_buyout = 40;
        a.variant.clear();
        let s = MarketSnapshot { market: m, source: SourceKind::Demo, taken_at: 0, quotes: vec![a, b] };
        assert_eq!(s.base_quotes()[&1].min_buyout, 40);
    }
}
