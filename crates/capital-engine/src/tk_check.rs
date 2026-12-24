//! The check of the measured sales on real data (`capital backtest --source
//! tk`): a sample of a house's most traded items read from
//! auctionhouse.tk.gg (720 hours and the daily candles of each, one at a
//! time and spaced, kept in a cache folder so a second run asks for
//! nothing), put in a database of its own as 30 days of hourly overviews
//! would have left it (the sample is that database's whole market), and the
//! app's own tests run on it: the forecasts against "the price stays", the
//! price bands' coverage, the weekly rhythm with its sales by day, the
//! liquidity's chance of selling (Brier) with the hours' sales measured,
//! and the chance from the hourly sales against it on held-out days (the
//! product's daily gate); and the sales a day measured at the house
//! against the region's estimate sized to it.

use std::collections::{BTreeMap, HashMap, HashSet};
use std::path::Path;

use serde::Serialize;

use capital_core::auctions::{MarketSnapshot, PriceQuote, SourceKind};
use capital_core::backtest::supply::{self, Hour, HourlyHouse, SupplyReport, SupplySpec};
use capital_core::backtest::{BacktestReport, BacktestSpec};
use capital_core::item::ItemInfo;
use capital_core::liquidity::sales::SalesOddsTest;
use capital_core::liquidity::LiquidityBacktest;
use capital_core::market::MarketKey;
use capital_core::recipe::Recipe;
use capital_core::weekly::{self, RhythmGate, SalesShares};
use capital_core::stats::PricePoint;
use capital_core::{ItemId, Timestamp, DAY};
use capital_sources::tk::{self, hour_of, ItemHistory, Overview, Tk};
use capital_sources::umbral::Umbral;
use capital_store::{HistoryRow, TK_SOURCE};

use crate::calibrate::CalibrationReport;
use crate::{Engine, EngineError, Result};

/// Units a product must have sold in the overview's 24 hours to be in the
/// supply test's sample: at the player's share of the sales (10 %), fewer
/// give no craft.
pub const SUPPLY_MIN_SOLD: u64 = 10;

/// The check of the partial pooling on a sample ([`Engine::pooling_check`]).
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct PoolingCheck {
    /// The 7-day forecast's spread pooled toward its category's, with the
    /// days of prices each forecast is given (`None`: all it has).
    pub spread: Vec<(Option<i64>, capital_core::backtest::pool::SpreadGate)>,
    /// The sales a day of an item seen for a few hours, pooled.
    pub sales: capital_core::backtest::pool::SalesGate,
}

/// The days of prices the check gives the forecasts: all they have, then
/// two weeks and ten days, as items new at the house would have.
pub const POOLING_HISTORIES: [Option<i64>; 3] = [None, Some(14), Some(10)];

/// A house's sample: its overview and the histories of its items.
#[derive(Clone, Debug)]
pub struct TkSample {
    pub market: MarketKey,
    pub key: String,
    pub overview: Overview,
    pub histories: Vec<ItemHistory>,
    /// Items asked for, read from the cache, downloaded, missing.
    pub asked: usize,
    pub cached: usize,
    pub downloaded: usize,
    pub missing: usize,
}

/// The sales a day measured at the house against the region's estimate.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct SalesComparison {
    /// Items listed, and those with a measured figure (24 hours).
    pub listed: usize,
    pub measured: usize,
    /// Of those, the ones the price feed also estimates, and the ones it
    /// has no estimate for.
    pub with_estimate: usize,
    pub without_estimate: usize,
    /// Measured 0 in the 24 hours where the estimate says it sells.
    pub measured_zero: usize,
    /// The units measured over the units estimated, every item with an
    /// estimate (measured 0 included).
    pub units_ratio_all: Option<f64>,
    /// The same with the confirmed units only (partial fills and what went
    /// below them: a floor of the floor).
    pub sure_ratio_all: Option<f64>,
    /// Measured over estimate, items with both above zero: quartiles,
    /// share within a factor of 2, share where the estimate is higher; and
    /// the units of all of them over the units estimated.
    pub both: usize,
    pub ratio_p25: Option<f64>,
    pub ratio_median: Option<f64>,
    pub ratio_p75: Option<f64>,
    pub within_two: f64,
    pub estimate_higher: f64,
    pub units_ratio: Option<f64>,
    /// The same on the sample's items, measured over its last 7 days.
    pub sample_both: usize,
    pub sample_ratio_median: Option<f64>,
    pub sample_within_two: f64,
    /// The estimate in use is the feed's figure sized to the house by its
    /// listings (`house_factor`), when the sizes were read.
    pub house_factor: Option<f64>,
}

