//! The world catalogue's arithmetic: what a merchant, a creature or a node
//! of World of Warcraft: Forever gives, from the counts players recorded
//! (Efficient Games' EG Link data set, merged across the game's builds by
//! the engine).
//!
//! * [`drop_chance`]: an item's chance a kill (or an opening), and whether
//!   the counts are enough to say it as a percentage;
//! * [`farm_value`]: what one kill (or opening) of a source is worth at a
//!   house, with the market's cap on what it absorbs a day;
//! * [`shrunk_worth`]: what a kill is shown as worth, its own counts
//!   weighed with its level's average;
//! * [`level_fits`]: the creatures a character can farm; [`order_spots`]:
//!   the order they are listed in;
//! * [`node_skill`] and [`skinning_skill`]: the gathering skill a node or a
//!   corpse needs, by the game's own rules;
//! * [`densest_spot`]: where a source's positions are thickest.
//!
//! The rules shared with the addon are `fixtures/parity.lua`'s
//! `world_chance`, `farm_value`, `farm_worth` and `farm_order`. A value is
//! per kill; an hour is the player's own measured pace ([`crate::session`]),
//! or arithmetic at [`TYPICAL_KILLS`] an hour, said as such with a range.

use serde::{Deserialize, Serialize};

use std::collections::HashMap;

use crate::crafting::{craft_value, Outlet, ProductPrice};
use crate::money::Copper;
use crate::ItemId;

/// Corpses looked at solo below which the share of corpses with loot is not
/// used (the data set's own threshold for its `chance`).
pub const MIN_LOOKED: u64 = 10;
/// The normal quantile of a two-sided 90 % interval.
pub const Z_90: f64 = 1.645;
/// Levels under the character a creature may be and still be listed: it
/// gives no experience, but its loot sells all the same, and it dies
/// sooner.
pub const LEVELS_BELOW: u32 = 15;
/// Levels above the character a creature may be and still be fought
/// safely (above, it is red).
pub const LEVELS_ABOVE: u32 = 2;
/// Loot windows a source needs to be ranked among the places to farm (the
/// data set's own threshold for the share of corpses with loot).
pub const MIN_FARM_WINDOWS: u64 = 10;
/// The windows of its level's average a kill's own worth is weighed with
/// ([`shrunk_worth`]).
pub const PRIOR_WINDOWS: f64 = 30.0;
/// Spots within this of the best of them are of like value: the lower
/// level first ([`order_spots`]).
pub const LIKE_VALUE: f64 = 0.1;
/// The kills, openings and casts an hour the arithmetic is said at where
/// nobody's pace is known, and its range (World.lua `W.TYPICAL`).
pub const TYPICAL_KILLS: f64 = 60.0;
pub const TYPICAL_OPENINGS: f64 = 30.0;
pub const TYPICAL_CASTS: f64 = 90.0;
pub const TYPICAL_LOW: f64 = 2.0 / 3.0;
pub const TYPICAL_HIGH: f64 = 1.5;
/// How much a gold an hour counts in the order by where it comes from:
/// measured on that spot, at the player's pace elsewhere, arithmetic
/// (World.lua `W.SURE`).
pub const SURE_HERE: f64 = 1.0;
pub const SURE_YOURS: f64 = 0.8;
pub const SURE_TYPICAL: f64 = 2.0 / 3.0;

/// The share of corpses with loot: (looked − empty) / looked over the
/// corpses looked at solo (deaths less those the game said nothing of),
/// only with [`MIN_LOOKED`] of them or more; else 1 (and for nodes, chests,
/// fishing and containers, which have no corpses).
pub fn looted_share(looked: u64, empty: u64) -> f64 {
    if looked < MIN_LOOKED {
        return 1.0;
    }
    looked.saturating_sub(empty) as f64 / looked as f64
}

/// An item's chance from a source (`fixtures/parity.lua`'s `world_chance`).
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct DropChance {
    /// Expected slots of the item a kill (or opening): `looted` × drops /
    /// windows.
    pub chance: f64,
    /// Whether the counts are enough to say it as a percentage.
    pub shown: bool,
    pub drops: u64,
    pub windows: u64,
}

