//! A market whose truth is known, to test the chance of selling against:
//! one order book per item, hour by hour. Sellers post (most one copper
//! under the cheapest, some bots cancel and post again cheaper when
//! undercut), buyers come at the hour's rhythm and take the cheapest units
//! they will pay for, auctions last 24 hours. The "player" posts at 19:00
//! every day a tenth of a day's sales one copper under the cheapest and
//! never cancels. What the app knows: a sales-a-day figure off by a random
//! factor per item (the region's average is not the house's). Each day's
//! auctions are predicted before they enter what is known.

#[cfg(test)]
use super::*;

/// The simulator's generator (deterministic).
pub struct Rng(pub u64);

impl Rng {
    pub fn unit(&mut self) -> f64 {
        self.0 = self.0.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        ((self.0 >> 11) as f64) / ((1u64 << 53) as f64)
    }
    pub fn normal(&mut self) -> f64 {
        let (u1, u2) = (self.unit().max(1e-12), self.unit());
        (-2.0 * u1.ln()).sqrt() * (2.0 * std::f64::consts::PI * u2).cos()
    }
    fn poisson(&mut self, lambda: f64) -> u64 {
        if lambda <= 0.0 {
            return 0;
        }
        if lambda > 30.0 {
            return (lambda + lambda.sqrt() * self.normal()).round().max(0.0) as u64;
        }
        let l = (-lambda).exp();
        let (mut k, mut p) = (0u64, 1.0);
        loop {
            p *= self.unit();
            if p <= l {
                return k;
            }
            k += 1;
        }
    }
    fn geometric(&mut self, p: f64) -> u64 {
        ((1.0 - self.unit()).ln() / (1.0 - p).max(1e-9).ln()).floor().max(0.0) as u64 + 1
    }
    fn uniform(&mut self, a: f64, b: f64) -> f64 {
        a + (b - a) * self.unit()
    }
}

/// The hour's share of buyers (mean 1).
const PROFILE: [f64; 24] = [0.5, 0.4, 0.35, 0.3, 0.3, 0.35, 0.45, 0.6, 0.75, 0.85, 0.95, 1.0, 1.05, 1.1, 1.15, 1.2, 1.3, 1.45, 1.6, 1.75, 1.8, 1.7, 1.3, 0.8];

struct Auction {
    price: f64,
    qty: u64,
    owner: i32,
    expires: u32,
    id: u64,
}

/// One of the player's auctions: (day, posted, sold).
pub type Outcome = (u32, u64, u64);

/// Simulates one item for `days` days; the player's auctions and the
/// item's true sales a day.
pub fn item(rng: &mut Rng, days: u32) -> (Vec<Outcome>, f64) {
    let lam = rng.uniform(8f64.ln(), 400f64.ln()).exp();
    let sellers = 2 + (rng.unit() * 14.0) as usize;
    let sup = rng.uniform(0.7, 1.8);
    let undercut = rng.uniform(0.5, 0.97);
    let bots = rng.uniform(0.0, 0.6);
    let stack = [1.0, 5.0, 10.0, 20.0][(rng.unit() * 4.0) as usize % 4];
    let batch = [1.0, 3.0, 8.0][(rng.unit() * 3.0) as usize % 3];
    let floor: Vec<f64> = (0..sellers).map(|_| rng.uniform(0.80, 0.95)).collect();
    let is_bot: Vec<bool> = (0..sellers).map(|_| rng.unit() < bots).collect();
    let mut v = 10_000.0f64;
    let mut book: Vec<Auction> = Vec::new();
    let mut out = Vec::new();
    let mut mine: Option<(u32, u64, u64, u32)> = None; // (posted hour, qty, left, day)
    let mut sold_total = 0u64;
    let mut next_id = 0u64;
    let post_rate = lam * sup / stack / 24.0;
    for hour in 0..days * 24 {
        let (day, hod) = (hour / 24, (hour % 24) as usize);
        if hod == 0 {
            v *= (rng.normal() * 0.03 - 0.05 * (v / 10_000.0).ln()).exp();
        }
        book.retain(|a| a.expires > hour);
        if let Some((posted, qty, left, d)) = mine {
            if hour >= posted + 24 {
                out.push((d, qty, qty - left));
                mine = None;
                book.retain(|a| a.owner != -1);
            }
        }
        // Bots undercut cancel and post again a copper under the cheapest.
        if let Some(mut pmin) = book.iter().map(|a| a.price).reduce(f64::min) {
            for a in book.iter_mut() {
                if a.owner >= 0 && is_bot[a.owner as usize] && a.price > pmin && pmin - 1.0 >= floor[a.owner as usize] * v && rng.unit() < 0.5 {
                    a.price = pmin - 1.0;
                    a.expires = hour + 24;
                    pmin = a.price;
                }
            }
        }
        for _ in 0..rng.poisson(post_rate) {
            let s = (rng.unit() * sellers as f64) as usize % sellers;
            let q = rng.poisson(stack).max(1);
            let pmin = book.iter().map(|a| a.price).reduce(f64::min);
            let p = match pmin {
                Some(m) if rng.unit() < undercut && m - 1.0 >= floor[s] * v => m - 1.0,
                _ => (floor[s] * v).max(v * (rng.normal() * 0.08).exp()),
            };
            next_id += 1;
            book.push(Auction { price: p, qty: q, owner: s as i32, expires: hour + 24, id: next_id });
        }
        if hod == 19 {
            let q = ((0.10 * lam).round() as u64).max(1);
            let pmin = book.iter().map(|a| a.price).reduce(f64::min);
            let p = match pmin {
                Some(m) if m - 1.0 >= 0.85 * v => m - 1.0,
                _ => v,
            };
            next_id += 1;
            book.push(Auction { price: p, qty: q, owner: -1, expires: hour + 24, id: next_id });
            mine = Some((hour, q, q, day));
        }
        let orders = rng.poisson(lam * PROFILE[hod] / 24.0 / batch);
        if orders > 0 {
            book.sort_by(|a, b| a.price.total_cmp(&b.price).then(a.id.cmp(&b.id)));
            for _ in 0..orders {
                let mut want = rng.geometric(1.0 / batch);
                let wtp = v * (0.05 + 0.15 * rng.normal()).exp();
                for a in book.iter_mut() {
                    if want == 0 || a.price > wtp {
                        break;
                    }
                    if a.qty == 0 {
                        continue;
                    }
                    let take = want.min(a.qty);
                    a.qty -= take;
                    want -= take;
                    sold_total += take;
                    if a.owner == -1 {
                        if let Some(m) = mine.as_mut() {
                            m.2 -= take.min(m.2);
                        }
                    }
                }
            }
            book.retain(|a| a.qty > 0);
        }
    }
    (out, sold_total as f64 / days as f64)
}

