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
//! give, and they count beside the estimate or in its place (below).
//!
//! The same rules and the same valuation are written once in the addon
//! (Disenchant.lua); the shared cases are `fixtures/parity.lua`'s
//! `disenchant_rules`, `disenchant`, `essence`, `essence_value`,
//! `essence_buy` and `de_deal`.
//!
//! Essences: one greater splits into three lesser and three lesser make
//! one greater, in the bags, at no cost. An essence is worth the better of
//! selling it as it is and converted ([`essence_value`]); one is bought as
//! the other one of its tier when that costs less ([`essence_buy`],
//! [`essence_buy_here`]), and held ones are sold converted when that nets
//! more ([`essence_sale`]).
//!
//! [`disenchant_deals`] looks over a whole house for gear on sale below
//! what disenchanting it is expected to give, on average.
//!
//! The player's own disenchants, recorded by the addon by band
//! ([`band`], [`ObservedBand`]), are added from the first to the rules'
//! estimate, which counts as [`RULES_CASES`] of them
//! ([`expected_with_observed`]). Where they contradict the rules
//! ([`contradicted`]), the band's rules no longer count. In the deals to
//! buy and disenchant, the craft's disenchant outlet and the item's page
//! alike, in the engine and in the addon (`fixtures/parity.lua`'s
//! `craft_de.observed`).

use std::collections::HashMap;

use serde::{Deserialize, Serialize};

use crate::crafting::{craft_value, net_of_cut, DisenchantOffer, ProductPrice};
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

/// The key the addon keeps the player's own disenchants of a band under
/// (`D.Facts`'s `band`): `"<quality>:<armor|weapon|any>:<the band's top
/// item level|top>"`, the quality as the client numbers it (2 green, 3
/// blue, 4 epic). `None` for an item that gives nothing.
pub fn band(quality: Quality, gear: Gear, item_level: u32) -> Option<String> {
    if item_level == 0 {
        return None;
    }
    let r = RULES.iter().find(|r| r.quality == quality && r.gear.map_or(true, |g| g == gear) && item_level <= r.top)?;
    let q = match quality {
        Quality::Uncommon => 2,
        Quality::Rare => 3,
        Quality::Epic => 4,
        _ => return None,
    };
    let top = if r.top == ANY { "top".to_string() } else { r.top.to_string() };
    Some(format!("{q}:{}:{top}", r.gear.map_or("any", Gear::as_str)))
}

/// The disenchants the rules' estimate counts as beside the player's own.
pub const RULES_CASES: u32 = 60;

/// The chance the rules must give the player's results, or they are
/// contradicted ([`contradicted`]).
pub const RULES_DOUBT: f64 = 0.01;

/// Disenchants of a band the player has made before their average stands
/// alone, where the rules are contradicted or have no price.
pub const OBSERVED_MIN: u32 = 20;

/// The player's own disenchants of a band, as the addon recorded them: how
/// many, and the units of each result that came out in all.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct ObservedBand {
    pub n: u32,
    pub results: Vec<(ItemId, u64)>,
}

/// What one of the band's disenchants gave on average at today's prices:
/// Σ units ⁄ n × a unit's value ([`result_unit`]), rounded once (`D.Observed`
/// in the addon). `None` with no disenchant or when a result has no price.
pub fn observed_value(band: &ObservedBand, unit: impl Fn(ItemId) -> Option<Copper>) -> Option<Copper> {
    if band.n == 0 {
        return None;
    }
    let mut sum = 0.0;
    for (item, units) in &band.results {
        sum += *units as f64 / f64::from(band.n) * unit(*item)? as f64;
    }
    Some(sum.round() as Copper)
}

/// Whether the player's own disenchants of a band contradict its rules
/// (`yields`): they gave a material the rules do not list there, or the
/// commonest result so seldom that the rules give it a chance under
/// [`RULES_DOUBT`]. Only units are kept, so the disenchants that gave it are
/// counted at the most they can be: its units over the fewest a disenchant
/// gives, and no more than the ones the other results leave. An item that
/// is no material of the rules says nothing (`D.Contradicted` in the addon).
pub fn contradicted(yields: &[Yield], seen: &ObservedBand) -> bool {
    if seen.n == 0 || yields.is_empty() {
        return false;
    }
    // Each result once: its chance and the fewest and most units it gives.
    let mut by: Vec<(ItemId, f64, u32, u32)> = Vec::new();
    for y in yields {
        match by.iter_mut().find(|e| e.0 == y.item_id) {
            Some(e) => *e = (e.0, e.1 + y.chance, e.2.min(y.min), e.3.max(y.max)),
            None => by.push((y.item_id, y.chance, y.min, y.max)),
        }
    }
    let mut top = by[0];
    for e in &by {
        if e.1 > top.1 {
            top = *e;
        }
    }
    let n = i64::from(seen.n);
    let (mut most, mut units_top) = (n, 0i64);
    for (item, units) in seen.results.iter().filter(|(_, units)| *units > 0) {
        let units = i64::try_from(*units).unwrap_or(i64::MAX);
        match by.iter().find(|e| e.0 == *item) {
            Some(e) if e.0 == top.0 => units_top = units,
            Some(e) => most = most.saturating_sub(units / i64::from(e.3.max(1)) + i64::from(units % i64::from(e.3.max(1)) > 0)),
            None if RULES.iter().any(|r| r.yields.iter().any(|y| y.item_id == *item)) => return true,
            None => {}
        }
    }
    let k = most.min(units_top / i64::from(top.2.max(1))).max(0);
    if k as f64 >= n as f64 * top.1 {
        return false; // (as often as the rules say, or more)
    }
    if top.1 >= 1.0 {
        return true;
    }
    // The chance of the commonest result k times or fewer in n.
    let (mut log, mut sum) = (n as f64 * (1.0 - top.1).ln(), 0.0);
    for i in 0..=k {
        sum += log.exp();
        log += ((n - i) as f64 / (i + 1) as f64).ln() + (top.1 / (1.0 - top.1)).ln();
    }
    sum < RULES_DOUBT
}

/// The value a disenchant counts and the player's own disenchants in it
/// (`None`: none). The rules' `estimate` counts as [`RULES_CASES`] and his
/// `n`, `observed` each on average, are added from the first. Where his
/// contradict the rules ([`contradicted`]), or the estimate lacks a price,
/// his average alone once there are [`OBSERVED_MIN`]; before that the lower
/// of the two (never a purchase on one lucky shard), and nothing without
/// both. The shared cases are `fixtures/parity.lua`'s `craft_de.observed`.
pub fn expected_with_observed(estimate: Option<Copper>, observed: Option<Copper>, n: u32, contradicted: bool) -> (Option<Copper>, Option<u32>) {
    match (estimate, observed) {
        _ if n == 0 => (estimate, None),
        (_, Some(o)) if (contradicted || estimate.is_none()) && n >= OBSERVED_MIN => (Some(o), Some(n)),
        (Some(e), Some(o)) if contradicted => (Some(e.min(o)), Some(n)),
        (Some(e), Some(o)) => {
            let (rules, own) = (f64::from(RULES_CASES), f64::from(n));
            (Some(((rules * e as f64 + own * o as f64) / (rules + own)).round() as Copper), Some(n))
        }
        (Some(e), None) if !contradicted => (Some(e), None),
        _ => (None, None),
    }
}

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