/// Whether `drops` in `windows` say a chance precisely enough to show it as
/// a percentage: the Wilson 90 % interval of p = min(drops, windows) /
/// windows narrower than half of p.
pub fn chance_is_precise(drops: u64, windows: u64) -> bool {
    if windows == 0 || drops == 0 {
        return false;
    }
    let n = windows as f64;
    let p = drops.min(windows) as f64 / n;
    let z2 = Z_90 * Z_90;
    let half = Z_90 * (p * (1.0 - p) / n + z2 / (4.0 * n * n)).sqrt() / (1.0 + z2 / n);
    4.0 * half < p
}

/// An item's chance from a source seen in `windows` loot windows, the item
/// in `drops` of them; `looked` and `empty` the corpses looked at solo and
/// those empty (0 for a node).
pub fn drop_chance(drops: u64, windows: u64, looked: u64, empty: u64) -> DropChance {
    let chance = if windows == 0 { 0.0 } else { looted_share(looked, empty) * drops as f64 / windows as f64 };
    DropChance { chance, shown: chance_is_precise(drops, windows), drops, windows }
}

/// A chance as a whole percentage (at most 100; "<1%" under half a percent).
pub fn percent_text(chance: f64) -> String {
    let p = ((chance * 100.0 + 0.5).floor()).clamp(0.0, 100.0) as i64;
    if p == 0 {
        "<1%".into()
    } else {
        format!("{p}%")
    }
}

/// The chance as the player reads it: the percentage when the counts allow
/// it, else the counts themselves («visto cadere 2 volte su 5»).
pub fn chance_text(lang: &str, c: &DropChance) -> String {
    if c.shown {
        return percent_text(c.chance);
    }
    let (n, m) = (c.drops, c.windows);
    match (lang == "it", n == 1) {
        (true, true) => format!("visto cadere 1 volta su {m}"),
        (true, false) => format!("visto cadere {n} volte su {m}"),
        (false, true) => format!("seen dropping once in {m}"),
        (false, false) => format!("seen dropping {n} times in {m}"),
    }
}

/// One item a source gives, as [`farm_value`] values it.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct FarmItem {
    pub item_id: ItemId,
    /// Units seen in all the source's windows (the windows it could drop
    /// in: a quest item's are the quest's).
    pub quantity: u64,
    /// Windows of the source this item's units are counted over.
    pub windows: u64,
    pub drops: u64,
    /// Today's price at auction, before the cut.
    pub ask: Option<Copper>,
    pub sold_per_day: Option<f64>,
    /// What a merchant pays for a unit.
    pub merchant: Option<Copper>,
    /// Deposits expected to be lost listing a unit.
    pub deposits_lost: Copper,
    /// Bound when picked up: a merchant's price only.
    pub bound: bool,
    /// A quest item: worth nothing.
    pub quest: bool,
}

/// A unit of a farmed item at the house's one valuation, and whether that
/// is the auction ([`crate::crafting::craft_value`]'s product side, a yield
/// of one): the price less the cut less the deposits expected to be lost,
/// not when the house is known to sell none nor for a bound item; a
/// merchant's price; the better (a merchant on a tie), never under 0; a
/// quest item 0. `None`: no price at all.
pub fn unit_value(item: &FarmItem, cut_bps: u32) -> (Option<Copper>, bool) {
    if item.quest {
        return (Some(0), false);
    }
    let product = ProductPrice {
        ask: if item.bound { None } else { item.ask },
        sold_per_day: item.sold_per_day,
        cut_bps,
        deposits_lost: item.deposits_lost,
        merchant: item.merchant,
        yield_: 1.0,
    };
    let v = craft_value(&product, &[]);
    let sells = item.sold_per_day.map_or(true, |s| !(s.is_finite() && s <= 0.0));
    match (v.revenue, v.outlet) {
        (Some(r), Some(Outlet::Auction)) if r > 0 => (Some(r), true),
        (Some(_), Some(Outlet::Auction)) => (Some(0), false),
        (Some(r), Some(_)) => (Some(r.max(0)), false),
        _ if item.bound || !sells => (Some(0), false),
        _ => (None, false),
    }
}

/// What one kill (or opening) of a source is worth
/// (`fixtures/parity.lua`'s `farm_value`).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct FarmValue {
    /// Each item's unit value (`None`: no price).
    pub values: Vec<Option<Copper>>,
    /// Each item's expected units a kill.
    pub units: Vec<f64>,
    /// Items and coins, a kill, while the market takes every unit.
    pub per_kill: Copper,
    /// Coins a kill (part of `per_kill`).
    pub coins: Copper,
    /// Kills a day before the first item valued at auction is past the
    /// player's share of its sales (`None`: no such item).
    pub cap_kills: Option<u64>,
    /// A kill's worth once every capped item is past its cap (those at a
    /// merchant's price, or nothing).
    pub after_cap: Option<Copper>,
    /// Items with no price (not counted).
    pub unpriced: u32,
    /// The part of `per_kill` from items whose chance is too rough to show
    /// as a percentage (see [`chance_is_precise`]).
    pub rough: Copper,
}

