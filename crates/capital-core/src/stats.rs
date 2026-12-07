//! Price-history statistics: the analytics behind charts, alerts and the
//! "is this a bargain?" reference prices.
//!
//! Inputs are `(timestamp, price)` points in copper; they need not be
//! evenly spaced and may arrive unsorted.

use serde::{Deserialize, Serialize};

use crate::money::Copper;
use crate::{Timestamp, DAY};

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct PricePoint {
    pub at: Timestamp,
    pub price: Copper,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct SeriesStats {
    pub points: usize,
    pub first_at: Timestamp,
    pub last_at: Timestamp,
    pub last: Copper,
    pub min: Copper,
    pub max: Copper,
    pub mean: f64,
    pub median: Copper,
    /// Exponentially weighted moving average with a 3-day half-life.
    pub ema: f64,
    /// Standard deviation of daily log returns (volatility).
    pub volatility: Option<f64>,
    /// Least-squares slope, percent of the mean per day.
    pub trend_pct_per_day: Option<f64>,
    /// How many standard deviations the last price is from the mean.
    pub z_score: Option<f64>,
    pub change_1d: Option<f64>,
    pub change_7d: Option<f64>,
}

/// Computes statistics over the points within `window_secs` before the
/// most recent one. Returns `None` without points.
pub fn analyze(points: &[PricePoint], window_secs: i64) -> Option<SeriesStats> {
    let mut pts: Vec<PricePoint> = points.iter().copied().filter(|p| p.price > 0).collect();
    if pts.is_empty() {
        return None;
    }
    pts.sort_by_key(|p| p.at);
    let last_at = pts.last()?.at;
    pts.retain(|p| p.at >= last_at - window_secs.max(0));
    let n = pts.len();
    let prices: Vec<f64> = pts.iter().map(|p| p.price as f64).collect();
    let mean = prices.iter().sum::<f64>() / n as f64;
    let var = prices.iter().map(|p| (p - mean).powi(2)).sum::<f64>() / n as f64;
    let sd = var.sqrt();
    let mut sorted: Vec<Copper> = pts.iter().map(|p| p.price).collect();
    sorted.sort_unstable();
    let median = sorted[(n - 1) / 2];
    let last = pts[n - 1].price;

    // EMA with a half-life of 3 days, irregular spacing aware.
    let half_life = 3.0 * DAY as f64;
    let mut ema = prices[0];
    for w in pts.windows(2) {
        let dt = (w[1].at - w[0].at).max(0) as f64;
        let alpha = 1.0 - (-(dt / half_life) * std::f64::consts::LN_2).exp();
        ema += alpha * (w[1].price as f64 - ema);
    }

    let daily = daily_closes(&pts);
    let volatility = if daily.len() >= 3 {
        let rets: Vec<f64> = daily.windows(2).map(|w| (w[1] as f64 / w[0] as f64).ln()).collect();
        let m = rets.iter().sum::<f64>() / rets.len() as f64;
        Some((rets.iter().map(|r| (r - m).powi(2)).sum::<f64>() / (rets.len() as f64 - 1.0).max(1.0)).sqrt())
    } else {
        None
    };

    let trend = if n >= 3 && pts[n - 1].at > pts[0].at {
        let xs: Vec<f64> = pts.iter().map(|p| (p.at - pts[0].at) as f64 / DAY as f64).collect();
        let mx = xs.iter().sum::<f64>() / n as f64;
        let cov: f64 = xs.iter().zip(&prices).map(|(x, y)| (x - mx) * (y - mean)).sum();
        let vx: f64 = xs.iter().map(|x| (x - mx).powi(2)).sum();
        (vx > 0.0 && mean > 0.0).then(|| cov / vx / mean * 100.0)
    } else {
        None
    };

    Some(SeriesStats {
        points: n,
        first_at: pts[0].at,
        last_at,
        last,
        min: sorted[0],
        max: sorted[n - 1],
        mean,
        median,
        ema,
        volatility,
        trend_pct_per_day: trend,
        z_score: (sd > 0.0).then(|| (last as f64 - mean) / sd),
        change_1d: change_since(&pts, last_at - DAY),
        change_7d: change_since(&pts, last_at - 7 * DAY),
    })
}

/// Percent change from the last point at or before `since` to the last
/// point overall.
fn change_since(pts: &[PricePoint], since: Timestamp) -> Option<f64> {
    let base = pts.iter().rev().find(|p| p.at <= since)?;
    let last = pts.last()?;
    (base.price > 0).then(|| (last.price as f64 / base.price as f64 - 1.0) * 100.0)
}

/// Last price of each UTC day, in chronological order.
fn daily_closes(pts: &[PricePoint]) -> Vec<Copper> {
    let mut out: Vec<(i64, Copper)> = Vec::new();
    for p in pts {
        let day = p.at.div_euclid(DAY);
        match out.last_mut() {
            Some((d, price)) if *d == day => *price = p.price,
            _ => out.push((day, p.price)),
        }
    }
    out.into_iter().map(|(_, p)| p).collect()
}

/// Reduces a series to at most `max_points` points for sparklines by
/// bucketing in time and keeping each bucket's last point.
pub fn downsample(points: &[PricePoint], max_points: usize) -> Vec<PricePoint> {
    if points.len() <= max_points || max_points < 2 {
        return points.to_vec();
    }
    let mut pts = points.to_vec();
    pts.sort_by_key(|p| p.at);
    let (start, end) = (pts[0].at, pts[pts.len() - 1].at);
    let span = (end - start).max(1) as f64;
    let mut out: Vec<PricePoint> = Vec::with_capacity(max_points);
    let mut current_bucket = usize::MAX;
    for p in pts {
        let b = (((p.at - start) as f64 / span) * (max_points - 1) as f64).round() as usize;
        if b == current_bucket {
            *out.last_mut().expect("bucket started") = p;
        } else {
            out.push(p);
            current_bucket = b;
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn series(prices: &[Copper]) -> Vec<PricePoint> {
        prices.iter().enumerate().map(|(i, p)| PricePoint { at: i as i64 * DAY, price: *p }).collect()
    }

    #[test]
    fn basic_stats() {
        let s = analyze(&series(&[100, 110, 120, 130, 140, 150, 160, 170]), 30 * DAY).unwrap();
        assert_eq!(s.points, 8);
        assert_eq!(s.min, 100);
        assert_eq!(s.max, 170);
        assert_eq!(s.median, 130);
        assert!((s.mean - 135.0).abs() < 1e-9);
        assert!(s.trend_pct_per_day.unwrap() > 7.0);
        assert!((s.change_1d.unwrap() - (170.0 / 160.0 - 1.0) * 100.0).abs() < 1e-9);
        assert!((s.change_7d.unwrap() - 70.0).abs() < 1e-9);
        assert!(s.z_score.unwrap() > 1.0);
        assert!(s.ema > 120.0 && s.ema < 160.0, "EMA lags a rising series: {}", s.ema);
        assert!(s.volatility.is_some());
    }

    #[test]
    fn window_and_empty() {
        assert!(analyze(&[], DAY).is_none());
        let s = analyze(&series(&[1_000, 100, 100]), DAY).unwrap();
        assert_eq!(s.points, 2, "only the last day is in the window");
        assert_eq!(s.max, 100);
    }

    #[test]
    fn downsampling() {
        let pts = series(&(1..=1000).collect::<Vec<_>>());
        let d = downsample(&pts, 50);
        assert!(d.len() <= 50);
        assert_eq!(d.last().unwrap().price, 1000);
        assert_eq!(downsample(&pts[..10], 50).len(), 10);
    }
}
