//! What merchants sell, as the addon saw it, and the trades it enables:
//! auction listings below what a vendor pays (instant, no auction cut),
//! goods a merchant sells for less than they net at auction (bought from
//! the merchant, sold at auction), and the gold value of a Merchant's
//! Favor point.
//!
//! An offer holds while the game is the one it was seen in: Blizzard
//! changes merchants' prices with the client's builds (on 9 December six
//! reagents went from 10 g to 2 g), so an offer seen under an older build
//! than the newest one seen is not used ([`current_offers`]). And a price
//! is the one the character who saw it pays (reputation discounts): a
//! character keeps its own price where it saw the merchant itself. The
//! addon applies the same rule (Resale.lua, `fixtures/parity.lua`'s
//! `offers`).

use std::cmp::Ordering;
use std::collections::HashMap;

use serde::{Deserialize, Serialize};

use crate::item::{ItemInfo, Quality};
use crate::money::Copper;
use crate::pricing::PriceBook;
use crate::trading::{FlipParams, Reference, ReferenceKind};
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

/// An offer as it was seen: under which client build, and by which
/// character (its id; the merchant's latest visitor for the offers of the
/// latest visit). `None`: not known (seen before builds were kept).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct SeenOffer {
    pub offer: MerchantOffer,
    pub build: Option<String>,
    pub character: Option<String>,
}

impl From<MerchantOffer> for SeenOffer {
    fn from(offer: MerchantOffer) -> Self {
        SeenOffer { offer, build: None, character: None }
    }
}

impl std::ops::Deref for SeenOffer {
    type Target = MerchantOffer;
    fn deref(&self) -> &MerchantOffer {
        &self.offer
    }
}

/// The order of two client builds ("1.60.1.71309"): number by number, a
/// build that goes on past the other's numbers the newer ("1.60.1.71309"
/// after the version "1.60.1"); a part that is not a number counts 0.
pub fn compare_builds(a: &str, b: &str) -> Ordering {
    let parts = |s: &str| s.trim().split('.').map(|p| p.trim().parse::<u64>().unwrap_or(0)).collect::<Vec<_>>();
    parts(a).cmp(&parts(b))
}

/// The newest of the builds given (`None` when none is known).
pub fn newest_build<'a>(builds: impl IntoIterator<Item = Option<&'a str>>) -> Option<&'a str> {
    builds.into_iter().flatten().filter(|b| !b.trim().is_empty()).fold(None, |best, b| match best {
        Some(x) if compare_builds(x, b) != Ordering::Less => Some(x),
        _ => Some(b),
    })
}

/// The game's version of a build: its first three numbers (`1.60.1` of
/// `1.60.1.71309`). Hotfix builds change only the last one.
fn version(build: &str) -> Vec<u64> {
    build.trim().split('.').take(3).map(|p| p.trim().parse::<u64>().unwrap_or(0)).collect()
}

/// Whether an offer seen under `build` still holds when `newest` is the
/// newest build seen: seen under the same game version (the client
/// changes build every day or two with hotfixes, which rarely touch a
/// merchant; a newer sighting of the same merchant's item replaces it in
/// [`current_offers`]), or a newer one. An offer whose build is not known
/// counts as older than any build that is (it was seen before builds were
/// kept); with no build known at all, every offer holds.
pub fn holds(build: Option<&str>, newest: Option<&str>) -> bool {
    match (build.filter(|b| !b.trim().is_empty()), newest) {
        (_, None) => true,
        (None, Some(_)) => false,
        (Some(b), Some(n)) => compare_builds(b, n) != Ordering::Less || version(b) == version(n),
    }
}