/// What `capital backtest --source tk` found.
#[derive(Clone, Debug, Default, Serialize)]
pub struct TkValidation {
    pub market: String,
    pub key: String,
    /// Items with a history, hourly price points, hours of sales observed,
    /// the first and last hour, when the site's current rules began.
    pub items: usize,
    pub price_points: usize,
    pub sales_hours: usize,
    pub first: Option<Timestamp>,
    pub last: Option<Timestamp>,
    pub method_since: Option<Timestamp>,
    pub daily: BacktestReport,
    pub hourly: BacktestReport,
    pub calibration: CalibrationReport,
    /// The rhythm's gate as the app measures it (weeks after the raids
    /// opened tested), and with every week tested; the items of its group.
    pub rhythm: RhythmGate,
    pub rhythm_every_week: RhythmGate,
    pub rhythm_items: usize,
    pub raid_opened: Option<Timestamp>,
    /// Complete raid weeks of hourly sales measured, the group's items with
    /// a share of their own, the group's shares; the same from the daily
    /// candles.
    pub sales_weeks: usize,
    pub own_shares: usize,
    pub group_shares: Option<SalesShares>,
    pub candle_weeks: usize,
    pub candle_own_shares: usize,
    pub candle_group_shares: Option<SalesShares>,
    /// The liquidity test with the sales a day measured, and with the
    /// hours' sales measured in the replays.
    pub liquidity: LiquidityBacktest,
    pub liquidity_hourly: Option<LiquidityBacktest>,
    /// The test of the chance of selling from the hourly sales against the
    /// rule and the base rate, day by day on held-out days, with the
    /// duration rule's table under each (the product's daily gate).
    pub sales_odds: Option<SalesOddsTest>,
    /// The sales of each hour of the day (UTC) measured, as a factor of the
    /// mean, and their correlation with the rhythm the app assumes.
    pub sales_by_hour: Vec<f64>,
    pub rhythm_correlation: Option<f64>,
    pub comparison: SalesComparison,
}

fn quantile(v: &[f64], q: f64) -> Option<f64> {
    if v.is_empty() {
        return None;
    }
    let mut v = v.to_vec();
    v.sort_by(|a, b| a.total_cmp(b));
    let i = ((v.len() - 1) as f64 * q).round() as usize;
    Some(v[i])
}

fn pearson(a: &[f64], b: &[f64]) -> Option<f64> {
    let n = a.len().min(b.len());
    if n < 3 {
        return None;
    }
    let (ma, mb) = (a.iter().sum::<f64>() / n as f64, b.iter().sum::<f64>() / n as f64);
    let (mut ab, mut aa, mut bb) = (0.0, 0.0, 0.0);
    for i in 0..n {
        ab += (a[i] - ma) * (b[i] - mb);
        aa += (a[i] - ma).powi(2);
        bb += (b[i] - mb).powi(2);
    }
    (aa > 0.0 && bb > 0.0).then(|| ab / (aa * bb).sqrt())
}

/// Ratios of measured over estimated, items with both above zero.
fn ratios(pairs: &[(f64, f64)]) -> (usize, Option<f64>, Option<f64>, Option<f64>, f64, f64) {
    let r: Vec<f64> = pairs.iter().filter(|(m, e)| *m > 0.0 && *e > 0.0).map(|(m, e)| m / e).collect();
    let n = r.len();
    let share = |f: &dyn Fn(f64) -> bool| if n > 0 { r.iter().filter(|x| f(**x)).count() as f64 / n as f64 } else { 0.0 };
    (n, quantile(&r, 0.25), quantile(&r, 0.5), quantile(&r, 0.75), share(&|x| (0.5..=2.0).contains(&x)), share(&|x| x < 1.0))
}

