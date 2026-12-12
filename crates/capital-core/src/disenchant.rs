//! Disenchanting: what an item gives when it is disenchanted, and whether
//! to disenchant it, sell it to a merchant or sell it at auction; for an
//! item on sale, whether buying it to disenchant earns or loses.
//!
//! The rules below are game facts used as an estimate: the classic-era
//! game's disenchanting (WoW Forever runs classic-era content), by quality,
//! item level band and armor or weapon, each possible result with its
//! chance and its quantities, and the Enchanting skill an item of a level
//! needs. They were written here as game facts after checking two public
//! sources against each other: the "Disenchanting tables" page of the
//! Wowpedia wiki and the disenchanting page of foreverdb.net (its classic
//! data). The sources disagree on the top green band's Greater Eternal
//! Essence (2 to 3, or always 2: 2 to 3 is kept) and on the skill by
//! level (one table goes by item level, another by required level; the
//! item level one is kept). Forever may differ from both: a report on
//! the game's bug tracker says green weapons of item level 21-30 give no
//! essence there. The addon records what the player's own disenchants
//! give and shows it beside the estimate.
//!
//! The same rules and the same valuation are written once in the addon
//! (Disenchant.lua); the shared cases are `fixtures/parity.lua`'s
//! `disenchant_rules`, `disenchant`, `essence` and `de_deal`.
//!
//! [`disenchant_deals`] looks over a whole house for gear on sale below
//! what disenchanting it is expected to give, on average.

use serde::{Deserialize, Serialize};

use crate::crafting::{craft_value, net_of_cut, ProductPrice};
use crate::item::{ItemInfo, Quality};
use crate::money::Copper;
use crate::pricing::PriceBook;
use crate::trading::FlipParams;
use crate::{ItemId, Timestamp};

// The materials, as the client numbers them.
pub const STRANGE_DUST: ItemId = 10940;
pub const SOUL_DUST: ItemId = 11083;
pub const VISION_DUST: ItemId = 11137;
pub const DREAM_DUST: ItemId = 11176;
pub const ILLUSION_DUST: ItemId = 16204;
pub const LESSER_MAGIC: ItemId = 10938;
pub const GREATER_MAGIC: ItemId = 10939;
pub const LESSER_ASTRAL: ItemId = 10998;
pub const GREATER_ASTRAL: ItemId = 11082;
pub const LESSER_MYSTIC: ItemId = 11134;
pub const GREATER_MYSTIC: ItemId = 11135;
pub const LESSER_NETHER: ItemId = 11174;
pub const GREATER_NETHER: ItemId = 11175;
pub const LESSER_ETERNAL: ItemId = 16202;
pub const GREATER_ETERNAL: ItemId = 16203;
pub const SMALL_GLIMMERING: ItemId = 10978;
pub const LARGE_GLIMMERING: ItemId = 11084;
pub const SMALL_GLOWING: ItemId = 11138;
pub const LARGE_GLOWING: ItemId = 11139;
pub const SMALL_RADIANT: ItemId = 11177;
pub const LARGE_RADIANT: ItemId = 11178;
pub const SMALL_BRILLIANT: ItemId = 14343;
pub const LARGE_BRILLIANT: ItemId = 14344;
pub const NEXUS_CRYSTAL: ItemId = 20725;

/// Each tier's lesser and greater essence: three lesser make one greater
/// and one greater splits into three lesser (a right-click in the bags).
pub const ESSENCES: [(ItemId, ItemId); 5] = [
    (LESSER_MAGIC, GREATER_MAGIC),
    (LESSER_ASTRAL, GREATER_ASTRAL),
    (LESSER_MYSTIC, GREATER_MYSTIC),
    (LESSER_NETHER, GREATER_NETHER),
    (LESSER_ETERNAL, GREATER_ETERNAL),
];

/// What kind of gear an item is: the rules for green items differ.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Gear {
    Armor,
    Weapon,
}

impl Gear {
    pub fn as_str(self) -> &'static str {
        match self {
            Gear::Armor => "armor",
            Gear::Weapon => "weapon",
        }
    }
}

/// One possible result of a disenchant: the material, the chance of
/// getting it, and how many come out (any number from `min` to `max`,
/// each as likely).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Yield {
    pub item_id: ItemId,
    pub chance: f64,
    pub min: u32,
    pub max: u32,
}

impl Yield {
    /// The quantity expected when this result comes out.
    pub fn average(&self) -> f64 {
        (self.min + self.max) as f64 / 2.0
    }
}

const fn y(item_id: ItemId, chance: f64, min: u32, max: u32) -> Yield {
    Yield { item_id, chance, min, max }
}

/// A band of the rules: the items of `quality` (and of `gear`, when the
/// band is for one kind) up to item level `top`. The first band that fits
/// an item gives its results.
struct Rule {
    quality: Quality,
    gear: Option<Gear>,
    top: u32,
    yields: &'static [Yield],
}

const fn r(quality: Quality, gear: Option<Gear>, top: u32, yields: &'static [Yield]) -> Rule {
    Rule { quality, gear, top, yields }
}

const U: Quality = Quality::Uncommon;
const B: Quality = Quality::Rare;
const E: Quality = Quality::Epic;
const A: Option<Gear> = Some(Gear::Armor);
const W: Option<Gear> = Some(Gear::Weapon);
const ANY: u32 = u32::MAX;

