//! Demand forecast from the market-implied level distribution (see
//! [`capital_core::demand`]): recorded after each refresh, compared over a
//! week, projected two weeks ahead and carried to materials via recipes.

use std::collections::HashMap;

use serde::{Deserialize, Serialize};

use capital_core::demand::{bracket, forecast, level_outlook, material_outlook, profile, LevelForecast, BRACKETS};
use capital_core::item::ItemInfo;
use capital_core::market::MarketKey;
use capital_core::money::Copper;
use capital_core::{ItemId, Timestamp, DAY};

use crate::analysis::{book_for, known_in_market, makers_in, merged_recipes};
use crate::{Engine, Result};

/// One profile every six hours is plenty.
const PROFILE_EVERY: i64 = 6 * 3_600;
/// Comparison window and projection horizon.
pub const WINDOW_DAYS: i64 = 7;
/// The days between two profiles that can be compared, at least: a day's
/// difference carried on for two weeks would be mostly chance (the addon's
/// `V.APART`, Levels.lua).
const MIN_DAYS: i64 = 5;
pub const HORIZON_DAYS: f64 = 14.0;
/// Goods quests ask for in the view, at most.
const QUEST_GOODS: usize = 60;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct DemandItem {
    pub item_id: ItemId,
    pub name: String,
    pub sold_per_day: Option<f64>,
    pub market_value: Copper,
    /// Expected change of demand over the horizon (0.12 = +12 %).
    pub outlook: f64,
    /// Level range that uses it most.
    pub main_bracket: String,
    /// Gold per day flowing through it (materials: through the crafts that
    /// consume it).
    pub daily_flow: Copper,
}

/// Goods that quests ask players to bring ([`crate::quests`]): who buys
/// them and from which level, never how many players do.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct QuestGoodItem {
    pub item_id: ItemId,
    pub name: String,
    pub sold_per_day: Option<f64>,
    pub market_value: Copper,
    /// Gold moved a day.
    pub daily_flow: Copper,
    /// The quest to name, the units it takes and from which level.
    pub quest: String,
    pub units: u32,
    pub level: u32,
    /// Quests of the house's side that ask for it.
    pub quests: u32,
    /// Expected change of what buyers of that level take over the horizon;
    /// `None` until a week can be compared.
    pub outlook: Option<f64>,
    /// What a unit earns made by a character that knows how, when it earns.
    pub craft_profit: Option<Copper>,
}

/// Where the buyers' levels are and go, for the addon (`levels`).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct LevelsExport {
    pub now: Vec<f64>,
    pub was: Option<Vec<f64>>,
    pub later: Vec<f64>,
    pub total: f64,
    pub median: Option<f64>,
    pub before: Option<f64>,
    pub ahead: Option<f64>,
    pub days: f64,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct DemandView {
    pub market: String,
    pub levels: Option<LevelForecast>,
    /// Median buyer level over time.
    pub median_series: Vec<(Timestamp, f64)>,
    /// Materials whose demand follows the level ranges that craft with them.
    pub materials: Vec<DemandItem>,
    /// Gear and consumables of the level ranges that are growing.
    pub rising_items: Vec<DemandItem>,
    /// Goods quests ask for: those a character here can make at a profit
    /// first, by what its share of the sales earns, then by gold moved.
    #[serde(default)]
    pub quest_goods: Vec<QuestGoodItem>,
    pub profiles: u32,
    pub history_days: f64,
}

/// The latest profile against the one closest to a week before it (at least
/// [`MIN_DAYS`] older), projected.
fn levels_of(profiles: &[(Timestamp, std::collections::BTreeMap<String, f64>)]) -> Option<LevelForecast> {
    let (latest_at, latest) = profiles.last()?;
    let target = latest_at - WINDOW_DAYS * DAY;
    let before = profiles.iter().filter(|(at, _)| *at <= latest_at - MIN_DAYS * DAY).min_by_key(|(at, _)| (at - target).abs());
    Some(forecast(latest, before.map(|(at, p)| (p, (latest_at - at) as f64 / DAY as f64)), HORIZON_DAYS))
}

