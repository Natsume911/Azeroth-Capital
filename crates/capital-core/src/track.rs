//! What the record of the player's own results can say, and what it
//! cannot, with few cases:
//!
//! * **coverage**: of `n` closed batches, how many fell inside the band
//!   the app gave, beside what is normal for `n` when the bands are honest
//!   (eight in ten: with 30 batches 20 to 27, with 100 73 to 86, 9 times
//!   in 10; [`normal_range`]);
//! * **the alarm** "our ranges are too narrow" ([`narrow_alarm_at`]): at
//!   19 or fewer of 30, 34 or fewer of 50, 72 or fewer of 100, so that it
//!   goes off wrongly at most once in 20 with honest bands;
//! * **the chance of selling**: its Brier score split into reliability,
//!   resolution and uncertainty, with a table of five classes
//!   ([`brier_parts`]);
//! * **profit realised over expected**: the ratio of the sums with an
//!   interval from resampling the batches ([`ratio_interval`]); "in line"
//!   when the interval holds 1 (with 30 batches it is about 0.63 to 1.88
//!   even when the forecasts are right).
//!
//! How much may be said, by closed cases ([`crate::record::RecordLevel`]):
//! under 10 only "still few results: N"; 10 to 29 the counts without a
//! verdict; from 30 the sentences, each beside what is normal.

use serde::{Deserialize, Serialize};

/// The share of cases an honest band holds.
pub const COVER: f64 = 0.8;
/// The highest share of false alarms allowed.
pub const FALSE_ALARM: f64 = 0.05;

/// `P(X ≤ k)` for `X` binomial with `n` trials and chance `p`.
pub fn binom_cdf(n: u32, k: u32, p: f64) -> f64 {
    let p = p.clamp(0.0, 1.0);
    if k >= n {
        return 1.0;
    }
    let ln_fact = |m: u32| (1..=m).map(|i| (i as f64).ln()).sum::<f64>();
    let ln_n = ln_fact(n);
    (0..=k)
        .map(|i| {
            if p == 0.0 {
                return if i == 0 { 1.0 } else { 0.0 };
            }
            if p == 1.0 {
                return if i == n { 1.0 } else { 0.0 };
            }
            (ln_n - ln_fact(i) - ln_fact(n - i) + i as f64 * p.ln() + (n - i) as f64 * (1.0 - p).ln()).exp()
        })
        .sum::<f64>()
        .min(1.0)
}

/// What is normal for `n` cases inside an honest 80 % band: from the 5th
/// to the 95th percentile of the binomial.
pub fn normal_range(n: u32) -> (u32, u32) {
    crate::record::normal_band(n, COVER)
}

/// The count of cases inside at or under which the record says "our ranges
/// are too narrow": the largest `k` with `P(X ≤ k) ≤ 5 %` when the bands
/// are honest. `None` when no count is that rare (very few cases).
pub fn narrow_alarm_at(n: u32) -> Option<u32> {
    (0..=n).take_while(|k| binom_cdf(n, *k, COVER) <= FALSE_ALARM).last()
}

/// One class of a reliability table.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct ReliabilityRow {
    pub low: f64,
    pub high: f64,
    pub cases: u32,
    /// The mean chance said, and how often it came true.
    pub said: f64,
    pub came: f64,
}

/// The Brier score and its parts (Murphy): `brier ≈ reliability −
/// resolution + uncertainty` (exactly so when the chances of a class are
/// equal). Lower reliability is better, higher resolution is better.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct BrierParts {
    pub cases: u32,
    pub brier: f64,
    pub reliability: f64,
    pub resolution: f64,
    pub uncertainty: f64,
    /// The five classes: 0–2, 2–4, 4–6, 6–8, 8–10 in 10.
    pub table: Vec<ReliabilityRow>,
}

/// The Brier score of chances against what happened, with its parts and
/// a table of five classes. `None` without cases.
pub fn brier_parts(cases: &[(f64, bool)]) -> Option<BrierParts> {
    if cases.is_empty() {
        return None;
    }
    let n = cases.len() as f64;
    let y = |b: bool| if b { 1.0 } else { 0.0 };
    let base = cases.iter().filter(|c| c.1).count() as f64 / n;
    let mut table: Vec<ReliabilityRow> = (0..5).map(|k| ReliabilityRow { low: k as f64 * 0.2, high: (k + 1) as f64 * 0.2, ..Default::default() }).collect();
    for (p, hit) in cases {
        let k = ((p.clamp(0.0, 1.0) * 5.0).floor() as usize).min(4);
        table[k].cases += 1;
        table[k].said += p;
        table[k].came += y(*hit);
    }
    let (mut rel, mut res) = (0.0, 0.0);
    for r in table.iter_mut().filter(|r| r.cases > 0) {
        let m = f64::from(r.cases);
        r.said /= m;
        r.came /= m;
        rel += m * (r.said - r.came).powi(2);
        res += m * (r.came - base).powi(2);
    }
    Some(BrierParts {
        cases: cases.len() as u32,
        brier: cases.iter().map(|(p, b)| (p - y(*b)).powi(2)).sum::<f64>() / n,
        reliability: rel / n,
        resolution: res / n,
        uncertainty: base * (1.0 - base),
        table,
    })
}