/// The rules, in the order they are looked up. Green armor gives mostly
/// dust, a green weapon mostly essence (the two chances swapped); a blue
/// item a shard, an epic shards or a Nexus Crystal.
const RULES: &[Rule] = &[
    r(U, A, 15, &[y(STRANGE_DUST, 0.80, 1, 2), y(LESSER_MAGIC, 0.20, 1, 2)]),
    r(U, A, 20, &[y(STRANGE_DUST, 0.75, 2, 3), y(GREATER_MAGIC, 0.20, 1, 2), y(SMALL_GLIMMERING, 0.05, 1, 1)]),
    r(U, A, 25, &[y(STRANGE_DUST, 0.75, 4, 6), y(LESSER_ASTRAL, 0.15, 1, 2), y(SMALL_GLIMMERING, 0.10, 1, 1)]),
    r(U, A, 30, &[y(SOUL_DUST, 0.75, 1, 2), y(GREATER_ASTRAL, 0.20, 1, 2), y(LARGE_GLIMMERING, 0.05, 1, 1)]),
    r(U, A, 35, &[y(SOUL_DUST, 0.75, 2, 5), y(LESSER_MYSTIC, 0.20, 1, 2), y(SMALL_GLOWING, 0.05, 1, 1)]),
    r(U, A, 40, &[y(VISION_DUST, 0.75, 1, 2), y(GREATER_MYSTIC, 0.20, 1, 2), y(LARGE_GLOWING, 0.05, 1, 1)]),
    r(U, A, 45, &[y(VISION_DUST, 0.75, 2, 5), y(LESSER_NETHER, 0.20, 1, 2), y(SMALL_RADIANT, 0.05, 1, 1)]),
    r(U, A, 50, &[y(DREAM_DUST, 0.75, 1, 2), y(GREATER_NETHER, 0.20, 1, 2), y(LARGE_RADIANT, 0.05, 1, 1)]),
    r(U, A, 55, &[y(DREAM_DUST, 0.75, 2, 5), y(LESSER_ETERNAL, 0.20, 1, 2), y(SMALL_BRILLIANT, 0.05, 1, 1)]),
    r(U, A, 60, &[y(ILLUSION_DUST, 0.75, 1, 2), y(GREATER_ETERNAL, 0.20, 1, 2), y(LARGE_BRILLIANT, 0.05, 1, 1)]),
    r(U, A, ANY, &[y(ILLUSION_DUST, 0.75, 2, 5), y(GREATER_ETERNAL, 0.20, 2, 3), y(LARGE_BRILLIANT, 0.05, 1, 1)]),
    r(U, W, 15, &[y(STRANGE_DUST, 0.20, 1, 2), y(LESSER_MAGIC, 0.80, 1, 2)]),
    r(U, W, 20, &[y(STRANGE_DUST, 0.20, 2, 3), y(GREATER_MAGIC, 0.75, 1, 2), y(SMALL_GLIMMERING, 0.05, 1, 1)]),
    r(U, W, 25, &[y(STRANGE_DUST, 0.15, 4, 6), y(LESSER_ASTRAL, 0.75, 1, 2), y(SMALL_GLIMMERING, 0.10, 1, 1)]),
    r(U, W, 30, &[y(SOUL_DUST, 0.20, 1, 2), y(GREATER_ASTRAL, 0.75, 1, 2), y(LARGE_GLIMMERING, 0.05, 1, 1)]),
    r(U, W, 35, &[y(SOUL_DUST, 0.20, 2, 5), y(LESSER_MYSTIC, 0.75, 1, 2), y(SMALL_GLOWING, 0.05, 1, 1)]),
    r(U, W, 40, &[y(VISION_DUST, 0.20, 1, 2), y(GREATER_MYSTIC, 0.75, 1, 2), y(LARGE_GLOWING, 0.05, 1, 1)]),
    r(U, W, 45, &[y(VISION_DUST, 0.20, 2, 5), y(LESSER_NETHER, 0.75, 1, 2), y(SMALL_RADIANT, 0.05, 1, 1)]),
    r(U, W, 50, &[y(DREAM_DUST, 0.20, 1, 2), y(GREATER_NETHER, 0.75, 1, 2), y(LARGE_RADIANT, 0.05, 1, 1)]),
    r(U, W, 55, &[y(DREAM_DUST, 0.20, 2, 5), y(LESSER_ETERNAL, 0.75, 1, 2), y(SMALL_BRILLIANT, 0.05, 1, 1)]),
    r(U, W, 60, &[y(ILLUSION_DUST, 0.20, 1, 2), y(GREATER_ETERNAL, 0.75, 1, 2), y(LARGE_BRILLIANT, 0.05, 1, 1)]),
    r(U, W, ANY, &[y(ILLUSION_DUST, 0.20, 2, 5), y(GREATER_ETERNAL, 0.75, 2, 3), y(LARGE_BRILLIANT, 0.05, 1, 1)]),
    r(B, None, 25, &[y(SMALL_GLIMMERING, 1.0, 1, 1)]),
    r(B, None, 30, &[y(LARGE_GLIMMERING, 1.0, 1, 1)]),
    r(B, None, 35, &[y(SMALL_GLOWING, 1.0, 1, 1)]),
    r(B, None, 40, &[y(LARGE_GLOWING, 1.0, 1, 1)]),
    r(B, None, 45, &[y(SMALL_RADIANT, 1.0, 1, 1)]),
    r(B, None, 50, &[y(LARGE_RADIANT, 1.0, 1, 1)]),
    r(B, None, 55, &[y(SMALL_BRILLIANT, 1.0, 1, 1)]),
    r(B, None, ANY, &[y(LARGE_BRILLIANT, 0.995, 1, 1), y(NEXUS_CRYSTAL, 0.005, 1, 1)]),
    r(E, None, 45, &[y(SMALL_RADIANT, 1.0, 2, 4)]),
    r(E, None, 50, &[y(LARGE_RADIANT, 1.0, 2, 4)]),
    r(E, None, 55, &[y(SMALL_BRILLIANT, 1.0, 2, 4)]),
    r(E, None, 60, &[y(NEXUS_CRYSTAL, 1.0, 1, 1)]),
    r(E, None, 75, &[y(NEXUS_CRYSTAL, 1.0, 1, 2)]),
    r(E, W, 80, &[y(NEXUS_CRYSTAL, 0.33, 1, 1), y(NEXUS_CRYSTAL, 0.67, 2, 2)]),
    r(E, None, ANY, &[y(NEXUS_CRYSTAL, 1.0, 1, 2)]),
];

