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
//!     under the competition (each new auction explains one);
//!   - for goods sold one by one (gear, recipes: an item never seen in an
//!     auction of more than one unit in either scan), a new auction of the
//!     same item and quantity **at any price** explains one that went: a
//!     seller taking a piece back to post it again, as dear or dearer, is
//!     far likelier than a sale answered within the hour by the same
//!     piece. On four houses of Europe (18 December 2026, one hour, against
//!     auctionhouse.tk.gg's count of the same hour) the price rule alone
//!     counted 1.1 to 1.9 times the source's units of gear and 2.1 to 2.8
//!     times of the other single goods, about 350 items a house selling
//!     where the source saw none; with this rule 0.88 to 0.95 and 1.02 to
//!     1.11, about 10 items. Goods sold in stacks keep the price rule
//!     alone: other sellers post the same stacks at the same price all the
//!     time (with it, their units fell from 0.83-0.97 of the source's to
//!     0.67-0.79).
//!
//!   None is counted;
//! * an auction whose **quantity drops** (partial commodity purchase) sold
//!   the difference.
//!
//! What cannot be told apart stays counted: the cheapest auction of an item
//! withdrawn and not posted again reads as a sale, and so does one posted
//! again in another quantity (or, for goods in stacks, as dear or dearer). Auctions whose band allowed them to expire
//! are ignored. Without the two rules every seller who cancels to undercut
//! would count as a buyer: a contested item would look far more wanted than
//! it is, and one that only its sellers keep reposting would look alive.

use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashMap, HashSet};

use crate::money::Copper;
use crate::{ItemId, Timestamp, DAY};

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

/// Units bought of one item between two scans, and the auctions they were
/// bought from: the sales as events, not units (a stack partly bought is
/// one; a purchase that took several auctions counts each).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct SaleCount {
    pub item_id: ItemId,
    pub units: u64,
    pub auctions: u32,
}

/// [`infer_sales`] with the auctions bought from: by item id, the items
/// that sold.
pub fn sale_counts(previous: &[RawAuction], current: &[RawAuction], elapsed_secs: i64) -> Vec<SaleCount> {
    let mut out: BTreeMap<ItemId, (u64, u32)> = BTreeMap::new();
    for (a, sold, _) in fates(previous, current, elapsed_secs) {
        if sold > 0 {
            let e = out.entry(a.item_id).or_insert((0, 0));
            e.0 += sold;
            e.1 += 1;
        }
    }
    out.into_iter().map(|(item_id, (units, auctions))| SaleCount { item_id, units, auctions }).collect()
}

/// [`infer_sales`] auction by auction: by item id, the unit price of each
/// auction bought from and the units bought from it, the cheapest first.
/// What tells whether a market reset sells at its new level
/// ([`crate::anomaly`]).
pub fn sales_at_prices(previous: &[RawAuction], current: &[RawAuction], elapsed_secs: i64) -> BTreeMap<ItemId, Vec<(Copper, u64)>> {
    let mut out: BTreeMap<ItemId, Vec<(Copper, u64)>> = BTreeMap::new();
    for (a, sold, _) in fates(previous, current, elapsed_secs) {
        if sold > 0 {
            out.entry(a.item_id).or_default().push((a.unit_price, sold));
        }
    }
    for v in out.values_mut() {
        v.sort_unstable();
    }
    out
}

// ----------------------------------------------------------- sales a day

/// Days of sales the figure of a day looks back on.
pub const SALES_DAYS: usize = 7;
/// The least share of a day's sales (by the hours' rhythm) its scans must
/// cover for the day to count: twelve hours of an average day.
pub const DAY_MIN_SHARE: f64 = 0.5;