impl Engine {
    /// The sample of `market`: the overview and the `n` items with the most
    /// copper traded over its 24 hours (one unit sold at least), 720 hours
    /// each; with `recipes`, also the products of those recipes that sold
    /// [`SUPPLY_MIN_SOLD`] units or more in the 24 hours (fewer give no
    /// craft at the player's share) and their materials listed at the
    /// house (the supply test). Read from `cache` when there
    /// (`markets.json`, `<key>/overview.json`, `<key>/item-<id>.json`),
    /// else downloaded one at a time, spaced, and kept there.
    pub fn tk_sample(&self, market: &MarketKey, n: usize, cache: Option<&Path>, recipes: &[Recipe]) -> Result<TkSample> {
        let settings = self.settings()?;
        let key = tk::market_key(market, &settings.house_map).ok_or_else(|| EngineError::Invalid(format!("auctionhouse.tk.gg has no house for {market}")))?;
        let source = Tk::new(self.http.as_ref());
        let dir = cache.map(|c| c.join(&key));
        if let Some(d) = &dir {
            std::fs::create_dir_all(d).map_err(|e| EngineError::Io(e.to_string()))?;
        }
        let read = |p: &Path| std::fs::read(p).ok();
        let write = |p: &Path, body: &[u8]| -> Result<()> {
            let tmp = p.with_extension("part");
            std::fs::write(&tmp, body).and_then(|_| std::fs::rename(&tmp, p)).map_err(|e| EngineError::Io(e.to_string()))
        };
        let overview_path = dir.as_ref().map(|d| d.join("overview.json"));
        let body = match overview_path.as_deref().and_then(read) {
            Some(b) => b,
            None => {
                let snapshot = source.fetch_markets()?.into_iter().find(|h| h.key == key).and_then(|h| h.snapshot);
                let b = source.overview_body(&key, snapshot)?;
                if let Some(p) = &overview_path {
                    write(p, &b)?;
                }
                b
            }
        };
        let overview = tk::parse_overview(&body, &key)?;
        let mut picks: Vec<&tk::OverviewItem> = overview.items.iter().filter(|i| i.sold_24h.unwrap_or(0) >= 1).collect();
        picks.sort_by(|a, b| b.value_24h.unwrap_or(0).cmp(&a.value_24h.unwrap_or(0)).then(a.id.cmp(&b.id)));
        picks.truncate(n);
        // The plan's items: the products that sell, and their materials.
        let by_id: HashMap<ItemId, &tk::OverviewItem> = overview.items.iter().map(|i| (i.id, i)).collect();
        let mut wanted: HashSet<ItemId> = HashSet::new();
        for r in recipes.iter().filter(|r| by_id.get(&r.product_id).is_some_and(|i| i.sold_24h.unwrap_or(0) >= SUPPLY_MIN_SOLD)) {
            wanted.insert(r.product_id);
            wanted.extend(r.reagents.iter().map(|g| g.item_id).filter(|m| by_id.get(m).is_some_and(|i| i.listed > 0 || i.sold_24h.unwrap_or(0) > 0)));
        }
        let chosen: HashSet<ItemId> = picks.iter().map(|i| i.id).collect();
        let mut extra: Vec<&tk::OverviewItem> = wanted.iter().filter(|id| !chosen.contains(id)).filter_map(|id| by_id.get(id).copied()).collect();
        extra.sort_by(|a, b| b.value_24h.unwrap_or(0).cmp(&a.value_24h.unwrap_or(0)).then(a.id.cmp(&b.id)));
        picks.extend(extra);
        let mut sample = TkSample { market: market.clone(), key: key.clone(), overview: overview.clone(), histories: Vec::new(), asked: picks.len(), cached: 0, downloaded: 0, missing: 0 };
        for it in picks {
            let path = dir.as_ref().map(|d| d.join(format!("item-{}.json", it.id)));
            let body = match path.as_deref().and_then(read) {
                Some(b) => {
                    sample.cached += 1;
                    b
                }
                None => {
                    crate::tk::pace();
                    match source.item_body(&key, it.id, tk::MAX_HOURS, Some(overview.taken_at)) {
                        Ok(b) => {
                            if let Some(p) = &path {
                                write(p, &b)?;
                            }
                            sample.downloaded += 1;
                            b
                        }
                        Err(capital_sources::SourceError::Status { status: 404, .. }) => {
                            sample.missing += 1;
                            continue;
                        }
                        Err(e) => return Err(e.into()),
                    }
                }
            };
            match tk::parse_item(&body, &key, it.id) {
                Ok(h) => sample.histories.push(h),
                Err(_) => sample.missing += 1,
            }
        }
        Ok(sample)
    }

