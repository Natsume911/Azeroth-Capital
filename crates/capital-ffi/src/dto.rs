//! Records exchanged with the front-ends. They are flat, display-oriented
//! views of the engine's types: enums travel as lowercase strings so the
//! contract stays stable when the core evolves, and money is always copper
//! (`i64`).

use std::collections::HashMap;

use capital_core::auctions::PriceQuote;
use capital_core::crafting::{CraftEvaluation, CraftWarning};
use capital_core::forecast::{Confidence, Direction, Forecast};
use capital_core::ledger::{ItemPnl, LedgerEntry, PnlReport};
use capital_core::planner::ProductionPlan;
use capital_core::portfolio::{PortfolioSummary, PositionValue};
use capital_core::pricing::PriceSource;
use capital_core::stats::SeriesStats;
use capital_core::trading::{FlipOpportunity, ReferenceKind};
use capital_engine as engine;
use capital_savedvars::MapPoint;

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct MarketId {
    pub region: String,
    pub ruleset: String,
    pub house: String,
}

/// A stretch of the computer's time zone: from `at` (Unix seconds), `seconds`
/// east of UTC.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ClockStretch {
    pub at: i64,
    pub seconds: i32,
}

#[derive(Clone, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct BattleNetCredentials {
    pub client_id: String,
    pub client_secret: String,
}

/// The secret never shows in debug output (logs, panics, test failures).
impl std::fmt::Debug for BattleNetCredentials {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("BattleNetCredentials").field("client_id", &self.client_id).field("client_secret", &"<redacted>").finish()
    }
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct AppSettings {
    pub region: String,
    pub ruleset: String,
    pub house: String,
    /// `auto`, `blizzard` or `umbral`.
    pub source: String,
    /// `conservative`, `undercut_min` or `market_value`.
    pub sell_strategy: String,
    /// `short`, `medium` or `long`.
    pub listing_duration: String,
    pub market_share: f64,
    pub planner_reserve: f64,
    pub planner_max_crafts: u32,
    pub flip_min_discount: f64,
    pub flip_min_sold_per_day: f64,
    /// What the score of a trade is made of (proportions; they are brought
    /// to add up to 1 where they are used).
    pub score_margin: f64,
    pub score_daily_return: f64,
    pub score_liquidity: f64,
    pub score_confidence: f64,
    pub score_time: f64,
    pub score_stability: f64,
    pub score_room: f64,
    pub faction_cut_bps: u32,
    pub neutral_cut_bps: u32,
    pub faction_deposit_bps: Vec<u32>,
    pub neutral_deposit_bps: Vec<u32>,
    pub wow_path: Option<String>,
    pub refresh_interval_minutes: u32,
    /// Days of market history kept (default 30).
    pub history_days: u32,
    pub notifications: bool,
    pub language: String,
    pub terms_acknowledged: bool,
    /// Times a day the player comes back to the auction house: 1, 2 or 3
    /// (0: not chosen). Used for the length of auctions until the addon
    /// has measured a week of play.
    pub sessions_per_day: u32,
    /// How much today's plan weighs its worst cases: `auto` (the app
    /// decides: the mean, while the profiles have not passed their test),
    /// `prudent`, `balanced` or `bold`.
    pub risk_profile: String,
    /// How much time today's plan may take once the addon has measured the
    /// sessions: `short`, `usual` or `long`.
    pub time_choice: String,
    /// The player's gold goal (copper) and its deadline (Unix time: the
    /// end of the chosen day); `None` for no goal. Also set by
    /// `set_goal`.
    #[serde(default)]
    pub goal_gold: Option<i64>,
    #[serde(default)]
    pub goal_deadline: Option<i64>,
    /// Sales measured per house by auctionhouse.tk.gg (on by default;
    /// turning it off forgets what it brought).
    #[serde(default = "yes")]
    pub tk_sales: bool,
    /// How much the pages show: `simple` (the default, for new and
    /// existing installs: Today as plain cards) or `advanced` (every
    /// figure). Any page can read it; only Today and a few lists change.
    #[serde(default = "simple")]
    pub detail_mode: String,
}

fn yes() -> bool {
    true
}

fn simple() -> String {
    "simple".into()
}

/// What an action, or a plan, is expected to bring: the median and the
/// band that holds eight cases in ten, the mean, the chance of a loss.
/// Copper. The band is there only when the house's tables passed their
/// test (`evidence` = `market`); otherwise only the mean, and the words
/// for why: `first_estimate`, `cannot_estimate`, `not_measured`.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct OutcomeInfo {
    pub p10: Option<i64>,
    pub p50: Option<i64>,
    pub p90: Option<i64>,
    pub mean: i64,
    /// The chance of losing gold, in tenths (0 to 10), with the band.
    pub loss_tenths: Option<u8>,
    /// `market` (a band from the house's own prices: "first estimate
    /// (market prices, N past batches)"), `first_estimate` (no band yet),
    /// `cannot_estimate`, `not_measured`.
    pub evidence: String,
    /// Cases the band rests on.
    pub cases: u32,
    /// The player's own results behind the band (`evidence` keeps its
    /// meaning): `""` none yet, `tuned` ("tuned on 43 of your batches":
    /// `own_cases` of `own_unit`, `batches`, `sales` or `auctions`),
    /// `checked` ("checked: 24 of 30 inside the range": `own_inside` of
    /// `own_cases`).
    #[serde(default)]
    pub own_level: String,
    #[serde(default)]
    pub own_cases: u32,
    #[serde(default)]
    pub own_inside: u32,
    #[serde(default)]
    pub own_unit: String,
}

impl From<&capital_core::outcome::Outcome> for OutcomeInfo {
    fn from(o: &capital_core::outcome::Outcome) -> Self {
        OutcomeInfo {
            p10: o.p10,
            p50: o.p50,
            p90: o.p90,
            mean: o.mean,
            loss_tenths: o.loss_tenths(),
            evidence: o.evidence.as_str().into(),
            cases: o.cases,
            own_level: o.own.level.as_str().into(),
            own_cases: o.own.cases,
            own_inside: o.own.inside,
            own_unit: o.own.unit.clone(),
        }
    }
}

fn outcome_info(o: &Option<capital_core::outcome::Outcome>) -> Option<OutcomeInfo> {
    o.as_ref().map(OutcomeInfo::from)
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct RefreshResult {
    pub market: String,
    pub source: String,
    /// `updated`, `not_modified` or `throttled`.
    pub outcome: String,
    pub next_allowed_at: Option<i64>,
    pub taken_at: Option<i64>,
    pub quotes: u32,
    pub items_learned: u32,
    pub sales_items: u32,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ImportResult {
    pub characters_updated: u32,
    pub characters_skipped_older: u32,
    pub ledger_new: u32,
    pub points: u32,
    pub recipes: u32,
    /// Farming sessions the addon measured, new or changed; sessions of the
    /// Yield addon imported for the first time.
    pub farm_sessions: u32,
    pub yield_sessions: u32,
    /// Enchanting services new to the app (each also a ledger entry).
    pub services: u32,
    /// Lines of the vendor flipping record new to the app (each sale to a
    /// merchant also a ledger entry).
    pub flips: u32,
    /// Raid nights the addon measured, new or grown since the last import.
    pub raid_nights: u32,
    pub warnings: Vec<String>,
    pub addon_version: Option<String>,
    pub client_build: Option<String>,
}

/// An item found by its name, for a form to pick from as one types.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ItemPick {
    pub item_id: u32,
    pub name: String,
    pub quality: Option<u8>,
    pub icon: Option<String>,
    /// What was typed is its whole name.
    pub exact: bool,
}

impl From<capital_engine::ItemPick> for ItemPick {
    fn from(i: capital_engine::ItemPick) -> Self {
        Self { item_id: i.item_id, name: i.name, quality: i.quality, icon: i.icon, exact: i.exact }
    }
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct MarketRow {
    pub item_id: u32,
    pub name: String,
    pub quality: Option<u8>,
    pub icon: Option<String>,
    pub min_buyout: i64,
    pub market_value: i64,
    pub median: i64,
    pub quantity: u64,
    pub auctions: u32,
    pub sold_per_day: Option<f64>,
    pub change_24h: Option<f64>,
    pub sparkline: Vec<i64>,
    pub watched: bool,
    pub liquidity: LiquidityInfo,
    /// Item class (`Trade Goods`, `Armor`, …), when known.
    pub category: Option<String>,
}

/// Turnover metrics of an item.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct LiquidityInfo {
    pub sold_per_day: Option<f64>,
    pub turnover_per_day: Option<i64>,
    pub days_of_supply: Option<f64>,
    /// `high`, `medium`, `low` or `unknown`.
    pub grade: String,
    /// Liquidity at the player's own price (`item_liquidity`; empty in the
    /// other places this record appears). Units sold an hour, and where the
    /// sales come from: `house` (seen selling here) or `regional` (the
    /// region's estimate sized to the house).
    pub per_hour: Option<f64>,
    pub sales_source: String,
    /// The same in words, for the card's sources line: seen at this house,
    /// measured here by auctionhouse.tk.gg (an estimate on gear and other
    /// non-commodities), or the region's estimate; empty elsewhere.
    #[serde(default)]
    pub sales_text: String,
    /// Hours between two undercuts; `hours` (the app's hourly prices) or
    /// `scans` (the addon's); none: not measured.
    pub undercut_every_hours: Option<f64>,
    pub undercut_source: Option<String>,
    /// Mean share of a 24-hour listing's hours at the front (nobody
    /// cheaper), and the hours of the item's own prices behind it (0: the
    /// usual share).
    pub front_share: Option<f64>,
    pub front_hours: u32,
    /// The lot the figures are for and the hours it takes.
    pub lot: Option<u64>,
    pub lot_hours: Option<f64>,
    /// The length to list it for and how soon it sells.
    pub sell: Option<SellAdviceInfo>,
}

/// How a lot is best sold: the length of auction, how soon it sells, and
/// what each length nets.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct SellAdviceInfo {
    /// 2, 8 or 24.
    pub duration_hours: u32,
    /// The chance that listing sells the lot, in tenths (0 to 10).
    pub p_first_tenths: u8,
    /// Hours the lot is expected to take.
    pub hours_p50: Option<f64>,
    /// Net per unit at 2, 8 and 24 hours (copper; deposits lost counted).
    pub net_per_unit: Vec<i64>,
    /// `within_day`, `two_or_three` or `slow`.
    pub speed: String,
    /// `best`, `tie_longer` (within 2 % of the margin: the longer) or
    /// `not_worth` (no length nets anything).
    pub reason: String,
    /// Sessions a day it assumed, and where that comes from: `measured`,
    /// `setting` or `default`.
    pub sessions: u32,
    pub sessions_source: String,
    /// Own auctions the chance was corrected on: "tuned on N of your
    /// auctions" (0: "first estimate", the market's figures alone).
    pub tuned_on: u32,
    /// Where the chance comes from: `auctions` (this house's own auctions
    /// followed hour by hour by the Battle.net scans, for a length whose
    /// test they passed) or `houses` (real auctions followed at every house); the
    /// auctions of the lot's cell when from auctions; whether the hours of
    /// sale were measured on the house; and the segment of the liquidity
    /// card's source line, joined to the others with " · ", in the app's
    /// language.
    pub odds_source: String,
    pub odds_cases: u32,
    pub sale_hours: bool,
    pub odds_text: String,
}

impl From<&engine::SellAdvice> for SellAdviceInfo {
    fn from(a: &engine::SellAdvice) -> Self {
        SellAdviceInfo {
            duration_hours: a.duration_hours,
            p_first_tenths: (a.p_first * 10.0).round().clamp(0.0, 10.0) as u8,
            hours_p50: a.hours_p50,
            net_per_unit: a.net_per_unit.to_vec(),
            speed: a.speed.as_str().into(),
            reason: a.reason.as_str().into(),
            sessions: a.sessions,
            tuned_on: a.tuned_on,
            odds_source: a.odds_source.clone(),
            odds_cases: a.odds_cases,
            sale_hours: a.sale_hours,
            odds_text: a.odds_text.clone(),
            sessions_source: match a.sessions_source {
                engine::SessionsSource::Measured => "measured",
                engine::SessionsSource::Setting => "setting",
                engine::SessionsSource::Default => "default",
            }
            .into(),
        }
    }
}

/// The record of the player's own results (the last 30 days).
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct TrackRecordInfo {
    pub from: i64,
    pub auctions: u32,
    pub closed: u32,
    pub open: u32,
    /// `few` (under 10 ended: say only how many), `counts` (10 to 29: the
    /// counts, no verdict), `sentences` (30 and more: the sentences, each
    /// beside what is normal).
    pub level: String,
    /// By length of auction: 2, 8, 24 hours.
    pub by_duration: Vec<DurationRecordInfo>,
    pub deposits_lost: i64,
    pub advice: u32,
    pub advice_closed: u32,
    pub advice_open: u32,
    /// Lots said to sell within the day, how many did, and what is normal
    /// for that many (5th to 95th percentile if the words were right 8
    /// times in 10).
    pub said_within_day: u32,
    pub came_true: u32,
    pub normal_low: u32,
    pub normal_high: u32,
    /// Median of the price paid over the price advised, and its cases.
    pub price_realised: Option<f64>,
    pub price_cases: u32,
    /// Brier score of the chance of selling out, and its cases.
    pub sell_brier: Option<f64>,
    pub sell_cases: u32,
    /// The same score split: reliability (lower is better), resolution
    /// (higher is better), uncertainty; and the table of five classes.
    #[serde(default)]
    pub sell_reliability: Option<f64>,
    #[serde(default)]
    pub sell_resolution: Option<f64>,
    #[serde(default)]
    pub sell_uncertainty: Option<f64>,
    #[serde(default)]
    pub sell_table: Vec<ReliabilityRowInfo>,
    /// Closed batches of crafts with the range given: inside, below,
    /// above; what is normal for that many; the count at or under which
    /// the ranges are too narrow, and whether it went off.
    #[serde(default)]
    pub batches: u32,
    #[serde(default)]
    pub batches_inside: u32,
    #[serde(default)]
    pub batches_below: u32,
    #[serde(default)]
    pub batches_above: u32,
    #[serde(default)]
    pub batches_normal_low: u32,
    #[serde(default)]
    pub batches_normal_high: u32,
    #[serde(default)]
    pub alarm_at: Option<u32>,
    #[serde(default)]
    pub narrow_alarm: bool,
    /// `few`, `counts` or `sentences` for the batches; batches still on
    /// sale (not counted).
    #[serde(default)]
    pub batches_level: String,
    #[serde(default)]
    pub batches_open: u32,
    /// Profit realised over expected with its 90 % interval; "in line"
    /// when the interval holds 1.
    #[serde(default)]
    pub profit_ratio: Option<f64>,
    #[serde(default)]
    pub profit_low: Option<f64>,
    #[serde(default)]
    pub profit_high: Option<f64>,
    #[serde(default)]
    pub profit_cases: u32,
    #[serde(default)]
    pub profit_in_line: Option<bool>,
    /// The tuning on the player's results, step by step.
    #[serde(default)]
    pub tuning: Vec<TuningLineInfo>,
    /// The record in sentences (app's language), by the rules of what it
    /// may say; the one line for Today; the batches still open.
    #[serde(default)]
    pub sentences: Vec<String>,
    #[serde(default)]
    pub today_line: String,
    #[serde(default)]
    pub open_text: Option<String>,
    /// The app's plan against a naive plan on paper, once measured.
    #[serde(default)]
    pub paper: Option<PaperRecordInfo>,
}

/// One class of the reliability table of the chance of selling.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ReliabilityRowInfo {
    pub low: f64,
    pub high: f64,
    pub cases: u32,
    /// Mean chance said, and how often it came true.
    pub said: f64,
    pub came: f64,
}

/// One step of the tuning on the player's own results.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct TuningLineInfo {
    /// `psi` (the price you are paid), `width` (of the ranges), `sell`
    /// (the chance of selling), `minutes` (per action).
    pub param: String,
    /// `in_use`, `few`, `unproven`, `reverted`; `measured` for minutes.
    pub state: String,
    pub value: f64,
    pub prior: f64,
    pub cases: u32,
    pub from: u32,
    /// Mean losses of the starting estimate and of the tuning on the
    /// results scored by both (lower is better), and how many.
    pub prior_score: f64,
    pub tuned_score: f64,
    pub scored: u32,
    /// In the app's language.
    pub text: String,
}