/// Values one kill of a source seen in `windows` loot windows (`looked`,
/// `empty`: its corpses, as [`looted_share`] takes them) that gave
/// `copper` a window on average (coins / windows × copper /
/// copperWindows of the data), its items `items`, at a house with a cut of
/// `cut_bps`, the player taking `max_share` of an item's sales a day
/// ([`crate::merchant::share_cap`]).
pub fn farm_value(windows: u64, looked: u64, empty: u64, copper: f64, items: &[FarmItem], cut_bps: u32, max_share: f64) -> FarmValue {
    let share = looted_share(looked, empty);
    let (mut per, mut after, mut rough) = (0.0f64, 0.0f64, 0.0f64);
    let mut cap: Option<f64> = None;
    let mut values = Vec::with_capacity(items.len());
    let mut units = Vec::with_capacity(items.len());
    let mut unpriced = 0u32;
    for it in items {
        let w = if it.windows > 0 { it.windows } else { windows };
        let u = if w == 0 { 0.0 } else { share * it.quantity as f64 / w as f64 };
        units.push(u);
        let (v, at_auction) = unit_value(it, cut_bps);
        values.push(v);
        let Some(v) = v else {
            unpriced += 1;
            continue;
        };
        let worth = u * v as f64;
        per += worth;
        if !chance_is_precise(it.drops, w) {
            rough += worth;
        }
        match it.sold_per_day.filter(|_| at_auction && u > 0.0).and_then(|s| crate::merchant::share_cap(Some(s), max_share)) {
            Some(units_a_day) => {
                let k = units_a_day as f64 / u;
                cap = Some(cap.map_or(k, |c: f64| c.min(k)));
                after += u * it.merchant.filter(|m| *m > 0).unwrap_or(0) as f64;
            }
            None => after += worth,
        }
    }
    let coins = share * if copper.is_finite() && copper > 0.0 { copper } else { 0.0 };
    per += coins;
    after += coins;
    let round = |x: f64| (x + 0.5).floor() as Copper;
    FarmValue {
        values,
        units,
        per_kill: round(per),
        coins: round(coins),
        cap_kills: cap.map(|k| (k + 1e-9).floor() as u64),
        after_cap: cap.map(|_| round(after)),
        unpriced,
        rough: round(rough),
    }
}

/// A creature's band of levels, by its highest: 38 is 35 (35 to 39).
pub fn level_band(level: u32) -> u32 {
    level / 5 * 5
}

/// The average worth of a kill over `list` (own worth, windows), each by
/// its windows (World.lua `W.LevelAverage`); `None` without any.
pub fn level_average(list: &[(Copper, u64)]) -> Option<f64> {
    let windows: u64 = list.iter().map(|(_, n)| *n).sum();
    (windows > 0).then(|| list.iter().map(|(v, n)| *v as f64 * *n as f64).sum::<f64>() / windows as f64)
}

/// What a kill is shown as worth: its own worth over `windows` loot
/// windows, weighed with [`PRIOR_WINDOWS`] of the `average` of its level
/// ([`level_average`]), rounded; its own where there is none. A creature
/// seen ten times with one lucky drop does not come first (World.lua
/// `W.Shrink`; `fixtures/parity.lua`'s `farm_worth`).
pub fn shrunk_worth(own: Copper, windows: u64, average: Option<f64>) -> Copper {
    match average {
        Some(a) => ((windows as f64 * own as f64 + PRIOR_WINDOWS * a) / (windows as f64 + PRIOR_WINDOWS) + 0.5).floor() as Copper,
        None => own,
    }
}

/// The averages of a list of creatures, each `(highest level, own worth,
/// windows)`, by [`level_band`].
pub fn level_averages(rows: &[(u32, Copper, u64)]) -> std::collections::HashMap<u32, f64> {
    let mut bands: std::collections::HashMap<u32, Vec<(Copper, u64)>> = Default::default();
    for (level, own, windows) in rows {
        bands.entry(level_band(*level)).or_default().push((*own, *windows));
    }
    bands.into_iter().filter_map(|(b, list)| Some((b, level_average(&list)?))).collect()
}

