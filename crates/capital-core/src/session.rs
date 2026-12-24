//! Farming sessions the addon measured (Sessions.lua): the player's own
//! pace and what a session's loot was worth.
//!
//! * [`SourceKey`]: what the addon counted, by the keys it writes (a
//!   creature's corpse, a creature skinned, a node, a herb or a vein known
//!   by its main item, a fishing spot);
//! * [`pace`]: kills (or openings, or casts) an active hour, once
//!   [`MIN_PACE_SECS`] of active time back it, never otherwise;
//! * [`hour_worth`] and [`gold_per_hour`]: what that pace makes at a
//!   house's prices, each source valued by [`crate::world::farm_value`]
//!   with its market cap counted on one hour of farming a day (the kills
//!   of that hour past `cap_kills` are worth `after_cap`);
//! * [`loot_value`]: a session's loot at a house's one valuation
//!   ([`crate::world::unit_value`]), the units of an item valued at
//!   auction past the player's share of a day's sales at its merchant's
//!   price, and the coins;
//! * [`realised_ratio`]: what a session's loot was worth against what the
//!   catalogue expected of the same kills and openings, at the same prices.
//!
//! The rules shared with the addon are `fixtures/parity.lua`'s `farm_hour`.
//! A session's active time is the addon's: the gaps between its farming
//! events of [`GAP_SECS`] or less (time away from the keyboard left out),
//! plus the first event's share (their mean); a session ends after
//! [`END_SECS`] without an event, on a change of zone or at logout.

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};

use crate::merchant::share_cap;
use crate::money::Copper;
use crate::world::{unit_value, FarmItem};
use crate::{ItemId, Timestamp};

/// Seconds without a farming event that end a session.
pub const END_SECS: i64 = 600;
/// The longest gap between two events counted as active time.
pub const GAP_SECS: i64 = 180;
/// Active seconds a session needs to be kept.
pub const MIN_ACTIVE_SECS: i64 = 60;
/// Active seconds a pace needs before it is said (and gold an hour with
/// it): ten minutes.
pub const MIN_PACE_SECS: i64 = 600;
/// Sessions before what the loot made against the catalogue's
/// expectation is shown as evidence.
pub const MIN_EVIDENCE_SESSIONS: usize = 3;
/// Sessions the addon keeps (the oldest leave first).
pub const KEEP_SESSIONS: usize = 200;

/// What the addon counted, by the key it writes.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub enum SourceKey {
    /// `c<npc>`: a creature's corpse looted or a kill (`0`: the creature
    /// could not be told).
    Creature(u32),
    /// `s<npc>`: a creature skinned.
    Skinning(u32),
    /// `o<object>`: a node or chest whose object the client told.
    Object(u32),
    /// `h<item>` / `m<item>`: a herb or a vein the client did not name,
    /// by the item it gave most of.
    Herb(ItemId),
    Ore(ItemId),
    /// `f<map>`: a cast of the fishing line in a zone.
    Fishing(u32),
    /// `x0`: anything else opened (a chest, a container on the ground).
    Other,
}

impl SourceKey {
    pub fn parse(key: &str) -> Option<SourceKey> {
        let (kind, id) = key.split_at(key.char_indices().nth(1).map(|(i, _)| i)?);
        let id: u32 = id.parse().ok()?;
        Some(match kind {
            "c" => SourceKey::Creature(id),
            "s" => SourceKey::Skinning(id),
            "o" if id > 0 => SourceKey::Object(id),
            "h" if id > 0 => SourceKey::Herb(id),
            "m" if id > 0 => SourceKey::Ore(id),
            "f" if id > 0 => SourceKey::Fishing(id),
            "x" => SourceKey::Other,
            _ => return None,
        })
    }

    /// A kill (`kill`), an opening of a node or a skinning (`gathering`),
    /// a cast (`fishing`), or something else (`other`).
    pub fn kind(&self) -> &'static str {
        match self {
            SourceKey::Creature(_) => "kill",
            SourceKey::Skinning(_) | SourceKey::Object(_) | SourceKey::Herb(_) | SourceKey::Ore(_) => "gathering",
            SourceKey::Fishing(_) => "fishing",
            SourceKey::Other => "other",
        }
    }
}

/// One source of a session: how many times, the coins and the items it
/// gave.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct SessionSource {
    pub key: String,
    pub count: u64,
    pub coins: Copper,
    /// (item, units looted).
    pub items: Vec<(ItemId, u64)>,
}