    /// The region's sales a day for a house as the app estimates them
    /// without measuring: the price feed's figure sized to the house by its
    /// listings. Two requests to the feed (its items, the sizes of the
    /// houses).
    pub fn regional_sales(&self, market: &MarketKey) -> Result<(HashMap<ItemId, f64>, Option<f64>)> {
        let settings = self.settings()?;
        let umbral = Umbral::new(self.http.as_ref());
        let fetched = match umbral.fetch_market(market, &settings.house_map)? {
            capital_sources::MarketFetch::Fetched(f) => f,
            capital_sources::MarketFetch::NotModified => return Ok((HashMap::new(), None)),
        };
        let factor = umbral.fetch_house_sizes(market.region).ok().and_then(|sizes| {
            let id = settings.house_map.get(&market.ruleset)?.house_id(market.house);
            capital_sources::umbral::house_factor(&sizes, id)
        });
        let est = fetched.snapshot.quotes.iter().filter(|q| q.is_base()).filter_map(|q| Some((q.item_id, q.sold_per_day? * factor.unwrap_or(1.0)))).collect();
        Ok((est, factor))
    }

    /// Puts a sample in this database as 30 days of hourly overviews would
    /// have left it, its items being the whole market here: the catalogue
    /// from the overview, the hours of sales of the items (the hours of the
    /// site's current rules), the latest prices with the sales a day
    /// measured over the last 7 days, the hourly asks, the daily candles.
    /// For a database of its own only: in the app's, the sample would
    /// read as the whole house. Returns the time of its last hour.
    pub fn import_tk_sample(&self, sample: &TkSample) -> Result<Timestamp> {
        let market = &sample.market;
        let now = sample.histories.iter().filter_map(|h| h.hours.last().map(|p| p.at)).chain([sample.overview.taken_at]).max().unwrap_or(0) + 60;
        let infos: Vec<_> = sample.overview.items.iter().filter_map(|i| i.info.clone()).collect();
        self.db().upsert_items(&infos, now)?;
        let mut hours: HashSet<Timestamp> = HashSet::new();
        let mut rows = Vec::new();
        for h in &sample.histories {
            let since = h.method_since.unwrap_or(i64::MIN);
            for p in h.hours.iter().filter(|p| p.at >= since) {
                if let Some(sold) = p.sold {
                    let at = hour_of(p.at);
                    hours.insert(at);
                    rows.push((h.item_id, at, sold, p.value.unwrap_or(0)));
                }
            }
        }
        let mut hours: Vec<Timestamp> = hours.into_iter().collect();
        hours.sort_unstable();
        self.db().record_hourly_sales(market, TK_SOURCE, &hours, &rows)?;
        let rates = self.db().sales_observation(market, now - 7 * DAY)?.1;
        let sampled: HashSet<ItemId> = sample.histories.iter().map(|h| h.item_id).collect();
        let quotes: Vec<PriceQuote> = sample
            .overview
            .items
            .iter()
            .filter(|i| sampled.contains(&i.id))
            .filter_map(|i| {
                let ask = i.ask?;
                let sold = Some(rates.get(&i.id).copied().unwrap_or(0.0));
                Some(PriceQuote {
                    item_id: i.id,
                    variant: String::new(),
                    min_buyout: ask,
                    market_value: ask,
                    median: i.median.unwrap_or(ask),
                    quantity: i.listed,
                    auctions: i.listings,
                    sold_per_day: sold,
                    change_24h: None,
                    sale_rate: None,
                    avg_sale: i.price_paid(),
                    depth: Vec::new(),
                })
            })
            .collect();
        let snapshot = MarketSnapshot { market: market.clone(), source: SourceKind::Import, taken_at: hour_of(sample.overview.taken_at), quotes };
        self.db().insert_snapshot(&snapshot, now)?;
        for h in &sample.histories {
            let asks: Vec<(ItemId, HistoryRow)> = h
                .hours
                .iter()
                .filter_map(|p| Some((h.item_id, HistoryRow { at: hour_of(p.at), min_buyout: p.ask?, market_value: p.ask?, quantity: p.listed.unwrap_or(0) })))
                .collect();
            let mut db = self.db();
            db.fill_history(market, TK_SOURCE, &asks, 3_600)?;
            db.put_tk_daily(market, h.item_id, &h.daily)?;
        }
        Ok(now)
    }