impl FarmValue {
    /// The value as it is shown ([`shrunk_worth`]): past the market's share
    /// the same part of it is lost.
    pub fn weighed(mut self, windows: u64, average: Option<f64>) -> FarmValue {
        let own = self.per_kill;
        self.per_kill = shrunk_worth(own, windows, average);
        if own > 0 {
            self.after_cap = self.after_cap.map(|a| (a as f64 * self.per_kill as f64 / own as f64 + 0.5).floor() as Copper);
        }
        self
    }
}

/// The order of spots, each `(rate, level, key)` (no level: a node, a
/// fishing spot): the best rate first; among those within [`LIKE_VALUE`]
/// of the best of them the lower level first, one without a level as of
/// the character's `level`. The indices (World.lua `W.Order`;
/// `fixtures/parity.lua`'s `farm_order`).
pub fn order_spots(rows: &[(f64, Option<u32>, &str)], level: u32) -> Vec<usize> {
    let mut by: Vec<usize> = (0..rows.len()).collect();
    by.sort_by(|a, b| rows[*b].0.total_cmp(&rows[*a].0).then(rows[*a].2.cmp(rows[*b].2)));
    let mut out = Vec::with_capacity(by.len());
    let mut i = 0;
    while i < by.len() {
        let least = rows[by[i]].0 * (1.0 - LIKE_VALUE);
        let end = i + 1 + by[i + 1..].iter().take_while(|r| rows[**r].0 >= least).count();
        let mut run = by[i..end].to_vec();
        run.sort_by_key(|r| rows[*r].1.unwrap_or(level));
        out.extend(run);
        i = end;
    }
    out
}

/// Whether a creature whose levels go up to `max_level` is one a character
/// of `level` farms: at most [`LEVELS_ABOVE`] above it (red beyond) and no
/// more than [`LEVELS_BELOW`] under it.
pub fn level_fits(level: u32, max_level: u32) -> bool {
    max_level <= level + LEVELS_ABOVE && max_level + LEVELS_BELOW >= level
}

/// The lowest level a zone is for: the game's own (`game`, the levels the
/// addon reads with `C_Map.GetMapLevels`) when it gives one, else the
/// lowest of `creature_mins`, the minimum levels of its creatures in the
/// catalogue (elites left out); `None`: neither. The addon's World.lua
/// `W.ZoneFloor` is the same rule (`fixtures/parity.lua`'s `zone_reach`).
pub fn zone_floor(game: Option<(u32, u32)>, creature_mins: &[u32]) -> Option<u32> {
    match game {
        Some((lo, _)) if lo > 0 => Some(lo),
        _ => creature_mins.iter().copied().filter(|l| *l > 0).min(),
    }
}

/// Whether a zone is within reach of a character of `level`: its lowest
/// level at most [`LEVELS_ABOVE`] over it, as for its creatures. A zone
/// whose levels are not known is.
pub fn zone_in_reach(level: u32, floor: Option<u32>) -> bool {
    floor.map_or(true, |f| f <= level + LEVELS_ABOVE)
}

/// The zones of Blackwater's three auction houses (Booty Bay, Gadgetzan,
/// Everlook), the same for every faction.
pub const BLACKWATER_LANDS: [u32; 3] = [1434, 1446, 1452];

/// Whether a character of `level` can go to one of Blackwater's houses:
/// one of the zones they stand in ([`BLACKWATER_LANDS`], their lowest
/// levels in `floors`) is within its reach ([`zone_in_reach`]). When no
/// zone says its levels it can. The addon's World.lua `W.BlackwaterFor` is
/// the same rule (`fixtures/parity.lua`'s `blackwater`).
pub fn blackwater_in_reach(level: u32, floors: &[Option<u32>]) -> bool {
    floors.iter().flatten().min().map_or(true, |lowest| zone_in_reach(level, Some(*lowest)))
}

/// The zones that are one faction's own land: where the other has no town
/// and no flight master, and guards on the roads. The first lands and
/// capitals of each; Redridge, Duskwood and the Wetlands are the
/// Alliance's too, though their quests start higher. Every other zone is
/// for both (Stonetalon, Ashenvale, Hillsbrad…). By the game's map ids.
const ALLIANCE_LANDS: [u32; 12] = [1426, 1429, 1431, 1432, 1433, 1436, 1437, 1438, 1439, 1453, 1455, 1457];
const HORDE_LANDS: [u32; 8] = [1411, 1412, 1413, 1420, 1421, 1454, 1456, 1458];