/// The offers in use, one for each merchant and item: those that hold
/// ([`holds`]) against the newest build (`newest`, else the newest of the
/// offers' own), the one seen under the newest build first; for
/// `character`, the price it saw itself under that build, else the latest
/// one seen.
pub fn current_offers(rows: &[SeenOffer], newest: Option<&str>, character: Option<&str>) -> Vec<MerchantOffer> {
    let newest = newest_build(rows.iter().map(|r| r.build.as_deref()).chain(std::iter::once(newest)));
    let mut best: HashMap<(u32, ItemId), &SeenOffer> = HashMap::new();
    for r in rows.iter().filter(|r| holds(r.build.as_deref(), newest)) {
        let own = |x: &SeenOffer| character.is_some() && x.character.as_deref() == character;
        // A newer build's sighting replaces an older one's (a hotfix may
        // have changed the price); within one build, the character's own,
        // then the latest.
        let newer = |x: &SeenOffer, y: &SeenOffer| match (x.build.as_deref(), y.build.as_deref()) {
            (Some(a), Some(b)) => compare_builds(a, b),
            (Some(_), None) => Ordering::Greater,
            (None, Some(_)) => Ordering::Less,
            (None, None) => Ordering::Equal,
        };
        match best.get(&(r.npc_id, r.item_id)) {
            Some(b) if newer(b, r) == Ordering::Greater => {}
            Some(b) if newer(b, r) == Ordering::Equal && own(b) && !own(r) => {}
            Some(b) if newer(b, r) == Ordering::Equal && own(b) == own(r) && b.seen_at >= r.seen_at => {}
            _ => {
                best.insert((r.npc_id, r.item_id), r);
            }
        }
    }
    let mut out: Vec<MerchantOffer> = best.into_values().map(|r| r.offer.clone()).collect();
    out.sort_by_key(|o| (o.npc_id, o.item_id));
    out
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
/// The bargains' rule holds here too ([`crate::trading::bargain_ceiling`]
/// and [`crate::trading::bargain_worth`], at their default share): only
/// listings at which a unit earns that share of its price, a line that
/// earns that share of its capital (a ceiling one copper under the
/// merchant's price made 75 units for 1g 55s earn 75c).
pub fn vendor_flips(book: &PriceBook, vendor_sell: impl Fn(ItemId) -> Option<Copper>, min_profit: Copper) -> Vec<VendorFlip> {
    let share = FlipParams::default().min_discount;
    let mut out = Vec::new();
    for q in book.quotes().filter_map(|q| book.to_buy(q.item_id)).filter(|q| q.is_base() && q.min_buyout > 0) {
        let Some(vs) = vendor_sell(q.item_id).filter(|v| *v > 0) else { continue };
        let Some(max_unit) = crate::trading::bargain_ceiling(vs, vs - 1, share) else { continue };
        if q.min_buyout > max_unit {
            continue;
        }
        let (mut quantity, mut cost) = (0u64, 0i64);
        if q.depth.is_empty() {
            // Only the cheapest price is known: count one auction's worth.
            let units = (q.quantity / u64::from(q.auctions.max(1))).max(1);
            quantity = units;
            cost = q.min_buyout.saturating_mul(units as i64);
        } else {
            for level in q.depth.iter().filter(|l| l.price <= max_unit) {
                quantity += level.quantity;
                cost = cost.saturating_add(level.price.saturating_mul(level.quantity as i64));
            }
        }
        let profit = vs.saturating_mul(quantity as i64) - cost;
        if quantity == 0 || profit < min_profit || !crate::trading::bargain_worth(profit, cost, share) {
            continue;
        }
        out.push(VendorFlip { item_id: q.item_id, name: book.name(q.item_id), vendor_sell: vs, quantity, cost, profit, max_unit });
    }
    out.sort_by_key(|f| std::cmp::Reverse(f.profit));
    out
}

/// The bargains' price to resell an item at on this house
/// ([`crate::trading::find_flips`]'s `sell_unit`, the price a post is
/// listed at): 98 % of the lowest of its reference (the local history's
/// median, else the order book's), today's market value and the value it
/// is expected to have by the time it sells. `None` without a price.
/// Written apart from `find_flips` (which keeps its own copy); a test
/// checks that the two agree.
pub fn bargain_sell_unit(book: &PriceBook, references: &HashMap<ItemId, Reference>, item: ItemId) -> Option<Copper> {
    let q = book.quote(item)?;
    let reference = references.get(&item).copied().unwrap_or(Reference { price: q.median, kind: ReferenceKind::SnapshotMedian });
    if reference.price <= 0 {
        return None;
    }
    let base = if q.market_value > 0 { reference.price.min(q.market_value) } else { reference.price };
    let base = book.expected_price(item, 1.0).filter(|p| *p > 0).map_or(base, |p| base.min(p));
    let sell = ((base as f64) * 0.98).floor() as Copper;
    (sell > 0).then_some(sell)
}

/// The bargains' cap on the units of an item (`find_flips`' demand cap):
/// the player's share (`max_share`) of a day's sales, at least one unit.
/// `None` when the sales a day are unknown or none: no quantity is
/// guessed.
pub fn share_cap(sold_per_day: Option<f64>, max_share: f64) -> Option<u64> {
    let sold = sold_per_day.filter(|s| s.is_finite() && *s > 0.0)?;
    let share = if max_share.is_finite() { max_share.clamp(0.0, 1.0) } else { 0.0 };
    Some(((sold * share).floor() as u64).max(1))
}

/// One unit bought from a merchant and sold at auction (the shared cases
/// are `fixtures/parity.lua`'s `resale`).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ResaleUnit {
    /// What a unit costs at the merchant: the purchase's price over the
    /// units it gives, rounded up.
    pub buy_unit: Copper,
    /// What a unit nets at auction: the resale price less the cut (rounded
    /// down) less the deposits expected to be lost on it.
    pub net_unit: Copper,
    pub profit_unit: Copper,
}

/// A purchase of `stack` units at `price` from a merchant, a unit sold at
/// `sell_unit` with a cut of `cut_bps` and `deposit_loss` copper of
/// deposits expected to be lost a unit.
pub fn resale_unit(price: Copper, stack: u32, sell_unit: Copper, cut_bps: u32, deposit_loss: Copper) -> ResaleUnit {
    let stack = Copper::from(stack.max(1));
    let buy_unit = if price > 0 { (price + stack - 1) / stack } else { price };
    let net_unit = crate::crafting::net_of_cut(sell_unit, cut_bps) - deposit_loss;
    ResaleUnit { buy_unit, net_unit, profit_unit: net_unit - buy_unit }
}

