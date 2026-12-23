//! Market resets: an item whose whole offer at a house was bought out and
//! listed again far above its usual price.
//!
//! The case that called for it (19 December 2026, eu-rp-alliance): Fire Oil
//! sold for 21c to 69c a day all week, 237 units at 29c at midnight; an
//! hour later one unit was left, and by the morning 385 units stood from
//! 18s 11c to 20s, the whole book, while every other house kept it at 17c to
//! 4s. The ceiling on sale prices ([`crate::pricing::USUAL_CEILING`]) then
//! values a post at about 44c, which is right while nobody buys at 19s: at
//! 44c the units go to whoever reset the market. Nothing said why.
//!
//! **The rule** (the same in the addon, `Anomaly.lua`, on the shared cases
//! of `fixtures/parity.lua`). An item is reset at a house when, on the
//! latest scan:
//!
//! 1. its usual price is known (the median of its days, three at least)
//!    and no hotfix moved its level lately ([`crate::hotfix`]: such an item
//!    is never a reset, its level is new anyway);
//! 2. the cheapest listing, a few bait units skipped as the seller's guard
//!    skips them ([`first_real`]), is at least [`RESET_RATIO`] times the
//!    usual price and at least [`MIN_GAP`] above it (a 2c item at 6c is no
//!    story);
//! 3. the whole offer moved: no unit under [`MOVED_RATIO`] times the usual
//!    price, and at least [`MIN_UNITS`] units at [`RESET_RATIO`] times it or
//!    more (one lonely listing is a seller's asking price, not a reset);
//! 4. it is new: a scan within [`NEW_SECS`] still had its market value (the
//!    cheapest 15 % of its units) under [`WAS_RATIO`] times the usual price.
//!    The time the wall was first seen is kept; a wall older than
//!    [`OLD_SECS`] is the new normal and no longer said (by then the usual
//!    price has caught up anyway).
//!
//! **Asked or selling.** A reset is *asked only* until units are seen sold
//! at the new level ([`RESET_RATIO`] times the usual price or more) since
//! the wall appeared: no margin is ever counted on the new price. With
//! sales seen it is *selling*: the units sold at the new level a day, and
//! the hours observed. Sales come from consecutive scans (the engine's
//! [`crate::velocity::sales_at_prices`], the addon's units gone from the
//! wall's levels between close scans): an auction withdrawn and not posted
//! again cannot be told from one bought.
//!
//! **The thresholds, on real data.** On the published market data of 19
//! December 2026 (05:02 UTC, 36 houses, 115,228 books of items with a usual
//! price), the rule flags 1,130 books, Fire Oil at eu-rp-alliance among
//! them; never one of the 31,313 books of three units or fewer (2,281 of
//! them stood three times over their usual price). One threshold moved at a
//! time: 3 → 2 times the usual price 1,872, → 4 823; 20 units → 10 1,474,
//! → 50 740; a gap of 50c → 0 1,194, → 1s 1,028; newness from the day
//! before's lowest listing instead of its market value 1,504 (walls that
//! already stood the day before, with one stray cheap unit); no newness at
//! all 2,073. On the days before, from the daily figures alone (the day's
//! value at three times the week before, its lowest at twice, the day
//! before's value under half again), 490 books on 17 December and 376 on
//! the 18th.

use serde::{Deserialize, Serialize};

use crate::auctions::PriceLevel;
use crate::money::{format_coins, Copper};
use crate::{Timestamp, DAY};

/// The cheapest real price must be at least this many times the usual one.
pub const RESET_RATIO: f64 = 3.0;
/// No unit of the offer may stand under this many times the usual price.
pub const MOVED_RATIO: f64 = 2.0;
/// A scan whose market value was under this many times the usual price
/// still had the old market (the usual ceiling of a sale price).
pub const WAS_RATIO: f64 = crate::pricing::USUAL_CEILING;
/// The cheapest real price must stand at least this far above the usual
/// one, in copper: no reset of crumbs.
pub const MIN_GAP: Copper = 50;
/// Units at the new level, at least: not one lonely listing.
pub const MIN_UNITS: u64 = 20;
/// A wall is new when a scan this recent still had the old market.
pub const NEW_SECS: i64 = 48 * 3_600;
/// A wall standing longer than this is the new normal.
pub const OLD_SECS: i64 = 7 * DAY;
/// The share of a day's sales at the new level a seller posts at once
/// (the bargains' share of a day's sales, trading.rs).
pub const SHARE: f64 = 0.25;