/// Whether zone `map` is the other faction's land for a character of
/// `faction` ("Alliance" or "Horde", in any case; anything else: not
/// known, nothing is). Nobody is sent to farm there. The addon's World.lua
/// `W.TheirLand` is the same list (`fixtures/parity.lua`'s `zone_land`).
pub fn their_land(map: u32, faction: &str) -> bool {
    match faction.to_ascii_lowercase().as_str() {
        "alliance" => HORDE_LANDS.contains(&map),
        "horde" => ALLIANCE_LANDS.contains(&map),
        _ => false,
    }
}

/// The zones on a map of their own, joined to no other: the first land of a
/// race new to WoW Forever, where nobody else has a way to. (The addon reads
/// it from the world data, World.lua `open`.)
const LONE_LANDS: [u32; 1] = [2521];
const OLD_RACES: [&str; 8] = ["Human", "Dwarf", "NightElf", "Gnome", "Orc", "Scourge", "Tauren", "Troll"];

/// Whether a zone is a land joined to no other and `race` (the game's file
/// name) one that does not start there. A race not known here may: it is
/// left in.
pub fn out_of_the_way(race: Option<&str>, map: u32) -> bool {
    LONE_LANDS.contains(&map) && race.is_some_and(|r| OLD_RACES.iter().any(|o| o.eq_ignore_ascii_case(r)))
}

/// The gathering profession a loot spell is cast with (`herbalism`,
/// `mining`, `skinning`), by the game's spell ids of each rank.
pub fn gathering_of_spell(spell: u32) -> Option<&'static str> {
    Some(match spell {
        2366 | 2368 | 3570 | 11993 => "herbalism",
        2575 | 2576 | 3564 | 10248 => "mining",
        8613 | 8617 | 8618 | 10768 => "skinning",
        _ => return None,
    })
}

/// The skill a gathering profession starts with: the nodes a character
/// that takes it up can gather (the goal's lever counts no other).
pub const NEW_GATHERER_SKILL: u32 = 1;

/// The skill a herb or a vein needs, by its English name (the game's
/// requirements; a node this table does not know: `None`). The addon's
/// World.lua `W.NodeSkill` has the same table (`fixtures/parity.lua`'s
/// `node_skill`).
pub fn node_skill(name: &str) -> Option<u32> {
    const NODES: [(&str, u32); 47] = [
        ("Peacebloom", 1),
        ("Silverleaf", 1),
        ("Earthroot", 15),
        ("Mageroyal", 50),
        ("Briarthorn", 70),
        ("Stranglekelp", 85),
        ("Bruiseweed", 100),
        ("Wild Steelbloom", 115),
        ("Grave Moss", 120),
        ("Kingsblood", 125),
        ("Liferoot", 150),
        ("Fadeleaf", 160),
        ("Goldthorn", 170),
        ("Khadgar's Whisker", 185),
        ("Wintersbite", 195),
        ("Firebloom", 205),
        ("Purple Lotus", 210),
        ("Arthas' Tears", 220),
        ("Sungrass", 230),
        ("Blindweed", 235),
        ("Ghost Mushroom", 245),
        ("Gromsblood", 250),
        ("Golden Sansam", 260),
        ("Dreamfoil", 270),
        ("Mountain Silversage", 280),
        ("Plaguebloom", 285),
        ("Icecap", 290),
        ("Black Lotus", 300),
        ("Copper Vein", 1),
        ("Tin Vein", 65),
        ("Incendicite Mineral Vein", 65),
        ("Silver Vein", 75),
        ("Ooze Covered Silver Vein", 75),
        ("Lesser Bloodstone Deposit", 75),
        ("Iron Deposit", 125),
        ("Indurium Mineral Vein", 150),
        ("Gold Vein", 155),
        ("Ooze Covered Gold Vein", 155),
        ("Mithril Deposit", 175),
        ("Ooze Covered Mithril Deposit", 175),
        ("Truesilver Deposit", 230),
        ("Ooze Covered Truesilver Deposit", 230),
        ("Dark Iron Deposit", 230),
        ("Small Thorium Vein", 245),
        ("Ooze Covered Thorium Vein", 245),
        ("Rich Thorium Vein", 275),
        ("Ooze Covered Rich Thorium Vein", 275),
    ];
    NODES.iter().find(|(n, _)| n.eq_ignore_ascii_case(name.trim())).map(|(_, s)| *s)
}