/// The app's plan against a naive one on paper (the last 30 days of the
/// market's prices).
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct PaperRecordInfo {
    pub at: i64,
    pub market: String,
    pub budget: i64,
    pub first_day: Option<i64>,
    pub last_day: Option<i64>,
    pub lines: Vec<PaperLineInfo>,
    /// "On your market's prices of the last 30 days, ..." (empty under
    /// ten days).
    pub text: String,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct PaperLineInfo {
    /// `market`, `asked`, `asked_within_sales` (the sentence's).
    pub reading: String,
    pub days: u32,
    pub app_better: u32,
    pub app_mean: f64,
    pub naive_mean: f64,
    pub diff: f64,
    pub diff_low: f64,
    pub diff_high: f64,
}

impl From<engine::paper::PaperRecord> for PaperRecordInfo {
    fn from(p: engine::paper::PaperRecord) -> Self {
        PaperRecordInfo {
            at: p.at,
            market: p.market,
            budget: p.budget,
            first_day: p.first_day,
            last_day: p.last_day,
            lines: p
                .lines
                .into_iter()
                .map(|l| PaperLineInfo { reading: l.reading, days: l.days, app_better: l.app_better, app_mean: l.app_mean, naive_mean: l.naive_mean, diff: l.diff, diff_low: l.diff_low, diff_high: l.diff_high })
                .collect(),
            text: p.text,
        }
    }
}

impl From<engine::tuning::TuningLine> for TuningLineInfo {
    fn from(l: engine::tuning::TuningLine) -> Self {
        TuningLineInfo {
            param: l.param,
            state: l.state,
            value: l.value,
            prior: l.prior,
            cases: l.cases,
            from: l.from,
            prior_score: l.prior_score,
            tuned_score: l.tuned_score,
            scored: l.scored,
            text: l.text,
        }
    }
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct DurationRecordInfo {
    pub hours: u32,
    pub posted: u32,
    pub sold: u32,
    /// Sold in part, the rest expired.
    pub partly: u32,
    pub expired: u32,
    pub cancelled: u32,
    pub open: u32,
    pub deposits_lost: i64,
}

impl From<engine::TrackRecord> for TrackRecordInfo {
    fn from(r: engine::TrackRecord) -> Self {
        TrackRecordInfo {
            from: r.from,
            auctions: r.auctions,
            closed: r.closed,
            open: r.open,
            level: r.level,
            by_duration: r
                .by_duration
                .iter()
                .map(|d| DurationRecordInfo { hours: d.hours, posted: d.posted, sold: d.sold, partly: d.partly, expired: d.expired, cancelled: d.cancelled, open: d.open, deposits_lost: d.deposits_lost })
                .collect(),
            deposits_lost: r.deposits_lost,
            advice: r.advice,
            advice_closed: r.advice_closed,
            advice_open: r.advice_open,
            said_within_day: r.said_within_day,
            came_true: r.came_true,
            normal_low: r.normal_low,
            normal_high: r.normal_high,
            price_realised: r.price_realised,
            price_cases: r.price_cases,
            sell_brier: r.sell_brier,
            sell_cases: r.sell_cases,
            sell_reliability: r.sell_reliability,
            sell_resolution: r.sell_resolution,
            sell_uncertainty: r.sell_uncertainty,
            sell_table: r.sell_table.into_iter().map(|t| ReliabilityRowInfo { low: t.low, high: t.high, cases: t.cases, said: t.said, came: t.came }).collect(),
            batches: r.batches,
            batches_inside: r.batches_inside,
            batches_below: r.batches_below,
            batches_above: r.batches_above,
            batches_normal_low: r.batches_normal_low,
            batches_normal_high: r.batches_normal_high,
            alarm_at: r.alarm_at,
            narrow_alarm: r.narrow_alarm,
            batches_level: r.batches_level,
            batches_open: r.batches_open,
            profit_ratio: r.profit_ratio,
            profit_low: r.profit_low,
            profit_high: r.profit_high,
            profit_cases: r.profit_cases,
            profit_in_line: r.profit_in_line,
            tuning: r.tuning.into_iter().map(TuningLineInfo::from).collect(),
            sentences: r.sentences,
            today_line: r.today_line,
            open_text: r.open_text,
            paper: r.paper.map(PaperRecordInfo::from),
        }
    }
}

impl From<engine::ItemLiquidity> for LiquidityInfo {
    fn from(l: engine::ItemLiquidity) -> Self {
        let grade = match l.sold_per_day {
            None => "unknown",
            Some(s) if s >= 20.0 => "high",
            Some(s) if s >= 2.0 => "medium",
            Some(_) => "low",
        };
        LiquidityInfo {
            sold_per_day: l.sold_per_day,
            turnover_per_day: None,
            days_of_supply: None,
            grade: grade.into(),
            per_hour: l.per_hour,
            sales_source: l.sales_source,
            sales_text: l.sales_text,
            undercut_every_hours: l.undercut_every_hours,
            undercut_source: l.undercut_source,
            front_share: Some(l.front_share),
            front_hours: l.front_hours,
            lot: Some(l.lot),
            lot_hours: l.lot_hours,
            sell: l.advice.as_ref().map(SellAdviceInfo::from),
        }
    }
}

/// How the forecasts and the sale price would have done on a market's own
/// history (`capital backtest`): per horizon, the forecast's error against
/// "the price stays where it is" and the bands' hold.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct BacktestReport {
    /// 86 400 (daily) or 3 600 (hourly).
    pub step_secs: i64,
    pub items: u32,
    pub forecasts: u32,
    pub declined: u32,
    pub first_origin: Option<i64>,
    pub last_target: Option<i64>,
    pub horizons: Vec<HorizonScoreInfo>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct HorizonScoreInfo {
    /// Steps ahead (days or hours).
    pub horizon: u32,
    pub cells: u32,
    pub origins: u32,
    /// Mean absolute log error of "the price stays" (0.10: about 10 % off).
    pub naive_mae: Option<f64>,
    /// Summed errors over those of "the price stays" (under 1 is better),
    /// with the 95 % interval resampling the items.
    pub forecast_vs_naive: Option<f64>,
    pub forecast_vs_naive_low: Option<f64>,
    pub forecast_vs_naive_high: Option<f64>,
    pub median_vs_naive: Option<f64>,
    pub mix_vs_naive: Option<f64>,
    /// The sale price trades and liquidation values count on.
    pub sale_vs_naive: Option<f64>,
    /// Share of the actual prices inside the 80 % and 95 % bands.
    pub coverage80: f64,
    pub coverage95: f64,
}

impl From<capital_core::backtest::BacktestReport> for BacktestReport {
    fn from(r: capital_core::backtest::BacktestReport) -> Self {
        BacktestReport {
            step_secs: r.step_secs,
            items: r.items as u32,
            forecasts: r.forecasts as u32,
            declined: r.declined as u32,
            first_origin: r.first_origin,
            last_target: r.last_target,
            horizons: r
                .horizons
                .iter()
                .map(|h| HorizonScoreInfo {
                    horizon: h.horizon as u32,
                    cells: h.errors.cells as u32,
                    origins: h.origins as u32,
                    naive_mae: h.errors.naive_mae(),
                    forecast_vs_naive: h.errors.forecast_vs_naive(),
                    forecast_vs_naive_low: h.forecast_vs_naive_ci.map(|c| c.0),
                    forecast_vs_naive_high: h.forecast_vs_naive_ci.map(|c| c.1),
                    median_vs_naive: h.errors.median_vs_naive(),
                    mix_vs_naive: h.errors.mix_vs_naive(),
                    sale_vs_naive: h.errors.sale_vs_naive(),
                    coverage80: h.coverage80,
                    coverage95: h.coverage95,
                })
                .collect(),
        }
    }
}

/// One of the player's auctions and where it stands.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct OwnAuctionInfo {
    pub character: String,
    pub market: String,
    pub item_id: u32,
    pub name: String,
    pub icon: Option<String>,
    /// Prices of the auction's house are on this computer.
    pub priced: bool,
    pub quantity: u64,
    pub unit_price: i64,
    pub hours_left: Option<f64>,
    /// `leading`, `tied`, `undercut` or `unknown`.
    pub state: String,
    pub market_min: Option<i64>,
    pub units_ahead: Option<u64>,
    pub units_tied: Option<u64>,
    pub days_to_reach: Option<f64>,
    pub sell_probability: Option<f64>,
    pub suggested_price: Option<i64>,
    /// Why an undercut auction is better left as it is, in words; `None`
    /// when posting it again at `suggested_price` pays.
    pub wait: Option<String>,
    pub liquidity: Option<LiquidityInfo>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct MarketTable {
    pub market: String,
    pub source: Option<String>,
    pub attribution: String,
    pub taken_at: Option<i64>,
    pub total_items: u32,
    pub rows: Vec<MarketRow>,
    /// Every item class of the market, for the filter.
    pub categories: Vec<String>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ItemInfo {
    pub id: u32,
    pub name: String,
    pub quality: Option<u8>,
    pub icon: Option<String>,
    pub vendor_sell: Option<i64>,
    pub vendor_buy: Option<i64>,
    pub item_level: Option<u32>,
    pub required_level: Option<u32>,
    pub class_name: Option<String>,
    pub subclass_name: Option<String>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct Quote {
    pub min_buyout: i64,
    pub market_value: i64,
    pub median: i64,
    pub quantity: u64,
    pub auctions: u32,
    pub sold_per_day: Option<f64>,
    pub change_24h: Option<f64>,
    /// Share of the region's listings that sell (0 to 1) and the average
    /// price paid lately, when the feed says them.
    pub sale_rate: Option<f64>,
    pub avg_sale: Option<i64>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct HistoryPoint {
    pub at: i64,
    pub min_buyout: i64,
    pub market_value: i64,
    pub quantity: u64,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct SeriesSummary {
    pub points: u32,
    pub last: i64,
    pub min: i64,
    pub max: i64,
    pub mean: f64,
    pub median: i64,
    pub ema: f64,
    pub volatility: Option<f64>,
    pub trend_pct_per_day: Option<f64>,
    pub z_score: Option<f64>,
    pub change_1d: Option<f64>,
    pub change_7d: Option<f64>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ForecastPoint {
    pub at: i64,
    pub mean: i64,
    pub lo80: i64,
    pub hi80: i64,
    pub lo95: i64,
    pub hi95: i64,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ModelScore {
    pub model: String,
    pub mase: f64,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct PriceForecast {
    pub model: String,
    pub step_secs: i64,
    pub observations: u32,
    pub outliers: u32,
    pub mase: Option<f64>,
    pub smape: Option<f64>,
    pub expected_change_pct: f64,
    /// `up`, `down` or `flat`.
    pub direction: String,
    /// `low`, `medium` or `high`.
    pub confidence: String,
    pub points: Vec<ForecastPoint>,
    pub scores: Vec<ModelScore>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ReagentLine {
    pub item_id: u32,
    pub name: String,
    pub quantity: u32,
    pub unit_cost: Option<i64>,
    pub total_cost: Option<i64>,
    /// `order_book`, `estimate`, `vendor` or none when unpriced; `craft`
    /// when the crafter makes it for less than it costs.
    pub source: Option<String>,
    /// How it makes it, in words: "You make it yourself, with 25 Mageweave
    /// Cloth: 9g 40s instead of 12g" (the cost is what it is made of).
    pub make_text: Option<String>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct Craft {
    pub spell_id: u32,
    pub name: String,
    pub profession: String,
    pub product_id: u32,
    pub product_name: String,
    pub expected_yield: f64,
    pub reagents: Vec<ReagentLine>,
    pub complete: bool,
    pub cost: i64,
    pub sale_unit: i64,
    pub expected_deposit_loss: i64,
    /// One craft's output at auction, after the cut and the deposits, as
    /// the profit counts it.
    pub revenue_net: i64,
    /// What the product usually sells for, when that is under today's
    /// price (`only_today`: the craft pays at today's price only, and the
    /// profit is today's).
    pub usual_unit: Option<i64>,
    /// The price the profit counts the product at, halfway between the
    /// two; none when it is today's.
    pub counted_unit: Option<i64>,
    pub only_today: bool,
    /// What a merchant pays for one craft's output.
    pub merchant_net: Option<i64>,
    /// Where the output fetches the most, which the profit counts:
    /// `auction`, `merchant`, `none` or `disenchant` (a character of the
    /// account disenchants it: `disenchanter`).
    pub outlet: String,
    /// What one craft's output gives disenchanted, net, on average, when a
    /// character of the account can disenchant it (whatever the outlet).
    pub disenchant_net: Option<i64>,
    /// Who would disenchant it (a character's name).
    pub disenchanter: Option<String>,
    /// The player's own disenchants of its band counted in it (`None`: only
    /// the estimate from the game's rules).
    pub disenchant_observed: Option<u32>,
    pub profit: i64,
    pub margin: f64,
    pub sold_per_day: Option<f64>,
    pub sell_through: f64,
    pub daily_potential: Option<i64>,
    pub known: bool,
    /// Codes: `missing_reagent:<id>`, `no_volume`, `illiquid`, `cooldown`,
    /// `random_yield`, `estimated_prices`.
    pub warnings: Vec<String>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct HoldingLine {
    pub character: String,
    pub location: String,
    pub quantity: u64,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ItemDetail {
    pub item: ItemInfo,
    pub market: String,
    pub quote: Option<Quote>,
    pub liquidity: Option<LiquidityInfo>,
    pub history: Vec<HistoryPoint>,
    pub stats_14d: Option<SeriesSummary>,
    pub forecast_24h: Option<PriceForecast>,
    pub forecast_7d: Option<PriceForecast>,
    pub half_life_hours: Option<f64>,
    pub crafted_by: Vec<Craft>,
    pub used_in: Vec<String>,
    pub holdings: Vec<HoldingLine>,
    pub watched: bool,
    pub alert_below: Option<i64>,
    pub alert_above: Option<i64>,
    pub source_url: Option<String>,
    /// What its market value is expected to be in a day and in three.
    pub expected_price_1d: Option<i64>,
    pub expected_price_3d: Option<i64>,
    /// For an item that can be disenchanted: its three options and the
    /// best (an estimate from the game's rules).
    pub disenchant: Option<DisenchantInfo>,
    /// When a hotfix moved its price level lately, in the app's language:
    /// "New price level since 17 Dec (game update: twice the herbs per node)".
    /// Its usual price, figures and forecasts count only the days since.
    pub price_level: Option<String>,
    /// Its sales a day over the last seven days measured at the house: the
    /// median day and the range of the usual ones; none without measured
    /// days.
    #[serde(default)]
    pub sales_week: Option<SalesWeek>,
    /// Its whole offer at the house was bought out and listed again far
    /// above its usual price lately: the new level and whether it sells.
    #[serde(default)]
    pub market_reset: Option<MarketResetInfo>,
    /// Its price against its usual one, in words; none without a usual
    /// price, and in a market reset.
    #[serde(default)]
    pub moved: Option<MoveInfo>,
    /// The quest that asks players to bring it, and from which level, in
    /// the app's language.
    #[serde(default)]
    pub quest: Option<String>,
}

/// Where a price stands (capital_engine::why): how far from the usual one,
/// what the market shows beside it, and how often such a price comes back.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct MoveInfo {
    /// A tenth or more away from its usual price, and by how much: 0.25, a
    /// quarter above it.
    pub away: bool,
    pub change: f64,
    /// "The market price is 24% below the usual: 91s, usually 1g 20s."
    pub headline: String,
    /// The units on sale against the usual ones, the rest of its kind.
    pub facts: Vec<String>,
    /// Of ten prices that moved so, how many came at least half way back in
    /// two days; and what follows for who has some or needs some.
    pub outlook: Option<String>,
    pub so: Option<String>,
}

impl From<&engine::why::MoveView> for MoveInfo {
    fn from(v: &engine::why::MoveView) -> Self {
        MoveInfo { away: v.moved.away(), change: v.moved.change, headline: v.headline.clone(), facts: v.facts.clone(), outlook: v.outlook.clone(), so: v.so.clone() }
    }
}

/// A market reset (capital_core::anomaly): the whole offer of an item
/// bought out and listed again at three times its usual price or more.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct MarketResetInfo {
    /// `asked` (nobody seen buying at the new level) or `selling`.
    pub state: String,
    /// The new level's cheapest real price and the usual price.
    pub wall: i64,
    pub usual: i64,
    /// Units on sale at the new level.
    pub units: u64,
    /// When the wall was first seen.
    pub since: i64,
    /// Units seen bought at the new level, over these hours of scans.
    pub sold: u64,
    pub hours: f64,
    /// Units bought at the new level a day, and the most to post at once
    /// while it sells (a quarter of them, at least one).
    pub per_day: f64,
    pub cap: u64,
    /// The line, in the app's language: «Market reset: the whole offer
    /// from 19s 11c, usually 29c. No sale seen at the new price.»
    pub text: String,
    /// What the player's own sales of the item realised, when known.
    pub own_sales: Option<String>,
}

impl From<&engine::MarketResetView> for MarketResetInfo {
    fn from(v: &engine::MarketResetView) -> Self {
        let r = &v.reset;
        MarketResetInfo {
            state: r.state.as_str().into(),
            wall: r.wall,
            usual: r.usual,
            units: r.units,
            since: r.since,
            sold: r.sold,
            hours: r.secs as f64 / 3_600.0,
            per_day: r.per_day,
            cap: r.cap,
            text: v.text.clone(),
            own_sales: v.own_sales.clone(),
        }
    }
}

/// Sales a day over the last seven days: the median day's units, the
/// second-lowest and second-highest day (the lowest and highest of three
/// or four; none under three) and how many days count.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct SalesWeek {
    pub median: f64,
    pub low: Option<f64>,
    pub high: Option<f64>,
    pub days: u8,
}

impl From<&capital_core::velocity::DailySales> for SalesWeek {
    fn from(d: &capital_core::velocity::DailySales) -> Self {
        SalesWeek { median: d.median, low: d.low, high: d.high, days: d.days }
    }
}

/// Disenchant an item, sell it to a merchant or at auction: the rules'
/// estimate of disenchanting one (its results at the house's prices after
/// the cut, or a merchant's; `None` when a result has no price), what a
/// merchant pays (`None`: merchants do not buy it), what it nets at
/// auction (`None` without a price, or when the house sells none), and
/// the best (with `counted` for the disenchant).
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct DisenchantInfo {
    pub expected: Option<i64>,
    pub merchant: Option<i64>,
    pub auction: Option<i64>,
    /// `disenchant`, `merchant`, `auction`, `tie` (two are worth the
    /// most) or `unknown` (a price the comparison needs is missing).
    pub best: String,
    /// The Enchanting skill it needs.
    pub skill: u32,
    pub results: Vec<DisenchantResultInfo>,
    /// The player's own disenchants of its band (recorded by the addon):
    /// their average at today's prices and how many.
    pub observed_value: Option<i64>,
    pub observed_count: Option<u32>,
    /// What disenchanting one is worth as it counts, here, in the deals and
    /// in a craft's disenchant outlet: the estimate counted as 60
    /// disenchants, with the player's own of the band.
    pub counted: Option<i64>,
    /// The player's own do not fit the rules: from 20 only they count,
    /// before that the lower of the two values (`counted` is `None` when one
    /// of the two is not known).
    pub rules_dropped: bool,
}

/// One possible result of a disenchant: its chance, how many come out
/// (from `min` to `max`) and what a unit is worth.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct DisenchantResultInfo {
    pub item_id: u32,
    pub name: String,
    pub chance: f64,
    pub min: u32,
    pub max: u32,
    pub unit: Option<i64>,
}

impl From<&engine::DisenchantView> for DisenchantInfo {
    fn from(d: &engine::DisenchantView) -> Self {
        let v = &d.value;
        DisenchantInfo {
            expected: v.expected,
            merchant: v.merchant,
            auction: v.auction,
            best: v.best.as_str().into(),
            skill: d.skill,
            results: v
                .yields
                .iter()
                .enumerate()
                .map(|(k, y)| DisenchantResultInfo {
                    item_id: y.item_id,
                    name: d.names.get(k).cloned().unwrap_or_default(),
                    chance: y.chance,
                    min: y.min,
                    max: y.max,
                    unit: y.unit,
                })
                .collect(),
            observed_value: d.observed.map(|o| o.0),
            observed_count: d.observed.map(|o| o.1),
            counted: d.counted,
            rules_dropped: d.rules_dropped,
        }
    }
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct CraftingView {
    pub market: String,
    pub character_name: Option<String>,
    pub crafts: Vec<Craft>,
    pub professions: Vec<String>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct PlannedCraft {
    pub spell_id: u32,
    pub name: String,
    pub product_id: u32,
    pub product_name: String,
    pub crafts: u32,
    pub cash: i64,
    pub expected_profit: i64,
    pub units: f64,
    /// A coming game event moves the product ("demand rising: …").
    pub event_note: Option<String>,
    /// The batch's range ("about 4g (1 to 6)"), or its point and "first
    /// estimate".
    pub outcome: Option<OutcomeInfo>,
    /// Why it has the crafts it has: `share` (the player's share of a
    /// day's sales), `own_pace` (the units it usually sells in a day, when
    /// more than that share), `liquidity` (the next unit would not sell often
    /// enough to pay: "12, not 40"), `supply_ahead` (more would wait over
    /// the horizon behind the units on sale), `cash`, `price`, `max`,
    /// `cooldown`, `materials`.
    pub limit: Option<String>,
    /// The crafts the share of a day's sales allows (the "40").
    pub share_cap: u32,
    /// The liquidity rule: the chance the next unit sells within the
    /// listings made, in tenths.
    pub next_sells_tenths: Option<u8>,
    /// Days until the batch's last unit sells behind the units on sale and
    /// the player's own, and the sentence that says it ("Sells in ~2 days:
    /// 319 on sale, 198 a day (…)").
    pub sell_days: Option<f64>,
    pub sell_text: Option<String>,
    /// Where the batch's units go: `auction`, or `disenchant` (crafted to
    /// disenchant: its results are sold, nothing of it is listed).
    pub outlet: String,
    /// Who disenchants them (a character's name), on that outlet.
    pub disenchanter: Option<String>,
    /// What to make before them, in words: "Craft 12 Bolt of Mageweave
    /// first: it costs you less than buying them" (the shopping list has
    /// what those take).
    pub make_text: Option<String>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ShoppingLine {
    pub item_id: u32,
    pub name: String,
    pub quantity: u64,
    pub cost: i64,
    pub from_vendor: bool,
    /// The planned crafts this purchase is for, the biggest share first.
    pub used_for: Vec<String>,
    /// A coming game event moves this reagent.
    pub event_note: Option<String>,
    /// An essence bought by way of the other essence of its tier (split or
    /// combined in the bags), in words: "Buy 2 Greater Eternal Essence to
    /// split (right-click): 6 Lesser Eternal Essence at 1g 20s each instead
    /// of 1g 50s".
    pub convert_text: Option<String>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct StockUse {
    pub item_id: u32,
    pub name: String,
    pub quantity: u64,
}

/// When the addon last saw one part of the character's stock.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct StockSeen {
    /// `bags`, `bank` or `mail`.
    pub section: String,
    pub at: Option<i64>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct Plan {
    pub crafts: Vec<PlannedCraft>,
    pub shopping: Vec<ShoppingLine>,
    pub from_stock: Vec<StockUse>,
    pub cash_needed: i64,
    pub cash_available: i64,
    pub expected_profit: i64,
    pub notes: Vec<String>,
    /// The character the plan is for, and when its stock was last seen.
    pub character_name: Option<String>,
    pub stock_seen: Vec<StockSeen>,
    /// The plan's range: the sum of its batches, scenario by scenario.
    pub outcome: Option<OutcomeInfo>,
    /// `share` (the rule in use) or `liquidity`.
    pub quantity_rule: String,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct Flip {
    pub item_id: u32,
    pub name: String,
    pub buy_unit: i64,
    pub quantity: u64,
    pub quantity_estimated: bool,
    /// The most units worth buying under the price ceiling.
    pub max_quantity: u64,
    pub reference_price: i64,
    /// `history_median` or `snapshot_median`.
    pub reference_kind: String,
    pub sell_unit: i64,
    pub net_per_unit: i64,
    pub total_cost: i64,
    pub total_profit: i64,
    pub roi: f64,
    pub discount: f64,
    pub sold_per_day: f64,
    /// The bargain's range and its chance of a loss ("+1g 80s (−40s to
    /// +3g); loses 2 times in 10").
    pub outcome: Option<OutcomeInfo>,
    /// Much more is on sale than usual, or it counts on the days ahead: what
    /// became of the bargains like this one, in words.
    pub warning: Option<String>,
    /// Of ten bargains like this one, those that paid, when it counts on the
    /// days ahead; none with much more on sale than usual.
    pub paid_in_ten: Option<u8>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct TradingView {
    pub market: String,
    pub flips: Vec<Flip>,
    pub vendor_flips: Vec<VendorFlipInfo>,
    pub favor_values: Vec<FavorValueInfo>,
    /// Goods a merchant sells for less than they net at auction here.
    pub merchant_resales: Vec<MerchantResaleInfo>,
    /// Gear on sale below what disenchanting it gives, on average.
    pub disenchant_deals: Vec<DisenchantDealInfo>,
    /// The items bargains come back on here, those to look at first, first.
    pub spots: Vec<SpotInfo>,
    /// Merchants the addon has seen selling for gold.
    pub merchants_seen: u32,
    /// The highest Enchanting skill of the characters trading here.
    pub enchanting: Option<u32>,
    pub history_backed: bool,
    /// Where that history comes from when the addon's own scans filled
    /// days the app had none of ("Usual prices: also from your in-game
    /// scans (6 days of 14).").
    pub history_origin: Option<String>,
    /// How the bargains found at this house lately turned out ("Bargains
    /// found at this auction house in the last 7 days: 94 in 100 were back
    /// at their resale price within 3 days (142 followed)."); none without
    /// enough results.
    pub proof: Option<String>,
    /// How many of the bargains are still there at the age of the prices,
    /// in words ("Prices read 2 hours ago: …").
    pub still: Option<String>,
}

/// An item bargains come back on: the days of the last seven it had one,
/// the price to buy it under, the one to resell it at and what is left of a
/// unit then, the most units worth buying, and the lowest price now
/// (`standing`: under the one to buy at).
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct SpotInfo {
    pub item_id: u32,
    pub name: String,
    pub days: u32,
    pub max_buy: i64,
    pub sell_unit: i64,
    pub net_unit: i64,
    pub quantity: u64,
    pub sold_per_day: f64,
    pub lowest: i64,
    pub standing: bool,
}

/// Goods to buy from a merchant and sell at auction: a unit's price at
/// the merchant, its resale price, what it nets after the cut and the
/// deposits expected to be lost, the units the player's share of the
/// sales takes (no more than the merchant has).
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct MerchantResaleInfo {
    pub item_id: u32,
    pub name: String,
    pub npc_id: u32,
    pub merchant: String,
    pub faction: Option<String>,
    /// Units a purchase gives.
    pub stack: u32,
    pub buy_unit: i64,
    /// Limited supply when seen (`None`: unlimited).
    pub available: Option<u32>,
    pub sell_unit: i64,
    pub net_unit: i64,
    pub profit_unit: i64,
    pub quantity: u64,
    pub cost: i64,
    pub profit: i64,
    pub sold_per_day: f64,
    /// "Sales: 8.0 a day (measured here)".
    pub evidence: String,
    /// `visited` (a merchant the player's characters saw) or `catalogue`
    /// (the world catalogue's).
    pub origin: String,
    /// Where a catalogue merchant stands («Duskwood 73.7, 48.8»; empty
    /// when not known).
    pub place: String,
}

/// One result of gear disenchanted: the units the deal's items give on
/// average and what one is worth (net).
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct DealResultInfo {
    pub item_id: u32,
    pub name: String,
    pub units: f64,
    pub unit: i64,
}

/// Gear on sale below what disenchanting it gives, on average.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct DisenchantDealInfo {
    pub item_id: u32,
    pub name: String,
    /// `uncommon`, `rare`, `epic`.
    pub quality: String,
    pub item_level: u32,
    /// The Enchanting skill it needs.
    pub skill: u32,
    /// What disenchanting one gives on average, net of the cut.
    pub expected: i64,
    pub buy_unit: i64,
    /// The highest price worth paying.
    pub max_unit: i64,
    pub quantity: u64,
    pub cost: i64,
    /// Expected on average.
    pub profit: i64,
    pub roi: f64,
    pub results: Vec<DealResultInfo>,
    /// The result whose sales cap the quantity.
    pub binding: u32,
    /// "Soul Dust sales: 120 a day (the region's estimate)", and what the
    /// value rests on when the player's own disenchants set it.
    pub evidence: String,
    /// The player's own disenchants of its band counted in `expected`
    /// (`None`: only the estimate from the game's rules).
    pub observed: Option<u32>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct Position {
    pub item_id: u32,
    pub name: String,
    pub quantity: u64,
    pub locations: Vec<String>,
    pub unit_market: i64,
    pub market_value: i64,
    pub liquidation_value: i64,
    pub days_to_liquidate: Option<f64>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct Portfolio {
    pub gold: i64,
    pub goods_market_value: i64,
    pub goods_liquidation_value: i64,
    pub by_location: HashMap<String, i64>,
    pub positions: Vec<Position>,
    pub unvalued_units: u64,
    pub stale_sections: Vec<String>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ItemProfit {
    pub item_id: Option<u32>,
    pub item_name: String,
    pub units_bought: u64,
    pub units_sold: u64,
    pub spent: i64,
    pub revenue: i64,
    pub realized: i64,
    pub open_units: u64,
    pub open_cost: i64,
    /// Units made by crafts in the period (their cost is their reagents').
    pub units_crafted: u64,
    /// Units sold that no purchase or craft accounts for (gathered, looted,
    /// crafted before the addon counted crafts): counted at no cost.
    pub units_without_cost: u64,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ProfitAndLoss {
    pub from: i64,
    pub to: i64,
    pub income: i64,
    pub expenses: i64,
    pub net_cash_flow: i64,
    pub fees_paid: i64,
    pub deposits_lost: i64,
    pub realized_profit: i64,
    /// Units sold with no known cost, over every item.
    pub units_without_cost: u64,
    pub items: Vec<ItemProfit>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct LedgerLine {
    pub id: String,
    pub at: i64,
    pub character_id: String,
    pub kind: String,
    pub item_id: Option<u32>,
    pub item_name: String,
    pub quantity: u64,
    pub amount: i64,
    pub fee: i64,
    pub counterparty: Option<String>,
    pub note: Option<String>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct AlertItem {
    pub kind: String,
    pub item_id: Option<u32>,
    pub title: String,
    pub detail: String,
    pub price: Option<i64>,
    pub reference: Option<i64>,
    pub severity: u8,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct CharacterSummary {
    pub id: String,
    pub name: String,
    pub level: u32,
    pub class: Option<String>,
    pub faction: String,
    pub market: Option<String>,
    pub money: i64,
    pub updated_at: i64,
    pub professions: Vec<String>,
    pub linked: bool,
    pub profile_only: bool,
    pub known_recipes: u32,
    pub profile_synced_at: Option<i64>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct CooldownInfo {
    pub character_id: String,
    pub character: String,
    pub spell_id: u32,
    pub name: String,
    pub cooldown_secs: Option<u32>,
    pub ready_at: Option<i64>,
    pub ready: bool,
    pub profit: Option<i64>,
}

impl From<engine::CooldownView> for CooldownInfo {
    fn from(c: engine::CooldownView) -> Self {
        CooldownInfo {
            character_id: c.character_id,
            character: c.character,
            spell_id: c.spell_id,
            name: c.name,
            cooldown_secs: c.cooldown_secs,
            ready_at: c.ready_at,
            ready: c.ready,
            profit: c.profit,
        }
    }
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct GoldTodayInfo {
    pub start: i64,
    pub now: i64,
    pub change: i64,
    pub sales: i64,
    pub purchases: i64,
    pub characters: u32,
}

impl From<engine::GoldToday> for GoldTodayInfo {
    fn from(g: engine::GoldToday) -> Self {
        GoldTodayInfo { start: g.start, now: g.now, change: g.change, sales: g.sales, purchases: g.purchases, characters: g.characters }
    }
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct TrendMoverInfo {
    pub item_id: u32,
    pub name: String,
    pub change_24h: f64,
    pub market_value: i64,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct MarketTrendInfo {
    pub rising: u32,
    pub falling: u32,
    pub stable: u32,
    pub index_change_24h: Option<f64>,
    pub gainers: Vec<TrendMoverInfo>,
    pub losers: Vec<TrendMoverInfo>,
}

impl From<engine::MarketTrend> for MarketTrendInfo {
    fn from(t: engine::MarketTrend) -> Self {
        let mover = |m: engine::TrendMover| TrendMoverInfo { item_id: m.item_id, name: m.name, change_24h: m.change_24h, market_value: m.market_value };
        MarketTrendInfo {
            rising: t.rising,
            falling: t.falling,
            stable: t.stable,
            index_change_24h: t.index_change_24h,
            gainers: t.gainers.into_iter().map(mover).collect(),
            losers: t.losers.into_iter().map(mover).collect(),
        }
    }
}

/// A reference price; `kind` is `min`, `market`, `median_listed`,
/// `median_24h`, `median_7d`, `house_alliance`, `house_horde`,
/// `house_neutral`, `vendor_sell` or `vendor_buy`.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct PriceRefInfo {
    pub kind: String,
    pub value: i64,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct PushResult {
    pub sent: u32,
    pub skipped: u32,
    pub channels: u32,
    pub errors: Vec<String>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct BracketInfo {
    pub label: String,
    pub units: f64,
    pub share: f64,
    pub share_before: Option<f64>,
    pub projected_share: f64,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ArmorShareInfo {
    pub kind: String,
    pub share: f64,
    pub share_before: Option<f64>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct LevelForecastInfo {
    pub brackets: Vec<BracketInfo>,
    pub armor: Vec<ArmorShareInfo>,
    pub median_level: Option<f64>,
    pub median_level_before: Option<f64>,
    pub level_velocity: Option<f64>,
    pub projected_median: Option<f64>,
    pub total_factor: f64,
    pub window_days: f64,
    pub horizon_days: f64,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct DemandItemInfo {
    pub item_id: u32,
    pub name: String,
    pub sold_per_day: Option<f64>,
    pub market_value: i64,
    pub outlook: f64,
    pub main_bracket: String,
    pub daily_flow: i64,
}

/// Goods a quest asks players to bring: the quest to name, the units it
/// takes and from which level; `outlook` once a week can be compared;
/// `craft_profit` what a unit earns made by one of the player's characters.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct QuestGoodInfo {
    pub item_id: u32,
    pub name: String,
    pub sold_per_day: Option<f64>,
    pub market_value: i64,
    pub daily_flow: i64,
    pub quest: String,
    pub units: u32,
    pub level: u32,
    pub quests: u32,
    pub outlook: Option<f64>,
    pub craft_profit: Option<i64>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct LevelPoint {
    pub at: i64,
    pub level: f64,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct DemandInfo {
    pub market: String,
    pub levels: Option<LevelForecastInfo>,
    pub median_series: Vec<LevelPoint>,
    pub materials: Vec<DemandItemInfo>,
    pub rising_items: Vec<DemandItemInfo>,
    /// Goods quests ask players to bring: those a character can make at a
    /// profit first.
    pub quest_goods: Vec<QuestGoodInfo>,
    pub profiles: u32,
    pub history_days: f64,
}

impl From<engine::DemandView> for DemandInfo {
    fn from(v: engine::DemandView) -> Self {
        let item = |i: engine::DemandItem| DemandItemInfo {
            item_id: i.item_id,
            name: i.name,
            sold_per_day: i.sold_per_day,
            market_value: i.market_value,
            outlook: i.outlook,
            main_bracket: i.main_bracket,
            daily_flow: i.daily_flow,
        };
        DemandInfo {
            market: v.market,
            levels: v.levels.map(|f| LevelForecastInfo {
                brackets: f
                    .brackets
                    .into_iter()
                    .map(|b| BracketInfo { label: b.label, units: b.units, share: b.share, share_before: b.share_before, projected_share: b.projected_share })
                    .collect(),
                armor: f.armor.into_iter().map(|a| ArmorShareInfo { kind: a.kind, share: a.share, share_before: a.share_before }).collect(),
                median_level: f.median_level,
                median_level_before: f.median_level_before,
                level_velocity: f.level_velocity,
                projected_median: f.projected_median,
                total_factor: f.total_factor,
                window_days: f.window_days,
                horizon_days: f.horizon_days,
            }),
            median_series: v.median_series.into_iter().map(|(at, level)| LevelPoint { at, level }).collect(),
            materials: v.materials.into_iter().map(item).collect(),
            rising_items: v.rising_items.into_iter().map(item).collect(),
            quest_goods: v
                .quest_goods
                .into_iter()
                .map(|q| QuestGoodInfo {
                    item_id: q.item_id,
                    name: q.name,
                    sold_per_day: q.sold_per_day,
                    market_value: q.market_value,
                    daily_flow: q.daily_flow,
                    quest: q.quest,
                    units: q.units,
                    level: q.level,
                    quests: q.quests,
                    outlook: q.outlook,
                    craft_profit: q.craft_profit,
                })
                .collect(),
            profiles: v.profiles,
            history_days: v.history_days,
        }
    }
}

/// Auction listings cheaper than what a vendor pays.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct VendorFlipInfo {
    pub item_id: u32,
    pub name: String,
    pub vendor_sell: i64,
    pub quantity: u64,
    pub cost: i64,
    pub profit: i64,
    pub max_unit: i64,
}

/// Gold per Merchant's Favor point through one sellable reward.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct FavorValueInfo {
    pub item_id: u32,
    pub name: String,
    pub favor: u32,
    pub stack: u32,
    pub sale_value: i64,
    pub gold_per_favor: i64,
    pub sold_per_day: Option<f64>,
    pub merchant: String,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct MoneyPoint {
    pub at: i64,
    pub copper: i64,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct StockHolderInfo {
    pub character: String,
    /// `bags`, `bank` or `mail`.
    pub location: String,
    pub quantity: u64,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct CraftAdviceInfo {
    pub spell_id: u32,
    pub recipe: String,
    pub product_name: String,
    pub crafter: String,
    pub ship_to_crafter: bool,
    pub gain_per_craft: i64,
    pub crafts: u64,
    pub total_gain: i64,
    pub needs_buying: bool,
    /// Units of the product the market sells a day.
    pub product_sold_per_day: f64,
    /// Units of the material these crafts use.
    pub material_used: u64,
}

/// Best use of one owned material: `craft`, `sell`, `vendor` or `keep`.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct StockAdviceInfo {
    pub item_id: u32,
    pub name: String,
    pub quantity: u64,
    pub holders: Vec<StockHolderInfo>,
    pub action: String,
    pub sell_net: Option<i64>,
    pub vendor_value: Option<i64>,
    pub days_to_sell: Option<f64>,
    /// Some source tells its sales a day at this house, be it none.
    #[serde(default)]
    pub sales_known: bool,
    pub craft: Option<CraftAdviceInfo>,
    pub value: i64,
    /// For a sale at auction: the length to list it for (2, 8 or 24), the
    /// hours it is expected to take, and `within_day`, `two_or_three` or
    /// `slow`.
    pub duration_hours: Option<u32>,
    pub sell_hours: Option<f64>,
    pub speed: Option<String>,
    /// A sale at auction: what it brings as a range ("about 3g (2 to 4)"),
    /// and the chance, in tenths, that waiting three days fetches more
    /// ("in three days it is worth more 6 times in 10").
    pub outcome: Option<OutcomeInfo>,
    pub wait_tenths: Option<u8>,
    /// What the units held were bought for (the ledger's FIFO lots still
    /// open): the average price and the units it covers; what a unit nets
    /// today; the difference over those units. It informs only: the advice
    /// weighs today's options alone.
    pub paid_unit: Option<i64>,
    pub paid_units: u64,
    pub net_unit: Option<i64>,
    pub paid_diff: Option<i64>,
    /// Essences sold converted first (lesser combined three by three, or a
    /// greater split), when that nets more, in words: "Combine them before
    /// selling (right-click): 2 Greater Eternal Essence fetch 1g more".
    pub convert_text: Option<String>,
    /// The units held that a path to 300 takes, in words: out of `quantity`,
    /// or all of it kept.
    pub path_text: Option<String>,
}

impl From<engine::StockAdvice> for StockAdviceInfo {
    fn from(a: engine::StockAdvice) -> Self {
        StockAdviceInfo {
            item_id: a.item_id,
            name: a.name,
            quantity: a.quantity,
            holders: a.holders.into_iter().map(|h| StockHolderInfo { character: h.character, location: h.location.as_str().into(), quantity: h.quantity }).collect(),
            action: a.action,
            sell_net: a.sell_net,
            vendor_value: a.vendor_value,
            days_to_sell: a.days_to_sell,
            sales_known: a.sales_known,
            craft: a.craft.map(|c| CraftAdviceInfo {
                spell_id: c.spell_id,
                recipe: c.recipe,
                product_name: c.product_name,
                crafter: c.crafter,
                ship_to_crafter: c.ship_to_crafter,
                gain_per_craft: c.gain_per_craft,
                crafts: c.crafts,
                total_gain: c.total_gain,
                needs_buying: c.needs_buying,
                product_sold_per_day: c.product_sold_per_day, material_used: c.material_used,
            }),
            value: a.value,
            duration_hours: a.duration,
            sell_hours: a.sell_hours,
            speed: a.speed,
            outcome: outcome_info(&a.outcome),
            wait_tenths: a.wait_tenths,
            paid_unit: a.paid_unit,
            paid_units: a.paid_units,
            net_unit: a.net_unit,
            paid_diff: a.paid_diff,
            convert_text: a.convert_text,
            path_text: a.path_text,
        }
    }
}

/// Outcome of a Battle.net account link or profile refresh.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ProfileSync {
    pub account_characters: u32,
    pub added: u32,
    pub updated: u32,
    pub hidden: u32,
    pub known_recipes: u32,
}

impl From<engine::ProfileSyncReport> for ProfileSync {
    fn from(r: engine::ProfileSyncReport) -> Self {
        ProfileSync { account_characters: r.account_characters, added: r.added, updated: r.updated, hidden: r.hidden, known_recipes: r.known_recipes }
    }
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct Dashboard {
    pub market: String,
    pub source: Option<String>,
    pub attribution: String,
    pub snapshot_at: Option<i64>,
    pub quote_count: u32,
    pub gold: i64,
    pub goods_market_value: i64,
    pub goods_liquidation_value: i64,
    pub net_flow_7d: i64,
    pub net_flow_30d: i64,
    pub top_crafts: Vec<Craft>,
    pub top_flips: Vec<Flip>,
    pub alerts: Vec<AlertItem>,
    pub characters: Vec<CharacterSummary>,
    pub recipe_count: u32,
    pub history_days: f64,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct MapPointRecord {
    pub id: String,
    pub zone: String,
    pub map_id: Option<u32>,
    pub x: f64,
    pub y: f64,
    pub name: String,
    pub kind: String,
    pub at: i64,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct Route {
    pub zone: String,
    pub map_id: Option<u32>,
    pub points: Vec<MapPointRecord>,
    pub length: f64,
    pub way_commands: Vec<String>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct WatchItem {
    pub market: String,
    pub item_id: u32,
    pub alert_below: Option<i64>,
    pub alert_above: Option<i64>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct AddonExportResult {
    pub path: String,
    pub priced_items: u32,
    pub shopping_lines: u32,
    pub routes: u32,
    pub bytes: u64,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct AddonInstallResult {
    pub path: String,
    pub files: u32,
    pub replaced_previous: bool,
    /// Files were added or removed: the game needs a restart, not /reload.
    pub restart_game: bool,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct TableCount {
    pub table: String,
    pub rows: i64,
}

// ------------------------------------------------------------ conversions

impl From<&PriceQuote> for Quote {
    fn from(q: &PriceQuote) -> Self {
        Quote {
            min_buyout: q.min_buyout,
            market_value: q.market_value,
            median: q.median,
            quantity: q.quantity,
            auctions: q.auctions,
            sold_per_day: q.sold_per_day,
            change_24h: q.change_24h,
            sale_rate: q.sale_rate,
            avg_sale: q.avg_sale,
        }
    }
}

impl From<&capital_core::item::ItemInfo> for ItemInfo {
    fn from(i: &capital_core::item::ItemInfo) -> Self {
        ItemInfo {
            id: i.id,
            name: i.name.clone(),
            quality: i.quality.map(|q| q.index()),
            icon: i.icon.clone(),
            vendor_sell: i.vendor_sell,
            vendor_buy: i.vendor_buy,
            item_level: i.item_level,
            required_level: i.required_level,
            class_name: i.class_name.clone(),
            subclass_name: i.subclass_name.clone(),
        }
    }
}

impl From<&SeriesStats> for SeriesSummary {
    fn from(s: &SeriesStats) -> Self {
        SeriesSummary {
            points: s.points as u32,
            last: s.last,
            min: s.min,
            max: s.max,
            mean: s.mean,
            median: s.median,
            ema: s.ema,
            volatility: s.volatility,
            trend_pct_per_day: s.trend_pct_per_day,
            z_score: s.z_score,
            change_1d: s.change_1d,
            change_7d: s.change_7d,
        }
    }
}

impl From<&Forecast> for PriceForecast {
    fn from(f: &Forecast) -> Self {
        PriceForecast {
            model: f.model.label().to_string(),
            step_secs: f.step_secs,
            observations: f.observations as u32,
            outliers: f.outliers as u32,
            mase: f.mase,
            smape: f.smape,
            expected_change_pct: f.expected_change_pct,
            direction: match f.direction {
                Direction::Up => "up",
                Direction::Down => "down",
                Direction::Flat => "flat",
            }
            .into(),
            confidence: match f.confidence {
                Confidence::Low => "low",
                Confidence::Medium => "medium",
                Confidence::High => "high",
            }
            .into(),
            points: f
                .points
                .iter()
                .map(|p| ForecastPoint { at: p.at, mean: p.mean, lo80: p.lo80, hi80: p.hi80, lo95: p.lo95, hi95: p.hi95 })
                .collect(),
            scores: f.scores.iter().map(|s| ModelScore { model: s.model.label().to_string(), mase: s.mase }).collect(),
        }
    }
}

fn price_source(s: PriceSource) -> String {
    match s {
        PriceSource::OrderBook => "order_book",
        PriceSource::Estimate => "estimate",
        PriceSource::Vendor => "vendor",
    }
    .into()
}

impl From<&CraftEvaluation> for Craft {
    fn from(e: &CraftEvaluation) -> Self {
        Craft {
            spell_id: e.spell_id,
            name: e.name.clone(),
            profession: e.profession.clone(),
            product_id: e.product_id,
            product_name: e.product_name.clone(),
            expected_yield: e.expected_yield,
            reagents: e
                .reagents
                .iter()
                .map(|r| ReagentLine {
                    item_id: r.item_id,
                    name: r.name.clone(),
                    quantity: r.quantity,
                    unit_cost: r.unit_cost,
                    total_cost: r.total_cost,
                    source: if r.make.is_some() { Some("craft".into()) } else { r.source.map(price_source) },
                    make_text: None,
                })
                .collect(),
            complete: e.complete,
            cost: e.cost,
            sale_unit: e.sale_unit,
            expected_deposit_loss: e.expected_deposit_loss,
            revenue_net: e.shown_takings(),
            usual_unit: e.usual_unit,
            counted_unit: e.counted_unit,
            only_today: e.only_today,
            merchant_net: e.merchant_net,
            outlet: e.outlet.as_str().to_string(),
            disenchant_net: e.disenchant.as_ref().map(|o| (o.unit as f64 * e.expected_yield).round() as i64),
            disenchanter: e.disenchant.as_ref().and_then(|o| o.by.clone()),
            disenchant_observed: e.disenchant.as_ref().and_then(|o| o.observed),
            profit: e.profit,
            margin: e.margin,
            sold_per_day: e.sold_per_day,
            sell_through: e.sell_through,
            daily_potential: e.daily_potential,
            known: e.known,
            warnings: e
                .warnings
                .iter()
                .map(|w| match w {
                    CraftWarning::MissingReagentPrice(id) => format!("missing_reagent:{id}"),
                    CraftWarning::NoVolumeData => "no_volume".into(),
                    CraftWarning::Illiquid => "illiquid".into(),
                    CraftWarning::Cooldown => "cooldown".into(),
                    CraftWarning::RandomYield => "random_yield".into(),
                    CraftWarning::EstimatedPrices => "estimated_prices".into(),
                })
                .collect(),
        }
    }
}

impl From<&ProductionPlan> for Plan {
    fn from(p: &ProductionPlan) -> Self {
        Plan {
            crafts: p
                .crafts
                .iter()
                .map(|c| PlannedCraft {
                    spell_id: c.spell_id,
                    name: c.name.clone(),
                    product_id: c.product_id,
                    product_name: c.product_name.clone(),
                    crafts: c.crafts,
                    cash: c.cash,
                    expected_profit: c.expected_profit,
                    units: c.units,
                    event_note: None,
                    outcome: outcome_info(&c.outcome),
                    limit: c.limit.map(|l| l.as_str().into()),
                    share_cap: c.share_cap,
                    next_sells_tenths: c.next_sells.map(capital_core::outcome::tenths),
                    sell_days: c.sell_time.and_then(|t| t.days_for(c.units)),
                    sell_text: None,
                    outlet: c.outlet.as_str().into(),
                    disenchanter: c.disenchanter.clone(),
                    make_text: None,
                })
                .collect(),
            shopping: p
                .shopping
                .iter()
                .map(|s| ShoppingLine { item_id: s.item_id, name: s.name.clone(), quantity: s.quantity, cost: s.cost, from_vendor: s.from_vendor, used_for: s.used_for.clone(), event_note: None, convert_text: None })
                .collect(),
            from_stock: p.from_stock.iter().map(|(i, q)| StockUse { item_id: *i, name: format!("Item #{i}"), quantity: *q }).collect(),
            character_name: None,
            stock_seen: Vec::new(),
            cash_needed: p.cash_needed,
            cash_available: p.cash_available,
            expected_profit: p.expected_profit,
            notes: p.notes.clone(),
            outcome: outcome_info(&p.outcome),
            quantity_rule: p.quantity_rule.as_str().into(),
        }
    }
}

impl From<&FlipOpportunity> for Flip {
    fn from(f: &FlipOpportunity) -> Self {
        Flip {
            item_id: f.item_id,
            name: f.name.clone(),
            buy_unit: f.buy_unit,
            quantity: f.quantity,
            quantity_estimated: f.quantity_estimated,
            max_quantity: f.max_quantity.max(f.quantity),
            reference_price: f.reference.price,
            reference_kind: match f.reference.kind {
                ReferenceKind::HistoryMedian => "history_median",
                ReferenceKind::SnapshotMedian => "snapshot_median",
            }
            .into(),
            sell_unit: f.sell_unit,
            net_per_unit: f.net_per_unit,
            total_cost: f.total_cost,
            total_profit: f.total_profit,
            roi: f.roi,
            discount: f.discount,
            sold_per_day: f.sold_per_day,
            outcome: outcome_info(&f.outcome),
            warning: f.warning.clone(),
            paid_in_ten: f.paid_in_ten(),
        }
    }
}

impl From<&PositionValue> for Position {
    fn from(p: &PositionValue) -> Self {
        Position {
            item_id: p.item_id,
            name: p.name.clone(),
            quantity: p.quantity,
            locations: p.locations.iter().map(|l| l.as_str().to_string()).collect(),
            unit_market: p.unit_market,
            market_value: p.market_value,
            liquidation_value: p.liquidation_value,
            days_to_liquidate: p.days_to_liquidate,
        }
    }
}

impl From<&PortfolioSummary> for Portfolio {
    fn from(p: &PortfolioSummary) -> Self {
        Portfolio {
            gold: p.gold,
            goods_market_value: p.goods_market_value,
            goods_liquidation_value: p.goods_liquidation_value,
            by_location: p.by_location.iter().map(|(k, v)| (k.clone(), *v)).collect(),
            positions: p.positions.iter().map(Position::from).collect(),
            unvalued_units: p.unvalued_units,
            stale_sections: p.stale_sections.clone(),
        }
    }
}

impl From<&ItemPnl> for ItemProfit {
    fn from(i: &ItemPnl) -> Self {
        ItemProfit {
            item_id: i.item_id,
            item_name: i.item_name.clone(),
            units_bought: i.units_bought,
            units_sold: i.units_sold,
            spent: i.spent,
            revenue: i.revenue,
            realized: i.realized,
            open_units: i.open_units,
            open_cost: i.open_cost,
            units_crafted: i.units_crafted,
            units_without_cost: i.units_without_cost,
        }
    }
}

impl From<&PnlReport> for ProfitAndLoss {
    fn from(r: &PnlReport) -> Self {
        ProfitAndLoss {
            from: r.from,
            to: r.to,
            income: r.income,
            expenses: r.expenses,
            net_cash_flow: r.net_cash_flow,
            fees_paid: r.fees_paid,
            deposits_lost: r.deposits_lost,
            realized_profit: r.realized_profit,
            units_without_cost: r.items.iter().map(|i| i.units_without_cost).sum(),
            items: r.items.iter().map(ItemProfit::from).collect(),
        }
    }
}

impl From<&LedgerEntry> for LedgerLine {
    fn from(e: &LedgerEntry) -> Self {
        LedgerLine {
            id: e.id.clone(),
            at: e.at,
            character_id: e.character_id.clone(),
            kind: e.kind.as_str().into(),
            item_id: e.item_id,
            item_name: e.item_name.clone(),
            quantity: e.quantity,
            amount: e.amount,
            fee: e.fee,
            counterparty: e.counterparty.clone(),
            note: e.note.clone(),
        }
    }
}

impl From<&engine::Alert> for AlertItem {
    fn from(a: &engine::Alert) -> Self {
        AlertItem {
            kind: match a.kind {
                engine::AlertKind::Undercut => "undercut",
                engine::AlertKind::BelowTarget => "below_target",
                engine::AlertKind::AboveTarget => "above_target",
                engine::AlertKind::Bargain => "bargain",
                engine::AlertKind::StaleMarket => "stale_market",
                engine::AlertKind::StaleCharacter => "stale_character",
                engine::AlertKind::ForecastMove => "forecast_move",
                engine::AlertKind::CooldownReady => "cooldown_ready",
                engine::AlertKind::Sold => "sold",
                engine::AlertKind::PriceSpike => "price_spike",
                engine::AlertKind::SupplyDrop => "supply_drop",
                engine::AlertKind::NoBackup => "no_backup",
            }
            .into(),
            item_id: a.item_id,
            title: a.title.clone(),
            detail: a.detail.clone(),
            price: a.price,
            reference: a.reference,
            severity: a.severity,
        }
    }
}

impl From<&engine::CharacterSummary> for CharacterSummary {
    fn from(c: &engine::CharacterSummary) -> Self {
        CharacterSummary {
            id: c.id.clone(),
            name: c.name.clone(),
            level: c.level,
            class: c.class.clone(),
            faction: c.faction.clone(),
            market: c.market.clone(),
            money: c.money,
            updated_at: c.updated_at,
            professions: c.professions.clone(),
            linked: c.linked,
            profile_only: c.profile_only,
            known_recipes: c.known_recipes,
            profile_synced_at: c.profile_synced_at,
        }
    }
}

impl From<&MapPoint> for MapPointRecord {
    fn from(p: &MapPoint) -> Self {
        MapPointRecord { id: p.id.clone(), zone: p.zone.clone(), map_id: p.map_id, x: p.x, y: p.y, name: p.name.clone(), kind: p.kind.clone(), at: p.at }
    }
}

impl From<&engine::RoutePlan> for Route {
    fn from(r: &engine::RoutePlan) -> Self {
        Route {
            zone: r.zone.clone(),
            map_id: r.map_id,
            points: r.points.iter().map(MapPointRecord::from).collect(),
            length: r.length,
            way_commands: r.way_commands.clone(),
        }
    }
}

impl From<&capital_core::liquidity::Liquidity> for LiquidityInfo {
    fn from(l: &capital_core::liquidity::Liquidity) -> Self {
        use capital_core::liquidity::LiquidityGrade as G;
        LiquidityInfo {
            sold_per_day: l.sold_per_day,
            turnover_per_day: l.turnover_per_day,
            days_of_supply: l.days_of_supply,
            per_hour: None,
            sales_source: String::new(),
            sales_text: String::new(),
            undercut_every_hours: None,
            undercut_source: None,
            front_share: None,
            front_hours: 0,
            lot: None,
            lot_hours: None,
            sell: None,
            grade: match l.grade {
                G::High => "high",
                G::Medium => "medium",
                G::Low => "low",
                G::Unknown => "unknown",
            }
            .into(),
        }
    }
}

impl From<&engine::OwnAuctionView> for OwnAuctionInfo {
    fn from(a: &engine::OwnAuctionView) -> Self {
        use capital_core::liquidity::QueueState as Q;
        OwnAuctionInfo {
            character: a.character.clone(),
            market: a.market.clone(),
            item_id: a.item_id,
            name: a.name.clone(),
            icon: a.icon.clone(),
            priced: a.priced,
            quantity: a.quantity,
            unit_price: a.unit_price,
            hours_left: a.hours_left,
            state: match a.status.state {
                Q::Leading => "leading",
                Q::Tied => "tied",
                Q::Undercut => "undercut",
                Q::Unknown => "unknown",
            }
            .into(),
            market_min: a.status.market_min,
            units_ahead: a.status.units_ahead,
            units_tied: a.status.units_tied,
            days_to_reach: a.status.days_to_reach,
            sell_probability: a.status.sell_probability,
            suggested_price: a.status.suggested_price,
            wait: a.wait.clone(),
            liquidity: a.liquidity.as_ref().map(LiquidityInfo::from),
        }
    }
}

// ----------------------------------------------------------- character sheet

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct SheetSlotInfo {
    pub slot: u8,
    pub item_id: Option<u32>,
    pub name: Option<String>,
    pub icon: Option<String>,
    pub item_level: Option<u32>,
    pub quality: Option<u8>,
    pub enchanted: bool,
    pub enchantable: bool,
    pub value: Option<i64>,
    /// The piece's stats as the game computed them (empty: not read yet).
    pub stats: Vec<StatInfo>,
    /// Its points for the character's role.
    pub score: Option<f64>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct UpgradeInfo {
    pub slot: u8,
    pub item_id: u32,
    /// Random-suffix variant, empty for the plain item.
    pub variant: String,
    pub name: String,
    pub item_level: u32,
    pub gain: u32,
    pub required_level: Option<u32>,
    pub price: i64,
    pub quality: Option<u8>,
    pub kind: Option<String>,
    pub icon: Option<String>,
    pub within_budget: bool,
    /// Points over the worn piece for the character's role (`None`: stats
    /// unknown on one side; `gain`, in item levels, is the measure then).
    pub score_gain: Option<f64>,
    /// `game`, `estimate` (random suffix sized from the item level) or empty.
    pub stats_source: String,
    pub stats: Vec<StatInfo>,
    /// What changes against the worn piece, what counts most first.
    pub deltas: Vec<StatInfo>,
    /// Among the best buys across slots.
    pub top_pick: bool,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct TalentInfo {
    pub name: String,
    pub rank: u32,
    pub max_rank: u32,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct TalentTreeInfo {
    pub name: String,
    pub points: u32,
    pub talents: Vec<TalentInfo>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct StatInfo {
    pub key: String,
    pub value: f64,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct CharacterSheetInfo {
    pub character_id: String,
    pub name: String,
    pub class: Option<String>,
    pub race: Option<String>,
    pub level: u32,
    pub faction: String,
    pub spec: Option<String>,
    pub unspent_talents: Option<u32>,
    pub talents: Vec<TalentTreeInfo>,
    pub stats: Vec<StatInfo>,
    pub slots: Vec<SheetSlotInfo>,
    pub average_item_level: Option<f64>,
    pub missing_enchants: u32,
    pub upgrades: Vec<UpgradeInfo>,
    pub budget: i64,
    pub gear_seen_at: Option<i64>,
    /// `strength`, `agility`, `ranged`, `tank`, `caster`, `healer`; `None`
    /// when nothing tells it.
    pub role: Option<String>,
    /// `chosen`, `spec`, `gear` or `class`.
    pub role_source: Option<String>,
    /// Points per stat for the role, heaviest first.
    pub weights: Vec<StatInfo>,
    /// The addon has read the worn pieces' stats.
    pub worn_stats_known: bool,
    /// The best buys across slots, most points for the gold first.
    pub picks: Vec<UpgradeInfo>,
    /// Pieces on sale whose stats the addon reads at the next login.
    pub stats_pending: u32,
    /// `cat` or `bear` for a feral druid, from the talents.
    pub build_variant: Option<String>,
    /// Weapon types the talents improve.
    pub build_weapons: Vec<String>,
    /// The best piece on the whole auction house for each slot, whatever it
    /// costs.
    pub market_best: Vec<UpgradeInfo>,
}

fn stat_list(m: std::collections::BTreeMap<String, f64>) -> Vec<StatInfo> {
    m.into_iter().map(|(key, value)| StatInfo { key, value }).collect()
}

impl From<engine::Upgrade> for UpgradeInfo {
    fn from(u: engine::Upgrade) -> Self {
        UpgradeInfo {
            slot: u.slot,
            item_id: u.item_id,
            variant: u.variant,
            name: u.name,
            item_level: u.item_level,
            gain: u.gain,
            required_level: u.required_level,
            price: u.price,
            quality: u.quality,
            kind: u.kind,
            icon: u.icon,
            within_budget: u.within_budget,
            score_gain: u.score_gain,
            stats_source: u.stats_source,
            stats: stat_list(u.stats),
            deltas: u.deltas.into_iter().map(|d| StatInfo { key: d.key, value: d.value }).collect(),
            top_pick: u.top_pick,
        }
    }
}

impl From<engine::CharacterSheet> for CharacterSheetInfo {
    fn from(s: engine::CharacterSheet) -> Self {
        CharacterSheetInfo {
            character_id: s.character_id,
            name: s.name,
            class: s.class,
            race: s.race,
            level: s.level,
            faction: s.faction,
            spec: s.spec,
            unspent_talents: s.unspent_talents,
            talents: s
                .talents
                .into_iter()
                .map(|t| TalentTreeInfo {
                    name: t.name,
                    points: t.points,
                    talents: t.talents.into_iter().map(|x| TalentInfo { name: x.name, rank: x.rank, max_rank: x.max_rank }).collect(),
                })
                .collect(),
            stats: s.stats.into_iter().map(|(key, value)| StatInfo { key, value }).collect(),
            slots: s
                .slots
                .into_iter()
                .map(|x| SheetSlotInfo {
                    slot: x.slot,
                    item_id: x.item_id,
                    name: x.name,
                    icon: x.icon,
                    item_level: x.item_level,
                    quality: x.quality,
                    enchanted: x.enchanted,
                    enchantable: x.enchantable,
                    value: x.value,
                    stats: stat_list(x.stats),
                    score: x.score,
                })
                .collect(),
            average_item_level: s.average_item_level,
            missing_enchants: s.missing_enchants,
            upgrades: s.upgrades.into_iter().map(Into::into).collect(),
            budget: s.budget,
            gear_seen_at: s.gear_seen_at,
            role: s.role,
            role_source: s.role_source,
            weights: s.weights.into_iter().map(|w| StatInfo { key: w.key, value: w.value }).collect(),
            worn_stats_known: s.worn_stats_known,
            picks: s.picks.into_iter().map(Into::into).collect(),
            stats_pending: s.wanted.len() as u32,
            build_variant: s.build_variant,
            build_weapons: s.build_weapons,
            market_best: s.market_best.into_iter().map(Into::into).collect(),
        }
    }
}

// --------------------------------------------------------- addon diagnostics

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct AddonCheckInfo {
    pub name: String,
    pub ok: bool,
    pub detail: Option<String>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct AddonErrorInfo {
    pub at: i64,
    pub message: String,
    pub count: u32,
    /// The addon's version that recorded it.
    pub version: Option<String>,
    /// Recorded by another version than the one running now: listed, not
    /// counted among what needs attention.
    pub older: bool,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct AddonDiagnosticsInfo {
    pub selftest_at: Option<i64>,
    /// "<build>-<commit>" of the addon that ran the self-test.
    pub addon_build: Option<String>,
    pub passed: u32,
    pub total: u32,
    pub checks: Vec<AddonCheckInfo>,
    pub notes: Vec<String>,
    pub errors: Vec<AddonErrorInfo>,
    /// When the addon's last `/ac perf` report was written, and its lines
    /// (technical, in English, as in the diagnostics file).
    pub perf_at: Option<i64>,
    pub perf_lines: Vec<String>,
    /// The well-known addons running beside it (Auctionator, ElvUI…).
    pub coexist: Vec<String>,
}

// ----------------------------------------------------- diagnostics, backups

/// What the app knows and the engine does not, for the diagnostics file.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct DiagnosticsContextInfo {
    pub app_version: String,
    /// "123 · abc1234", or "dev".
    pub app_build: String,
    /// "macOS 14.5 (arm64)", "Windows 10.0.22631 (x86_64)".
    pub platform: String,
    /// The addon installed against the app's: `current`, `outdated`…
    pub addon_state: Option<String>,
    pub last_game_sync: Option<i64>,
    /// The credentials and notification addresses the app holds: taken out
    /// wherever they would show up, never written.
    pub secrets: Vec<String>,
}

/// A copy of the database kept beside it.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct BackupEntryInfo {
    /// The file's name: what a restore asks for.
    pub name: String,
    pub at: i64,
    /// `daily`, `migration` (before the data was updated for a new
    /// version), `restore` (the data as it was before a restore), `manual`.
    pub kind: String,
    /// The schema version of the data in the copy.
    pub schema: i64,
    pub bytes: u64,
}

impl From<capital_store::BackupInfo> for BackupEntryInfo {
    fn from(b: capital_store::BackupInfo) -> Self {
        BackupEntryInfo { name: b.name, at: b.at, kind: b.kind.as_str().to_string(), schema: b.schema, bytes: b.bytes }
    }
}

// ------------------------------------------------------------- calendar

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct EventItemInfo {
    pub item_id: Option<u32>,
    pub name: String,
    /// `up` or `down`: what the event tends to do to it.
    pub expect: String,
    pub why: String,
    pub market_value: Option<i64>,
    pub change_24h: Option<f64>,
    pub change_7d: Option<f64>,
    /// Percent change from the start of the run-up (two weeks before) to now.
    pub change_run_up: Option<f64>,
    /// Percent change since the event started.
    pub change_since_start: Option<f64>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct GameEventInfo {
    pub id: String,
    /// `raid`, `holiday`, `faire`, `patch`, `other` (an event of the
    /// game's calendar that is none of those) or `reset`.
    pub kind: String,
    pub starts_at: i64,
    pub ends_at: Option<i64>,
    /// Whether Blizzard announced it; when not, `source` says who did.
    pub announced: bool,
    pub source: String,
    pub title: String,
    pub detail: String,
    pub items: Vec<EventItemInfo>,
    pub run_up_from: i64,
    /// Median run-up change of the items expected to rise / to fall.
    pub measured_up: Option<f64>,
    pub measured_down: Option<f64>,
    /// The whole market over the same days.
    pub market_change: Option<f64>,
    /// What was measured day by day around it, in sentences.
    pub study: Vec<String>,
}

impl From<capital_engine::events::GameEvent> for GameEventInfo {
    fn from(e: capital_engine::events::GameEvent) -> Self {
        GameEventInfo {
            id: e.id,
            kind: e.kind,
            starts_at: e.starts_at,
            ends_at: e.ends_at,
            announced: e.announced,
            source: e.source,
            title: e.title,
            detail: e.detail,
            run_up_from: e.run_up_from,
            measured_up: e.measured_up,
            measured_down: e.measured_down,
            market_change: e.market_change,
            study: e.study,
            items: e
                .items
                .into_iter()
                .map(|i| EventItemInfo {
                    item_id: i.item_id,
                    name: i.name,
                    expect: match i.expect {
                        capital_engine::events::Expect::Up => "up".into(),
                        capital_engine::events::Expect::Down => "down".into(),
                    },
                    why: i.why,
                    market_value: i.market_value,
                    change_24h: i.change_24h,
                    change_7d: i.change_7d,
                    change_run_up: i.change_run_up,
                    change_since_start: i.change_since_start,
                })
                .collect(),
        }
    }
}

// ------------------------------------------------------------ cross-market

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct CrossCategory {
    pub category: String,
    pub items: u32,
    pub listed_value: i64,
    pub turnover_per_day: Option<i64>,
    pub days_of_supply: Option<f64>,
    pub liquidity: u8,
    /// Median of its items' prices here over their cheapest house.
    pub price_index: Option<f64>,
}

/// A house at a glance.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct CrossHouse {
    pub house: String,
    pub name: String,
    /// `direct`, `with_alt` or `none`.
    pub access: String,
    pub items: u32,
    pub auctions: u64,
    pub units: u64,
    pub listed_value: i64,
    pub outliers: u32,
    pub dormant_items: u32,
    pub dormant_value: i64,
    pub units_per_day: Option<f64>,
    pub turnover_per_day: Option<i64>,
    /// `measured`, `regional`, `scaled` or `none`.
    pub sales: String,
    pub days_of_supply: Option<f64>,
    pub median_price: i64,
    pub change_24h: Option<f64>,
    pub change_7d: Option<f64>,
    pub change_30d: Option<f64>,
    pub volatility: Option<f64>,
    pub age_secs: i64,
    pub with_sales: f64,
    pub with_history: f64,
    pub confidence: u8,
    pub cut_percent: f64,
    /// The house's size against the region's average faction house, by
    /// listings: the factor the feed's sales a day are sized by here
    /// (none for Blackwater, or before the sizes are known).
    pub house_factor: Option<f64>,
    pub categories: Vec<CrossCategory>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct CrossReason {
    pub factor: String,
    pub value: f64,
    pub points: f64,
}

/// A trade between two houses (or within one), with every cost.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct CrossTrade {
    pub item_id: u32,
    pub name: String,
    pub buy: String,
    pub sell: String,
    pub access: String,
    /// `immediate_flip`, `high_liquidity`, `low_competition`,
    /// `cross_market_arbitrage`, `speculative`, `saturation_risk`,
    /// `capital_trap` or `inaccessible`.
    pub kind: String,
    pub kind_name: String,
    pub quantity: u64,
    pub buy_unit: i64,
    pub buy_total: i64,
    pub exact_depth: bool,
    pub sell_unit: i64,
    pub gross: i64,
    pub cut: i64,
    pub transfer: i64,
    pub deposit: i64,
    pub deposit_loss: i64,
    pub net_revenue: i64,
    pub net_profit: i64,
    pub profit_unit: i64,
    pub capital: i64,
    pub roi: f64,
    pub days_to_sell: f64,
    pub daily_return: f64,
    pub liquidity_adjusted: f64,
    pub break_even: i64,
    pub max_buy: i64,
    pub max_quantity: u64,
    pub max_investment: i64,
    pub liquidity: u8,
    pub confidence: u8,
    pub sales: String,
    pub spike: Option<f64>,
    pub score: u8,
    pub reasons: Vec<CrossReason>,
    pub route: String,
    pub lines: Vec<String>,
    /// The trade's range from the destination's prices; `not_measured`
    /// where its sales are a scaled estimate (Blackwater).
    pub outcome: Option<OutcomeInfo>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct CrossSale {
    pub house: String,
    pub name: String,
    pub access: String,
    pub sell_unit: i64,
    pub net: i64,
    pub cut: i64,
    pub deposit: i64,
    pub deposit_loss: i64,
    pub days_to_sell: Option<f64>,
    pub sales: String,
    pub liquidity: u8,
    pub confidence: u8,
    pub outlier: bool,
}

/// Where to sell units the player holds.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct CrossStock {
    pub item_id: u32,
    pub name: String,
    pub quantity: u64,
    pub houses: Vec<CrossSale>,
    pub vendor: Option<i64>,
    pub best: String,
    pub best_name: String,
    pub best_net: i64,
    pub home_net: Option<i64>,
    pub gain: i64,
    pub vendor_better: bool,
    pub speculative: bool,
    pub line: String,
}

/// The houses of one region and ruleset compared for a character.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct CrossMarket {
    pub region: String,
    pub ruleset: String,
    pub character: String,
    pub character_id: String,
    pub home: String,
    pub other_faction_character: bool,
    pub capital: i64,
    pub houses: Vec<CrossHouse>,
    pub missing: Vec<String>,
    pub opportunities: Vec<CrossTrade>,
    pub plan: Vec<CrossTrade>,
    pub best: String,
    pub stock: Vec<CrossStock>,
    pub stock_gain: i64,
    pub notes: Vec<String>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct CrossBuyCost {
    pub units: u64,
    pub total: i64,
}

/// An item in one house.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct CrossHouseItem {
    pub house: String,
    pub name: String,
    pub access: String,
    pub min: i64,
    pub market: i64,
    pub median: i64,
    pub history_median: Option<i64>,
    pub quantity: u64,
    pub auctions: u32,
    pub sold_per_day: Option<f64>,
    pub sales: String,
    pub sell_through: Option<f64>,
    pub days_of_supply: Option<f64>,
    pub volatility: Option<f64>,
    pub change_7d: Option<f64>,
    pub change_30d: Option<f64>,
    pub spread: f64,
    pub net_unit: i64,
    pub days_to_sell: Option<f64>,
    pub buy_costs: Vec<CrossBuyCost>,
    pub exact_depth: bool,
    pub liquidity: u8,
    pub confidence: u8,
    pub outlier: bool,
    pub against_history: Option<f64>,
    /// Today's market value over the average price buyers paid in the
    /// region lately (over 3: what one seller asks, not the market).
    pub against_sales: Option<f64>,
    /// Daily market values, oldest first.
    pub history: Vec<i64>,
}

/// An item across the houses.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct CrossItem {
    pub item_id: u32,
    pub name: String,
    pub houses: Vec<CrossHouseItem>,
    pub buy_at: String,
    pub sell_at: String,
    pub opportunities: Vec<CrossTrade>,
    pub lines: Vec<String>,
}

impl From<capital_engine::OpportunityView> for CrossTrade {
    fn from(o: capital_engine::OpportunityView) -> Self {
        CrossTrade {
            item_id: o.item_id,
            name: o.name,
            buy: o.buy,
            sell: o.sell,
            access: o.access,
            kind: o.class,
            kind_name: o.class_name,
            quantity: o.quantity,
            buy_unit: o.buy_unit,
            buy_total: o.buy_total,
            exact_depth: o.exact_depth,
            sell_unit: o.sell_unit,
            gross: o.gross,
            cut: o.cut,
            transfer: o.transfer,
            deposit: o.deposit,
            deposit_loss: o.deposit_loss,
            net_revenue: o.net_revenue,
            net_profit: o.net_profit,
            profit_unit: o.profit_unit,
            capital: o.capital,
            roi: o.roi,
            days_to_sell: o.days_to_sell,
            daily_return: o.daily_return,
            liquidity_adjusted: o.liquidity_adjusted,
            break_even: o.break_even,
            max_buy: o.max_buy,
            max_quantity: o.max_quantity,
            max_investment: o.max_investment,
            liquidity: o.liquidity,
            confidence: o.confidence,
            sales: o.sales,
            spike: o.spike,
            score: o.score,
            reasons: o.reasons.into_iter().map(|r| CrossReason { factor: r.factor, value: r.value, points: r.points }).collect(),
            route: o.route,
            lines: o.lines,
            outcome: outcome_info(&o.outcome),
        }
    }
}

impl From<capital_engine::CrossMarketView> for CrossMarket {
    fn from(v: capital_engine::CrossMarketView) -> Self {
        CrossMarket {
            region: v.region,
            ruleset: v.ruleset,
            character: v.character,
            character_id: v.character_id,
            home: v.home,
            other_faction_character: v.other_faction_character,
            capital: v.capital,
            houses: v
                .houses
                .into_iter()
                .map(|h| CrossHouse {
                    house: h.house,
                    name: h.name,
                    access: h.access,
                    items: h.items,
                    auctions: h.auctions,
                    units: h.units,
                    listed_value: h.listed_value,
                    outliers: h.outliers,
                    dormant_items: h.dormant_items,
                    dormant_value: h.dormant_value,
                    units_per_day: h.units_per_day,
                    turnover_per_day: h.turnover_per_day,
                    sales: h.sales,
                    days_of_supply: h.days_of_supply,
                    median_price: h.median_price,
                    change_24h: h.change_24h,
                    change_7d: h.change_7d,
                    change_30d: h.change_30d,
                    volatility: h.volatility,
                    age_secs: h.age_secs,
                    with_sales: h.with_sales,
                    with_history: h.with_history,
                    confidence: h.confidence,
                    cut_percent: h.cut_percent,
                    house_factor: h.house_factor,
                    categories: h
                        .categories
                        .into_iter()
                        .map(|c| CrossCategory {
                            category: c.category,
                            items: c.items,
                            listed_value: c.listed_value,
                            turnover_per_day: c.turnover_per_day,
                            days_of_supply: c.days_of_supply,
                            liquidity: c.liquidity,
                            price_index: c.price_index,
                        })
                        .collect(),
                })
                .collect(),
            missing: v.missing,
            opportunities: v.opportunities.into_iter().map(CrossTrade::from).collect(),
            plan: v.plan.into_iter().map(CrossTrade::from).collect(),
            best: v.best,
            stock: v
                .stock
                .into_iter()
                .map(|l| CrossStock {
                    item_id: l.item_id,
                    name: l.name,
                    quantity: l.quantity,
                    houses: l
                        .houses
                        .into_iter()
                        .map(|s| CrossSale {
                            house: s.house,
                            name: s.name,
                            access: s.access,
                            sell_unit: s.sell_unit,
                            net: s.net,
                            cut: s.cut,
                            deposit: s.deposit,
                            deposit_loss: s.deposit_loss,
                            days_to_sell: s.days_to_sell,
                            sales: s.sales,
                            liquidity: s.liquidity,
                            confidence: s.confidence,
                            outlier: s.outlier,
                        })
                        .collect(),
                    vendor: l.vendor,
                    best: l.best,
                    best_name: l.best_name,
                    best_net: l.best_net,
                    home_net: l.home_net,
                    gain: l.gain,
                    vendor_better: l.vendor_better,
                    speculative: l.speculative,
                    line: l.line,
                })
                .collect(),
            stock_gain: v.stock_gain,
            notes: v.notes,
        }
    }
}

impl From<capital_engine::ItemComparisonView> for CrossItem {
    fn from(c: capital_engine::ItemComparisonView) -> Self {
        CrossItem {
            item_id: c.item_id,
            name: c.name,
            houses: c
                .houses
                .into_iter()
                .map(|h| CrossHouseItem {
                    house: h.house,
                    name: h.name,
                    access: h.access,
                    min: h.min,
                    market: h.market,
                    median: h.median,
                    history_median: h.history_median,
                    quantity: h.quantity,
                    auctions: h.auctions,
                    sold_per_day: h.sold_per_day,
                    sales: h.sales,
                    sell_through: h.sell_through,
                    days_of_supply: h.days_of_supply,
                    volatility: h.volatility,
                    change_7d: h.change_7d,
                    change_30d: h.change_30d,
                    spread: h.spread,
                    net_unit: h.net_unit,
                    days_to_sell: h.days_to_sell,
                    buy_costs: h.buy_costs.into_iter().map(|(units, total)| CrossBuyCost { units, total }).collect(),
                    exact_depth: h.exact_depth,
                    liquidity: h.liquidity,
                    confidence: h.confidence,
                    outlier: h.outlier,
                    against_history: h.against_history,
                    against_sales: h.against_sales,
                    history: h.history,
                })
                .collect(),
            buy_at: c.buy_at,
            sell_at: c.sell_at,
            opportunities: c.opportunities.into_iter().map(CrossTrade::from).collect(),
            lines: c.lines,
        }
    }
}

/// A zone's real map, drawn from the game installed on this Mac.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct GameMap {
    pub path: Option<String>,
    pub noted: bool,
}

/// One map of the Atlas: the world (kind 1), a continent (2) or a zone (3).
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct AtlasMapDto {
    pub map_id: u32,
    pub name: String,
    pub kind: u8,
    pub parent: Option<u32>,
    pub level_min: Option<u32>,
    pub level_max: Option<u32>,
    pub story: Option<String>,
    pub has_art: bool,
    pub flights: u32,
    pub entrances: u32,
    pub places: u32,
    pub nodes: u32,
    pub instances: u32,
}

/// A dungeon or raid of the game's Adventure Guide: Blizzard's own name,
/// description and picture.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct AtlasInstanceDto {
    pub id: u32,
    pub name: String,
    pub description: String,
    pub raid: bool,
    pub min_level: Option<u32>,
    pub tile: Option<String>,
    pub zone: Option<u32>,
    pub zone_name: Option<String>,
    pub forever: bool,
}

impl From<&capital_engine::atlas::AtlasInstance> for AtlasInstanceDto {
    fn from(i: &capital_engine::atlas::AtlasInstance) -> Self {
        AtlasInstanceDto {
            id: i.id,
            name: i.name.clone(),
            description: i.description.clone(),
            raid: i.raid,
            min_level: i.min_level,
            tile: i.tile.clone(),
            zone: i.zone,
            zone_name: i.zone_name.clone(),
            forever: i.forever,
        }
    }
}

impl From<&capital_engine::atlas::AtlasMap> for AtlasMapDto {
    fn from(m: &capital_engine::atlas::AtlasMap) -> Self {
        AtlasMapDto {
            map_id: m.map_id,
            name: m.name.clone(),
            kind: m.kind,
            parent: m.parent,
            level_min: m.levels.map(|l| l.0),
            level_max: m.levels.map(|l| l.1),
            story: m.story.clone(),
            has_art: m.has_art,
            flights: m.flights,
            entrances: m.entrances,
            places: m.places,
            nodes: m.nodes,
            instances: m.instances,
        }
    }
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct AtlasContinentDto {
    pub map: AtlasMapDto,
    pub zones: Vec<AtlasMapDto>,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct AtlasViewDto {
    pub world: Option<AtlasMapDto>,
    pub continents: Vec<AtlasContinentDto>,
    pub others: Vec<AtlasMapDto>,
    pub noted: u32,
    pub instances: Vec<AtlasInstanceDto>,
}

impl From<&capital_engine::atlas::AtlasView> for AtlasViewDto {
    fn from(v: &capital_engine::atlas::AtlasView) -> Self {
        AtlasViewDto {
            world: v.world.as_ref().map(AtlasMapDto::from),
            continents: v.continents.iter().map(|c| AtlasContinentDto { map: AtlasMapDto::from(&c.map), zones: c.zones.iter().map(AtlasMapDto::from).collect() }).collect(),
            others: v.others.iter().map(AtlasMapDto::from).collect(),
            noted: v.noted,
            instances: v.instances.iter().map(AtlasInstanceDto::from).collect(),
        }
    }
}

/// A named place on a map, in percent: a flight point, a dungeon's
/// entrance, a place the characters used, a rank trainer.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct AtlasPin {
    /// `flight`, `entrance`, `trainer`, `merchant`, `auction`, `bank`,
    /// `mail` or `rank` (a rank trainer of the path to 300).
    pub kind: String,
    pub name: String,
    /// What it is beyond its name: the profession and rank of a rank
    /// trainer, the faction a flight point serves, an auction house's house.
    pub detail: String,
    pub x: f64,
    pub y: f64,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct AtlasNodesDto {
    pub name: String,
    pub kind: String,
    pub count: u32,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct AtlasZoneDto {
    pub map: AtlasMapDto,
    pub parent_name: Option<String>,
    pub pins: Vec<AtlasPin>,
    pub nodes: Vec<AtlasNodesDto>,
    pub instances: Vec<AtlasInstanceDto>,
}

impl From<&capital_engine::atlas::AtlasZone> for AtlasZoneDto {
    fn from(z: &capital_engine::atlas::AtlasZone) -> Self {
        let faction = |f: Option<u8>| match f {
            Some(1) => "horde",
            Some(2) => "alliance",
            _ => "",
        };
        let mut pins: Vec<AtlasPin> = Vec::new();
        pins.extend(z.flights.iter().map(|f| AtlasPin { kind: "flight".into(), name: f.name.clone(), detail: faction(f.faction).into(), x: f.x, y: f.y }));
        pins.extend(z.entrances.iter().map(|e| AtlasPin { kind: "entrance".into(), name: e.name.clone(), detail: String::new(), x: e.x, y: e.y }));
        pins.extend(z.trainers.iter().map(|t| AtlasPin { kind: "rank".into(), name: t.name.clone(), detail: format!("{} {} {}", t.profession, t.rank, t.faction), x: t.x, y: t.y }));
        pins.extend(z.places.iter().map(|p| AtlasPin { kind: p.kind.clone(), name: p.name.clone(), detail: p.house.clone().unwrap_or_default(), x: p.x, y: p.y }));
        AtlasZoneDto {
            map: AtlasMapDto::from(&z.map),
            parent_name: z.parent_name.clone(),
            pins,
            nodes: z.nodes.iter().map(|n| AtlasNodesDto { name: n.name.clone(), kind: n.kind.clone(), count: n.count }).collect(),
            instances: z.instances.iter().map(AtlasInstanceDto::from).collect(),
        }
    }
}

// ------------------------------------------------------------- updates

/// The latest release against the running version.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct UpdateInfo {
    pub current: String,
    pub latest: String,
    /// The latest is a later version than the running one.
    pub newer: bool,
    /// The release's page (its notes).
    pub page: String,
    pub published_at: Option<String>,
    pub files: Vec<String>,
}

impl From<engine::updates::UpdateCheck> for UpdateInfo {
    fn from(u: engine::updates::UpdateCheck) -> Self {
        UpdateInfo { current: u.current, latest: u.latest, newer: u.newer, page: u.page, published_at: u.published_at, files: u.files }
    }
}

/// A failure as the player reads it (`plain_error`): what happened and
/// what to do, in the app's language, and the technical text for a bug
/// report (None when the message is all there is).
#[derive(Clone, Debug, PartialEq, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct PlainErrorInfo {
    pub message: String,
    pub detail: Option<String>,
}

/// What a launch found before the data was opened (`launch_check`).
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct LaunchCheckInfo {
    /// The version this one was updated from, to go back to.
    pub previous: Option<String>,
    /// The launches in a row before this one that did not finish starting.
    pub unfinished: u32,
    /// Offer going back now: two launches in a row did not finish starting.
    pub offer: bool,
    /// Going back had been prepared but this version started again: the
    /// data is as this version left it again.
    pub data_put_back: bool,
}

impl From<engine::rollback::LaunchCheck> for LaunchCheckInfo {
    fn from(c: engine::rollback::LaunchCheck) -> Self {
        LaunchCheckInfo { previous: c.previous, unfinished: c.unfinished, offer: c.offer, data_put_back: c.data_put_back }
    }
}

/// Data newer than this version reads (`newer_data`).
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct NewerDataInfo {
    /// The data's schema, and the newest this version reads.
    pub schema: i64,
    pub supported: i64,
    /// The newest copy this version reads, to put in place (None: none is
    /// left).
    pub copy: Option<BackupEntryInfo>,
}

impl From<engine::rollback::NewerData> for NewerDataInfo {
    fn from(n: engine::rollback::NewerData) -> Self {
        NewerDataInfo { schema: n.schema, supported: n.supported, copy: n.copy.map(Into::into) }
    }
}

/// What going back to the previous version does.
#[derive(Clone, Debug, PartialEq, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct RollbackInfo {
    pub previous: String,
    /// Its installer or disk image is kept on this computer: no download.
    pub kept: bool,
    /// `unchanged` (it reads the data as it is), `restore` (the data goes
    /// back to the copy taken at `copy_at`, before this version changed it;
    /// the data as it is now stays in a copy) or `impossible` (it cannot
    /// read the data and no copy it can read is left: going back is
    /// refused).
    pub data: String,
    pub copy_at: Option<i64>,
}

impl From<engine::rollback::RollbackPlan> for RollbackInfo {
    fn from(p: engine::rollback::RollbackPlan) -> Self {
        use engine::rollback::DataPlan;
        let (data, copy_at) = match &p.data {
            DataPlan::Unchanged => ("unchanged", None),
            DataPlan::Restore(c) => ("restore", Some(c.at)),
            DataPlan::Impossible => ("impossible", None),
        };
        RollbackInfo { previous: p.previous, kept: p.kept, data: data.into(), copy_at }
    }
}

// ------------------------------------------------- planned against realised

/// One recipe crafted in a period: what the app expected of its batches
/// when they were made, beside what their units brought once sold.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct CraftResultInfo {
    pub spell_id: u32,
    pub recipe: String,
    pub product_id: Option<u32>,
    pub product_name: String,
    pub batches: u32,
    pub crafts: u32,
    pub units_made: u64,
    pub units_sold: u64,
    /// Reagents bought for these crafts (their FIFO cost).
    pub cost: i64,
    /// Reagent units no purchase accounts for (gathered by you).
    pub own_reagent_units: u64,
    /// Net received for the units sold.
    pub revenue: i64,
    pub cost_of_sold: i64,
    pub realized: i64,
    pub expected_net_per_unit: Option<i64>,
    pub realized_net_per_unit: Option<i64>,
    pub expected_profit_of_sold: Option<i64>,
    pub expected_cost: Option<i64>,
}

impl From<engine::craft_results::CraftResult> for CraftResultInfo {
    fn from(r: engine::craft_results::CraftResult) -> Self {
        CraftResultInfo {
            spell_id: r.spell_id,
            recipe: r.recipe,
            product_id: r.product_id,
            product_name: r.product_name,
            batches: r.batches,
            crafts: r.crafts,
            units_made: r.units_made,
            units_sold: r.units_sold,
            cost: r.cost,
            own_reagent_units: r.own_reagent_units,
            revenue: r.revenue,
            cost_of_sold: r.cost_of_sold,
            realized: r.realized,
            expected_net_per_unit: r.expected_net_per_unit,
            realized_net_per_unit: r.realized_net_per_unit,
            expected_profit_of_sold: r.expected_profit_of_sold,
            expected_cost: r.expected_cost,
        }
    }
}

// ------------------------------------------------------ recipe ranking

/// One recipe of the Production page's list, with the figures it sorts and
/// filters by (`capital_engine::recipe_rank`). Each `*_why` says how the
/// figure was worked out, or why it is unknown (`None`).
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct RankedRecipeInfo {
    /// One craft valued, as every page values it.
    pub craft: Craft,
    /// No character of the view knows it; it has a source to learn it from.
    pub to_learn: bool,
    pub cooldown: bool,
    pub skill_required: Option<u32>,
    /// Crafts a day at the player's share of the product's sales.
    pub crafts_a_day: Option<f64>,
    /// A day's batch, in crafts (one at least).
    pub batch_crafts: u32,
    pub daily: Option<i64>,
    pub daily_why: String,
    /// Whole crafts over seven days, capped by the demand.
    pub weekly: Option<i64>,
    pub weekly_crafts: Option<u32>,
    pub weekly_why: String,
    /// Profit over the materials of a craft (1.5 = 150 %).
    pub roi: Option<f64>,
    pub roi_why: String,
    /// To learn: days to earn the recipe's price back; known: days until a
    /// day's batch sells.
    pub payback_days: Option<f64>,
    pub payback_why: String,
    pub sold_per_day: Option<f64>,
    pub sell_days: Option<f64>,
    pub liquidity_why: String,
    /// The materials of a day's batch.
    pub capital: Option<i64>,
    pub capital_why: String,
    /// The capital, plus the recipe's price when it is still to learn.
    pub start_cost: Option<i64>,
    /// Percent the product's price moved before the event measured.
    pub event_change: Option<f64>,
    pub event_why: String,
    /// `None`: rarity not measured.
    pub rare: Option<bool>,
    pub rarity_why: String,
    /// To learn: the cheapest gold price, its source (`auction`,
    /// `merchant`, `trainer`, `favor`, `drop`) and every source in words.
    pub learn_price: Option<i64>,
    pub learn_source: Option<String>,
    pub learn_sources: Vec<String>,
}

impl From<engine::recipe_rank::RankedRecipe> for RankedRecipeInfo {
    fn from(r: engine::recipe_rank::RankedRecipe) -> Self {
        RankedRecipeInfo {
            craft: Craft::from(&r.eval),
            to_learn: r.to_learn,
            cooldown: r.cooldown,
            skill_required: r.skill_required,
            crafts_a_day: r.crafts_a_day,
            batch_crafts: r.batch_crafts,
            daily: r.daily,
            daily_why: r.daily_why,
            weekly: r.weekly,
            weekly_crafts: r.weekly_crafts,
            weekly_why: r.weekly_why,
            roi: r.roi,
            roi_why: r.roi_why,
            payback_days: r.payback_days,
            payback_why: r.payback_why,
            sold_per_day: r.sold_per_day,
            sell_days: r.sell_days,
            liquidity_why: r.liquidity_why,
            capital: r.capital,
            capital_why: r.capital_why,
            start_cost: r.start_cost,
            event_change: r.event_change,
            event_why: r.event_why,
            rare: r.rare,
            rarity_why: r.rarity_why,
            learn_price: r.learn_price,
            learn_source: r.learn_source,
            learn_sources: r.learn_sources,
        }
    }
}

/// The Production page's list of recipes: the known ones and those still to
/// learn with a known source, daily profit first; with the gold the plan
/// may spend (the budget filter's).
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct RecipeRankingInfo {
    pub market: String,
    pub character_name: Option<String>,
    pub professions: Vec<String>,
    pub gold: Option<i64>,
    pub budget: Option<i64>,
    pub budget_why: String,
    pub share: f64,
    pub recipes: Vec<RankedRecipeInfo>,
}

impl From<engine::recipe_rank::RecipeRanking> for RecipeRankingInfo {
    fn from(v: engine::recipe_rank::RecipeRanking) -> Self {
        RecipeRankingInfo {
            market: v.market,
            character_name: v.character_name,
            professions: v.professions,
            gold: v.gold,
            budget: v.budget,
            budget_why: v.budget_why,
            share: v.share,
            recipes: v.recipes.into_iter().map(RankedRecipeInfo::from).collect(),
        }
    }
}

// ------------------------------------------------- recipes as investments

/// A recipe item on sale that a character of the account could use: what
/// it costs, what one craft earns and in how long it pays for itself.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct RecipeOfferInfo {
    pub item_id: u32,
    pub item_name: String,
    pub icon: Option<String>,
    pub quality: Option<u8>,
    pub recipe: String,
    pub profession: String,
    pub skill: Option<u32>,
    pub product_id: u32,
    pub product_name: String,
    pub price: i64,
    pub auctions: u32,
    pub profit: Option<i64>,
    pub sold_per_day: Option<f64>,
    pub cooldown: bool,
    pub learners: Vec<String>,
    pub later: Vec<String>,
    pub known_by: Vec<String>,
    pub crafts_to_pay_back: Option<u32>,
    pub days_to_pay_back: Option<f64>,
    /// `good`, `slow`, `bad`, `unknown`, `known`.
    pub verdict: String,
    pub reason: String,
    /// The chance, in tenths, that it pays for itself within 30 days as
    /// the house's margins have faded, and the median day among the times
    /// it does ("within 30 days 7 times in 10 (usually in 9 days)"); none:
    /// too little history ("first estimate").
    pub payback_tenths: Option<u8>,
    pub payback_days_p50: Option<f64>,
    /// Where `price` comes from: `auction`, `merchant`, `trainer`; `favor`
    /// when only Merchant's Favor buys it (`price` 0: never a gold value).
    #[serde(default)]
    pub source: String,
    #[serde(default)]
    pub auction_price: Option<i64>,
    /// The cheapest merchant the addon saw selling it for gold: price of
    /// one, who (and where), how many it had left (none: no limit).
    #[serde(default)]
    pub merchant_price: Option<i64>,
    #[serde(default)]
    pub merchant: String,
    #[serde(default)]
    pub merchant_left: Option<u32>,
    /// Its cost in Merchant's Favor at a merchant the addon saw, and who.
    #[serde(default)]
    pub favor: Option<u32>,
    #[serde(default)]
    pub favor_merchant: String,
    /// A trainer's window read in game lists it: skill and price.
    #[serde(default)]
    pub trainer_skill: Option<u32>,
    #[serde(default)]
    pub trainer_cost: Option<i64>,
    /// The game client's own words on where the recipe comes from.
    #[serde(default)]
    pub source_text: Option<String>,
    /// Every source in words, the price's first.
    #[serde(default)]
    pub sources: Vec<String>,
}

impl From<engine::recipe_offers::RecipeOffer> for RecipeOfferInfo {
    fn from(o: engine::recipe_offers::RecipeOffer) -> Self {
        RecipeOfferInfo {
            item_id: o.item_id,
            item_name: o.item_name,
            icon: o.icon,
            quality: o.quality,
            recipe: o.recipe,
            profession: o.profession,
            skill: o.skill,
            product_id: o.product_id,
            product_name: o.product_name,
            price: o.price,
            auctions: o.auctions,
            profit: o.profit,
            sold_per_day: o.sold_per_day,
            cooldown: o.cooldown,
            learners: o.learners,
            later: o.later,
            known_by: o.known_by,
            crafts_to_pay_back: o.crafts_to_pay_back,
            days_to_pay_back: o.days_to_pay_back,
            verdict: o.verdict,
            reason: o.reason,
            payback_tenths: o.payback_tenths,
            payback_days_p50: o.payback_days_p50,
            source: o.source,
            auction_price: o.auction_price,
            merchant_price: o.merchant_price,
            merchant: o.merchant,
            merchant_left: o.merchant_left,
            favor: o.favor,
            favor_merchant: o.favor_merchant,
            trainer_skill: o.trainer_skill,
            trainer_cost: o.trainer_cost,
            source_text: o.source_text,
            sources: o.sources,
        }
    }
}

// ------------------------------------------------------ the path to 300

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct LevelingReagentInfo {
    pub item_id: u32,
    pub name: String,
    pub quantity: u64,
    /// Taken from the bags, the bank or an earlier step.
    pub have: u64,
    pub buy: u64,
    /// Units the house does not list right now.
    pub short: u64,
}

/// A step of the path: a stretch on one recipe, or a rank to learn.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct LevelingStepInfo {
    /// `craft` or `rank`.
    pub kind: String,
    pub title: String,
    pub from: u32,
    pub to: u32,
    pub spell_id: u32,
    pub crafts: u64,
    /// Crafts that are enough 19 times in 20.
    pub crafts_95: u64,
    pub cost: i64,
    pub recipe_cost: i64,
    pub recovered: i64,
    pub net: i64,
    pub extra_cost: i64,
    /// `known`, `trainer`, `trainer_estimated`, `vendor` or `auction`.
    pub learn: String,
    pub learn_skill: u32,
    pub learn_item: u32,
    pub reagents: Vec<LevelingReagentInfo>,
    pub product_id: u32,
    pub product: String,
    pub made: u64,
    pub to_auction: u64,
    pub to_vendor: u64,
    /// `apprentice` … `artisan`, for a rank.
    pub rank: String,
    /// `trainer`, `book` or `quest`, for a rank.
    pub how: String,
    /// What the trainer asks for a rank (read in a trainer's window:
    /// `fee_known`); a book's or a quest's rank asks nothing (known, 0).
    pub fee: i64,
    pub fee_known: bool,
    /// Who sells the recipe's item and where, when a merchant the addon
    /// saw sells it ("Merchant (Zone)").
    pub learn_where: String,
    /// What the crafts over the average (enough 19 times in 20) cost in
    /// materials.
    pub spare_cost: i64,
    /// The best other recipes weighed for the stretch, and the recipes
    /// that give points there and could not be used, with why.
    pub alternatives: Vec<LevelingAlternativeInfo>,
    pub excluded: Vec<LevelingExcludedInfo>,
    /// Both in one sentence (also the last of `lines`).
    pub alt_line: String,
    /// The step in sentences, its sum included.
    pub lines: Vec<String>,
}

/// A recipe that could take a stretch instead of the path's own.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct LevelingAlternativeInfo {
    pub spell_id: u32,
    pub name: String,
    /// What the stretch would cost more in gold on it (below zero: less,
    /// for more crafts).
    pub extra: i64,
    pub crafts: u64,
    /// Crafts more (below zero: fewer) than the path's recipe takes.
    pub extra_crafts: i64,
    /// Its price, counted in `extra`.
    pub recipe_cost: i64,
}

/// A recipe that gives points in a stretch and could not be used.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct LevelingExcludedInfo {
    pub spell_id: u32,
    pub name: String,
    /// `no_source`, `no_price`, `not_taught`, `doubtful`, `cooldown`.
    pub why: String,
    /// The reason in words.
    pub text: String,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct LevelingBuyInfo {
    pub item_id: u32,
    pub name: String,
    pub quantity: u64,
    pub short: u64,
    pub total: i64,
    pub vendor: bool,
    /// An essence bought by way of the other essence of its tier (split or
    /// combined in the bags), in words: "Buy 2 Greater Eternal Essence to
    /// split (right-click): 6 Lesser Eternal Essence at 1g 20s each instead
    /// of 1g 50s".
    pub convert_text: Option<String>,
}

/// The cheapest way from a character's skill to the target, at today's
/// prices of one house.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct LevelingViewInfo {
    pub profession: String,
    pub profession_name: String,
    pub character_id: String,
    pub character: String,
    pub skill: u32,
    pub cap: u32,
    pub level: u32,
    pub to: u32,
    pub target: u32,
    pub steps: Vec<LevelingStepInfo>,
    pub shopping: Vec<LevelingBuyInfo>,
    pub cost_materials: i64,
    pub cost_recipes: i64,
    pub recovered: i64,
    pub net: i64,
    pub crafts: u64,
    pub rank_costs: i64,
    /// What trainers ask for the ranks on the way (as their windows read in
    /// game said), and how many ranks' fees are not known (not counted).
    pub rank_fees: i64,
    pub fees_unknown: u32,
    pub spare_crafts: u64,
    /// What the materials of the spare crafts cost.
    pub spare_cost: i64,
    /// The net cost with everything: materials, recipes, ranks (books,
    /// quests, known fees), less what is sold back; below zero a gain.
    pub total: i64,
    /// The gold to keep aside to be safe 19 times in 20 (the spare crafts'
    /// materials, recipes and ranks included, before selling back).
    pub keep_aside: i64,
    /// Why the path ends before the target, in words (empty when it does not).
    pub stop: String,
    pub notes: Vec<String>,
    pub market: String,
    pub priced_at: i64,
    /// The path's net cost as a range ("reaching 300 costs about 85g (70
    /// to 110)"); a point and "first estimate" without the house's bands.
    pub cost_outcome: Option<OutcomeInfo>,
}

impl From<engine::leveling::LevelingView> for LevelingViewInfo {
    fn from(v: engine::leveling::LevelingView) -> Self {
        LevelingViewInfo {
            profession: v.profession,
            profession_name: v.profession_name,
            character_id: v.character_id,
            character: v.character,
            skill: v.skill,
            cap: v.cap,
            level: v.level,
            to: v.to,
            target: v.target,
            steps: v
                .steps
                .into_iter()
                .map(|s| LevelingStepInfo {
                    kind: s.kind,
                    title: s.title,
                    from: s.from,
                    to: s.to,
                    spell_id: s.spell_id,
                    crafts: s.crafts,
                    crafts_95: s.crafts_95,
                    cost: s.cost,
                    recipe_cost: s.recipe_cost,
                    recovered: s.recovered,
                    net: s.net,
                    extra_cost: s.extra_cost,
                    learn: s.learn,
                    learn_skill: s.learn_skill,
                    learn_item: s.learn_item,
                    reagents: s.reagents.into_iter().map(|r| LevelingReagentInfo { item_id: r.item_id, name: r.name, quantity: r.quantity, have: r.have, buy: r.buy, short: r.short }).collect(),
                    product_id: s.product_id,
                    product: s.product,
                    made: s.made,
                    to_auction: s.to_auction,
                    to_vendor: s.to_vendor,
                    rank: s.rank,
                    how: s.how,
                    fee: s.fee,
                    fee_known: s.fee_known,
                    learn_where: s.learn_where,
                    spare_cost: s.spare_cost,
                    alternatives: s
                        .alternatives
                        .into_iter()
                        .map(|a| LevelingAlternativeInfo { spell_id: a.spell_id, name: a.name, extra: a.extra, crafts: a.crafts, extra_crafts: a.extra_crafts, recipe_cost: a.recipe_cost })
                        .collect(),
                    excluded: s.excluded.into_iter().map(|e| LevelingExcludedInfo { spell_id: e.spell_id, name: e.name, why: e.why, text: e.text }).collect(),
                    alt_line: s.alt_line,
                    lines: s.lines,
                })
                .collect(),
            shopping: v.shopping.into_iter().map(|b| LevelingBuyInfo { item_id: b.item_id, name: b.name, quantity: b.quantity, short: b.short, total: b.total, vendor: b.vendor, convert_text: b.convert_text }).collect(),
            cost_materials: v.cost_materials,
            cost_recipes: v.cost_recipes,
            recovered: v.recovered,
            net: v.net,
            crafts: v.crafts,
            rank_costs: v.rank_costs,
            rank_fees: v.rank_fees,
            fees_unknown: v.fees_unknown,
            spare_crafts: v.spare_crafts,
            spare_cost: v.spare_cost,
            total: v.total,
            keep_aside: v.keep_aside,
            stop: v.stop,
            // (What to convert first: it is the one to act on.)
            notes: v.held.into_iter().chain(v.notes).collect(),
            market: v.market,
            priced_at: v.priced_at,
            cost_outcome: outcome_info(&v.cost_outcome),
        }
    }
}

// ------------------------------------------------------------- gold goal

/// A gold goal and how far it is, against the account's own measured pace.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct GoldGoalInfo {
    pub current: i64,
    pub goal: i64,
    pub deadline: i64,
    pub remaining: i64,
    pub days_left: f64,
    pub needed_per_day: Option<i64>,
    pub pace_per_day: Option<i64>,
    pub pace_days: f64,
    pub eta: Option<i64>,
    /// The pace's range over the days measured (a quarter of the days
    /// below it, a quarter above), and the dates they give.
    pub pace_low: Option<i64>,
    pub pace_high: Option<i64>,
    pub eta_early: Option<i64>,
    pub eta_late: Option<i64>,
    /// Gold of the days far below the usual one, left out of the pace
    /// (one-off spending: a mount, a recipe).
    pub one_off_spending: i64,
    /// What the goal shows: `odds` (the chance from the account's own
    /// days), `not_measurable` (fewer than three days of the gold record:
    /// no number), `reached`, `past` (deadline passed), `pace_only` (the
    /// odds did not pass their gate).
    #[serde(default)]
    pub odds: String,
    /// The chance of reaching it by the deadline in tenths ("if you make
    /// no extraordinary purchase") and its word: `almost_sure`, `likely`,
    /// `in_the_balance`, `hard`, `very_hard`.
    #[serde(default)]
    pub reach_tenths: Option<u8>,
    #[serde(default)]
    pub reach_word: Option<String>,
    /// When it is reached: P10, median, P90 (`None`: later than the days
    /// followed).
    #[serde(default)]
    pub eta_p10: Option<i64>,
    #[serde(default)]
    pub eta_p50: Option<i64>,
    #[serde(default)]
    pub eta_p90: Option<i64>,
    /// Today's plan beside what the goal needs a day: band and mean.
    #[serde(default)]
    pub plan_p10: Option<i64>,
    #[serde(default)]
    pub plan_p50: Option<i64>,
    #[serde(default)]
    pub plan_p90: Option<i64>,
    #[serde(default)]
    pub plan_mean: Option<i64>,
    /// What moves the odds most (`one_more_day`, `long_time`,
    /// `no_reserve`, `three_more_days`) and the tenths it gives.
    #[serde(default)]
    pub lever: Option<String>,
    #[serde(default)]
    pub lever_tenths: Option<u8>,
    /// The texts in the app's language: head ("7 in 10 · likely"), the
    /// sentence, what it needs a day against today's plan, the lever, the
    /// notes.
    #[serde(default)]
    pub headline: String,
    #[serde(default)]
    pub sentence: String,
    #[serde(default)]
    pub need_text: String,
    #[serde(default)]
    pub lever_text: Option<String>,
    #[serde(default)]
    pub notes: Vec<String>,
    /// The plan's value measured ten days (its trend) and whether the
    /// trend entered the odds; days of record and days played.
    #[serde(default)]
    pub trend_measured: bool,
    #[serde(default)]
    pub trend_used: bool,
    #[serde(default)]
    pub history_days: u32,
    #[serde(default)]
    pub played_days: u32,
    /// The one-off spending the odds left out.
    #[serde(default)]
    pub goal_one_off: i64,
}

/// The hours (UTC) the player lists at, which the length of an auction is
/// worked out on: measured on a week of his days at the auction house, or
/// his region's evening (and lunch, morning) until then.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ListHoursInfo {
    pub hours: Vec<u32>,
    pub measured: bool,
    /// In the app's language.
    pub text: String,
}

/// A day the odds of a goal were said, and what came of it.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct GoalLogInfo {
    pub day: i64,
    pub goal: i64,
    pub deadline: i64,
    pub gold: i64,
    pub tenths: Option<u8>,
    pub needed_per_day: Option<i64>,
    pub plan: Option<i64>,
    /// At the deadline: reached or not, the gold then.
    pub reached: Option<bool>,
    pub final_gold: Option<i64>,
    /// "On 12 December the app said 7 in 10." (app's language).
    pub text: String,
}

impl From<engine::goal::GoalLogEntry> for GoalLogInfo {
    fn from(g: engine::goal::GoalLogEntry) -> Self {
        GoalLogInfo {
            day: g.day,
            goal: g.goal,
            deadline: g.deadline,
            gold: g.gold,
            tenths: g.tenths,
            needed_per_day: g.needed_per_day,
            plan: g.plan,
            reached: g.reached,
            final_gold: g.final_gold,
            text: g.text,
        }
    }
}

impl From<engine::terminal::GoldGoal> for GoldGoalInfo {
    fn from(g: engine::terminal::GoldGoal) -> Self {
        GoldGoalInfo {
            current: g.current,
            goal: g.goal,
            deadline: g.deadline,
            remaining: g.remaining,
            days_left: g.days_left,
            needed_per_day: g.needed_per_day,
            pace_per_day: g.pace_per_day,
            pace_days: g.pace_days,
            eta: g.eta,
            pace_low: g.pace_low,
            pace_high: g.pace_high,
            eta_early: g.eta_early,
            eta_late: g.eta_late,
            one_off_spending: g.one_off_spending,
            odds: g.odds,
            reach_tenths: g.reach_tenths,
            reach_word: g.reach_word,
            eta_p10: g.eta_p10,
            eta_p50: g.eta_p50,
            eta_p90: g.eta_p90,
            plan_p10: g.plan_p10,
            plan_p50: g.plan_p50,
            plan_p90: g.plan_p90,
            plan_mean: g.plan_mean,
            lever: g.lever,
            lever_tenths: g.lever_tenths,
            headline: g.headline,
            sentence: g.sentence,
            need_text: g.need_text,
            lever_text: g.lever_text,
            notes: g.notes,
            trend_measured: g.trend_measured,
            trend_used: g.trend_used,
            history_days: g.history_days,
            played_days: g.played_days,
            goal_one_off: g.goal_one_off,
        }
    }
}

/// A goal the player can pick (a choice, never a typed number): the gold
/// goal, or a profession of a character at 300 with the gold its path
/// derives at today's prices.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct GoalChoiceInfo {
    /// `gold` or `profession`.
    pub kind: String,
    pub character_id: String,
    pub character: String,
    pub profession: String,
    pub profession_name: String,
    pub skill: u32,
    pub target: u32,
    /// The gold to have for the next stretch and the whole path (none
    /// without prices).
    pub next_gold: Option<i64>,
    pub whole_gold: Option<i64>,
    pub label: String,
}

impl From<engine::goal::GoalChoice> for GoalChoiceInfo {
    fn from(c: engine::goal::GoalChoice) -> Self {
        GoalChoiceInfo {
            kind: c.kind,
            character_id: c.character_id,
            character: c.character,
            profession: c.profession,
            profession_name: c.profession_name,
            skill: c.skill,
            target: c.target,
            next_gold: c.next_gold,
            whole_gold: c.whole_gold,
            label: c.label,
        }
    }
}

/// A phase of a goal: `sell`, `earn` (with its chance and dates), `buy`,
/// `craft`, `rank`, `level` (a level the next rank asks), `rest`, `stop`.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct GoalPhaseInfo {
    pub kind: String,
    pub title: String,
    pub detail: String,
    pub gold: i64,
    pub from: u32,
    pub to: u32,
    /// It can be done now (a purchase within what can be spent).
    pub now: bool,
    pub tenths: Option<u8>,
    pub word: Option<String>,
    pub eta_p10: Option<i64>,
    pub eta_p50: Option<i64>,
    pub eta_p90: Option<i64>,
    /// What a rank's requirement rests on: `guides`, `original`, `game`.
    pub basis: String,
}

impl From<engine::goal::GoalPhase> for GoalPhaseInfo {
    fn from(p: engine::goal::GoalPhase) -> Self {
        GoalPhaseInfo {
            kind: p.kind,
            title: p.title,
            detail: p.detail,
            gold: p.gold,
            from: p.from,
            to: p.to,
            now: p.now,
            tenths: p.tenths,
            word: p.word,
            eta_p10: p.eta_p10,
            eta_p50: p.eta_p50,
            eta_p90: p.eta_p90,
            basis: p.basis,
        }
    }
}

/// A goal of a kind other than gold (a profession at 300), with the gold
/// it derives, the capital rule on its next stretch and its phases.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct GoalPlanInfo {
    pub kind: String,
    pub character_id: String,
    pub character: String,
    pub profession: String,
    pub profession_name: String,
    pub skill: u32,
    pub target: u32,
    pub reach: u32,
    pub deadline: i64,
    /// The next stretch's gold (to keep aside) and the whole path's.
    pub derived_gold: i64,
    pub whole_gold: i64,
    pub money: i64,
    pub reserve: i64,
    pub spendable: i64,
    pub missing: i64,
    pub to_have: i64,
    /// `ok`, `sell_first`, `short`, `reached`, `no_path`.
    pub verdict: String,
    pub reserve_share: f64,
    pub headline: String,
    pub sentence: String,
    pub phases: Vec<GoalPhaseInfo>,
    pub notes: Vec<String>,
    /// The earning phase as a gold goal with its odds.
    pub earn: Option<GoldGoalInfo>,
}

impl From<engine::goal::GoalPlan> for GoalPlanInfo {
    fn from(p: engine::goal::GoalPlan) -> Self {
        GoalPlanInfo {
            kind: p.kind,
            character_id: p.character_id,
            character: p.character,
            profession: p.profession,
            profession_name: p.profession_name,
            skill: p.skill,
            target: p.target,
            reach: p.reach,
            deadline: p.deadline,
            derived_gold: p.derived_gold,
            whole_gold: p.whole_gold,
            money: p.money,
            reserve: p.reserve,
            spendable: p.spendable,
            missing: p.missing,
            to_have: p.to_have,
            verdict: p.verdict,
            reserve_share: p.reserve_share,
            headline: p.headline,
            sentence: p.sentence,
            phases: p.phases.into_iter().map(GoalPhaseInfo::from).collect(),
            notes: p.notes,
            earn: p.earn.map(GoldGoalInfo::from),
        }
    }
}

// ---------------------------------------------------------- today's plan

/// A line of today's plan.
/// An item the player asked never to be offered.
#[derive(Clone, Debug, PartialEq, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ExcludedItemInfo {
    pub item_id: u32,
    pub name: String,
}

#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct PlanLineInfo {
    /// `craft`, `flip`, `carry`, `sell`, `resale`, `disenchant` or
    /// `cooldown` (a profession cooldown ready now: its one craft).
    pub kind: String,
    /// The line's key (`skip_move` takes it).
    #[serde(default)]
    pub key: String,
    pub item_id: u32,
    pub spell_id: u32,
    pub name: String,
    /// Crafts (a batch) or units.
    pub quantity: u64,
    /// What it would have had without the plan's limits (the "40").
    pub wanted: u64,
    /// The gold it ties up (none for a sale from stock).
    pub gold: i64,
    /// Minutes, when the player's times are measured for what the line
    /// does; else why not, in words ("not measured: the trip to the
    /// merchant").
    pub minutes: Option<f64>,
    #[serde(default)]
    pub minutes_why: Option<String>,
    /// What the line adds to the day: a batch, a bargain or a trade, its
    /// profit; a sale from stock, what it brings over a merchant's price
    /// (the goods are already yours).
    pub outcome: OutcomeInfo,
    /// Where the outcome comes from, in words; it says why there is no
    /// band nor chance of a loss when there is none.
    #[serde(default)]
    pub evidence_text: String,
    /// `whole`, `value`, `cash`, `time`, `item_cap`.
    pub stop: String,
    /// A batch: `share`, `own_pace`, `liquidity`, `supply_ahead`, `cash`, `price`,
    /// `max`, `cooldown`, `materials`.
    pub limit: Option<String>,
    pub share_cap: u32,
    pub next_sells_tenths: Option<u8>,
    /// Days until the line's gold comes back, by one rule for every kind
    /// (its units at the house's sales a day, your share of them), and the
    /// sentence that says it, or why it is not known.
    pub sell_days: Option<f64>,
    pub sell_text: Option<String>,
    /// Why it has this quantity, in the app's language ("12, not 40: the
    /// next one sells 6 times in 10 and does not cover its materials").
    /// A sale from stock: the length to list it for and how fast it sells
    /// (`within_day`, `two_or_three`, `slow`), for a page's tags; `why`
    /// says the same in words.
    pub duration_hours: Option<u32>,
    pub speed: Option<String>,
    /// A cooldown: what it is worth a day (a craft's profit over its
    /// length), its length, and whether that is the table's estimate.
    #[serde(default)]
    pub per_day: Option<i64>,
    #[serde(default)]
    pub cooldown_secs: Option<u32>,
    #[serde(default)]
    pub cooldown_estimated: bool,
    /// A batch: where its units go (`auction`, `disenchant`, …).
    #[serde(default)]
    pub outlet: Option<String>,
    pub why: String,
    /// Signs that the line may be wrong in the game (`bag`, `fell`,
    /// `spike`, `holiday`, `churn`, `return`, `crumbs`, `never`, `today`: a
    /// craft that pays at today's price only), and their words: it is never the next move.
    #[serde(default)]
    pub doubt: Vec<String>,
    #[serde(default)]
    pub doubt_text: Option<String>,
    /// How the last advice of this kind and item went: "Last time (12
    /// December): expected +3g 10s, made +2g 40s; sold 18 of 20 in about 2
    /// days".
    pub last_time: Option<String>,
    /// Essences split or combined in the bags, in words: a batch's bought
    /// as the other essence of their tier, or a sale from stock converted
    /// first.
    #[serde(default)]
    pub essence_note: Option<String>,
    /// A sale of goods another character holds, all or in part: who, in
    /// words ("Bram has them: log in with that character."), and the
    /// character when the plan's has none of them.
    #[serde(default)]
    pub held_text: Option<String>,
    #[serde(default)]
    pub held_by: Option<String>,
    /// The action in a few words, for a simple card ("Craft 10", "Buy 12,
    /// at most 1g 20s each, and resell at auction", "Sell 5"); a
    /// purchase's most a unit may cost.
    #[serde(default)]
    pub advice: String,
    #[serde(default)]
    pub buy_max: Option<i64>,
    /// When the gold is back, in words ("within the day", "in ~2 days",
    /// "unknown").
    #[serde(default)]
    pub sell_when: String,
    /// The advanced figures, each `None` with why (shown on hover) when
    /// this house's data do not say it: the expected profit over the gold
    /// tied up; units sold a day here and on sale now of what the line
    /// sells; the chance a 24-hour listing sells its units out (0 to 1).
    #[serde(default)]
    pub roi: Option<f64>,
    #[serde(default)]
    pub roi_why: Option<String>,
    #[serde(default)]
    pub sold_per_day: Option<f64>,
    #[serde(default)]
    pub sold_per_day_why: Option<String>,
    #[serde(default)]
    pub on_sale: Option<u64>,
    #[serde(default)]
    pub on_sale_why: Option<String>,
    #[serde(default)]
    pub sell_24h: Option<f64>,
    #[serde(default)]
    pub sell_24h_why: Option<String>,
    /// How far its figure can be trusted: `high`, `medium` or `low`, from
    /// what it rests on (a measured range or a first estimate, the signs
    /// of doubt, the chance of a loss), and why in words.
    #[serde(default)]
    pub reliability: String,
    #[serde(default)]
    pub reliability_text: String,
    /// The panel behind the line's "Why?", in four parts.
    pub explain: LineExplainInfo,
}

/// Why a line of today's plan is advised, what it can earn, what would
/// change the advice, how reliable the estimate is and how fresh the data
/// are: sentences in the app's language, in that order.
#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct LineExplainInfo {
    pub why: Vec<String>,
    pub earn: Vec<String>,
    #[serde(default)]
    pub change: Vec<String>,
    pub reliable: Vec<String>,
    pub fresh: Vec<String>,
}

impl From<engine::LineExplain> for LineExplainInfo {
    fn from(e: engine::LineExplain) -> Self {
        LineExplainInfo { why: e.why, earn: e.earn, change: e.change, reliable: e.reliable, fresh: e.fresh }
    }
}

/// How good the data under today's plan are: one word and why, the
/// market, when its prices were taken, the days its sales were measured,
/// what today's items sell a day, where each figure comes from.
#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct DataQualityInfo {
    /// `good`, `fair` or `poor`; why, one clause each.
    pub word: String,
    pub reasons: Vec<String>,
    /// "EU · Normal · Alliance".
    pub market: String,
    /// When this house's latest prices were taken (Unix time), and how
    /// long ago in words ("18 minutes ago"); none without prices.
    pub updated_at: Option<i64>,
    pub age_text: String,
    /// Days of the last seven with this house's sales measured, and days
    /// of saved prices.
    pub days_observed: u32,
    pub history_days: f64,
    /// Units sold a day here of today's items (their median), in a
    /// sentence too.
    pub sales_per_day: Option<f64>,
    pub sales_text: Option<String>,
    /// `umbral`, `blizzard`, `addon_scan`, `import`, `demo` (empty without
    /// prices); `tk`, `scans` (the app's hourly scans), `region`, `demo`.
    pub price_source: String,
    pub sales_source: String,
    /// Each source in words, the player's own data last.
    pub sources: Vec<String>,
    /// When the addon last read the character, and that in a sentence.
    pub own_at: Option<i64>,
    pub own_text: String,
    /// The prices are the demo's.
    pub demo: bool,
}

impl From<engine::DataQuality> for DataQualityInfo {
    fn from(d: engine::DataQuality) -> Self {
        DataQualityInfo {
            word: d.word,
            reasons: d.reasons,
            market: d.market,
            updated_at: d.updated_at,
            age_text: d.age_text,
            days_observed: d.days_observed,
            history_days: d.history_days,
            sales_per_day: d.sales_per_day,
            sales_text: d.sales_text,
            price_source: d.price_source,
            sales_source: d.sales_source,
            sources: d.sources,
            own_at: d.own_at,
            own_text: d.own_text,
            demo: d.demo,
        }
    }
}

/// An action left out of today's plan.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct LeftOutInfo {
    pub kind: String,
    pub item_id: u32,
    pub name: String,
    /// `value`, `cash`, `time`, `item_cap`, `slow`, `behind`, `untimed`
    /// (minutes not measured while time binds), `cooldown` (not ready yet,
    /// or sharing its cooldown with a better one).
    pub why_code: String,
    pub why: String,
}

/// Today's plan: crafts, bargains, trades between houses and sales from
/// stock in one plan, within the gold and time the player has, and the one
/// number shown first.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct TodayPlanInfo {
    pub market: String,
    pub character: Option<String>,
    /// The plan's median and band; no band before the house's tables have
    /// their cases (`evidence`: `first_estimate`), only the mean.
    pub outcome: OutcomeInfo,
    /// The head line, ready to show: "Today: about 38g (21 to 52)"; "Today:
    /// about 38g (no range)" without a band; "Today: nothing to do" for a
    /// plan with no line.
    pub headline: String,
    /// Where the number comes from, small beside it ("first estimate
    /// (market prices, 412 past batches)"), or why there is no range yet
    /// ("the range comes after two weeks of saved prices").
    pub evidence_text: String,
    /// Gold an hour of play, once the minutes are measured.
    pub per_hour: Option<i64>,
    pub minutes: Option<f64>,
    pub minutes_measured: bool,
    /// Purchases, crafts and auctions; the counts in words (shown instead
    /// of minutes until they are measured).
    pub buys: u32,
    pub crafts: u32,
    pub posts: u32,
    pub counts_text: String,
    /// Gold to spend (the reserve set aside) and gold the plan uses.
    pub cash: i64,
    pub gold: i64,
    pub lines: Vec<PlanLineInfo>,
    pub left_out: Vec<LeftOutInfo>,
    /// The next step: the index of the line with no sign of doubt that
    /// brings most gold for each minute of play (the one the game's guide
    /// shows first), what to do, in words, and its gold, wait and risk in
    /// one line ("You spend 12g · back in about 2 days · loses 1 time in
    /// 10").
    #[serde(default)]
    pub next: Option<u32>,
    #[serde(default)]
    pub next_text: Option<String>,
    #[serde(default)]
    pub next_facts: Option<String>,
    /// Why this line first; with no next move in a plan that has lines,
    /// why there is none.
    #[serde(default)]
    pub next_why: Option<String>,
    /// What the player asked never to be offered (`set_item_excluded`):
    /// out of the plan, listed to allow it again.
    #[serde(default)]
    pub excluded: Vec<ExcludedItemInfo>,
    /// What 100g more, and an hour more, would be worth today (copper),
    /// when that limit binds; behind the "?".
    pub gold_worth: Option<i64>,
    pub hour_worth: Option<i64>,
    pub shadow_gold: f64,
    pub shadow_minute: f64,
    /// `none`, `gold`, `time`, `both`.
    pub binding: String,
    /// The profile the plan applies (`bold`, `balanced`, `prudent`), the
    /// one in Settings (`auto`, `prudent`, `balanced`, `bold`), whether the
    /// player chose it (false: `auto`) and, when the two differ, why ("The
    /// profile you chose is not in use yet: …").
    pub risk: String,
    pub risk_setting: String,
    pub risk_chosen: bool,
    pub risk_note: Option<String>,
    pub time_choice: String,
    /// The minutes the time choice gives: measured on the player's
    /// sessions when `time_measured`, else the choice's stated minutes.
    pub time_limit: Option<f64>,
    pub time_measured: bool,
    /// "Half of today's gain rests on the price of X", when one line
    /// weighs that much.
    pub concentration: Option<String>,
    /// `share` or `liquidity`: how many crafts a batch has.
    pub quantity_rule: String,
    /// The plan shown before was kept (the new one was not worth the
    /// change).
    pub kept_previous: bool,
    /// How good the data under the plan are (both modes; compact in the
    /// simple one).
    pub data: DataQualityInfo,
}

impl From<engine::TodayPlan> for TodayPlanInfo {
    fn from(p: engine::TodayPlan) -> Self {
        TodayPlanInfo {
            market: p.market,
            character: p.character,
            outcome: OutcomeInfo::from(&p.outcome),
            headline: p.headline,
            evidence_text: p.evidence_text,
            per_hour: p.per_hour,
            minutes: p.minutes,
            minutes_measured: p.minutes_measured,
            buys: p.buys,
            crafts: p.crafts,
            posts: p.posts,
            counts_text: p.counts_text,
            cash: p.cash,
            gold: p.gold,
            lines: p
                .lines
                .into_iter()
                .map(|l| PlanLineInfo {
                    kind: l.kind,
                    key: l.key.clone(),
                    item_id: l.item_id,
                    spell_id: l.spell_id,
                    name: l.name,
                    quantity: l.quantity,
                    wanted: l.wanted,
                    gold: l.gold,
                    minutes: l.minutes,
                    minutes_why: l.minutes_why,
                    outcome: OutcomeInfo::from(&l.outcome),
                    evidence_text: l.evidence_text,
                    stop: l.stop,
                    limit: l.limit,
                    share_cap: l.share_cap,
                    next_sells_tenths: l.next_sells.map(capital_core::outcome::tenths),
                    sell_days: l.sell_days,
                    sell_text: l.sell_text,
                    duration_hours: l.duration,
                    speed: l.speed,
                    per_day: l.per_day,
                    cooldown_secs: l.cooldown_secs,
                    cooldown_estimated: l.cooldown_estimated,
                    outlet: l.outlet,
                    why: l.why,
                    doubt: l.doubt,
                    doubt_text: l.doubt_text,
                    last_time: l.last_time,
                    essence_note: l.essence_note,
                    held_text: l.held_text,
                    held_by: l.held_by,
                    advice: l.advice,
                    buy_max: l.buy_max,
                    sell_when: l.sell_when,
                    roi: l.roi,
                    roi_why: l.roi_why,
                    sold_per_day: l.sold_per_day,
                    sold_per_day_why: l.sold_per_day_why,
                    on_sale: l.on_sale,
                    on_sale_why: l.on_sale_why,
                    sell_24h: l.sell_24h,
                    sell_24h_why: l.sell_24h_why,
                    reliability: l.reliability,
                    reliability_text: l.reliability_text,
                    explain: l.explain.into(),
                })
                .collect(),
            left_out: p.left_out.into_iter().map(|l| LeftOutInfo { kind: l.kind, item_id: l.item_id, name: l.name, why_code: l.why_code, why: l.why }).collect(),
            next: p.next.map(|i| i as u32),
            next_text: p.next_text,
            next_facts: p.next_facts,
            next_why: p.next_why,
            excluded: p.excluded.into_iter().map(|x| ExcludedItemInfo { item_id: x.item_id, name: x.name }).collect(),
            gold_worth: p.gold_worth,
            hour_worth: p.hour_worth,
            shadow_gold: p.shadow_gold,
            shadow_minute: p.shadow_minute,
            binding: p.binding,
            risk: p.risk,
            risk_setting: p.risk_setting,
            risk_chosen: p.risk_chosen,
            risk_note: p.risk_note,
            time_choice: p.time_choice,
            time_limit: p.time_limit,
            time_measured: p.time_measured,
            concentration: p.concentration,
            quantity_rule: p.quantity_rule,
            kept_previous: p.kept_previous,
            data: p.data.into(),
        }
    }
}

// ------------------------------------------------------ stock for the reset

/// A day of the raid week: day 0 is the 24 hours after the reset.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ResetDayInfo {
    pub day: u8,
    pub starts_at: i64,
    /// The weekday it starts on (UTC), in the app's language.
    pub weekday: String,
}

/// A line of the stock for the reset: one product.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ResetStockLineInfo {
    /// `craft` (some to make) or `sell` (only what is held).
    pub kind: String,
    pub item_id: u32,
    /// The recipe that makes it (0: none planned).
    pub spell_id: u32,
    pub name: String,
    /// The week's target in units: your share of seven days of sales.
    pub target: u64,
    /// Units in bags, banks and mailboxes; units still on auction.
    pub held: u64,
    pub listed: u64,
    /// Units the week's plan makes (in `crafts` crafts), of which today's
    /// plan crafts `in_today` already; `left` after today's.
    pub to_make: u64,
    pub crafts: u32,
    pub in_today: u64,
    pub left: u64,
    /// Units to post (held and to make), in `lots` lots of about
    /// `lot_size`, one a day.
    pub units: u64,
    pub lots: u64,
    pub lot_size: u64,
    /// The listing length of the duration advice (2, 8 or 24 hours).
    pub duration_hours: Option<u32>,
    pub sold_per_day: f64,
    /// Units a day your share of the sales takes.
    pub absorb_per_day: f64,
    /// Only with the weekly rhythm `on`: the day of the raid week it
    /// usually costs most (0 = the day after the reset), its weekday, and
    /// how much over the week (percent).
    pub best_day: Option<u8>,
    pub best_weekday: Option<String>,
    pub day_pct: Option<f64>,
    /// What the line should bring over the week, as a range.
    pub outcome: OutcomeInfo,
    /// The price a unit is expected to fetch within the week, its market
    /// value when the run-up to the raids began, and what the units would
    /// bring less at that price (copper; none without the base).
    pub expected_price: Option<i64>,
    pub base_price: Option<i64>,
    pub risk: Option<i64>,
    /// A batch: `share`, `cash`, `max`, `materials`, `cooldown`, `price`,
    /// `liquidity`; a sale only: `owned`, `saturated`, `crumbs`,
    /// `low_demand`, `no_gain`.
    pub limit: Option<String>,
    /// The line in sentences (the tooltip): `make_text`, `post_text` and,
    /// with the rhythm `on`, `day_text`.
    pub why: String,
    pub make_text: String,
    pub post_text: String,
    pub day_text: Option<String>,
    /// The fall-back risk in a sentence, or that its base is no longer in
    /// the history.
    pub risk_text: String,
}

/// The weekly rhythm's gate: whether a day of the raid week is ever named.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct WeeklyRhythmInfo {
    /// `on` (a day may be named), `few` (not enough weeks or cases),
    /// `worse` (measured: no day gains enough).
    pub state: String,
    /// Item-weeks scored, over how many weeks; the complete weeks measured
    /// and how many began after the raids opened; the items.
    pub cases: u32,
    pub tested_weeks: u32,
    pub weeks_used: u32,
    pub after_raid: u32,
    pub items: u32,
    /// The mean gain of the day picked and the lower bound of its 80 %
    /// interval (percent).
    pub gain_pct: Option<f64>,
    pub low_pct: Option<f64>,
    pub measured_at: Option<i64>,
    /// The conventions: the group's weeks an item's profile weighs against
    /// (k), the gain asked (percent), the cases and weeks asked.
    pub shrink_weeks: f64,
    pub min_gain_pct: f64,
    pub min_cases: u32,
    pub min_weeks: u32,
    /// The gate in a sentence, in the app's language.
    pub text: String,
}

/// The stock for the next weekly reset: what to have ready for the raid
/// week, how many, how to post it, what it should bring, what is at risk.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ResetStockInfo {
    pub market: String,
    pub character: Option<String>,
    pub reset_at: i64,
    pub days: Vec<ResetDayInfo>,
    /// "mercoledì 16 dicembre, 04:00 UTC"; "mer 16 dic, 04:00 UTC".
    pub when: String,
    pub when_short: String,
    /// The head line, ready to show ("For the reset on Wednesday 16
    /// December (04:00 UTC): about 120g (80 to 160)"; "(no range)";
    /// "For the reset: nothing to prepare"), and where it comes from.
    pub headline: String,
    /// The head line without the reset's date (the panel's title says it).
    pub amount: String,
    pub evidence_text: String,
    /// The price bands ahead the lines draw from (seven days, or fourteen
    /// for the lines that sell later on): the state of the one that decides
    /// (`passed`, `failed` its coverage test, or `not_measured`: the longest
    /// needed that did not pass, else the longest needed) and its horizon,
    /// `band_days` (7 or 14). A line whose band did not pass has no range,
    /// and so neither has the plan; `evidence_text` says which.
    pub week_band: String,
    pub band_days: u32,
    /// The lines' sum, scenario by scenario.
    pub outcome: OutcomeInfo,
    /// Said once: the stock is not added to today's number.
    pub not_added: String,
    /// Gold to spend (the reserve set aside) and gold its materials take.
    pub cash: i64,
    pub gold: i64,
    pub lines: Vec<ResetStockLineInfo>,
    /// The whole stock's fall-back risk (copper), in a sentence; when the
    /// base was and which raid's run-up it is.
    pub risk: Option<i64>,
    pub risk_text: String,
    pub base_at: Option<i64>,
    pub base_event: Option<String>,
    /// What the raids' study measured since they opened, in a sentence.
    pub context: Option<String>,
    pub rhythm: WeeklyRhythmInfo,
}

impl From<engine::ResetStock> for ResetStockInfo {
    fn from(s: engine::ResetStock) -> Self {
        let r = s.rhythm;
        ResetStockInfo {
            market: s.market,
            character: s.character,
            reset_at: s.reset_at,
            days: s.days.into_iter().map(|d| ResetDayInfo { day: d.day, starts_at: d.starts_at, weekday: d.weekday }).collect(),
            when: s.when,
            when_short: s.when_short,
            headline: s.headline,
            amount: s.amount,
            evidence_text: s.evidence_text,
            week_band: s.week_band,
            band_days: s.band_days,
            outcome: OutcomeInfo::from(&s.outcome),
            not_added: s.not_added,
            cash: s.cash,
            gold: s.gold,
            lines: s
                .lines
                .into_iter()
                .map(|l| ResetStockLineInfo {
                    outcome: OutcomeInfo::from(&l.outcome),
                    kind: l.kind,
                    item_id: l.item_id,
                    spell_id: l.spell_id,
                    name: l.name,
                    target: l.target,
                    held: l.held,
                    listed: l.listed,
                    to_make: l.to_make,
                    crafts: l.crafts,
                    in_today: l.in_today,
                    left: l.left,
                    units: l.units,
                    lots: l.lots,
                    lot_size: l.lot_size,
                    duration_hours: l.duration,
                    sold_per_day: l.sold_per_day,
                    absorb_per_day: l.absorb_per_day,
                    best_day: l.best_day,
                    best_weekday: l.best_weekday,
                    day_pct: l.day_pct,
                    expected_price: l.expected_price,
                    base_price: l.base_price,
                    risk: l.risk,
                    limit: l.limit,
                    why: l.why,
                    make_text: l.make_text,
                    post_text: l.post_text,
                    day_text: l.day_text,
                    risk_text: l.risk_text,
                })
                .collect(),
            risk: s.risk,
            risk_text: s.risk_text,
            base_at: s.base_at,
            base_event: s.base_event,
            context: s.context,
            rhythm: WeeklyRhythmInfo {
                state: r.state,
                cases: r.cases,
                tested_weeks: r.tested_weeks,
                weeks_used: r.weeks_used,
                after_raid: r.after_raid,
                items: r.items,
                gain_pct: r.gain_pct,
                low_pct: r.low_pct,
                measured_at: r.measured_at,
                shrink_weeks: r.shrink_weeks,
                min_gain_pct: r.min_gain_pct,
                min_cases: r.min_cases,
                min_weeks: r.min_weeks,
                text: r.text,
            },
        }
    }
}

/// A consumable of the typical raid night (copper).
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct RaidNightLineInfo {
    pub item_id: u32,
    pub name: String,
    /// The median units used a night over the nights recorded (a half when
    /// the two middle nights differ), and in how many nights it was used.
    pub per_night: f64,
    pub nights_used: u32,
    /// What buying a unit costs today, and where: `auction`, `merchant`,
    /// or `value` (none on sale: the market value).
    pub buy_unit: Option<i64>,
    pub buy_at: Option<String>,
    /// What crafting a unit costs at today's material prices, by the
    /// cheapest recipe one of your characters knows; the recipe and who
    /// knows it.
    pub craft_unit: Option<i64>,
    pub spell_id: Option<u32>,
    pub recipe: Option<String>,
    pub crafter: Option<String>,
    /// `craft` or `buy`, when both are known, and what it saves a unit.
    pub cheaper: Option<String>,
    pub saving_unit: Option<i64>,
    /// A night of it bought, and the cheaper way.
    pub night_buy: Option<i64>,
    pub night_best: Option<i64>,
    /// Units held (bags, bank, mailbox); what it usually sells for here.
    pub held: u64,
    pub usual: Option<i64>,
    /// The line in a sentence (its tooltip).
    pub text: String,
}

/// The one line that says to stock up now: an item of the night clearly
/// under its usual price, and fewer held than the next two nights need.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct RaidStockUpInfo {
    pub item_id: u32,
    pub name: String,
    pub under_pct: u32,
    /// Units to buy: the next nights' need less what is held.
    pub units: u64,
    pub need: u64,
    pub held: u64,
    pub unit: i64,
    pub usual: i64,
    /// What buying them now saves against the usual price.
    pub saving: i64,
    pub text: String,
}

/// The typical raid night at one day's market values (copper).
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct RaidTrendPointInfo {
    pub at: i64,
    pub total: i64,
}

/// What a character's own raid nights cost: the consumables its bags used
/// up inside raids (the addon's record, the last 8 nights), a typical
/// night at today's prices, craft or buy for each, the trend of two weeks
/// of prices and the one line that says when to stock up. Before any night
/// is recorded, `nights` is 0 and `headline` the one sentence to show.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct RaidNightInfo {
    pub market: String,
    pub character_id: Option<String>,
    pub character: Option<String>,
    pub nights: u32,
    pub first_at: Option<i64>,
    pub last_at: Option<i64>,
    /// The raids of those nights, the most frequent first.
    pub raids: Vec<String>,
    /// A typical night, every item bought; and the cheaper way for each.
    pub total: Option<i64>,
    pub total_best: Option<i64>,
    /// Items with no price today (out of the totals).
    pub unpriced: u32,
    pub lines: Vec<RaidNightLineInfo>,
    /// The night at each day's market values over two weeks (a week at
    /// least), its change in percent and in a sentence.
    pub trend: Vec<RaidTrendPointInfo>,
    pub trend_pct: Option<f64>,
    pub trend_text: Option<String>,
    pub stock_up: Option<RaidStockUpInfo>,
    /// Ready to show: the head line, what it rests on, how it is measured.
    pub headline: String,
    pub detail: String,
    pub note: String,
}

impl From<engine::RaidNightView> for RaidNightInfo {
    fn from(v: engine::RaidNightView) -> Self {
        RaidNightInfo {
            market: v.market,
            character_id: v.character_id,
            character: v.character,
            nights: v.nights,
            first_at: v.first_at,
            last_at: v.last_at,
            raids: v.raids,
            total: v.total,
            total_best: v.total_best,
            unpriced: v.unpriced,
            lines: v
                .lines
                .into_iter()
                .map(|l| RaidNightLineInfo {
                    item_id: l.item_id,
                    name: l.name,
                    per_night: l.per_night,
                    nights_used: l.nights_used,
                    buy_unit: l.buy_unit,
                    buy_at: l.buy_at,
                    craft_unit: l.craft_unit,
                    spell_id: l.spell_id,
                    recipe: l.recipe,
                    crafter: l.crafter,
                    cheaper: l.cheaper,
                    saving_unit: l.saving_unit,
                    night_buy: l.night_buy,
                    night_best: l.night_best,
                    held: l.held,
                    usual: l.usual,
                    text: l.text,
                })
                .collect(),
            trend: v.trend.into_iter().map(|p| RaidTrendPointInfo { at: p.at, total: p.total }).collect(),
            trend_pct: v.trend_pct,
            trend_text: v.trend_text,
            stock_up: v.stock_up.map(|s| RaidStockUpInfo {
                item_id: s.item_id,
                name: s.name,
                under_pct: s.under_pct,
                units: s.units,
                need: s.need,
                held: s.held,
                unit: s.unit,
                usual: s.usual,
                saving: s.saving,
                text: s.text,
            }),
            headline: v.headline,
            detail: v.detail,
            note: v.note,
        }
    }
}

/// A point of the "like last time" path (copper).
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct PathPointInfo {
    pub at: i64,
    pub value: i64,
}

/// The dashed path of an item's price chart: today's value moved day by
/// day as the previous event of the same kind moved its group, from now
/// to two weeks after the event under way or coming. Not a forecast.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct LastTimePathInfo {
    pub event_id: String,
    pub event_title: String,
    pub event_at: i64,
    pub previous_id: String,
    pub previous_title: String,
    pub previous_at: i64,
    /// `expected_up`, `expected_down` or the item's class.
    pub group: String,
    /// The path's label ("like last time (…, 12 August)") and the note
    /// beside it ("not a forecast: …").
    pub label: String,
    pub note: String,
    pub points: Vec<PathPointInfo>,
}

impl From<engine::LastTimePath> for LastTimePathInfo {
    fn from(p: engine::LastTimePath) -> Self {
        LastTimePathInfo {
            event_id: p.event_id,
            event_title: p.event_title,
            event_at: p.event_at,
            previous_id: p.previous_id,
            previous_title: p.previous_title,
            previous_at: p.previous_at,
            group: p.group,
            label: p.label,
            note: p.note,
            points: p.points.into_iter().map(|x| PathPointInfo { at: x.at, value: x.value }).collect(),
        }
    }
}

/// The tables the ranges of a house are drawn from, as last measured: what
/// their tests found and whether each is used.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct CalibrationInfo {
    pub market: String,
    /// When they were measured (none: never).
    pub measured_at: Option<i64>,
    /// Price bands: the coverage of their 80 % band out of sample at one
    /// and three days, overall and on the dear rows; whether they pass
    /// (77 to 83 %) and are used.
    pub price_cases: u32,
    pub price_cover_1d: Option<f64>,
    pub price_cover_3d: Option<f64>,
    pub price_dear_1d: Option<f64>,
    pub price_dear_3d: Option<f64>,
    pub price_used: bool,
    /// Classes of price that failed their test ("cannot be estimated").
    pub price_classes_failed: u32,
    /// The price band a week ahead, tested the same way with a pass flag
    /// of its own (the table's `price_used` does not ask it; only the stock
    /// for the reset draws from it): its test cases, coverage overall and
    /// on the dear rows, whether it passed, and `passed`, `failed` (on
    /// enough cases, outside 77 to 83 %) or `not_measured`.
    pub price_cases_7d: u32,
    pub price_cover_7d: Option<f64>,
    pub price_dear_7d: Option<f64>,
    pub price_used_7d: bool,
    pub price_state_7d: String,
    /// The same two weeks ahead (measured on a longer history, with its
    /// own halves): the stock for the reset's lines that sell more than a
    /// week from now draw from it.
    pub price_cases_14d: u32,
    pub price_cover_14d: Option<f64>,
    pub price_dear_14d: Option<f64>,
    pub price_used_14d: bool,
    pub price_state_14d: String,
    /// Profit bands of the crafts: the plan's past picks tested day by day,
    /// the share inside (75 to 85 % passes), whole plans inside, and
    /// whether they are used.
    pub picks: u32,
    pub picks_tested: u32,
    pub picks_cover: Option<f64>,
    pub plans_tested: u32,
    pub plans_inside: u32,
    pub picks_used: bool,
    /// The persistence of the margins (recipes to buy): its smallest
    /// number of cases over the horizons, and whether it is used.
    pub persistence_cases: u32,
    pub persistence_used: bool,
}

impl CalibrationInfo {
    pub(crate) fn from_bands(market: String, b: &capital_engine::calibrate::Bands) -> Self {
        let price = b.price.as_ref();
        // A coverage with no case tested is no figure (not 0 %).
        let cover = |h: u32, dear: bool| price.and_then(|p| p.test.iter().find(|t| t.h == h)).filter(|t| if dear { t.dear_cases > 0 } else { t.cases > 0 }).map(|t| if dear { t.dear_coverage } else { t.coverage });
        let picks = b.picks.as_ref();
        CalibrationInfo {
            market,
            measured_at: b.at,
            price_cases: price.map_or(0, |p| p.cases),
            price_cover_1d: cover(1, false),
            price_cover_3d: cover(3, false),
            price_dear_1d: cover(1, true),
            price_dear_3d: cover(3, true),
            price_used: b.price_ok().is_some(),
            price_classes_failed: price.map_or(0, |p| p.classes.iter().filter(|(k, c)| capital_core::calibration::BAND_HORIZONS.contains(&k.h) && !c.estimable()).count() as u32),
            price_cases_7d: price.and_then(|p| p.week_test()).map_or(0, |t| t.cases),
            price_cover_7d: cover(capital_core::calibration::WEEK_HORIZON, false),
            price_dear_7d: cover(capital_core::calibration::WEEK_HORIZON, true),
            price_used_7d: price.is_some_and(|p| p.week_ships),
            price_state_7d: price.map_or("not_measured", |p| p.week_state()).into(),
            price_cases_14d: price.and_then(|p| p.two_weeks_test()).map_or(0, |t| t.cases),
            price_cover_14d: cover(capital_core::calibration::TWO_WEEK_HORIZON, false),
            price_dear_14d: cover(capital_core::calibration::TWO_WEEK_HORIZON, true),
            price_used_14d: price.is_some_and(|p| p.two_weeks_ships),
            price_state_14d: price.map_or("not_measured", |p| p.two_weeks_state()).into(),
            picks: picks.map_or(0, |p| p.cases),
            picks_tested: picks.map_or(0, |p| p.test.tested),
            picks_cover: picks.filter(|p| p.test.tested > 0).map(|p| p.test.coverage()),
            plans_tested: picks.map_or(0, |p| p.test.plan_days),
            plans_inside: picks.map_or(0, |p| p.test.plan_inside),
            picks_used: b.picks_ok().is_some(),
            persistence_cases: b.persistence.as_ref().map_or(0, |p| p.cases()),
            persistence_used: b.persistence_ok().is_some(),
        }
    }
}

/// The lives of a house's auctions from the hourly Battle.net scans, for
/// Settings › Data: what is kept, whether the player's auctions are found
/// by id or by price, and whether the chances from real auctions passed
/// their test (and why not).
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct AuctionLivesInfo {
    pub market: String,
    /// A scan of the house was compared with the one before in the last
    /// three hours; when the last scan was taken.
    pub tracking: bool,
    pub last_scan: Option<i64>,
    /// Days with scans compared, of the 7 the first test needs.
    pub days: u32,
    pub days_needed: u32,
    /// Raw lives kept (7 days), those still open, rows of the curves (30
    /// days), and the whole database file in bytes.
    pub lives: u64,
    pub open: u64,
    pub curve_rows: u64,
    pub database_bytes: i64,
    /// `id` (the game's ids agreed with the scans' on `id_needed` of the
    /// player's auctions, none against) or `price` (item, quantity, price
    /// and time); agreeing and contradicting auctions so far.
    pub matching: String,
    pub id_matches: u32,
    pub id_contradictions: u32,
    pub id_needed: u32,
    /// `no_scans`, `collecting`, `few`, `worse`, `on`, `reverted`,
    /// `not_used` (a length beats every house's measure but is never used).
    pub state: String,
    /// The test per length of auction (2, 8, 24 hours).
    pub horizons: Vec<LivesHorizonInfo>,
    /// The hours of sale measured on the house are used.
    pub sale_hours: bool,
    pub measured_at: Option<i64>,
    /// The player's own auctions gone early in the scans whose end the
    /// addon recorded, and those he had cancelled.
    pub own_gone_early: u32,
    pub own_cancelled: u32,
    /// The lines of Settings › Data, in the app's language; the last but
    /// one says where the chance of selling comes from and why (the house's
    /// daily test of the chance from the hourly sales), the last how the
    /// 7-day forecasts are made for each group of the house's items by
    /// copper traded a day and why (the house's daily check of the pull
    /// back toward the week against "the price stays").
    pub sentences: Vec<String>,
}

/// The test of the chances from real auctions at one length.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct LivesHorizonInfo {
    pub hours: u32,
    /// `on`, `few`, `worse`, `reverted`, `not_used` (better, at a length
    /// never used: past the first hours a cancellation reads as a sale).
    pub state: String,
    /// Auctions held out and scored over the last 30 days, and the days.
    pub cases: u64,
    pub days: u32,
    /// Brier scores (lower is better): the chances from real auctions and
    /// every house's measure; the upper end of the 95 %
    /// interval of their difference (below zero: better beyond the noise,
    /// what the test asks).
    pub brier_auctions: f64,
    pub brier_reconstruction: f64,
    pub difference_high: f64,
    pub in_use: bool,
}

impl From<engine::LivesState> for AuctionLivesInfo {
    fn from(s: engine::LivesState) -> Self {
        AuctionLivesInfo {
            market: s.market,
            tracking: s.tracking,
            last_scan: s.last_scan,
            days: s.days,
            days_needed: s.days_needed,
            lives: s.lives,
            open: s.open,
            curve_rows: s.curve_rows,
            database_bytes: s.database_bytes,
            matching: s.matching,
            id_matches: s.id_matches,
            id_contradictions: s.id_contradictions,
            id_needed: s.id_needed,
            state: s.state,
            horizons: s
                .horizons
                .iter()
                .map(|h| LivesHorizonInfo { hours: h.hours, state: h.state().into(), cases: h.cases, days: h.days, brier_auctions: h.curves_used(), brier_reconstruction: h.recon, difference_high: h.diff_high, in_use: h.in_use })
                .collect(),
            sale_hours: s.sale_hours,
            measured_at: s.measured_at,
            own_gone_early: s.own_gone_early,
            own_cancelled: s.own_cancelled,
            sentences: s.sentences,
        }
    }
}

/// One of the player's auctions the hourly scans saw go (the record's
/// "closed while you were away"): provisional until the addon's own record
/// confirms or corrects it.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct AwayAuctionInfo {
    pub character: String,
    pub market: String,
    pub item_id: u32,
    pub name: String,
    pub quantity: u64,
    pub unit_price: i64,
    pub posted_at: i64,
    /// `early` (probably sold), `withdrawn` (probably cancelled), `late`
    /// (probably expired).
    pub gone: String,
    /// The last scan it was there and the first it was missing from.
    pub gone_after: i64,
    pub gone_by: i64,
    /// `id` or `price`.
    pub matched: String,
    /// No session of the character covered those hours.
    pub away: bool,
    /// `provisional`, `confirmed`, `corrected`.
    pub state: String,
    /// What the addon recorded: `sold`, `expired`, `cancelled`.
    pub outcome: Option<String>,
    /// The line, in the app's language.
    pub text: String,
}

impl From<engine::AwayAuction> for AwayAuctionInfo {
    fn from(a: engine::AwayAuction) -> Self {
        AwayAuctionInfo {
            character: a.character,
            market: a.market,
            item_id: a.item_id,
            name: a.name,
            quantity: a.quantity,
            unit_price: a.unit_price,
            posted_at: a.posted_at,
            gone: a.gone,
            gone_after: a.gone_after,
            gone_by: a.gone_by,
            matched: a.matched,
            away: a.away,
            state: a.state,
            outcome: a.outcome,
            text: a.text,
        }
    }
}

// ------------------------------------------------------- world catalogue

/// A place on a game map.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct WorldPlaceDto {
    pub map_id: Option<u32>,
    pub zone: Option<String>,
    /// Map percentages (0–100).
    pub x: Option<f64>,
    pub y: Option<f64>,
    /// `/way <zone> <x> <y> <name>` for TomTom, when the spot is known.
    pub waypoint: Option<String>,
}

impl From<engine::world::WorldPlace> for WorldPlaceDto {
    fn from(p: engine::world::WorldPlace) -> Self {
        WorldPlaceDto { map_id: p.map_id, zone: p.zone, x: p.x, y: p.y, waypoint: p.waypoint }
    }
}

/// A merchant selling an item.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct WorldMerchantDto {
    pub npc_id: u32,
    pub name: String,
    /// `alliance`, `horde` (`None`: not said).
    pub side: Option<String>,
    pub place: WorldPlaceDto,
    /// One purchase (`stack` units), and a unit.
    pub price: i64,
    pub unit_price: i64,
    pub stack: u32,
    /// The standing the price was seen at, in words.
    pub standing: Option<String>,
    /// The most a limited stock holds (`None`: unlimited).
    pub stock: Option<u32>,
    pub build: Option<String>,
    /// Seen under an older build than the newest known.
    pub older_build: bool,
    /// `visited` or `catalogue`.
    pub origin: String,
}

impl From<engine::world::WorldMerchantOffer> for WorldMerchantDto {
    fn from(m: engine::world::WorldMerchantOffer) -> Self {
        WorldMerchantDto {
            npc_id: m.npc_id,
            name: m.name,
            side: m.side,
            place: m.place.into(),
            price: m.price,
            unit_price: m.unit_price,
            stack: m.stack,
            standing: m.standing,
            stock: m.stock,
            build: m.build,
            older_build: m.older_build,
            origin: m.origin,
        }
    }
}

/// A source dropping an item.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct WorldDropDto {
    pub key: String,
    /// `creature`, `skinning`, `mining`, `herbalism`, `pickpocket`,
    /// `object`, `fishing`, `container`.
    pub kind: String,
    pub name: String,
    pub place: WorldPlaceDto,
    pub level_min: Option<u32>,
    pub level_max: Option<u32>,
    pub elite: bool,
    /// Expected units a kill (or opening).
    pub chance: f64,
    /// «34%» or «visto cadere 2 volte su 5».
    pub chance_text: String,
    pub shown: bool,
    pub drops: u64,
    pub windows: u64,
    /// Drops only for a character on the quest that needs it.
    pub quest: bool,
}

impl From<engine::world::WorldDropInfo> for WorldDropDto {
    fn from(d: engine::world::WorldDropInfo) -> Self {
        WorldDropDto {
            key: d.key,
            kind: d.kind,
            name: d.name,
            place: d.place.into(),
            level_min: d.level_min,
            level_max: d.level_max,
            elite: d.elite,
            chance: d.chance,
            chance_text: d.chance_text,
            shown: d.shown,
            drops: d.drops,
            windows: d.windows,
            quest: d.quest,
        }
    }
}

/// A trainer teaching a recipe.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct WorldTrainerDto {
    pub npc_id: u32,
    pub name: String,
    pub side: Option<String>,
    pub place: WorldPlaceDto,
    pub cost: Option<i64>,
    pub level: Option<u32>,
    pub skill: Option<u32>,
}

/// A recipe making an item, and where it is learned.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct WorldRecipeDto {
    pub spell_id: u32,
    pub name: String,
    pub profession: String,
    pub skill: Option<u32>,
    pub recipe_item_id: Option<u32>,
    pub recipe_item_name: Option<String>,
    pub sold_by: Vec<WorldMerchantDto>,
    pub trainers: Vec<WorldTrainerDto>,
}

/// Where an item is found: merchants, drops, recipes.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct WhereToFindDto {
    pub item_id: u32,
    pub name: String,
    pub merchants: Vec<WorldMerchantDto>,
    pub drops: Vec<WorldDropDto>,
    pub recipes: Vec<WorldRecipeDto>,
    pub has_catalogue: bool,
    /// Why nothing is listed, when nothing is.
    pub empty_note: Option<String>,
    /// The data set's credit line, in the app's language.
    pub credit: String,
    pub build: Option<String>,
    pub at: Option<String>,
}

impl From<engine::world::WhereToFind> for WhereToFindDto {
    fn from(w: engine::world::WhereToFind) -> Self {
        WhereToFindDto {
            item_id: w.item_id,
            name: w.name,
            merchants: w.merchants.into_iter().map(Into::into).collect(),
            drops: w.drops.into_iter().map(Into::into).collect(),
            recipes: w
                .recipes
                .into_iter()
                .map(|r| WorldRecipeDto {
                    spell_id: r.spell_id,
                    name: r.name,
                    profession: r.profession,
                    skill: r.skill,
                    recipe_item_id: r.recipe_item_id,
                    recipe_item_name: r.recipe_item_name,
                    sold_by: r.sold_by.into_iter().map(Into::into).collect(),
                    trainers: r
                        .trainers
                        .into_iter()
                        .map(|t| WorldTrainerDto { npc_id: t.npc_id, name: t.name, side: t.side, place: t.place.into(), cost: t.cost, level: t.level, skill: t.skill })
                        .collect(),
                })
                .collect(),
            has_catalogue: w.has_catalogue,
            empty_note: w.empty_note,
            credit: w.credit,
            build: w.build,
            at: w.at,
        }
    }
}

/// One item of a place to farm.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct FarmLootDto {
    pub item_id: u32,
    pub name: String,
    /// Expected units a kill (or opening).
    pub units: f64,
    pub unit_value: Option<i64>,
}

/// A place to farm.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct FarmSpotDto {
    pub key: String,
    /// `creature`, `herbalism`, `mining`, `fishing`.
    pub kind: String,
    pub name: String,
    pub place: WorldPlaceDto,
    /// Positions around the thickest spot, and of all.
    pub density: u32,
    pub positions: u32,
    pub level_min: Option<u32>,
    pub level_max: Option<u32>,
    /// A kill's worth (coins included) while the market takes every unit.
    pub per_kill: i64,
    pub coins: i64,
    /// Kills a day before an item is past the player's share of its
    /// sales, and a kill's worth beyond.
    pub cap_kills: Option<u64>,
    pub after_cap: Option<i64>,
    /// Much of the worth rests on items seen only a few times.
    pub rough: bool,
    /// Loot windows the counts come from.
    pub windows: u64,
    pub unpriced: u32,
    /// Its skins are counted too.
    pub skinning: bool,
    pub skill_note: Option<String>,
    pub top: Vec<FarmLootDto>,
    /// The line, in the app's language.
    pub words: String,
    /// The character's own pace here (kills, nodes, catches an active
    /// hour) and the sessions behind it; the gold an hour they made (never
    /// without it).
    pub pace: Option<f64>,
    pub pace_sessions: u32,
    pub per_hour: Option<i64>,
    /// Gold an hour of the spot, always there, and where it comes from:
    /// `here` (`per_hour`), `yours` (the character's pace on other spots),
    /// `typical` (nobody's measure: arithmetic, from `low` to `high`; the
    /// same as `hour` for the others).
    pub hour: i64,
    pub low: i64,
    pub high: i64,
    pub basis: String,
    /// The line that says it: «il tuo ritmo: …», «al tuo ritmo in altri
    /// posti …», «a 60 uccisioni l'ora: circa …».
    pub pace_words: String,
    /// The loot of the sessions here against the catalogue's expectation
    /// (with 3 sessions or more).
    pub ratio: Option<f64>,
}

/// One of the character's farming sessions («Le tue sessioni»).
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct FarmSessionDto {
    pub started_at: i64,
    pub zone: String,
    pub map_id: u32,
    pub minutes: u32,
    pub kills: u64,
    pub gatherings: u64,
    pub casts: u64,
    pub coins: i64,
    /// The loot at the prices of its day (today's when not known).
    pub loot_value: i64,
    pub repairs: Option<i64>,
    /// The loot less the repair, an active hour.
    pub per_hour: Option<i64>,
    pub xp: i64,
    /// Against the catalogue's expectation (with 3 sessions or more).
    pub ratio: Option<f64>,
    /// `addon` or `yield` (imported from the Yield addon).
    pub origin: String,
    pub day_prices: bool,
}

/// Where a character makes the most a kill.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct FarmIndexDto {
    pub character_id: Option<String>,
    pub character: Option<String>,
    pub level: Option<u32>,
    pub spots: Vec<FarmSpotDto>,
    pub empty_note: Option<String>,
    /// What the list leaves out and why.
    pub rules: String,
    /// «ritmo non misurato».
    pub pace: String,
    pub credit: String,
    pub has_catalogue: bool,
    pub priced: bool,
    /// The character's last sessions, newest first, and how many it has.
    pub sessions: Vec<FarmSessionDto>,
    pub session_count: u32,
    /// Places with a measured pace.
    pub measured: u32,
    /// What the sessions' loot made against the catalogue's expectation.
    pub evidence: Option<String>,
}

impl From<engine::world::FarmIndex> for FarmIndexDto {
    fn from(f: engine::world::FarmIndex) -> Self {
        FarmIndexDto {
            character_id: f.character_id,
            character: f.character,
            level: f.level,
            spots: f
                .spots
                .into_iter()
                .map(|s| FarmSpotDto {
                    key: s.key,
                    kind: s.kind,
                    name: s.name,
                    place: s.place.into(),
                    density: s.density,
                    positions: s.positions,
                    level_min: s.level_min,
                    level_max: s.level_max,
                    per_kill: s.per_kill,
                    coins: s.coins,
                    cap_kills: s.cap_kills,
                    after_cap: s.after_cap,
                    rough: s.rough,
                    windows: s.windows,
                    unpriced: s.unpriced,
                    skinning: s.skinning,
                    skill_note: s.skill_note,
                    top: s.top.into_iter().map(|t| FarmLootDto { item_id: t.item_id, name: t.name, units: t.units, unit_value: t.unit_value }).collect(),
                    words: s.words,
                    pace: s.pace,
                    pace_sessions: s.pace_sessions,
                    per_hour: s.per_hour,
                    hour: s.hour,
                    low: s.low,
                    high: s.high,
                    basis: s.basis,
                    pace_words: s.pace_words,
                    ratio: s.ratio,
                })
                .collect(),
            empty_note: f.empty_note,
            rules: f.rules,
            pace: f.pace,
            credit: f.credit,
            has_catalogue: f.has_catalogue,
            priced: f.priced,
            sessions: f
                .sessions
                .into_iter()
                .map(|s| FarmSessionDto {
                    started_at: s.started_at,
                    zone: s.zone,
                    map_id: s.map_id,
                    minutes: s.minutes,
                    kills: s.kills,
                    gatherings: s.gatherings,
                    casts: s.casts,
                    coins: s.coins,
                    loot_value: s.loot_value,
                    repairs: s.repairs,
                    per_hour: s.per_hour,
                    xp: s.xp,
                    ratio: s.ratio,
                    origin: s.origin,
                    day_prices: s.day_prices,
                })
                .collect(),
            session_count: f.session_count,
            measured: f.measured,
            evidence: f.evidence,
        }
    }
}

/// A character with enchanting services or listening of its own.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ServiceCharacterDto {
    pub id: String,
    pub name: String,
}

