//! The player's own record: every auction posted and how it ended, the
//! advice the app gave and what came of it, the time played. What turns
//! the estimates into measures: the public prices are asking prices, and
//! only the player's own sales say what an item really fetched, how fast,
//! at which length of auction.
//!
//! Nothing here leaves the player's computer unless they say yes, and then
//! only the week's totals ([`crate::share`]); no other player's name is ever
//! part of it.

use serde::{Deserialize, Serialize};

use crate::money::Copper;
use crate::{ItemId, Timestamp};

/// How one of the player's auctions ended.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Outcome {
    Sold,
    Expired,
    Cancelled,
}

impl Outcome {
    pub fn as_str(self) -> &'static str {
        match self {
            Outcome::Sold => "sold",
            Outcome::Expired => "expired",
            Outcome::Cancelled => "cancelled",
        }
    }

    pub fn parse(s: &str) -> Option<Outcome> {
        Some(match s {
            "sold" | "s" => Outcome::Sold,
            "expired" | "e" => Outcome::Expired,
            "cancelled" | "c" => Outcome::Cancelled,
            _ => return None,
        })
    }
}

/// One auction the player posted, with its outcome once known.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct OwnAuctionRecord {
    /// `<character>:<auction id>`, or `<character>:p<posted>:<item>` while
    /// the game's id is not known.
    pub id: String,
    pub character_id: String,
    /// The house (`eu/normal/alliance`).
    pub market: String,
    pub auction_id: Option<i64>,
    pub item_id: ItemId,
    pub quantity: u64,
    pub unit_price: Copper,
    /// Hours: 2, 8 or 24.
    pub duration: u32,
    pub deposit: Copper,
    /// Units of others cheaper when it was posted, and the lowest price.
    pub ahead: Option<u64>,
    pub lowest: Option<Copper>,
    pub posted_at: Timestamp,
    pub outcome: Option<Outcome>,
    pub ended_at: Option<Timestamp>,
    /// Units sold (a stack can sell in part, the rest expire).
    pub sold: u64,
    /// Where the outcome comes from: `list` (the player's auctions while
    /// the house was open), `mail` (an invoice, or a letter returning the
    /// goods), `system` (the game's message), `cancel` (the addon's own
    /// cancel), `time` (it ran out while nobody watched).
    pub source: Option<String>,
    /// The number of the advice it answers, when posted from the addon's
    /// lists.
    pub advice_id: Option<i64>,
    /// The auction before it of the same lot (posted again after it
    /// expired or was cancelled).
    pub previous: Option<String>,
}

impl OwnAuctionRecord {
    /// Whether the auction is over (an outcome is known).
    pub fn closed(&self) -> bool {
        self.outcome.is_some()
    }

    /// The deposit lost: all of it on an expiry or a cancellation; on a
    /// stack sold in part, the share of the units that did not sell (the
    /// game refunds the deposit of a sale; in proportion, until the
    /// invoices say otherwise).
    pub fn deposit_lost(&self) -> Copper {
        match self.outcome {
            Some(Outcome::Sold) => {
                let unsold = self.quantity.saturating_sub(self.sold);
                if self.quantity == 0 { 0 } else { (self.deposit as f64 * unsold as f64 / self.quantity as f64).round() as Copper }
            }
            Some(_) => self.deposit,
            None => 0,
        }
    }

    /// Hours from posting to the end.
    pub fn hours_open(&self) -> Option<f64> {
        self.ended_at.map(|e| (e - self.posted_at).max(0) as f64 / 3_600.0)
    }
}

/// The rule behind [`AdviceForecast::p_prior`]: 2 is the chance real
/// auctions had ([`crate::liquidity::sells_out`]), since 0.29. The player's
/// own correction is learnt against the rule it corrects, never on chances
/// another one gave.
pub const PRIOR_RULE: u32 = 2;

/// What the app forecast when it gave an advice.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct AdviceForecast {
    /// Expected profit of the action (copper), and its range when there is
    /// one.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub profit: Option<Copper>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub p10: Option<Copper>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub p90: Option<Copper>,
    /// The chance the first listing sells the lot, the share expected to
    /// sell, the hours it takes.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub p_first: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub frac_sold: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub hours_p50: Option<f64>,
    /// `within_day`, `two_or_three`, `slow`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub speed: Option<String>,
    /// The median of the profit's range; the gold the action spends (a
    /// batch's materials) and the units it makes: what its realised profit
    /// is measured against.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub p50: Option<Copper>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub cost: Option<Copper>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub units: Option<f64>,
    /// The chance of selling before the player's own results tuned it, and
    /// the band the house's tables gave before they did (P10, P50, P90):
    /// what the tuning is scored against.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub p_prior: Option<f64>,
    /// Which rule gave `p_prior` ([`PRIOR_RULE`]); none before 0.29.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub prior_rule: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub paper: Option<(Copper, Copper, Copper)>,
}