/// A farming session of a character, as the addon measured it.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct FarmSession {
    pub character_id: String,
    pub started_at: Timestamp,
    /// The last farming event.
    pub ended_at: Timestamp,
    /// The zone (the game's uiMap of the zone).
    pub map_id: u32,
    pub active_secs: i64,
    pub kills: u64,
    pub coins: Copper,
    pub xp: i64,
    /// The repair paid during it or at the next merchant after it.
    pub repairs: Option<Copper>,
    pub sources: Vec<SessionSource>,
    /// The character's level when it began (`None`: not kept then).
    #[serde(default)]
    pub level: Option<u32>,
    /// Whether the character was in a group (`None`: not kept then).
    #[serde(default)]
    pub group: Option<bool>,
}

impl FarmSession {
    /// Everything looted, by item.
    pub fn items(&self) -> BTreeMap<ItemId, u64> {
        let mut out = BTreeMap::new();
        for s in &self.sources {
            for (item, units) in &s.items {
                *out.entry(*item).or_insert(0) += units;
            }
        }
        out
    }

    /// The source it had most of (the first by name on a tie): the spot it
    /// was farmed at (Sessions.lua `F.Main`).
    pub fn main_source(&self) -> Option<&SessionSource> {
        self.sources.iter().filter(|s| s.count > 0).max_by(|a, b| a.count.cmp(&b.count).then(b.key.cmp(&a.key)))
    }

    /// The times of a kind ([`SourceKey::kind`]).
    pub fn count_of(&self, kind: &str) -> u64 {
        self.sources.iter().filter(|s| SourceKey::parse(&s.key).is_some_and(|k| k.kind() == kind)).map(|s| s.count).sum()
    }
}

/// A source's running totals over all the sessions a character kept: how
/// many times, the active time of the sessions it was in and how many, the
/// coins and items.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct FarmTotal {
    pub character_id: String,
    pub key: String,
    pub count: u64,
    pub active_secs: i64,
    pub sessions: u32,
    pub coins: Copper,
    /// The last session it was in.
    pub seen_at: Timestamp,
    pub items: Vec<(ItemId, u64)>,
}

/// Kills (openings, casts) an active hour: `count` over `active_secs`,
/// only with [`MIN_PACE_SECS`] of active time or more.
pub fn pace(count: u64, active_secs: i64) -> Option<f64> {
    (active_secs >= MIN_PACE_SECS && count > 0).then_some(count as f64 * 3_600.0 / active_secs as f64)
}

/// The days after which a session weighs half in the pace on spots never
/// farmed ([`recency`]).
pub const PACE_HALF_DAYS: f64 = 7.0;

/// What a session ended at `ended_at` weighs in the pace on spots never
/// farmed: half after [`PACE_HALF_DAYS`], since the character has levelled
/// and has other gear. By whole days, so the figure holds within one
/// (Goal.lua `G.Recency`).
pub fn recency(ended_at: i64, now: i64) -> f64 {
    let days = (now.div_euclid(86_400) - ended_at.div_euclid(86_400)).max(0);
    0.5f64.powf(days as f64 / PACE_HALF_DAYS)
}

/// The levels between the character then and now that halve what a session
/// weighs in that pace ([`nearness`]).
pub const PACE_LEVELS: f64 = 5.0;

/// What a session of a character of level `was` weighs in the pace on spots
/// never farmed at `level`: half every [`PACE_LEVELS`] levels between them,
/// whole when its level was not kept (Goal.lua `G.Nearness`;
/// `fixtures/parity.lua`'s `farm_nearness`).
pub fn nearness(was: Option<u32>, level: u32) -> f64 {
    was.map_or(1.0, |w| 0.5f64.powf(w.abs_diff(level) as f64 / PACE_LEVELS))
}

/// What `pace` kills an hour make, a kill worth `per_kill` while the
/// market takes every unit and `after_cap` past `cap_kills` kills a day
/// ([`crate::world::FarmValue`]), the hour being the day's only farming
/// there. Not rounded.
pub fn hour_worth(pace: f64, per_kill: Copper, cap_kills: Option<u64>, after_cap: Option<Copper>) -> f64 {
    match (cap_kills, after_cap) {
        (Some(cap), Some(after)) if pace > cap as f64 => cap as f64 * per_kill as f64 + (pace - cap as f64) * after as f64,
        _ => pace * per_kill as f64,
    }
}

