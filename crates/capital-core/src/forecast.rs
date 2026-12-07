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
//!    MAD), so one silly listing does not bend the model.
//! 4. Fit several classic, well-understood models — naive, naive with
//!    drift (the recent trend carried on), seasonal naive, simple
//!    exponential smoothing, damped-trend Holt, and additive
//!    damped Holt-Winters with the natural season (24 h or 7 days) — with
//!    parameters chosen by grid search on one-step-ahead error.
//! 5. **Select** the model by rolling-origin backtesting on the series'
//!    own recent past, scored with MASE (mean absolute scaled error; < 1
//!    means better than the naive benchmark).
//! 6. Report **prediction intervals** (80 % and 95 %) from the larger of
//!    the backtest errors and the in-sample residual spread, back-transformed
//!    from log space.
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
    /// recent steps. Wins on markets that keep sliding (or climbing), such
    /// as the weeks after a launch.
    Drift,
    SeasonalNaive,
    SimpleExponential,
    DampedHolt,
    HoltWinters,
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
        }
    }
}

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
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct ForecastSpec {
    /// Grid step in seconds (3 600 for hourly, 86 400 for daily).
    pub step_secs: i64,
    /// Forecast horizon in steps.
    pub horizon: usize,
    /// Season length in steps (24 for hourly data, 7 for daily). 0 or 1
    /// disables seasonal models.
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

/// Forecasts a price series. Returns `None` with fewer than 8 usable grid
/// points.
pub fn forecast(points: &[PricePoint], spec: ForecastSpec) -> Option<Forecast> {
    let step = spec.step_secs.max(1);
    let horizon = spec.horizon.max(1);
    let grid = resample(points, step, spec.max_gap);
    if grid.len() < 8 {
        return None;
    }
    let last_at = grid.last()?.0;
    let raw: Vec<f64> = grid.iter().map(|(_, v)| *v).collect();
    let (y, outliers) = hampel(&raw, 3, 3.0);
    let last_price = raw[raw.len() - 1].exp().round() as Copper;

    // Seasonal models only with enough history to be backtested on the same
    // three folds as the others (five weeks of daily closes): scored on
    // fewer folds, they win by luck.
    let season = if spec.season >= 2 && y.len() >= 2 * spec.season + horizon + 2 * horizon.min(y.len() / 4).max(1) { spec.season } else { 0 };
    let mut candidates = vec![ModelKind::Naive, ModelKind::Drift, ModelKind::SimpleExponential, ModelKind::DampedHolt];
    if season > 0 {
        candidates.push(ModelKind::SeasonalNaive);
        if y.len() >= 3 * season {
            candidates.push(ModelKind::HoltWinters);
        }
    }

    // Rolling-origin backtest. Seasonal models need two seasons to train on;
    // the others only a few points, so a short history (a month of daily
    // closes) still compares them instead of falling back untested.
    let folds = 3usize;
    let min_train_of = |m: ModelKind| match m {
        ModelKind::SeasonalNaive | ModelKind::HoltWinters => (2 * season).max(8),
        _ => 8,
    };
    let fold_step = horizon.min(y.len() / 4).max(1);
    // As many folds (up to three) as the history allows: a short one still
    // gets one or two instead of none.
    let can_backtest = y.len() >= 8 + horizon;
    let folds = if can_backtest { ((y.len() - 8 - horizon) / fold_step + 1).min(folds) } else { 0 };
    let mut scores = Vec::new();
    let mut errors_by_model: Vec<(ModelKind, Vec<Vec<f64>>, f64, f64)> = Vec::new(); // (model, per-fold log errors, mase, smape)
    if can_backtest {
        for &model in &candidates {
            let min_train = min_train_of(model);
            let mut mases = Vec::new();
            let mut smapes = Vec::new();
            let mut fold_errors = Vec::new();
            for k in 0..folds {
                let origin = y.len() - horizon - k * fold_step;
                if origin < min_train {
                    continue;
                }
                let train = &y[..origin];
                let actual = &y[origin..origin + horizon];
                let Some(pred) = fit(model, train, season).map(|f| f.forecast(horizon)) else { continue };
                let scale = naive_scale(train, season);
                let errs: Vec<f64> = actual.iter().zip(&pred).map(|(a, p)| a - p).collect();
                let mae = errs.iter().map(|e| e.abs()).sum::<f64>() / errs.len() as f64;
                mases.push(mae / scale);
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
                smapes.push(sm);
                fold_errors.push(errs);
            }
            if !mases.is_empty() {
                let mase = mases.iter().sum::<f64>() / mases.len() as f64;
                let smape = smapes.iter().sum::<f64>() / smapes.len() as f64;
                scores.push(ModelScore { model, mase });
                errors_by_model.push((model, fold_errors, mase, smape));
            }
        }
    }
    // Scores relative to the naive forecast on the same folds: < 1 beats
    // "the price stays where it is", whatever the season of the scale.
    if let Some(naive) = scores.iter().find(|s| s.model == ModelKind::Naive).map(|s| s.mase).filter(|m| *m > 0.0) {
        for s in &mut scores {
            s.mase /= naive;
        }
        for e in &mut errors_by_model {
            e.2 /= naive;
        }
    }
    scores.sort_by(|a, b| a.mase.total_cmp(&b.mase));

    // Pick the best backtested model; prefer simpler models on near-ties
    // (within 2 %), which generalise better.
    let chosen = match scores.first() {
        Some(best) => {
            let tolerance = best.mase * 1.02;
            // A trend is believed only when it beats the flat models.
            let simplicity = |m: ModelKind| match m {
                ModelKind::Naive => 0,
                ModelKind::SeasonalNaive => 1,
                ModelKind::SimpleExponential => 2,
                ModelKind::Drift => 3,
                ModelKind::DampedHolt => 4,
                ModelKind::HoltWinters => 5,
            };
            scores.iter().filter(|s| s.mase <= tolerance).min_by_key(|s| simplicity(s.model)).map(|s| s.model).unwrap_or(best.model)
        }
        None => ModelKind::SimpleExponential,
    };

    let fitted = fit(chosen, &y, season).or_else(|| fit(ModelKind::Naive, &y, 0))?;
    let path = fitted.forecast(horizon);
    let sigma1 = fitted.residual_sd();
    let chosen_errors = errors_by_model.iter().find(|e| e.0 == chosen);

    let mut out_points = Vec::with_capacity(horizon);
    for h in 1..=horizon {
        let mut sd = sigma1 * (h as f64).sqrt();
        if let Some((_, folds_err, _, _)) = chosen_errors {
            let errs: Vec<f64> = folds_err.iter().filter_map(|f| f.get(h - 1).copied()).collect();
            if !errs.is_empty() {
                let rms = (errs.iter().map(|e| e * e).sum::<f64>() / errs.len() as f64).sqrt();
                sd = sd.max(rms);
            }
        }
        let m = path[h - 1];
        let c = |z: f64| (m + z * sd).exp().round() as Copper;
        out_points.push(ForecastPoint {
            at: last_at + h as i64 * step,
            mean: m.exp().round() as Copper,
            lo80: c(-1.281_551_6),
            hi80: c(1.281_551_6),
            lo95: c(-1.959_964),
            hi95: c(1.959_964),
        });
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
    let mase = chosen_errors.map(|e| e.2);
    // Confidence is how clearly the model beat the naive forecast in the
    // backtests: on a random walk nothing does, and it says so.
    // High also needs it to win in every fold, not just on average: the best
    // of several models beats the naive one on average by luck alone.
    let fold_mae = |e: &(ModelKind, Vec<Vec<f64>>, f64, f64)| -> Vec<f64> { e.1.iter().map(|f| f.iter().map(|x| x.abs()).sum::<f64>() / f.len().max(1) as f64).collect() };
    let naive_folds = errors_by_model.iter().find(|e| e.0 == ModelKind::Naive).map(fold_mae);
    let wins_every_fold = match (chosen_errors.map(fold_mae), naive_folds) {
        (Some(c), Some(n)) if c.len() >= 2 && c.len() == n.len() => c.iter().zip(&n).all(|(a, b)| a < b),
        _ => false,
    };
    let confidence = match mase {
        Some(m) if m < 0.8 && wins_every_fold && y.len() >= 3 * horizon => Confidence::High,
        Some(m) if m < 0.95 => Confidence::Medium,
        _ => Confidence::Low,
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
        smape: chosen_errors.map(|e| e.3),
        expected_change_pct,
        direction,
        confidence,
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
    let (y, _) = hampel(&grid.iter().map(|(_, v)| *v).collect::<Vec<_>>(), 3, 3.0);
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
/// observation; gaps up to `max_gap` buckets are linearly interpolated;
/// a longer gap discards everything before it.
pub fn resample(points: &[PricePoint], step: i64, max_gap: usize) -> Vec<(Timestamp, f64)> {
    let mut pts: Vec<PricePoint> = points.iter().copied().filter(|p| p.price > 0).collect();
    if pts.is_empty() {
        return Vec::new();
    }
    pts.sort_by_key(|p| p.at);
    let mut buckets: Vec<(i64, f64)> = Vec::new();
    for p in pts {
        let b = p.at.div_euclid(step);
        let v = (p.price as f64).ln();
        match buckets.last_mut() {
            Some((last, value)) if *last == b => *value = v,
            _ => buckets.push((b, v)),
        }
    }
    let mut out: Vec<(Timestamp, f64)> = Vec::new();
    let mut prev: Option<(i64, f64)> = None;
    for (b, v) in buckets {
        if let Some((pb, pv)) = prev {
            let gap = (b - pb - 1) as usize;
            if gap > max_gap {
                out.clear();
            } else {
                for k in 1..=gap {
                    let t = k as f64 / (gap + 1) as f64;
                    out.push(((pb + k as i64) * step, pv + (v - pv) * t));
                }
            }
        }
        out.push((b * step, v));
        prev = Some((b, v));
    }
    out
}

/// Hampel filter: replaces points further than `t` scaled MADs from the
/// rolling median (window `2k+1`) with that median. Returns the cleaned
/// series and the number of replacements.
pub fn hampel(y: &[f64], k: usize, t: f64) -> (Vec<f64>, usize) {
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
            out[i] = med;
            replaced += 1;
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
                ModelKind::Drift => self.level + damped_sum(self.phi, step) * self.trend,
                ModelKind::DampedHolt => self.level + damped_sum(self.phi, step) * self.trend,
                ModelKind::HoltWinters => {
                    let m = self.season;
                    self.level + damped_sum(self.phi, step) * self.trend + self.seasonals[(step - 1) % m]
                }
            })
            .collect()
    }

    fn residual_sd(&self) -> f64 {
        let r: Vec<f64> = self.residuals.iter().copied().filter(|v| v.is_finite()).collect();
        if r.len() < 2 {
            return 0.05;
        }
        let m = r.iter().sum::<f64>() / r.len() as f64;
        (r.iter().map(|e| (e - m).powi(2)).sum::<f64>() / (r.len() as f64 - 1.0)).sqrt().max(1e-4)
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

fn fit(kind: ModelKind, y: &[f64], season: usize) -> Option<Fitted> {
    if y.len() < 3 {
        return None;
    }
    let base = |kind| Fitted { kind, level: 0.0, trend: 0.0, phi: 1.0, seasonals: Vec::new(), history: Vec::new(), season, residuals: Vec::new() };
    match kind {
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
    (sse, Fitted { kind: ModelKind::SimpleExponential, level, trend: 0.0, phi: 1.0, seasonals: Vec::new(), history: Vec::new(), season: 0, residuals })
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
    (sse, Fitted { kind: ModelKind::DampedHolt, level, trend, phi, seasonals: Vec::new(), history: Vec::new(), season: 0, residuals })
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
    (sse, Fitted { kind: ModelKind::HoltWinters, level, trend, phi, seasonals: ordered, history: Vec::new(), season: m, residuals })
}

#[cfg(test)]
mod tests {
    use super::*;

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
    fn seasonal_series_prefers_seasonal_model() {
        let mut rng = Lcg(7);
        let values: Vec<f64> = (0..24 * 14)
            .map(|t| {
                let daily = (2.0 * std::f64::consts::PI * (t % 24) as f64 / 24.0).sin() * 0.15;
                10_000.0 * (daily + 0.01 * rng.normal()).exp()
            })
            .collect();
        let f = forecast(&hourly(&values), ForecastSpec::HOURLY).unwrap();
        assert!(matches!(f.model, ModelKind::HoltWinters | ModelKind::SeasonalNaive), "{:?} {:?}", f.model, f.scores);
        assert!(f.mase.unwrap() < 0.8, "{:?}", f.scores);
        assert_eq!(f.points.len(), 24);
        // The forecast follows the daily wave: next-day values at the same
        // hour are close to the last day's.
        for (h, p) in f.points.iter().enumerate() {
            let expected = values[values.len() - 24 + h];
            assert!((p.mean as f64 / expected - 1.0).abs() < 0.06, "h={h} {} vs {expected}", p.mean);
            assert!(p.lo95 <= p.lo80 && p.lo80 <= p.mean && p.mean <= p.hi80 && p.hi80 <= p.hi95);
        }
    }

    #[test]
    fn trending_series_detects_direction() {
        let mut rng = Lcg(11);
        let values: Vec<f64> = (0..200).map(|t| 5_000.0 * (0.004 * t as f64 + 0.003 * rng.normal()).exp()).collect();
        let f = forecast(&hourly(&values), ForecastSpec::HOURLY).unwrap();
        assert_eq!(f.direction, Direction::Up, "{f:?}");
        assert!(f.expected_change_pct > 3.0);
        assert!(f.points.last().unwrap().mean > f.last_price);
    }

    #[test]
    fn a_market_sliding_after_launch_is_forecast_to_keep_sliding() {
        // Thirty daily closes falling about 2 % a day, with noise: the weeks
        // after a launch. A flat forecast would say nothing.
        let mut rng = Lcg(5);
        let points: Vec<PricePoint> = (0..30)
            .map(|d| PricePoint { at: 1_700_000_000 + d * 86_400, price: (20_000.0 * (-0.02 * d as f64 + 0.01 * rng.normal()).exp()).round() as Copper })
            .collect();
        let f = forecast(&points, ForecastSpec::DAILY).unwrap();
        assert!(matches!(f.model, ModelKind::Drift | ModelKind::DampedHolt), "{:?} {:?}", f.model, f.scores);
        assert_eq!(f.direction, Direction::Down, "{f:?}");
        assert!(f.expected_change_pct < -5.0, "{}", f.expected_change_pct);
        let drift = f.scores.iter().find(|s| s.model == ModelKind::Drift).unwrap();
        let naive = f.scores.iter().find(|s| s.model == ModelKind::Naive).unwrap();
        assert!(drift.mase < naive.mase, "{:?}", f.scores);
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
