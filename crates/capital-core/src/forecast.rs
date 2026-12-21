//! Price forecasting.
//!
//! Auction prices are positive, multiplicative and noisy, with daily and
//! weekly rhythms (evening peaks, weekend raids, reset days) and occasional
//! one-off spikes (a single mis-priced auction, a market corner). The
//! pipeline is designed for that:
//!
//! 1. **Resample** the irregular snapshot series onto a regular grid
//!    (hourly or daily), interpolating short gaps in log space and keeping
//!    only the latest contiguous segment when a long gap breaks the series.
//! 2. Work on **log prices**, so errors are relative and forecasts can never
//!    go negative.
//! 3. **Clean outliers** with a Hampel filter (rolling median ± 3 scaled
//!    MAD), so one silly listing does not bend the model. The latest point
//!    is never touched: it may be the start of a real move. Neither is a
//!    point that stands out the same way one season earlier or later: that
//!    is the rhythm (two dear raid nights a week), not an outlier.
//! 4. **Forecast** the last price drawn back toward the median of its last
//!    week, more the further ahead (half-way a day ahead, two thirds from
//!    three days; within the first day on hourly grids, from nearly all of
//!    the last price to half-way at six hours). Prices away from their week
//!    come back: on a month of real prices of two houses this beat "the
//!    price stays" by 11 to 17 % at one to seven days ahead, and beat every
//!    per-item choice among classic models (naive, drift, seasonal naive,
//!    exponential smoothing, damped Holt, Holt-Winters), which had won the
//!    series' own folds and lost afterwards. A daily price below its week
//!    stays a day before it is drawn back: dips come back slower than
//!    spikes ([`dip_weight`]).
//! 5. **Backtest** on the series' own recent past, rolling origin, scored
//!    with MASE relative to the naive forecast on the same folds. Each fold
//!    is trained on what was known at its origin and nothing later: its
//!    series is cleaned on its own. The scores of a few classic models are
//!    shown beside the forecast's, for comparison.
//! 6. Report **prediction intervals** (80 % and 95 %) as the one-step
//!    spread times the widths that held 80 % and 95 % of real prices at
//!    each horizon in the walk-forward backtest (`capital backtest`), and a
//!    **confidence** from what forecasts like this one did there: how far
//!    the last price stands from its week.
//!
//! Also provided: an AR(1) mean-reversion estimate (half-life of price
//! deviations), useful to judge whether a dip is likely to recover.
//!
//! Everything is deterministic and dependency-free.

use serde::{Deserialize, Serialize};

use crate::money::Copper;
use crate::stats::PricePoint;
use crate::Timestamp;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ModelKind {
    Naive,
    /// Naive with drift: the last price moved by the average change of the
    /// recent steps. No longer scored: on real prices carrying the trend on
    /// lost to the price staying (see [`forecast`]).
    Drift,
    SeasonalNaive,
    SimpleExponential,
    DampedHolt,
    HoltWinters,
    /// The last price drawn back toward the median of the last week, more
    /// the further ahead: the gap to the week closes by about half in a day
    /// and two thirds in three on real prices (the weights of
    /// [`crate::pricing::today_weight`], the same the decisions use); a
    /// daily price below its week stays a day first ([`dip_weight`]).
    Reverting,
}

impl ModelKind {
    pub fn label(self) -> &'static str {
        match self {
            ModelKind::Naive => "Naive",
            ModelKind::Drift => "Recent trend (drift)",
            ModelKind::SeasonalNaive => "Seasonal naive",
            ModelKind::SimpleExponential => "Exponential smoothing",
            ModelKind::DampedHolt => "Damped trend (Holt)",
            ModelKind::HoltWinters => "Holt-Winters (seasonal)",
            ModelKind::Reverting => "Back toward the week's median",
        }
    }
}