/// One source measured and valued: its count and the active time of the
/// sessions it was in, and its [`crate::world::FarmValue`].
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct PacedSource {
    pub count: u64,
    pub active_secs: i64,
    pub per_kill: Copper,
    pub cap_kills: Option<u64>,
    pub after_cap: Option<Copper>,
}

/// Gold an hour from the measured sources (pace × a kill's worth, plus
/// gathering an hour × an opening's worth): the sum of their
/// [`hour_worth`], rounded once (half up). A source without a [`pace`]
/// is left out; none measured: `None` (never a guessed rate).
pub fn gold_per_hour(sources: &[PacedSource]) -> Option<Copper> {
    let mut sum = 0.0;
    let mut any = false;
    for s in sources {
        if let Some(p) = pace(s.count, s.active_secs) {
            any = true;
            sum += hour_worth(p, s.per_kill, s.cap_kills, s.after_cap);
        }
    }
    any.then(|| (sum + 0.5).floor() as Copper)
}

/// What a session's loot is worth.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct LootValue {
    /// Items and coins, rounded once.
    pub value: Copper,
    /// Items with no price (not counted).
    pub unpriced: u32,
}

/// A session's loot (`items`, each `quantity` the units looted) at a house
/// with a cut of `cut_bps`, the player taking `max_share` of an item's
/// sales a day: each unit at [`unit_value`]; of an item valued at auction
/// whose sales a day are known, the units past
/// [`crate::merchant::share_cap`] at its merchant's price (or nothing);
/// plus `coins`.
pub fn loot_value(items: &[FarmItem], coins: Copper, cut_bps: u32, max_share: f64) -> LootValue {
    let mut total = 0.0f64;
    let mut unpriced = 0u32;
    for it in items {
        let (v, at_auction) = unit_value(it, cut_bps);
        let Some(v) = v else {
            unpriced += 1;
            continue;
        };
        let units = it.quantity;
        match share_cap(it.sold_per_day, max_share).filter(|_| at_auction && units > 0) {
            Some(cap) => {
                let over = units.saturating_sub(cap);
                total += (units - over) as f64 * v as f64 + over as f64 * it.merchant.filter(|m| *m > 0).unwrap_or(0) as f64;
            }
            None => total += units as f64 * v as f64,
        }
    }
    LootValue { value: (total + coins.max(0) as f64 + 0.5).floor() as Copper, unpriced }
}

/// `value` made in `active_secs` an hour, rounded (half up); `None`
/// without active time.
pub fn per_hour(value: Copper, active_secs: i64) -> Option<Copper> {
    (active_secs > 0).then(|| (value as f64 * 3_600.0 / active_secs as f64 + 0.5).floor() as Copper)
}