/// One enchanting service sold («I tuoi servizi»).
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ServiceLineDto {
    /// The addon's id of the service (with the character, its key).
    pub service_id: String,
    pub at: i64,
    pub character: String,
    pub spell_id: Option<u32>,
    /// The enchant's name, else what the trade window said, else «non letto».
    pub enchant: String,
    /// Money received.
    pub money: i64,
    /// What the items given as a tip are worth; none when no item was given
    /// or none has a value.
    pub items_value: Option<i64>,
    /// The money and the items' value less the player's own materials
    /// (below zero when they cost more); none when not known.
    pub tip: Option<i64>,
    /// The player's own materials used: their market value then, and what
    /// the player paid for them (historical cost); none when not known, 0
    /// with the client's materials.
    pub own_value: Option<i64>,
    pub own_cost: Option<i64>,
    /// The money and the items' value less the value, and less the cost,
    /// when known.
    pub profit_at_value: Option<i64>,
    pub profit_at_cost: Option<i64>,
    /// `client`, `own`, `mixed`, or empty when not said.
    pub mats: String,
    /// The player corrected it in game: the materials were the client's.
    pub fixed: bool,
}

/// The last 30 days from the requests heard to the services sold.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ServiceFunnelDto {
    /// Requests for an enchant or generic.
    pub requests: u64,
    /// Replies written in the chat box: not necessarily sent.
    pub prepared: u64,
    /// Replies the game saw sent, trades opened, services completed for a
    /// requester; each as a share of the requests from `min_funnel_requests`.
    pub sent: u64,
    pub opened: u64,
    pub completed: u64,
    pub sent_share: Option<f64>,
    pub opened_share: Option<f64>,
    pub completed_share: Option<f64>,
}

