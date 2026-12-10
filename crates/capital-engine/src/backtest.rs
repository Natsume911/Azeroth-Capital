//! How the forecasts and the sale price the decisions count on would have
//! done on a market's own stored history (`capital backtest`): the
//! walk-forward test of [`capital_core::backtest`], fed from the database.

use std::collections::HashMap;

use capital_core::backtest::{walk_forward, BacktestReport, BacktestSpec};
use capital_core::market::MarketKey;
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
        drop(db);
        Ok(walk_forward(&series, &sold, spec))
    }
}