/// Goods a merchant sells for less than they net at auction.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct MerchantResale {
    pub item_id: ItemId,
    pub name: String,
    pub npc_id: u32,
    pub merchant: String,
    /// The faction of the character who saw the merchant (`alliance`,
    /// `horde`): the one that can buy from it.
    pub faction: Option<String>,
    /// Units a purchase gives.
    pub stack: u32,
    pub buy_unit: Copper,
    /// Limited supply (purchases left when seen); `None`: unlimited.
    pub available: Option<u32>,
    /// The bargains' resale price at auction ([`bargain_sell_unit`]).
    pub sell_unit: Copper,
    pub net_unit: Copper,
    pub profit_unit: Copper,
    /// Units to buy: the player's share of a day's sales ([`share_cap`]),
    /// no more than one trip carries ([`trip_units`]) nor the merchant
    /// has, in whole purchases, within the budget.
    pub quantity: u64,
    /// What the purchases cost at the merchant.
    pub cost: Copper,
    pub profit: Copper,
    pub sold_per_day: f64,
    /// Where the sales a day come from, in words (set by the engine).
    #[serde(default)]
    pub evidence: String,
    /// Where the offer comes from (set by the engine): `visited` (a
    /// merchant the player's characters saw) or `catalogue` (the world
    /// catalogue's, which the player's own prices override).
    #[serde(default)]
    pub origin: String,
    /// Where a catalogue merchant stands, in words («Duskwood 73.7, 48.8»;
    /// set by the engine, empty when not known).
    #[serde(default)]
    pub place: String,
    /// The same as a map and its percentages (set by the engine), for the
    /// way there in game.
    #[serde(default)]
    pub spot: Option<(u32, f64, f64)>,
}

impl MerchantResale {
    /// What the merchant asks for one purchase (of `stack` units).
    pub fn lot(&self) -> Copper {
        let purchases = (self.quantity / u64::from(self.stack.max(1))).max(1);
        self.cost / purchases as Copper
    }
}

/// The most a merchant good is counted on to fetch at auction: ten times
/// what the merchant asks a unit. Anyone can buy it from the merchant, so
/// buyers pay a premium for the walk, not more: on every house's prices of
/// 18 December 2026, in the markets with real volume (50 sold a day or
/// more, on 5 auctions or more) 9 merchant goods in 10 sold under 8 times
/// their merchant price and 19 in 20 under 13 times, while in the thin
/// ones 1 in 10 was listed at over 40 times (a listing nobody buys). The
/// shared cases are `fixtures/parity.lua`'s `resale_markup`.
pub const RESALE_MARKUP: Copper = 10;

/// The price a merchant good is counted on to fetch: `sell` (the bargains'
/// price), never above [`RESALE_MARKUP`] times `buy_unit`.
pub fn resale_ceiling(sell: Copper, buy_unit: Copper) -> Copper {
    sell.min(buy_unit.max(1).saturating_mul(RESALE_MARKUP))
}

/// Gear every merchant of its kind sells (white or grey armor and
/// weapons): never resold at auction, where its listings hardly sell (an
/// Alliance house of Europe, 18 December 2026: of 40 cloth bracers listed
/// over a day, none sold, 28 expired, 12 were withdrawn).
pub fn plain_gear(info: &ItemInfo) -> bool {
    let gear = info.class_name.as_deref().is_some_and(|c| c.eq_ignore_ascii_case("armor") || c.eq_ignore_ascii_case("weapon"));
    gear && matches!(info.quality, Some(Quality::Poor | Quality::Common))
}

/// The units a resale may add behind those already on sale at or under its
/// price (`ahead`): what sells within the crafts' wait
/// ([`crate::planner::SUPPLY_WAIT_DAYS`], three days) at `sold_per_day`,
/// less what stands ahead. Anyone can buy the good from the merchant and
/// post it too: a book that already holds more than three days of sales at
/// the price is no room for more (the shared cases are
/// `fixtures/parity.lua`'s `resale_wait`).
pub fn within_wait(sold_per_day: f64, ahead: u64) -> u64 {
    if !(sold_per_day.is_finite() && sold_per_day > 0.0) {
        return 0;
    }
    ((crate::planner::SUPPLY_WAIT_DAYS * sold_per_day).floor() as u64).saturating_sub(ahead)
}

/// A merchant line is one trip: what it buys fits in one bag, 16 slots.
pub const TRIP_SLOTS: u64 = 16;

/// The units one trip to a merchant carries ([`TRIP_SLOTS`]) of an item
/// that stacks to `max_stack` (20 when the client has not said). However
/// many a day's sales would take, a line never asks for more (the shared
/// cases are `fixtures/parity.lua`'s `resale_trip`).
pub fn trip_units(max_stack: Option<u32>) -> u64 {
    TRIP_SLOTS * u64::from(max_stack.filter(|s| *s > 0).unwrap_or(20))
}