/// The Skinning skill a corpse of a creature of `level` needs (the game's
/// rule: 1 up to level 10, then 10 a level to 100 at level 20, then five
/// times the level).
pub fn skinning_skill(level: u32) -> u32 {
    match level {
        0..=10 => 1,
        11..=20 => (level - 10) * 10,
        _ => level * 5,
    }
}

/// Where positions on one map are thickest: the position with the most
/// others within `radius` (map percentage points), and how many (itself
/// included); the first on a tie. `None` without positions.
pub fn densest_spot(points: &[(f64, f64)], radius: f64) -> Option<((f64, f64), usize)> {
    let r2 = radius * radius;
    let mut best: Option<((f64, f64), usize)> = None;
    for &(x, y) in points {
        let n = points.iter().filter(|(a, b)| (a - x).powi(2) + (b - y).powi(2) <= r2).count();
        if best.map_or(true, |(_, m)| n > m) {
            best = Some(((x, y), n));
        }
    }
    best
}

// ------------------------------------------------- the merged catalogue

/// A merchant of the catalogue, as the newest build that has it saw it.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct CatalogueMerchant {
    pub npc_id: u32,
    /// Its English name.
    pub name: String,
    /// `alliance` / `horde`: the side whose players opened it (`None`:
    /// either, or not said).
    pub side: Option<String>,
    pub map_id: Option<u32>,
    /// Where it stands, map percentages (0–100).
    pub x: Option<f64>,
    pub y: Option<f64>,
    pub repairs: bool,
    pub build: String,
}

/// One item a catalogue merchant sells for gold.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct CatalogueOffer {
    pub npc_id: u32,
    pub item_id: ItemId,
    /// The price of one purchase at each standing it was seen at (4
    /// Neutral … 8 Exalted).
    pub costs: Vec<(u8, Copper)>,
    /// Units a purchase gives.
    pub stack: u32,
    /// The most a limited stock holds; `None`: unlimited.
    pub stock: Option<u32>,
    /// The newest build that has this offer.
    pub build: String,
}

impl CatalogueOffer {
    /// The price at `standing` when seen there, else at Friendly, else at
    /// Neutral, else the lowest standing seen.
    pub fn price_at(&self, standing: Option<u8>) -> Option<(u8, Copper)> {
        let at = |s: u8| self.costs.iter().find(|(k, c)| *k == s && *c > 0).copied();
        standing.and_then(at).or_else(|| at(5)).or_else(|| at(4)).or_else(|| self.costs.iter().filter(|(_, c)| *c > 0).min_by_key(|(k, _)| *k).copied())
    }
}

/// A source of loot merged across builds and its `|quest`/`|group` keys:
/// a creature's corpse (`npc`), a creature skinned or mined (`npc` with a
/// spell), a node or chest (`object` with the spell that opens it), a
/// fishing spot (`fishing`, its id the map) or a container (`item`).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct CatalogueSource {
    /// `npc:30`, `npc:30|spell:8613`, `object:1617|spell:2366`,
    /// `fishing:1429`, `item:5523`.
    pub key: String,
    pub kind: String,
    pub id: u32,
    pub spell: Option<u32>,
    pub windows: u64,
    /// Corpses looked at solo (deaths less unknown) and those empty.
    pub looked: u64,
    pub empty: u64,
    /// Windows with money, the copper of solo windows and those windows.
    pub coins: u64,
    pub copper: u64,
    pub copper_windows: u64,
    pub level_min: Option<u32>,
    pub level_max: Option<u32>,
    /// Where it was looted: map, x, y (map percentages).
    pub positions: Vec<(u32, f64, f64)>,
    /// The newest build that has it.
    pub build: String,
}

impl CatalogueSource {
    /// The average copper a window ([`farm_value`]'s `copper`).
    pub fn copper_per_window(&self) -> f64 {
        if self.windows == 0 || self.copper_windows == 0 {
            return 0.0;
        }
        self.coins as f64 / self.windows as f64 * self.copper as f64 / self.copper_windows as f64
    }