/// Where an enchant's formula is found, and its cheapest gold price.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct FormulaSourceDto {
    /// The item that teaches it; none when a trainer teaches it.
    pub item_id: Option<u32>,
    pub item_name: Option<String>,
    pub price: Option<i64>,
    /// `auction`, `merchant`, `trainer`, `favor`, `game`, `none`.
    pub source: String,
    /// Where, in words, in the app's language.
    pub place: String,
    /// Every source known, in words, the one the price comes from first.
    pub sources: Vec<String>,
}

/// An enchant asked for in chat («Richieste viste»).
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ServiceDemandDto {
    /// The addon's key: `spell:<id>`, `<slot>:<stat>:<number>`, `other:0:0`.
    pub key: String,
    pub spell_id: Option<u32>,
    /// The enchant's name, or the slot and stat in words.
    pub name: String,
    pub resolved: bool,
    /// Requests in the last 30 days, and in the weekly totals of 400 days.
    pub requests: u64,
    pub requests_weeks: u64,
    /// Requests a listening hour (a floor) with its 95 % interval: from 30
    /// requests only.
    pub per_hour: Option<f64>,
    pub rate_low: Option<f64>,
    pub rate_high: Option<f64>,
    /// The player's characters who can make it.
    pub known_by: Vec<String>,
    pub formula: Option<FormulaSourceDto>,
    /// `asked_unknown`, `rarely`, `not_enough`; none when a character can
    /// make it or the ask named no enchant.
    pub verdict: Option<String>,
}