/// What merchants sell for gold that nets more at auction, on this house
/// (`book`): the offers seen since `seen_since` of goods that can be
/// traded (`tradeable`), of `faction` when given (an offer whose faction
/// is not known is kept), the cheapest merchant of each item. Each unit
/// is sold at the bargains' price ([`bargain_sell_unit`]), never above
/// [`RESALE_MARKUP`] times the merchant's ([`resale_ceiling`]), after the
/// cut and the deposits expected to be lost (`params.duration`), and earns
/// at least the bargains' least profit (`params.min_profit_per_unit`), of
/// an item that sells as much a day as a bargain's must
/// (`params.min_sold_per_day`), never white or grey gear ([`plain_gear`]);
/// the units are the player's share of a day's sales as the bargains count it
/// ([`share_cap`] at `params.max_share`, less what waits to be sold,
/// [`crate::trading::share_left`]), never more than one trip
/// carries ([`trip_units`]), the merchant's limited supply or the budget
/// buys, nor than sells within three days behind the units already on
/// sale at its price ([`within_wait`]). An item whose sales a day are
/// unknown is not listed. Best total profit first.
pub fn merchant_resales<'a>(
    book: &PriceBook,
    references: &HashMap<ItemId, Reference>,
    offers: impl IntoIterator<Item = &'a MerchantOffer>,
    params: &FlipParams,
    faction: Option<&str>,
    tradeable: impl Fn(ItemId) -> bool,
    seen_since: Timestamp,
) -> Vec<MerchantResale> {
    let unit_of = |o: &MerchantOffer| o.price.map(|p| resale_unit(p, o.stack, 0, 0, 0).buy_unit);
    let mut cheapest: HashMap<ItemId, &MerchantOffer> = HashMap::new();
    for o in offers {
        if o.price.map_or(true, |p| p <= 0) || o.favor.is_some() || o.seen_at < seen_since || o.available == Some(0) || !tradeable(o.item_id) {
            continue;
        }
        if let (Some(want), Some(seen)) = (faction, o.faction.as_deref()) {
            if !seen.is_empty() && !seen.eq_ignore_ascii_case(want) {
                continue;
            }
        }
        match cheapest.get(&o.item_id) {
            Some(b) if unit_of(b) <= unit_of(o) => {}
            _ => {
                cheapest.insert(o.item_id, o);
            }
        }
    }
    let mut out = Vec::new();
    for (item, o) in cheapest {
        let Some(price) = o.price else { continue };
        if book.item(item).is_some_and(plain_gear) {
            continue;
        }
        let Some(sell_unit) = bargain_sell_unit(book, references, item) else { continue };
        let sell_unit = resale_ceiling(sell_unit, resale_unit(price, o.stack, 0, 0, 0).buy_unit);
        let Some(sold) = book.sold_per_day(item).filter(|s| *s > 0.0 && *s >= params.min_sold_per_day) else { continue };
        let Some(cap) = share_cap(Some(sold), params.max_share) else { continue };
        let cap = crate::trading::share_left(cap, params.waiting.get(&item).copied().unwrap_or(0)).min(trip_units(book.item(item).and_then(|i| i.max_stack)));
        let vendor_sell = book.item(item).and_then(|i| i.vendor_sell);
        let deposit = book.fees.expected_deposit_loss(vendor_sell, 1, params.duration, book.sell_through(item, 1));
        let u = resale_unit(price, o.stack, sell_unit, book.fees.cut_bps, deposit);
        if u.profit_unit < params.min_profit_per_unit {
            continue;
        }
        // Whole purchases: as many as the share of the sales takes, one
        // trip carries, sells within three days behind the units already on
        // sale at the price, the merchant has and the budget pays.
        let stack = u64::from(o.stack.max(1));
        let ahead = book.supply_ahead(item, sell_unit).map_or(0, |(n, _)| n);
        let mut purchases = cap.min(within_wait(sold, ahead)) / stack;
        if let Some(left) = o.available {
            purchases = purchases.min(u64::from(left));
        }
        purchases = purchases.min((params.budget.max(0) / price) as u64);
        let quantity = purchases * stack;
        let profit = u.profit_unit.saturating_mul(quantity as Copper);
        if quantity == 0 || profit <= 0 {
            continue;
        }
        out.push(MerchantResale {
            item_id: item,
            name: book.name(item),
            npc_id: o.npc_id,
            merchant: o.merchant.clone(),
            faction: o.faction.clone(),
            stack: o.stack.max(1),
            buy_unit: u.buy_unit,
            available: o.available,
            sell_unit,
            net_unit: u.net_unit,
            profit_unit: u.profit_unit,
            quantity,
            cost: price.saturating_mul(purchases as Copper),
            profit,
            sold_per_day: sold,
            evidence: String::new(),
            origin: String::new(),
            place: String::new(),
            spot: None,
        });
    }
    out.sort_by(|a, b| b.profit.cmp(&a.profit).then(a.item_id.cmp(&b.item_id)));
    out
}