/// What disenchanting an item of `quality`, `gear` and `item_level` gives:
/// its possible results. Empty for an item that gives nothing (white and
/// grey items, legendary ones, a level of 0).
pub fn yields(quality: Quality, gear: Gear, item_level: u32) -> &'static [Yield] {
    if item_level == 0 {
        return &[];
    }
    RULES
        .iter()
        .find(|r| r.quality == quality && r.gear.map_or(true, |g| g == gear) && item_level <= r.top)
        .map_or(&[], |r| r.yields)
}

/// The Enchanting skill needed to disenchant an item of `item_level`.
pub fn required_skill(item_level: u32) -> u32 {
    match item_level {
        0..=20 => 1,
        21..=25 => 25,
        26..=30 => 50,
        31..=35 => 75,
        36..=40 => 100,
        41..=45 => 125,
        46..=50 => 150,
        51..=55 => 175,
        56..=60 => 200,
        _ => 225,
    }
}

/// Where the client wears an item that is no gear to disenchant: a shirt,
/// a tabard, a bag, ammunition, nothing at all.
const NOT_GEAR: [&str; 6] = ["", "INVTYPE_BODY", "INVTYPE_TABARD", "INVTYPE_BAG", "INVTYPE_QUIVER", "INVTYPE_AMMO"];

/// An item that can be disenchanted: its quality, kind and item level.
/// `None` for anything else (white or grey, no armor or weapon, worn
/// nowhere, level unknown).
pub fn gear_of(info: &ItemInfo) -> Option<(Quality, Gear, u32)> {
    let quality = info.quality.filter(|q| matches!(q, Quality::Uncommon | Quality::Rare | Quality::Epic))?;
    let gear = match info.class_name.as_deref().map(str::to_ascii_lowercase).as_deref() {
        Some("armor") => Gear::Armor,
        Some("weapon") => Gear::Weapon,
        _ => return None,
    };
    if info.equip_slot.as_deref().is_some_and(|s| NOT_GEAR.contains(&s)) {
        return None;
    }
    let level = info.item_level.filter(|l| *l > 0)?;
    (!yields(quality, gear, level).is_empty()).then_some((quality, gear, level))
}

/// What one unit of a result is worth: what it nets at auction after the
/// cut (rounded down, as [`net_of_cut`] takes it), or what a merchant
/// pays when that is more. `None` when neither is known.
pub fn result_unit(ask: Option<Copper>, merchant: Option<Copper>, cut_bps: u32) -> Option<Copper> {
    let net = ask.filter(|a| *a > 0).map(|a| net_of_cut(a, cut_bps));
    match (net, merchant.filter(|m| *m > 0)) {
        (Some(a), Some(m)) => Some(a.max(m)),
        (a, m) => a.or(m),
    }
}

/// The prices of one result: today's price at auction and what a merchant
/// pays for a unit.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct YieldPrice {
    pub ask: Option<Copper>,
    pub merchant: Option<Copper>,
}

/// One result valued.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct YieldValue {
    pub item_id: ItemId,
    pub chance: f64,
    pub min: u32,
    pub max: u32,
    /// What a unit is worth ([`result_unit`]); `None`: no price.
    pub unit: Option<Copper>,
}

/// What to do with an item that can be disenchanted.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Choice {
    Disenchant,
    Merchant,
    Auction,
    /// Two options are worth the same: none is picked.
    Tie,
    /// A price the comparison needs is missing: nothing is guessed.
    Unknown,
}

impl Choice {
    pub fn as_str(self) -> &'static str {
        match self {
            Choice::Disenchant => "disenchant",
            Choice::Merchant => "merchant",
            Choice::Auction => "auction",
            Choice::Tie => "tie",
            Choice::Unknown => "unknown",
        }
    }
}

/// An item's three options: disenchanting it (the expected value of its
/// results), a merchant, the auction house; and the best.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct DisenchantValue {
    /// The expected value of disenchanting one: Σ chance × quantity ×
    /// unit value of each result, rounded. `None` when a result has no
    /// price.
    pub expected: Option<Copper>,
    /// What a merchant pays (`None`: merchants do not buy it).
    pub merchant: Option<Copper>,
    /// What it nets at auction ([`craft_value`]: after the cut and the
    /// deposits expected to be lost); `None` without a price, or when the
    /// house is known to sell none.
    pub auction: Option<Copper>,
    pub best: Choice,
    pub yields: Vec<YieldValue>,
}