/// The Services page: the own record of enchanting services and the
/// requests heard in chat.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ServicesDto {
    /// The character shown; none: every character.
    pub character_id: Option<String>,
    pub characters: Vec<ServiceCharacterDto>,
    /// The last 400 days: services, money received, those with a tip and
    /// their median (from `min_tip_services`), with the client's materials.
    pub services: u32,
    pub received: i64,
    /// The items given as a tip: their value, and the services with one.
    pub items_value: i64,
    pub items_services: u32,
    pub tips_counted: u32,
    pub median_tip: Option<i64>,
    pub client_services: u32,
    pub client_share: Option<f64>,
    /// The own materials: their value then and their historical cost, each
    /// over the services where it is known (and how many), and the money
    /// and the items' value less each over the same services.
    pub own_value: i64,
    pub own_value_services: u32,
    pub own_cost: i64,
    pub own_cost_services: u32,
    pub profit_at_value: Option<i64>,
    pub profit_at_cost: Option<i64>,
    /// The last 20 services, newest first.
    pub recent: Vec<ServiceLineDto>,
    /// Hours listened in the last 30 days, and in the weekly totals.
    pub listen_hours: f64,
    pub listen_hours_weeks: f64,
    pub requests: Vec<ServiceDemandDto>,
    /// Asks naming no enchant and lines not read: 30 days, and weekly totals.
    pub generic: u64,
    pub unread: u64,
    pub generic_weeks: u64,
    pub unread_weeks: u64,
    pub funnel: ServiceFunnelDto,
    pub has_data: bool,
    /// The thresholds: services for a median tip, requests for a rate,
    /// requests for «asked for», at most for «rarely», hours for «rarely»,
    /// requests for the funnel's shares.
    pub min_tip_services: u32,
    pub min_rate_requests: u32,
    pub asked_min: u32,
    pub rarely_max: u32,
    pub rarely_hours: u32,
    pub min_funnel_requests: u32,
}