    /// The cells of the bands' fit ([`capital_core::backtest::bands`]) from
    /// samples already kept in cache folders (`…/<key>`, no request made):
    /// each folder's `item-<id>.json` read, the folders of one house (the
    /// same key) merged hour by hour (the first ask of an hour kept), each
    /// house forecast walk-forward on the grid of `spec`. The houses'
    /// names (their keys) beside.
    pub fn band_cells(dirs: &[std::path::PathBuf], spec: &BacktestSpec) -> Result<(Vec<capital_core::backtest::pool::SpreadCell>, Vec<String>)> {
        let mut by_house: BTreeMap<String, BTreeMap<ItemId, BTreeMap<Timestamp, i64>>> = BTreeMap::new();
        for dir in dirs {
            let key = dir.file_name().and_then(|n| n.to_str()).unwrap_or_default().to_string();
            let house = by_house.entry(key.clone()).or_default();
            let entries = std::fs::read_dir(dir).map_err(|e| EngineError::Io(format!("{}: {e}", dir.display())))?;
            for entry in entries.flatten() {
                let name = entry.file_name().to_string_lossy().into_owned();
                let Some(id) = name.strip_prefix("item-").and_then(|n| n.strip_suffix(".json")).and_then(|n| n.parse::<ItemId>().ok()) else { continue };
                let Ok(body) = std::fs::read(entry.path()) else { continue };
                let Ok(h) = tk::parse_item(&body, &key, id) else { continue };
                let hours = house.entry(id).or_default();
                for p in &h.hours {
                    if let Some(ask) = p.ask.filter(|a| *a > 0) {
                        hours.entry(hour_of(p.at)).or_insert(ask);
                    }
                }
            }
        }
        let names: Vec<String> = by_house.keys().cloned().collect();
        let houses: Vec<(String, BTreeMap<ItemId, Vec<PricePoint>>)> = by_house
            .into_iter()
            .map(|(k, items)| (k, items.into_iter().map(|(id, hours)| (id, hours.into_iter().map(|(at, price)| PricePoint { at, price }).collect())).collect()))
            .collect();
        let other = |_: ItemId| capital_core::pool::OTHER.to_string();
        Ok((capital_core::backtest::pool::spread_cells(&houses, &other, spec, None), names))
    }

    /// The check of the partial pooling ([`capital_core::backtest::pool`])
    /// on a sample put in this database ([`Engine::import_tk_sample`]): its
    /// items' categories are the site's (class and subclass), their prices
    /// the hourly asks, their sales the measured hours (from the house's
    /// current way of counting them).
    pub fn pooling_check(&self, sample: &TkSample, now: Timestamp) -> Result<PoolingCheck> {
        use capital_core::backtest::pool::{hourly_slots, sales_gate, spread_cells, spread_gate};
        let market = &sample.market;
        let series = self.db().market_value_series(market, now - 400 * DAY)?;
        let categories: HashMap<ItemId, String> = sample
            .overview
            .items
            .iter()
            .filter_map(|i| i.info.as_ref().map(|f| (i.id, capital_core::pool::category(f.class_name.as_deref(), f.subclass_name.as_deref()))))
            .collect();
        let category = |id: ItemId| categories.get(&id).cloned().unwrap_or_else(|| capital_core::pool::OTHER.to_string());
        let houses = vec![(market.id(), series)];
        let spec = BacktestSpec::daily();
        let spread = POOLING_HISTORIES.iter().map(|h| (*h, spread_gate(&spread_cells(&houses, &category, &spec, *h)))).collect();
        let from = sample.histories.iter().filter_map(|h| h.hours.first().map(|p| hour_of(p.at))).min().unwrap_or(0);
        let to = sample.histories.iter().filter_map(|h| h.hours.last().map(|p| hour_of(p.at))).max().unwrap_or(from);
        let hours = ((to - from) / 3_600 + 1).max(0) as usize;
        let sales: BTreeMap<ItemId, Vec<Option<u64>>> = sample
            .histories
            .iter()
            .map(|h| {
                let since = h.method_since.unwrap_or(i64::MIN);
                let points: Vec<(Timestamp, Option<u64>)> = h.hours.iter().filter(|p| p.at >= since).map(|p| (hour_of(p.at), p.sold)).collect();
                (h.item_id, hourly_slots(&points, from, hours))
            })
            .collect();
        Ok(PoolingCheck { spread, sales: sales_gate(&sales, &category) })
    }