/// The seller's guard's reading of a book (Guard.lua `G.Book`): the units
/// that make a meaningful quantity are 2 % of those on sale, at least two
/// and at most half; their price is the real one, and a few units far under
/// it (10 % for goods in stacks, 25 % for gear: `commodity` false) are bait.
const WALL_SHARE: f64 = 0.02;
const WALL_MIN: u64 = 2;
pub(crate) const GAP_COMMODITY: f64 = 0.10;
const GAP_ITEM: f64 = 0.25;

/// The cheapest price of a book once the bait is skipped, as the seller's
/// guard reads it: the first level not far under the price at which a
/// meaningful quantity is on sale. `levels` are the cheapest levels,
/// ascending (they may be only some of them: `total` counts every unit);
/// when they do not reach a meaningful quantity, the cheapest. `None` for
/// an empty book.
pub fn first_real(levels: &[PriceLevel], total: u64, commodity: Option<bool>) -> Option<Copper> {
    first_seen(levels, total, commodity, None).or_else(|| levels.first().map(|l| l.price))
}

/// [`first_real`] where the levels known reach a meaningful quantity, else
/// `None`. With the item's `sold` a day, two hours of them at least are one
/// (never over half of what is on sale), as the addon's `G.Book` counts.
pub fn first_seen(levels: &[PriceLevel], total: u64, commodity: Option<bool>, sold: Option<f64>) -> Option<Copper> {
    let known: u64 = levels.iter().map(|l| l.quantity).sum();
    let total = total.max(known);
    let two_hours = sold.filter(|s| s.is_finite() && *s > 0.0).map_or(0, |s| (s / 12.0).ceil() as u64);
    let wall = WALL_MIN.max((total as f64 * WALL_SHARE).ceil() as u64).max(two_hours).min(WALL_MIN.max((total as f64 / 2.0).ceil() as u64));
    let mut cum = 0u64;
    let real = levels.iter().find(|l| {
        cum += l.quantity;
        cum >= wall
    })?;
    let gap = if commodity == Some(false) { GAP_ITEM } else { GAP_COMMODITY };
    let bait = real.price as f64 * (1.0 - gap);
    Some(levels.iter().find(|l| l.price as f64 >= bait).map_or(real.price, |l| l.price))
}

/// The new level of a reset book, conditions 2 and 3 of the rule: its
/// cheapest real price and the units at [`RESET_RATIO`] times the usual
/// price or more.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Wall {
    pub price: Copper,
    pub units: u64,
}

/// [`Wall`] of a book against its usual price; `None` when the whole offer
/// did not move.
pub fn wall(usual: Copper, levels: &[PriceLevel], total: u64, commodity: Option<bool>) -> Option<Wall> {
    if usual <= 0 {
        return None;
    }
    let first = first_real(levels, total, commodity)?;
    let u = usual as f64;
    if (first as f64) < RESET_RATIO * u || first < usual.saturating_add(MIN_GAP) {
        return None;
    }
    if levels.iter().any(|l| l.quantity > 0 && (l.price as f64) < MOVED_RATIO * u) {
        return None;
    }
    let known: u64 = levels.iter().map(|l| l.quantity).sum();
    let under: u64 = levels.iter().filter(|l| (l.price as f64) < RESET_RATIO * u).map(|l| l.quantity).sum();
    let units = total.max(known) - under;
    (units >= MIN_UNITS).then_some(Wall { price: first, units })
}

/// Whether a scan's market value still had the old market: under
/// [`WAS_RATIO`] times the usual price.
pub fn was_normal(market_value: Copper, usual: Copper) -> bool {
    market_value > 0 && usual > 0 && (market_value as f64) < WAS_RATIO * usual as f64
}