/// What the loot made against what the catalogue expected of the same
/// kills and openings (both at the same prices): `None` when nothing was
/// expected.
pub fn realised_ratio(realised: Copper, expected: Copper) -> Option<f64> {
    (expected > 0).then(|| realised.max(0) as f64 / expected as f64)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keys_are_read_as_the_addon_writes_them() {
        assert_eq!(SourceKey::parse("c990701"), Some(SourceKey::Creature(990_701)));
        assert_eq!(SourceKey::parse("c0"), Some(SourceKey::Creature(0)));
        assert_eq!(SourceKey::parse("s299"), Some(SourceKey::Skinning(299)));
        assert_eq!(SourceKey::parse("o1617"), Some(SourceKey::Object(1617)));
        assert_eq!(SourceKey::parse("h2447"), Some(SourceKey::Herb(2447)));
        assert_eq!(SourceKey::parse("m2770"), Some(SourceKey::Ore(2770)));
        assert_eq!(SourceKey::parse("f1429"), Some(SourceKey::Fishing(1429)));
        assert_eq!(SourceKey::parse("x0"), Some(SourceKey::Other));
        for bad in ["", "c", "q12", "o0", "c-1", "cx", "é1"] {
            assert_eq!(SourceKey::parse(bad), None, "{bad}");
        }
        assert_eq!((SourceKey::Herb(1).kind(), SourceKey::Fishing(1).kind(), SourceKey::Creature(0).kind()), ("gathering", "fishing", "kill"));
    }

    #[test]
    fn a_pace_needs_ten_active_minutes_and_the_cap_counts_on_one_hour() {
        assert_eq!(pace(10, 599), None);
        assert_eq!(pace(0, 3_600), None);
        assert_eq!(pace(46, 3_600), Some(46.0));
        assert!((pace(51, 2_280).unwrap() - 80.526_315_789).abs() < 1e-6);
        assert_eq!(hour_worth(40.0, 100, Some(50), Some(10)), 4_000.0);
        assert_eq!(hour_worth(60.0, 100, Some(50), Some(10)), 5_100.0);
        assert_eq!(hour_worth(60.0, 100, None, None), 6_000.0);
        let wolf = PacedSource { count: 120, active_secs: 3_600, per_kill: 912, cap_kills: Some(16), after_cap: Some(815) };
        let herb = PacedSource { count: 5, active_secs: 300, per_kill: 259, ..Default::default() };
        assert_eq!(gold_per_hour(&[wolf, herb]), Some(16 * 912 + 104 * 815), "the herb's five minutes are no pace");
        assert_eq!(gold_per_hour(&[herb]), None);
        assert_eq!(gold_per_hour(&[]), None);
    }

    #[test]
    fn a_session_of_a_week_ago_weighs_half() {
        let now = 20_000 * 86_400 + 3_600;
        assert_eq!(recency(now, now), 1.0);
        assert_eq!(recency(now + 500_000, now), 1.0, "a date ahead of now is today's");
        assert!((recency(now - 7 * 86_400, now) - 0.5).abs() < 1e-12);
        // Two sessions of 1,800 s: 30 kills two weeks ago, 60 today: 108 an hour.
        let w = recency(now - 14 * 86_400, now);
        assert!(((30.0 * w + 60.0) * 3_600.0 / (1_800.0 * w + 1_800.0) - 108.0).abs() < 1e-9);
    }

    #[test]
    fn a_session_of_another_level_weighs_less() {
        assert_eq!((nearness(None, 38), nearness(Some(38), 38), nearness(Some(33), 38), nearness(Some(48), 38)), (1.0, 1.0, 0.5, 0.25));
        let s = |list: &[(&str, u64)]| FarmSession { sources: list.iter().map(|(k, n)| SessionSource { key: k.to_string(), count: *n, ..Default::default() }).collect(), ..Default::default() };
        assert_eq!(s(&[("h2447", 3), ("c12", 20), ("c11", 20)]).main_source().map(|m| m.key.as_str()), Some("c11"));
        assert!(s(&[]).main_source().is_none() && s(&[("c1", 0)]).main_source().is_none());
    }

    #[test]
    fn a_sessions_loot_past_the_markets_share_counts_at_the_merchant() {
        let item = |quantity, ask: Option<Copper>, sold: Option<f64>, merchant: Option<Copper>| FarmItem { quantity, ask, sold_per_day: sold, merchant, ..Default::default() };
        // 40 fangs at 2s (1s 90c after the cut), 40 sold a day: 10 at
        // auction, 30 at the merchant's 25c; a grey; an item without price.
        let v = loot_value(&[item(40, Some(200), Some(40.0), Some(25)), item(3, None, None, Some(1_000)), item(1, None, None, None)], 12_000, 500, 0.25);
        assert_eq!(v, LootValue { value: 10 * 190 + 30 * 25 + 3_000 + 12_000, unpriced: 1 });
        assert_eq!(per_hour(36_000, 1_800), Some(72_000));
        assert_eq!(per_hour(1, 0), None);
        assert_eq!(realised_ratio(90, 100), Some(0.9));
        assert_eq!(realised_ratio(90, 0), None);
        let s = FarmSession {
            sources: vec![
                SessionSource { key: "c1".into(), count: 3, coins: 10, items: vec![(5, 2)] },
                SessionSource { key: "h2447".into(), count: 2, coins: 0, items: vec![(5, 1), (2447, 6)] },
                SessionSource { key: "f1429".into(), count: 4, coins: 0, items: vec![] },
            ],
            ..Default::default()
        };
        assert_eq!(s.items().into_iter().collect::<Vec<_>>(), vec![(5, 3), (2447, 6)]);
        assert_eq!((s.count_of("kill"), s.count_of("gathering"), s.count_of("fishing")), (3, 2, 4));
    }
}
