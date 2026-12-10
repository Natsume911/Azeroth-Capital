//! Sales inference from consecutive auction scans.
//!
//! No public source reports actual sales: the official API only lists open
//! auctions. Sales are inferred the way the established tools do it, by
//! comparing two scans of the same house:
//!
//! * an auction that **disappears** although it could not yet have expired
//!   (its `time_left` band guarantees more remaining time than elapsed
//!   between the scans) was bought, or cancelled by its owner. The two are
//!   told apart where the order book allows it:
//!   - buyers take the cheapest first (for stackable goods the game gives
//!     no choice), so an auction that went while a **cheaper one of the
//!     same item stood through the whole interval** was not bought: it was
//!     withdrawn;
//!   - an auction that went while a **new one of the same item, same
//!     quantity and a lower price** appeared was posted again by its owner
//!     under the competition (each new auction explains one).
//!
//!   Neither is counted;
//! * an auction whose **quantity drops** (partial commodity purchase) sold
//!   the difference.
//!
//! What cannot be told apart stays counted: the cheapest auction of an item
//! withdrawn and not posted again reads as a sale, and so does one posted
//! again in another quantity. Auctions whose band allowed them to expire
//! are ignored. Without the two rules every seller who cancels to undercut
//! would count as a buyer: a contested item would look far more wanted than
//! it is, and one that only its sellers keep reposting would look alive.

use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashMap, HashSet};

use crate::money::Copper;
use crate::ItemId;

/// Remaining-time band reported by the API.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "SCREAMING_SNAKE_CASE")]
pub enum TimeLeft {
    /// Under 30 minutes.
    Short,
    /// 30 minutes to 2 hours.
    Medium,
    /// 2 to 12 hours.
    Long,
    /// Over 12 hours.
    VeryLong,
}

impl TimeLeft {
    pub fn parse(s: &str) -> Option<TimeLeft> {
        Some(match s {
            "SHORT" => TimeLeft::Short,
            "MEDIUM" => TimeLeft::Medium,
            "LONG" => TimeLeft::Long,
            "VERY_LONG" => TimeLeft::VeryLong,
            _ => return None,
        })
    }

    pub fn as_str(self) -> &'static str {
        match self {
            TimeLeft::Short => "SHORT",
            TimeLeft::Medium => "MEDIUM",
            TimeLeft::Long => "LONG",
            TimeLeft::VeryLong => "VERY_LONG",
        }
    }

    /// Guaranteed minimum remaining time, seconds.
    pub fn min_remaining_secs(self) -> i64 {
        match self {
            TimeLeft::Short => 0,
            TimeLeft::Medium => 30 * 60,
            TimeLeft::Long => 2 * 3_600,
            TimeLeft::VeryLong => 12 * 3_600,
        }
    }
}

/// One auction of a raw scan.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct RawAuction {
    pub id: u64,
    pub item_id: ItemId,
    #[serde(default)]
    pub variant: String,
    pub quantity: u64,
    /// Buyout per unit; 0 for bid-only auctions.
    pub unit_price: Copper,
    pub time_left: TimeLeft,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct SalesEstimate {
    pub item_id: ItemId,
    pub units: u64,
    /// Total value of the inferred sales at listing prices.
    pub value: Copper,
}

/// Infers base-item sales between two scans `elapsed_secs` apart.
/// Returns an empty list when the gap is not positive or longer than 12 h
/// (beyond the longest guarantee nothing can be inferred).
pub fn infer_sales(previous: &[RawAuction], current: &[RawAuction], elapsed_secs: i64) -> Vec<SalesEstimate> {
    let mut out: BTreeMap<ItemId, (u64, Copper)> = BTreeMap::new();
    for m in movements(previous, current, elapsed_secs) {
        if m.sold > 0 {
            let e = out.entry(m.item_id).or_insert((0, 0));
            e.0 += m.sold;
            e.1 = e.1.saturating_add(m.sold_value);
        }
    }
    out.into_iter().map(|(item_id, (units, value))| SalesEstimate { item_id, units, value }).collect()
}

/// What left the book of one item between two scans.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Movement {
    pub item_id: ItemId,
    /// Units bought.
    pub sold: u64,
    /// Their value at listing prices.
    pub sold_value: Copper,
    /// Units of auctions withdrawn by their owners: gone with time left
    /// while a cheaper auction of the same item stayed, or posted again
    /// cheaper in the same quantity.
    pub withdrawn: u64,
}