/// The one valuation of disenchanting (`D.Value` in the addon; the shared
/// cases are `fixtures/parity.lua`'s `disenchant`): `item` is the item as
/// a craft's product is priced (today's price, sales, cut, deposits, what
/// a merchant pays; the yield is one), `prices` the prices of `yields`,
/// in the same order. The best is the option worth the most; a tie, a
/// result without a price or an item without a price at a house that may
/// sell it leave it unknown, never guessed.
pub fn disenchant_value(item: &ProductPrice, yields: &[Yield], prices: &[YieldPrice]) -> DisenchantValue {
    let own = craft_value(&ProductPrice { yield_: 1.0, ..item.clone() }, &[]);
    let mut sum = 0.0;
    let mut known = !yields.is_empty();
    let mut lines = Vec::with_capacity(yields.len());
    for (k, y) in yields.iter().enumerate() {
        let p = prices.get(k).copied().unwrap_or_default();
        let unit = result_unit(p.ask, p.merchant, item.cut_bps);
        match unit {
            Some(u) => sum += y.chance * y.average() * u as f64,
            None => known = false,
        }
        lines.push(YieldValue { item_id: y.item_id, chance: y.chance, min: y.min, max: y.max, unit });
    }
    let expected = known.then(|| sum.round() as Copper);
    let sells = item.sold_per_day.map_or(true, |s| !(s.is_finite() && s <= 0.0));
    let best = match expected {
        None => Choice::Unknown,
        Some(_) if own.auction.is_none() && sells => Choice::Unknown,
        Some(de) => {
            let options = [(Choice::Disenchant, Some(de)), (Choice::Merchant, own.merchant), (Choice::Auction, own.auction)];
            let top = options.iter().filter_map(|o| o.1).max().unwrap_or(de);
            let mut at_top = options.iter().filter(|o| o.1 == Some(top));
            match (at_top.next(), at_top.next()) {
                (Some(o), None) => o.0,
                _ => Choice::Tie,
            }
        }
    };
    DisenchantValue { expected, merchant: own.merchant, auction: own.auction, best, yields: lines }
}

/// Buying an item at `price` to disenchant it: what is expected to be
/// left after the price, and that over the price. `None` when the
/// expected value is unknown or the price is not a price.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Purchase {
    pub profit: Copper,
    pub roi: f64,
}

pub fn purchase(expected: Option<Copper>, price: Copper) -> Option<Purchase> {
    let e = expected?;
    if price <= 0 {
        return None;
    }
    let profit = e - price;
    Some(Purchase { profit, roi: profit as f64 / price as f64 })
}

/// Which way converting essences pays, before selling them.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Conversion {
    /// One greater into three lesser: the three are worth more.
    Split,
    /// Three lesser into one greater: the one is worth more.
    Join,
}

impl Conversion {
    pub fn as_str(self) -> &'static str {
        match self {
            Conversion::Split => "split",
            Conversion::Join => "join",
        }
    }
}

/// Whether converting pays, and by how much for one greater's worth, from
/// what a unit of each essence is worth ([`result_unit`]). `None` when
/// they are worth the same or a price is missing.
pub fn conversion(lesser: Option<Copper>, greater: Option<Copper>) -> Option<(Conversion, Copper)> {
    let (l, g) = (lesser?, greater?);
    let three = l.saturating_mul(3);
    match three.cmp(&g) {
        std::cmp::Ordering::Greater => Some((Conversion::Split, three - g)),
        std::cmp::Ordering::Less => Some((Conversion::Join, g - three)),
        std::cmp::Ordering::Equal => None,
    }
}

/// The other essence of a tier and whether `item` is the greater one.
pub fn essence_pair(item: ItemId) -> Option<(ItemId, bool)> {
    ESSENCES.iter().find_map(|(l, g)| {
        if *l == item {
            Some((*g, false))
        } else if *g == item {
            Some((*l, true))
        } else {
            None
        }
    })
}

/// An item's options at a house, priced the way a craft's product is
/// (today's price held to the usual one, the deposits expected to be
/// lost on a long auction, what a merchant pays), and the Enchanting skill
/// it needs. `None` for an item that cannot be disenchanted.
pub fn disenchant_in(book: &PriceBook, info: &ItemInfo) -> Option<(DisenchantValue, u32)> {
    let (quality, gear, level) = gear_of(info)?;
    let rules = yields(quality, gear, level);
    let vendor = |id: ItemId| book.item(id).and_then(|i| i.vendor_sell).filter(|v| *v > 0);
    let merchant = info.vendor_sell.filter(|v| *v > 0).or_else(|| vendor(info.id));
    let item = ProductPrice {
        ask: book.craft_sale_price(info.id),
        sold_per_day: book.sold_per_day(info.id),
        cut_bps: book.fees.cut_bps,
        deposits_lost: book.fees.expected_deposit_loss(merchant, 1, crate::fees::AuctionDuration::Long, book.sell_through(info.id)),
        merchant,
        yield_: 1.0,
    };
    let prices: Vec<YieldPrice> = rules.iter().map(|y| YieldPrice { ask: book.craft_sale_price(y.item_id), merchant: vendor(y.item_id) }).collect();
    Some((disenchant_value(&item, rules, &prices), required_skill(level)))
}

/// The highest price worth paying for an item to disenchant, expected to
/// give `expected` (net, on average): it still leaves the bargains' least
/// profit (`min_profit`) and their discount (`min_discount`) below the
/// expected value, as a bargain's ceiling is its discount below its usual
/// price. `None` when the value is unknown or nothing is worth paying.
/// The shared cases are `fixtures/parity.lua`'s `de_deal.ceiling`.
pub fn deal_ceiling(expected: Option<Copper>, min_profit: Copper, min_discount: f64) -> Option<Copper> {
    let e = expected?;
    let discount = if min_discount.is_finite() { min_discount.clamp(0.0, 1.0) } else { 0.0 };
    let ceiling = (e - min_profit).min(((e as f64) * (1.0 - discount)).floor() as Copper);
    (ceiling >= 1).then_some(ceiling)
}

/// The units each result comes out at, on average, for one item
/// disenchanted (a result listed twice, as the Nexus Crystal of the epic
/// weapons, adds up), in the order of `yields`.
pub fn units_per_item(yields: &[Yield]) -> Vec<(ItemId, f64)> {
    let mut out: Vec<(ItemId, f64)> = Vec::new();
    for y in yields {
        let a = y.chance * y.average();
        match out.iter_mut().find(|(i, _)| *i == y.item_id) {
            Some(e) => e.1 += a,
            None => out.push((y.item_id, a)),
        }
    }
    out
}