/// Gear of a disenchantable quality that the game never lets be
/// disenchanted (its tooltip says so): the enchanters' own wands, made of
/// essences (Lesser and Greater Magic Wand, Lesser and Greater Mystic
/// Wand). The addon's `D.NEVER`, the same list; the addon also learns
/// more from the client's tooltip data, and the app reads what it learned
/// (the item's `disenchantable`, [`never_disenchanted`]).
pub const NEVER_DISENCHANT: [ItemId; 4] = [11287, 11288, 11289, 11290];

/// Whether the game never lets an item be disenchanted: the game client's
/// own word when it said it (the item's `disenchantable`, from the addon),
/// else this list ([`NEVER_DISENCHANT`]).
pub fn never_disenchanted(info: &ItemInfo) -> bool {
    info.disenchantable.map_or_else(|| NEVER_DISENCHANT.contains(&info.id), |can| !can)
}

/// An item that can be disenchanted: its quality, kind and item level.
/// `None` for anything else (white or grey, no armor or weapon, worn
/// nowhere, level unknown, one the game never lets be disenchanted).
pub fn gear_of(info: &ItemInfo) -> Option<(Quality, Gear, u32)> {
    if never_disenchanted(info) {
        return None;
    }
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
/// pays for a unit; for an essence, the same of the other essence of its
/// tier (`other_ask`, `other_merchant`: what converting it fetches,
/// [`essence_value`]).
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct YieldPrice {
    pub ask: Option<Copper>,
    pub merchant: Option<Copper>,
    pub other_ask: Option<Copper>,
    pub other_merchant: Option<Copper>,
}

/// One result valued.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct YieldValue {
    pub item_id: ItemId,
    pub chance: f64,
    pub min: u32,
    pub max: u32,
    /// What a unit is worth ([`result_unit`]; an essence the better of
    /// selling it as it is and converted, [`essence_value`]); `None`: no
    /// price.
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
/// in the same order; a result that is an essence is worth the better of
/// selling it as it is and converted ([`essence_value`]). The best is the
/// option worth the most; a tie, a result without a price or an item
/// without a price at a house that may sell it leave it unknown, never
/// guessed.
pub fn disenchant_value(item: &ProductPrice, yields: &[Yield], prices: &[YieldPrice]) -> DisenchantValue {
    let own = craft_value(&ProductPrice { yield_: 1.0, ..item.clone() }, &[]);
    let mut sum = 0.0;
    let mut known = !yields.is_empty();
    let mut lines = Vec::with_capacity(yields.len());
    for (k, y) in yields.iter().enumerate() {
        let p = prices.get(k).copied().unwrap_or_default();
        let own = result_unit(p.ask, p.merchant, item.cut_bps);
        let unit = match essence_pair(y.item_id) {
            Some((_, greater)) => essence_value(own, result_unit(p.other_ask, p.other_merchant, item.cut_bps), greater),
            None => own,
        };
        match unit {
            Some(u) => sum += y.chance * y.average() * u as f64,
            None => known = false,
        }
        lines.push(YieldValue { item_id: y.item_id, chance: y.chance, min: y.min, max: y.max, unit });
    }
    let expected = known.then(|| sum.round() as Copper);
    let best = best_choice(expected, own.merchant, own.auction, item.sold_per_day);
    DisenchantValue { expected, merchant: own.merchant, auction: own.auction, best, yields: lines }
}

/// The option worth the most ([`disenchant_value`]).
fn best_choice(disenchant: Option<Copper>, merchant: Option<Copper>, auction: Option<Copper>, sold_per_day: Option<f64>) -> Choice {
    let sells = sold_per_day.map_or(true, |s| !(s.is_finite() && s <= 0.0));
    match disenchant {
        None => Choice::Unknown,
        Some(_) if auction.is_none() && sells => Choice::Unknown,
        Some(de) => {
            let options = [(Choice::Disenchant, Some(de)), (Choice::Merchant, merchant), (Choice::Auction, auction)];
            let top = options.iter().filter_map(|o| o.1).max().unwrap_or(de);
            let mut at_top = options.iter().filter(|o| o.1 == Some(top));
            match (at_top.next(), at_top.next()) {
                (Some(o), None) => o.0,
                _ => Choice::Tie,
            }
        }
    }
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

/// What a unit of an essence is worth counting what converting it before
/// selling fetches, from what a unit of each essence of the tier is worth
/// ([`result_unit`]: net of the cut, or a merchant's price): a lesser the
/// better of its own value and a third of a greater's (rounded down), a
/// greater the better of its own and three lesser's. Its own value when
/// the other's is missing; `None` when its own is (never guessed). The
/// shared cases are `fixtures/parity.lua`'s `essence_value`.
pub fn essence_value(own: Option<Copper>, other: Option<Copper>, greater: bool) -> Option<Copper> {
    let own = own?;
    let converted = match other {
        Some(o) if greater => o.saturating_mul(3),
        Some(o) => o / 3,
        None => return Some(own),
    };
    Some(own.max(converted))
}

/// The units of the other essence of the tier that give `n` of this one,
/// and the lesser ones left over: `n` greater from `3n` lesser (none left
/// over); `n` lesser from `⌈n/3⌉` greater split, `3⌈n/3⌉ − n` left over.
pub fn essence_units(n: u64, greater: bool) -> (u64, u64) {
    if greater {
        (n.saturating_mul(3), 0)
    } else {
        let g = n.div_ceil(3);
        (g, g * 3 - n)
    }
}

/// Buying essences by way of the other essence of their tier, split or
/// combined in the bags: what to buy and what it counts for.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct EssenceBuy {
    /// `Split`: greater ones bought and split; `Join`: lesser ones bought
    /// and combined.
    pub way: Conversion,
    /// The essence bought (the other one of the tier) and how many.
    pub item_id: ItemId,
    pub units: u64,
    /// The units wanted, of the essence the need is for.
    pub wanted: u64,
    /// Lesser essences left over by a split: the player keeps them.
    pub extra: u64,
    /// The gold paid for the units bought.
    pub cost: Copper,
    /// What the purchase counts for: the gold less what the ones left over
    /// are worth ([`essence_buy`]).
    pub worth: Copper,
    /// What buying the wanted units as they are costs (`None`: fewer are
    /// on sale).
    pub direct: Option<Copper>,
}

/// Whether buying `n` units of an essence by way of the other one of its
/// tier ([`essence_units`]) costs less than buying them as they are: `own`
/// what the `n` cost as they are (`None`: fewer are on sale, though the
/// essence has a price), `other` what the other essence's units cost
/// (`None`: not so many on sale; then nothing is converted), `spare` what
/// a lesser left over by a split is worth sold (its price after the cut,
/// [`result_unit`]; `None`: nothing). The ones left over are the player's
/// stock, not thrown away: each counts at what selling it nets, never
/// above what it cost through the split (the gold over three per greater,
/// rounded down), the conservative of the two. Returns the units of the
/// other essence, those left over and what the purchase counts for (the
/// gold less the ones left over), when that is less than `own` or `own`
/// cannot be bought. The shared cases are `fixtures/parity.lua`'s
/// `essence_buy`.
pub fn essence_buy(n: u64, greater: bool, own: Option<Copper>, other: Option<Copper>, spare: Option<Copper>) -> Option<(u64, u64, Copper)> {
    if n == 0 {
        return None;
    }
    let cost = other.filter(|c| *c > 0)?;
    let (units, extra) = essence_units(n, greater);
    let each = cost / (units.saturating_mul(3).max(1) as Copper);
    let spare = spare.filter(|s| *s > 0).map_or(0, |s| s.min(each));
    let worth = (cost - spare.saturating_mul(extra as Copper)).max(0);
    match own {
        Some(o) if worth >= o => None,
        _ => Some((units, extra, worth)),
    }
}

/// The price a unit comes to bought by way of the other essence (the
/// gold over the units the purchase gives: three lesser a greater split,
/// one greater three lesser combined), and what one costs bought as it
/// is, each rounded up: what the shopping lines say.
pub fn essence_each(b: &EssenceBuy) -> (Copper, Option<Copper>) {
    let made = match b.way {
        Conversion::Split => b.units.saturating_mul(3),
        Conversion::Join => b.units / 3,
    }
    .max(1) as Copper;
    let per = |total: Copper, n: Copper| (total + n - 1) / n;
    (per(b.cost, made), b.direct.map(|d| per(d, (b.wanted.max(1)) as Copper)))
}

/// Selling essences held converted first: the other essence of the tier
/// made, how many, what selling them nets and how much more than selling
/// the held ones as they are.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct EssenceSale {
    pub way: Conversion,
    pub item_id: ItemId,
    pub made: u64,
    pub net: Copper,
    pub gain: Copper,
}