/// What the scans tell of a wall beside the book: the latest scan, the last
/// one that still had the old market, when the wall was first seen (kept
/// by the caller), the units sold at the new level since and the seconds of
/// scan pairs they were seen over.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Seen {
    pub now: Timestamp,
    pub normal_at: Option<Timestamp>,
    pub since: Option<Timestamp>,
    pub sold: u64,
    pub secs: i64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ResetState {
    /// Nobody was seen buying at the new level: only asked.
    Asked,
    /// Units were seen sold at the new level.
    Selling,
}

impl ResetState {
    pub fn as_str(self) -> &'static str {
        match self {
            ResetState::Asked => "asked",
            ResetState::Selling => "selling",
        }
    }
}

/// A market reset as the rule finds it.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Reset {
    pub state: ResetState,
    /// The new level's cheapest real price.
    pub wall: Copper,
    pub usual: Copper,
    /// Units on sale at [`RESET_RATIO`] times the usual price or more.
    pub units: u64,
    /// When the wall was first seen.
    pub since: Timestamp,
    /// Units seen sold at the new level, and the seconds of scan pairs
    /// observed since the wall appeared.
    pub sold: u64,
    pub secs: i64,
    /// Units sold at the new level a day: what was seen, over a day at
    /// least (fewer hours are not stretched to a day).
    pub per_day: f64,
    /// The most to post at once while it sells: a quarter of a day's sales
    /// at the new level, at least one.
    pub cap: u64,
}

/// The rule ([module docs](self)): the item's usual price (`None`: not
/// known), whether a hotfix moved its level lately, its book and what the
/// scans saw. `None` when it is no reset.
pub fn reset(usual: Option<Copper>, moved: bool, levels: &[PriceLevel], total: u64, commodity: Option<bool>, seen: &Seen) -> Option<Reset> {
    if moved {
        return None;
    }
    let usual = usual.filter(|u| *u > 0)?;
    let w = wall(usual, levels, total, commodity)?;
    let since = match seen.since {
        Some(s) if seen.now - s > OLD_SECS => return None,
        Some(s) => s,
        None => {
            let normal = seen.normal_at?;
            if seen.now - normal > NEW_SECS {
                return None;
            }
            seen.now
        }
    };
    let secs = seen.secs.max(0);
    let per_day = seen.sold as f64 * DAY as f64 / secs.max(DAY) as f64;
    Some(Reset {
        state: if seen.sold > 0 { ResetState::Selling } else { ResetState::Asked },
        wall: w.price,
        usual,
        units: w.units,
        since,
        sold: seen.sold,
        secs,
        per_day,
        cap: ((per_day * SHARE).floor() as u64).max(1),
    })
}

/// From an item's history (`(at, market value)` of each scan, oldest
/// first): the last scan that still had the old market, and the first scan
/// after it, when the wall was first seen (`None` when it came more than
/// [`NEW_SECS`] after: the scans cannot say the wall is new). What a caller
/// that keeps no record of its own gives [`Seen`].
pub fn history_seen(points: &[(Timestamp, Copper)], usual: Copper) -> (Option<Timestamp>, Option<Timestamp>) {
    let Some(k) = points.iter().rposition(|(_, mv)| was_normal(*mv, usual)) else { return (None, None) };
    let normal = points[k].0;
    let since = points.get(k + 1).map(|p| p.0).filter(|at| at - normal <= NEW_SECS);
    (Some(normal), since)
}

/// The time the sales were seen over: «6 h», «3 giorni» / «3 days».
fn span(lang: &str, secs: i64) -> String {
    let hours = ((secs as f64 / 3_600.0 + 0.5).floor() as i64).max(1);
    if hours < 48 {
        return format!("{hours} h");
    }
    let days = (secs as f64 / DAY as f64 + 0.5).floor() as i64;
    if lang == "en" { format!("{days} days") } else { format!("{days} giorni") }
}