/// How many items the results' sales allow disenchanting: each result's
/// units sold within the bargains' horizon at the player's share of its
/// sales a day ([`crate::merchant::share_cap`]), over the units an item
/// gives on average; the result that allows the fewest decides. `None`
/// when a result's sales a day are unknown or none. The shared cases are
/// `fixtures/parity.lua`'s `de_deal.cap`.
pub fn results_cap(yields: &[Yield], sold_per_day: impl Fn(ItemId) -> Option<f64>, max_share: f64) -> Option<u64> {
    results_cap_by(yields, sold_per_day, max_share).map(|(n, _)| n)
}

/// [`results_cap`] and the result that decides it.
fn results_cap_by(yields: &[Yield], sold_per_day: impl Fn(ItemId) -> Option<f64>, max_share: f64) -> Option<(u64, ItemId)> {
    let mut least: Option<(u64, ItemId)> = None;
    for (item, per_item) in units_per_item(yields) {
        let cap = crate::merchant::share_cap(sold_per_day(item), max_share)?;
        if per_item <= 0.0 {
            continue;
        }
        let n = ((cap as f64) / per_item + 1e-9).floor() as u64;
        if least.map_or(true, |(m, _)| n < m) {
            least = Some((n, item));
        }
    }
    least
}

/// One result of a deal: the units the deal's items give on average, what
/// a unit is worth ([`result_unit`]) and its sales a day.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct DealResult {
    pub item_id: ItemId,
    pub name: String,
    pub units: f64,
    pub unit: Copper,
    pub sold_per_day: f64,
}

/// Gear on sale for less than disenchanting it is expected to give.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct DisenchantDeal {
    pub item_id: ItemId,
    pub name: String,
    pub quality: Quality,
    pub item_level: u32,
    /// The Enchanting skill it needs.
    pub skill: u32,
    /// What disenchanting one is expected to give, on average, net of the
    /// cut ([`disenchant_value`]).
    pub expected: Copper,
    /// The cheapest listing now.
    pub buy_unit: Copper,
    /// The highest price worth paying ([`deal_ceiling`]).
    pub max_unit: Copper,
    /// Items to buy at or below the ceiling: the listings there (one
    /// auction's worth when the order book is unknown), no more than the
    /// results' sales allow ([`results_cap`]) nor the budget buys.
    pub quantity: u64,
    pub cost: Copper,
    /// Expected, on average: the items' value less their cost.
    pub profit: Copper,
    pub roi: f64,
    pub results: Vec<DealResult>,
    /// The result whose sales cap the quantity.
    pub binding: ItemId,
    /// Where the sales a day come from, in words (set by the engine).
    #[serde(default)]
    pub evidence: String,
}