    /// The map most of its positions are on, and the thickest spot there
    /// ([`densest_spot`], 3 points of radius) with how many positions.
    pub fn spot(&self) -> Option<(u32, f64, f64, usize)> {
        let mut by_map: std::collections::BTreeMap<u32, Vec<(f64, f64)>> = Default::default();
        for (m, x, y) in &self.positions {
            by_map.entry(*m).or_default().push((*x, *y));
        }
        let (map, points) = by_map.into_iter().max_by(|a, b| a.1.len().cmp(&b.1.len()).then(b.0.cmp(&a.0)))?;
        let ((x, y), n) = densest_spot(&points, 3.0)?;
        Some((map, x, y, n))
    }
}

/// One item of a source, its counts summed across builds.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct CatalogueDrop {
    pub source: String,
    pub item_id: ItemId,
    pub drops: u64,
    pub quantity: u64,
    /// The windows it could drop in (a quest item: the quest's).
    pub windows: u64,
    /// Drops only for a character on the quest that needs it.
    pub quest: bool,
}

/// A creature of the catalogue.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct CatalogueCreature {
    pub npc_id: u32,
    pub name: String,
    pub level_min: Option<u32>,
    pub level_max: Option<u32>,
    /// 0 normal, 1 elite, 2 rare elite, 3 world boss, 4 rare, 5 trivial,
    /// 6 minus (`None`: not said).
    pub classification: Option<u32>,
}

impl CatalogueCreature {
    /// An elite, a rare or a boss: left out of the places to farm.
    pub fn tough(&self) -> bool {
        matches!(self.classification, Some(1..=4))
    }
}

/// A trainer of the catalogue.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct CatalogueTrainer {
    pub npc_id: u32,
    pub name: String,
    pub side: Option<String>,
    pub map_id: Option<u32>,
    pub x: Option<f64>,
    pub y: Option<f64>,
    /// 0 a class trainer, 2 a profession trainer.
    pub kind: Option<u32>,
    pub build: String,
}

/// One spell a trainer teaches.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct CatalogueTraining {
    pub npc_id: u32,
    pub spell_id: u32,
    pub level: Option<u32>,
    pub skill: Option<u32>,
    /// At Friendly, else Neutral, else the lowest standing seen.
    pub cost: Option<Copper>,
}

/// What the trainers teach, by spell: the skill asked and the regular price
/// (who stands better with a trainer pays less). The store reads the same
/// from its tables (`world_lessons`).
pub fn lessons(trainings: &[CatalogueTraining]) -> HashMap<u32, crate::leveling::TrainerFact> {
    let mut out: HashMap<u32, crate::leveling::TrainerFact> = HashMap::new();
    for t in trainings {
        let Some(skill) = t.skill.filter(|s| *s > 0) else { continue };
        let e = out.entry(t.spell_id).or_insert(crate::leveling::TrainerFact { skill, cost: t.cost });
        *e = crate::leveling::TrainerFact { skill: e.skill.min(skill), cost: e.cost.max(t.cost) };
    }
    out
}

