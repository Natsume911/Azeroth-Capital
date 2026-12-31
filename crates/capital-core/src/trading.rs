//! Trading desk: buy-low/relist opportunities within one house (trades
//! between houses are in [`crate::cross`]).
//!
//! Nothing here places orders: the player buys and sells manually in game.
//! These functions only rank candidates and explain the numbers.

use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashMap};

use crate::fees::AuctionDuration;
use crate::money::Copper;
use crate::pricing::PriceBook;
use crate::ItemId;

/// What the "normal" price of an item is, to decide whether the current
/// minimum is a bargain.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Reference {
    pub price: Copper,
    pub kind: ReferenceKind,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ReferenceKind {
    /// Median of the local price history (preferred).
    HistoryMedian,
    /// Median of the current order book (weak: no history yet).
    SnapshotMedian,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct FlipParams {
    pub budget: Copper,
    /// Minimum discount of the buy price versus the reference (0.20 = 20 %).
    pub min_discount: f64,
    /// Minimum estimated units sold per day.
    pub min_sold_per_day: f64,
    /// Minimum net profit per unit.
    pub min_profit_per_unit: Copper,
    /// Maximum share of daily volume we plan to resell.
    pub max_share: f64,
    pub duration: AuctionDuration,
    /// Units of an item the player holds to sell or has on auction already:
    /// they take the share of the day's sales first ([`share_left`]).
    #[serde(default)]
    pub waiting: BTreeMap<ItemId, u64>,
}

impl Default for FlipParams {
    fn default() -> Self {
        FlipParams {
            budget: 0,
            min_discount: 0.20,
            min_sold_per_day: 5.0,
            min_profit_per_unit: 1,
            max_share: 0.25,
            duration: AuctionDuration::Long,
            waiting: BTreeMap::new(),
        }
    }
}

/// The units still worth buying of an item to sell: the player's share of
/// a day's sales (`cap`, at least one unit), less what the player already
/// has to sell (`waiting`). None left: no line. History.lua's bargains use
/// the same rule (shared cases: fixtures/parity.lua `share_left`).
pub fn share_left(cap: u64, waiting: u64) -> u64 {
    cap.max(1).saturating_sub(waiting)
}

/// The capital whose share (`min_discount`) is the least a bargain line
/// must earn, whatever it costs: 1s at the default 20 %. Under it a line
/// is not worth the search, the purchase and the listing (the least a
/// purchase to sell to a merchant earns, 1s, is the same figure).
pub const LEAST_LINE_CAPITAL: Copper = 500;

/// The highest price a unit of a bargain is worth paying, by the rule the
/// bargains state: no more than the discount's `threshold`, and low enough
/// that the unit nets `min_return` of what it cost (20 % under the usual
/// price must mean about 20 % earned, not 0.5 %). `net_unit` is what one
/// unit brings once sold: after the house's cut and the deposits expected
/// to be lost, or what a merchant pays for it. `None` when nothing is
/// worth paying. The addon's own bargains use the same rule (History.lua
/// `H.Ceiling`; shared cases: fixtures/parity.lua `bargain`).
pub fn bargain_ceiling(net_unit: Copper, threshold: Copper, min_return: f64) -> Option<Copper> {
    let r = if min_return.is_finite() { min_return.max(0.0) } else { 0.0 };
    let by_return = ((net_unit as f64) / (1.0 + r) + 1e-9).floor() as Copper;
    let ceiling = threshold.min(by_return);
    (ceiling >= 1).then_some(ceiling)
}

/// Whether a bargain line earns enough to be offered: its expected net
/// profit (after the cut and the deposits expected to be lost) at least
/// `min_return` of the capital it takes (`cost`), and at least that share
/// of [`LEAST_LINE_CAPITAL`]. History.lua `H.Worth` is the same rule.
pub fn bargain_worth(profit: Copper, cost: Copper, min_return: f64) -> bool {
    let r = if min_return.is_finite() { min_return.max(0.0) } else { 0.0 };
    let least = ((LEAST_LINE_CAPITAL as f64) * r - 1e-9).ceil() as Copper;
    profit > 0 && profit >= least && (profit as f64) >= r * cost.max(0) as f64 - 1e-9
}

/// What a line that counts on the days ahead ([`FlipOpportunity::ahead`])
/// must earn over the bargains' `min_discount`: more is lost on them, so
/// more is asked of them.
pub const AHEAD_MORE: f64 = 0.15;
/// The purses that ask all of it, and none (copper).
const AHEAD_PURSES: (f64, f64) = (1_000_000.0, 10_000_000.0);

/// That share for a purse of `budget`: all of it up to 100g, none from
/// 1,000g, where an evening's purchases leave most of the gold unused and a
/// smaller return on it beats none. On 36 houses in December 2026 asking
/// 35 % of these lines in place of 20 % cost 4 % of the gold earned with
/// 100g to spend, and 17 % with 1,000g.
pub fn ahead_more(budget: Copper) -> f64 {
    let (low, high) = AHEAD_PURSES;
    let spare = ((budget.max(1) as f64 / low).ln() / (high / low).ln()).clamp(0.0, 1.0);
    AHEAD_MORE * (1.0 - spare)
}

/// The share of a purse a purchase counts beside its cost, one in so many:
/// its place among those an evening has room for ([`find_flips`]'s order).
pub const PURCHASES: f64 = 60.0;

/// What a line that costs `cost` and is expected to earn `gain` is worth to
/// a purse of `budget`: the gold it earns for each coin it takes, itself and
/// a purchase's share of the purse. With gold to spare the lines that earn
/// the most come first; with little, those that earn the most on it. The
/// addon puts its own in the same order (History.lua `H.PurseWorth`; the
/// shared cases are `fixtures/parity.lua`'s `purse_worth`).
///
/// The gain is the one at the price expected in three days
/// ([`crate::pricing::COMEBACK_DAYS`]), however far over today's: what a
/// line says it earns stays the prudent figure, but a purse too small for
/// all of them starts from those with the most to come. On the whole books
/// of two evenings of 36 houses (23 and 27 December 2026) the same bargains
/// so ordered brought 32 % more with 10g to spend, 5 % with 100g and 3 %
/// with 1,000g than by the gain they say and a thirtieth of the purse; no
/// evening and no purse less.
pub fn purse_worth(gain: Copper, cost: Copper, budget: Copper) -> f64 {
    gain as f64 / (cost.max(0) as f64 + budget.max(0) as f64 / PURCHASES).max(1.0)
}

/// Of ten bargains that count on the days ahead, those that paid within
/// three days: on a price coming back ([`FlipOpportunity::comeback`]), and
/// on a rise staying up. (Of the others, more than nine:
/// [`crate::moves::CROWDED_FAIL`].)
pub const AHEAD_PAID: [u8; 2] = [8, 9];

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct FlipOpportunity {
    pub item_id: ItemId,
    pub name: String,
    pub buy_unit: Copper,
    /// Units known to be on sale at or below the bargain threshold: counted
    /// on the order book when it is known; otherwise the one listing at the
    /// lowest price, the only one the price summary vouches for
    /// (`quantity_estimated`: there may be more, the live auction house says).
    pub quantity: u64,
    pub quantity_estimated: bool,
    /// The most units worth buying under the threshold: what the player's
    /// share of the daily sales can resell beside what waits to be sold.
    #[serde(default)]
    pub max_quantity: u64,
    pub reference: Reference,
    pub sell_unit: Copper,
    /// Highest unit price worth paying (the bargain threshold).
    #[serde(default)]
    pub max_buy: Copper,
    pub net_per_unit: Copper,
    pub total_cost: Copper,
    pub total_profit: Copper,
    pub roi: f64,
    pub discount: f64,
    pub sold_per_day: f64,
    /// Its resale price is the one expected in three days, the world's price
    /// known ([`crate::pricing::toward_world`]), not the cautious one of
    /// today.
    #[serde(default)]
    pub ahead: bool,
    /// It earns only if the price comes back: at today's it is no bargain,
    /// but it fell at this house alone, and such a fall mostly goes in three
    /// days ([`PriceBook::comeback_price`]).
    #[serde(default)]
    pub comeback: bool,
    /// The bargain's range, from the house's price bands (set by the
    /// engine; `None` until then).
    #[serde(default)]
    pub outcome: Option<crate::outcome::Outcome>,
    /// How many times the usual units are on sale, when it is much more:
    /// such bargains fail three times as often
    /// ([`crate::moves::crowded`]).
    #[serde(default)]
    pub crowded: Option<f64>,
    /// The same in words (set by the engine).
    #[serde(default)]
    pub warning: Option<String>,
}

impl FlipOpportunity {
    /// Of ten bargains like this one, those that paid: known for the ones
    /// that count on the days ahead ([`AHEAD_PAID`]). With much more on sale
    /// than usual no such figure holds.
    pub fn paid_in_ten(&self) -> Option<u8> {
        (self.ahead && self.crowded.is_none()).then_some(AHEAD_PAID[usize::from(!self.comeback)])
    }
}

/// What an item is worth buying at under the bargains' rule, whatever it
/// costs now.
struct Terms {
    sold: f64,
    reference: Reference,
    /// The price it is expected to be worth when resold.
    base: Copper,
    sell_unit: Copper,
    /// What a unit brings once sold, after the cut and the lost deposits.
    net_unit: Copper,
    /// The highest price worth paying.
    threshold: Copper,
    /// The most units worth buying ([`share_left`]).
    units: u64,
    /// The same counting on the price of the days ahead, when the world's is
    /// known.
    ahead: Option<Ahead>,
}

/// What an item is worth buying at for the price it is expected to have in
/// three days.
#[derive(Clone, Copy)]
struct Ahead {
    base: Copper,
    sell_unit: Copper,
    net_unit: Copper,
    threshold: Copper,
    /// That price is over today's: it has to come back.
    comeback: bool,
}

/// The terms of `q` (as a buyer sees it: [`PriceBook::to_buy`]). `None`:
/// it sells too little, its price counts several versions together
/// ([`PriceBook::versioned`]), or nothing is worth paying for it.
fn terms(book: &PriceBook, q: &crate::auctions::PriceQuote, references: &HashMap<ItemId, Reference>, params: &FlipParams) -> Option<Terms> {
    let sold = q.sold_per_day.filter(|s| s.is_finite() && *s >= params.min_sold_per_day)?;
    if book.versioned(q.item_id) {
        return None;
    }
    let reference = references
        .get(&q.item_id)
        .copied()
        .unwrap_or(Reference { price: q.median, kind: ReferenceKind::SnapshotMedian });
    if reference.price <= 0 {
        return None;
    }
    // A market sliding below its own history is no bargain: the discount
    // and the resale are measured on the lowest of the reference,
    // today's market value and what that value is expected to be by
    // the time the units sell (drawn toward the week's usual price).
    let base = if q.market_value > 0 { reference.price.min(q.market_value) } else { reference.price };
    let base = book.expected_price(q.item_id, 1.0).filter(|p| *p > 0).map_or(base, |p| base.min(p));
    // What it is expected to be worth in three days, when the world's price
    // tells: less than today's bounds the bargains too; more is a bargain of
    // its own kind.
    let ahead = book.world_move(q.item_id).filter(|_| q.market_value > 0 && book.usual(q.item_id).is_some()).and_then(|_| book.expected_price(q.item_id, crate::pricing::COMEBACK_DAYS));
    let base = ahead.map_or(base, |p| base.min(p));
    let vendor_sell = book.item(q.item_id).and_then(|i| i.vendor_sell);
    let deposit_loss_unit = book.fees.expected_deposit_loss(vendor_sell, 1, params.duration, book.sell_through(q.item_id, 1));
    // Of a unit counted at `base`: the price to resell it at, slightly under
    // it, what is left of it then, and the highest price worth paying for
    // it: under the discount, and still netting `share` of what it cost (at
    // a 15 % cut, 20 % under the price nets only 4 %).
    let at = |base: Copper, share: f64| {
        let sell_unit = ((base as f64) * 0.98).floor() as Copper;
        let net_unit = book.fees.net_of_cut(sell_unit) - deposit_loss_unit;
        let discounted = ((base as f64) * (1.0 - params.min_discount)).floor() as Copper;
        (sell_unit, net_unit, bargain_ceiling(net_unit, discounted, share))
    };
    let (sell_unit, net_unit, threshold) = at(base, params.min_discount);
    let ahead = ahead
        .and_then(|p| if p > q.market_value { book.comeback_price(q.item_id) } else { Some(p) })
        .filter(|p| *p > base)
        .and_then(|p| {
            let (sell_unit, net_unit, threshold) = at(p, params.min_discount + ahead_more(params.budget));
            Some(Ahead { base: p, sell_unit, net_unit, threshold: threshold?, comeback: p > q.market_value })
        });
    let units = share_left((sold * params.max_share.clamp(0.0, 1.0)).floor() as u64, params.waiting.get(&q.item_id).copied().unwrap_or(0));
    Some(Terms { sold, reference, base, sell_unit, net_unit, threshold: threshold?, units, ahead })
}

/// How fast bargains go ([`still_there`]): an item that has one almost
/// every day (on [`OFTEN_DAYS`] of the last seven at least) and the others.
pub const FADE_OFTEN: f64 = 0.2;
pub const FADE_OTHER: f64 = 0.4;
/// All of a house's together.
pub const FADE_ALL: f64 = 0.28;
/// How much of it is in the first hour.
pub const FADE_PACE: f64 = 3.0;
pub const OFTEN_DAYS: u8 = 6;

/// The chance that a bargain seen `hours` ago is still on sale under its
/// ceiling, for an item with one on `days` of the last seven:
/// `1 + FADE_PACE × hours` to the power of minus [`FADE_OFTEN`] or
/// [`FADE_OTHER`]. Measured on the 36 houses in December 2026 (docs/MARKET-DATA.md); the addon counts the
/// same (Spots.lua `P.StillThere`; the shared cases are
/// `fixtures/parity.lua`'s `still_there`).
pub fn still_there(hours: f64, days: u8) -> f64 {
    faded(hours, if days >= OFTEN_DAYS { FADE_OFTEN } else { FADE_OTHER })
}

/// The share of a house's bargains of `hours` ago still there.
pub fn still_there_of_all(hours: f64) -> f64 {
    faded(hours, FADE_ALL)
}

fn faded(hours: f64, by: f64) -> f64 {
    let hours = if hours.is_finite() { hours.max(0.0) } else { 0.0 };
    (1.0 + FADE_PACE * hours).powf(-by)
}

/// An item bargains come back on, with the price to buy it under.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct BargainSpot {
    pub item_id: ItemId,
    pub name: String,
    /// How many of the last seven days it was on sale under the bargains'
    /// ceiling at this house.
    pub days: u8,
    /// Highest unit price worth paying.
    pub max_buy: Copper,
    /// The price to resell it at, and what is left of a unit then (after
    /// the cut and the deposits expected to be lost).
    pub sell_unit: Copper,
    pub net_unit: Copper,
    /// The most units worth buying: the player's share of a day's sales.
    pub quantity: u64,
    pub sold_per_day: f64,
    /// The lowest price asked now, or when the prices were read.
    pub lowest: Copper,
}