/// Selling `quantity` held units of the essence `item` converted first,
/// when that nets more than selling them as they are (`net(item, units)`:
/// what selling them nets, `None` without a price): lesser combined three
/// by three into greater (the ones over a multiple of three sold as they
/// are), a greater split into three lesser. `None` for an item that is no
/// essence, a price missing (never guessed) or nothing more.
pub fn essence_sale(item: ItemId, quantity: u64, net: impl Fn(ItemId, u64) -> Option<Copper>) -> Option<EssenceSale> {
    let (other, greater) = essence_pair(item)?;
    let as_is = net(item, quantity)?;
    let (way, made, converted) = if greater {
        (Conversion::Split, quantity.saturating_mul(3), net(other, quantity.saturating_mul(3))?)
    } else {
        let made = quantity / 3;
        let rest = quantity - made * 3;
        let rest_net = if rest > 0 { net(item, rest)? } else { 0 };
        (Conversion::Join, made, if made > 0 { net(other, made)?.saturating_add(rest_net) } else { return None })
    };
    (made > 0 && converted > as_is).then_some(EssenceSale { way, item_id: other, made, net: converted, gain: converted - as_is })
}

/// Held units worth more than this many times (in tenths) what they would
/// replace are sold, not converted: `L.WORTH_SELLING` in the addon.
pub const HELD_WORTH_SELLING_TENTHS: i64 = 11;

/// Held units of the other essence of a tier given to a need: `units` of
/// it converted give `made`, of which `covers` are needed.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct EssenceHeld {
    pub units: u64,
    pub made: u64,
    pub covers: u64,
}

/// What `held` spare units of the other essence of the tier give of the
/// `n` needed (`greater`: the greater one is needed): three lesser a
/// greater, a greater three lesser. None when they are worth clearly more
/// sold (`sells`, what one of them nets) than what they would replace
/// costs (`costs` a unit needed, `left` what a lesser left over by a split
/// nets), over a tenth more; a price not known holds nothing back. `buys`:
/// whether the need would be bought by way of this same other essence; the
/// ones held are then used first, whatever they fetch, for another one
/// costs more than one sold brings. The shared cases are
/// `fixtures/parity.lua`'s `essence_held`, the addon's Disenchant.lua
/// `D.EssenceHeld`.
pub fn essence_held(
    n: u64,
    greater: bool,
    held: u64,
    sells: Option<Copper>,
    costs: Option<Copper>,
    left: Option<Copper>,
    buys: impl FnOnce() -> bool,
) -> Option<EssenceHeld> {
    let units = if greater { n.min(held / 3) * 3 } else { held.min(n.div_ceil(3)) };
    if units == 0 {
        return None;
    }
    let made = if greater { units / 3 } else { units * 3 };
    let covers = made.min(n);
    if let (Some(sells), Some(costs)) = (sells, costs) {
        let replaces = costs as i128 * covers as i128 + left.unwrap_or(0) as i128 * (made - covers) as i128;
        if sells as i128 * units as i128 * 10 > replaces * HELD_WORTH_SELLING_TENTHS as i128 && !buys() {
            return None;
        }
    }
    Some(EssenceHeld { units, made, covers })
}

/// [`essence_held`] at this house's prices for `n` units of `item`, with
/// `held` spare units of the other essence of its tier (the second value);
/// `buys` as [`essence_held`]'s. `None` for an item that is no essence.
pub fn essence_held_here(
    book: &PriceBook,
    item: ItemId,
    n: u64,
    held: impl Fn(ItemId) -> u64,
    buys: impl FnOnce() -> bool,
) -> Option<(EssenceHeld, ItemId)> {
    let (other, greater) = essence_pair(item)?;
    let costs = book.quote(item).map(|q| q.market_value).filter(|v| *v > 0);
    essence_held(n, greater, held(other), raw_unit_here(book, other), costs, raw_unit_here(book, item), buys).map(|h| (h, other))
}