    /// Runs the app's tests on a sample put in this database
    /// ([`Engine::import_tk_sample`]) and compares the sales measured with
    /// the region's estimate (`regional`, sized by `factor`).
    pub fn tk_validation(&self, sample: &TkSample, now: Timestamp, regional: &HashMap<ItemId, f64>, factor: Option<f64>) -> Result<TkValidation> {
        let market = &sample.market;
        let mut v = TkValidation { market: market.id(), key: sample.key.clone(), items: sample.histories.len(), ..Default::default() };
        v.method_since = sample.histories.iter().filter_map(|h| h.method_since).min();
        v.price_points = sample.histories.iter().map(|h| h.hours.iter().filter(|p| p.ask.is_some()).count()).sum();
        let (hours, sold) = self.db().hourly_sales(market, TK_SOURCE, 0)?;
        v.sales_hours = hours.len();
        v.first = sample.histories.iter().filter_map(|h| h.hours.first().map(|p| p.at)).min();
        v.last = sample.histories.iter().filter_map(|h| h.hours.last().map(|p| p.at)).max();

        // The forecasts against "the price stays".
        v.daily = self.backtest(market, &BacktestSpec::daily(), 400, now)?;
        v.hourly = self.backtest(market, &BacktestSpec::hourly(), 400, now)?;
        // The price bands' coverage.
        v.calibration = self.calibrate(market, now)?;
        // The weekly rhythm, and its sales by day measured.
        let reset = crate::events::next_reset(market.region, now);
        v.raid_opened = self.calendar().dated(market.region).iter().filter(|e| e.kind == "raid" && e.at <= now).map(|e| e.at).max();
        v.rhythm = self.measure_rhythm(market, now, &[], v.raid_opened)?;
        v.rhythm_every_week = self.measure_rhythm(market, now, &[], Some(0))?;
        let group = self.rhythm_items(market, now, &[])?;
        v.rhythm_items = group.len();
        let since = reset - 5 * weekly::WEEK;
        let shares = |scanned: &BTreeMap<i64, [f64; weekly::DAYS]>, by_item: &HashMap<ItemId, Vec<(Timestamp, u64)>>| {
            let own = group.iter().filter(|id| by_item.get(id).and_then(|s| weekly::sales_shares(s, scanned, reset)).is_some()).count();
            let mut sum: BTreeMap<Timestamp, u64> = BTreeMap::new();
            for id in &group {
                for (at, n) in by_item.get(id).into_iter().flatten() {
                    *sum.entry(*at).or_insert(0) += n;
                }
            }
            (own, weekly::sales_shares(&sum.into_iter().collect::<Vec<_>>(), scanned, reset))
        };
        {
            let db = self.db();
            let scanned = weekly::scanned_weeks(&db.scanned_by_day(market, since)?, reset, now);
            let by_day = db.sales_by_day(market, since)?;
            v.sales_weeks = scanned.len();
            (v.own_shares, v.group_shares) = shares(&scanned, &by_day);
            let (days, by_item) = db.tk_daily_sales(market, since)?;
            let scanned = weekly::scanned_weeks(&days, reset, now);
            v.candle_weeks = scanned.len();
            (v.candle_own_shares, v.candle_group_shares) = shares(&scanned, &by_item);
        }
        // The liquidity: the sales a day measured, then the hours' sales.
        v.liquidity = self.backtest_liquidity(market, 30, now)?;
        v.liquidity_hourly = self.backtest_liquidity_measured(market, 30, now)?;
        v.sales_odds = self.sales_odds_check(market, crate::liquidity::ODDS_DAYS, now, true)?;
        // The hours of the day the sales fall in, against the app's rhythm.
        let mut by_hour = [0.0f64; 24];
        let mut seen = [0usize; 24];
        for h in &hours {
            seen[(h.rem_euclid(DAY) / 3_600) as usize] += 1;
        }
        for (at, n) in sold.values().flatten() {
            by_hour[(at.rem_euclid(DAY) / 3_600) as usize] += *n as f64;
        }
        let rates: Vec<f64> = (0..24).map(|i| if seen[i] > 0 { by_hour[i] / seen[i] as f64 } else { 0.0 }).collect();
        let mean = rates.iter().sum::<f64>() / 24.0;
        if mean > 0.0 && seen.iter().all(|s| *s > 0) {
            v.sales_by_hour = rates.iter().map(|r| r / mean).collect();
            v.rhythm_correlation = pearson(&v.sales_by_hour, &capital_core::liquidity::RHYTHM);
        }

        // Measured against the region's estimate.
        let c = &mut v.comparison;
        c.house_factor = factor;
        c.listed = sample.overview.items.len();
        let mut pairs = Vec::new();
        let (mut units, mut estimated) = (0.0, 0.0);
        let (mut units_all, mut estimated_all, mut sure_all) = (0.0, 0.0, 0.0);
        for i in &sample.overview.items {
            let Some(m) = i.sold_24h else { continue };
            c.measured += 1;
            match regional.get(&i.id).copied().filter(|e| e.is_finite() && *e >= 0.0) {
                Some(e) => {
                    c.with_estimate += 1;
                    if m == 0 && e > 0.0 {
                        c.measured_zero += 1;
                    }
                    pairs.push((m as f64, e));
                    units_all += m as f64;
                    estimated_all += e;
                    sure_all += i.sure_24h.unwrap_or(0) as f64;
                    if m > 0 && e > 0.0 {
                        units += m as f64;
                        estimated += e;
                    }
                }
                None => c.without_estimate += 1,
            }
        }
        (c.both, c.ratio_p25, c.ratio_median, c.ratio_p75, c.within_two, c.estimate_higher) = ratios(&pairs);
        c.units_ratio = (estimated > 0.0).then_some(units / estimated);
        c.units_ratio_all = (estimated_all > 0.0).then_some(units_all / estimated_all);
        c.sure_ratio_all = (estimated_all > 0.0).then_some(sure_all / estimated_all);
        let week = self.db().sales_observation(market, now - 7 * DAY)?.1;
        let sample_pairs: Vec<(f64, f64)> = sample.histories.iter().filter_map(|h| Some((week.get(&h.item_id).copied().unwrap_or(0.0), *regional.get(&h.item_id)?))).collect();
        let (n, _, median, _, within, _) = ratios(&sample_pairs);
        (c.sample_both, c.sample_ratio_median, c.sample_within_two) = (n, median, within);
        Ok(v)
    }
}