/// Sales and withdrawals of every base item between two scans
/// `elapsed_secs` apart, by item id. Empty when the gap is not positive or
/// longer than 12 h.
pub fn movements(previous: &[RawAuction], current: &[RawAuction], elapsed_secs: i64) -> Vec<Movement> {
    let mut out: BTreeMap<ItemId, Movement> = BTreeMap::new();
    for (a, sold, withdrawn) in fates(previous, current, elapsed_secs) {
        let m = out.entry(a.item_id).or_insert(Movement { item_id: a.item_id, sold: 0, sold_value: 0, withdrawn: 0 });
        m.sold += sold;
        m.sold_value = m.sold_value.saturating_add(a.unit_price.saturating_mul(sold as Copper));
        m.withdrawn += withdrawn;
    }
    out.into_values().collect()
}

/// The ids of the auctions that went with time left between two scans and
/// were withdrawn by their owners by the rules above (a cheaper one of the
/// same item stood the whole time, or the same units came back cheaper):
/// not bought.
pub fn withdrawn_ids(previous: &[RawAuction], current: &[RawAuction], elapsed_secs: i64) -> HashSet<u64> {
    let now: HashSet<u64> = current.iter().map(|a| a.id).collect();
    fates(previous, current, elapsed_secs).into_iter().filter(|(a, _, w)| *w > 0 && !now.contains(&a.id)).map(|(a, _, _)| a.id).collect()
}

/// What each base auction of the scan before did by the next: units
/// bought, units withdrawn (only those that moved).
fn fates<'a>(previous: &'a [RawAuction], current: &[RawAuction], elapsed_secs: i64) -> Vec<(&'a RawAuction, u64, u64)> {
    if elapsed_secs <= 0 || elapsed_secs >= TimeLeft::VeryLong.min_remaining_secs() {
        return Vec::new();
    }
    let counts = |a: &RawAuction| a.variant.is_empty() && a.unit_price > 0;
    let now: HashMap<u64, &RawAuction> = current.iter().map(|a| (a.id, a)).collect();
    let before: HashSet<u64> = previous.iter().map(|a| a.id).collect();
    // The cheapest auction of each item that was there at both ends: it
    // stood in the book the whole time (an id never comes back), so nothing
    // dearer than it can have been bought before it.
    let mut stayed: HashMap<ItemId, Copper> = HashMap::new();
    for a in previous.iter().filter(|a| counts(a)) {
        if now.get(&a.id).is_some_and(|c| c.quantity > 0) {
            stayed.entry(a.item_id).and_modify(|p| *p = (*p).min(a.unit_price)).or_insert(a.unit_price);
        }
    }
    // New auctions by item and quantity, prices ascending: each can be the
    // repost of one auction that went.
    let mut posted: HashMap<(ItemId, u64), Vec<Copper>> = HashMap::new();
    for a in current.iter().filter(|a| counts(a) && !before.contains(&a.id)) {
        posted.entry((a.item_id, a.quantity)).or_default().push(a.unit_price);
    }
    for prices in posted.values_mut() {
        prices.sort_unstable();
    }

    let mut out: Vec<(&RawAuction, u64, u64)> = Vec::new();
    // Gone with time left and nothing cheaper standing: sold, or posted again.
    let mut open: Vec<&RawAuction> = Vec::new();
    for a in previous.iter().filter(|a| counts(a)) {
        match now.get(&a.id) {
            Some(c) if c.quantity < a.quantity => out.push((a, a.quantity - c.quantity, 0)),
            Some(_) => {}
            None if a.time_left.min_remaining_secs() > elapsed_secs => {
                if stayed.get(&a.item_id).is_some_and(|cheaper| a.unit_price > *cheaper) {
                    out.push((a, 0, a.quantity));
                } else {
                    open.push(a);
                }
            }
            None => {}
        }
    }
    // The dearest first, each taking the dearest new auction under its own
    // price: the cheapest that went, the likeliest real sales, are the last
    // to be explained away.
    open.sort_by(|a, b| b.unit_price.cmp(&a.unit_price).then(a.id.cmp(&b.id)));
    for a in open {
        let repost = posted.get_mut(&(a.item_id, a.quantity)).and_then(|prices| {
            let under = prices.partition_point(|p| *p < a.unit_price);
            (under > 0).then(|| prices.remove(under - 1))
        });
        match repost {
            Some(_) => out.push((a, 0, a.quantity)),
            None => out.push((a, a.quantity, 0)),
        }
    }
    out
}

/// Why two consecutive scans must not be compared, if they must not: a
/// partial or empty response, or a reset (weekly maintenance returns
/// auctions to their sellers) would read as a flood of sales.
pub fn scan_anomaly(previous: &[RawAuction], current: &[RawAuction]) -> Option<&'static str> {
    if previous.is_empty() {
        return None;
    }
    if current.len() * 2 < previous.len() {
        return Some("partial");
    }
    let now: HashSet<u64> = current.iter().map(|a| a.id).collect();
    let vanished = previous.iter().filter(|a| !now.contains(&a.id)).count();
    // An hour of sales, cancellations and expirations is a few percent of
    // the book; more than a third gone at once is a reset.
    if vanished * 3 > previous.len() {
        return Some("reset");
    }
    None
}

