//! Liquidity: how fast an item turns over, and where the player's own
//! auctions stand in the queue of sellers.
//!
//! On the modern auction house buyers take the cheapest units first. An
//! auction is "undercut" when cheaper units are listed after it: they will
//! sell before it. What matters is not only *whether* we are undercut but
//! *how much stock is ahead of us* compared to how much the market buys
//! before our auction expires. Sales are modelled as a Poisson process
//! with the item's daily volume as rate.

use serde::{Deserialize, Serialize};

use crate::auctions::PriceQuote;
use crate::money::Copper;
use crate::ItemId;

/// Turnover metrics of an item in one market.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Liquidity {
    pub sold_per_day: Option<f64>,
    /// Gold changing hands per day (market value × daily volume), copper.
    pub turnover_per_day: Option<Copper>,
    /// How many days the current supply lasts at the current pace.
    pub days_of_supply: Option<f64>,
    /// Qualitative grade for the UI.
    pub grade: LiquidityGrade,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum LiquidityGrade {
    /// Sells many times a day, supply clears within a day or two.
    High,
    Medium,
    /// Rarely sells or supply would take weeks to clear.
    Low,
    Unknown,
}

pub fn liquidity(q: &PriceQuote) -> Liquidity {
    let sold = q.sold_per_day.filter(|s| s.is_finite() && *s >= 0.0);
    let days = sold.filter(|s| *s > 0.0).map(|s| q.quantity as f64 / s);
    let grade = match (sold, days) {
        (Some(s), Some(d)) if s >= 20.0 && d <= 2.0 => LiquidityGrade::High,
        (Some(s), Some(d)) if s >= 2.0 && d <= 10.0 => LiquidityGrade::Medium,
        (Some(_), _) => LiquidityGrade::Low,
        (None, _) => LiquidityGrade::Unknown,
    };
    Liquidity {
        sold_per_day: sold,
        turnover_per_day: sold.map(|s| (s * q.market_value as f64).round() as Copper),
        days_of_supply: days,
        grade,
    }
}

/// Days to sell `quantity` units of an item the market buys `sold_per_day`
/// of, with `listed` units of other sellers already on sale, counting on
/// `share` of the sales. One rule for every page that says it (the stock
/// advice, the trades between houses, the portfolio), so the same units
/// take the same days wherever they are shown: the seller gets the share of
/// the sales the settings give, or more when its units are a larger part of
/// what is on sale (buyers spread over everything listed, and the
/// market clears what is listed now plus these at its own pace). `None`
/// when nobody is seen buying.
pub fn days_to_sell(quantity: u64, sold_per_day: Option<f64>, listed: u64, share: f64) -> Option<f64> {
    let sold = sold_per_day.filter(|s| s.is_finite() && *s > 0.0)?;
    let q = quantity as f64;
    if q <= 0.0 {
        return Some(0.0);
    }
    let own = q / (listed as f64 + q);
    let share = if share.is_finite() { share.clamp(0.0, 1.0) } else { 0.0 };
    Some(q / (sold * share.max(own)))
}