/// A resale at the price `own` says the character pays at that merchant
/// (the one it saw itself): the same units to sell and the same net a
/// unit, the purchase at its price, as many whole purchases as before
/// within `budget`. `None` when it no longer earns `min_profit` a unit.
pub fn priced_for(r: &MerchantResale, own: &MerchantOffer, budget: Copper, min_profit: Copper) -> Option<MerchantResale> {
    let price = own.price.filter(|p| *p > 0)?;
    if own.npc_id != r.npc_id || own.item_id != r.item_id || own.favor.is_some() {
        return None;
    }
    let stack = own.stack.max(1);
    let buy_unit = resale_unit(price, stack, 0, 0, 0).buy_unit;
    let profit_unit = r.net_unit - buy_unit;
    if profit_unit < min_profit {
        return None;
    }
    let mut purchases = r.quantity / u64::from(stack);
    if let Some(left) = own.available.or(r.available) {
        purchases = purchases.min(u64::from(left));
    }
    purchases = purchases.min((budget.max(0) / price) as u64);
    let quantity = purchases * u64::from(stack);
    let profit = profit_unit.saturating_mul(quantity as Copper);
    if quantity == 0 || profit <= 0 {
        return None;
    }
    Some(MerchantResale { stack, buy_unit, profit_unit, quantity, cost: price.saturating_mul(purchases as Copper), profit, ..r.clone() })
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
        // The bargains' rule: a unit earns 20 % of its price, so the most
        // worth paying for a 1s sale is 83c; the 95c listings (5 %) are no
        // bargain.
        assert_eq!((f.quantity, f.cost, f.profit, f.max_unit), (5, 5 * 80, 5 * 100 - 5 * 80, 83));
        assert!(vendor_flips(&b, |_| Some(100), 1_000).is_empty(), "crumbs filtered");
    }

    #[test]
    fn a_vendor_resale_earning_crumbs_on_its_capital_is_no_bargain() {
        // 75 hides under a merchant's 2s 8c, the dearest at 2s 7c: with a
        // ceiling one copper under the merchant's price they made 75c on
        // 1g 55s. Now the ceiling is 1s 73c: none of them is a bargain.
        let l = |quantity, unit_buyout| Listing { item_id: 4, variant: String::new(), quantity, unit_buyout };
        let listings = vec![l(40, 205), l(35, 207), l(20, 260)];
        let snap = MarketSnapshot { market: MarketKey::new(Region::Eu, "normal", House::Alliance), source: SourceKind::Blizzard, taken_at: 0, quotes: aggregate(&listings) };
        let b = PriceBook::new(&snap, &[ItemInfo::named(4, "Hide")], FeeSchedule::FACTION);
        assert!(vendor_flips(&b, |_| Some(208), 1).is_empty());
        // Ten of them at 1s 50c: 58c each, 39 % on 15s, a bargain.
        let listings = vec![l(10, 150), l(35, 207)];
        let snap = MarketSnapshot { quotes: aggregate(&listings), ..snap };
        let b = PriceBook::new(&snap, &[ItemInfo::named(4, "Hide")], FeeSchedule::FACTION);
        let f = &vendor_flips(&b, |_| Some(208), 1)[0];
        assert_eq!((f.quantity, f.cost, f.profit, f.max_unit), (10, 1_500, 580, 173));
    }

    fn offer(npc_id: u32, faction: Option<&str>, item_id: ItemId, price: Copper, stack: u32, available: Option<u32>, seen_at: Timestamp) -> MerchantOffer {
        MerchantOffer { npc_id, merchant: format!("Merchant {npc_id} (demo)"), faction: faction.map(str::to_string), item_id, price: Some(price), stack, available, favor: None, seen_at }
    }

    /// A formula selling 8 a day at 1g, a reagent selling 400 a day at
    /// 50c, an item without sales, a bound one.
    fn resale_book() -> PriceBook {
        use crate::crafting::fixtures::quote;
        let quotes = vec![quote(10, 10_000, 10_000, 4, Some(8.0)), quote(20, 50, 50, 900, Some(400.0)), quote(30, 9_000, 9_000, 2, None), quote(40, 9_000, 9_000, 2, Some(10.0))];
        let snap = MarketSnapshot { market: MarketKey::new(Region::Eu, "normal", House::Alliance), source: SourceKind::Demo, taken_at: 0, quotes };
        let mut items: Vec<ItemInfo> = [(10, "Formula (demo)"), (20, "Reagent (demo)"), (30, "Unsold (demo)"), (40, "Bound (demo)")].into_iter().map(|(i, n)| ItemInfo::named(i, n)).collect();
        items[0].vendor_sell = Some(250);
        PriceBook::new(&snap, &items, FeeSchedule::FACTION)
    }

    fn params() -> FlipParams {
        FlipParams { budget: 10_000_000, ..Default::default() }
    }

    #[test]
    fn a_unit_from_a_merchant_rounds_up_and_nets_the_cut_and_deposits() {
        assert_eq!(resale_unit(1_000, 3, 900, 500, 12), ResaleUnit { buy_unit: 334, net_unit: 843, profit_unit: 509 });
        assert_eq!(resale_unit(2_000, 5, 999, 500, 0), ResaleUnit { buy_unit: 400, net_unit: 950, profit_unit: 550 }, "a cut of 49.95 is 49");
        assert_eq!(resale_unit(500, 1, 520, 500, 10).profit_unit, -16);
        assert_eq!(resale_unit(7, 0, 1_234, 1_500, 3).buy_unit, 7, "a stack of 0 is one unit");
    }

    #[test]
    fn the_resale_price_is_the_bargains_one() {
        use crate::auctions::PriceLevel;
        use crate::crafting::fixtures::quote;
        use crate::trading::find_flips;
        let mut q = quote(1, 600, 1_000, 100, Some(40.0));
        q.depth = vec![PriceLevel { price: 600, quantity: 6 }, PriceLevel { price: 1_000, quantity: 94 }];
        let snap = MarketSnapshot { market: MarketKey::new(Region::Eu, "normal", House::Alliance), source: SourceKind::Demo, taken_at: 0, quotes: vec![q] };
        let refs: HashMap<ItemId, Reference> = [(1, Reference { price: 1_000, kind: ReferenceKind::HistoryMedian })].into_iter().collect();
        for usual in [None, Some(640)] {
            let mut b = PriceBook::new(&snap, &[], FeeSchedule::FACTION);
            if let Some(u) = usual {
                b = b.with_usual(HashMap::from([(1, u)]));
            }
            let flip = &find_flips(&b, &refs, &params())[0];
            assert_eq!(bargain_sell_unit(&b, &refs, 1), Some(flip.sell_unit), "usual {usual:?}");
            // Without a history, the order book's median.
            let none = HashMap::new();
            assert_eq!(bargain_sell_unit(&b, &none, 1), find_flips(&b, &none, &FlipParams { min_discount: 0.0, ..params() }).first().map(|f| f.sell_unit));
        }
        assert_eq!(bargain_sell_unit(&PriceBook::new(&snap, &[], FeeSchedule::FACTION), &refs, 2), None, "no price, no resale");
    }

    #[test]
    fn a_merchant_good_is_resold_up_to_the_share_of_the_sales() {
        let b = resale_book();
        let offers = [offer(7, Some("alliance"), 10, 4_000, 1, None, 100), offer(7, Some("alliance"), 20, 60, 1, None, 100)];
        let r = merchant_resales(&b, &HashMap::new(), &offers, &params(), Some("alliance"), |_| true, 0);
        assert_eq!(r.len(), 1, "the reagent nets less than it costs: {r:?}");
        let f = &r[0];
        let sell = bargain_sell_unit(&b, &HashMap::new(), 10).unwrap();
        let deposit = b.fees.expected_deposit_loss(Some(250), 1, crate::fees::AuctionDuration::Long, b.sell_through(10, 1));
        assert!(deposit > 0);
        assert_eq!((f.buy_unit, f.sell_unit, f.net_unit), (4_000, sell, b.fees.net_of_cut(sell) - deposit));
        assert_eq!(f.profit_unit, f.net_unit - 4_000);
        // A quarter of 8 a day: 2 units.
        assert_eq!((f.quantity, f.cost, f.profit, f.sold_per_day), (2, 8_000, 2 * f.profit_unit, 8.0));
        assert_eq!((f.npc_id, f.merchant.as_str(), f.faction.as_deref()), (7, "Merchant 7 (demo)", Some("alliance")));
    }

    #[test]
    fn limited_supply_whole_purchases_and_the_budget_cap_the_units() {
        let b = resale_book();
        let one_left = [offer(7, None, 10, 4_000, 1, Some(1), 100)];
        assert_eq!(merchant_resales(&b, &HashMap::new(), &one_left, &params(), None, |_| true, 0)[0].quantity, 1, "the merchant has one left");
        // Three to a purchase, two sold a day by the player: no whole purchase.
        let threes = [offer(7, None, 10, 12_000, 3, None, 100)];
        assert!(merchant_resales(&b, &HashMap::new(), &threes, &params(), None, |_| true, 0).is_empty());
        let poor = FlipParams { budget: 3_999, ..params() };
        assert!(merchant_resales(&b, &HashMap::new(), &[offer(7, None, 10, 4_000, 1, None, 100)], &poor, None, |_| true, 0).is_empty(), "not even one within the budget");
        // Sold out: nothing.
        assert!(merchant_resales(&b, &HashMap::new(), &[offer(7, None, 10, 4_000, 1, Some(0), 100)], &params(), None, |_| true, 0).is_empty());
    }

    #[test]
    fn a_line_never_asks_for_more_than_one_trip_carries() {
        use crate::crafting::fixtures::quote;
        // A holiday trinket: tens of thousands "sold" a day, most of them
        // bulk lots; a quarter of the sales would be 25,000 units.
        let book = |max_stack: Option<u32>| {
            let snap = MarketSnapshot { market: MarketKey::new(Region::Us, "normal", House::Alliance), source: SourceKind::Demo, taken_at: 0, quotes: vec![quote(50, 900, 900, 46_000, Some(100_000.0))] };
            let mut info = ItemInfo::named(50, "Trinket (demo)");
            info.max_stack = max_stack;
            PriceBook::new(&snap, &[info], FeeSchedule::FACTION)
        };
        let five = [offer(7, None, 50, 1_000, 5, None, 100)];
        let units = |b: &PriceBook| merchant_resales(b, &HashMap::new(), &five, &params(), None, |_| true, 0).first().map(|r| r.quantity);
        assert_eq!(units(&book(Some(20))), Some(320), "16 slots of 20: one bag");
        assert_eq!(units(&book(None)), Some(320), "a stack of 20 when the client has not said");
        assert_eq!(units(&book(Some(1_000))), Some(16_000));
        assert_eq!((trip_units(Some(1)), trip_units(Some(0)), trip_units(Some(200))), (16, 320, 3_200));
    }

    #[test]
    fn thin_sales_plain_gear_and_dear_listings_are_held_back() {
        use crate::crafting::fixtures::quote;
        // A loaf the innkeeper sells at 5c, listed at 2g; a white harness at
        // 3s from the merchant, listed at 6g; a vial with a real market.
        let snap = MarketSnapshot {
            market: MarketKey::new(Region::Eu, "normal", House::Neutral),
            source: SourceKind::Demo,
            taken_at: 0,
            quotes: vec![quote(60, 20_000, 20_000, 9, Some(20.0)), quote(61, 60_000, 60_000, 5, Some(20.0)), quote(62, 700, 700, 200, Some(4.0)), quote(63, 700, 700, 200, Some(300.0))],
        };
        let mut items: Vec<ItemInfo> = [(60, "Loaf (demo)"), (61, "Harness (demo)"), (62, "Vial (demo)"), (63, "Vial (demo)")].into_iter().map(|(i, n)| ItemInfo::named(i, n)).collect();
        items[1].class_name = Some("Armor".into());
        items[1].quality = Some(crate::item::Quality::Common);
        let b = PriceBook::new(&snap, &items, FeeSchedule::NEUTRAL);
        let offers = [offer(7, None, 60, 25, 5, None, 100), offer(7, None, 61, 340, 1, None, 100), offer(7, None, 62, 100, 1, None, 100), offer(7, None, 63, 100, 1, None, 100)];
        let r = merchant_resales(&b, &HashMap::new(), &offers, &params(), None, |_| true, 0);
        let of = |id: ItemId| r.iter().find(|x| x.item_id == id);
        assert_eq!(of(60).map(|x| x.sell_unit), Some(50), "the loaf counts on 10 times its 5c, not on 2g");
        assert!(of(61).is_none(), "white gear any merchant sells is never resold");
        assert!(of(62).is_none(), "4 sold a day: under the bargains' 5");
        assert_eq!(of(63).map(|x| x.sell_unit), Some(686), "a real market under ten times: its own price");
        assert!(plain_gear(&items[1]) && !plain_gear(&items[0]));
        let mut green = items[1].clone();
        green.quality = Some(crate::item::Quality::Uncommon);
        assert!(!plain_gear(&green), "a green piece is not plain");
        assert_eq!((resale_ceiling(900, 20), resale_ceiling(150, 20), resale_ceiling(50, 0)), (200, 150, 10));
    }

    #[test]
    fn a_resale_waits_its_turn_behind_the_units_already_on_sale() {
        use crate::crafting::fixtures::quote;
        // 10 sold a day: three days is 30 units. With 40 listed at the
        // price, no room; with 20, room for 10.
        let book = |listed: u64| {
            let snap = MarketSnapshot { market: MarketKey::new(Region::Eu, "normal", House::Alliance), source: SourceKind::Demo, taken_at: 0, quotes: vec![quote(70, 900, 900, listed, Some(10.0))] };
            PriceBook::new(&snap, &[ItemInfo::named(70, "Spice (demo)")], FeeSchedule::FACTION)
        };
        let offers = [offer(7, None, 70, 100, 1, None, 100)];
        let units = |b: &PriceBook| merchant_resales(b, &HashMap::new(), &offers, &params(), None, |_| true, 0).first().map(|r| r.quantity);
        assert_eq!(units(&book(40)), None, "more than three days of sales already on sale");
        assert_eq!(units(&book(20)), Some(2), "a quarter of 10 a day binds first: 2");
        assert_eq!((within_wait(10.0, 20), within_wait(10.0, 40), within_wait(0.0, 0), within_wait(2.5, 1)), (10, 0, 0, 6));
    }

    #[test]
    fn no_sales_a_day_old_offers_bound_goods_and_the_other_faction_are_left_out() {
        let b = resale_book();
        let p = params();
        let none = HashMap::new();
        assert!(merchant_resales(&b, &none, &[offer(7, None, 30, 10, 1, None, 100)], &p, None, |_| true, 0).is_empty(), "sales a day unknown: no quantity guessed");
        assert!(merchant_resales(&b, &none, &[offer(7, None, 40, 10, 1, None, 100)], &p, None, |id| id != 40, 0).is_empty(), "a bound good cannot be sold");
        assert!(merchant_resales(&b, &none, &[offer(7, None, 10, 4_000, 1, None, 100)], &p, None, |_| true, 101).is_empty(), "seen too long ago");
        let horde = [offer(8, Some("Horde"), 10, 4_000, 1, None, 100)];
        assert!(merchant_resales(&b, &none, &horde, &p, Some("alliance"), |_| true, 0).is_empty(), "a Horde merchant for an Alliance character");
        assert_eq!(merchant_resales(&b, &none, &horde, &p, Some("horde"), |_| true, 0).len(), 1);
        assert_eq!(merchant_resales(&b, &none, &horde, &p, None, |_| true, 0).len(), 1, "any faction (the neutral house)");
        let mut favor = offer(7, None, 10, 4_000, 1, None, 100);
        favor.favor = Some(10);
        assert!(merchant_resales(&b, &none, &[favor], &p, None, |_| true, 0).is_empty(), "a Favor reward is no gold purchase");
        // Two merchants: the cheaper one.
        let two = [offer(7, None, 10, 4_000, 1, None, 100), offer(9, None, 10, 3_500, 1, None, 100)];
        assert_eq!(merchant_resales(&b, &none, &two, &p, None, |_| true, 0)[0].npc_id, 9);
    }

    fn seen(npc_id: u32, item_id: ItemId, price: Copper, seen_at: Timestamp, build: Option<&str>, character: Option<&str>) -> SeenOffer {
        SeenOffer { offer: offer(npc_id, None, item_id, price, 1, None, seen_at), build: build.map(str::to_string), character: character.map(str::to_string) }
    }

    #[test]
    fn builds_compare_number_by_number() {
        assert_eq!(compare_builds("1.60.1.71309", "1.60.1.71400"), Ordering::Less);
        assert_eq!(compare_builds("1.60.10", "1.60.9"), Ordering::Greater, "numbers, not text");
        assert_eq!(compare_builds("1.60.1", "1.60.1.71309"), Ordering::Less, "the version before its builds");
        assert_eq!(compare_builds(" 1.60.1.71309", "1.60.1.71309"), Ordering::Equal);
        assert_eq!(newest_build([Some("1.60.1"), None, Some("1.60.1.71309"), Some("1.59.9.99999")]), Some("1.60.1.71309"));
        assert_eq!(newest_build([None, Some(" ")]), None);
        assert!(holds(Some("1.60.1.71309"), Some("1.60.1")));
        assert!(!holds(Some("1.60.1.71309"), Some("1.60.2")), "a newer client: the price may have changed");
        assert!(!holds(None, Some("1.60.1")), "seen before builds were kept");
        assert!(holds(None, None), "no build known at all");
    }

    #[test]
    fn an_offer_holds_within_its_game_version_and_a_character_keeps_its_own_price() {
        // The 9 December build: a reagent went from 10 g to 2 g. Merchant 7
        // was seen before it, merchant 8 after; merchant 9 by two characters
        // (the second with a discount), merchant 10 before builds were kept.
        let rows = vec![
            seen(7, 20, 100_000, 100, Some("1.60.1.71000"), Some("A")),
            seen(8, 20, 20_000, 200, Some("1.60.1.71309"), Some("A")),
            seen(9, 30, 1_000, 300, Some("1.60.1.71309"), Some("B")),
            seen(9, 30, 900, 250, Some("1.60.1.71309"), Some("A")),
            seen(10, 40, 500, 50, None, None),
        ];
        let any = current_offers(&rows, None, None);
        assert_eq!(
            any.iter().map(|o| (o.npc_id, o.price)).collect::<Vec<_>>(),
            vec![(7, Some(100_000)), (8, Some(20_000)), (9, Some(1_000))],
            "an earlier hotfix build of the same version holds; the unknown build is left out; the latest visit's price"
        );
        // The same merchant's item seen under two builds: the newer build's
        // price, though seen earlier.
        let twice = vec![seen(11, 50, 500, 400, Some("1.60.1.71000"), Some("A")), seen(11, 50, 450, 300, Some("1.60.1.71309"), Some("B"))];
        assert_eq!(current_offers(&twice, None, Some("A")).remove(0).price, Some(450), "a newer build's price beats one's own older one");
        let a = current_offers(&rows, None, Some("A"));
        assert_eq!(a.iter().find(|o| o.npc_id == 9).unwrap().price, Some(900), "A's own price");
        assert_eq!(current_offers(&rows, None, Some("C")).iter().find(|o| o.npc_id == 9).unwrap().price, Some(1_000), "a character that never saw it: the latest");
        // The client moved on to a newer build: nothing seen before holds.
        assert!(current_offers(&rows, Some("1.60.2"), None).is_empty());
        // No build known anywhere (offers kept before builds were): all hold.
        let old = vec![seen(10, 40, 500, 50, None, None)];
        assert_eq!(current_offers(&old, None, None).len(), 1);
    }

    #[test]
    fn a_resale_at_the_characters_own_price() {
        let b = resale_book();
        let r = merchant_resales(&b, &HashMap::new(), &[offer(7, None, 10, 4_000, 1, None, 100)], &params(), None, |_| true, 0).remove(0);
        let own = offer(7, None, 10, 3_600, 1, None, 100);
        let p = priced_for(&r, &own, 10_000_000, 1).unwrap();
        assert_eq!((p.buy_unit, p.net_unit, p.profit_unit, p.quantity, p.cost), (3_600, r.net_unit, r.net_unit - 3_600, r.quantity, 3_600 * r.quantity as Copper));
        assert_eq!(p.profit, p.profit_unit * p.quantity as Copper);
        // Dearer for it, so much it no longer pays; another merchant's offer.
        assert!(priced_for(&r, &offer(7, None, 10, r.net_unit, 1, None, 100), 10_000_000, 1).is_none());
        assert!(priced_for(&r, &offer(8, None, 10, 3_600, 1, None, 100), 10_000_000, 1).is_none());
        // Its gold buys one.
        assert_eq!(priced_for(&r, &own, 3_600, 1).map(|p| p.quantity), Some(1));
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
