//! How the forecasts and the sale price the decisions count on would have
//! done on a market's own stored history (`capital backtest`): the
//! walk-forward test of [`capital_core::backtest`], fed from the database;
//! and the decision test of [`capital_core::backtest::decisions`], which
//! makes the plans of the crafts and of the trades again day by day under
//! two price rules and scores what they would have realised.

use std::collections::{BTreeMap, HashMap};

use capital_core::backtest::decisions::{self, AllocationReport, AllocationSpec, DailyHouse, DecisionKind, DecisionReport, DecisionSpec};
use capital_core::backtest::{walk_forward_with, BacktestReport, BacktestSpec};
use capital_core::market::{House, MarketKey};
use capital_core::{ItemId, Timestamp, DAY};

use crate::{Engine, Result};

impl Engine {
    /// The walk-forward backtest over the last `days` days of `market`'s
    /// history before `until`. Items are grouped by liquidity on the sales a
    /// day of the latest prices (the only figure kept: a tier, not a
    /// target). Reads only.
    pub fn backtest(&self, market: &MarketKey, spec: &BacktestSpec, days: u32, until: Timestamp) -> Result<BacktestReport> {
        let db = self.db();
        let mut series = db.market_value_series(market, until - i64::from(days.max(1)) * DAY)?;
        for points in series.values_mut() {
            points.retain(|p| p.at < until);
        }
        series.retain(|_, points| !points.is_empty());
        let sold: HashMap<ItemId, f64> = db
            .latest_snapshot(market)?
            .map(|s| s.quotes.iter().filter(|q| q.is_base()).filter_map(|q| Some((q.item_id, q.sold_per_day?))).collect())
            .unwrap_or_default();
        // Each origin knows an item a hotfix moved from its new level on,
        // as the app did then.
        let regimes = crate::hotfix::regimes_of(&db, market)?;
        drop(db);
        Ok(walk_forward_with(&series, &sold, spec, &regimes))
    }

    /// The decision test over the last `days` days of history before
    /// `until`: the crafts at `market`'s house, or the trades carried from
    /// its region and ruleset's Blackwater to the faction houses. Reads
    /// only.
    pub fn backtest_decisions(&self, market: &MarketKey, kind: DecisionKind, spec: &DecisionSpec, days: u32, until: Timestamp) -> Result<DecisionReport> {
        let since = until - i64::from(days.max(1)) * DAY;
        let db = self.db();
        let items = db.items()?;
        Ok(match kind {
            DecisionKind::Craft => {
                let house = daily_house(&db, market, since, until)?;
                let recipes = crate::analysis::merged_recipes(&db)?;
                drop(db);
                decisions::craft(&house, &items, &recipes, spec)
            }
            DecisionKind::Carry => {
                let mut houses = Vec::new();
                for h in House::ALL {
                    let house = daily_house(&db, &market.with_house(h), since, until)?;
                    if !house.days.is_empty() {
                        houses.push(house);
                    }
                }
                drop(db);
                decisions::carry(&houses, &items, spec)
            }
        })
    }
}

impl Engine {
    /// The allocation test over the last `days` days of history before
    /// `until`: the plan of the crafts at `market`'s house made again day
    /// by day in each variant of the spec (the rule in use, the liquidity
    /// rule, the risk profiles). Reads only.
    pub fn backtest_allocation(&self, market: &MarketKey, spec: &AllocationSpec, days: u32, until: Timestamp) -> Result<AllocationReport> {
        let since = until - i64::from(days.max(1)) * DAY;
        let db = self.db();
        let items = db.items()?;
        let house = daily_house(&db, market, since, until)?;
        let recipes = crate::analysis::merged_recipes(&db)?;
        drop(db);
        Ok(decisions::allocation(&house, &items, &recipes, spec))
    }
}

/// A house's history a day at a time: each day's median market value and
/// its last count of units on sale, complete days only (the day the data
/// ends in is still going on: never a target). Sales a day and auctions
/// from the latest snapshot.
pub(crate) fn daily_house(db: &capital_store::Store, market: &MarketKey, since: Timestamp, until: Timestamp) -> Result<DailyHouse> {
    let rows = db.history_rows(market, since)?;
    let mut per_item: BTreeMap<ItemId, BTreeMap<i64, (Vec<i64>, u64)>> = BTreeMap::new();
    let mut all_days: std::collections::BTreeSet<i64> = std::collections::BTreeSet::new();
    for (item, rows) in rows {
        for r in rows.into_iter().filter(|r| r.at < until && r.market_value > 0) {
            let d = r.at.div_euclid(DAY);
            all_days.insert(d);
            let e = per_item.entry(item).or_default().entry(d).or_default();
            e.0.push(r.market_value);
            e.1 = r.quantity;
        }
    }
    if let Some(last) = all_days.iter().next_back().copied() {
        all_days.remove(&last);
    }
    let days: Vec<i64> = all_days.into_iter().collect();
    let mut house = DailyHouse::new(market.house, days.clone());
    house.regimes = (*crate::hotfix::regimes_of(db, market)?).clone();
    for (item, by_day) in per_item {
        let v = days
            .iter()
            .map(|d| {
                by_day.get(d).map(|(prices, qty)| {
                    let mut p = prices.clone();
                    p.sort_unstable();
                    (p[p.len() / 2], *qty)
                })
            })
            .collect::<Vec<_>>();
        if v.iter().any(Option::is_some) {
            house.prices.insert(item, v);
        }
    }
    if let Some(s) = db.latest_snapshot(market)? {
        for q in s.quotes.iter().filter(|q| q.is_base()) {
            if let Some(sold) = q.sold_per_day.filter(|s| s.is_finite() && *s >= 0.0) {
                house.sold_per_day.insert(q.item_id, sold);
            }
            house.auctions.insert(q.item_id, q.auctions);
        }
    }
    Ok(house)
}