/// Buying `n` units of `item` at this house by way of the other essence
/// of its tier, when that costs less than `own` (what the `n` cost bought
/// as they are; `None`: fewer are on sale) by [`essence_buy`]: the other
/// essence at what buying that many of it costs ([`PriceBook::acquire`]:
/// the order book walked, only units on sale), a lesser left over at its
/// value here. `None` for an item that is no essence, for one without a
/// price here (a conversion needs the prices of both), and when the other
/// essence is not on sale in that quantity.
pub fn essence_buy_here(book: &PriceBook, item: ItemId, n: u64, own: Option<Copper>) -> Option<EssenceBuy> {
    let (other, greater) = essence_pair(item)?;
    if own.is_none() && !book.quote(item).is_some_and(|q| q.min_buyout > 0 || q.market_value > 0) {
        return None;
    }
    let (units, _) = essence_units(n, greater);
    let cost = book.acquire(other, units).filter(|a| a.source != crate::pricing::PriceSource::Vendor)?.total;
    let lesser = if greater { other } else { item };
    let (units, extra, worth) = essence_buy(n, greater, own, Some(cost), raw_unit_here(book, lesser))?;
    Some(EssenceBuy { way: if greater { Conversion::Join } else { Conversion::Split }, item_id: other, units, wanted: n, extra, cost, worth, direct: own })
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
        deposits_lost: book.fees.expected_deposit_loss(merchant, 1, crate::fees::AuctionDuration::Long, book.sell_through(info.id, 1)),
        merchant,
        yield_: 1.0,
    };
    let prices: Vec<YieldPrice> = rules
        .iter()
        .map(|y| {
            let other = essence_pair(y.item_id).map(|(o, _)| o);
            YieldPrice { ask: book.craft_sale_price(y.item_id), merchant: vendor(y.item_id), other_ask: other.and_then(|o| book.craft_sale_price(o)), other_merchant: other.and_then(vendor) }
        })
        .collect();
    Some((disenchant_value(&item, rules, &prices), required_skill(level)))
}

/// What a result's unit is worth at this house ([`result_unit`] of its
/// price held to the usual one and what a merchant pays); an essence
/// counting what converting it before selling fetches ([`essence_value`]).
pub fn unit_here(book: &PriceBook, id: ItemId) -> Option<Copper> {
    let own = raw_unit_here(book, id);
    match essence_pair(id) {
        Some((other, greater)) => essence_value(own, raw_unit_here(book, other), greater),
        None => own,
    }
}

/// [`unit_here`] of the item as it is, never converted.
pub fn raw_unit_here(book: &PriceBook, id: ItemId) -> Option<Copper> {
    result_unit(book.craft_sale_price(id), book.item(id).and_then(|i| i.vendor_sell).filter(|v| *v > 0), book.fees.cut_bps)
}

/// An item's disenchant value at a house as it counts, the player's own
/// disenchants of its band in it ([`counted_in`]).
#[derive(Clone, Debug, PartialEq)]
pub struct Counted {
    /// The rules' estimate with its results; `best` is the option worth the
    /// most with `expected` below for the disenchant.
    pub value: DisenchantValue,
    /// The Enchanting skill it needs.
    pub skill: u32,
    /// What one is expected to give ([`expected_with_observed`]), and the
    /// player's own disenchants in it.
    pub expected: Option<Copper>,
    pub own: Option<u32>,
    /// The player's own contradict the rules ([`contradicted`]).
    pub dropped: bool,
    /// The units of each result an item gives on average: the rules', or
    /// where they are contradicted the player's own.
    pub per_item: Vec<(ItemId, f64)>,
}

/// An item's disenchant value at this house as it counts. `None` for an
/// item that cannot be disenchanted.
pub fn counted_in(book: &PriceBook, info: &ItemInfo, observed: &HashMap<String, ObservedBand>) -> Option<Counted> {
    let (quality, gear, level) = gear_of(info)?;
    let (mut value, skill) = disenchant_in(book, info)?;
    let rules = yields(quality, gear, level);
    let seen = band(quality, gear, level).and_then(|b| observed.get(&b));
    let average = seen.and_then(|b| observed_value(b, |id| unit_here(book, id)));
    let contrary = seen.filter(|b| contradicted(rules, b));
    let (expected, own) = expected_with_observed(value.expected, average, seen.map_or(0, |b| b.n), contrary.is_some());
    value.best = best_choice(expected, value.merchant, value.auction, book.sold_per_day(info.id));
    let per_item = match contrary {
        Some(b) => {
            let mut own: Vec<(ItemId, f64)> = b.results.iter().filter(|(_, units)| *units > 0).map(|(id, units)| (*id, *units as f64 / f64::from(b.n))).collect();
            own.sort_by_key(|(id, _)| *id);
            own
        }
        None => units_per_item(rules),
    };
    Some(Counted { value, skill, expected, own, dropped: contrary.is_some(), per_item })
}

/// Disenchanting a crafted unit of `info` at this house (the craft's third
/// outlet, [`crate::crafting::craft_value_with`]): what a unit gives as it
/// counts ([`counted_in`]) and the items the results' sales allow a day at
/// the player's `share` of them ([`results_cap`]). `None` for an item that
/// cannot be disenchanted, a result without a price or whose sales are
/// unknown or none (no line rests on a missing price), or nothing to gain.
/// Who disenchants it is the caller's to say.
pub fn offer(book: &PriceBook, info: &ItemInfo, observed: &HashMap<String, ObservedBand>, share: f64) -> Option<DisenchantOffer> {
    let c = counted_in(book, info, observed)?;
    let unit = c.expected.filter(|e| *e > 0)?;
    let cap = results_cap_by(&c.per_item, |id| book.sold_per_day(id), share).map(|(n, _)| n).filter(|n| *n > 0)?;
    Some(DisenchantOffer { unit, cap, by: None, observed: c.own, skill: c.skill })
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
    results_cap_by(&units_per_item(yields), sold_per_day, max_share).map(|(n, _)| n)
}

