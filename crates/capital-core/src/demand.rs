//! Demand by player level, inferred from what the market buys.
//!
//! There is no public census of WoW Forever players. The auction house
//! tells where they are, though: an item usable from level 24 sells to
//! characters around level 24. Weighting every item with a required level
//! by its daily sales gives the **market-implied level distribution** of
//! active buyers. Its change over days shows the population moving up;
//! projected forward, it says which level ranges will buy more, and through
//! the recipes, which materials will be wanted.
//!
//! Everything here comes from observed sales; nothing is entered by hand.

use std::collections::{BTreeMap, HashMap};

use serde::{Deserialize, Serialize};

use crate::item::ItemInfo;
use crate::ItemId;

/// Level brackets: 1–9, 10–19, …, 50–59, and 60 (the level cap).
pub const BRACKETS: [(u32, u32); 7] = [(1, 9), (10, 19), (20, 29), (30, 39), (40, 49), (50, 59), (60, 60)];
pub const ARMOR_TYPES: [&str; 4] = ["cloth", "leather", "mail", "plate"];
/// Per-day growth of a bracket's share is limited to this factor over the
/// whole horizon, so a few noisy days cannot predict an explosion.
pub const MAX_PROJECTED_FACTOR: f64 = 2.0;

pub fn bracket(level: u32) -> Option<usize> {
    match level {
        0 | 1 => None,
        l if l >= 60 => Some(6),
        l => Some((l / 10) as usize),
    }
}

pub fn bracket_label(i: usize) -> String {
    let (lo, hi) = BRACKETS[i.min(BRACKETS.len() - 1)];
    if lo == hi {
        format!("{lo}")
    } else {
        format!("{lo}–{hi}")
    }
}

/// Weighted median of `(value, weight)`.
fn weighted_median(mut v: Vec<(f64, f64)>) -> Option<f64> {
    v.retain(|(x, w)| x.is_finite() && *w > 0.0);
    v.sort_by(|a, b| a.0.total_cmp(&b.0));
    let half = v.iter().map(|(_, w)| w).sum::<f64>() / 2.0;
    let mut acc = 0.0;
    for (x, w) in &v {
        acc += w;
        if acc >= half {
            return Some(*x);
        }
    }
    None
}

/// A demand profile from one market snapshot: `lvl:{bracket}` and
/// `armor:{type}` units sold per day, `median_level`, `total`.
pub fn profile(sales: &[(ItemId, f64)], items: &HashMap<ItemId, ItemInfo>) -> BTreeMap<String, f64> {
    let mut out = BTreeMap::new();
    let mut levels = Vec::new();
    for (id, sold) in sales.iter().filter(|(_, s)| s.is_finite() && *s > 0.0) {
        let Some(info) = items.get(id) else { continue };
        if info.class_name.as_deref().is_some_and(|c| c.eq_ignore_ascii_case("tradeskill") || c.eq_ignore_ascii_case("recipe")) {
            continue;
        }
        let Some(level) = info.required_level else { continue };
        let Some(b) = bracket(level) else { continue };
        *out.entry(format!("lvl:{b}")).or_insert(0.0) += sold;
        *out.entry("total".to_string()).or_insert(0.0) += sold;
        levels.push((level as f64, *sold));
        if let Some(t) = info.subclass_name.as_deref().map(str::to_ascii_lowercase).filter(|t| ARMOR_TYPES.contains(&t.as_str())) {
            *out.entry(format!("armor:{t}")).or_insert(0.0) += sold;
        }
    }
    if let Some(m) = weighted_median(levels) {
        out.insert("median_level".into(), m);
    }
    out
}