/// The whole merged catalogue, as the store keeps it.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct WorldCatalogue {
    pub merchants: Vec<CatalogueMerchant>,
    pub offers: Vec<CatalogueOffer>,
    pub sources: Vec<CatalogueSource>,
    pub drops: Vec<CatalogueDrop>,
    pub creatures: Vec<CatalogueCreature>,
    /// Objects' English names.
    pub objects: Vec<(u32, String)>,
    pub trainers: Vec<CatalogueTrainer>,
    pub trainings: Vec<CatalogueTraining>,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_new_races_first_land_is_for_that_race() {
        assert!(out_of_the_way(Some("HUMAN"), 2521) && out_of_the_way(Some("NightElf"), 2521));
        assert!(!out_of_the_way(Some("Human"), 1429), "a zone joined to others");
        assert!(!out_of_the_way(Some("a new race"), 2521) && !out_of_the_way(None, 2521), "it may start there");
    }

    #[test]
    fn a_chance_is_a_percentage_only_with_enough_windows() {
        assert!(chance_is_precise(3, 3) && !chance_is_precise(2, 2), "100 % from three in three, not two");
        assert!(!chance_is_precise(1, 30), "one in 30 says little");
        assert!(chance_is_precise(100, 5_000) && !chance_is_precise(40, 2_000));
        assert!(!chance_is_precise(0, 50) && !chance_is_precise(5, 0));
        let c = drop_chance(60, 100, 100, 20);
        assert!((c.chance - 0.48).abs() < 1e-12 && c.shown);
        assert_eq!(chance_text("it", &c), "48%");
        assert_eq!(chance_text("en", &drop_chance(1, 3, 0, 0)), "seen dropping once in 3");
        assert_eq!(chance_text("it", &drop_chance(6, 19, 0, 0)), "visto cadere 6 volte su 19");
        assert_eq!(percent_text(0.004), "<1%");
        assert_eq!(percent_text(1.2), "100%");
        assert_eq!(looted_share(9, 9), 1.0, "under 10 corpses the share is not used");
    }

    #[test]
    fn a_kill_is_worth_its_items_and_coins_with_the_market_cap() {
        let item = |quantity, ask: Option<Copper>, sold: Option<f64>, merchant: Option<Copper>, lost| FarmItem { quantity, ask, sold_per_day: sold, merchant, deposits_lost: lost, ..Default::default() };
        let items = vec![item(30, Some(100), Some(400.0), Some(13), 2), item(1, Some(50_000), Some(2.0), Some(1_500), 300), item(20, None, None, Some(40), 0), FarmItem { quantity: 10, quest: true, ..Default::default() }];
        let v = farm_value(40, 50, 10, 25.0, &items, 500, 0.1);
        assert_eq!(v.values, vec![Some(93), Some(47_200), Some(40), Some(0)]);
        assert_eq!((v.per_kill, v.cap_kills, v.after_cap, v.unpriced, v.coins), (1_036, Some(50), Some(74), 0, 20));
        assert!(v.rough > 900, "the green seen once is most of it: {}", v.rough);
        let none = farm_value(5, 0, 0, 100.0, &[], 500, 0.1);
        assert_eq!((none.per_kill, none.cap_kills, none.after_cap), (100, None, None));
    }

    #[test]
    fn few_windows_promise_little_and_like_spots_go_by_level() {
        assert_eq!(shrunk_worth(500, 10, Some(100.0)), 200);
        assert_eq!(shrunk_worth(500, 10, None), 500);
        assert_eq!(shrunk_worth(100, 300, Some(1_000.0)), 182, "many windows: mostly its own");
        assert_eq!((level_average(&[(100, 10), (200, 30)]), level_average(&[])), (Some(175.0), None));
        assert_eq!((level_band(38), level_band(4), level_band(60)), (35, 0, 60));
        let averages = level_averages(&[(38, 100, 10), (35, 200, 30), (41, 50, 10), (44, 9, 0)]);
        assert_eq!((averages.get(&35), averages.get(&40), averages.len()), (Some(&175.0), Some(&50.0), 2));
        let v = FarmValue { per_kill: 500, after_cap: Some(100), cap_kills: Some(20), ..Default::default() }.weighed(10, Some(100.0));
        assert_eq!((v.per_kill, v.after_cap, v.cap_kills), (200, Some(40), Some(20)), "the same part of it past the market's share");
        let rows = [(1_000.0, Some(39), "a"), (950.0, Some(36), "b"), (890.0, Some(30), "c"), (940.0, None, "d")];
        assert_eq!(order_spots(&rows, 38), vec![1, 3, 0, 2]);
        assert!(order_spots(&[], 38).is_empty());
    }

    #[test]
    fn levels_skills_and_spots() {
        assert!(level_fits(20, 22) && !level_fits(20, 23) && level_fits(20, 5) && !level_fits(20, 4));
        assert!(level_fits(1, 3) && !level_fits(1, 4));
        assert_eq!((skinning_skill(5), skinning_skill(15), skinning_skill(20), skinning_skill(60)), (1, 50, 100, 300));
        assert_eq!((node_skill("Mithril Deposit"), node_skill("peacebloom"), node_skill("Heavy Thorium Vein")), (Some(175), Some(1), None));
        assert_eq!((gathering_of_spell(2366), gathering_of_spell(10248), gathering_of_spell(8618), gathering_of_spell(3365)), (Some("herbalism"), Some("mining"), Some("skinning"), None));
        let spot = densest_spot(&[(10.0, 10.0), (50.0, 50.0), (51.0, 50.0), (50.0, 52.0), (90.0, 10.0)], 3.0).unwrap();
        assert_eq!(spot, ((50.0, 50.0), 3));
        assert!(densest_spot(&[], 3.0).is_none());
    }
}