/// [`results_cap`] of the units of each result an item gives on average,
/// and the result that decides it.
fn results_cap_by(per_item: &[(ItemId, f64)], sold_per_day: impl Fn(ItemId) -> Option<f64>, max_share: f64) -> Option<(u64, ItemId)> {
    let mut least: Option<(u64, ItemId)> = None;
    for &(item, per_item) in per_item {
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
    /// The player's own disenchants of its band counted in `expected`
    /// (`None`: only the estimate from the game's rules).
    #[serde(default)]
    pub observed: Option<u32>,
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
    disenchant_deals_with(book, params, now, max_age, &HashMap::new())
}

/// [`disenchant_deals`] with the player's own disenchants of each item's
/// band in its value ([`counted_in`]), as the addon's `D.WorkCandidates`
/// does.
pub fn disenchant_deals_with(book: &PriceBook, params: &FlipParams, now: Timestamp, max_age: i64, observed: &HashMap<String, ObservedBand>) -> Vec<DisenchantDeal> {
    if now - book.taken_at > max_age {
        return Vec::new();
    }
    let mut out = Vec::new();
    for q in book.quotes().filter_map(|q| book.to_buy(q.item_id)).filter(|q| q.is_base() && q.min_buyout > 0) {
        let Some(info) = book.item(q.item_id) else { continue };
        let Some((quality, _, level)) = gear_of(info) else { continue };
        let Some(c) = counted_in(book, info, observed) else { continue };
        let Some(expected) = c.expected.filter(|e| *e > 0) else { continue };
        if c.value.merchant.is_some_and(|m| m >= expected) {
            continue;
        }
        let Some(max_unit) = deal_ceiling(Some(expected), params.min_profit_per_unit, params.min_discount) else { continue };
        if q.min_buyout > max_unit {
            continue;
        }
        let Some((cap, binding)) = results_cap_by(&c.per_item, |id| book.sold_per_day(id), params.max_share) else { continue };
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
        let results = c
            .per_item
            .iter()
            .map(|&(item_id, per_item)| DealResult {
                item_id,
                name: book.name(item_id),
                units: per_item * quantity as f64,
                unit: unit_here(book, item_id).unwrap_or(0),
                sold_per_day: book.sold_per_day(item_id).unwrap_or(0.0),
            })
            .collect();
        out.push(DisenchantDeal {
            item_id: q.item_id,
            name: book.name(q.item_id),
            quality,
            item_level: level,
            skill: c.skill,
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
            observed: c.own,
        });
    }
    out.sort_by(|a, b| b.profit.cmp(&a.profit).then(a.item_id.cmp(&b.item_id)));
    // Two deals that make the same dust share its sales, after the dust
    // that waits to be sold.
    let waiting = params.waiting.iter().map(|(id, n)| (*id, *n as f64)).collect();
    share_results(out, &waiting, |id| book.sold_per_day(id), params.max_share)
}

/// Deals that make the same dust, essence or shard share what the player
/// can sell of it: each result's cap is the same as [`results_cap`]'s
/// (`max(1, ⌊sold a day × share⌋)` units), less `used` (units already
/// planned elsewhere, such as crafts to disenchant). Deals are served in
/// the order given (best first); each keeps the pieces whose results still
/// fit, and one left with none is dropped. The cost of the pieces kept is
/// taken pro rata, which never understates it (the cheapest listings come
/// first), so the profit kept is never overstated.
pub fn share_results(deals: Vec<DisenchantDeal>, used: &HashMap<ItemId, f64>, sold_per_day: impl Fn(ItemId) -> Option<f64>, max_share: f64) -> Vec<DisenchantDeal> {
    let share = max_share.clamp(0.0, 1.0);
    let mut left: HashMap<ItemId, f64> = HashMap::new();
    let mut out = Vec::with_capacity(deals.len());
    for mut d in deals {
        if d.quantity == 0 {
            continue;
        }
        let mut keep = d.quantity;
        for r in &d.results {
            let per = r.units / d.quantity as f64;
            if per <= 0.0 {
                continue;
            }
            let room = *left.entry(r.item_id).or_insert_with(|| {
                let cap = sold_per_day(r.item_id).filter(|s| s.is_finite() && *s > 0.0).map(|s| ((s * share).floor()).max(1.0)).unwrap_or(0.0);
                (cap - used.get(&r.item_id).copied().unwrap_or(0.0)).max(0.0)
            });
            keep = keep.min((room / per + 1e-9).floor().max(0.0) as u64);
        }
        if keep == 0 {
            continue;
        }
        if keep < d.quantity {
            let ratio = keep as f64 / d.quantity as f64;
            d.cost = ((d.cost as f64) * ratio).ceil() as Copper;
            for r in d.results.iter_mut() {
                r.units *= ratio;
            }
            d.quantity = keep;
            d.profit = d.expected.saturating_mul(keep as Copper) - d.cost;
            if d.profit <= 0 {
                continue;
            }
            d.roi = d.profit as f64 / d.cost.max(1) as f64;
        }
        for r in &d.results {
            if let Some(room) = left.get_mut(&r.item_id) {
                *room = (*room - r.units).max(0.0);
            }
        }
        out.push(d);
    }
    out
}

/// The units of each result the plan's crafts to disenchant will make: for
/// each product, its units times what one piece gives on average.
pub fn planned_results(book: &PriceBook, crafts: impl IntoIterator<Item = (ItemId, f64)>) -> HashMap<ItemId, f64> {
    let mut used: HashMap<ItemId, f64> = HashMap::new();
    for (product, units) in crafts {
        let Some(info) = book.item(product) else { continue };
        let Some((quality, gear, level)) = gear_of(info) else { continue };
        for (item, per) in units_per_item(yields(quality, gear, level)) {
            *used.entry(item).or_insert(0.0) += per * units;
        }
    }
    used
}

#[cfg(test)]
mod tests {
    use super::*;

    fn deal(item_id: ItemId, quantity: u64, per_item: f64, cost: Copper) -> DisenchantDeal {
        DisenchantDeal {
            item_id,
            name: format!("#{item_id}"),
            quality: Quality::Uncommon,
            item_level: 20,
            skill: 1,
            expected: 1_000,
            buy_unit: cost / quantity as Copper,
            max_unit: 800,
            quantity,
            cost,
            profit: 1_000 * quantity as Copper - cost,
            roi: 0.0,
            results: vec![DealResult { item_id: STRANGE_DUST, name: "Strange Dust".into(), units: per_item * quantity as f64, unit: 400, sold_per_day: 40.0 }],
            binding: STRANGE_DUST,
            evidence: String::new(),
            observed: None,
        }
    }

    #[test]
    fn deals_and_crafts_share_the_same_dust() {
        // 40 dust a day at a 25 % share: 10 units for everyone.
        let sold = |id: ItemId| (id == STRANGE_DUST).then_some(40.0);
        let first = deal(1, 4, 2.0, 2_400);
        let second = deal(2, 4, 2.0, 2_400);
        let kept = share_results(vec![first.clone(), second.clone()], &HashMap::new(), sold, 0.25);
        assert_eq!(kept.iter().map(|d| d.quantity).collect::<Vec<_>>(), vec![4, 1], "the second deal gets what the first leaves: 2 dust, one piece");
        assert_eq!(kept[1].cost, 600, "its cost pro rata");
        assert!((kept[1].results[0].units - 2.0).abs() < 1e-9);
        // Crafts to disenchant already make 9 of the 10: one deal is left with nothing.
        let used = HashMap::from([(STRANGE_DUST, 9.0)]);
        let kept = share_results(vec![first, second], &used, sold, 0.25);
        assert!(kept.is_empty(), "no room left: {kept:?}");
    }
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
        let mut wand = sword.clone();
        wand.id = 11288;
        wand.equip_slot = Some("INVTYPE_RANGEDRIGHT".into());
        assert_eq!(gear_of(&wand), None, "the Greater Magic Wand: green gear the game never lets be disenchanted");
        // The game client's own word, read by the addon, wins over the list.
        let mut said = sword.clone();
        said.disenchantable = Some(false);
        assert_eq!(gear_of(&said), None, "the client's tooltip says it cannot be disenchanted");
        wand.disenchantable = Some(true);
        assert_eq!(gear_of(&wand).map(|g| g.1), Some(Gear::Weapon), "a later client says it can be");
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
        let prices = [YieldPrice { ask: Some(100), merchant: None, ..Default::default() }, YieldPrice { ask: Some(400), merchant: None, ..Default::default() }, YieldPrice { ask: Some(600), merchant: None, ..Default::default() }];
        let v = disenchant_value(&priced(Some(600), Some(400)), rules, &prices);
        assert_eq!(v.expected, Some(499));
        assert_eq!((v.auction, v.merchant), (Some(570), Some(400)));
        assert_eq!(v.best, Choice::Auction);
        let v = disenchant_value(&priced(Some(500), Some(400)), rules, &prices);
        assert_eq!(v.best, Choice::Disenchant, "475 at auction, 400 from a merchant, 499 disenchanted");
        // A result a merchant pays more for than the house nets.
        let p = [YieldPrice { ask: Some(100), merchant: Some(97), ..Default::default() }, prices[1], prices[2]];
        assert_eq!(disenchant_value(&priced(Some(500), None), rules, &p).yields[0].unit, Some(97));
    }

    #[test]
    fn a_missing_price_or_a_tie_is_said_never_guessed() {
        let rules = yields(Quality::Rare, Gear::Armor, 30);
        let shard = [YieldPrice { ask: Some(1000), merchant: None, ..Default::default() }];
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
    fn an_essence_is_worth_the_better_of_selling_it_as_it_is_and_converted() {
        // A lesser at 1s 50c, a greater at 3s 60c (each net): three lesser fetch more.
        assert_eq!(essence_value(Some(150), Some(360), false), Some(150));
        assert_eq!(essence_value(Some(360), Some(150), true), Some(450), "a greater split into three lesser");
        // A greater at 6s: a third of it is 2s, more than the lesser's own.
        assert_eq!(essence_value(Some(150), Some(600), false), Some(200));
        assert_eq!(essence_value(Some(100), Some(301), false), Some(100), "a third rounded down");
        // Missing prices: its own, or unknown (never guessed).
        assert_eq!(essence_value(Some(150), None, false), Some(150));
        assert_eq!(essence_value(None, Some(600), false), None);
    }

    #[test]
    fn buying_essences_by_way_of_the_other_one_when_it_costs_less() {
        assert_eq!(essence_units(6, false), (2, 0));
        assert_eq!(essence_units(5, false), (2, 1));
        assert_eq!(essence_units(1, false), (1, 2));
        assert_eq!(essence_units(3, true), (9, 0));
        // 6 Lesser at 1g 50s (9g), or 2 Greater at 3g 60s (7g 20s).
        assert_eq!(essence_buy(6, false, Some(90_000), Some(72_000), Some(14_250)), Some((2, 0, 72_000)));
        // 5 Lesser: 2 Greater, one left over at no more than it cost (1g 20s).
        assert_eq!(essence_buy(5, false, Some(75_000), Some(72_000), Some(14_250)), Some((2, 1, 60_000)));
        // Left over worth less than it cost: at what it nets sold.
        assert_eq!(essence_buy(5, false, Some(75_000), Some(72_000), Some(9_000)), Some((2, 1, 63_000)));
        // One Lesser: a Greater for 3g 60s, two left over at 1g 20s each, counts 1g 20s.
        assert_eq!(essence_buy(1, false, Some(15_000), Some(36_000), Some(14_250)), Some((1, 2, 12_000)));
        // Nothing left over counted without a price: the gold alone, more than buying one.
        assert_eq!(essence_buy(1, false, Some(15_000), Some(36_000), None), None);
        // Not cheaper, or as dear: as they are.
        assert_eq!(essence_buy(6, false, Some(72_000), Some(72_000), Some(14_250)), None);
        // 3 Greater at 4g (12g), or 9 Lesser at 1g 20s (10g 80s).
        assert_eq!(essence_buy(3, true, Some(120_000), Some(108_000), Some(12_000)), Some((9, 0, 108_000)));
        // Fewer on sale as they are: the other one whenever it is there.
        assert_eq!(essence_buy(3, true, None, Some(108_000), None), Some((9, 0, 108_000)));
        // The other one not on sale in that quantity: nothing converted.
        assert_eq!(essence_buy(3, true, Some(120_000), None, None), None);
        assert_eq!(essence_buy(0, true, Some(120_000), Some(1), None), None);
        let b = EssenceBuy { way: Conversion::Split, item_id: GREATER_ETERNAL, units: 2, wanted: 6, extra: 0, cost: 72_000, worth: 72_000, direct: Some(90_000) };
        assert_eq!(essence_each(&b), (12_000, Some(15_000)));
        let j = EssenceBuy { way: Conversion::Join, item_id: LESSER_ETERNAL, units: 9, wanted: 3, extra: 0, cost: 96_001, worth: 96_001, direct: None };
        assert_eq!(essence_each(&j), (32_001, None), "rounded up");
    }

    /// Lesser and Greater Eternal Essence on sale: `lesser` and `greater`
    /// as price levels (price, units).
    fn essence_book(lesser: &[(Copper, u64)], greater: &[(Copper, u64)]) -> PriceBook {
        use crate::auctions::PriceLevel;
        let q = |item: ItemId, levels: &[(Copper, u64)]| {
            let mut q = quote(item, levels[0].0, levels[0].0, levels.iter().map(|l| l.1).sum(), Some(50.0));
            q.depth = levels.iter().map(|(price, quantity)| PriceLevel { price: *price, quantity: *quantity }).collect();
            q
        };
        let mut quotes = Vec::new();
        if !lesser.is_empty() {
            quotes.push(q(LESSER_ETERNAL, lesser));
        }
        if !greater.is_empty() {
            quotes.push(q(GREATER_ETERNAL, greater));
        }
        let s = MarketSnapshot { market: MarketKey::new(Region::Eu, "normal", House::Alliance), source: SourceKind::Demo, taken_at: 1_000, quotes };
        PriceBook::new(&s, &[ItemInfo::named(LESSER_ETERNAL, "Lesser Eternal Essence"), ItemInfo::named(GREATER_ETERNAL, "Greater Eternal Essence")], FeeSchedule::FACTION)
    }

    #[test]
    fn essences_held_are_sold_converted_when_that_nets_more() {
        // A Lesser nets 1g, a Greater 3g 50s.
        let net = |item: ItemId, n: u64| match item {
            LESSER_ETERNAL => Some(10_000 * n as Copper),
            GREATER_ETERNAL => Some(35_000 * n as Copper),
            _ => None,
        };
        // Seven Lesser: two Greater (7g) and one Lesser (1g), against 7g.
        assert_eq!(essence_sale(LESSER_ETERNAL, 7, net), Some(EssenceSale { way: Conversion::Join, item_id: GREATER_ETERNAL, made: 2, net: 80_000, gain: 10_000 }));
        assert_eq!(essence_sale(LESSER_ETERNAL, 2, net), None, "fewer than three: nothing to combine");
        assert_eq!(essence_sale(GREATER_ETERNAL, 2, net), None, "three Lesser fetch less than a Greater");
        let cheap = |item: ItemId, n: u64| match item {
            LESSER_ETERNAL => Some(15_000 * n as Copper),
            GREATER_ETERNAL => Some(36_000 * n as Copper),
            _ => None,
        };
        assert_eq!(essence_sale(GREATER_ETERNAL, 2, cheap).map(|s| (s.way, s.made, s.gain)), Some((Conversion::Split, 6, 18_000)));
        assert_eq!(essence_sale(GREATER_ETERNAL, 2, |item, n| (item == GREATER_ETERNAL).then_some(36_000 * n as Copper)), None, "no price for the Lesser");
        assert_eq!(essence_sale(STRANGE_DUST, 9, cheap), None);
    }

    #[test]
    fn the_house_offers_the_other_essence_only_when_it_is_on_sale() {
        let book = essence_book(&[(15_000, 40)], &[(36_000, 2), (40_000, 5)]);
        let own = book.acquire(LESSER_ETERNAL, 6).map(|a| a.total);
        let b = essence_buy_here(&book, LESSER_ETERNAL, 6, own).unwrap();
        assert_eq!((b.way, b.item_id, b.units, b.extra, b.cost, b.worth, b.direct), (Conversion::Split, GREATER_ETERNAL, 2, 0, 72_000, 72_000, Some(90_000)));
        // Nine: the third Greater is dearer (4g), still less than 13g 50s.
        let b = essence_buy_here(&book, LESSER_ETERNAL, 9, book.acquire(LESSER_ETERNAL, 9).map(|a| a.total)).unwrap();
        assert_eq!((b.units, b.cost), (3, 112_000));
        // More Greater than are on sale: none.
        assert!(essence_buy_here(&book, LESSER_ETERNAL, 30, book.acquire(LESSER_ETERNAL, 30).map(|a| a.total)).is_none());
        // Combining: 2 Greater at 3g 60s against 6 Lesser at 1g 50s; dearer.
        assert!(essence_buy_here(&book, GREATER_ETERNAL, 2, book.acquire(GREATER_ETERNAL, 2).map(|a| a.total)).is_none());
        let cheap = essence_book(&[(1_000, 40)], &[(36_000, 2)]);
        let b = essence_buy_here(&cheap, GREATER_ETERNAL, 2, cheap.acquire(GREATER_ETERNAL, 2).map(|a| a.total)).unwrap();
        assert_eq!((b.way, b.item_id, b.units, b.cost), (Conversion::Join, LESSER_ETERNAL, 6, 6_000));
        // No Greater on sale, or no price for the Lesser: as today.
        let none = essence_book(&[(15_000, 40)], &[]);
        assert!(essence_buy_here(&none, LESSER_ETERNAL, 6, Some(90_000)).is_none());
        let unpriced = essence_book(&[], &[(36_000, 2)]);
        assert!(essence_buy_here(&unpriced, LESSER_ETERNAL, 6, None).is_none(), "a conversion needs the prices of both");
        assert!(essence_buy_here(&book, STRANGE_DUST, 6, Some(1)).is_none());
    }

    #[test]
    fn a_disenchant_counts_an_essence_at_the_better_of_selling_it_as_it_is_and_converted() {
        // A green weapon of 15: 80 % 1-2 Lesser Magic. The Lesser at 10s
        // (9s 50c net), the Greater at 45s (42s 75c net): a third of it is
        // 14s 25c, so each Lesser counts 14s 25c (the B2 review's case).
        let rules = yields(Quality::Uncommon, Gear::Weapon, 15);
        let dust = YieldPrice { ask: Some(100), ..Default::default() };
        let as_is = [dust, YieldPrice { ask: Some(1_000), ..Default::default() }];
        let converted = [dust, YieldPrice { ask: Some(1_000), other_ask: Some(4_500), ..Default::default() }];
        let item = priced(Some(500), Some(100));
        assert_eq!(disenchant_value(&item, rules, &as_is).yields[1].unit, Some(950));
        let v = disenchant_value(&item, rules, &converted);
        assert_eq!(v.yields[1].unit, Some(1_425));
        // 0.2 × 1.5 × 95 + 0.8 × 1.5 × 1425 = 28.5 + 1710.
        assert_eq!(v.expected, Some(1_739));
        // At the house: the item page and the deals count it the same way.
        let book = essence_book(&[(1_000, 10)], &[(4_500, 10)]);
        assert_eq!(raw_unit_here(&book, LESSER_ETERNAL), Some(950));
        assert_eq!(unit_here(&book, LESSER_ETERNAL), Some(1_425));
        assert_eq!(unit_here(&book, GREATER_ETERNAL), Some(4_275), "three Lesser fetch less");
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
        assert_eq!(results_cap_by(&units_per_item(helm), sold([Some(120.0), Some(30.0), Some(4.0)]), 0.25).map(|x| x.1), Some(SOUL_DUST));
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
    fn a_band_is_keyed_as_the_addon_keys_it() {
        assert_eq!(band(Quality::Uncommon, Gear::Armor, 33).as_deref(), Some("2:armor:35"));
        assert_eq!(band(Quality::Uncommon, Gear::Weapon, 70).as_deref(), Some("2:weapon:top"));
        assert_eq!(band(Quality::Rare, Gear::Weapon, 23).as_deref(), Some("3:any:25"));
        assert_eq!(band(Quality::Rare, Gear::Armor, 63).as_deref(), Some("3:any:top"));
        assert_eq!(band(Quality::Epic, Gear::Weapon, 78).as_deref(), Some("4:weapon:80"));
        assert_eq!(band(Quality::Epic, Gear::Armor, 78).as_deref(), Some("4:any:top"));
        assert_eq!(band(Quality::Common, Gear::Armor, 33), None);
        assert_eq!(band(Quality::Uncommon, Gear::Armor, 0), None);
    }

    #[test]
    fn the_players_own_disenchants_count_from_the_first() {
        let seen = ObservedBand { n: 20, results: vec![(SOUL_DUST, 70), (LESSER_MYSTIC, 6)] };
        let unit = |id: ItemId| match id {
            SOUL_DUST => Some(2_000),
            LESSER_MYSTIC => Some(10_500),
            _ => None,
        };
        assert_eq!(observed_value(&seen, unit), Some(10_150));
        // Beside the rules' 60: a quarter of the way at twenty.
        assert_eq!(expected_with_observed(Some(9_400), Some(10_150), 20, false), (Some(9_588), Some(20)));
        assert_eq!(expected_with_observed(Some(9_400), Some(10_150), 1, false), (Some(9_412), Some(1)));
        assert_eq!(expected_with_observed(Some(9_400), Some(10_150), 0, false), (Some(9_400), None));
        assert_eq!(expected_with_observed(Some(9_400), None, 40, false), (Some(9_400), None), "a result without a price");
        // Rules contradicted: the lower of the two, his alone from twenty.
        assert_eq!(expected_with_observed(Some(9_400), Some(10_150), 19, true), (Some(9_400), Some(19)));
        assert_eq!(expected_with_observed(Some(9_400), Some(4_000), 1, true), (Some(4_000), Some(1)));
        assert_eq!(expected_with_observed(Some(9_400), Some(10_150), 20, true), (Some(10_150), Some(20)));
        assert_eq!(expected_with_observed(Some(9_400), None, 40, true), (None, None));
        // No estimate: his alone from twenty.
        assert_eq!(expected_with_observed(None, Some(10_150), 19, false), (None, None));
        assert_eq!(expected_with_observed(None, Some(10_150), 20, false), (Some(10_150), Some(20)));
        let with_shard = ObservedBand { n: 20, results: vec![(SOUL_DUST, 70), (SMALL_GLOWING, 1)] };
        assert_eq!(observed_value(&with_shard, unit), None);
        assert_eq!(observed_value(&ObservedBand::default(), unit), None);
    }

    #[test]
    fn results_the_rules_hardly_allow_contradict_them() {
        let band = |n: u32, results: &[(ItemId, u64)]| ObservedBand { n, results: results.to_vec() };
        // A green weapon gives its essence three times in four: dust alone
        // three times is chance (1 in 64), four is not (1 in 256).
        let sword = yields(Quality::Uncommon, Gear::Weapon, 28);
        assert!(!contradicted(sword, &band(3, &[(SOUL_DUST, 5)])));
        assert!(contradicted(sword, &band(4, &[(SOUL_DUST, 6)])));
        assert!(contradicted(sword, &band(1, &[(STRANGE_DUST, 3)])), "a material the band does not list");
        assert!(!contradicted(sword, &band(1, &[(118, 1)])), "no material");
        assert!(!contradicted(sword, &ObservedBand::default()));
        assert!(!contradicted(&[], &band(9, &[(SOUL_DUST, 9)])));
        // As the rules have it, however many: never.
        assert!(!contradicted(sword, &band(4_000, &[(GREATER_ASTRAL, 4_500), (SOUL_DUST, 1_200), (LARGE_GLIMMERING, 200)])));
        // Two essences from one or from two disenchants: counted as two.
        assert!(!contradicted(sword, &band(4, &[(GREATER_ASTRAL, 2), (SOUL_DUST, 2)])));
        // A certain result that did not come: at once. The crystal of the
        // epic weapons, listed twice, is one result.
        assert!(contradicted(yields(Quality::Rare, Gear::Armor, 33), &band(2, &[(SMALL_GLOWING, 1)])));
        assert!(!contradicted(yields(Quality::Epic, Gear::Weapon, 78), &band(3, &[(NEXUS_CRYSTAL, 4)])));
    }

    #[test]
    fn contradicted_rules_no_longer_set_the_deals() {
        // Blue helms that gave dust in place of the shard.
        let (book, helm) = deal_book(Some(20.0), true);
        let estimate = disenchant_in(&book, &helm).unwrap().0.expected.unwrap();
        let odd: HashMap<String, ObservedBand> = [("3:any:35".to_string(), ObservedBand { n: 2, results: vec![(SOUL_DUST, 4)] })].into_iter().collect();
        let c = counted_in(&book, &helm, &odd).unwrap();
        assert_eq!((c.value.expected, c.expected, c.dropped), (Some(estimate), None, true), "the dust has no price here: nothing is known");
        assert_eq!(c.value.best, Choice::Unknown);
        assert_eq!(c.per_item, vec![(SOUL_DUST, 2.0)]);
        assert!(disenchant_deals_with(&book, &deal_params(1_000_000), 1_000, 2 * crate::DAY, &odd).is_empty());
        assert!(offer(&book, &helm, &odd, 0.25).is_none());
    }

    #[test]
    fn the_deals_and_the_offer_count_the_players_own() {
        let (book, helm) = deal_book(Some(20.0), true);
        let estimate = disenchant_in(&book, &helm).unwrap().0.expected.unwrap();
        // 24 shards from 20 disenchants of the blue helms of 31-35: a fifth
        // more each, beside the rules' 60 a twentieth more.
        let lucky: HashMap<String, ObservedBand> = [("3:any:35".to_string(), ObservedBand { n: 20, results: vec![(SMALL_GLOWING, 24)] })].into_iter().collect();
        let c = counted_in(&book, &helm, &lucky).unwrap();
        let counted = c.expected;
        assert_eq!((counted, c.own, c.dropped), (Some((estimate as f64 * 1.05).round() as Copper), Some(20), false));
        let d = &disenchant_deals_with(&book, &deal_params(1_000_000), 1_000, 2 * crate::DAY, &lucky)[0];
        assert_eq!((d.expected, d.observed), (counted.unwrap(), Some(20)));
        assert_eq!(disenchant_deals(&book, &deal_params(1_000_000), 1_000, 2 * crate::DAY)[0].observed, None);
        // The craft's offer: the same value, the results' cap at the share.
        let o = offer(&book, &helm, &lucky, 0.25).unwrap();
        assert_eq!((o.unit, o.cap, o.observed, o.skill, o.by), (counted.unwrap(), 5, Some(20), 75, None));
        let o = offer(&book, &helm, &HashMap::new(), 0.25).unwrap();
        assert_eq!((o.unit, o.observed), (estimate, None));
        // A result whose sales are unknown: no offer.
        let (unsold, helm) = deal_book(None, true);
        assert!(offer(&unsold, &helm, &HashMap::new(), 0.25).is_none());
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