impl From<engine::services::ServicesView> for ServicesDto {
    fn from(v: engine::services::ServicesView) -> Self {
        ServicesDto {
            character_id: v.character_id,
            characters: v.characters.into_iter().map(|c| ServiceCharacterDto { id: c.id, name: c.name }).collect(),
            services: v.services,
            received: v.received,
            items_value: v.items_value,
            items_services: v.items_services,
            tips_counted: v.tips_counted,
            median_tip: v.median_tip,
            client_services: v.client_services,
            client_share: v.client_share,
            own_value: v.own_value,
            own_value_services: v.own_value_services,
            own_cost: v.own_cost,
            own_cost_services: v.own_cost_services,
            profit_at_value: v.profit_at_value,
            profit_at_cost: v.profit_at_cost,
            recent: v
                .recent
                .into_iter()
                .map(|s| ServiceLineDto {
                    service_id: s.id,
                    at: s.at,
                    character: s.character,
                    spell_id: s.spell_id,
                    enchant: s.enchant,
                    money: s.money,
                    items_value: s.items_value,
                    tip: s.tip,
                    own_value: s.own_value,
                    own_cost: s.own_cost,
                    profit_at_value: s.profit_at_value,
                    profit_at_cost: s.profit_at_cost,
                    mats: s.mats,
                    fixed: s.fixed,
                })
                .collect(),
            listen_hours: v.listen_hours,
            listen_hours_weeks: v.listen_hours_weeks,
            requests: v
                .requests
                .into_iter()
                .map(|r| ServiceDemandDto {
                    key: r.key,
                    spell_id: r.spell_id,
                    name: r.name,
                    resolved: r.resolved,
                    requests: r.requests,
                    requests_weeks: r.requests_weeks,
                    per_hour: r.per_hour,
                    rate_low: r.rate_low,
                    rate_high: r.rate_high,
                    known_by: r.known_by,
                    formula: r.formula.map(|f| FormulaSourceDto { item_id: f.item_id, item_name: f.item_name, price: f.price, source: f.source, place: f.place, sources: f.sources }),
                    verdict: r.verdict,
                })
                .collect(),
            generic: v.generic,
            unread: v.unread,
            generic_weeks: v.generic_weeks,
            unread_weeks: v.unread_weeks,
            funnel: ServiceFunnelDto {
                requests: v.funnel.requests,
                prepared: v.funnel.prepared,
                sent: v.funnel.sent,
                opened: v.funnel.opened,
                completed: v.funnel.completed,
                sent_share: v.funnel.sent_share,
                opened_share: v.funnel.opened_share,
                completed_share: v.funnel.completed_share,
            },
            has_data: v.has_data,
            min_tip_services: v.min_tip_services,
            min_rate_requests: v.min_rate_requests,
            asked_min: v.asked_min,
            rarely_max: v.rarely_max,
            rarely_hours: v.rarely_hours,
            min_funnel_requests: v.min_funnel_requests,
        }
    }
}