/// A sample hour by hour, for the supply test: each item's ask, units
/// listed, units within 5 % of the ask and units sold (and confirmed), the
/// hours of the site's current rules counting as measured.
pub fn hourly_house(sample: &TkSample) -> HourlyHouse {
    let first = sample.histories.iter().filter_map(|h| h.hours.first().map(|p| hour_of(p.at))).min().unwrap_or(0);
    let last = sample.histories.iter().filter_map(|h| h.hours.last().map(|p| hour_of(p.at))).max().unwrap_or(first);
    let since = sample.histories.iter().filter_map(|h| h.method_since).min().unwrap_or(first);
    let mut house = HourlyHouse::new(sample.market.house, first, ((last - first) / 3_600 + 1).max(0) as usize, since);
    for h in &sample.histories {
        let method = h.method_since.unwrap_or(since);
        for p in &h.hours {
            let Some(ask) = p.ask.filter(|a| *a > 0) else { continue };
            let measured = p.at >= method;
            house.put(
                h.item_id,
                p.at,
                Hour { ask, listed: p.listed.unwrap_or(0), near: p.near.unwrap_or(0), sold: p.sold.filter(|_| measured), sure: p.sure.filter(|_| measured) },
            );
        }
    }
    house
}

/// The supply test on a sample ([`capital_core::backtest::supply`]): the
/// plan of the crafts made again at the end of each day, by the rule in
/// use and by the rules that weigh the units on sale, each batch sold
/// through the hours that followed. `items` is the catalogue (what
/// merchants sell and pay); the overview's descriptions fill the items it
/// lacks.
pub fn backtest_supply(sample: &TkSample, items: &[ItemInfo], recipes: &[Recipe], spec: &SupplySpec) -> SupplyReport {
    let mut all: HashMap<ItemId, ItemInfo> = items.iter().map(|i| (i.id, i.clone())).collect();
    for info in sample.overview.items.iter().filter_map(|i| i.info.as_ref()) {
        all.entry(info.id).and_modify(|i| i.merge_from(info)).or_insert_with(|| info.clone());
    }
    let items: Vec<ItemInfo> = all.into_values().collect();
    supply::supply(&hourly_house(sample), &items, recipes, spec)
}