impl BargainSpot {
    /// One is on sale under the ceiling, at the prices known.
    pub fn standing(&self) -> bool {
        self.lowest > 0 && self.lowest <= self.max_buy
    }
}

/// The items of `items` (each with the days of the last seven it had a
/// bargain; the ones to look at first, first) with the ceiling
/// [`find_flips`] would give them at today's prices: what to ask the
/// auction house for, and to buy when it is under. In the same order.
pub fn bargain_spots(book: &PriceBook, references: &HashMap<ItemId, Reference>, params: &FlipParams, items: &[(ItemId, u8)]) -> Vec<BargainSpot> {
    items
        .iter()
        .filter_map(|&(id, days)| {
            let q = book.to_buy(id)?;
            let t = terms(book, &q, references, params).filter(|t| t.units > 0)?;
            Some(BargainSpot {
                item_id: id,
                name: book.name(id),
                days,
                max_buy: t.threshold,
                sell_unit: t.sell_unit,
                net_unit: t.net_unit,
                quantity: t.units,
                sold_per_day: t.sold,
                lowest: q.min_buyout,
            })
        })
        .collect()
}

/// Items whose current minimum (of others: the player's own listings are
/// not on sale to it) is well below their reference price, the ones that
/// make the most of the budget first ([`purse_worth`]). Never gear whose
/// price counts several versions together ([`PriceBook::versioned`]).
///
/// Where the world's price of an item is known
/// ([`PriceBook::with_world_moves`]) there is a second kind: goods not cheap
/// enough for today's price of this house, but cheap for the price they are
/// expected to have in three days ([`crate::pricing::toward_world`]), since
/// the fall is this house's alone ([`FlipOpportunity::comeback`]) or the
/// price rose everywhere and stays up. [`ahead_more`] is asked of them.
/// Measured on four evenings of 36 houses in December 2026 (`capital
/// market-data rivals`, docs/MARKET-DATA.md): with 100g to spend 43g earned
/// an evening where the first kind alone earned 36g, 92 purchases in 100
/// paying either way.
pub fn find_flips(
    book: &PriceBook,
    references: &HashMap<ItemId, Reference>,
    params: &FlipParams,
) -> Vec<FlipOpportunity> {
    let mut out = Vec::new();
    for q in book.quotes().filter_map(|q| book.to_buy(q.item_id)) {
        if q.min_buyout <= 0 {
            continue;
        }
        let Some(Terms { sold, reference, base, sell_unit, net_unit, threshold, units: demand_cap, ahead }) = terms(book, &q, references, params) else { continue };
        // What a unit nets at the price expected in three days, for the
        // order alone; and the line: sure at today's price, or counting on
        // those days.
        let coming = book.expected_price(q.item_id, crate::pricing::COMEBACK_DAYS).map_or(0, |p| book.fees.net_of_cut((p as f64 * 0.98).floor() as Copper));
        let worth = ahead.map_or(net_unit, |a| a.net_unit).max(coming);
        let days_ahead = ahead.filter(|_| q.min_buyout > threshold);
        let (base, sell_unit, net_unit, threshold, share, comeback) = match days_ahead {
            Some(a) => (a.base, a.sell_unit, a.net_unit, a.threshold, params.min_discount + ahead_more(params.budget), a.comeback),
            None => (base, sell_unit, net_unit, threshold, params.min_discount, false),
        };
        if q.min_buyout > threshold {
            continue;
        }
        let discount = 1.0 - q.min_buyout as f64 / base as f64;
        let net_per_unit = net_unit - q.min_buyout;
        if net_per_unit < params.min_profit_per_unit {
            continue;
        }

        if demand_cap == 0 {
            continue;
        }
        // Without the order book only the lowest price is a listing we know
        // of: one unit at that price. Every further unit would cost an
        // unknown price between it and the market value, and a profit
        // counted on units that may not be there is no profit.
        let (available, estimated) = if q.depth.is_empty() {
            (1, true)
        } else {
            (q.depth.iter().filter(|l| l.price <= threshold).map(|l| l.quantity).sum(), false)
        };
        let mut quantity = available.min(demand_cap);
        let cost = |n: u64| if q.depth.is_empty() { q.min_buyout.saturating_mul(n as Copper) } else { cost_of(book, q.item_id, n, q.min_buyout) };

        // Fit the budget, walking the book when possible.
        let mut total_cost = cost(quantity);
        while quantity > 0 && total_cost > params.budget {
            quantity = quantity * 3 / 4;
            total_cost = cost(quantity);
        }
        if quantity == 0 {
            continue;
        }
        let total_profit = net_per_unit.saturating_mul(quantity as Copper)
            - (total_cost - q.min_buyout.saturating_mul(quantity as Copper));
        // The line as a whole: its share of the capital, and a least
        // amount (75 units for 1g 55s earning 75c are no bargain).
        if !bargain_worth(total_profit, total_cost, share) {
            continue;
        }
        let gain = worth.saturating_mul(quantity as Copper) - total_cost;
        out.push((purse_worth(gain, total_cost, params.budget), FlipOpportunity {
            item_id: q.item_id,
            name: book.name(q.item_id),
            buy_unit: q.min_buyout,
            quantity,
            quantity_estimated: estimated,
            max_quantity: demand_cap,
            reference,
            sell_unit,
            max_buy: threshold,
            net_per_unit,
            total_cost,
            total_profit,
            roi: if total_cost > 0 { total_profit as f64 / total_cost as f64 } else { 0.0 },
            discount,
            sold_per_day: sold,
            ahead: days_ahead.is_some(),
            comeback,
            outcome: None,
            crowded: book.usual_units(q.item_id).and_then(|u| crate::moves::crowded(q.quantity, u)),
            warning: None,
        }));
    }
    out.sort_by(|(a, x), (b, y)| b.total_cmp(a).then(y.total_profit.cmp(&x.total_profit)).then(x.item_id.cmp(&y.item_id)));
    out.into_iter().map(|(_, f)| f).collect()
}