/// The share of a whole UTC day's sales that falls between two moments,
/// by the hours' rhythm ([`crate::liquidity::RHYTHM`]): 1 for a whole day,
/// 0.55 for its last twelve hours (the busy evening), 0.45 for the first
/// twelve. Units seen over a part of a day divided by it give the day's.
pub fn rhythm_share(from: crate::Timestamp, to: crate::Timestamp) -> f64 {
    let mut share = 0.0;
    let mut t = from;
    while t < to {
        let end = ((t.div_euclid(3_600) + 1) * 3_600).min(to);
        share += (end - t) as f64 * crate::liquidity::RHYTHM[(t.rem_euclid(crate::DAY) / 3_600) as usize];
        t = end;
    }
    share / crate::DAY as f64
}

/// An item's sales a day over its last days: the median of the days'
/// totals (robust to one bulk purchase and to the day of the week), a low
/// and a high end (the second-lowest and second-highest day of five or
/// more, the lowest and highest of three or four; none under three: about
/// the middle half of the days), the auctions bought from over those days
/// and how many days count.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct DailySales {
    pub median: f64,
    pub low: Option<f64>,
    pub high: Option<f64>,
    pub auctions: u32,
    pub days: u8,
}

/// [`DailySales`] of one item from its days, oldest first: per day, the
/// share of the day's sales its scans covered ([`rhythm_share`]), the
/// units and the auctions sold. A day's total is its units over its share;
/// days under [`DAY_MIN_SHARE`] are left out, and only the last
/// [`SALES_DAYS`] count. `None` without a day that counts.
pub fn daily_sales(days: &[(f64, u64, u32)]) -> Option<DailySales> {
    let kept: Vec<&(f64, u64, u32)> = days.iter().filter(|d| d.0 >= DAY_MIN_SHARE).collect();
    let kept = &kept[kept.len().saturating_sub(SALES_DAYS)..];
    if kept.is_empty() {
        return None;
    }
    let mut totals: Vec<f64> = kept.iter().map(|d| d.1 as f64 / d.0).collect();
    totals.sort_by(f64::total_cmp);
    let n = totals.len();
    // The lower of the two middle days for an even count: one bulk day of
    // two never makes the figure.
    let median = totals[(n - 1) / 2];
    let (low, high) = match n {
        0..=2 => (None, None),
        3 | 4 => (Some(totals[0]), Some(totals[n - 1])),
        _ => (Some(totals[1]), Some(totals[n - 2])),
    };
    Some(DailySales { median, low, high, auctions: kept.iter().map(|d| d.2).sum(), days: n as u8 })
}

// ------------------------------------------------------- observed first

/// Days of the player's own sales a floor of a house's sales a day counts:
/// the week the figure looks at.
pub const OWN_SALES_DAYS: i64 = 7;

/// How far sales inferred from two scans may stray from those observed on
/// the same hours (auctionhouse.tk.gg's count) before the daily check calls
/// the owner: 0.75 to 1.25 of its units (`capital market-data
/// sales-check`; inferred stacks read 0.83 to 0.97, gear 0.88 to 0.95,
/// other single goods 1.02 to 1.11 on four houses, 18 December 2026). A
/// range of inferred sales is widened by as much ([`widen_inferred`]).
pub const INFERRED_BAND: (f64, f64) = (0.75, 1.25);

/// The observed first: a house's sales a day of an item (`sold`, from any
/// source) against the units the player sold there over the last
/// [`OWN_SALES_DAYS`] days (sale invoices: the house sold at least those).
/// Their rate when it is higher, and whether it was.
pub fn own_floor(sold: Option<f64>, own_units: u64) -> (Option<f64>, bool) {
    let own = own_units as f64 / OWN_SALES_DAYS as f64;
    match sold.filter(|s| s.is_finite() && *s >= 0.0) {
        Some(s) if s >= own => (Some(s), false),
        _ if own_units > 0 => (Some(own), true),
        s => (s, false),
    }
}

/// Days of the player's own sales a selling day's units are read from.
pub const OWN_PACE_DAYS: i64 = 14;

/// The days with a sale it takes to call their units a pace.
pub const OWN_PACE_ACTIVE: usize = 3;