/// An advice given to the player: one per day, character, kind and item or
/// recipe (seeing the page again does not duplicate it).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct AdviceRecord {
    /// Its number: the short `k` the addon writes beside what it does.
    pub id: i64,
    pub made_at: Timestamp,
    pub market: String,
    pub character_id: String,
    /// `craft`, `flip`, `carry`, `sell`, `buy`, `recipe`, `path`.
    pub kind: String,
    pub item_id: ItemId,
    pub spell_id: u32,
    pub quantity: f64,
    /// The price to ask (sales) or pay at most (purchases).
    pub price: Option<Copper>,
    pub duration: Option<u32>,
    /// Gold it commits.
    pub gold: Option<Copper>,
    pub forecast: AdviceForecast,
    /// `open`, `followed`, `closed`, `not_followed`.
    pub state: String,
}

/// What came of an advice, from the player's own records.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct AdviceOutcome {
    pub advice_id: i64,
    /// Units done of those advised (bought, crafted, posted).
    pub done: f64,
    pub posted: u64,
    pub sold: u64,
    pub expired: u64,
    pub cancelled: u64,
    /// What the units sold were listed at, in all.
    pub proceeds: Copper,
    pub deposits_lost: Copper,
    /// Whether the first auction sold the whole lot (once it ended).
    pub first_sold_out: Option<bool>,
    pub hours_to_sell: Option<f64>,
    pub closed_at: Option<Timestamp>,
    /// Once closed: the profit realised (what sold, net of the cut, less
    /// the deposits lost and the gold spent, with what is left counted at
    /// the merchant's price), when the advice said what it would spend;
    /// the units left and what the merchant pays for them.
    #[serde(default)]
    pub realised: Option<Copper>,
    #[serde(default)]
    pub left_units: u64,
    #[serde(default)]
    pub left_value: Copper,
}

/// A day of play of one character, as the addon measured it.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct PlayDay {
    pub character_id: String,
    /// UTC day number.
    pub day: i64,
    /// Seconds in game, and with the auction house, the mailbox and a
    /// profession window open.
    pub seconds: u32,
    pub auction: u32,
    pub mail: u32,
    pub craft: u32,
    /// Auctions posted, purchases, crafts, cancellations.
    pub posts: u32,
    pub buys: u32,
    pub crafts: u32,
    pub cancels: u32,
    /// The hours of the day (UTC) the character was in game, one bit each.
    pub hours: u32,
}

impl PlayDay {
    /// Separate sessions with the auction house: runs of hours in game.
    pub fn sessions(&self) -> u32 {
        let mut n = 0;
        let mut inside = false;
        for h in 0..24 {
            let on = self.hours & (1 << h) != 0;
            if on && !inside {
                n += 1;
            }
            inside = on;
        }
        // A run that crosses midnight is one session.
        if n > 1 && self.hours & 1 != 0 && self.hours & (1 << 23) != 0 {
            n -= 1;
        }
        n
    }
}

/// The record of one length of auction.
#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct DurationRecord {
    pub hours: u32,
    pub posted: u32,
    pub sold: u32,
    /// Sold in part, the rest expired.
    pub partly: u32,
    pub expired: u32,
    pub cancelled: u32,
    pub open: u32,
    pub deposits_lost: Copper,
}

/// The auctions of each length (2, 8, 24 hours).
pub fn by_duration(auctions: &[OwnAuctionRecord]) -> [DurationRecord; 3] {
    let mut out = [DurationRecord { hours: 2, ..Default::default() }, DurationRecord { hours: 8, ..Default::default() }, DurationRecord { hours: 24, ..Default::default() }];
    for a in auctions {
        let Some(r) = out.iter_mut().find(|r| r.hours == a.duration) else { continue };
        r.posted += 1;
        match a.outcome {
            Some(Outcome::Sold) if a.sold < a.quantity => r.partly += 1,
            Some(Outcome::Sold) => r.sold += 1,
            Some(Outcome::Expired) => r.expired += 1,
            Some(Outcome::Cancelled) => r.cancelled += 1,
            None => r.open += 1,
        }
        r.deposits_lost += a.deposit_lost();
    }
    out
}

