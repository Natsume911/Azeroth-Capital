//! Signs that a line of advice may be wrong in the game, whatever its
//! numbers say: each is a fact about the line or its market that made a
//! real line wrong before (a player told to buy 25,430 Snowballs, gear the
//! game cannot disenchant, a loaf resold at 400 times its price). A line
//! with a sign stays in the plan, with the sign in words beside it, but is
//! never the next move. The same signs check the advice of every house on
//! the published market data (`capital market-data audit`).

use crate::disenchant::{never_disenchanted, NEVER_DISENCHANT};
use crate::merchant::trip_units;
use crate::money::Copper;
use crate::pricing::PriceBook;
use crate::ItemId;

/// More units than one bag carries ([`trip_units`]).
pub const BAG: &str = "bag";
/// Today's price under half the usual one (the median of the last days).
pub const FELL: &str = "fell";
/// Today's price over twice the usual one (a few dear listings left).
pub const SPIKE: &str = "spike";
/// A seasonal good, whose price falls when its holiday ends.
pub const HOLIDAY: &str = "holiday";
/// More units "sold" a day than five times those listed: bulk lots bought
/// and posted again rather than used.
pub const CHURN: &str = "churn";
/// A line that earns more than its own cost in a day.
pub const RETURN: &str = "return";
/// Under 1s a unit over more than 200 units.
pub const CRUMBS: &str = "crumbs";
/// Gear the game never lets be disenchanted, bought to disenchant (the
/// engine's list, or the game client's own word read by the addon).
pub const NEVER: &str = "never";
/// A craft that pays at today's price only, not at the product's usual one
/// ([`crate::crafting::shown_profit`]); the plan of the day says it.
pub const ONLY_TODAY: &str = "today";

/// The signs of one line: its kind (`disenchant` for gear bought to
/// disenchant; the others need no kind), the item it buys, crafts or sells,
/// its units, the gold it ties up and its profit.
pub fn signs(book: &PriceBook, kind: &str, item: ItemId, quantity: u64, cost: Copper, profit: Copper) -> Vec<&'static str> {
    let mut out = Vec::new();
    let info = book.item(item);
    if quantity > trip_units(info.and_then(|i| i.max_stack)) {
        out.push(BAG);
    }
    if let (Some(q), Some(usual)) = (book.quote(item), book.usual(item)) {
        let now = q.market_value.max(1);
        if now.saturating_mul(2) < usual {
            out.push(FELL);
        } else if usual.saturating_mul(2) < now {
            out.push(SPIKE);
        }
    }
    if info.and_then(|i| i.subclass_name.as_deref()).is_some_and(|s| s.eq_ignore_ascii_case("holiday")) {
        out.push(HOLIDAY);
    }
    if let Some(q) = book.quote(item) {
        if q.sold_per_day.is_some_and(|s| s > 5.0 * q.quantity.max(1) as f64) {
            out.push(CHURN);
        }
    }
    if cost > 0 && profit > cost {
        out.push(RETURN);
    }
    if quantity > 200 && profit < 100 * quantity as Copper {
        out.push(CRUMBS);
    }
    if kind == "disenchant" && info.map_or_else(|| NEVER_DISENCHANT.contains(&item), never_disenchanted) {
        out.push(NEVER);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::auctions::{MarketSnapshot, PriceQuote, SourceKind};
    use crate::fees::FeeSchedule;
    use crate::item::ItemInfo;
    use crate::market::{House, MarketKey, Region};
    use std::collections::HashMap;

    fn book(sold: f64, listed: u64, now: Copper, usual: Copper, holiday: bool) -> PriceBook {
        let q = PriceQuote {
            item_id: 1,
            variant: String::new(),
            min_buyout: now,
            market_value: now,
            median: now,
            quantity: listed,
            auctions: 3,
            sold_per_day: Some(sold),
            change_24h: None,
            sale_rate: None,
            avg_sale: None,
            depth: Vec::new(),
        };
        let snap = MarketSnapshot { market: MarketKey::new(Region::Eu, "normal", House::Alliance), source: SourceKind::Demo, taken_at: 0, quotes: vec![q] };
        let mut info = ItemInfo::named(1, "Trinket (demo)");
        info.subclass_name = holiday.then(|| "Holiday".to_string());
        PriceBook::new(&snap, &[info], FeeSchedule::FACTION).with_usual(HashMap::from([(1, usual)]))
    }

    #[test]
    fn each_sign_has_its_case() {
        assert!(signs(&book(10.0, 50, 1_000, 1_000, false), "flip", 1, 10, 10_000, 2_000).is_empty(), "a plain line");
        assert_eq!(signs(&book(10.0, 50, 1_000, 1_000, false), "resale", 1, 321, 10_000, 5_000), vec![BAG, CRUMBS]);
        assert_eq!(signs(&book(10.0, 50, 400, 1_000, true), "flip", 1, 1, 100, 50), vec![FELL, HOLIDAY]);
        assert_eq!(signs(&book(10.0, 50, 2_500, 1_000, false), "flip", 1, 1, 100, 50), vec![SPIKE]);
        assert_eq!(signs(&book(1_000.0, 50, 1_000, 1_000, false), "flip", 1, 1, 100, 500), vec![CHURN, RETURN]);
        assert_eq!(signs(&book(10.0, 50, 1_000, 1_000, false), "disenchant", 11288, 1, 100, 50), vec![NEVER]);
        // The game client's word, read by the addon: its tooltip says the
        // item cannot be disenchanted.
        let plain = book(10.0, 50, 1_000, 1_000, false);
        let mut info = plain.item(1).unwrap().clone();
        info.disenchantable = Some(false);
        let snap = MarketSnapshot { market: MarketKey::new(Region::Eu, "normal", House::Alliance), source: SourceKind::Demo, taken_at: 0, quotes: plain.quotes().cloned().collect() };
        let said = PriceBook::new(&snap, &[info], FeeSchedule::FACTION);
        assert_eq!(signs(&said, "disenchant", 1, 1, 100, 50), vec![NEVER], "the game client's word, read by the addon");
        assert!(signs(&book(10.0, 50, 1_000, 1_000, false), "sell", 1, 5, 0, 900).is_empty(), "no gold tied up: no return to judge");
    }
}