/// Gear on sale at this house (`book`) for less than disenchanting it is
/// expected to give: each item that can be disenchanted ([`gear_of`]),
/// valued by [`disenchant_in`] (its results at the house's prices after
/// the cut, or what a merchant pays for them when more), bought at or
/// below [`deal_ceiling`] (the bargains' least profit and discount,
/// `params`), as many as the listings there, the results' sales
/// ([`results_cap`] at the bargains' share) and the budget allow. An item
/// a merchant pays as much for is left out (it is a resale to a
/// merchant); so is every item when the house's prices are older than
/// `max_age` at `now`. Best expected profit first.
pub fn disenchant_deals(book: &PriceBook, params: &FlipParams, now: Timestamp, max_age: i64) -> Vec<DisenchantDeal> {
    if now - book.taken_at > max_age {
        return Vec::new();
    }
    let mut out = Vec::new();
    for q in book.quotes().filter(|q| q.is_base() && q.min_buyout > 0) {
        let Some(info) = book.item(q.item_id) else { continue };
        let Some((quality, gear, level)) = gear_of(info) else { continue };
        let Some((value, skill)) = disenchant_in(book, info) else { continue };
        let Some(expected) = value.expected.filter(|e| *e > 0) else { continue };
        if value.merchant.is_some_and(|m| m >= expected) {
            continue;
        }
        let Some(max_unit) = deal_ceiling(Some(expected), params.min_profit_per_unit, params.min_discount) else { continue };
        if q.min_buyout > max_unit {
            continue;
        }
        let rules = yields(quality, gear, level);
        let Some((cap, binding)) = results_cap_by(rules, |id| book.sold_per_day(id), params.max_share) else { continue };
        // The listings at or below the ceiling, cheapest first.
        let levels: Vec<(Copper, u64)> = if q.depth.is_empty() {
            vec![(q.min_buyout, (q.quantity / u64::from(q.auctions.max(1))).max(1))]
        } else {
            q.depth.iter().filter(|l| l.price <= max_unit).map(|l| (l.price, l.quantity)).collect()
        };
        let (mut quantity, mut cost) = (0u64, 0 as Copper);
        for (price, units) in levels {
            let affordable = (params.budget.saturating_sub(cost).max(0) / price.max(1)) as u64;
            let take = units.min(cap - quantity).min(affordable);
            quantity += take;
            cost = cost.saturating_add(price.saturating_mul(take as Copper));
            if take < units {
                break;
            }
        }
        let profit = expected.saturating_mul(quantity as Copper) - cost;
        if quantity == 0 || profit <= 0 {
            continue;
        }
        let results = units_per_item(rules)
            .into_iter()
            .map(|(item_id, per_item)| DealResult {
                item_id,
                name: book.name(item_id),
                units: per_item * quantity as f64,
                unit: value.yields.iter().find(|y| y.item_id == item_id).and_then(|y| y.unit).unwrap_or(0),
                sold_per_day: book.sold_per_day(item_id).unwrap_or(0.0),
            })
            .collect();
        out.push(DisenchantDeal {
            item_id: q.item_id,
            name: book.name(q.item_id),
            quality,
            item_level: level,
            skill,
            expected,
            buy_unit: q.min_buyout,
            max_unit,
            quantity,
            cost,
            profit,
            roi: profit as f64 / cost as f64,
            results,
            binding,
            evidence: String::new(),
        });
    }
    out.sort_by(|a, b| b.profit.cmp(&a.profit).then(a.item_id.cmp(&b.item_id)));
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::auctions::{MarketSnapshot, SourceKind};
    use crate::crafting::fixtures::quote;
    use crate::fees::FeeSchedule;
    use crate::market::{House, MarketKey, Region};

    fn priced(ask: Option<Copper>, merchant: Option<Copper>) -> ProductPrice {
        ProductPrice { ask, sold_per_day: Some(5.0), cut_bps: 500, deposits_lost: 0, merchant, yield_: 1.0 }
    }

    #[test]
    fn green_armor_gives_mostly_dust_and_a_weapon_mostly_essence() {
        let armor = yields(Quality::Uncommon, Gear::Armor, 23);
        assert_eq!(armor.iter().map(|y| (y.item_id, y.chance)).collect::<Vec<_>>(), vec![(STRANGE_DUST, 0.75), (LESSER_ASTRAL, 0.15), (SMALL_GLIMMERING, 0.10)]);
        assert_eq!((armor[0].min, armor[0].max, armor[0].average()), (4, 6, 5.0));
        let weapon = yields(Quality::Uncommon, Gear::Weapon, 23);
        assert_eq!(weapon.iter().map(|y| (y.item_id, y.chance)).collect::<Vec<_>>(), vec![(STRANGE_DUST, 0.15), (LESSER_ASTRAL, 0.75), (SMALL_GLIMMERING, 0.10)]);
        // The bands' edges: 20 is the second band, 21 the third.
        assert_eq!(yields(Quality::Uncommon, Gear::Armor, 20)[1].item_id, GREATER_MAGIC);
        assert_eq!(yields(Quality::Uncommon, Gear::Armor, 21)[1].item_id, LESSER_ASTRAL);
        assert_eq!(yields(Quality::Uncommon, Gear::Armor, 70)[1].min, 2, "the top band: 2 to 3 Greater Eternal");
    }

    #[test]
    fn blue_and_epic_items_give_shards_and_crystals() {
        assert_eq!(yields(Quality::Rare, Gear::Weapon, 33), &[y(SMALL_GLOWING, 1.0, 1, 1)]);
        assert_eq!(yields(Quality::Rare, Gear::Armor, 63).len(), 2);
        assert_eq!(yields(Quality::Epic, Gear::Armor, 58), &[y(NEXUS_CRYSTAL, 1.0, 1, 1)]);
        assert_eq!(yields(Quality::Epic, Gear::Weapon, 78).len(), 2, "epic weapons of 76-80: one or two crystals, two more often");
        assert_eq!(yields(Quality::Epic, Gear::Armor, 78), &[y(NEXUS_CRYSTAL, 1.0, 1, 2)]);
        assert_eq!(yields(Quality::Epic, Gear::Weapon, 70), &[y(NEXUS_CRYSTAL, 1.0, 1, 2)]);
        // Every band's chances add up to one.
        for rule in RULES {
            let total: f64 = rule.yields.iter().map(|y| y.chance).sum();
            assert!((total - 1.0).abs() < 1e-9, "{:?} {} {total}", rule.quality, rule.top);
        }
    }

    #[test]
    fn white_grey_and_non_gear_items_give_nothing() {
        assert!(yields(Quality::Common, Gear::Armor, 30).is_empty());
        assert!(yields(Quality::Poor, Gear::Weapon, 30).is_empty());
        assert!(yields(Quality::Legendary, Gear::Weapon, 70).is_empty());
        assert!(yields(Quality::Uncommon, Gear::Armor, 0).is_empty());
        let mut sword = ItemInfo::named(1, "Demo Sword");
        sword.quality = Some(Quality::Uncommon);
        sword.class_name = Some("Weapon".into());
        sword.item_level = Some(20);
        sword.equip_slot = Some("INVTYPE_WEAPON".into());
        assert_eq!(gear_of(&sword), Some((Quality::Uncommon, Gear::Weapon, 20)));
        let mut shirt = sword.clone();
        shirt.class_name = Some("Armor".into());
        shirt.equip_slot = Some("INVTYPE_BODY".into());
        assert_eq!(gear_of(&shirt), None);
        let mut white = sword.clone();
        white.quality = Some(Quality::Common);
        assert_eq!(gear_of(&white), None);
        let mut herb = sword.clone();
        herb.class_name = Some("Tradeskill".into());
        assert_eq!(gear_of(&herb), None);
        let mut unknown = sword;
        unknown.item_level = None;
        assert_eq!(gear_of(&unknown), None);
    }

    #[test]
    fn the_skill_needed_rises_with_the_item_level() {
        assert_eq!([5, 20, 21, 25, 26, 40, 41, 55, 60, 61, 90].map(required_skill), [1, 1, 25, 25, 50, 100, 125, 175, 200, 225, 225]);
    }

    #[test]
    fn the_expected_value_weighs_each_result_by_its_chance_and_quantity() {
        let rules = yields(Quality::Uncommon, Gear::Armor, 23);
        // Strange Dust 1s (95c net), Lesser Astral 4s (3s 80c), a shard 6s (5s 70c):
        // 0.75 × 5 × 95 + 0.15 × 1.5 × 380 + 0.10 × 1 × 570 = 356.25 + 85.5 + 57 = 498.75.
        let prices = [YieldPrice { ask: Some(100), merchant: None }, YieldPrice { ask: Some(400), merchant: None }, YieldPrice { ask: Some(600), merchant: None }];
        let v = disenchant_value(&priced(Some(600), Some(400)), rules, &prices);
        assert_eq!(v.expected, Some(499));
        assert_eq!((v.auction, v.merchant), (Some(570), Some(400)));
        assert_eq!(v.best, Choice::Auction);
        let v = disenchant_value(&priced(Some(500), Some(400)), rules, &prices);
        assert_eq!(v.best, Choice::Disenchant, "475 at auction, 400 from a merchant, 499 disenchanted");
        // A result a merchant pays more for than the house nets.
        let p = [YieldPrice { ask: Some(100), merchant: Some(97) }, prices[1], prices[2]];
        assert_eq!(disenchant_value(&priced(Some(500), None), rules, &p).yields[0].unit, Some(97));
    }

    #[test]
    fn a_missing_price_or_a_tie_is_said_never_guessed() {
        let rules = yields(Quality::Rare, Gear::Armor, 30);
        let shard = [YieldPrice { ask: Some(1000), merchant: None }];
        // No price for the shard: the value and the best are unknown.
        let v = disenchant_value(&priced(Some(900), Some(200)), rules, &[YieldPrice::default()]);
        assert_eq!((v.expected, v.best), (None, Choice::Unknown));
        // No price for the item at a house that may sell it: unknown.
        assert_eq!(disenchant_value(&priced(None, Some(200)), rules, &shard).best, Choice::Unknown);
        // Known not to sell there: the merchant and the disenchant compete.
        let mut unsold = priced(None, Some(200));
        unsold.sold_per_day = Some(0.0);
        assert_eq!(disenchant_value(&unsold, rules, &shard).best, Choice::Disenchant);
        // 950 disenchanted, 950 at auction (1000 less the cut): a tie.
        let v = disenchant_value(&priced(Some(1000), Some(200)), rules, &shard);
        assert_eq!((v.expected, v.auction, v.best), (Some(950), Some(950), Choice::Tie));
    }

    #[test]
    fn buying_to_disenchant_earns_or_loses() {
        assert_eq!(purchase(Some(940), 1150), Some(Purchase { profit: -210, roi: -210.0 / 1150.0 }));
        assert_eq!(purchase(Some(940), 800).map(|p| p.profit), Some(140));
        assert_eq!(purchase(None, 800), None);
        assert_eq!(purchase(Some(940), 0), None);
    }

    #[test]
    fn essences_convert_the_way_that_pays() {
        assert_eq!(conversion(Some(100), Some(250)), Some((Conversion::Split, 50)));
        assert_eq!(conversion(Some(100), Some(330)), Some((Conversion::Join, 30)));
        assert_eq!(conversion(Some(100), Some(300)), None);
        assert_eq!(conversion(None, Some(300)), None);
        assert_eq!(essence_pair(GREATER_ASTRAL), Some((LESSER_ASTRAL, true)));
        assert_eq!(essence_pair(LESSER_ETERNAL), Some((GREATER_ETERNAL, false)));
        assert_eq!(essence_pair(STRANGE_DUST), None);
    }

    #[test]
    fn the_ceiling_leaves_the_bargains_profit_and_discount() {
        assert_eq!(deal_ceiling(Some(9_400), 1, 0.2), Some(7_520));
        assert_eq!(deal_ceiling(Some(1_000), 300, 0.2), Some(700), "the least profit binds");
        assert_eq!(deal_ceiling(Some(3), 1, 0.2), Some(2));
        assert_eq!(deal_ceiling(Some(1), 1, 0.2), None);
        assert_eq!(deal_ceiling(None, 1, 0.2), None);
        assert_eq!(deal_ceiling(Some(27_923), 1, 0.0), Some(27_922));
        // Bought at the ceiling, the purchase still earns the least profit.
        let p = purchase(Some(1_000), deal_ceiling(Some(1_000), 300, 0.2).unwrap()).unwrap();
        assert!(p.profit >= 300 && p.roi >= 0.2 / 0.8 - 1e-9, "{p:?}");
    }

    #[test]
    fn the_results_sales_cap_the_items() {
        let helm = yields(Quality::Uncommon, Gear::Armor, 33);
        let sold = |s: [Option<f64>; 3]| move |id: ItemId| match id {
            SOUL_DUST => s[0],
            LESSER_MYSTIC => s[1],
            _ => s[2],
        };
        assert_eq!(results_cap(helm, sold([Some(120.0), Some(30.0), Some(4.0)]), 0.25), Some(11), "the dust binds: 30 a day, 2.625 an item");
        assert_eq!(results_cap_by(helm, sold([Some(120.0), Some(30.0), Some(4.0)]), 0.25).map(|x| x.1), Some(SOUL_DUST));
        assert_eq!(results_cap(helm, sold([Some(120.0), None, Some(4.0)]), 0.25), None, "a result's sales unknown");
        assert_eq!(results_cap(helm, sold([Some(120.0), Some(30.0), Some(0.0)]), 0.25), None, "a result that does not sell");
        // An epic weapon of 78: 1.67 crystals an item, one sold a day by the player.
        let epic = yields(Quality::Epic, Gear::Weapon, 78);
        assert_eq!(units_per_item(epic).len(), 1, "the crystal once");
        assert_eq!(results_cap(epic, |_| Some(6.0), 0.25), Some(0));
        assert_eq!(results_cap(yields(Quality::Rare, Gear::Armor, 33), |_| Some(2.0), 0.25), Some(1), "at least one, as a bargain");
    }

    /// A blue helm of 33 (a Small Glowing Shard, skill 75) on sale at 20s,
    /// 25s (two) and 35s (five); the shard at 40s, `sold` a day.
    fn deal_book(sold: Option<f64>, depth: bool) -> (PriceBook, ItemInfo) {
        use crate::auctions::PriceLevel;
        let mut h = quote(500, 2_000, 3_000, 8, Some(1.0));
        h.auctions = 8;
        if depth {
            h.depth = vec![PriceLevel { price: 2_000, quantity: 1 }, PriceLevel { price: 2_500, quantity: 2 }, PriceLevel { price: 3_500, quantity: 5 }];
        }
        let s = MarketSnapshot { market: MarketKey::new(Region::Eu, "normal", House::Alliance), source: SourceKind::Demo, taken_at: 1_000, quotes: vec![h, quote(SMALL_GLOWING, 4_000, 4_000, 30, sold)] };
        let mut helm = ItemInfo::named(500, "Demo Helm");
        helm.quality = Some(Quality::Rare);
        helm.class_name = Some("Armor".into());
        helm.item_level = Some(33);
        helm.equip_slot = Some("INVTYPE_HEAD".into());
        helm.vendor_sell = Some(900);
        (PriceBook::new(&s, &[helm.clone()], FeeSchedule::FACTION), helm)
    }

    fn deal_params(budget: Copper) -> FlipParams {
        FlipParams { budget, ..Default::default() }
    }

    #[test]
    fn gear_below_its_disenchant_value_is_a_deal() {
        let (book, helm) = deal_book(Some(20.0), true);
        let expected = disenchant_in(&book, &helm).unwrap().0.expected.unwrap();
        let deals = disenchant_deals(&book, &deal_params(1_000_000), 1_000, 2 * crate::DAY);
        assert_eq!(deals.len(), 1);
        let d = &deals[0];
        assert_eq!((d.item_id, d.skill, d.item_level, d.quality, d.expected), (500, 75, 33, Quality::Rare, expected));
        assert_eq!(d.max_unit, deal_ceiling(Some(expected), 1, 0.2).unwrap());
        assert!(d.max_unit >= 2_500 && d.max_unit < 3_500, "{d:?}");
        // The three listings under the ceiling; the shard sells 5 a day for the player.
        assert_eq!((d.quantity, d.cost, d.buy_unit), (3, 2_000 + 2 * 2_500, 2_000));
        assert_eq!(d.profit, 3 * expected - 7_000);
        assert_eq!(d.binding, SMALL_GLOWING);
        assert_eq!(d.results, vec![DealResult { item_id: SMALL_GLOWING, name: book.name(SMALL_GLOWING), units: 3.0, unit: expected, sold_per_day: 20.0 }]);
        // The budget buys two.
        assert_eq!(disenchant_deals(&book, &deal_params(4_500), 1_000, 2 * crate::DAY)[0].quantity, 2);
        // Without the order book: one auction's worth at the cheapest price.
        let (book, _) = deal_book(Some(20.0), false);
        let d = &disenchant_deals(&book, &deal_params(1_000_000), 1_000, 2 * crate::DAY)[0];
        assert_eq!((d.quantity, d.cost), (1, 2_000));
    }

    #[test]
    fn the_shards_sales_cap_the_deal_and_unknown_sales_or_old_prices_leave_none() {
        let (book, _) = deal_book(Some(4.0), true);
        assert_eq!(disenchant_deals(&book, &deal_params(1_000_000), 1_000, 2 * crate::DAY)[0].quantity, 1, "one shard a day for the player");
        let (book, _) = deal_book(None, true);
        assert!(disenchant_deals(&book, &deal_params(1_000_000), 1_000, 2 * crate::DAY).is_empty(), "the shard's sales unknown");
        let (book, _) = deal_book(Some(20.0), true);
        assert!(disenchant_deals(&book, &deal_params(1_000_000), 1_000 + 2 * crate::DAY + 1, 2 * crate::DAY).is_empty(), "the shard's price is too old");
        assert!(disenchant_deals(&book, &deal_params(0), 1_000, 2 * crate::DAY).is_empty(), "no gold, no deal");
    }

    #[test]
    fn gear_a_merchant_pays_as_much_for_is_no_deal() {
        let (book, mut helm) = deal_book(Some(20.0), true);
        let expected = disenchant_in(&book, &helm).unwrap().0.expected.unwrap();
        helm.vendor_sell = Some(expected);
        let s = MarketSnapshot { market: MarketKey::new(Region::Eu, "normal", House::Alliance), source: SourceKind::Demo, taken_at: 1_000, quotes: book.quotes().cloned().collect() };
        let book = PriceBook::new(&s, &[helm], FeeSchedule::FACTION);
        assert!(disenchant_deals(&book, &deal_params(1_000_000), 1_000, 2 * crate::DAY).is_empty());
    }

    #[test]
    fn an_item_is_valued_from_the_house_prices() {
        let s = MarketSnapshot {
            market: MarketKey::new(Region::Eu, "normal", House::Alliance),
            source: SourceKind::Demo,
            taken_at: 0,
            quotes: vec![quote(500, 3000, 3000, 2, Some(1.0)), quote(SMALL_GLOWING, 4000, 4000, 30, Some(20.0))],
        };
        let mut helm = ItemInfo::named(500, "Demo Helm");
        helm.quality = Some(Quality::Rare);
        helm.class_name = Some("Armor".into());
        helm.item_level = Some(33);
        helm.equip_slot = Some("INVTYPE_HEAD".into());
        helm.vendor_sell = Some(900);
        let book = PriceBook::new(&s, &[helm.clone()], FeeSchedule::FACTION);
        let (v, skill) = disenchant_in(&book, &helm).unwrap();
        assert_eq!(skill, 75);
        assert_eq!(v.merchant, Some(900));
        // The shard nets its price less the cut, minus the copper the
        // seller undercuts by (the book's conservative price).
        assert_eq!(v.expected, Some(net_of_cut(3999, 500)));
        assert_eq!(v.best, Choice::Disenchant);
        let mut white = helm;
        white.quality = Some(Quality::Common);
        assert!(disenchant_in(&book, &white).is_none());
    }
}
