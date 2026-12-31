//! `capital market-data reliability`: the reliability tables the website's
//! scorecard page shows (when we say 80 %, how often it happens), worked
//! out by the engine's own code on the collection's files
//! ([`capital_core::calibration::reliability`]), written as
//! `reliability.json.gz` beside them; and the check of the sales a day of
//! items seen for a few hours drawn toward their category's, on every
//! listed item of every house (printed only).

use std::collections::{BTreeMap, HashMap};

use serde::Serialize;

use capital_core::backtest::pool::{sales_gate_with, spread_cells, SalesGate};
use capital_core::backtest::BacktestSpec;
use capital_core::calibration::reliability::{forecast_bands, goal_odds, sales_range, sell_chance, Row, SalesDays, SellCount, MIN_CASES};
use capital_core::stats::PricePoint;
use capital_core::{ItemId, DAY};
use capital_sources::marketdata::followed::SAID_SINCE;
use capital_sources::marketdata::{Current, History, Index, State};

/// The file written.
pub const FILE: &str = "reliability.json.gz";
/// The format's version.
pub const VERSION: u32 = 1;

/// One table: its rows, and what it rests on.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct Table {
    pub rows: Vec<Row>,
    /// Houses, and days of data (the forecast's history, the sales' days).
    pub houses: usize,
    pub days: usize,
}

/// What `reliability.json.gz` holds.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct Report {
    pub version: u32,
    /// When it was worked out (RFC 3339) and the collection's time.
    pub updated: String,
    pub data: String,
    /// Cases a row needs before its share is read.
    pub min_cases: usize,
    pub forecast: Table,
    pub sales_range: Table,
    /// The chance of selling, on real auctions followed to their end
    /// ([`capital_sources::marketdata::followed`]); `items` counts houses.
    pub sell_chance: Table,
    /// Simulated players; `players` the number.
    pub goal_odds: Table,
    pub goal_players: usize,
}