/// How many of an item the player sells on a day it sells any: the middle
/// one of its selling days over the last [`OWN_PACE_DAYS`] (`by_day`: the
/// units of each day, today's so far first; days without a sale left out).
/// Fewer than [`OWN_PACE_ACTIVE`] such days are no pace: `None`. Today is
/// not over: it counts when that makes the pace higher, never lower.
pub fn own_pace(by_day: &[u64]) -> Option<f64> {
    let middle = |days: &[u64]| {
        let mut days: Vec<u64> = days.iter().copied().filter(|n| *n > 0).collect();
        if days.len() < OWN_PACE_ACTIVE {
            return None;
        }
        days.sort_unstable();
        let mid = days.len() / 2;
        Some(if days.len() % 2 == 1 { days[mid] as f64 } else { (days[mid - 1] as f64 + days[mid] as f64) / 2.0 })
    };
    let before = by_day.get(1..).and_then(middle);
    match (middle(by_day), before) {
        (Some(all), Some(before)) => Some(all.max(before)),
        (all, before) => all.or(before),
    }
}

/// [`own_pace`] of the sales of an item: when each was, and its units. The
/// days are those of the region ([`crate::market::Region::day_edge`]), so
/// the pace is the same at any hour the app is opened: counted back from
/// now, one evening's sales would fall in two of them.
pub fn own_pace_at(sales: &[(Timestamp, u64)], now: Timestamp, region: crate::market::Region) -> Option<f64> {
    let day = |at: Timestamp| (at - region.day_edge() * 3_600).div_euclid(DAY);
    let mut by_day = [0_u64; OWN_PACE_DAYS as usize];
    for (at, n) in sales {
        if let Some(d) = by_day.get_mut((day(now) - day(*at).min(day(now))) as usize) {
            *d += n;
        }
    }
    own_pace(&by_day)
}

/// The units of an item the player can count on selling in a day, of the
/// `sold` its house sells: the share it plans for (`share`), or its own
/// pace ([`own_pace`]) when that is more. Never more than the house sells.
pub fn day_room(sold: f64, share: f64, pace: Option<f64>) -> f64 {
    let sold = if sold.is_finite() { sold.max(0.0) } else { 0.0 };
    (sold * share.clamp(0.0, 1.0)).max(pace.filter(|p| p.is_finite()).unwrap_or(0.0).min(sold))
}

