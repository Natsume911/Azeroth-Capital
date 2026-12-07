//! Sales inference from consecutive auction scans.
//!
//! No public source reports actual sales: the official API only lists open
//! auctions. Sales are inferred the way the established tools do it, by
//! comparing two scans of the same house:
//!
//! * an auction that **disappears** although it could not yet have expired
//!   (its `time_left` band guarantees more remaining time than elapsed
//!   between the scans) was bought — or cancelled by its owner, which we
//!   cannot tell apart and accept as noise;
//! * an auction whose **quantity drops** (partial commodity purchase) sold
//!   the difference.
//!
//! Auctions whose band allowed them to expire are ignored, so the estimate
//! is a conservative lower bound of real volume.

use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashMap};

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
    if elapsed_secs <= 0 || elapsed_secs >= TimeLeft::VeryLong.min_remaining_secs() {
        return Vec::new();
    }
    let now: HashMap<u64, &RawAuction> = current.iter().map(|a| (a.id, a)).collect();
    let mut out: BTreeMap<ItemId, (u64, Copper)> = BTreeMap::new();
    for a in previous {
        if !a.variant.is_empty() || a.unit_price <= 0 {
            continue;
        }
        let sold = match now.get(&a.id) {
            Some(c) if c.quantity < a.quantity => a.quantity - c.quantity,
            Some(_) => 0,
            None if a.time_left.min_remaining_secs() > elapsed_secs => a.quantity,
            None => 0,
        };
        if sold > 0 {
            let e = out.entry(a.item_id).or_insert((0, 0));
            e.0 += sold;
            e.1 = e.1.saturating_add(a.unit_price.saturating_mul(sold as Copper));
        }
    }
    out.into_iter().map(|(item_id, (units, value))| SalesEstimate { item_id, units, value }).collect()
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
    let now: std::collections::HashSet<u64> = current.iter().map(|a| a.id).collect();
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
            a(1, 10, 5, 100, TimeLeft::VeryLong), // gone → sold
            a(2, 10, 20, 90, TimeLeft::Long),     // 20 → 15: 5 sold
            a(3, 10, 1, 80, TimeLeft::Short),     // gone but may have expired
            a(4, 11, 1, 1_000, TimeLeft::Medium), // gone, 1 h elapsed > 30 min: ambiguous
            a(5, 12, 3, 0, TimeLeft::Long),       // bid-only, ignored
        ];
        let curr = vec![a(2, 10, 15, 90, TimeLeft::Long)];
        let s = infer_sales(&prev, &curr, 3_600);
        assert_eq!(s, vec![SalesEstimate { item_id: 10, units: 10, value: 5 * 100 + 5 * 90 }]);
        let short_gap = infer_sales(&prev, &curr, 600);
        assert_eq!(short_gap.iter().find(|e| e.item_id == 11).map(|e| e.units), Some(1));
        assert!(infer_sales(&prev, &curr, 0).is_empty());
        assert!(infer_sales(&prev, &curr, 13 * 3_600).is_empty());
    }

    #[test]
    fn deduplicates() {
        let mut v = vec![a(1, 1, 1, 1, TimeLeft::Long), a(1, 1, 1, 1, TimeLeft::Long), a(2, 1, 1, 1, TimeLeft::Long)];
        dedup_auctions(&mut v);
        assert_eq!(v.len(), 2);
    }
}