fn cost_of(book: &PriceBook, item: ItemId, quantity: u64, fallback_unit: Copper) -> Copper {
    book.acquire(item, quantity)
        .map(|a| a.total)
        .unwrap_or_else(|| fallback_unit.saturating_mul(quantity as Copper))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::auctions::{MarketSnapshot, PriceLevel, SourceKind};
    use crate::crafting::fixtures::quote;
    use crate::fees::FeeSchedule;
    use crate::market::{House, MarketKey, Region};

    fn book(house: House, quotes: Vec<crate::auctions::PriceQuote>) -> PriceBook {
        let s = MarketSnapshot { market: MarketKey::new(Region::Eu, "normal", house), source: SourceKind::Demo, taken_at: 0, quotes };
        PriceBook::new(&s, &[], FeeSchedule::for_house(house))
    }

    #[test]
    fn finds_flip_with_history_reference() {
        // Today's market value is still 10s: one cheap batch is the bargain.
        let mut q = quote(1, 600, 1_000, 100, Some(40.0));
        q.depth = vec![PriceLevel { price: 600, quantity: 6 }, PriceLevel { price: 1_000, quantity: 94 }];
        let b = book(House::Alliance, vec![q, quote(2, 100, 100, 10, Some(40.0))]);
        let refs: HashMap<ItemId, Reference> =
            [(1, Reference { price: 1_000, kind: ReferenceKind::HistoryMedian })].into_iter().collect();
        let flips = find_flips(&b, &refs, &FlipParams { budget: 1_000_000, ..Default::default() });
        assert_eq!(flips.len(), 1);
        let f = &flips[0];
        assert_eq!(f.item_id, 1);
        assert_eq!(f.quantity, 6, "only the units under the bargain threshold");
        assert!(!f.quantity_estimated);
        assert_eq!(f.sell_unit, 980);
        assert_eq!(f.net_per_unit, 980 - 49 - 600);
        assert_eq!(f.total_cost, 3_600);
    }

    #[test]
    fn a_market_sliding_below_its_history_is_no_bargain() {
        // History median 1g, market value today 60s, cheapest 58s: buying at
        // 58s to resell at 98s is a loss, not a bargain.
        let mut q = quote(7, 5_800, 6_000, 300, Some(100.0));
        q.median = 6_000;
        let b = book(House::Alliance, vec![q]);
        let mut refs = HashMap::new();
        refs.insert(7, Reference { price: 10_000, kind: ReferenceKind::HistoryMedian });
        let flips = find_flips(&b, &refs, &FlipParams { budget: 10_000_000, ..Default::default() });
        assert!(flips.is_empty(), "{flips:?}");
        // The same listing at 40s under a 60s market is one, resold under 60s.
        let mut q = quote(7, 4_000, 6_000, 300, Some(100.0));
        q.median = 6_000;
        let b = book(House::Alliance, vec![q]);
        let f = &find_flips(&b, &refs, &FlipParams { budget: 10_000_000, ..Default::default() })[0];
        assert!(f.sell_unit <= 6_000 && f.max_buy <= 4_800, "{f:?}");
    }

    #[test]
    fn a_bargain_is_resold_at_the_price_expected_not_at_todays_peak() {
        // The 14-day reference and today's market value both say 10s, but
        // the item usually sold for 6s 40c this past week: by the time the
        // units sell, its value is expected half-way back (√(1 000 × 640) =
        // 800), so a 6s listing resells at 98 % of 8s, not of 10s.
        let mut q = quote(1, 600, 1_000, 100, Some(40.0));
        q.depth = vec![PriceLevel { price: 600, quantity: 6 }, PriceLevel { price: 1_000, quantity: 94 }];
        let refs: HashMap<ItemId, Reference> = [(1, Reference { price: 1_000, kind: ReferenceKind::HistoryMedian })].into_iter().collect();
        let b = book(House::Alliance, vec![q]).with_usual(HashMap::from([(1, 640)]));
        let flips = find_flips(&b, &refs, &FlipParams { budget: 1_000_000, ..Default::default() });
        assert_eq!(flips[0].sell_unit, 784, "{flips:?}");
        // The threshold moves with it: 20 % under 8s is 6s 40c, but a unit
        // resold at 7s 84c nets 7s 45c after the cut, and 20 % of what it
        // cost only up to 6s 20c.
        assert_eq!(flips[0].max_buy, 620, "the bargain threshold moves with it");
    }

    #[test]
    fn a_bargain_earns_the_share_it_states_or_is_none() {
        // At Blackwater (15 % cut) 21 % under the price nets about 5 %:
        // no bargain. The most worth paying is what still nets 20 %.
        let mut q = quote(1, 790, 1_000, 100, Some(40.0));
        q.depth = vec![PriceLevel { price: 790, quantity: 6 }, PriceLevel { price: 1_000, quantity: 94 }];
        let refs: HashMap<ItemId, Reference> = [(1, Reference { price: 1_000, kind: ReferenceKind::HistoryMedian })].into_iter().collect();
        let neutral = book(House::Neutral, vec![q.clone()]);
        assert!(find_flips(&neutral, &refs, &FlipParams { budget: 1_000_000, ..Default::default() }).is_empty());
        // At 6s 50c it nets 28 %: a bargain, its ceiling 6s 94c (833 / 1.2).
        q.min_buyout = 650;
        q.depth[0].price = 650;
        let f = &find_flips(&book(House::Neutral, vec![q]), &refs, &FlipParams { budget: 1_000_000, ..Default::default() })[0];
        assert_eq!((f.max_buy, f.quantity, f.net_per_unit), (694, 6, 833 - 650));
        assert!(f.total_profit as f64 >= 0.2 * f.total_cost as f64);
        // A line far under the price that earns crumbs: one 50c unit
        // netting 43c (86 %) is under the least a line must earn (1s).
        let small = book(House::Alliance, vec![quote(2, 50, 100, 10, Some(40.0))]);
        let refs: HashMap<ItemId, Reference> = [(2, Reference { price: 100, kind: ReferenceKind::HistoryMedian })].into_iter().collect();
        assert!(find_flips(&small, &refs, &FlipParams { budget: 1_000_000, ..Default::default() }).is_empty());
    }

    #[test]
    fn the_bargains_floor() {
        assert_eq!(bargain_ceiling(931, 800, 0.2), Some(775), "the share binds");
        assert_eq!(bargain_ceiling(1_200, 800, 0.2), Some(800), "the discount binds");
        assert_eq!(bargain_ceiling(1, 800, 0.2), None);
        assert_eq!(bargain_ceiling(208, 207, 0.2), Some(173));
        assert!(bargain_worth(100, 400, 0.2) && !bargain_worth(99, 400, 0.2), "the least a line earns: 1s");
        assert!(bargain_worth(2_000, 10_000, 0.2) && !bargain_worth(1_999, 10_000, 0.2), "a fifth of the capital");
        assert!(!bargain_worth(75, 15_525, 0.2), "75 units for 1g 55s earning 75c");
        assert!(bargain_worth(1, 1, 0.0) && !bargain_worth(0, 1, 0.0), "without a share, a profit");
    }

    #[test]
    fn where_bargains_come_back_has_the_ceiling_of_a_bargain() {
        // The same item with nothing cheap now: no bargain, but the price
        // to buy it under is the one its bargain had.
        let refs: HashMap<ItemId, Reference> = [(1, Reference { price: 1_000, kind: ReferenceKind::HistoryMedian })].into_iter().collect();
        let params = FlipParams { budget: 1_000_000, ..Default::default() };
        let cheap = book(House::Alliance, vec![quote(1, 600, 1_000, 100, Some(40.0))]);
        let dear = book(House::Alliance, vec![quote(1, 990, 1_000, 100, Some(40.0)), quote(2, 100, 100, 10, Some(2.0))]);
        let flip = &find_flips(&cheap, &refs, &params)[0];
        assert!(find_flips(&dear, &refs, &params).is_empty());
        let spots = bargain_spots(&dear, &refs, &params, &[(9, 7), (2, 6), (1, 5)]);
        assert_eq!(spots.len(), 1, "one not on sale and one that sells too little are left out: {spots:?}");
        let s = &spots[0];
        assert_eq!((s.item_id, s.days, s.max_buy, s.sell_unit, s.quantity, s.lowest), (1, 5, flip.max_buy, flip.sell_unit, flip.max_quantity, 990));
        assert!(!s.standing());
        assert!(bargain_spots(&cheap, &refs, &params, &[(1, 5)])[0].standing());
        // What waits to be sold already fills the share: nothing to look for.
        let full = FlipParams { waiting: [(1, 10)].into_iter().collect(), ..params };
        assert!(bargain_spots(&dear, &refs, &full, &[(1, 5)]).is_empty());
    }

    /// An item that usually sells for 10s, `today` at this house, its lowest
    /// listing at `low`, 100 units on sale as usual.
    fn known(today: i64, low: i64, world: Option<f64>) -> PriceBook {
        let mut q = quote(1, low, today, 100, Some(40.0));
        q.depth = vec![PriceLevel { price: low, quantity: 6 }, PriceLevel { price: today.max(low), quantity: 94 }];
        let b = book(House::Alliance, vec![q]).with_usual(HashMap::from([(1, 1_000)])).with_usual_units(HashMap::from([(1, 100.0)]));
        match world {
            Some(w) => b.with_world_moves(HashMap::from([(1, w)])),
            None => b,
        }
    }

    #[test]
    fn a_price_down_at_this_house_alone_is_a_bargain_of_its_own_kind() {
        let refs: HashMap<ItemId, Reference> = [(1, Reference { price: 1_000, kind: ReferenceKind::HistoryMedian })].into_iter().collect();
        let params = FlipParams { budget: 100_000, ..Default::default() };
        let of = |b: &PriceBook| find_flips(b, &refs, &params);
        // The whole price is down to 6s: nothing under today's price, but
        // 8s 28c is expected in three days (what a unit nets then is 770).
        let f = &of(&known(600, 560, Some(0.0)))[0];
        assert!(f.ahead && f.comeback, "{f:?}");
        assert_eq!(f.paid_in_ten(), Some(AHEAD_PAID[0]));
        assert_eq!(FlipOpportunity { crowded: Some(2.0), ..f.clone() }.paid_in_ten(), None, "much more on sale: no such figure");
        assert_eq!((f.sell_unit, f.quantity, f.max_buy), (811, 6, 571), "35 % asked, not 20");
        assert!(f.total_profit as f64 >= 0.35 * f.total_cost as f64);
        // Without the world's prices, or when the world fell as much: none.
        assert!(of(&known(600, 560, None)).is_empty());
        assert!(of(&known(600, 560, Some((0.6f64).ln()))).is_empty());
        // Too dear for what is asked of it: none.
        assert!(of(&known(600, 580, Some(0.0))).is_empty());
        // A listing cheap at today's price is a bargain as ever, resold at
        // today's price.
        let f = &of(&known(600, 400, Some(0.0)))[0];
        assert!(!f.ahead && !f.comeback && f.sell_unit == 588 && f.paid_in_ten().is_none(), "{f:?}");
        // A purse with gold to spare takes a smaller return.
        let rich = FlipParams { budget: 100_000_000, ..Default::default() };
        let f = &find_flips(&known(600, 580, Some(0.0)), &refs, &rich)[0];
        assert!(f.comeback && f.max_buy > 600, "{f:?}");
        assert_eq!((ahead_more(1_000_000), ahead_more(10_000_000), ahead_more(0)), (AHEAD_MORE, 0.0, AHEAD_MORE));
        assert!((ahead_more(3_162_278) - AHEAD_MORE / 2.0).abs() < 1e-6);
    }

    #[test]
    fn a_price_up_everywhere_is_bought_for_what_stays_of_it() {
        // 20s here as everywhere, against 10s a week ago: at 11s nothing is
        // cheap for the week, but the world's price stays.
        let refs: HashMap<ItemId, Reference> = [(1, Reference { price: 1_000, kind: ReferenceKind::HistoryMedian })].into_iter().collect();
        let params = FlipParams { budget: 100_000, ..Default::default() };
        let f = &find_flips(&known(2_000, 1_100, Some((2.0f64).ln())), &refs, &params)[0];
        assert!(f.ahead && !f.comeback && f.sell_unit == 1_960 && f.paid_in_ten() == Some(AHEAD_PAID[1]), "{f:?}");
        assert!(find_flips(&known(2_000, 1_100, None), &refs, &params).is_empty());
        // Up at this house alone, most of it goes.
        let alone = find_flips(&known(2_000, 1_100, Some(0.0)), &refs, &params);
        assert!(alone.is_empty(), "{alone:?}");
    }

    #[test]
    fn the_bargains_that_make_the_most_of_the_purse_come_first() {
        // Six units of 1g earning 2g 60s in all; six of 5s earning 2s 60c:
        // the return is the same, the purse decides.
        let dear = |id, k: i64| {
            let mut q = quote(id, 500 * k, 1_000 * k, 100, Some(40.0));
            q.depth = vec![PriceLevel { price: 500 * k, quantity: 6 }, PriceLevel { price: 1_000 * k, quantity: 94 }];
            q
        };
        let mut cheap = dear(2, 1);
        cheap.min_buyout = 200;
        cheap.depth[0].price = 200;
        let b = book(House::Alliance, vec![dear(1, 20), cheap]);
        let refs: HashMap<ItemId, Reference> = [(1, 20_000), (2, 1_000)].map(|(i, price)| (i, Reference { price, kind: ReferenceKind::HistoryMedian })).into_iter().collect();
        let order = |budget| find_flips(&b, &refs, &FlipParams { budget, ..Default::default() }).iter().map(|f| f.item_id).collect::<Vec<_>>();
        assert_eq!(order(10_000_000), vec![1, 2], "with gold to spare, the most gold");
        assert_eq!(order(20_000), vec![2, 1], "with little, the most on what it costs");
    }

    #[test]
    fn flips_fit_budget() {
        let b = book(House::Alliance, vec![quote(1, 600, 1_000, 100, Some(40.0))]);
        let refs: HashMap<ItemId, Reference> =
            [(1, Reference { price: 1_000, kind: ReferenceKind::HistoryMedian })].into_iter().collect();
        let flips = find_flips(&b, &refs, &FlipParams { budget: 2_000, ..Default::default() });
        assert!(flips[0].total_cost <= 2_000);
        assert!(flips[0].quantity_estimated);
    }

    #[test]
    fn without_the_order_book_a_bargain_is_the_one_listing_known() {
        // Lowest price 6s, market value 10s, no order book: one unit at 6s
        // is known; the rest of the "cheap" units would cost up to 10s.
        let b = book(House::Alliance, vec![quote(1, 600, 1_000, 100, Some(40.0))]);
        let refs: HashMap<ItemId, Reference> = [(1, Reference { price: 1_000, kind: ReferenceKind::HistoryMedian })].into_iter().collect();
        let f = &find_flips(&b, &refs, &FlipParams { budget: 1_000_000, ..Default::default() })[0];
        assert_eq!((f.quantity, f.quantity_estimated, f.total_cost), (1, true, 600));
        assert_eq!(f.total_profit, f.net_per_unit);
        assert!(f.total_profit > 0, "a bargain never shows a loss: {f:?}");
        assert_eq!(f.max_quantity, 10, "in game the ceiling buys up to a quarter of the 40 sold a day");
        // Dearer than the budget: no bargain for this player.
        assert!(find_flips(&b, &refs, &FlipParams { budget: 500, ..Default::default() }).is_empty());
    }
}