#[cfg(test)]
#[test]
fn learning_from_own_auctions_finds_the_chance_of_selling() {
    let (runs, items, days, burn) = (2u64, 30, 30u32, 5u32);
    // (day of experience, predicted share sold: curve, poisson, learnt; true share)
    let mut scored: Vec<(u32, usize, f64, f64, f64, f64)> = Vec::new();
    for run in 0..runs {
        let mut rng = Rng(20_261_210 + run * 7_919);
        let sims: Vec<(Vec<Outcome>, f64, f64)> = (0..items)
            .map(|_| {
                let (out, truth) = item(&mut rng, days);
                // The app's sales a day: off by a factor per item.
                let app = truth * (0.5 * rng.normal()).exp();
                (out, truth, app)
            })
            .collect();
        let mut known: Vec<(u64, u64)> = vec![(0, 0); items];
        let mut history: Vec<(f64, u64, u64)> = Vec::new();
        let mut seen = 0usize;
        for d in burn..days {
            let cal = SellCalibration::fit(&history);
            let mut today = Vec::new();
            for (i, (out, _, app)) in sims.iter().enumerate() {
                for &(day, posted, sold) in out.iter().filter(|o| o.0 == d) {
                    let _ = day;
                    let odds = sell_odds(posted, 0.0, app / 24.0, &FrontCurve::CLASS, 24.0, 1.0);
                    let prior = odds.frac_sold;
                    let pois = poisson_at_least(*app, posted);
                    let learnt = cal.apply(prior, known[i].0, known[i].1);
                    scored.push((d - burn, seen, prior, pois, learnt, sold as f64 / posted as f64));
                    today.push((i, prior, sold, posted));
                }
            }
            for (i, prior, sold, posted) in today {
                known[i].0 += sold;
                known[i].1 += posted;
                history.push((prior, sold, posted));
                seen += 1;
            }
        }
    }
    let brier = |rows: &[&(u32, usize, f64, f64, f64, f64)], k: usize| {
        rows.iter().map(|r| ([r.2, r.3, r.4][k] - r.5).powi(2)).sum::<f64>() / rows.len().max(1) as f64
    };
    // After the player's first 80 auctions.
    let after: Vec<&(u32, usize, f64, f64, f64, f64)> = scored.iter().filter(|r| r.1 >= 80).collect();
    let (b_curve, b_pois, b_learnt) = (brier(&after, 0), brier(&after, 1), brier(&after, 2));
    let mean = |k: usize| after.iter().map(|r| [r.2, r.3, r.4, r.5][k]).sum::<f64>() / after.len() as f64;
    let (pred, obs) = (mean(2), mean(3));
    eprintln!(
        "simulated market: {} auctions scored after the first 80; Brier of the share sold within a day: curve alone {b_curve:.3}, Poisson (the rule before) {b_pois:.3}, learnt on own auctions {b_learnt:.3}; mean predicted {pred:.3}, observed {obs:.3}",
        after.len()
    );
    assert!(after.len() > 500);
    assert!(b_learnt <= 0.17, "{b_learnt}");
    assert!((pred - obs).abs() <= 0.05, "{pred} {obs}");
    assert!(b_learnt < b_pois && b_learnt < b_curve);
}