/// What the world catalogue holds (Settings › data sources).
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct WorldStatusDto {
    /// The newest game build merged, and the newest day collected.
    pub build: Option<String>,
    pub at: Option<String>,
    pub files: u32,
    pub bytes: i64,
    pub merchants: u32,
    pub offers: u32,
    pub sources: u32,
    pub drops: u32,
    pub creatures: u32,
    pub trainers: u32,
    pub last_success: Option<i64>,
    pub last_error: Option<String>,
    pub credit: String,
}

impl From<engine::world::WorldStatus> for WorldStatusDto {
    fn from(w: engine::world::WorldStatus) -> Self {
        WorldStatusDto {
            build: w.build,
            at: w.at,
            files: w.files,
            bytes: w.bytes,
            merchants: w.merchants,
            offers: w.offers,
            sources: w.sources,
            drops: w.drops,
            creatures: w.creatures,
            trainers: w.trainers,
            last_success: w.last_success,
            last_error: w.last_error,
            credit: w.credit,
        }
    }
}

// ----------------------------------------------------------- vendor flipping

/// One price level of a commodity, or one auction of an item.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct FlipLevelDto {
    pub unit: i64,
    pub units: u64,
}

/// One opportunity of the last in-game scan: listings that cost less than
/// what a merchant pays (the client's price).
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct FlipLineDto {
    pub item_id: u32,
    pub name: String,
    pub variant: String,
    /// `commodity` (bought by the unit) or `item` (each auction whole).
    pub kind: String,
    pub buy_unit: i64,
    pub vendor_unit: i64,
    pub units: u64,
    pub cost: i64,
    pub revenue: i64,
    pub profit: i64,
    pub roi_bps: i64,
    /// `live`, `cache` or `checked`: how the merchant's price was read.
    pub price_state: String,
    pub planned_units: u64,
    pub planned_cost: i64,
    pub planned_profit: i64,
    pub levels: Vec<FlipLevelDto>,
}

