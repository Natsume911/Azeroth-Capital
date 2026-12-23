//! Never follow a dump down. One seller in a hurry lists far under the
//! usual price, the next writes a copper less, and in an evening everybody
//! sells at half of what the item fetched all week. Most of those prices
//! come back within a day. So, while the first real price is under
//! [`HOLD_UNDER`] of the usual one, the price to post at is [`HOLD_AT`] of
//! the usual one, for the item's first [`HOLD_TRIES`] auctions that expire;
//! then the market's price, as anywhere else.
//!
//! On a month of hourly prices of two houses it brought more a sale than
//! going down with the others, even counting only the sales sure to have
//! come; between [`HOLD_UNDER`] and the usual price waiting was worth
//! nothing, and on items that sell a few a day it cost.
//!
//! It asks for a usual price that is a level of this very house: never one
//! from before a hotfix that moved the item ([`crate::hotfix`]), nor of a
//! week a market reset moved ([`settled`]), nor the region's.
//!
//! Nor go under what the units cost while the item usually sells for more:
//! the price is then held at the break-even ([`break_even`], [`hold`]).
//!
//! The addon's `G.HoldPrice`, `G.Settled`, `G.Tries`, `G.HoldRule` (Guard.lua)
//! and `ns.EvenPrice` (Market.lua) are the same rules, checked against the
//! same cases (`dip`, `dip_level`, `dip_tries`, `hold` and `break_even` in
//! `fixtures/parity.lua`).

use crate::money::Copper;
use crate::{Timestamp, DAY};

/// Under this share of the usual price the first real price is a dump.
pub const HOLD_UNDER: f64 = 0.80;
/// The share of the usual price asked meanwhile.
pub const HOLD_AT: f64 = 0.90;
/// Auctions that may expire at it before the market's price is followed.
pub const HOLD_TRIES: u32 = 2;
/// How far back those auctions, and the usual price, may be.
pub const HOLD_DAYS: i64 = 8;

/// The price to hold to while the first real price is `first`, the usual
/// one `usual` and `expired` auctions of the item ran out unsold; `None` to
/// follow the market.
pub fn hold_price(first: Copper, usual: Copper, expired: u32) -> Option<Copper> {
    if first <= 0 || usual <= 0 || first as f64 >= usual as f64 * HOLD_UNDER || expired >= HOLD_TRIES {
        return None;
    }
    Some(((usual as f64 * HOLD_AT + 0.5).floor() as Copper).max(1))
}

/// The least price a unit can be sold at auction for without a loss: what it
/// cost, once the house's `cut` is taken from the sale.
pub fn break_even(unit_cost: Copper, cut: f64) -> Copper {
    (unit_cost as f64 / (1.0 - cut)).ceil() as Copper
}

/// What holds a price over the market's.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum HeldBy {
    /// Someone is selling low.
    Dip,
    /// Today's price is under what the units cost the player.
    Cost,
}

/// The price to hold to instead of following `first`, the first real price
/// on sale, and what holds it: a dump ([`hold_price`]), or the units'
/// break-even (`even`, when known) while today's price is under it and the
/// usual one is not; the higher of the two. For the first [`HOLD_TRIES`]
/// auctions that expire; `None` to follow the market.
pub fn hold(first: Copper, usual: Copper, even: Option<Copper>, expired: u32) -> Option<(Copper, HeldBy)> {
    if first <= 0 || first >= usual || expired >= HOLD_TRIES {
        return None;
    }
    let dip = hold_price(first, usual, expired);
    match even.filter(|e| first <= *e && *e <= usual) {
        Some(e) if e > dip.unwrap_or(0) => Some((e, HeldBy::Cost)),
        _ => dip.map(|p| (p, HeldBy::Dip)),
    }
}

/// Whether a week's usual price is a level a fall can be measured from: no
/// day before today (`before`, a day's price each) at a third of it or
/// less. After a market reset the week's middle price is the reset's own,
/// and the price coming back to where it was is no dump.
pub fn settled(before: &[Copper], usual: Copper) -> bool {
    usual > 0 && before.iter().all(|v| *v <= 0 || v.saturating_mul(3) > usual)
}

/// How many auctions of an item ran out unsold one after the other:
/// `spans`, when each of those that expired was posted and when its time
/// was up, in the last [`HOLD_DAYS`] days and since its last sale (`sold`).
/// Several that were up at the same time are one try.
pub fn tries(spans: &[(Timestamp, Timestamp)], sold: Option<Timestamp>, now: Timestamp) -> u32 {
    let mut list: Vec<(Timestamp, Timestamp)> = spans.iter().copied().filter(|(_, over)| *over <= now && *over > now - HOLD_DAYS * DAY && sold.map_or(true, |s| *over > s)).collect();
    list.sort_by_key(|(posted, over)| (*over, *posted));
    let mut n = 0;
    let mut last: Option<Timestamp> = None;
    for (posted, over) in list {
        if last.map_or(true, |l| posted >= l) {
            n += 1;
            last = Some(over);
        }
    }
    n
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_dump_is_not_followed_until_two_auctions_expired() {
        // Usually 12g, someone sells at 6g: 10g 80s, twice.
        assert_eq!(hold_price(60_000, 120_000, 0), Some(108_000));
        assert_eq!(hold_price(60_000, 120_000, 1), Some(108_000));
        assert_eq!(hold_price(60_000, 120_000, 2), None);
        // A fifth under the usual price is a market like another.
        assert_eq!(hold_price(96_000, 120_000, 0), None);
        assert_eq!(hold_price(95_999, 120_000, 0), Some(108_000));
        assert_eq!(hold_price(0, 120_000, 0), None);
        assert_eq!(hold_price(60_000, 0, 0), None);
    }

    #[test]
    fn a_week_a_reset_moved_is_no_level() {
        // 29c all along, four days at 18s 11c, back to 30c.
        assert!(!settled(&[29, 29, 1_811, 1_811, 1_811, 1_811], 1_811));
        assert!(settled(&[100, 120, 0, 90], 100));
        assert!(settled(&[], 100));
        assert!(!settled(&[], 0));
    }

    #[test]
    fn auctions_up_together_are_one_try() {
        let h = 3_600;
        let now = 100 * DAY;
        // Three stacks at once, then one the day after: two tries.
        let a = (now - 49 * h, now - 25 * h);
        let b = (now - 25 * h, now - h);
        assert_eq!(tries(&[a, a, a], None, now), 1);
        assert_eq!(tries(&[b, a, a], None, now), 2);
        // Sold since: it starts again. Older than the usual price: gone.
        assert_eq!(tries(&[b, a], Some(now - 2 * h), now), 1);
        assert_eq!(tries(&[(now - 10 * DAY, now - 9 * DAY)], None, now), 0);
        assert_eq!(tries(&[(now - h, now + h)], None, now), 0, "still on sale");
    }
}