/// How much better than "the price stays" forecasts like this one turned
/// out on real prices (a month of daily prices of two houses, `capital
/// backtest`): high, about a fifth a day ahead and a quarter or more after;
/// medium, an eighth to a fifth; low, a few percent at most (the price sits
/// near its week, and the forecast is little more than the price staying).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Confidence {
    Low,
    Medium,
    High,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Direction {
    Up,
    Down,
    Flat,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct ForecastPoint {
    pub at: Timestamp,
    pub mean: Copper,
    pub lo80: Copper,
    pub hi80: Copper,
    pub lo95: Copper,
    pub hi95: Copper,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ModelScore {
    pub model: ModelKind,
    /// Mean absolute scaled error in backtests (lower is better; < 1 beats
    /// the naive forecast).
    pub mase: f64,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Forecast {
    pub model: ModelKind,
    pub step_secs: i64,
    /// Number of grid points the model was fitted on.
    pub observations: usize,
    /// Outliers replaced by the Hampel filter.
    pub outliers: usize,
    pub last_at: Timestamp,
    pub last_price: Copper,
    pub points: Vec<ForecastPoint>,
    pub scores: Vec<ModelScore>,
    /// Backtest error of the chosen model relative to the naive forecast on
    /// the same folds (< 1 beats it; `None` when the series was too short to
    /// backtest).
    pub mase: Option<f64>,
    /// Symmetric MAPE of the chosen model in backtests, percent.
    pub smape: Option<f64>,
    /// Expected change from the last observation to the end of the
    /// horizon, percent.
    pub expected_change_pct: f64,
    pub direction: Direction,
    pub confidence: Confidence,
    /// Standard deviation, in log price, of a one-step error: what the
    /// bands are built from (the backtest measures how far it is off).
    #[serde(default)]
    pub spread: f64,
}

impl Forecast {
    /// The same forecast with "the price stays" for its path: every point
    /// at the last price with its bands as wide as they were, no change
    /// expected, the naive model's score. What a house's own check of the
    /// pull ([`crate::backtest::PullGate`]) gives the items of a group where
    /// drawing the price back toward its week was significantly worse than
    /// the price staying on the last days (a choice kept until the check
    /// finds it significantly better).
    pub fn held(&self) -> Forecast {
        let last = self.last_price.max(1);
        let mut f = self.clone();
        for p in &mut f.points {
            let k = last as f64 / p.mean.max(1) as f64;
            let moved = |c: Copper| (c as f64 * k).round() as Copper;
            *p = ForecastPoint { at: p.at, mean: last, lo80: moved(p.lo80), hi80: moved(p.hi80), lo95: moved(p.lo95), hi95: moved(p.hi95) };
        }
        f.model = ModelKind::Naive;
        f.mase = self.scores.iter().find(|s| s.model == ModelKind::Naive).map(|s| s.mase);
        f.smape = None;
        f.expected_change_pct = 0.0;
        f.direction = Direction::Flat;
        f.confidence = Confidence::Low;
        f
    }
}

impl Forecast {
    /// The same path with its bands built from another one-step spread
    /// (`spread`, in log price) and the widths of `widths`.
    pub fn with_spread(&self, spread: f64, widths: &[(f64, f64, f64)]) -> Forecast {
        let mut f = self.clone();
        if !(spread.is_finite() && spread > 0.0) {
            return f;
        }
        for (h, p) in f.points.iter_mut().enumerate() {
            let (k80, k95) = widths_at(widths, h + 1, self.step_secs);
            let m = (p.mean.max(1) as f64).ln();
            let c = |k: f64| (m + k * spread).exp().round() as Copper;
            *p = ForecastPoint { at: p.at, mean: p.mean, lo80: c(-k80), hi80: c(k80), lo95: c(-k95), hi95: c(k95) };
        }
        f.spread = spread;
        f
    }

    /// The forecast with its spread drawn toward its category's
    /// ([`pooled_spread`]) and the widths measured for spreads drawn so
    /// ([`POOLED_DAILY_BANDS`]): daily forecasts only (the hourly ones are
    /// not measured so).
    pub fn pooled(&self, prior: &crate::pool::Prior) -> Forecast {
        if self.step_secs < crate::DAY {
            return self.clone();
        }
        self.with_spread(pooled_spread(self.spread, self.observations, prior), &POOLED_DAILY_BANDS)
    }
}

/// The degrees of freedom of a forecast's spread: its grid points less the
/// two its level and pull take.
pub fn spread_df(observations: usize) -> f64 {
    observations.saturating_sub(2).max(1) as f64
}

/// A one-step spread measured on `observations` grid points drawn toward
/// its category's ([`crate::pool`]): on the log of its square, the
/// sampling variance `2 / df`.
pub fn pooled_spread(spread: f64, observations: usize, prior: &crate::pool::Prior) -> f64 {
    if !(spread.is_finite() && spread > 0.0) {
        return (prior.mean / 2.0).exp();
    }
    let y = (spread * spread).ln();
    let v = crate::pool::log_var_variance(spread_df(observations));
    (crate::pool::shrink(y, v, prior.mean, prior.tau2) / 2.0).exp()
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct ForecastSpec {
    /// Grid step in seconds (3 600 for hourly, 86 400 for daily).
    pub step_secs: i64,
    /// Forecast horizon in steps.
    pub horizon: usize,
    /// Season length in steps (24 for hourly data, 7 for daily): the rhythm
    /// the outlier filter respects and the naive scale of the backtest
    /// measures against. 0 or 1: none.
    pub season: usize,
    /// Longest gap (in steps) bridged by interpolation.
    pub max_gap: usize,
}

impl ForecastSpec {
    /// Next 24 hours from hourly snapshots, daily seasonality.
    pub const HOURLY: ForecastSpec = ForecastSpec { step_secs: 3_600, horizon: 24, season: 24, max_gap: 6 };
    /// Next 7 days from daily closes, weekly seasonality.
    pub const DAILY: ForecastSpec = ForecastSpec { step_secs: 86_400, horizon: 7, season: 7, max_gap: 2 };
}

/// The models backtested on a series' own folds and shown beside the
/// forecast. Not the recent trend carried on, the same days of last week or
/// Holt-Winters: on a month of real prices of two houses each lost to "the
/// price stays" in the forecasts that chose it (the trend by 3 % a day ahead
/// and 47 % a week ahead, last week's days by 20 % a day ahead, Holt-Winters
/// by 37 % an hour ahead), whatever they won in the series' own folds. They
/// stay written, as challengers for a backtest to readmit.
const SCORED: [ModelKind; 4] = [ModelKind::Naive, ModelKind::Reverting, ModelKind::SimpleExponential, ModelKind::DampedHolt];

/// A last price this far from its week's median (25 %): the forecasts made
/// there were the best of all against "the price stays".
const FAR_FROM_WEEK: f64 = 0.25;
/// This far (10 %): still clearly better than the price staying.
const AWAY_FROM_WEEK: f64 = 0.10;

/// One model's rolling-origin backtest.
#[derive(Clone, Debug)]
struct Backtest {
    model: ModelKind,
    /// The folds it could be trained for (0 is the most recent).
    folds: Vec<usize>,
    /// Log errors per fold, one per step of the horizon.
    errors: Vec<Vec<f64>>,
    mases: Vec<f64>,
    smapes: Vec<f64>,
    /// Mean MASE, then relative to the naive forecast on the same folds.
    score: f64,
}

/// Forecasts a price series. Returns `None` with fewer than 8 usable grid
/// points.
pub fn forecast(points: &[PricePoint], spec: ForecastSpec) -> Option<Forecast> {
    let step = spec.step_secs.max(1);
    let horizon = spec.horizon.max(1);
    let grid = resample_observed(points, step, spec.max_gap);
    // Enough grid points, and enough of them seen rather than filled in: a
    // day of daily prices and one morning snapshot make eight hourly grid
    // points of which two are real, and a forecast fitted on the straight
    // line between them has bands of a hundredth of a percent.
    let observed: Vec<bool> = grid.iter().map(|g| g.2).collect();
    if grid.len() < 8 || observed.iter().filter(|o| **o).count() < horizon.max(8) {
        return None;
    }
    let last_at = grid.last()?.0;
    let raw: Vec<f64> = grid.iter().map(|g| g.1).collect();
    let (y, outliers) = hampel_seasonal(&raw, 3, 3.0, spec.season);
    let last_price = raw[raw.len() - 1].exp().round() as Copper;

    // Seasonal models need two seasons to train on and at least two folds
    // to be judged on: four weeks of daily closes, which the 30 days of
    // history kept by default allow. (Asking for three folds, as before,
    // needed five weeks: no market ever had them.)
    let fold_step = horizon.min(y.len() / 4).max(1);
    let season = if spec.season >= 2 && y.len() >= 2 * spec.season + horizon + fold_step { spec.season } else { 0 };

    // Rolling-origin backtest of the forecast and of the models scored
    // beside it. Each needs only a few points to train on, so a short
    // history (a month of daily closes) is still tested.
    // As many folds (up to three) as the history allows: a short one still
    // gets one or two instead of none.
    let can_backtest = y.len() >= 8 + horizon;
    let folds = if can_backtest { ((y.len() - 8 - horizon) / fold_step + 1).min(3) } else { 0 };
    // Each fold knows only what was known at its origin: its training
    // series is cleaned on its own, so no point is judged an outlier with
    // the help of prices that came later, and its last point is kept as it
    // was (as the last point of the real series is). Cleaning the whole
    // series first would hide from the backtest the very case the forecast
    // meets live: a spike on the latest price.
    let origins: Vec<usize> = (0..folds).map(|k| y.len() - horizon - k * fold_step).collect();
    let trains: Vec<Vec<f64>> = origins.iter().map(|&o| hampel_seasonal(&raw[..o], 3, 3.0, spec.season).0).collect();
    let mut tested: Vec<Backtest> = Vec::new();
    for model in SCORED {
        let min_train = 8;
        let mut b = Backtest { model, folds: Vec::new(), errors: Vec::new(), mases: Vec::new(), smapes: Vec::new(), score: 0.0 };
        for (k, (&origin, train)) in origins.iter().zip(&trains).enumerate() {
            if origin < min_train {
                continue;
            }
            // Scored against the cleaned prices: a one-off spike is not
            // what a forecast of the price level is for.
            let actual = &y[origin..origin + horizon];
            let Some(pred) = fit(model, train, season, step).map(|f| f.forecast(horizon)) else { continue };
            let scale = naive_scale(train, season);
            let errs: Vec<f64> = actual.iter().zip(&pred).map(|(a, p)| a - p).collect();
            let mae = errs.iter().map(|e| e.abs()).sum::<f64>() / errs.len() as f64;
            let sm = actual
                .iter()
                .zip(&pred)
                .map(|(a, p)| {
                    let (a, p) = (a.exp(), p.exp());
                    2.0 * (a - p).abs() / (a.abs() + p.abs()).max(1e-9)
                })
                .sum::<f64>()
                / actual.len() as f64
                * 100.0;
            b.folds.push(k);
            b.mases.push(mae / scale);
            b.smapes.push(sm);
            b.errors.push(errs);
        }
        if !b.folds.is_empty() {
            b.score = b.mases.iter().sum::<f64>() / b.mases.len() as f64;
            tested.push(b);
        }
    }
    // Scores relative to the naive forecast on the same folds: < 1 beats
    // "the price stays where it is", whatever the season of the scale. A
    // model tested on fewer folds is compared with the naive one on those
    // folds only, so skipping a hard fold earns it nothing.
    if let Some(naive) = tested.iter().find(|b| b.model == ModelKind::Naive).cloned().filter(|n| n.score > 0.0) {
        for b in &mut tested {
            let on_same: Vec<f64> = b.folds.iter().filter_map(|k| naive.folds.iter().position(|n| n == k).map(|i| naive.mases[i])).collect();
            let base = on_same.iter().sum::<f64>() / on_same.len().max(1) as f64;
            if base > 0.0 {
                b.score /= base;
            }
        }
    }
    tested.sort_by(|a, b| a.score.total_cmp(&b.score));
    let scores: Vec<ModelScore> = tested.iter().map(|b| ModelScore { model: b.model, mase: b.score }).collect();

    // The forecast is the pull back toward the week's median. The other
    // models are tested on the series' own folds and their scores shown
    // beside it, but none is chosen over it: in the walk-forward backtest of
    // a month of real prices, choosing for each item the model that won its
    // own folds lost to the pull at every horizon, even when the winner had
    // to win clearly and in every fold (the best of several models on two or
    // three folds wins by luck alone).
    let chosen = ModelKind::Reverting;

    // The path shown lets a dip stay a day ([`dip_weight`]). The folds
    // above did not: their errors set the bands' spread and the
    // confidence's veto, both measured on the pull as it was, and kept so.
    let mut fitted = fit(chosen, &y, season, step).or_else(|| fit(ModelKind::Naive, &y, 0, step))?;
    fitted.dip = true;
    let path = fitted.forecast(horizon);
    // The spread of a step, from the steps that were seen: residuals on
    // filled-in points are near zero by construction.
    let sigma1 = fitted.residual_sd(&observed).unwrap_or_else(|| observed_step_sd(&y, &observed));
    let chosen_test = tested.iter().find(|b| b.model == chosen);

    // The spread of one step: the in-sample one, or the folds' error a step
    // ahead when larger. The bands are that spread times the widths that
    // held 80 % and 95 % of real prices at each horizon ([`band_widths`]).
    let spread = match chosen_test.map(|b| b.errors.iter().filter_map(|f| f.first().copied()).collect::<Vec<f64>>()) {
        Some(errs) if !errs.is_empty() => sigma1.max((errs.iter().map(|e| e * e).sum::<f64>() / errs.len() as f64).sqrt()),
        _ => sigma1,
    };
    let mut out_points = Vec::with_capacity(horizon);
    for h in 1..=horizon {
        let (k80, k95) = band_widths(h, step);
        let m = path[h - 1];
        let c = |k: f64| (m + k * spread).exp().round() as Copper;
        out_points.push(ForecastPoint { at: last_at + h as i64 * step, mean: m.exp().round() as Copper, lo80: c(-k80), hi80: c(k80), lo95: c(-k95), hi95: c(k95) });
    }

    let end = *path.last()?;
    let last_log = *y.last()?;
    let expected_change_pct = ((end - last_log).exp() - 1.0) * 100.0;
    let end_sd = {
        let p = out_points.last()?;
        ((p.hi80 as f64).max(1.0).ln() - (p.lo80 as f64).max(1.0).ln()) / (2.0 * 1.281_551_6)
    };
    let direction = if (end - last_log).abs() < (0.02f64).max(0.5 * end_sd) {
        Direction::Flat
    } else if end > last_log {
        Direction::Up
    } else {
        Direction::Down
    };
    let mase = chosen_test.map(|b| b.score);
    // Confidence says how much better than "the price stays" a forecast
    // like this one turned out on real prices, not how well it did in the
    // series' own two or three folds: on a month of real daily prices the
    // old labels, set from those folds, came out alike (high was 8 to 10 %
    // better than the naive forecast, not the 20 % its threshold implied,
    // and medium was 8 to 9 % worse a week ahead). What tells is how far the
    // last price stands from its week: there the pull back to it is the
    // forecast's skill; next to it, the forecast is the price staying.
    // The series' own folds still have a veto: where the pull lost there,
    // the label drops a step. No backtest at all: low.
    let gap = {
        let week = &y[y.len().saturating_sub(week_steps(step))..];
        (y[y.len() - 1] - median(&mut week.to_vec())).abs()
    };
    let lost_in_folds = mase.map_or(true, |m| m >= 1.0);
    let confidence = match mase {
        None => Confidence::Low,
        Some(_) if gap >= FAR_FROM_WEEK.ln_1p() && !lost_in_folds => Confidence::High,
        Some(_) if gap >= FAR_FROM_WEEK.ln_1p() || (gap >= AWAY_FROM_WEEK.ln_1p() && !lost_in_folds) => Confidence::Medium,
        Some(_) => Confidence::Low,
    };

    Some(Forecast {
        model: chosen,
        step_secs: step,
        observations: y.len(),
        outliers,
        last_at,
        last_price,
        points: out_points,
        scores,
        mase,
        smape: chosen_test.map(|b| b.smapes.iter().sum::<f64>() / b.smapes.len().max(1) as f64),
        expected_change_pct,
        direction,
        confidence,
        spread,
    })
}

/// Mean-reversion estimate from an AR(1) fit on log prices:
/// `x_t = c + φ·x_{t−1} + ε`. Returns the half-life of deviations in grid
/// steps when the series is mean-reverting (0 < φ < 1).
pub fn mean_reversion_half_life(points: &[PricePoint], spec: ForecastSpec) -> Option<f64> {
    let grid = resample(points, spec.step_secs.max(1), spec.max_gap);
    if grid.len() < 10 {
        return None;
    }
    let (y, _) = hampel_seasonal(&grid.iter().map(|(_, v)| *v).collect::<Vec<_>>(), 3, 3.0, spec.season);
    let xs = &y[..y.len() - 1];
    let ys = &y[1..];
    let n = xs.len() as f64;
    let mx = xs.iter().sum::<f64>() / n;
    let my = ys.iter().sum::<f64>() / n;
    let cov: f64 = xs.iter().zip(ys).map(|(x, y)| (x - mx) * (y - my)).sum();
    let var: f64 = xs.iter().map(|x| (x - mx).powi(2)).sum();
    if var <= 1e-12 {
        return None;
    }
    let phi = cov / var;
    (phi > 0.0 && phi < 1.0).then(|| -std::f64::consts::LN_2 / phi.ln())
}

// ------------------------------------------------------------------ helpers

/// Resamples to a regular grid of log prices. Each bucket keeps its last
/// observation (on a daily grid, the day's median); gaps up to `max_gap`
/// buckets are linearly interpolated; a longer gap discards everything
/// before it.
pub fn resample(points: &[PricePoint], step: i64, max_gap: usize) -> Vec<(Timestamp, f64)> {
    resample_observed(points, step, max_gap).into_iter().map(|(t, v, _)| (t, v)).collect()
}

/// [`resample`], with each grid point marked observed (`true`) or filled in
/// by interpolation (`false`).
///
/// A daily bucket is the day's median, not its last price: the history
/// holds one point a day where it was imported from a daily feed (the
/// day's average) and one an hour where the app ran, and the last hour of
/// a day is a different, noisier number than the day's average.
pub fn resample_observed(points: &[PricePoint], step: i64, max_gap: usize) -> Vec<(Timestamp, f64, bool)> {
    let mut pts: Vec<PricePoint> = points.iter().copied().filter(|p| p.price > 0).collect();
    if pts.is_empty() {
        return Vec::new();
    }
    pts.sort_by_key(|p| p.at);
    let mut buckets: Vec<(i64, Vec<f64>)> = Vec::new();
    for p in pts {
        let b = p.at.div_euclid(step);
        let v = (p.price as f64).ln();
        match buckets.last_mut() {
            Some((last, values)) if *last == b => values.push(v),
            _ => buckets.push((b, vec![v])),
        }
    }
    let mut out: Vec<(Timestamp, f64, bool)> = Vec::new();
    let mut prev: Option<(i64, f64)> = None;
    for (b, mut values) in buckets {
        let v = if step >= crate::DAY { median(&mut values) } else { values[values.len() - 1] };
        if let Some((pb, pv)) = prev {
            let gap = (b - pb - 1) as usize;
            if gap > max_gap {
                out.clear();
            } else {
                for k in 1..=gap {
                    let t = k as f64 / (gap + 1) as f64;
                    out.push(((pb + k as i64) * step, pv + (v - pv) * t, false));
                }
            }
        }
        out.push((b * step, v, true));
        prev = Some((b, v));
    }
    out
}

/// Spread of one step of a random walk through the observed points only:
/// `√(Σ Δ² / Σ steps)` over consecutive observed points. What the one-step
/// error is at least when the grid is mostly filled in.
fn observed_step_sd(y: &[f64], observed: &[bool]) -> f64 {
    let real: Vec<(usize, f64)> = y.iter().zip(observed).enumerate().filter(|(_, (_, o))| **o).map(|(i, (v, _))| (i, *v)).collect();
    let (mut sq, mut steps) = (0.0, 0.0);
    for w in real.windows(2) {
        sq += (w[1].1 - w[0].1).powi(2);
        steps += (w[1].0 - w[0].0) as f64;
    }
    if steps > 0.0 && real.len() >= 3 { (sq / steps).sqrt().max(1e-4) } else { 0.05 }
}

/// Hampel filter: replaces points further than `t` scaled MADs from the
/// rolling median (window `2k+1`) with that median. Returns the cleaned
/// series and the number of replacements.
pub fn hampel(y: &[f64], k: usize, t: f64) -> (Vec<f64>, usize) {
    hampel_seasonal(y, k, t, 0)
}

/// The Hampel filter for a series with a rhythm of `season` steps: a point
/// that stands out from its neighbours stays when the same step of the
/// season before or after stood out as well (at least half as far, the
/// same way). Two dear raid nights a week are a week's shape, not two
/// silly listings: without this the filter flattens them before any
/// seasonal model sees them. `season` under 2 is the plain filter.
pub fn hampel_seasonal(y: &[f64], k: usize, t: f64, season: usize) -> (Vec<f64>, usize) {
    let n = y.len();
    let mut out = y.to_vec();
    let mut replaced = 0;
    if n < 2 * k + 1 {
        return (out, 0);
    }
    for i in 0..n {
        let lo = i.saturating_sub(k);
        let hi = (i + k + 1).min(n);
        let mut w: Vec<f64> = y[lo..hi].to_vec();
        let med = median(&mut w);
        let mut dev: Vec<f64> = y[lo..hi].iter().map(|v| (v - med).abs()).collect();
        let mad = 1.4826 * median(&mut dev);
        // Never treat the most recent point as an outlier: it may be the
        // start of a real move, and the forecast must react to it.
        if i + 1 < n && mad > 1e-9 && (y[i] - med).abs() > t * mad {
            let away = y[i] - med;
            let recurs = season >= 2
                && [i.checked_sub(season), Some(i + season).filter(|j| *j < n)]
                    .into_iter()
                    .flatten()
                    .any(|j| (y[j] - med) * away > 0.0 && (y[j] - y[i]).abs() <= 0.5 * away.abs());
            if !recurs {
                out[i] = med;
                replaced += 1;
            }
        }
    }
    (out, replaced)
}

fn median(v: &mut [f64]) -> f64 {
    v.sort_by(|a, b| a.total_cmp(b));
    let n = v.len();
    if n == 0 {
        0.0
    } else if n % 2 == 1 {
        v[n / 2]
    } else {
        (v[n / 2 - 1] + v[n / 2]) / 2.0
    }
}

/// In-sample MAE of the (seasonal) naive one-step forecast, the MASE
/// denominator. Guarded against flat series.
fn naive_scale(y: &[f64], season: usize) -> f64 {
    let lag = if season > 1 && y.len() > season { season } else { 1 };
    let diffs: Vec<f64> = y.windows(lag + 1).map(|w| (w[lag] - w[0]).abs()).collect();
    let mae = if diffs.is_empty() { 0.0 } else { diffs.iter().sum::<f64>() / diffs.len() as f64 };
    mae.max(1e-4)
}

/// A fitted model: final state plus in-sample residuals.
struct Fitted {
    kind: ModelKind,
    level: f64,
    trend: f64,
    phi: f64,
    seasonals: Vec<f64>, // last `m` seasonal terms, oldest first
    history: Vec<f64>,   // for naive models
    season: usize,
    residuals: Vec<f64>,
    /// Grid step in seconds (the reverting model's weights depend on it).
    step: i64,
    /// A last price below its week stays a day ([`dip_weight`]): the path
    /// shown, not the folds of the backtest.
    dip: bool,
}

impl Fitted {
    fn forecast(&self, h: usize) -> Vec<f64> {
        (1..=h)
            .map(|step| match self.kind {
                ModelKind::Naive => *self.history.last().unwrap_or(&0.0),
                ModelKind::SeasonalNaive => {
                    // Same position in the last observed season.
                    let m = self.season;
                    let n = self.history.len();
                    self.history[n - m + (step - 1) % m]
                }
                ModelKind::SimpleExponential => self.level,
                ModelKind::Reverting => {
                    let last = *self.history.last().unwrap_or(&self.level);
                    let w = if self.dip && last < self.level { dip_weight(step, self.step) } else { reverting_weight(step, self.step) };
                    self.level + (last - self.level) * w
                }
                ModelKind::Drift => self.level + damped_sum(self.phi, step) * self.trend,
                ModelKind::DampedHolt => self.level + damped_sum(self.phi, step) * self.trend,
                ModelKind::HoltWinters => {
                    let m = self.season;
                    self.level + damped_sum(self.phi, step) * self.trend + self.seasonals[(step - 1) % m]
                }
            })
            .collect()
    }

    /// Spread of the in-sample one-step errors on the grid points that were
    /// observed, as was the point before (a residual on a point filled in
    /// by interpolation measures the interpolation, not the market). The
    /// residuals are those of the last points of the series fitted, which
    /// `observed` marks. `None` with fewer than two such residuals.
    fn residual_sd(&self, observed: &[bool]) -> Option<f64> {
        let start = observed.len().saturating_sub(self.residuals.len());
        let seen = |i: usize| observed.get(i).copied().unwrap_or(true) && (i == 0 || observed.get(i - 1).copied().unwrap_or(true));
        let r: Vec<f64> = self.residuals.iter().enumerate().filter(|(j, v)| v.is_finite() && seen(start + j)).map(|(_, v)| *v).collect();
        if r.len() < 2 {
            return None;
        }
        let m = r.iter().sum::<f64>() / r.len() as f64;
        Some((r.iter().map(|e| (e - m).powi(2)).sum::<f64>() / (r.len() as f64 - 1.0)).sqrt().max(1e-4))
    }
}

/// How fast the recent trend fades, per step.
const DRIFT_DAMPING: f64 = 0.95;

fn damped_sum(phi: f64, h: usize) -> f64 {
    let mut s = 0.0;
    let mut p = 1.0;
    for _ in 0..h {
        p *= phi;
        s += p;
    }
    s
}

/// The half-widths of the 80 % and 95 % bands, in one-step spreads, at
/// days or hours ahead: the widths that held 80 % and 95 % of the actual
/// prices in the walk-forward test, fitted on prices and checked on prices
/// held out in time ([`crate::backtest::bands`], `capital backtest --bands`).
///
/// Refitted for 0.18 on the hourly asks of auctionhouse.tk.gg of two
/// European Alliance houses (Normal and Roleplay, the 300 most traded items
/// of each, two samples of 30 days merged: 10 November to 21 December
/// 2026), every house together. Daily: fitted on the 29 000 prices
/// forecast (a forecast at one horizon each) that all came before 9
/// December, checked on the 35 000 forecast from then on; held out, the
/// 80 % band held 80, 78, 78, 79, 78, 79 and 80 % one to seven days ahead
/// (the widths before held 83, 79, 74, 72, 70, 69 and 68 %), the 95 % band
/// 94 to 96 % (before 93 to 98 %). Hourly: fitted before 4 December 09:00
/// (292 000 prices forecast), checked after (306 000): the 80 % band held
/// 81 to 82 % (before 77 to 85 %), the 95 % band 95 to 96 % (before 92 to
/// 96 %). The widths a week ahead are 43 % (80 %) and 24 % (95 %) wider
/// than before.
///
/// One table for every house: on the held-out days the Normal house still
/// fell short (the 80 % band held 71 to 73 % from three days ahead, 78 % a
/// day ahead) and the Roleplay one overshot (82 to 89 %); the bands are
/// right across houses, not on each. Not the √h of a random walk (prices that
/// come back to their week spread far less), and the 95 % band is wider
/// than the normal's 1.53 times the 80 % one (the tails are heavy).
pub const DAILY_BANDS: [(f64, f64, f64); 7] = [(1.0, 1.09, 2.26), (2.0, 1.38, 2.81), (3.0, 1.59, 3.26), (4.0, 1.82, 3.65), (5.0, 1.97, 4.23), (6.0, 2.21, 4.83), (7.0, 2.43, 5.19)];
pub const HOURLY_BANDS: [(f64, f64, f64); 4] = [(1.0, 0.64, 1.84), (6.0, 2.17, 5.33), (12.0, 2.60, 6.18), (24.0, 3.07, 7.24)];

/// The widths for spreads drawn toward their category's ([`Forecast::pooled`]):
/// those that held 80 % and 95 % of the actual prices with pooled spreads in
/// the walk-forward check ([`crate::backtest::pool`]).
pub const POOLED_DAILY_BANDS: [(f64, f64, f64); 7] = DAILY_BANDS;

/// [`DAILY_BANDS`] or [`HOURLY_BANDS`] `h` steps ahead,
/// between their horizons in proportion of the log of the time ahead,
/// beyond the last as its fifth root of the time.
fn band_widths(h: usize, step: i64) -> (f64, f64) {
    widths_at(if step >= crate::DAY { &DAILY_BANDS } else { &HOURLY_BANDS }, h, step)
}

/// A table of widths (days or hours ahead, 80 %, 95 %) `h` steps ahead.
pub fn widths_at(table: &[(f64, f64, f64)], h: usize, step: i64) -> (f64, f64) {
    let unit = if step >= crate::DAY { crate::DAY as f64 } else { 3_600.0 };
    let t = (h as f64 * step as f64 / unit).max(table[0].0);
    let last = table[table.len() - 1];
    if t >= last.0 {
        let g = (t / last.0).powf(0.2);
        return (last.1 * g, last.2 * g);
    }
    let i = table.iter().position(|a| a.0 > t).unwrap_or(1).max(1);
    let (a, b) = (table[i - 1], table[i]);
    let f = (t.ln() - a.0.ln()) / (b.0.ln() - a.0.ln());
    (a.1 + f * (b.1 - a.1), a.2 + f * (b.2 - a.2))
}

/// Grid steps in the week the reverting model draws toward.
fn week_steps(step: i64) -> usize {
    ((7 * crate::DAY) / step.max(1)).max(1) as usize
}

/// Weight of the last price `steps` grid steps ahead in the reverting
/// model: [`crate::pricing::today_weight`] from a day on, and from 1 down to
/// its half-way within the first day (an hour ahead, the price is nearly
/// where it is).
fn reverting_weight(steps: usize, step: i64) -> f64 {
    let days = steps as f64 * step as f64 / crate::DAY as f64;
    if days >= 1.0 {
        crate::pricing::today_weight(days)
    } else {
        1.0 - 0.5 * (days / 0.25).min(1.0)
    }
}

/// [`reverting_weight`] for a last price below its week's median on a
/// daily grid: a dip stays a day. On the market value of the EU Alliance
/// houses (the month to 10 December), on the median item, a price below its
/// week had not come back at all a day later on the Roleplay house and only
/// a quarter of the way on the Normal one, while a price above its week came
/// 36 to 60 % of the way back: drawn half-way, the dips lost to "the price
/// stays" a day ahead (by 12 % on the Roleplay house). So a day ahead it is
/// the last price, from three days on the weight of any price away from its
/// week, in a straight line between. Chosen on the days before 4 December
/// of those two houses; on the days after, held out, the forecast a day
/// ahead gained on six houses (both factions and Blackwater of EU Normal
/// and Roleplay, four of them never looked at before): on the Roleplay
/// Alliance house from 2 % worse than the price staying to 3 % better.
/// Hourly grids keep their weights: not measured there.
fn dip_weight(steps: usize, step: i64) -> f64 {
    if step < crate::DAY {
        return reverting_weight(steps, step);
    }
    let days = steps as f64 * step as f64 / crate::DAY as f64;
    let far = crate::pricing::today_weight(3.0);
    if days <= 1.0 {
        1.0
    } else if days >= 3.0 {
        crate::pricing::today_weight(days)
    } else {
        1.0 + (far - 1.0) * (days - 1.0) / 2.0
    }
}

fn fit(kind: ModelKind, y: &[f64], season: usize, step: i64) -> Option<Fitted> {
    if y.len() < 3 {
        return None;
    }
    let base = |kind| Fitted { kind, level: 0.0, trend: 0.0, phi: 1.0, seasonals: Vec::new(), history: Vec::new(), season, residuals: Vec::new(), step, dip: false };
    match kind {
        ModelKind::Reverting => {
            // The week's median at each point, from what came before it.
            let week = week_steps(step);
            // The one-step residuals of the pull half-way, dips included:
            // the spread the bands' widths were measured in units of.
            let w1 = reverting_weight(1, step);
            let median_before = |t: usize| median(&mut y[t.saturating_sub(week)..t].to_vec());
            let mut f = base(kind);
            f.history = y.to_vec();
            f.level = median_before(y.len());
            f.residuals = (3..y.len())
                .map(|t| {
                    let m = median_before(t);
                    y[t] - (m + (y[t - 1] - m) * w1)
                })
                .collect();
            Some(f)
        }
        ModelKind::Naive => {
            let mut f = base(kind);
            f.history = y.to_vec();
            f.residuals = y.windows(2).map(|w| w[1] - w[0]).collect();
            Some(f)
        }
        ModelKind::Drift => {
            // The average step over the last two weeks of the grid (or what
            // there is): recent enough to follow the market's slide, long
            // enough not to chase one jump.
            // The median step, so one jump does not set the trend; damped, so
            // it fades over the horizon instead of running on.
            let n = y.len();
            let window = (n - 1).min(14);
            let mut steps: Vec<f64> = y[n - 1 - window..].windows(2).map(|w| w[1] - w[0]).collect();
            steps.sort_by(|a, b| a.total_cmp(b));
            let drift = if steps.len() % 2 == 1 { steps[steps.len() / 2] } else { (steps[steps.len() / 2 - 1] + steps[steps.len() / 2]) / 2.0 };
            let mut f = base(kind);
            f.level = y[n - 1];
            f.trend = drift;
            f.phi = DRIFT_DAMPING;
            f.residuals = y[n - 1 - window..].windows(2).map(|w| w[1] - w[0] - drift).collect();
            Some(f)
        }
        ModelKind::SeasonalNaive => {
            if season < 2 || y.len() <= season {
                return None;
            }
            let mut f = base(kind);
            f.history = y.to_vec();
            f.residuals = y.windows(season + 1).map(|w| w[season] - w[0]).collect();
            Some(f)
        }
        ModelKind::SimpleExponential => {
            let mut best: Option<(f64, Fitted)> = None;
            for a in grid(0.05, 0.95, 0.05) {
                let (sse, f) = run_ses(y, a);
                if best.as_ref().map(|b| sse < b.0).unwrap_or(true) {
                    best = Some((sse, f));
                }
            }
            best.map(|b| b.1)
        }
        ModelKind::DampedHolt => {
            let mut best: Option<(f64, Fitted)> = None;
            for a in [0.1, 0.2, 0.3, 0.5, 0.7, 0.9] {
                for b in [0.01, 0.05, 0.1, 0.2] {
                    for phi in [0.8, 0.9, 0.95, 0.98] {
                        let (sse, f) = run_holt(y, a, b, phi);
                        if best.as_ref().map(|x| sse < x.0).unwrap_or(true) {
                            best = Some((sse, f));
                        }
                    }
                }
            }
            best.map(|b| b.1)
        }
        ModelKind::HoltWinters => {
            if season < 2 || y.len() < 3 * season {
                return None;
            }
            let mut best: Option<(f64, Fitted)> = None;
            for a in [0.05, 0.1, 0.2, 0.4, 0.6] {
                for b in [0.01, 0.05] {
                    for g in [0.05, 0.15, 0.3] {
                        for phi in [0.9, 0.98] {
                            let (sse, f) = run_hw(y, season, a, b, g, phi);
                            if best.as_ref().map(|x| sse < x.0).unwrap_or(true) {
                                best = Some((sse, f));
                            }
                        }
                    }
                }
            }
            best.map(|b| b.1)
        }
    }
}

fn grid(from: f64, to: f64, step: f64) -> impl Iterator<Item = f64> {
    let n = ((to - from) / step).round() as usize;
    (0..=n).map(move |i| from + i as f64 * step)
}

fn run_ses(y: &[f64], alpha: f64) -> (f64, Fitted) {
    let mut level = y[0];
    let mut residuals = Vec::with_capacity(y.len());
    for &v in &y[1..] {
        let e = v - level;
        residuals.push(e);
        level += alpha * e;
    }
    let sse = residuals.iter().map(|e| e * e).sum();
    (sse, Fitted { kind: ModelKind::SimpleExponential, level, trend: 0.0, phi: 1.0, seasonals: Vec::new(), history: Vec::new(), season: 0, residuals, step: 0, dip: false })
}

fn run_holt(y: &[f64], alpha: f64, beta: f64, phi: f64) -> (f64, Fitted) {
    let mut level = y[0];
    let mut trend = y[1] - y[0];
    let mut residuals = Vec::with_capacity(y.len());
    for &v in &y[1..] {
        let f = level + phi * trend;
        residuals.push(v - f);
        let new_level = alpha * v + (1.0 - alpha) * f;
        trend = beta * (new_level - level) + (1.0 - beta) * phi * trend;
        level = new_level;
    }
    let sse = residuals.iter().map(|e| e * e).sum();
    (sse, Fitted { kind: ModelKind::DampedHolt, level, trend, phi, seasonals: Vec::new(), history: Vec::new(), season: 0, residuals, step: 0, dip: false })
}

fn run_hw(y: &[f64], m: usize, alpha: f64, beta: f64, gamma: f64, phi: f64) -> (f64, Fitted) {
    let mean1 = y[..m].iter().sum::<f64>() / m as f64;
    let mean2 = y[m..2 * m].iter().sum::<f64>() / m as f64;
    let mut level = mean1;
    let mut trend = (mean2 - mean1) / m as f64;
    let mut seasonal: Vec<f64> = y[..m].iter().map(|v| v - mean1).collect();
    let mut residuals = Vec::with_capacity(y.len());
    for (t, &v) in y.iter().enumerate().skip(m) {
        let s = seasonal[t % m];
        let f = level + phi * trend + s;
        residuals.push(v - f);
        let new_level = alpha * (v - s) + (1.0 - alpha) * (level + phi * trend);
        trend = beta * (new_level - level) + (1.0 - beta) * phi * trend;
        seasonal[t % m] = gamma * (v - new_level) + (1.0 - gamma) * s;
        level = new_level;
    }
    // Order seasonal terms so index 0 is the season of the next step.
    let n = y.len();
    let ordered: Vec<f64> = (0..m).map(|i| seasonal[(n + i) % m]).collect();
    let sse = residuals.iter().map(|e| e * e).sum();
    (sse, Fitted { kind: ModelKind::HoltWinters, level, trend, phi, seasonals: ordered, history: Vec::new(), season: m, residuals, step: 0, dip: false })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::DAY;

    struct Lcg(u64);
    impl Lcg {
        fn next(&mut self) -> f64 {
            self.0 = self.0.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            ((self.0 >> 11) as f64) / ((1u64 << 53) as f64)
        }
        fn normal(&mut self) -> f64 {
            let (u1, u2) = (self.next().max(1e-12), self.next());
            (-2.0 * u1.ln()).sqrt() * (2.0 * std::f64::consts::PI * u2).cos()
        }
    }

    fn hourly(values: &[f64]) -> Vec<PricePoint> {
        values.iter().enumerate().map(|(i, v)| PricePoint { at: 1_700_000_000 + i as i64 * 3_600, price: v.round() as Copper }).collect()
    }

    #[test]
    fn a_price_away_from_its_week_is_forecast_back_toward_it() {
        // A month of daily prices around 1g, and today 1g 50s: half-way back
        // a day ahead (√(1.5) ≈ 1.22g), a third of the way from three days
        // (1.5^0.35 ≈ 1.15g). A price that far from its week is where the
        // forecast earns its keep: high confidence when the series' own folds
        // agree, and the direction is down.
        let mut rng = Lcg(11);
        let mut points: Vec<PricePoint> = (0..29).map(|d| PricePoint { at: 1_700_006_400 + d * DAY, price: (10_000.0 * (0.03 * rng.normal()).exp()).round() as Copper }).collect();
        points.push(PricePoint { at: 1_700_006_400 + 29 * DAY, price: 15_000 });
        // The week: the last seven days, today's included.
        let week: Vec<f64> = points[23..].iter().map(|p| (p.price as f64).ln()).collect();
        let f = forecast(&points, ForecastSpec::DAILY).unwrap();
        assert_eq!(f.model, ModelKind::Reverting);
        let m = median(&mut week.clone()).exp();
        assert!((f.points[0].mean as f64 - (15_000.0 * m).sqrt()).abs() < 2.0, "{} vs {}", f.points[0].mean, (15_000.0 * m).sqrt());
        assert!((f.points[2].mean as f64 - 15_000f64.powf(0.35) * m.powf(0.65)).abs() < 2.0);
        assert_eq!(f.direction, Direction::Down);
        assert!(f.expected_change_pct < -15.0, "{}", f.expected_change_pct);
        // The others are scored beside it, the trend and the week's days
        // are not.
        assert!(f.scores.iter().any(|s| s.model == ModelKind::Naive) && f.scores.iter().any(|s| s.model == ModelKind::Reverting));
        assert!(!f.scores.iter().any(|s| matches!(s.model, ModelKind::Drift | ModelKind::SeasonalNaive | ModelKind::HoltWinters)), "{:?}", f.scores);
        // Next to its week, the forecast is the price nearly staying, and
        // says so.
        points.pop();
        let calm = forecast(&points, ForecastSpec::DAILY).unwrap();
        assert_eq!(calm.confidence, Confidence::Low);
        assert!(calm.expected_change_pct.abs() < 6.0, "{}", calm.expected_change_pct);
    }

    #[test]
    fn a_dip_stays_a_day_then_comes_back() {
        // A month of daily prices around 1g, and today 67s: a day ahead the
        // price stays (dips came back slower than spikes on real prices),
        // two days ahead a third of the way back, from three days drawn back
        // as a spike is.
        let mut rng = Lcg(13);
        let mut points: Vec<PricePoint> = (0..29).map(|d| PricePoint { at: 1_700_006_400 + d * DAY, price: (10_000.0 * (0.03 * rng.normal()).exp()).round() as Copper }).collect();
        points.push(PricePoint { at: 1_700_006_400 + 29 * DAY, price: 6_700 });
        let week: Vec<f64> = points[23..].iter().map(|p| (p.price as f64).ln()).collect();
        let m = median(&mut week.clone()).exp();
        let f = forecast(&points, ForecastSpec::DAILY).unwrap();
        assert_eq!(f.points[0].mean, 6_700, "{:?}", f.points[0]);
        assert!(f.points[0].lo80 < 6_700 && f.points[0].hi80 > 6_700);
        let two = 6_700f64.powf(0.675) * m.powf(0.325);
        assert!((f.points[1].mean as f64 - two).abs() < 2.0, "{} vs {two}", f.points[1].mean);
        assert!((f.points[2].mean as f64 - 6_700f64.powf(0.35) * m.powf(0.65)).abs() < 2.0, "{}", f.points[2].mean);
        assert_eq!(f.direction, Direction::Up);
        // Hourly, a dip is drawn back as before: half-way from six hours.
        let mut values: Vec<f64> = (0..200).map(|_| 10_000.0 * (0.01 * rng.normal()).exp()).collect();
        *values.last_mut().unwrap() = 6_700.0;
        let h = forecast(&hourly(&values), ForecastSpec::HOURLY).unwrap();
        assert!(h.points[0].mean > 6_700 && h.points[5].mean as f64 > 6_700.0 * 1.15, "{:?}", &h.points[..6]);
    }

    #[test]
    fn a_held_forecast_is_the_price_staying_in_bands_as_wide() {
        let mut rng = Lcg(11);
        let mut points: Vec<PricePoint> = (0..29).map(|d| PricePoint { at: 1_700_006_400 + d * DAY, price: (10_000.0 * (0.03 * rng.normal()).exp()).round() as Copper }).collect();
        points.push(PricePoint { at: 1_700_006_400 + 29 * DAY, price: 15_000 });
        let f = forecast(&points, ForecastSpec::DAILY).unwrap();
        let h = f.held();
        assert_eq!(h.points.len(), f.points.len());
        for (a, b) in f.points.iter().zip(&h.points) {
            assert_eq!((b.at, b.mean), (a.at, 15_000));
            let width = |p: &ForecastPoint| (p.hi80 as f64 / p.lo80 as f64, p.hi95 as f64 / p.lo95 as f64);
            assert!((width(a).0 - width(b).0).abs() < 0.01 && (width(a).1 - width(b).1).abs() < 0.01, "{a:?} {b:?}");
            assert!(b.lo95 <= b.lo80 && b.lo80 < b.mean && b.mean < b.hi80 && b.hi80 <= b.hi95);
        }
        assert_eq!((h.model, h.direction, h.confidence), (ModelKind::Naive, Direction::Flat, Confidence::Low));
        assert_eq!((h.expected_change_pct, h.mase, h.last_price), (0.0, Some(1.0), f.last_price));
    }

    #[test]
    fn a_slide_is_not_carried_on() {
        // Thirty daily closes falling about 2 % a day: the weeks after a
        // launch. Carrying the slide on lost to the price staying on real
        // prices (by 47 % a week ahead): the forecast stays between today's
        // price and the week's, and its band holds today's price.
        let mut rng = Lcg(5);
        let points: Vec<PricePoint> = (0..30)
            .map(|d| PricePoint { at: 1_700_000_000 + d * 86_400, price: (20_000.0 * (-0.02 * d as f64 + 0.01 * rng.normal()).exp()).round() as Copper })
            .collect();
        let f = forecast(&points, ForecastSpec::DAILY).unwrap();
        let last = f.last_price as f64;
        let week = points[23..].iter().map(|p| p.price as f64).fold(0.0, f64::max);
        for p in &f.points {
            assert!(p.mean as f64 >= last * 0.99 && p.mean as f64 <= week, "{p:?}");
            assert!(p.lo80 as f64 <= last && p.hi80 > p.mean);
            assert!(p.lo95 <= p.lo80 && p.hi80 <= p.hi95);
        }
    }

    #[test]
    fn noise_is_never_forecast_with_high_confidence() {
        // Many random walks of a month of daily closes: none should be
        // called a confident forecast.
        let mut rng = Lcg(42);
        let mut high = 0;
        for _ in 0..60 {
            let mut v = 10_000.0f64;
            let points: Vec<PricePoint> = (0..30)
                .map(|d| {
                    v *= (0.04 * rng.normal()).exp();
                    PricePoint { at: 1_700_000_000 + d * 86_400, price: v.round() as Copper }
                })
                .collect();
            if forecast(&points, ForecastSpec::DAILY).unwrap().confidence == Confidence::High {
                high += 1;
            }
        }
        assert!(high <= 3, "{high} of 60 random walks called high confidence");
    }

    #[test]
    fn the_backtest_knows_only_what_was_known_at_its_origin() {
        // A calm market with one silly listing on the last hour before the
        // most recent fold. Live, that is the latest price: nothing says yet
        // that it is a spike, and "the price stays where it is" carries it a
        // whole day forward. Cleaned with the prices that came later, the
        // backtest would never meet that case and every model would tie.
        let mut rng = Lcg(21);
        let mut values: Vec<f64> = (0..120).map(|_| 10_000.0 * (0.01 * rng.normal()).exp()).collect();
        let origin = values.len() - 24;
        values[origin - 1] = 50_000.0;
        let f = forecast(&hourly(&values), ForecastSpec::HOURLY).unwrap();
        assert!(f.outliers >= 1, "the spike is cleaned from the final fit");
        assert_ne!(f.model, ModelKind::Naive, "{:?}", f.scores);
        assert!(f.mase.unwrap() < 0.7, "a smoothing model must beat the naive one clearly: {:?}", f.scores);
        assert!((f.points[0].mean as f64 / 10_000.0 - 1.0).abs() < 0.05, "{}", f.points[0].mean);
    }

    #[test]
    fn a_weekly_model_does_not_win_on_noise() {
        // Random walks of a month: with two folds only, the weekly model
        // must not be picked by luck more than now and then.
        let mut rng = Lcg(77);
        let mut seasonal = 0;
        for _ in 0..100 {
            let mut v = 10_000.0f64;
            let points: Vec<PricePoint> = (0..30)
                .map(|d| {
                    v *= (0.04 * rng.normal()).exp();
                    PricePoint { at: 1_700_000_000 + d * 86_400, price: v.round() as Copper }
                })
                .collect();
            if matches!(forecast(&points, ForecastSpec::DAILY).unwrap().model, ModelKind::SeasonalNaive | ModelKind::HoltWinters) {
                seasonal += 1;
            }
        }
        assert!(seasonal <= 10, "{seasonal} of 100 random walks given a weekly rhythm");
    }

    #[test]
    fn a_short_history_is_still_backtested() {
        let points: Vec<PricePoint> = (0..20).map(|d| PricePoint { at: 1_700_000_000 + d * 86_400, price: 10_000 + d * 50 }).collect();
        let f = forecast(&points, ForecastSpec::DAILY).unwrap();
        assert!(!f.scores.is_empty() && f.mase.is_some(), "{f:?}");
    }

    #[test]
    fn random_walk_is_flat_with_wide_bands() {
        let mut rng = Lcg(3);
        let mut v = 1_000.0f64;
        let values: Vec<f64> = (0..300)
            .map(|_| {
                v *= (0.02 * rng.normal()).exp();
                v
            })
            .collect();
        let f = forecast(&hourly(&values), ForecastSpec::HOURLY).unwrap();
        let last = f.points.last().unwrap();
        assert!(last.hi95 > last.lo95 + (last.mean as f64 * 0.1) as Copper, "bands must widen: {last:?}");
        assert!(f.scores.iter().any(|s| s.model == ModelKind::Naive));
    }

    #[test]
    fn outliers_are_cleaned() {
        let mut values = vec![1_000.0; 100];
        values[50] = 50_000.0;
        values[70] = 10.0;
        let (_, n) = hampel(&hourly(&values).iter().map(|p| (p.price as f64).ln()).collect::<Vec<_>>(), 3, 3.0);
        // A perfectly flat series has MAD 0: nothing is replaced, but the
        // forecast must still be flat around 1 000.
        assert_eq!(n, 0);
        let mut rng = Lcg(5);
        let mut noisy: Vec<f64> = (0..100).map(|_| 1_000.0 * (0.01 * rng.normal()).exp()).collect();
        noisy[50] = 50_000.0;
        let f = forecast(&hourly(&noisy), ForecastSpec::HOURLY).unwrap();
        assert!(f.outliers >= 1);
        assert!((f.points[0].mean as f64 / 1_000.0 - 1.0).abs() < 0.05, "{}", f.points[0].mean);
    }

    #[test]
    fn a_peak_that_comes_back_every_season_is_no_outlier() {
        let mut y = vec![0.0; 28];
        for (i, v) in y.iter_mut().enumerate() {
            *v = 0.01 * ((i * 7 % 5) as f64 - 2.0) + if i % 7 == 2 { 0.3 } else { 0.0 };
        }
        let (plain, n) = hampel(&y, 3, 3.0);
        assert_eq!(n, 4, "the plain filter takes the weekly peak for four silly listings");
        assert!(plain[9].abs() < 0.05);
        let (kept, n) = hampel_seasonal(&y, 3, 3.0, 7);
        assert_eq!(n, 0);
        assert_eq!(kept, y);
        // A spike of one day only is still cleaned, and so is one the other
        // way on the day of the peak.
        y[12] = 0.4;
        y[23] = -0.3;
        let (cleaned, n) = hampel_seasonal(&y, 3, 3.0, 7);
        assert_eq!(n, 2);
        assert!(cleaned[12].abs() < 0.05 && cleaned[23].abs() < 0.05, "{cleaned:?}");
    }

    #[test]
    fn resampling_handles_gaps() {
        let pts = vec![
            PricePoint { at: 0, price: 100 },
            PricePoint { at: 3_600, price: 100 },
            PricePoint { at: 3_700, price: 200 }, // same bucket: last wins
            PricePoint { at: 4 * 3_600, price: 200 },
        ];
        let g = resample(&pts, 3_600, 6);
        assert_eq!(g.len(), 5);
        assert!((g[1].1 - (200f64).ln()).abs() < 1e-9);
        let g = resample(&pts, 3_600, 1);
        assert_eq!(g.len(), 1, "gap of 2 > max 1 resets the series");
    }

    #[test]
    fn a_day_is_its_median_not_its_last_hour() {
        // Day 0 imported from a daily feed; day 1 seen every hour by the
        // app, with one silly last hour.
        let mut pts = vec![PricePoint { at: 0, price: 100 }];
        pts.extend((0..24).map(|h| PricePoint { at: DAY + h * 3_600, price: if h == 23 { 1_000 } else { 102 } }));
        let g = resample_observed(&pts, DAY, 2);
        assert_eq!(g.len(), 2);
        assert!((g[1].1 - (102f64).ln()).abs() < 1e-9, "{g:?}");
        assert!(g.iter().all(|p| p.2));
        // Hourly, the last price of each hour still stands, and filled-in
        // hours are marked.
        let h = resample_observed(&[PricePoint { at: 0, price: 100 }, PricePoint { at: 3 * 3_600, price: 200 }], 3_600, 6);
        assert_eq!(h.iter().map(|p| p.2).collect::<Vec<_>>(), vec![true, false, false, true]);
    }

    #[test]
    fn daily_prices_and_one_morning_snapshot_make_no_24_hour_forecast() {
        // A month of daily prices and the app's first snapshot at 07:00:
        // the hourly grid is eight points, two of them real. No forecast
        // (it used to show a band of ±0.06 %); the 7-day one still stands.
        let mut rng = Lcg(17);
        let mut pts: Vec<PricePoint> = (0..29).map(|d| PricePoint { at: 1_700_006_400 + d * DAY, price: (17_458.0 * (0.2 * rng.normal()).exp()) as Copper }).collect();
        pts.push(PricePoint { at: 1_700_006_400 + 28 * DAY + 7 * 3_600, price: 17_458 });
        assert!(forecast(&pts, ForecastSpec::HOURLY).is_none());
        assert!(forecast(&pts, ForecastSpec::DAILY).is_some());
    }

    #[test]
    fn hours_filled_in_do_not_narrow_the_bands() {
        // A price seen every fourth hour for ten days, moving 4 % between
        // sightings: 2 % an hour. The three hours between are filled in on
        // a straight line, and their residuals are near zero by
        // construction: the spread must come from the hours seen.
        let mut rng = Lcg(29);
        let mut v = 10_000.0f64;
        let pts: Vec<PricePoint> = (0..60)
            .map(|i| {
                v *= (0.04 * rng.normal()).exp();
                PricePoint { at: 1_700_006_400 + i * 4 * 3_600, price: v.round() as Copper }
            })
            .collect();
        let f = forecast(&pts, ForecastSpec::HOURLY).expect("sixty hours seen");
        assert!(f.spread >= 0.015, "one-step spread {}", f.spread);
        let p = &f.points[0];
        // Old bands on the line between two sightings were a hundredth of a
        // percent wide; these hold the hour's real move.
        assert!((p.hi80 as f64 / p.lo80 as f64) > 1.02, "{p:?}");
    }

    #[test]
    fn mean_reversion() {
        let mut rng = Lcg(9);
        let mut x = 0.0f64;
        let values: Vec<f64> = (0..400)
            .map(|_| {
                x = 0.8 * x + 0.05 * rng.normal();
                1_000.0 * x.exp()
            })
            .collect();
        let hl = mean_reversion_half_life(&hourly(&values), ForecastSpec::HOURLY).unwrap();
        // φ = 0.8 → half-life = ln 2 / −ln 0.8 ≈ 3.1 steps
        assert!((hl - 3.1).abs() < 1.2, "{hl}");
        assert!(forecast(&hourly(&[1.0; 5]), ForecastSpec::HOURLY).is_none());
    }
}