/// What counts of `n` cases with a true rate `p` are normal: the 5th and
/// 95th percentiles of the binomial (9 times in 10 in between). With 30
/// batches and honest 80 % ranges, 20 to 27 inside is normal.
pub fn normal_band(n: u32, p: f64) -> (u32, u32) {
    let p = p.clamp(0.0, 1.0);
    let mut cdf = 0.0;
    let (mut lo, mut hi) = (0, n);
    let mut found_lo = false;
    // ln C(n, k) by summing logs: n is a few hundred at most.
    let ln_fact = |k: u32| (1..=k).map(|i| (i as f64).ln()).sum::<f64>();
    for k in 0..=n {
        let ln_c = ln_fact(n) - ln_fact(k) - ln_fact(n - k);
        let term = if p == 0.0 {
            if k == 0 { 1.0 } else { 0.0 }
        } else if p == 1.0 {
            if k == n { 1.0 } else { 0.0 }
        } else {
            (ln_c + k as f64 * p.ln() + (n - k) as f64 * (1.0 - p).ln()).exp()
        };
        cdf += term;
        if !found_lo && cdf >= 0.05 {
            lo = k;
            found_lo = true;
        }
        if cdf >= 0.95 {
            hi = k;
            break;
        }
    }
    (lo, hi)
}

/// How much a record may say, by its closed cases: under 10, only how many
/// there are; 10 to 29, the counts without a verdict; from 30, the
/// sentences, each beside what is normal for that many cases.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RecordLevel {
    Few,
    Counts,
    Sentences,
}

impl RecordLevel {
    pub fn of(closed: u32) -> RecordLevel {
        match closed {
            0..=9 => RecordLevel::Few,
            10..=29 => RecordLevel::Counts,
            _ => RecordLevel::Sentences,
        }
    }

    pub fn as_str(self) -> &'static str {
        match self {
            RecordLevel::Few => "few",
            RecordLevel::Counts => "counts",
            RecordLevel::Sentences => "sentences",
        }
    }
}

/// Mean squared error of probabilities against what happened (0 is
/// perfect; 0.25 is a coin on an even event).
pub fn brier(cases: &[(f64, bool)]) -> Option<f64> {
    (!cases.is_empty()).then(|| cases.iter().map(|(p, y)| (p - if *y { 1.0 } else { 0.0 }).powi(2)).sum::<f64>() / cases.len() as f64)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn auction(duration: u32, quantity: u64, outcome: Option<Outcome>, sold: u64, deposit: Copper) -> OwnAuctionRecord {
        OwnAuctionRecord {
            id: "c:1".into(),
            character_id: "c".into(),
            market: "eu/normal/alliance".into(),
            auction_id: Some(1),
            item_id: 1,
            quantity,
            unit_price: 100,
            duration,
            deposit,
            ahead: None,
            lowest: None,
            posted_at: 0,
            outcome,
            ended_at: None,
            sold,
            source: None,
            advice_id: None,
            previous: None,
        }
    }

    #[test]
    fn the_record_by_length_counts_outcomes_and_deposits() {
        let list = vec![
            auction(8, 5, Some(Outcome::Sold), 5, 100),
            auction(8, 5, Some(Outcome::Expired), 0, 100),
            auction(8, 4, Some(Outcome::Sold), 1, 100),
            auction(24, 5, Some(Outcome::Cancelled), 0, 300),
            auction(24, 5, None, 0, 300),
        ];
        let r = by_duration(&list);
        assert_eq!((r[1].posted, r[1].sold, r[1].expired, r[1].partly), (3, 1, 1, 1));
        // An expiry loses its 100; three of four units unsold lose 75.
        assert_eq!(r[1].deposits_lost, 175);
        assert_eq!((r[2].cancelled, r[2].open, r[2].deposits_lost), (1, 1, 300));
        assert_eq!(r[0].posted, 0);
    }

    #[test]
    fn what_is_normal_for_so_many_cases() {
        assert_eq!(normal_band(30, 0.8), (20, 27));
        let (lo, hi) = normal_band(100, 0.8);
        assert!((72..=74).contains(&lo) && (86..=87).contains(&hi), "{lo} {hi}");
        assert_eq!(normal_band(0, 0.8), (0, 0));
        assert_eq!(RecordLevel::of(9), RecordLevel::Few);
        assert_eq!(RecordLevel::of(10), RecordLevel::Counts);
        assert_eq!(RecordLevel::of(30), RecordLevel::Sentences);
        assert_eq!(brier(&[(1.0, true), (0.0, true)]), Some(0.5));
        assert_eq!(brier(&[]), None);
    }

    #[test]
    fn sessions_are_runs_of_hours_in_game() {
        let day = |hours: &[u32]| PlayDay { hours: hours.iter().map(|h| 1 << h).sum(), ..Default::default() };
        assert_eq!(day(&[21, 22]).sessions(), 1);
        assert_eq!(day(&[8, 13, 14, 21]).sessions(), 3);
        assert_eq!(day(&[23, 0, 1, 12]).sessions(), 2, "past midnight is one");
        assert_eq!(day(&[]).sessions(), 0);
    }
}
