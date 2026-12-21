//! The widths of the forecast's bands ([`crate::forecast::DAILY_BANDS`],
//! [`crate::forecast::HOURLY_BANDS`]) fitted on real prices and checked on
//! prices held out.
//!
//! The cells are the walk-forward test's ([`super::pool::spread_cells`]):
//! at every origin each item's forecast from the prices before it, its
//! one-step spread `s` and its error `e = ln(actual) − ln(forecast)` at
//! each horizon. The widths are the quantiles 0.80 and 0.95 of `|e| / s`:
//! the half-widths, in one-step spreads, that held 80 % and 95 % of the
//! prices.
//!
//! **Held out in time**: the widths are fitted on the forecasts whose
//! prices all came before `split` (origin plus horizon), every house
//! together, and scored on the forecasts made from `split` on, never seen
//! by the fit; beside them, the widths in use scored on the same forecasts.
//! The table is kept monotone in the horizon (a width never narrower than
//! the one before it), as the table's interpolation assumes.

use serde::{Deserialize, Serialize};

use super::pool::{interval_score, SpreadCell};
use super::quantile;
use crate::forecast::widths_at;

/// A house's share of the held-out forecasts at one horizon.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct HouseCover {
    pub house: String,
    pub cells: usize,
    /// Inside the 80 % and 95 % bands, with the widths in use and with the
    /// fitted ones.
    pub before80: f64,
    pub before95: f64,
    pub after80: f64,
    pub after95: f64,
}

/// One horizon.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct BandRow {
    /// Steps ahead (days or hours).
    pub h: usize,
    pub fit_cells: usize,
    pub test_cells: usize,
    /// The widths in use and the widths fitted (monotone in `h`), in
    /// one-step spreads.
    pub old80: f64,
    pub old95: f64,
    pub fit80: f64,
    pub fit95: f64,
    /// Held out, every house together: inside the bands with the widths in
    /// use and with the fitted ones; the mean interval scores of the 80 %
    /// band (lower is better).
    pub before80: f64,
    pub before95: f64,
    pub after80: f64,
    pub after95: f64,
    pub score_before: f64,
    pub score_after: f64,
    pub houses: Vec<HouseCover>,
}

/// The fit and its check.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct BandsCheck {
    /// The grid's step (seconds) and the first origin held out (grid
    /// periods since the epoch).
    pub step: i64,
    pub split: i64,
    pub rows: Vec<BandRow>,
}

impl BandsCheck {
    /// The fitted table: (days or hours ahead, 80 %, 95 %), rounded to two
    /// decimals as the tables are written.
    pub fn table(&self) -> Vec<(f64, f64, f64)> {
        let r2 = |x: f64| (x * 100.0).round() / 100.0;
        self.rows.iter().map(|r| (r.h as f64, r2(r.fit80), r2(r.fit95))).collect()
    }
}

fn share(cells: &[&SpreadCell], k: f64) -> f64 {
    if cells.is_empty() {
        return 0.0;
    }
    cells.iter().filter(|c| c.err.abs() <= k * c.own).count() as f64 / cells.len() as f64
}

/// Fits the widths on the cells before `split` and checks them after it,
/// against `table` (the widths in use); `houses` names the cells' houses.
pub fn check(cells: &[SpreadCell], houses: &[String], step: i64, split: i64, table: &[(f64, f64, f64)]) -> BandsCheck {
    let mut hs: Vec<usize> = cells.iter().map(|c| c.h).collect();
    hs.sort_unstable();
    hs.dedup();
    let mut rows = Vec::new();
    let (mut floor80, mut floor95) = (0.0f64, 0.0f64);
    for h in hs {
        let at: Vec<&SpreadCell> = cells.iter().filter(|c| c.h == h && c.own > 0.0 && c.err.is_finite()).collect();
        let fit: Vec<&SpreadCell> = at.iter().copied().filter(|c| c.origin + h as i64 <= split).collect();
        let test: Vec<&SpreadCell> = at.iter().copied().filter(|c| c.origin >= split).collect();
        if fit.is_empty() || test.is_empty() {
            continue;
        }
        let mut z: Vec<f64> = fit.iter().map(|c| c.err.abs() / c.own).collect();
        let fit80 = quantile(&mut z.clone(), 0.80).max(floor80);
        let fit95 = quantile(&mut z, 0.95).max(floor95).max(fit80);
        floor80 = fit80;
        floor95 = fit95;
        let (old80, old95) = widths_at(table, h, step);
        let score = |k: f64| test.iter().map(|c| interval_score(c.err, k * c.own, 0.2)).sum::<f64>() / test.len() as f64;
        let per_house = houses
            .iter()
            .enumerate()
            .filter_map(|(i, name)| {
                let mine: Vec<&SpreadCell> = test.iter().copied().filter(|c| c.house == i).collect();
                (!mine.is_empty()).then(|| HouseCover {
                    house: name.clone(),
                    cells: mine.len(),
                    before80: share(&mine, old80),
                    before95: share(&mine, old95),
                    after80: share(&mine, fit80),
                    after95: share(&mine, fit95),
                })
            })
            .collect();
        rows.push(BandRow {
            h,
            fit_cells: fit.len(),
            test_cells: test.len(),
            old80,
            old95,
            fit80,
            fit95,
            before80: share(&test, old80),
            before95: share(&test, old95),
            after80: share(&test, fit80),
            after95: share(&test, fit95),
            score_before: score(old80),
            score_after: score(fit80),
            houses: per_house,
        });
    }
    BandsCheck { step, split, rows }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn cell(house: usize, origin: i64, h: usize, err: f64) -> SpreadCell {
        SpreadCell { house, item: 1, origin, h, err, own: 0.1, pooled: 0.1, points: 30 }
    }

    #[test]
    fn widths_are_fitted_before_the_split_and_scored_after_it() {
        // |e| / s spread evenly from 0 to 4 at h = 1 and 0 to 8 at h = 2,
        // the same on both sides of the split.
        let mut cells = Vec::new();
        for i in 0..1_000 {
            let u = (i as f64 + 0.5) / 1_000.0;
            for (h, k) in [(1usize, 4.0), (2, 8.0)] {
                cells.push(cell(0, 10, h, u * k * 0.1));
                cells.push(cell(1, 30, h, -u * k * 0.1));
            }
        }
        let r = check(&cells, &["a".into(), "b".into()], crate::DAY, 20, &[(1.0, 1.0, 2.0), (2.0, 1.0, 2.0)]);
        assert_eq!(r.rows.len(), 2);
        let one = &r.rows[0];
        assert_eq!((one.fit_cells, one.test_cells), (1_000, 1_000), "the fit before the split, the check after");
        assert!((one.fit80 - 3.2).abs() < 0.01 && (one.fit95 - 3.8).abs() < 0.01, "{one:?}");
        assert!((one.after80 - 0.8).abs() < 0.01 && (one.after95 - 0.95).abs() < 0.01);
        assert!((one.before80 - 0.25).abs() < 0.01, "the widths in use held a quarter");
        assert!(one.score_after < one.score_before);
        assert_eq!(one.houses.iter().map(|h| h.house.as_str()).collect::<Vec<_>>(), vec!["b"], "only the house held out");
        let two = &r.rows[1];
        assert!(two.fit80 >= one.fit80 && two.fit95 >= one.fit95, "monotone in the horizon");
        assert_eq!(r.table(), vec![(1.0, 3.2, 3.8), (2.0, 6.4, 7.6)]);
    }
}