/// A line of the record: found, withdrawn, bought, sold to a merchant.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct FlipHistoryDto {
    pub at: i64,
    pub kind: String,
    pub item_id: u32,
    pub name: String,
    pub units: u64,
    pub cost: i64,
    pub profit: i64,
    pub revenue: Option<i64>,
    pub why: Option<String>,
    pub secs_to_buy: Option<i64>,
}

/// How much of the house the merchants' prices covered at the last scan.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct FlipCoverageDto {
    pub listings: i64,
    pub items: i64,
    pub priced: i64,
    pub unsellable: i64,
    pub missing: i64,
    pub pending: i64,
    pub errors: i64,
    pub changed: i64,
    pub found: i64,
    pub withdrawn: i64,
    pub seconds: i64,
    pub coverage_bps: i64,
}

/// The record in numbers: theoretical (what purchases were to earn) apart
/// from realised (what merchants paid).
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct FlipStatsDto {
    pub found: u32,
    pub withdrawn: u32,
    pub missed_profit: i64,
    pub bought: u32,
    pub units_bought: u64,
    pub invested: i64,
    pub expected_profit: i64,
    pub units_sold: u64,
    pub revenue: i64,
    pub sold_cost: i64,
    pub realised_profit: i64,
    pub realised_roi_bps: i64,
    pub units_held: u64,
    pub median_secs_to_buy: Option<i64>,
}

/// Units bought to sell to a merchant, not sold yet.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct FlipHeldDto {
    pub item_id: u32,
    pub name: String,
    pub units: u64,
    pub cost: i64,
}

/// The Vendor Flipping page.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct VendorFlipDto {
    pub has_data: bool,
    pub scanned_at: Option<i64>,
    pub age_secs: Option<i64>,
    /// Older than 30 minutes: listings may have sold since.
    pub stale: bool,
    pub market: Option<String>,
    pub build: Option<i64>,
    pub gold: i64,
    pub reserve: i64,
    pub reserve_pct: u32,
    pub budget: i64,
    pub opportunities: Vec<FlipLineDto>,
    pub capital: i64,
    pub potential_profit: i64,
    pub best_item: Option<u32>,
    pub best_name: Option<String>,
    pub best_profit: i64,
    pub plan_units: u64,
    pub plan_cost: i64,
    pub plan_profit: i64,
    pub plan_optimal: bool,
    pub plan_all: bool,
    pub coverage: FlipCoverageDto,
    pub history: Vec<FlipHistoryDto>,
    pub stats: FlipStatsDto,
    pub held: Vec<FlipHeldDto>,
}

impl From<engine::vendor_flip::VendorFlipView> for VendorFlipDto {
    fn from(v: engine::vendor_flip::VendorFlipView) -> Self {
        let c = v.coverage;
        let s = v.stats;
        VendorFlipDto {
            has_data: v.has_data,
            scanned_at: v.scanned_at,
            age_secs: v.age_secs,
            stale: v.stale,
            market: v.market,
            build: v.build,
            gold: v.gold,
            reserve: v.reserve,
            reserve_pct: v.reserve_pct,
            budget: v.budget,
            opportunities: v
                .opportunities
                .into_iter()
                .map(|o| FlipLineDto {
                    item_id: o.item_id,
                    name: o.name,
                    variant: o.variant,
                    kind: o.kind,
                    buy_unit: o.buy_unit,
                    vendor_unit: o.vendor_unit,
                    units: o.units,
                    cost: o.cost,
                    revenue: o.revenue,
                    profit: o.profit,
                    roi_bps: o.roi_bps,
                    price_state: o.price_state,
                    planned_units: o.planned_units,
                    planned_cost: o.planned_cost,
                    planned_profit: o.planned_profit,
                    levels: o.levels.into_iter().map(|(unit, units)| FlipLevelDto { unit, units }).collect(),
                })
                .collect(),
            capital: v.capital,
            potential_profit: v.potential_profit,
            best_item: v.best_item,
            best_name: v.best_name,
            best_profit: v.best_profit,
            plan_units: v.plan_units,
            plan_cost: v.plan_cost,
            plan_profit: v.plan_profit,
            plan_optimal: v.plan_optimal,
            plan_all: v.plan_all,
            coverage: FlipCoverageDto {
                listings: c.listings,
                items: c.items,
                priced: c.priced,
                unsellable: c.unsellable,
                missing: c.missing,
                pending: c.pending,
                errors: c.errors,
                changed: c.changed,
                found: c.found,
                withdrawn: c.withdrawn,
                seconds: c.seconds,
                coverage_bps: c.coverage_bps,
            },
            history: v
                .history
                .into_iter()
                .map(|h| FlipHistoryDto { at: h.at, kind: h.kind, item_id: h.item_id, name: h.name, units: h.units, cost: h.cost, profit: h.profit, revenue: h.revenue, why: h.why, secs_to_buy: h.secs_to_buy })
                .collect(),
            stats: FlipStatsDto {
                found: s.found,
                withdrawn: s.withdrawn,
                missed_profit: s.missed_profit,
                bought: s.bought,
                units_bought: s.units_bought,
                invested: s.invested,
                expected_profit: s.expected_profit,
                units_sold: s.units_sold,
                revenue: s.revenue,
                sold_cost: s.sold_cost,
                realised_profit: s.realised_profit,
                realised_roi_bps: s.realised_roi_bps,
                units_held: s.units_held,
                median_secs_to_buy: s.median_secs_to_buy,
            },
            held: v.held.into_iter().map(|(item_id, name, units, cost)| FlipHeldDto { item_id, name, units, cost }).collect(),
        }
    }
}

/// What the market says of an action now, for a personal rate: the chance
/// its goods sell in time, the gold it brings (net), the sale that gold
/// rests on (gross), the hours to sell, gold an hour; each when known.
#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct PersonalMarketInfo {
    pub sale: Option<f64>,
    pub gold: Option<i64>,
    pub revenue: Option<i64>,
    pub hours: Option<f64>,
    pub gold_hour: Option<i64>,
}

impl From<&PersonalMarketInfo> for capital_core::learn::Market {
    fn from(m: &PersonalMarketInfo) -> Self {
        capital_core::learn::Market { sale: m.sale, gold: m.gold, revenue: m.revenue, hours: m.hours, gold_hour: m.gold_hour }
    }
}

/// One measure of a personal rate: the market's figure, the player's, the
/// cases it rests on, whether they are the item's own (else the kind's),
/// whether they moved it.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct PersonalMeasureInfo {
    pub market: Option<f64>,
    pub value: Option<f64>,
    pub cases: u32,
    pub item: bool,
    pub used: bool,
}

impl From<&capital_core::learn::Measure> for PersonalMeasureInfo {
    fn from(m: &capital_core::learn::Measure) -> Self {
        PersonalMeasureInfo { market: m.market, value: m.value, cases: m.cases, item: m.item, used: m.used }
    }
}

/// A personal rate (capital-core's learn.rs): the player's own figures for
/// a kind of advice (and an item), the market's figures they move, and the
/// reason in the app's language.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct PersonalRateInfo {
    /// `sell`, `craft`, `deal`, `resale`, `vendor`, `farm`, `gather`,
    /// `service`, `disenchant`.
    pub strategy: String,
    pub key: Option<String>,
    pub cases: u32,
    pub item_cases: u32,
    pub skipped: u32,
    /// The chance of selling (auction kinds), gold brought over expected
    /// (a factor), the time to sell over the time expected (a factor), gold
    /// an hour (activities, copper).
    pub sale: Option<PersonalMeasureInfo>,
    pub price: Option<PersonalMeasureInfo>,
    pub hours: Option<PersonalMeasureInfo>,
    pub gold_hour: Option<PersonalMeasureInfo>,
    /// The market's figures with the player's own: the gold, the chance of
    /// selling, the hours to sell, gold an hour, the gold expected (gold ×
    /// chance), whether anything moved.
    pub gold: Option<i64>,
    pub adjusted_sale: Option<f64>,
    pub adjusted_hours: Option<f64>,
    pub adjusted_gold_hour: Option<i64>,
    pub expected: Option<f64>,
    pub moved: bool,
    /// `none`, `few`, `in_line`, `sold_within_day`, `sold`, `expired`,
    /// `share`, `price_less`, `price_more`, `hours_less`, `hours_more`,
    /// `gold_hour`, `loses`.
    pub reason_code: String,
    /// In the app's language (empty for `loses`).
    pub reason: String,
}

impl From<engine::learn::PersonalRate> for PersonalRateInfo {
    fn from(r: engine::learn::PersonalRate) -> Self {
        let p = &r.personal;
        let m = |x: &Option<capital_core::learn::Measure>| x.as_ref().map(PersonalMeasureInfo::from);
        PersonalRateInfo {
            strategy: p.strategy.as_str().into(),
            key: p.key.clone(),
            cases: p.cases,
            item_cases: p.item_cases,
            skipped: p.skipped,
            sale: m(&p.sale),
            price: m(&p.price),
            hours: m(&p.hours),
            gold_hour: m(&p.gold_hour),
            gold: r.adjusted.gold,
            adjusted_sale: r.adjusted.sale,
            adjusted_hours: r.adjusted.hours,
            adjusted_gold_hour: r.adjusted.gold_hour,
            expected: r.adjusted.expected,
            moved: r.adjusted.moved,
            reason_code: r.reason.code.as_str().into(),
            reason: r.text,
        }
    }
}

/// One case of the player's own record: the kind of advice, the item (or
/// farm source, or enchant), when it ended and how (`sold`, `expired`,
/// `cancelled`, `done`, `skipped`), the gold expected and brought, the
/// minutes it took and was expected to take, the advice it answers.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct LearnedCaseInfo {
    pub character_id: String,
    pub strategy: String,
    pub key: String,
    pub at: i64,
    pub end: String,
    pub expected: Option<i64>,
    pub realised: Option<i64>,
    pub minutes: Option<i64>,
    pub expected_minutes: Option<i64>,
    pub advice: Option<i64>,
}

impl From<&capital_core::learn::OwnCase> for LearnedCaseInfo {
    fn from(c: &capital_core::learn::OwnCase) -> Self {
        LearnedCaseInfo {
            character_id: c.character_id.clone(),
            strategy: c.strategy.as_str().into(),
            key: c.key.clone(),
            at: c.at,
            end: c.end.as_str().into(),
            expected: c.expected,
            realised: c.realised,
            minutes: c.minutes,
            expected_minutes: c.expected_minutes,
            advice: c.advice,
        }
    }
}

// ------------------------------------------------------ goal from nothing

/// An activity of a goal's plan (`capital_engine::zero::GoalActivity`).
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct GoalActivityInfo {
    pub key: String,
    pub kind: String,
    pub rung: String,
    pub repeat: String,
    pub basis: String,
    pub per_hour: Option<i64>,
    pub cap_minutes: Option<f64>,
    pub after_hour: i64,
    pub capital_hour: i64,
    pub unit_cost: i64,
    pub cash_days: u32,
    pub market: f64,
    pub needs: Option<String>,
    pub evidence: u32,
    pub what: String,
    pub location: String,
    pub source: String,
    pub item_id: u32,
}

impl From<engine::zero::GoalActivity> for GoalActivityInfo {
    fn from(a: engine::zero::GoalActivity) -> Self {
        GoalActivityInfo {
            key: a.key,
            kind: a.kind,
            rung: a.rung,
            repeat: a.repeat,
            basis: a.basis,
            per_hour: a.per_hour,
            cap_minutes: a.cap_minutes,
            after_hour: a.after_hour,
            capital_hour: a.capital_hour,
            unit_cost: a.unit_cost,
            cash_days: a.cash_days,
            market: a.market,
            needs: a.needs,
            evidence: a.evidence,
            what: a.what,
            location: a.location,
            source: a.source,
            item_id: a.item_id,
        }
    }
}

/// A block of a goal's day: what, where, how long, the gold expected
/// (`None`: it measures) and where the numbers come from.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct GoalBlockInfo {
    pub key: String,
    pub kind: String,
    pub rung: String,
    pub trip: String,
    pub minutes: f64,
    pub gold: Option<i64>,
    pub capital: i64,
    pub what: String,
    pub location: String,
    pub source: String,
}

impl From<engine::zero::GoalBlock> for GoalBlockInfo {
    fn from(b: engine::zero::GoalBlock) -> Self {
        GoalBlockInfo { key: b.key, kind: b.kind, rung: b.rung, trip: b.trip, minutes: b.minutes, gold: b.gold, capital: b.capital, what: b.what, location: b.location, source: b.source }
    }
}

/// A rung of the ladder as it comes in on the mean path.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct GoalStageInfo {
    pub rung: String,
    pub name: String,
    pub day: u32,
    pub date: i64,
    pub gold: i64,
    pub key: String,
    pub what: String,
    pub per_hour: i64,
    /// Where it is done, where its numbers come from, that day's minutes
    /// of it and its gold (`None`: a block that measures).
    pub location: String,
    pub source: String,
    pub minutes: f64,
    pub gold_day: Option<i64>,
}

impl From<engine::zero::GoalStage> for GoalStageInfo {
    fn from(s: engine::zero::GoalStage) -> Self {
        GoalStageInfo { rung: s.rung, name: s.name, day: s.day, date: s.date, gold: s.gold, key: s.key, what: s.what, per_hour: s.per_hour, location: s.location, source: s.source, minutes: s.minutes, gold_day: s.gold_day }
    }
}

/// A goal's odds by date: the chance by the deadline, by every day, the
/// day by which it is likely.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct GoalOddsInfo {
    pub measurable: bool,
    pub p: f64,
    pub tenths: u8,
    pub word: Option<String>,
    pub by_day: Vec<f64>,
    pub deadline_day: u32,
    pub likely_day: Option<u32>,
    pub likely_date: Option<i64>,
    pub median_day: Option<u32>,
    pub median_date: Option<i64>,
    pub paths: u32,
    /// The chance by the deadline to the nearest 5 % ("35%", "under 5%").
    pub percent: String,
    /// "100g by 13 December: 35% · likely by 19 December", and the
    /// sentence beside it when there is more to say.
    pub headline: String,
    pub sentence: String,
}

impl From<engine::zero::GoalOddsView> for GoalOddsInfo {
    fn from(o: engine::zero::GoalOddsView) -> Self {
        GoalOddsInfo {
            measurable: o.measurable,
            p: o.p,
            tenths: o.tenths,
            word: o.word,
            by_day: o.by_day,
            deadline_day: o.deadline_day,
            likely_day: o.likely_day,
            likely_date: o.likely_date,
            median_day: o.median_day,
            median_date: o.median_date,
            paths: o.paths,
            percent: o.percent,
            headline: o.headline,
            sentence: o.sentence,
        }
    }
}

/// What a lever does to a goal's odds and date.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct GoalLeverInfo {
    pub lever: String,
    pub profession: Option<String>,
    pub chip: Option<String>,
    pub minutes: Option<f64>,
    pub p: f64,
    pub tenths: u8,
    pub likely_day: Option<u32>,
    pub likely_date: Option<i64>,
    pub label: String,
    pub text: String,
}

impl From<engine::zero::GoalLeverView> for GoalLeverInfo {
    fn from(l: engine::zero::GoalLeverView) -> Self {
        GoalLeverInfo { lever: l.lever, profession: l.profession, chip: l.chip, minutes: l.minutes, p: l.p, tenths: l.tenths, likely_day: l.likely_day, likely_date: l.likely_date, label: l.label, text: l.text }
    }
}

/// The goal that is likely when the one chosen is not: its deadline and
/// target (what its button sets, the time chip kept) and its odds.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct GoalLongerInfo {
    pub days: u32,
    pub target: i64,
    pub p: f64,
    pub tenths: u8,
    pub percent: String,
    pub likely_day: Option<u32>,
    pub likely_date: Option<i64>,
    pub text: String,
}

impl From<engine::zero::GoalLongerView> for GoalLongerInfo {
    fn from(l: engine::zero::GoalLongerView) -> Self {
        GoalLongerInfo { days: l.days, target: l.target, p: l.p, tenths: l.tenths, percent: l.percent, likely_day: l.likely_day, likely_date: l.likely_date, text: l.text }
    }
}

/// A next step of a goal: one trip.
#[derive(Clone, Debug, PartialEq, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct GoalStepInfo {
    pub place: String,
    pub keys: Vec<String>,
    pub minutes: f64,
    pub gold: Option<i64>,
    pub capital: i64,
    pub measure: bool,
    pub text: String,
}

impl From<engine::zero::GoalStepView> for GoalStepInfo {
    fn from(s: engine::zero::GoalStepView) -> Self {
        GoalStepInfo { place: s.place, keys: s.keys, minutes: s.minutes, gold: s.gold, capital: s.capital, measure: s.measure, text: s.text }
    }
}

/// A session checked against a goal's plan.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct GoalCheckpointInfo {
    pub at: i64,
    pub minutes: f64,
    pub gold: i64,
    pub planned: Option<i64>,
    pub planned_minutes: f64,
}

impl From<engine::zero::GoalCheckpointView> for GoalCheckpointInfo {
    fn from(c: engine::zero::GoalCheckpointView) -> Self {
        GoalCheckpointInfo { at: c.at, minutes: c.minutes, gold: c.gold, planned: c.planned, planned_minutes: c.planned_minutes }
    }
}

/// What the sessions checked say of a goal's plan.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct GoalRealisationInfo {
    pub factor: f64,
    pub observed: Option<f64>,
    pub sessions: u32,
    pub weight: f64,
    pub pace_hour: Option<i64>,
    pub spread: f64,
    pub time_ratio: Option<f64>,
    pub minutes: f64,
    pub text: String,
}

impl From<engine::zero::GoalRealisationView> for GoalRealisationInfo {
    fn from(r: engine::zero::GoalRealisationView) -> Self {
        GoalRealisationInfo { factor: r.factor, observed: r.observed, sessions: r.sessions, weight: r.weight, pace_hour: r.pace_hour, spread: r.spread, time_ratio: r.time_ratio, minutes: r.minutes, text: r.text }
    }
}

/// A time chip and the minutes a day it gives.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct GoalChipInfo {
    pub chip: String,
    pub minutes: f64,
    pub measured: bool,
}

/// What a goal from nothing can be set to.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct GoalPresetsInfo {
    /// The character the goal is for (`None`: none of the market yet), its
    /// name and its gold now.
    pub character_id: Option<String>,
    pub character: Option<String>,
    pub gold: i64,
    pub targets: Vec<i64>,
    pub next: i64,
    pub deadlines: Vec<u32>,
    pub chips: Vec<GoalChipInfo>,
    /// The goals that ended, the newest first, and how they went against
    /// the chance given at their start (empty before two).
    pub past: Vec<PastGoalInfo>,
    pub record: String,
    /// The item that is the goal now, so its page does not offer it again.
    pub goal_item: Option<u32>,
}

/// A goal that ended: `how` is `reached`, `missed` or `dropped`, `text`
/// the line to show.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct PastGoalInfo {
    pub ended_at: i64,
    pub how: String,
    pub target: i64,
    pub p: Option<f64>,
    pub item_id: Option<u32>,
    pub text: String,
}

impl From<engine::zero::GoalPresets> for GoalPresetsInfo {
    fn from(p: engine::zero::GoalPresets) -> Self {
        GoalPresetsInfo {
            character_id: p.character_id,
            character: p.character,
            gold: p.gold,
            targets: p.targets,
            next: p.next,
            deadlines: p.deadlines,
            chips: p.chips.into_iter().map(|c| GoalChipInfo { chip: c.chip, minutes: c.minutes, measured: c.measured }).collect(),
            past: p.past.into_iter().map(|g| PastGoalInfo { ended_at: g.ended_at, how: g.how, target: g.target, p: g.p, item_id: g.item_id, text: g.text }).collect(),
            record: p.record,
            goal_item: p.goal_item,
        }
    }
}

/// A character's goal from nothing: the plan in time and gold up the
/// capital ladder, the odds by date, the levers, the next steps, the
/// sessions checked.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ZeroGoalInfo {
    pub character_id: String,
    pub character: String,
    pub level: u32,
    pub gold: i64,
    pub target: i64,
    /// The goal in words (an item with its price, "Raider Shortsword
    /// (45g)"), its item, what its price did since (empty: nothing), when
    /// its gold was there.
    pub name: String,
    pub item_id: Option<u32>,
    pub moved: String,
    pub reached_at: Option<i64>,
    pub days: u32,
    pub chip: String,
    pub set_at: i64,
    pub deadline: i64,
    pub days_left: u32,
    pub minutes: f64,
    pub minutes_measured: bool,
    pub play_share: Option<f64>,
    pub reserve: f64,
    pub activities: Vec<GoalActivityInfo>,
    pub today: Vec<GoalBlockInfo>,
    pub today_gold: i64,
    pub today_minutes: f64,
    pub stages: Vec<GoalStageInfo>,
    pub projection: Vec<i64>,
    pub mean_day: Option<u32>,
    pub odds: GoalOddsInfo,
    pub levers: Vec<GoalLeverInfo>,
    pub best_lever: Option<GoalLeverInfo>,
    pub longer: Option<GoalLongerInfo>,
    pub steps: Vec<GoalStepInfo>,
    pub realisation: GoalRealisationInfo,
    pub checkpoints: Vec<GoalCheckpointInfo>,
    pub notes: Vec<String>,
}

impl From<engine::zero::ZeroGoalView> for ZeroGoalInfo {
    fn from(v: engine::zero::ZeroGoalView) -> Self {
        ZeroGoalInfo {
            character_id: v.character_id,
            character: v.character,
            level: v.level,
            gold: v.gold,
            target: v.target,
            name: v.name,
            item_id: v.item_id,
            moved: v.moved,
            reached_at: v.reached_at,
            days: v.days,
            chip: v.chip,
            set_at: v.set_at,
            deadline: v.deadline,
            days_left: v.days_left,
            minutes: v.minutes,
            minutes_measured: v.minutes_measured,
            play_share: v.play_share,
            reserve: v.reserve,
            activities: v.activities.into_iter().map(GoalActivityInfo::from).collect(),
            today: v.today.into_iter().map(GoalBlockInfo::from).collect(),
            today_gold: v.today_gold,
            today_minutes: v.today_minutes,
            stages: v.stages.into_iter().map(GoalStageInfo::from).collect(),
            projection: v.projection,
            mean_day: v.mean_day,
            odds: v.odds.into(),
            levers: v.levers.into_iter().map(GoalLeverInfo::from).collect(),
            best_lever: v.best_lever.map(GoalLeverInfo::from),
            longer: v.longer.map(GoalLongerInfo::from),
            steps: v.steps.into_iter().map(GoalStepInfo::from).collect(),
            realisation: v.realisation.into(),
            checkpoints: v.checkpoints.into_iter().map(GoalCheckpointInfo::from).collect(),
            notes: v.notes,
        }
    }
}

/// Where the sharing of results stands (Settings, and the question asked
/// once): `open` the site takes cards and this version may ask, `asked` the
/// player answered, `on` they said yes, `last_sent` when a card was last
/// taken (Unix time), `cards` the weekly cards this install has there.
#[derive(Clone, Debug, serde::Serialize, serde::Deserialize, uniffi::Record)]
pub struct ShareStatus {
    pub open: bool,
    pub asked: bool,
    pub on: bool,
    pub last_sent: Option<i64>,
    pub cards: u32,
}

impl From<engine::share::ShareStatus> for ShareStatus {
    fn from(s: engine::share::ShareStatus) -> Self {
        ShareStatus { open: s.open, asked: s.asked, on: s.on, last_sent: s.last_sent, cards: s.cards }
    }
}