/// Removes duplicate auction ids (the API has been seen returning the same
/// auction twice in one document), keeping the first occurrence.
pub fn dedup_auctions(auctions: &mut Vec<RawAuction>) {
    let mut seen = std::collections::HashSet::with_capacity(auctions.len());
    auctions.retain(|a| seen.insert(a.id));
}

#[cfg(test)]
mod tests {
    use super::*;

    fn a(id: u64, item: ItemId, qty: u64, price: Copper, tl: TimeLeft) -> RawAuction {
        RawAuction { id, item_id: item, variant: String::new(), quantity: qty, unit_price: price, time_left: tl }
    }

    #[test]
    fn anomalous_scans_are_not_compared() {
        let full: Vec<RawAuction> = (0..30).map(|i| a(i, 1, 1, 100, TimeLeft::VeryLong)).collect();
        assert_eq!(scan_anomaly(&full, &full[..20]), None, "a third sold in an hour is a lot but possible");
        assert_eq!(scan_anomaly(&full, &full[..10]), Some("partial"));
        let mut mixed = full[..15].to_vec();
        mixed.extend((100..115).map(|i| a(i, 1, 1, 100, TimeLeft::VeryLong)));
        assert_eq!(scan_anomaly(&full, &mixed), Some("reset"));
        assert_eq!(scan_anomaly(&[], &full), None);
    }

    #[test]
    fn infers_sales_conservatively() {
        let prev = vec![
            a(1, 10, 5, 80, TimeLeft::VeryLong),  // gone, the cheapest → sold
            a(2, 10, 20, 90, TimeLeft::Long),     // 20 → 15: 5 sold
            a(3, 10, 1, 70, TimeLeft::Short),     // gone but may have expired
            a(4, 11, 1, 1_000, TimeLeft::Medium), // gone, 1 h elapsed > 30 min: ambiguous
            a(5, 12, 3, 0, TimeLeft::Long),       // bid-only, ignored
        ];
        let curr = vec![a(2, 10, 15, 90, TimeLeft::Long)];
        let s = infer_sales(&prev, &curr, 3_600);
        assert_eq!(s, vec![SalesEstimate { item_id: 10, units: 10, value: 5 * 80 + 5 * 90 }]);
        let short_gap = infer_sales(&prev, &curr, 600);
        assert_eq!(short_gap.iter().find(|e| e.item_id == 11).map(|e| e.units), Some(1));
        assert!(infer_sales(&prev, &curr, 0).is_empty());
        assert!(infer_sales(&prev, &curr, 13 * 3_600).is_empty());
    }

    #[test]
    fn an_auction_cancelled_to_undercut_is_not_a_sale() {
        // The everyday case: a seller sees a cheaper listing, takes his 200
        // back and posts them again just under it. Nothing was bought.
        let prev = vec![a(1, 10, 200, 1_000, TimeLeft::VeryLong), a(2, 10, 50, 990, TimeLeft::VeryLong)];
        let curr = vec![a(2, 10, 50, 990, TimeLeft::VeryLong), a(3, 10, 200, 980, TimeLeft::VeryLong)];
        assert!(infer_sales(&prev, &curr, 3_600).is_empty());
        assert_eq!(movements(&prev, &curr, 3_600), vec![Movement { item_id: 10, sold: 0, sold_value: 0, withdrawn: 200 }]);

        // The cheaper one sold in part: buyers got as far as its price and
        // no further, so the dearer one was still withdrawn.
        let curr = vec![a(2, 10, 30, 990, TimeLeft::VeryLong)];
        assert_eq!(movements(&prev, &curr, 3_600), vec![Movement { item_id: 10, sold: 20, sold_value: 20 * 990, withdrawn: 200 }]);

        // At the same price as one that stayed it may have sold: counted.
        let prev = vec![a(1, 10, 5, 990, TimeLeft::VeryLong), a(2, 10, 50, 990, TimeLeft::VeryLong)];
        let curr = vec![a(2, 10, 50, 990, TimeLeft::VeryLong)];
        assert_eq!(infer_sales(&prev, &curr, 3_600), vec![SalesEstimate { item_id: 10, units: 5, value: 5 * 990 }]);

        // Nothing cheaper stayed: bought, or withdrawn, and that cannot be
        // told. Counted, the cheapest first as buyers take them.
        let prev = vec![a(1, 10, 5, 1_000, TimeLeft::VeryLong), a(2, 10, 50, 990, TimeLeft::VeryLong), a(3, 10, 9, 1_200, TimeLeft::VeryLong)];
        let curr = vec![a(3, 10, 9, 1_200, TimeLeft::VeryLong)];
        assert_eq!(infer_sales(&prev, &curr, 3_600), vec![SalesEstimate { item_id: 10, units: 55, value: 5 * 1_000 + 50 * 990 }]);

        // Another item's listings, a variant, a new listing of another
        // quantity and a bid-only auction are no reference.
        let mut suffixed = a(7, 10, 1, 10, TimeLeft::VeryLong);
        suffixed.variant = "of the Bear".into();
        let prev = vec![a(1, 10, 5, 1_000, TimeLeft::VeryLong), a(4, 11, 1, 10, TimeLeft::VeryLong), suffixed.clone(), a(8, 10, 1, 0, TimeLeft::VeryLong)];
        let curr = vec![a(4, 11, 1, 10, TimeLeft::VeryLong), suffixed, a(8, 10, 1, 0, TimeLeft::VeryLong), a(9, 10, 6, 900, TimeLeft::VeryLong)];
        assert_eq!(infer_sales(&prev, &curr, 3_600), vec![SalesEstimate { item_id: 10, units: 5, value: 5_000 }]);
    }

