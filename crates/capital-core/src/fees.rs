//! Auction house fees: the cut taken on a successful sale and the deposit
//! paid when listing (lost if the auction expires or is cancelled).
//!
//! The defaults come from the Forever client data (`AuctionHouse` DB2 table:
//! faction houses DepositRate 5 / ConsignmentRate 5, Blackwater DepositRate
//! 25 / ConsignmentRate 15) and from players' measurements of the faction
//! deposit (5 % / 20 % / 60 % of the vendor sell price for 2 / 8 / 24 h).
//! The Blackwater deposit percentages are extrapolated from the 5× rate and
//! have not been measured in game. Every value can be overridden from the
//! settings, because Blizzard tunes them with hotfixes and the app must
//! never hard-code a fee the player cannot correct.

use serde::{Deserialize, Serialize};

use crate::market::House;
use crate::money::{apply_bps, times, Copper};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum AuctionDuration {
    Short,
    Medium,
    Long,
}

impl AuctionDuration {
    pub const ALL: [AuctionDuration; 3] =
        [AuctionDuration::Short, AuctionDuration::Medium, AuctionDuration::Long];

    fn index(self) -> usize {
        match self {
            AuctionDuration::Short => 0,
            AuctionDuration::Medium => 1,
            AuctionDuration::Long => 2,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct FeeSchedule {
    /// Cut taken from the final sale price, in basis points (500 = 5 %).
    pub cut_bps: u32,
    /// Listing durations in hours for short / medium / long auctions.
    pub duration_hours: [u32; 3],
    /// Deposit per duration, in basis points of the item's vendor sell price
    /// multiplied by the quantity listed.
    pub deposit_bps: [u32; 3],
}

impl FeeSchedule {
    /// Faction houses: 5 % cut; deposit 5 / 20 / 60 % of the vendor sell
    /// price for 2 / 8 / 24 h (refunded when the auction sells).
    pub const FACTION: FeeSchedule = FeeSchedule {
        cut_bps: 500,
        duration_hours: [2, 8, 24],
        deposit_bps: [500, 2_000, 6_000],
    };

    /// Blackwater (neutral) houses: 15 % cut and a deposit rate five times
    /// the faction one (25 / 100 / 300 %; extrapolated, verify in game).
    pub const NEUTRAL: FeeSchedule = FeeSchedule {
        cut_bps: 1_500,
        duration_hours: [2, 8, 24],
        deposit_bps: [2_500, 10_000, 30_000],
    };

    pub fn for_house(house: House) -> FeeSchedule {
        match house {
            House::Neutral => Self::NEUTRAL,
            House::Alliance | House::Horde => Self::FACTION,
        }
    }

    /// Cut taken on a sale of `gross` copper.
    pub fn cut(&self, gross: Copper) -> Copper {
        apply_bps(gross.max(0), self.cut_bps)
    }

    /// What the seller receives after the cut.
    pub fn net_of_cut(&self, gross: Copper) -> Copper {
        gross - self.cut(gross)
    }

    /// Deposit for listing `quantity` units of an item whose vendor sell
    /// price is `vendor_sell` (per unit). Items without a vendor price pay
    /// the minimum deposit of 1 copper per auction, which we ignore.
    pub fn deposit(&self, vendor_sell: Option<Copper>, quantity: u64, duration: AuctionDuration) -> Copper {
        match vendor_sell {
            Some(v) if v > 0 => apply_bps(times(v, quantity), self.deposit_bps[duration.index()]),
            _ => 0,
        }
    }

    /// Expected deposit actually *lost*, given the probability that the
    /// auction sells before it expires. The deposit is refunded on a sale.
    pub fn expected_deposit_loss(
        &self,
        vendor_sell: Option<Copper>,
        quantity: u64,
        duration: AuctionDuration,
        sell_probability: f64,
    ) -> Copper {
        let p = if sell_probability.is_finite() { sell_probability.clamp(0.0, 1.0) } else { 0.0 };
        let d = self.deposit(vendor_sell, quantity, duration) as f64;
        (d * (1.0 - p)).round() as Copper
    }

    pub fn hours(&self, duration: AuctionDuration) -> u32 {
        self.duration_hours[duration.index()]
    }
}

impl Default for FeeSchedule {
    fn default() -> Self {
        Self::FACTION
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn faction_and_neutral_cuts() {
        let f = FeeSchedule::for_house(House::Alliance);
        assert_eq!(f.cut(10_000), 500);
        assert_eq!(f.net_of_cut(10_000), 9_500);
        let n = FeeSchedule::for_house(House::Neutral);
        assert_eq!(n.cut(10_000), 1_500);
        assert_eq!(n.cut(-5), 0);
    }

    #[test]
    fn deposits() {
        let f = FeeSchedule::FACTION;
        assert_eq!(f.deposit(Some(100), 20, AuctionDuration::Short), 100);
        assert_eq!(f.deposit(Some(100), 20, AuctionDuration::Medium), 400);
        assert_eq!(f.deposit(Some(100), 20, AuctionDuration::Long), 1_200);
        assert_eq!(f.deposit(None, 20, AuctionDuration::Long), 0);
        assert_eq!(f.expected_deposit_loss(Some(100), 20, AuctionDuration::Long, 0.75), 300);
        assert_eq!(f.expected_deposit_loss(Some(100), 20, AuctionDuration::Long, f64::NAN), 1_200);
        assert_eq!(FeeSchedule::NEUTRAL.deposit(Some(100), 1, AuctionDuration::Long), 300);
    }
}
