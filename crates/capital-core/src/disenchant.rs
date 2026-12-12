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
//! `disenchant_rules`, `disenchant` and `essence`.

use serde::{Deserialize, Serialize};

use crate::crafting::{craft_value, net_of_cut, ProductPrice};
use crate::item::{ItemInfo, Quality};
use crate::money::Copper;
use crate::pricing::PriceBook;
use crate::ItemId;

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