impl Engine {
    /// The buyers' levels for the addon; `None` before the first profile.
    pub(crate) fn levels_export(&self, market: &MarketKey, now: Timestamp) -> Result<Option<LevelsExport>> {
        let profiles = self.db().demand_profiles(market, now - 30 * DAY)?;
        Ok(levels_of(&profiles).map(|f| LevelsExport {
            now: f.brackets.iter().map(|b| b.share).collect(),
            was: f.brackets.iter().map(|b| b.share_before).collect(),
            later: f.brackets.iter().map(|b| b.projected_share).collect(),
            total: f.total_factor,
            median: f.median_level,
            before: f.median_level_before,
            ahead: f.projected_median,
            days: f.window_days,
        }))
    }

    /// Stores the demand profile of the market's latest snapshot (at most
    /// every six hours). Returns whether one was stored.
    pub fn record_demand_profile(&self, market: &MarketKey, now: Timestamp) -> Result<bool> {
        let mut db = self.db();
        if !db.demand_profiles(market, now - PROFILE_EVERY)?.is_empty() {
            return Ok(false);
        }
        let Some(snap) = db.latest_snapshot(market)? else { return Ok(false) };
        let items: HashMap<ItemId, ItemInfo> = db.items()?.into_iter().map(|i| (i.id, i)).collect();
        let sales: Vec<(ItemId, f64)> = snap.quotes.iter().filter(|q| q.is_base()).filter_map(|q| Some((q.item_id, q.sold_per_day?))).collect();
        let p = profile(&sales, &items);
        if p.get("total").copied().unwrap_or(0.0) <= 0.0 {
            return Ok(false);
        }
        db.insert_demand_profile(market, snap.taken_at.min(now), &p)?;
        Ok(true)
    }