/// Realised over expected, with its 90 % interval.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Ratio {
    pub ratio: f64,
    pub low: f64,
    pub high: f64,
    pub cases: u32,
}

impl Ratio {
    /// "In line": the interval holds 1.
    pub fn in_line(&self) -> bool {
        self.low <= 1.0 && 1.0 <= self.high
    }
}

/// The ratio of the sums of realised and expected `(expected, realised)`
/// over the cases, with the 5th and 95th percentile of the same ratio over
/// the cases resampled (deterministic). `None` without a positive
/// expected sum.
pub fn ratio_interval(pairs: &[(f64, f64)], resamples: usize) -> Option<Ratio> {
    let exp: f64 = pairs.iter().map(|p| p.0).sum();
    if pairs.is_empty() || exp <= 0.0 {
        return None;
    }
    let real: f64 = pairs.iter().map(|p| p.1).sum();
    let mut seed: u64 = 0x5EED_7AC4;
    let mut next = || {
        seed = seed.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        ((seed >> 33) as usize) % pairs.len()
    };
    let mut v: Vec<f64> = (0..resamples.max(100))
        .filter_map(|_| {
            let (mut e, mut r) = (0.0, 0.0);
            for _ in 0..pairs.len() {
                let p = pairs[next()];
                e += p.0;
                r += p.1;
            }
            (e > 0.0).then_some(r / e)
        })
        .collect();
    let low = crate::calibration::quantile(&mut v, 0.05);
    let high = crate::calibration::quantile(&mut v, 0.95);
    Some(Ratio { ratio: real / exp, low, high, cases: pairs.len() as u32 })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn what_is_normal_and_when_to_raise_the_alarm() {
        assert_eq!(normal_range(30), (20, 27));
        assert_eq!(narrow_alarm_at(30), Some(19));
        assert_eq!(narrow_alarm_at(50), Some(34));
        assert_eq!(narrow_alarm_at(100), Some(72));
        assert_eq!(narrow_alarm_at(20), Some(12));
        assert_eq!(narrow_alarm_at(10), Some(5));
        assert_eq!(narrow_alarm_at(1), None, "no count of one is that rare");
        // A true coverage of 65 % is caught about half the times at 30.
        let caught = binom_cdf(30, 19, 0.65);
        assert!((0.45..0.53).contains(&caught), "{caught}");
    }

    #[test]
    fn brier_and_its_parts() {
        let cases: Vec<(f64, bool)> = (0..100).map(|i| if i < 50 { (0.9, i % 10 != 0) } else { (0.1, i % 10 == 0) }).collect();
        let b = brier_parts(&cases).unwrap();
        assert!((b.brier - 0.09).abs() < 1e-9, "{b:?}");
        assert!(b.reliability.abs() < 1e-12);
        assert!((b.uncertainty - 0.25).abs() < 1e-12);
        assert!((b.brier - (b.reliability - b.resolution + b.uncertainty)).abs() < 1e-9);
        assert_eq!(b.table[4].cases, 50);
        assert!((b.table[4].came - 0.9).abs() < 1e-12);
        assert!(brier_parts(&[]).is_none());
    }

    #[test]
    fn the_ratio_and_its_interval() {
        let pairs: Vec<(f64, f64)> = (0..30).map(|i| (100.0, if i % 3 == 0 { 40.0 } else { 130.0 })).collect();
        let r = ratio_interval(&pairs, 2_000).unwrap();
        assert!((r.ratio - 1.0).abs() < 1e-9);
        assert!(r.low < 1.0 && r.high > 1.0 && r.in_line(), "{r:?}");
        let low: Vec<(f64, f64)> = (0..30).map(|_| (100.0, 50.0)).collect();
        assert!(!ratio_interval(&low, 500).unwrap().in_line());
        assert!(ratio_interval(&[], 100).is_none());
    }
}