/// The reset in one line, in the language given (`it` or `en`): «Mercato
/// ripreso: tutta l'offerta da 19s 11c, di solito 29c. Nessuna vendita vista
/// al nuovo prezzo.»; with sales «… Venduti 24 al nuovo prezzo in 6 h.»
pub fn text(lang: &str, r: &Reset) -> String {
    let (wall, usual) = (format_coins(r.wall), format_coins(r.usual));
    let en = lang == "en";
    let head = if en {
        format!("Market reset: the whole offer from {wall}, usually {usual}.")
    } else {
        format!("Mercato ripreso: tutta l'offerta da {wall}, di solito {usual}.")
    };
    let tail = match (r.state, en) {
        (ResetState::Asked, true) => "No sale seen at the new price.".to_string(),
        (ResetState::Asked, false) => "Nessuna vendita vista al nuovo prezzo.".to_string(),
        (ResetState::Selling, true) => format!("{} sold at the new price in {}.", r.sold, span(lang, r.secs)),
        (ResetState::Selling, false) => format!("Venduti {} al nuovo prezzo in {}.", r.sold, span(lang, r.secs)),
    };
    format!("{head} {tail}")
}

/// The player's own sales of the item, what they realised: «Le tue vendite:
/// 87 a 42c nette l'una.» / «Your own sales: 87 at 42c net each.»
pub fn own_sales_text(lang: &str, units: u64, net_each: Copper) -> String {
    if lang == "en" {
        format!("Your own sales: {units} at {} net each.", format_coins(net_each))
    } else {
        format!("Le tue vendite: {units} a {} nette l'una.", format_coins(net_each))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn lv(levels: &[(Copper, u64)]) -> Vec<PriceLevel> {
        levels.iter().map(|&(price, quantity)| PriceLevel { price, quantity }).collect()
    }

    /// The book a player read at eu-rp-alliance on 19 December 2026.
    fn fire_oil() -> Vec<PriceLevel> {
        lv(&[(1_811, 112), (1_911, 187), (1_999, 30), (2_000, 56)])
    }

    const NOW: Timestamp = 20_806 * DAY + 5 * 3_600;

    #[test]
    fn fire_oil_was_reset() {
        let seen = Seen { now: NOW, normal_at: Some(NOW - 5 * 3_600), ..Seen::default() };
        let r = reset(Some(29), false, &fire_oil(), 385, Some(true), &seen).unwrap();
        assert_eq!((r.state, r.wall, r.units, r.since, r.cap), (ResetState::Asked, 1_811, 385, NOW, 1));
        assert_eq!(text("it", &r), "Mercato ripreso: tutta l'offerta da 18s 11c, di solito 29c. Nessuna vendita vista al nuovo prezzo.");
        assert_eq!(text("en", &r), "Market reset: the whole offer from 18s 11c, usually 29c. No sale seen at the new price.");
        // 24 seen sold at the new level over six hours: selling, and no
        // more than 6 at once (a quarter of what sold, not stretched to a
        // day).
        let seen = Seen { now: NOW + 6 * 3_600, since: Some(NOW), sold: 24, secs: 6 * 3_600, ..Seen::default() };
        let r = reset(Some(29), false, &fire_oil(), 385, Some(true), &seen).unwrap();
        assert_eq!((r.state, r.per_day, r.cap), (ResetState::Selling, 24.0, 6));
        assert_eq!(text("en", &r), "Market reset: the whole offer from 18s 11c, usually 29c. 24 sold at the new price in 6 h.");
        assert_eq!(text("it", &r), "Mercato ripreso: tutta l'offerta da 18s 11c, di solito 29c. Venduti 24 al nuovo prezzo in 6 h.");
        // Over three days, a day's share of them.
        let seen = Seen { now: NOW + 3 * DAY, since: Some(NOW), sold: 300, secs: 3 * DAY, ..Seen::default() };
        let r = reset(Some(29), false, &fire_oil(), 385, Some(true), &seen).unwrap();
        assert_eq!((r.per_day, r.cap), (100.0, 25));
        assert!(text("it", &r).ends_with("Venduti 300 al nuovo prezzo in 3 giorni."));
        assert_eq!(own_sales_text("it", 87, 42), "Le tue vendite: 87 a 42c nette l'una.");
        assert_eq!(own_sales_text("en", 87, 42), "Your own sales: 87 at 42c net each.");
    }

    #[test]
    fn what_is_no_reset() {
        let new = Seen { now: NOW, normal_at: Some(NOW - 3_600), ..Seen::default() };
        let r = |usual: Option<Copper>, levels: &[(Copper, u64)], total: u64, seen: &Seen| reset(usual, false, &lv(levels), total, Some(true), seen);
        assert!(r(None, &[(1_811, 385)], 385, &new).is_none(), "no usual price");
        assert!(reset(Some(29), true, &fire_oil(), 385, Some(true), &new).is_none(), "a hotfix moved its level");
        assert!(r(Some(29), &[(80, 385)], 385, &new).is_none(), "under three times the usual price");
        assert!(r(Some(2), &[(40, 385)], 385, &new).is_none(), "crumbs: 20 times 2c, under 50c above it");
        assert!(r(Some(29), &[(50, 30), (1_811, 385)], 415, &new).is_none(), "units still under twice the usual price");
        assert!(r(Some(29), &[(1_811, 19)], 19, &new).is_none(), "one lonely listing");
        assert!(r(Some(29), &fire_oil().iter().map(|l| (l.price, l.quantity)).collect::<Vec<_>>(), 385, &Seen { now: NOW, normal_at: Some(NOW - NEW_SECS - 1), ..Seen::default() }).is_none(), "not new");
        assert!(r(Some(29), &[(1_811, 385)], 385, &Seen { now: NOW, ..Seen::default() }).is_none(), "never seen normal");
        assert!(r(Some(29), &[(1_811, 385)], 385, &Seen { now: NOW, since: Some(NOW - OLD_SECS - 1), ..Seen::default() }).is_none(), "the new normal");
        assert!(r(Some(29), &[(1_811, 385)], 385, &Seen { now: NOW, since: Some(NOW - OLD_SECS), ..Seen::default() }).is_some(), "a week to the second");
    }

    #[test]
    fn bait_is_skipped_as_the_guard_skips_it() {
        // One unit at 70c (between twice and three times 29c) under a wall
        // of 384: bait, skipped; the wall still stands.
        let levels = lv(&[(70, 1), (1_811, 384)]);
        assert_eq!(first_real(&levels, 385, Some(true)), Some(1_811));
        assert_eq!(wall(29, &levels, 385, Some(true)), Some(Wall { price: 1_811, units: 384 }));
        // Under twice the usual price no unit may stand, bait or not.
        assert_eq!(wall(29, &lv(&[(40, 1), (1_811, 384)]), 385, Some(true)), None);
        // Levels that do not reach a meaningful quantity: the cheapest.
        assert_eq!(first_real(&lv(&[(70, 1)]), 400, Some(true)), Some(70));
        // Gear: 25 % under the real price is bait, 10 % is not.
        let gear = lv(&[(800, 1), (1_000, 40)]);
        assert_eq!(first_real(&gear, 41, Some(false)), Some(800));
        assert_eq!(first_real(&gear, 41, Some(true)), Some(1_000));
        assert_eq!(first_real(&[], 0, None), None);
        // Only the cheapest levels kept: the rest of the units count at
        // the new level.
        assert_eq!(wall(29, &lv(&[(1_811, 5), (1_900, 5)]), 385, Some(true)), Some(Wall { price: 1_811, units: 385 }));
    }

    #[test]
    fn history_says_when_the_wall_appeared() {
        let h = 3_600;
        let points = [(NOW - 30 * h, 29), (NOW - 6 * h, 29), (NOW - 5 * h, 34), (NOW - 4 * h, 2_000), (NOW, 1_811)];
        assert_eq!(history_seen(&points, 29), (Some(NOW - 5 * h), Some(NOW - 4 * h)));
        assert_eq!(history_seen(&points[3..], 29), (None, None));
        // A gap of three days in the scans: nothing says the wall is new.
        let points = [(NOW - 80 * h, 29), (NOW, 1_811)];
        assert_eq!(history_seen(&points, 29), (Some(NOW - 80 * h), None));
        assert!(!was_normal(44, 29) && was_normal(43, 29) && !was_normal(0, 29));
    }
}