    pub fn demand_view(&self, market: &MarketKey, now: Timestamp) -> Result<DemandView> {
        let settings = self.settings()?;
        let db = self.db();
        let profiles = db.demand_profiles(market, now - 30 * DAY)?;
        let mut view = DemandView {
            market: market.id(),
            levels: None,
            median_series: profiles.iter().filter_map(|(at, p)| Some((*at, p.get("median_level").copied()?))).collect(),
            materials: Vec::new(),
            rising_items: Vec::new(),
            quest_goods: Vec::new(),
            profiles: profiles.len() as u32,
            history_days: 0.0,
        };
        let (Some((latest_at, _)), Some(f)) = (profiles.last(), levels_of(&profiles)) else { return Ok(view) };
        view.history_days = (latest_at - profiles[0].0) as f64 / DAY as f64;

        let Some((_, book)) = book_for(&db, &settings, market)? else {
            view.levels = Some(f);
            return Ok(view);
        };
        let items: HashMap<ItemId, ItemInfo> = db.items()?.into_iter().map(|i| (i.id, i)).collect();
        let main = |e: &[f64]| {
            e.iter().enumerate().max_by(|a, b| a.1.total_cmp(b.1)).map(|(i, _)| capital_core::demand::bracket_label(i)).unwrap_or_default()
        };

        // Materials: what the crafts of each level range consume.
        let mut exposure: HashMap<ItemId, Vec<f64>> = HashMap::new();
        let recipes = merged_recipes(&db)?;
        for r in &recipes {
            let Some(b) = items.get(&r.product_id).and_then(|i| i.required_level).and_then(bracket) else { continue };
            let sold = book.quote(r.product_id).and_then(|q| q.sold_per_day).unwrap_or(0.0);
            if sold <= 0.0 {
                continue;
            }
            let crafts = sold / r.expected_yield().max(1.0);
            for g in &r.reagents {
                exposure.entry(g.item_id).or_insert_with(|| vec![0.0; BRACKETS.len()])[b] += crafts * g.quantity as f64;
            }
        }
        for (id, e) in &exposure {
            let Some(outlook) = material_outlook(e, &f) else { continue };
            let q = book.quote(*id);
            let value = q.map(|q| q.market_value).or_else(|| items.get(id).and_then(|i| i.vendor_buy)).unwrap_or(0);
            view.materials.push(DemandItem {
                item_id: *id,
                name: book.name(*id),
                sold_per_day: q.and_then(|q| q.sold_per_day),
                market_value: value,
                outlook,
                main_bracket: main(e),
                daily_flow: (e.iter().sum::<f64>() * value as f64).round() as Copper,
            });
        }
        view.materials.sort_by_key(|m| std::cmp::Reverse(m.daily_flow));
        view.materials.truncate(30);

        // Items of the growing level ranges.
        let growth: Vec<f64> = f.brackets.iter().map(|b| if b.share > 0.0 { b.projected_share / b.share * f.total_factor - 1.0 } else { 0.0 }).collect();
        for q in book.quotes().filter(|q| q.is_base()) {
            let Some(info) = items.get(&q.item_id) else { continue };
            if info.class_name.as_deref().is_some_and(|c| c.eq_ignore_ascii_case("tradeskill") || c.eq_ignore_ascii_case("recipe")) {
                continue;
            }
            let Some(b) = info.required_level.and_then(bracket) else { continue };
            let sold = q.sold_per_day.unwrap_or(0.0);
            if growth[b] < 0.05 || sold < 0.5 {
                continue;
            }
            view.rising_items.push(DemandItem {
                item_id: q.item_id,
                name: book.name(q.item_id),
                sold_per_day: q.sold_per_day,
                market_value: q.market_value,
                outlook: growth[b],
                main_bracket: capital_core::demand::bracket_label(b),
                daily_flow: (sold * q.market_value as f64).round() as Copper,
            });
        }
        view.rising_items.sort_by_key(|m| std::cmp::Reverse(m.daily_flow));
        view.rising_items.truncate(20);

        // What quests ask players to bring: a unit's profit made here, and
        // where the buyers of the quest's level go.
        let characters = db.characters()?;
        let known = known_in_market(&characters, market);
        let makers = makers_in(&recipes, &settings, &characters, None, market);
        let paces = crate::refresh::own_paces(&db, market, now)?;
        let mut made: HashMap<ItemId, (Copper, f64)> = HashMap::new();
        for r in recipes.iter().filter(|r| r.is_known_by(&known) && !crate::quests::of(r.product_id, market.house).is_empty()) {
            let Some(c) = capital_core::crafting::evaluate_with(&book, r, true, &settings.crafting, Some(&makers), None) else { continue };
            // (Nor one that pays at today's price only: halfway to the usual
            // one it loses, and the recipes' list says so.)
            if !c.complete || c.profit <= 0 || c.only_today || c.outlet != capital_core::crafting::Outlet::Auction {
                continue;
            }
            let unit = (c.profit as f64 / c.expected_yield.max(1.0)).round() as Copper;
            let sold = book.quote(r.product_id).and_then(|q| q.sold_per_day).unwrap_or(0.0);
            let mut units = capital_core::velocity::day_room(sold, settings.market_share, paces.get(&r.product_id).copied());
            // One craft a cooldown, whatever the house sells.
            if r.has_cooldown() {
                let secs = r.cooldown().map_or(capital_core::DAY as f64, f64::from);
                units = units.min(capital_core::DAY as f64 / secs * c.expected_yield.max(1.0));
            }
            let day = unit as f64 * units;
            if made.get(&r.product_id).map_or(true, |m| m.0 < unit) {
                made.insert(r.product_id, (unit, day));
            }
        }
        let mut goods: Vec<(QuestGoodItem, f64)> = Vec::new();
        for (item, asked) in crate::quests::goods(market.house) {
            let Some(q) = book.quote(item) else { continue };
            let sold = q.sold_per_day.unwrap_or(0.0);
            let craft = made.get(&item);
            goods.push((
                QuestGoodItem {
                    item_id: item,
                    name: book.name(item),
                    sold_per_day: q.sold_per_day,
                    market_value: q.market_value,
                    daily_flow: (sold * q.market_value as f64).round() as Copper,
                    quest: asked.quest.title.clone(),
                    units: asked.units,
                    level: asked.quest.level,
                    quests: asked.count,
                    outlook: level_outlook(asked.quest.level, &f),
                    craft_profit: craft.map(|c| c.0),
                },
                craft.map_or(0.0, |c| c.1),
            ));
        }
        goods.sort_by(|(a, x), (b, y)| b.craft_profit.is_some().cmp(&a.craft_profit.is_some()).then(y.total_cmp(x)).then(b.daily_flow.cmp(&a.daily_flow)).then(a.item_id.cmp(&b.item_id)));
        view.quest_goods = goods.into_iter().map(|(g, _)| g).take(QUEST_GOODS).collect();
        view.levels = Some(f);
        Ok(view)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Arc;

    use capital_sources::http::MockClient;

    #[test]
    fn two_profiles_are_compared_only_days_apart() {
        let p = |a: f64| std::collections::BTreeMap::from([("lvl:1".to_string(), a), ("lvl:2".to_string(), 1.0), ("total".to_string(), a + 1.0), ("median_level".to_string(), 15.0)]);
        let at = |days: &[i64]| {
            let list: Vec<(Timestamp, _)> = days.iter().map(|d| (100 * DAY - d * DAY, p(1.0 + *d as f64))).collect();
            levels_of(&list).unwrap()
        };
        // (Two days carried on for two weeks would be mostly chance.)
        assert_eq!((at(&[2, 0]).window_days, at(&[2, 0]).projected_median), (0.0, None));
        assert_eq!(at(&[5, 1, 0]).window_days, 5.0);
        assert_eq!(at(&[12, 8, 5, 0]).window_days, 8.0);
    }

    #[test]
    fn demo_population_moves_up_and_materials_follow() {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        let market = e.active_market().unwrap();
        let v = e.demand_view(&market, now).unwrap();
        assert!(v.profiles >= 14 && v.history_days >= 13.0, "{} profiles", v.profiles);
        let f = v.levels.as_ref().unwrap();
        assert!(f.level_velocity.unwrap() > 0.0, "the demo population levels up");
        assert!(f.projected_median.unwrap() > f.median_level.unwrap());
        assert!(!v.materials.is_empty(), "demo reagents of leveled products");
        // Sunthistle goes mostly into the level-36 draught, Glass Vial mostly
        // into the level-24 elixir: the first gains on the second.
        let outlook = |id| v.materials.iter().find(|m| m.item_id == id).unwrap().outlook;
        assert!(outlook(900_002) > outlook(900_003), "{:?}", v.materials);
        // The level-36 draught is in a growing range, the level-24 elixir
        // is not.
        assert!(v.rising_items.iter().any(|i| i.item_id == 900_005), "{:?}", v.rising_items);
        assert!(!v.rising_items.iter().any(|i| i.item_id == 900_004));
        assert!(v.median_series.len() as u32 == v.profiles);
        // The addon's file takes the same levels.
        let x = e.levels_export(&market, now).unwrap().unwrap();
        assert_eq!((x.now.len(), x.later.len(), x.was.as_ref().map(Vec::len)), (7, 7, Some(7)));
        assert_eq!((x.median, x.ahead, x.total), (f.median_level, f.projected_median, f.total_factor));

        // A refresh records at most one profile per six hours.
        assert!(!e.record_demand_profile(&market, now).unwrap());
        assert!(e.record_demand_profile(&market, now + PROFILE_EVERY + 1).unwrap());
    }
}