/// One of the player's auctions.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct OwnAuction {
    pub item_id: ItemId,
    pub quantity: u64,
    pub unit_price: Copper,
    /// Hours until it expires, when known.
    pub hours_left: Option<f64>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum QueueState {
    /// Cheapest seller (alone or tied).
    Leading,
    /// Same price as others: sales are shared.
    Tied,
    /// Cheaper units are listed: they sell first.
    Undercut,
    /// No market data for the item.
    Unknown,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct QueueStatus {
    pub state: QueueState,
    pub market_min: Option<Copper>,
    /// Units listed strictly cheaper than ours (from the order book, or
    /// `None` when only the minimum is known).
    pub units_ahead: Option<u64>,
    /// Other units at exactly our price.
    pub units_tied: Option<u64>,
    /// Days until buyers reach our auction at the current pace.
    pub days_to_reach: Option<f64>,
    /// Probability that our whole auction sells before it expires.
    pub sell_probability: Option<f64>,
    /// Suggested repost unit price (one copper under the cheapest
    /// competitor), when undercut.
    pub suggested_price: Option<Copper>,
}

/// Where our auction stands. `own_units_in_book` is how many of the units
/// at our price are ours (they are part of the snapshot too).
pub fn queue_status(a: &OwnAuction, q: Option<&PriceQuote>) -> QueueStatus {
    let Some(q) = q else {
        return QueueStatus {
            state: QueueState::Unknown,
            market_min: None,
            units_ahead: None,
            units_tied: None,
            days_to_reach: None,
            sell_probability: None,
            suggested_price: None,
        };
    };
    let (ahead, tied) = if q.depth.is_empty() {
        (None, None)
    } else {
        let ahead: u64 = q.depth.iter().filter(|l| l.price < a.unit_price).map(|l| l.quantity).sum();
        let at_price: u64 = q.depth.iter().filter(|l| l.price == a.unit_price).map(|l| l.quantity).sum();
        (Some(ahead), Some(at_price.saturating_sub(a.quantity)))
    };
    let state = if q.min_buyout < a.unit_price {
        QueueState::Undercut
    } else if q.min_buyout == a.unit_price && tied.unwrap_or(1) > 0 {
        QueueState::Tied
    } else {
        QueueState::Leading
    };
    let sold = q.sold_per_day.filter(|s| s.is_finite() && *s > 0.0);
    // Units that must sell before ours does: everything cheaper, plus on
    // average half of the units tied with us.
    let before = ahead.map(|x| x as f64 + tied.unwrap_or(0) as f64 / 2.0);
    let days_to_reach = match (before, sold) {
        (Some(b), Some(s)) => Some(b / s),
        (None, Some(_)) if state == QueueState::Leading => Some(0.0),
        _ => None,
    };
    let sell_probability = match (before.or(if state == QueueState::Leading { Some(0.0) } else { None }), sold) {
        (Some(b), Some(s)) => {
            let hours = a.hours_left.unwrap_or(12.0).max(0.0);
            let lambda = s * hours / 24.0;
            let needed = (b + a.quantity as f64).ceil() as u64;
            Some(poisson_at_least(lambda, needed))
        }
        _ => None,
    };
    let suggested_price = (state == QueueState::Undercut).then(|| (q.min_buyout - 1).max(1));
    QueueStatus {
        state,
        market_min: Some(q.min_buyout),
        units_ahead: ahead,
        units_tied: tied,
        days_to_reach,
        sell_probability,
        suggested_price,
    }
}

/// P(X ≥ k) for X ~ Poisson(λ). Exact summation for moderate λ, normal
/// approximation with continuity correction beyond.
pub fn poisson_at_least(lambda: f64, k: u64) -> f64 {
    if k == 0 {
        return 1.0;
    }
    if !lambda.is_finite() || lambda <= 0.0 {
        return 0.0;
    }
    if lambda > 500.0 {
        let z = (k as f64 - 0.5 - lambda) / lambda.sqrt();
        return (1.0 - normal_cdf(z)).clamp(0.0, 1.0);
    }
    // P(X ≤ k-1) by summing terms in log space.
    let mut term = (-lambda).exp();
    let mut cdf = term;
    for i in 1..k {
        term *= lambda / i as f64;
        cdf += term;
        if term < 1e-300 && i as f64 > lambda {
            break;
        }
    }
    (1.0 - cdf).clamp(0.0, 1.0)
}

/// Standard normal CDF (Abramowitz–Stegun 7.1.26, |error| < 1.5e-7).
pub fn normal_cdf(z: f64) -> f64 {
    let t = 1.0 / (1.0 + 0.327_591_1 * z.abs() / std::f64::consts::SQRT_2);
    let y = 1.0 - (((((1.061_405_429 * t - 1.453_152_027) * t) + 1.421_413_741) * t - 0.284_496_736) * t + 0.254_829_592) * t * (-(z * z) / 2.0).exp();
    if z >= 0.0 {
        0.5 * (1.0 + y)
    } else {
        0.5 * (1.0 - y)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn one_rule_for_the_days_to_sell() {
        // 100 sold a day, 300 listed by others, 50 of ours: a tenth of the
        // sales would take 5 days, but ours are a seventh of what is on
        // sale: 3.5 days (the market clears the 350 at 100 a day).
        assert!((days_to_sell(50, Some(100.0), 300, 0.10).unwrap() - 3.5).abs() < 1e-9);
        // A few units among many: the share of the sales decides.
        assert!((days_to_sell(30, Some(100.0), 3_000, 0.10).unwrap() - 3.0).abs() < 1e-9);
        assert_eq!(days_to_sell(0, Some(100.0), 300, 0.10), Some(0.0));
        assert_eq!(days_to_sell(5, None, 300, 0.10), None);
        assert_eq!(days_to_sell(5, Some(0.0), 300, 0.10), None);
        // Nothing else on sale: all of the sales.
        assert!((days_to_sell(20, Some(10.0), 0, 0.10).unwrap() - 2.0).abs() < 1e-9);
    }
    use crate::auctions::PriceLevel;
    use crate::crafting::fixtures::quote;

    #[test]
    fn grades_liquidity() {
        let q = quote(1, 100, 110, 30, Some(60.0));
        let l = liquidity(&q);
        assert_eq!(l.grade, LiquidityGrade::High);
        assert_eq!(l.turnover_per_day, Some(6_600));
        assert!((l.days_of_supply.unwrap() - 0.5).abs() < 1e-9);
        assert_eq!(liquidity(&quote(1, 100, 110, 500, Some(1.0))).grade, LiquidityGrade::Low);
        assert_eq!(liquidity(&quote(1, 100, 110, 5, None)).grade, LiquidityGrade::Unknown);
    }

    #[test]
    fn detects_undercut_and_queue() {
        let mut q = quote(1, 90, 100, 40, Some(24.0));
        q.depth = vec![
            PriceLevel { price: 90, quantity: 10 },
            PriceLevel { price: 95, quantity: 6 },
            PriceLevel { price: 100, quantity: 24 }, // 20 ours + 4 others
        ];
        let a = OwnAuction { item_id: 1, quantity: 20, unit_price: 100, hours_left: Some(12.0) };
        let s = queue_status(&a, Some(&q));
        assert_eq!(s.state, QueueState::Undercut);
        assert_eq!(s.units_ahead, Some(16));
        assert_eq!(s.units_tied, Some(4));
        // 16 + 2 units before ours at 1 per hour → 18 hours.
        assert!((s.days_to_reach.unwrap() - 0.75).abs() < 1e-9);
        // 12 h ≈ 12 expected sales, we need 38: practically impossible.
        assert!(s.sell_probability.unwrap() < 0.001);
        assert_eq!(s.suggested_price, Some(89));
    }

    #[test]
    fn leading_auction_sells_likely() {
        let mut q = quote(1, 80, 85, 10, Some(48.0));
        q.depth = vec![PriceLevel { price: 80, quantity: 5 }, PriceLevel { price: 120, quantity: 5 }];
        let a = OwnAuction { item_id: 1, quantity: 5, unit_price: 80, hours_left: Some(24.0) };
        let s = queue_status(&a, Some(&q));
        assert_eq!(s.state, QueueState::Leading);
        assert_eq!(s.units_ahead, Some(0));
        assert!(s.sell_probability.unwrap() > 0.99);
        assert_eq!(s.suggested_price, None);
        assert_eq!(queue_status(&a, None).state, QueueState::Unknown);
    }

    #[test]
    fn tied_and_without_depth() {
        let q = quote(1, 100, 100, 10, Some(10.0));
        let a = OwnAuction { item_id: 1, quantity: 1, unit_price: 100, hours_left: None };
        assert_eq!(queue_status(&a, Some(&q)).state, QueueState::Tied);
        let a2 = OwnAuction { unit_price: 150, ..a };
        let s = queue_status(&a2, Some(&q));
        assert_eq!(s.state, QueueState::Undercut);
        assert_eq!(s.units_ahead, None, "unknown without depth");
    }

    #[test]
    fn poisson_and_normal() {
        assert!((poisson_at_least(2.0, 1) - (1.0 - (-2.0f64).exp())).abs() < 1e-12);
        assert_eq!(poisson_at_least(0.0, 3), 0.0);
        assert_eq!(poisson_at_least(5.0, 0), 1.0);
        assert!((poisson_at_least(1_000.0, 1_000) - 0.5).abs() < 0.02);
        assert!((normal_cdf(0.0) - 0.5).abs() < 1e-7);
        assert!((normal_cdf(1.96) - 0.975).abs() < 1e-3);
    }
}