/// The day (days since the epoch) of a `YYYY-MM-DD`.
fn day_number(s: &str) -> Option<i64> {
    let mut it = s.split('-');
    let (y, m, d): (i64, i64, i64) = (it.next()?.parse().ok()?, it.next()?.parse().ok()?, it.next()?.parse().ok()?);
    // Days from civil (Howard Hinnant's algorithm).
    let y = if m <= 2 { y - 1 } else { y };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let doy = (153 * (m + if m > 2 { -3 } else { 9 }) + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    Some(era * 146_097 + doe - 719_468)
}

/// A house's name and its items' daily market values.
type HouseSeries = (String, BTreeMap<ItemId, Vec<PricePoint>>);

/// The houses of the history grouped by region and ruleset, each house's
/// daily market values as price points (noon of each day).
fn price_groups(history: &History) -> BTreeMap<String, Vec<HouseSeries>> {
    let days: Vec<Option<i64>> = history.days.iter().map(|d| day_number(d)).collect();
    let mut out: BTreeMap<String, Vec<HouseSeries>> = BTreeMap::new();
    for (house, items) in &history.houses {
        let group = house.rsplit_once('-').map_or(house.as_str(), |(g, _)| g).to_string();
        let series = items
            .iter()
            .map(|(item, pts)| {
                let v = pts.iter().filter_map(|p| Some(PricePoint { at: days.get(p.0 as usize).copied().flatten()? * DAY + DAY / 2, price: p.1 })).filter(|p| p.price > 0).collect();
                (*item, v)
            })
            .collect();
        out.entry(group).or_default().push((house.clone(), series));
    }
    out
}

/// Each house's days of sales from the state, oldest first.
fn sales_days(state: &State) -> Vec<SalesDays> {
    state
        .houses
        .values()
        .filter(|h| !h.days.is_empty())
        .map(|h| {
            let mut days = h.days.clone();
            days.sort_by_key(|d| d.0);
            days.into_iter().map(|(_, share, items)| (share, items)).collect()
        })
        .collect()
}

/// The real auctions followed at each house, of the days whose auctions
/// have all ended by the collection's last scan: a day still open would
/// count those that sold and not yet those that did not; nor the days told
/// the chance of the curve before today's formula.
fn sell_counts(state: &State) -> (Vec<Vec<SellCount>>, usize) {
    let mut days = std::collections::BTreeSet::new();
    let houses: Vec<Vec<SellCount>> = state
        .houses
        .values()
        .map(|h| {
            let ended = (h.taken_at - DAY - 2 * 3_600).div_euclid(DAY);
            let done = h.came.iter().filter(|c| (SAID_SINCE..ended).contains(&c.0) && c.3 > 0);
            done.map(|c| {
                days.insert(c.0);
                (c.1, c.5 / f64::from(c.3), c.3 as usize, c.4 as usize)
            })
            .collect()
        })
        .filter(|v: &Vec<SellCount>| !v.is_empty())
        .collect();
    (houses, days.len())
}

/// The category of each item, from the index.
fn categories(index: &Index) -> HashMap<ItemId, String> {
    index.items.iter().map(|(id, m)| (*id, capital_core::pool::category(m.class.as_deref(), m.subclass.as_deref()))).collect()
}

/// The tables ([module docs](self)). `goal_players`: simulated players of
/// the goal's odds (0: none).
pub fn measure(index: &Index, history: Option<&History>, state: Option<&State>, goal_players: usize, now: String) -> Report {
    let cat = categories(index);
    let category = |id: ItemId| cat.get(&id).cloned().unwrap_or_else(|| capital_core::pool::OTHER.to_string());
    let mut report = Report { version: VERSION, updated: now, data: index.updated.clone(), min_cases: MIN_CASES, ..Default::default() };
    if let Some(history) = history {
        let spec = BacktestSpec::daily();
        let mut cells = Vec::new();
        let mut offset = 0;
        for houses in price_groups(history).values() {
            for mut c in spread_cells(houses, &category, &spec, None) {
                c.house += offset;
                cells.push(c);
            }
            offset += houses.len();
        }
        report.forecast = Table { rows: forecast_bands(&cells), houses: offset, days: history.days.len() };
    }
    if let Some(state) = state {
        let houses = sales_days(state);
        let days = houses.iter().map(|d| d.len()).max().unwrap_or(0);
        report.sales_range = Table { rows: sales_range(&houses), houses: houses.len(), days };
        let (houses, days) = sell_counts(state);
        report.sell_chance = Table { rows: sell_chance(&houses), houses: houses.len(), days };
    }
    if goal_players > 0 {
        let spec = capital_core::goal::sim::SimSpec { players: goal_players, ..Default::default() };
        let gate = capital_core::goal::sim::gate(&spec);
        report.goal_odds = Table { rows: goal_odds(&gate), houses: 0, days: 0 };
        report.goal_players = gate.groups.first().and_then(|(_, s)| s.first()).map_or(0, |m| m.cases);
    }
    report
}

/// The check of the sales a day of items seen for a few hours, on the
/// state's last hours of every house: every item listed now or sold in
/// them, each pair of scans one slot.
pub fn sales_pooling(index: &Index, current: &Current, state: &State) -> Vec<(String, SalesGate)> {
    let cat = categories(index);
    let category = |id: ItemId| cat.get(&id).cloned().unwrap_or_else(|| capital_core::pool::OTHER.to_string());
    let mut out = Vec::new();
    for (house, hs) in &state.houses {
        let mut pairs = hs.sales.clone();
        pairs.sort_by_key(|p| p.0);
        if pairs.len() < 18 {
            continue;
        }
        let mut items: std::collections::BTreeSet<ItemId> = current.houses.get(house).map(|m| m.keys().copied().collect()).unwrap_or_default();
        for (_, _, sold) in &pairs {
            items.extend(sold.keys().copied());
        }
        let sales: BTreeMap<ItemId, Vec<Option<u64>>> = items.into_iter().map(|id| (id, pairs.iter().map(|(_, _, sold)| Some(sold.get(&id).copied().unwrap_or(0))).collect())).collect();
        let ahead = pairs.len() - 12;
        out.push((house.clone(), sales_gate_with(&sales, &category, &[6, 12], ahead)));
    }
    out
}

/// The report's lines, for the job's log.
pub fn lines(r: &Report) -> Vec<String> {
    let mut out = Vec::new();
    let show = |name: &str, t: &Table, out: &mut Vec<String>| {
        out.push(format!("{name}: {} houses, {} days", t.houses, t.days));
        for row in &t.rows {
            let ci = row.ci.map_or("-".to_string(), |(a, b)| format!("{:.0}-{:.0} %", a * 100.0, b * 100.0));
            let read = if row.enough() { "" } else { " (too few cases)" };
            out.push(format!("  {}: said {:.0} %, came {:.0} % ({ci}), {} cases, {} items{read}", row.label, row.said * 100.0, row.came * 100.0, row.cases, row.items));
        }
    };
    show("The 7-day forecast's bands", &r.forecast, &mut out);
    show("The usual day of sales", &r.sales_range, &mut out);
    show("The chance of selling, on real auctions (items: houses)", &r.sell_chance, &mut out);
    show(&format!("The gold goal's odds ({} simulated players)", r.goal_players), &r.goal_odds, &mut out);
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn days_from_dates() {
        assert_eq!(day_number("1970-01-01"), Some(0));
        assert_eq!(day_number("2026-12-21"), Some(20_808));
        assert_eq!(day_number("2026-12-x"), None);
    }

    #[test]
    fn a_short_history_gives_rows_of_no_cases_never_a_share() {
        let (index, _current, history) = capital_sources::marketdata::synthetic(40, 8, 1_797_811_200);
        let r = measure(&index, Some(&history), None, 0, "2026-12-21T04:00:00Z".into());
        assert_eq!(r.forecast.days, 8);
        assert_eq!(r.forecast.rows.len(), 6);
        assert!(r.forecast.rows.iter().all(|row| row.cases == 0 && row.came == 0.0 && !row.enough()), "{:?}", r.forecast.rows);
        assert!(r.sales_range.rows.is_empty() && r.goal_odds.rows.is_empty());
        let text = lines(&r).join("\n");
        assert!(text.contains("too few cases"), "{text}");
        let json = serde_json::to_value(&r).unwrap();
        assert_eq!(json["version"], 1);
        assert_eq!(json["min_cases"], MIN_CASES);
    }

    #[test]
    fn only_days_whose_auctions_have_ended_are_read() {
        use capital_sources::marketdata::{followed::Count, HouseState};
        let day = SAID_SINCE + 2;
        // Four in the morning: yesterday's auctions may still be there.
        let house = HouseState { taken_at: day * DAY + 4 * 3_600, came: vec![Count(day - 3, 24, 1_020, 10, 9, 5.0, 2.0), Count(day - 2, 24, 1_020, 10, 6, 5.0, 2.0), Count(day - 1, 24, 1_020, 10, 9, 5.0, 2.0)], ..Default::default() };
        let state = State { houses: BTreeMap::from([("eu-normal-alliance".to_string(), house)]), ..Default::default() };
        let (houses, days) = sell_counts(&state);
        assert_eq!((houses, days), (vec![vec![(24, 0.5, 10, 6)]], 1));
    }

    #[test]
    fn a_long_history_gives_the_forecast_table() {
        let (index, _current, history) = capital_sources::marketdata::synthetic(60, 40, 1_797_811_200);
        let r = measure(&index, Some(&history), None, 0, "2026-12-21T04:00:00Z".into());
        let one = r.forecast.rows.iter().find(|row| row.group == 1 && row.said == 0.80).unwrap();
        assert!(one.cases > 0 && one.items > 0, "{one:?}");
        assert!(one.came > 0.0 && one.came <= 1.0);
    }
}