fn shares(p: &BTreeMap<String, f64>, prefix: &str, keys: &[String]) -> Vec<f64> {
    let units: Vec<f64> = keys.iter().map(|k| p.get(&format!("{prefix}{k}")).copied().unwrap_or(0.0)).collect();
    let total: f64 = units.iter().sum();
    units.iter().map(|u| if total > 0.0 { u / total } else { 0.0 }).collect()
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct BracketDemand {
    pub label: String,
    /// Units sold per day now.
    pub units: f64,
    pub share: f64,
    /// Share at the start of the comparison window.
    pub share_before: Option<f64>,
    /// Share expected at the end of the horizon.
    pub projected_share: f64,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ArmorDemand {
    pub kind: String,
    pub share: f64,
    pub share_before: Option<f64>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct LevelForecast {
    pub brackets: Vec<BracketDemand>,
    pub armor: Vec<ArmorDemand>,
    pub median_level: Option<f64>,
    pub median_level_before: Option<f64>,
    /// Levels per day the median buyer gains.
    pub level_velocity: Option<f64>,
    pub projected_median: Option<f64>,
    /// Expected change of all leveled sales over the horizon (more or
    /// fewer active buyers): 1.05 = +5 %.
    pub total_factor: f64,
    /// Days between the two profiles compared (0 without history).
    pub window_days: f64,
    pub horizon_days: f64,
}

/// Compares the latest profile with one `window_days` earlier and
/// projects the bracket shares `horizon_days` ahead (log-linear trend of
/// each share, capped, then renormalised).
pub fn forecast(now: &BTreeMap<String, f64>, before: Option<(&BTreeMap<String, f64>, f64)>, horizon_days: f64) -> LevelForecast {
    let keys: Vec<String> = (0..BRACKETS.len()).map(|i| i.to_string()).collect();
    let s_now = shares(now, "lvl:", &keys);
    let before = before.filter(|(p, days)| *days >= 1.0 && p.get("total").copied().unwrap_or(0.0) > 0.0);
    let s_before = before.map(|(p, _)| shares(p, "lvl:", &keys));
    let window = before.map(|(_, d)| d).unwrap_or(0.0);
    let mut projected: Vec<f64> = s_now
        .iter()
        .enumerate()
        .map(|(i, &sn)| match &s_before {
            Some(sb) if sb[i] > 0.0 && sn > 0.0 => {
                let factor = (sn / sb[i]).powf(horizon_days / window).clamp(1.0 / MAX_PROJECTED_FACTOR, MAX_PROJECTED_FACTOR);
                sn * factor
            }
            _ => sn,
        })
        .collect();
    let total: f64 = projected.iter().sum();
    if total > 0.0 {
        projected.iter_mut().for_each(|p| *p /= total);
    }
    let brackets = (0..BRACKETS.len())
        .map(|i| BracketDemand {
            label: bracket_label(i),
            units: now.get(&format!("lvl:{i}")).copied().unwrap_or(0.0),
            share: s_now[i],
            share_before: s_before.as_ref().map(|s| s[i]),
            projected_share: projected[i],
        })
        .collect();
    let armor_keys: Vec<String> = ARMOR_TYPES.iter().map(|s| s.to_string()).collect();
    let a_now = shares(now, "armor:", &armor_keys);
    let a_before = before.map(|(p, _)| shares(p, "armor:", &armor_keys));
    let armor = armor_keys
        .iter()
        .enumerate()
        .map(|(i, k)| ArmorDemand { kind: k.clone(), share: a_now[i], share_before: a_before.as_ref().map(|s| s[i]) })
        .collect();
    let median_level = now.get("median_level").copied();
    let median_level_before = before.and_then(|(p, _)| p.get("median_level").copied());
    let level_velocity = match (median_level, median_level_before) {
        (Some(a), Some(b)) if window > 0.0 => Some((a - b) / window),
        _ => None,
    };
    let total_factor = match before {
        Some((p, days)) => {
            let (t_now, t_before) = (now.get("total").copied().unwrap_or(0.0), p.get("total").copied().unwrap_or(0.0));
            if t_now > 0.0 && t_before > 0.0 {
                (t_now / t_before).powf(horizon_days / days).clamp(1.0 / MAX_PROJECTED_FACTOR, MAX_PROJECTED_FACTOR)
            } else {
                1.0
            }
        }
        None => 1.0,
    };
    LevelForecast {
        total_factor,
        brackets,
        armor,
        median_level,
        median_level_before,
        level_velocity,
        projected_median: match (median_level, level_velocity) {
            (Some(m), Some(v)) => Some((m + v * horizon_days).clamp(1.0, 60.0)),
            _ => None,
        },
        window_days: window,
        horizon_days,
    }
}

/// Expected change of a material's demand over the horizon, from how much
/// of it each level bracket consumes (`exposure`, units per day by
/// bracket), how the brackets' shares move and how total sales move.
pub fn material_outlook(exposure: &[f64], f: &LevelForecast) -> Option<f64> {
    let mut weight = 0.0;
    let mut moved = 0.0;
    for (i, e) in exposure.iter().enumerate().filter(|(_, e)| **e > 0.0) {
        let b = f.brackets.get(i)?;
        if b.share <= 0.0 {
            continue;
        }
        weight += e;
        moved += e * b.projected_share / b.share;
    }
    (weight > 0.0).then_some(moved / weight * f.total_factor - 1.0)
}

/// Expected change over the horizon of what the buyers of one level take
/// (0.12 = +12 %): its bracket's; a level in the last two of a bracket looks
/// at the next one too (a quest from level 58 is done at 60). `None` without
/// a week to compare. The addon's `V.Growth` (Levels.lua) says the same:
/// `fixtures/parity.lua`'s `level_forecast`.
pub fn level_outlook(level: u32, f: &LevelForecast) -> Option<f64> {
    if f.window_days <= 0.0 {
        return None;
    }
    let b = bracket(level.max(2))?;
    let (mut now, mut later) = (f.brackets.get(b)?.share, f.brackets[b].projected_share);
    if level % 10 >= 8 {
        if let Some(next) = f.brackets.get(b + 1) {
            now += next.share;
            later += next.projected_share;
        }
    }
    (now > 0.0).then_some(later / now * f.total_factor - 1.0)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn item(id: ItemId, level: u32, armor: Option<&str>) -> ItemInfo {
        let mut i = ItemInfo::named(id, format!("I{id}"));
        i.required_level = Some(level);
        i.class_name = Some(if armor.is_some() { "Armor" } else { "Consumable" }.into());
        i.subclass_name = armor.map(str::to_string);
        i
    }

    #[test]
    fn brackets_and_profile() {
        assert_eq!(bracket(1), None);
        assert_eq!(bracket(9), Some(0));
        assert_eq!(bracket(24), Some(2));
        assert_eq!(bracket(59), Some(5));
        assert_eq!(bracket(60), Some(6));
        assert_eq!(bracket_label(6), "60");
        assert_eq!(bracket_label(2), "20–29");
        let items: HashMap<ItemId, ItemInfo> =
            [item(1, 22, Some("Leather")), item(2, 25, None), item(3, 35, Some("Cloth")), item(4, 1, None)].into_iter().map(|i| (i.id, i)).collect();
        let p = profile(&[(1, 10.0), (2, 30.0), (3, 20.0), (4, 100.0), (99, 5.0)], &items);
        assert_eq!(p["lvl:2"], 40.0);
        assert_eq!(p["lvl:3"], 20.0);
        assert_eq!(p["total"], 60.0, "level-1 and unknown items ignored");
        assert_eq!(p["armor:leather"], 10.0);
        assert_eq!(p["median_level"], 25.0);
    }

    #[test]
    fn the_population_moving_up_shifts_demand() {
        let before = BTreeMap::from([("lvl:2".into(), 80.0), ("lvl:3".into(), 20.0), ("total".into(), 100.0), ("median_level".into(), 24.0)]);
        let now = BTreeMap::from([("lvl:2".into(), 60.0), ("lvl:3".into(), 40.0), ("total".into(), 100.0), ("median_level".into(), 27.5)]);
        let f = forecast(&now, Some((&before, 7.0)), 14.0);
        assert_eq!(f.level_velocity, Some(0.5));
        assert_eq!(f.projected_median, Some(34.5));
        assert_eq!(f.total_factor, 1.0, "same total sales");
        let (b2, b3) = (&f.brackets[2], &f.brackets[3]);
        assert!(b3.projected_share > b3.share && b2.projected_share < b2.share);
        assert!((f.brackets.iter().map(|b| b.projected_share).sum::<f64>() - 1.0).abs() < 1e-9);
        // A material used by level-30s gear gains, one for level-20s loses.
        let up = material_outlook(&[0.0, 0.0, 0.0, 5.0], &f).unwrap();
        let down = material_outlook(&[0.0, 0.0, 5.0, 0.0], &f).unwrap();
        assert!(up > 0.0 && down < 0.0, "{up} {down}");
        assert!(up <= MAX_PROJECTED_FACTOR - 1.0);
        assert_eq!(material_outlook(&[0.0; 7], &f), None);

        // More buyers overall lift every material.
        let mut grown = now.clone();
        grown.iter_mut().filter(|(k, _)| k.starts_with("lvl:") || *k == "total").for_each(|(_, v)| *v *= 1.1);
        let g = forecast(&grown, Some((&before, 7.0)), 14.0);
        assert!((g.total_factor - 1.21).abs() < 1e-9);
        assert!(material_outlook(&[0.0, 0.0, 5.0, 0.0], &g).unwrap() > down);

        // Without history: no projection, today's shares.
        let flat = forecast(&now, None, 14.0);
        assert!(flat.brackets.iter().all(|b| b.projected_share == b.share && b.share_before.is_none()));
        assert_eq!(flat.level_velocity, None);
    }
}