    #[test]
    fn an_auction_posted_again_cheaper_is_not_a_sale() {
        // Undercut and answered within the same hour: nothing that was
        // there before is left to compare with, but the same 200 are back
        // under the newcomer.
        let prev = vec![a(1, 10, 200, 1_000, TimeLeft::VeryLong)];
        let curr = vec![a(2, 10, 50, 990, TimeLeft::VeryLong), a(3, 10, 200, 980, TimeLeft::VeryLong)];
        assert_eq!(movements(&prev, &curr, 3_600), vec![Movement { item_id: 10, sold: 0, sold_value: 0, withdrawn: 200 }]);

        // The lone listing of a rare recipe, reposted cheaper every day by
        // its one seller: it never sold.
        let prev = vec![a(1, 20, 1, 500_000, TimeLeft::VeryLong)];
        let curr = vec![a(2, 20, 1, 450_000, TimeLeft::VeryLong)];
        assert!(infer_sales(&prev, &curr, 3_600).is_empty());

        // Posted again dearer, or the same quantity back at the same price
        // from who knows whom: that is what a market looks like after a
        // sale. Counted.
        let curr = vec![a(2, 20, 1, 550_000, TimeLeft::VeryLong)];
        assert_eq!(infer_sales(&prev, &curr, 3_600), vec![SalesEstimate { item_id: 20, units: 1, value: 500_000 }]);
        let curr = vec![a(2, 20, 1, 500_000, TimeLeft::VeryLong)];
        assert_eq!(infer_sales(&prev, &curr, 3_600).len(), 1);

        // One new auction explains one that went, the dearest: of three
        // singles gone and one back cheaper, the two cheapest sold.
        let prev = vec![a(1, 30, 1, 1_000, TimeLeft::VeryLong), a(2, 30, 1, 1_100, TimeLeft::VeryLong), a(3, 30, 1, 1_200, TimeLeft::VeryLong)];
        let curr = vec![a(4, 30, 1, 950, TimeLeft::VeryLong)];
        assert_eq!(movements(&prev, &curr, 3_600), vec![Movement { item_id: 30, sold: 2, sold_value: 2_100, withdrawn: 1 }]);

        // An auction that was already there is nobody's repost.
        let prev = vec![a(1, 40, 5, 1_000, TimeLeft::VeryLong), a(2, 40, 5, 900, TimeLeft::Short)];
        let curr = vec![a(2, 40, 5, 900, TimeLeft::Short)];
        assert_eq!(movements(&prev, &curr, 3_600), vec![Movement { item_id: 40, sold: 0, sold_value: 0, withdrawn: 5 }], "but a cheaper one that stayed still tells");
    }

    #[test]
    fn the_withdrawn_are_named() {
        let prev = vec![a(1, 10, 200, 1_000, TimeLeft::VeryLong), a(2, 10, 50, 990, TimeLeft::VeryLong), a(4, 11, 3, 500, TimeLeft::VeryLong)];
        let curr = vec![a(2, 10, 50, 990, TimeLeft::VeryLong), a(3, 10, 200, 980, TimeLeft::VeryLong)];
        assert_eq!(withdrawn_ids(&prev, &curr, 3_600), [1].into_iter().collect(), "1 went while a cheaper one stood; 4 may have been bought");
        assert!(withdrawn_ids(&prev, &curr, 13 * 3_600).is_empty());
    }

    #[test]
    fn deduplicates() {
        let mut v = vec![a(1, 1, 1, 1, TimeLeft::Long), a(1, 1, 1, 1, TimeLeft::Long), a(2, 1, 1, 1, TimeLeft::Long)];
        dedup_auctions(&mut v);
        assert_eq!(v.len(), 2);
    }
}