/// The range of a week of sales inferred from two scans, widened by
/// [`INFERRED_BAND`]: the low end by its low side, the high end by its high
/// side. The median stays.
pub fn widen_inferred(d: DailySales) -> DailySales {
    DailySales { low: d.low.map(|l| l * INFERRED_BAND.0), high: d.high.map(|h| h * INFERRED_BAND.1), ..d }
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
    /// in the same quantity (cheaper, for goods sold in stacks).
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
/// same item stood the whole time, or the same units came back: cheaper,
/// for goods sold in stacks): not bought.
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
    // Goods sold in stacks: an auction of more than one unit in either
    // scan. The others are sold one by one.
    let stacked: HashSet<ItemId> = previous.iter().chain(current.iter()).filter(|a| counts(a) && a.quantity > 1).map(|a| a.item_id).collect();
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
    // price (a good sold one by one, failing that, the cheapest new one at
    // any price): the cheapest that went, the likeliest real sales, are the
    // last to be explained away.
    open.sort_by(|a, b| b.unit_price.cmp(&a.unit_price).then(a.id.cmp(&b.id)));
    for a in open {
        let single = !stacked.contains(&a.item_id);
        let repost = posted.get_mut(&(a.item_id, a.quantity)).and_then(|prices| {
            let under = prices.partition_point(|p| *p < a.unit_price);
            if under > 0 {
                Some(prices.remove(under - 1))
            } else if single && !prices.is_empty() {
                Some(prices.remove(0))
            } else {
                None
            }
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

        // Posted again dearer, or at the same price: a piece sold one by
        // one, taken back and posted again by its seller. Not counted.
        let curr = vec![a(2, 20, 1, 550_000, TimeLeft::VeryLong)];
        assert!(infer_sales(&prev, &curr, 3_600).is_empty(), "a single piece back dearer");
        let curr = vec![a(2, 20, 1, 500_000, TimeLeft::VeryLong)];
        assert!(infer_sales(&prev, &curr, 3_600).is_empty(), "a single piece back at the same price");
        // Goods sold in stacks: the same stack back at the same price, or
        // dearer, from who knows whom, is what a market looks like after a
        // sale. Counted.
        let prev = vec![a(1, 21, 20, 500, TimeLeft::VeryLong)];
        let curr = vec![a(2, 21, 20, 550, TimeLeft::VeryLong)];
        assert_eq!(infer_sales(&prev, &curr, 3_600), vec![SalesEstimate { item_id: 21, units: 20, value: 10_000 }]);
        let curr = vec![a(2, 21, 20, 500, TimeLeft::VeryLong)];
        assert_eq!(infer_sales(&prev, &curr, 3_600).len(), 1);
        // An item seen in a stack in either scan is a good sold in stacks,
        // even when this auction is a single one.
        let prev = vec![a(1, 22, 1, 500, TimeLeft::VeryLong), a(3, 22, 5, 600, TimeLeft::VeryLong)];
        let curr = vec![a(2, 22, 1, 500, TimeLeft::VeryLong), a(3, 22, 5, 600, TimeLeft::VeryLong)];
        assert_eq!(infer_sales(&prev, &curr, 3_600), vec![SalesEstimate { item_id: 22, units: 1, value: 500 }]);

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
    fn sales_count_the_auctions_bought_from() {
        let prev = vec![
            a(1, 10, 5, 80, TimeLeft::VeryLong),  // bought whole: 5 units, one auction
            a(2, 10, 20, 90, TimeLeft::Long),     // 20 → 15: 5 units, one auction
            a(3, 11, 1, 500, TimeLeft::VeryLong), // a single piece bought
            a(4, 12, 9, 70, TimeLeft::VeryLong),  // still there: nothing
        ];
        let curr = vec![a(2, 10, 15, 90, TimeLeft::Long), a(4, 12, 9, 70, TimeLeft::VeryLong)];
        assert_eq!(
            sale_counts(&prev, &curr, 3_600),
            vec![SaleCount { item_id: 10, units: 10, auctions: 2 }, SaleCount { item_id: 11, units: 1, auctions: 1 }]
        );
        let units: Vec<(ItemId, u64)> = infer_sales(&prev, &curr, 3_600).iter().map(|s| (s.item_id, s.units)).collect();
        assert_eq!(units, vec![(10, 10), (11, 1)], "the same units as infer_sales");
        // Auction by auction, with the price each was bought at.
        let at = sales_at_prices(&prev, &curr, 3_600);
        assert_eq!(at.get(&10), Some(&vec![(80, 5), (90, 5)]));
        assert_eq!(at.get(&11), Some(&vec![(500, 1)]));
        assert!(!at.contains_key(&12));
        assert!(sales_at_prices(&prev, &curr, 13 * 3_600).is_empty());
        assert!(sale_counts(&prev, &curr, 13 * 3_600).is_empty());
    }

    #[test]
    fn the_rhythm_weighs_the_hours_of_a_day() {
        let day = 100 * crate::DAY;
        assert!((rhythm_share(day, day + crate::DAY) - 1.0).abs() < 1e-9, "a whole day is the day");
        let evening = rhythm_share(day + 12 * 3_600, day + crate::DAY);
        let morning = rhythm_share(day, day + 12 * 3_600);
        assert!((evening - 0.5536).abs() < 1e-3 && (morning - 0.4464).abs() < 1e-3, "{evening} {morning}");
        // Part of an hour: its rhythm for the seconds it covers.
        assert!((rhythm_share(day + 22 * 3_600, day + 22 * 3_600 + 1_800) - 1.289 * 1_800.0 / 86_400.0).abs() < 1e-12);
        assert_eq!(rhythm_share(day, day), 0.0);
        assert_eq!(rhythm_share(day + 10, day), 0.0);
    }

    #[test]
    fn the_figure_of_a_day_is_the_median_of_the_days() {
        // A week of about 40 a day, one buyer taking 2,000 on Sunday and a
        // quiet Wednesday: the median is a usual day's, the ends the
        // second-lowest and second-highest.
        let week = [(1.0, 38, 30), (1.0, 2_040, 31), (1.0, 12, 10), (1.0, 41, 33), (1.0, 45, 36), (1.0, 39, 30), (1.0, 52, 40)];
        let d = daily_sales(&week).unwrap();
        assert_eq!((d.median, d.low, d.high, d.auctions, d.days), (41.0, Some(38.0), Some(52.0), 210, 7));
        // A day half observed counts its units over its share; one under
        // half a day does not count; only the last seven days do.
        let d = daily_sales(&[(0.4, 100, 5), (1.0, 10, 1), (0.5, 20, 2), (1.0, 30, 3)]).unwrap();
        assert_eq!((d.median, d.low, d.high, d.auctions, d.days), (30.0, Some(10.0), Some(40.0), 6, 3));
        let nine: Vec<(f64, u64, u32)> = (1..=9).map(|u| (1.0, u, 1)).collect();
        let d = daily_sales(&nine).unwrap();
        assert_eq!((d.median, d.low, d.high, d.days), (6.0, Some(4.0), Some(8.0), 7));
        // Two days: the lower one, and no ends.
        let d = daily_sales(&[(1.0, 2_000, 1), (1.0, 0, 0)]).unwrap();
        assert_eq!((d.median, d.low, d.high, d.auctions, d.days), (0.0, None, None, 1, 2));
        assert_eq!(daily_sales(&[(0.3, 5, 1)]), None);
        assert_eq!(daily_sales(&[]), None);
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

    #[test]
    fn the_players_own_sales_are_a_floor_and_inferred_ranges_are_wider() {
        // 14 sold by the player this week: at least 2 a day.
        assert_eq!(own_floor(Some(0.0), 14), (Some(2.0), true));
        assert_eq!(own_floor(None, 14), (Some(2.0), true));
        assert_eq!(own_floor(Some(5.0), 14), (Some(5.0), false), "the house's own figure when higher");
        assert_eq!(own_floor(None, 0), (None, false), "nothing sold, nothing known");
        assert_eq!(own_floor(Some(f64::NAN), 0), (None, false));
        // The pace: the middle one of the selling days, three at least.
        assert_eq!(own_pace(&[40, 60, 0, 90]), Some(60.0));
        assert_eq!(own_pace(&[95, 60, 80, 90]), Some(85.0));
        assert_eq!(own_pace(&[40, 60, 80, 90]), Some(80.0), "today is not over: never lower for it");
        assert_eq!(own_pace(&[400, 60, 0, 0]), None, "two days are no pace");
        assert_eq!(day_room(300.0, 0.10, None), 30.0);
        assert_eq!(day_room(300.0, 0.10, Some(60.0)), 60.0);
        assert_eq!(day_room(300.0, 0.10, Some(12.0)), 30.0, "never under the share");
        assert_eq!(day_room(40.0, 0.10, Some(60.0)), 40.0, "never more than the house sells");
        assert_eq!(day_room(f64::NAN, 0.10, Some(60.0)), 0.0);
        let d = DailySales { median: 40.0, low: Some(20.0), high: Some(60.0), auctions: 30, days: 5 };
        let w = widen_inferred(d);
        assert_eq!((w.median, w.low, w.high), (40.0, Some(15.0), Some(75.0)));
        let none = widen_inferred(DailySales { low: None, high: None, ..d });
        assert_eq!((none.low, none.high), (None, None));
    }
}
