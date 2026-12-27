//! Market identity: region, ruleset and auction house (faction).
//!
//! WoW Forever has no realms: a player picks a *ruleset* (Normal, PvP, RP,
//! RP-PvP…) in a region, and each ruleset has separate Alliance, Horde and
//! neutral (cross-faction) auction houses. A [`MarketKey`] identifies one of
//! those auction houses and is the unit every price is attached to.

use serde::{Deserialize, Serialize};
use std::fmt;
use std::str::FromStr;

use crate::fees::FeeSchedule;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Region {
    Eu,
    Us,
    Kr,
    Tw,
}

impl Region {
    pub const ALL: [Region; 4] = [Region::Eu, Region::Us, Region::Kr, Region::Tw];

    pub fn as_str(self) -> &'static str {
        match self {
            Region::Eu => "eu",
            Region::Us => "us",
            Region::Kr => "kr",
            Region::Tw => "tw",
        }
    }

    /// The hour (UTC) at which a player's day of selling ends and the next
    /// one starts: the small hours there, so that an evening past midnight
    /// stays one day and every machine counts the same days (the addon's
    /// `ns.DAY_EDGE`, Market.lua).
    pub fn day_edge(self) -> i64 {
        match self {
            Region::Eu => 4,
            Region::Us => 11,
            Region::Kr | Region::Tw => 20,
        }
    }
}

impl fmt::Display for Region {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.as_str())
    }
}

impl FromStr for Region {
    type Err = MarketError;
    fn from_str(s: &str) -> Result<Self, Self::Err> {
        match s.trim().to_ascii_lowercase().as_str() {
            "eu" => Ok(Region::Eu),
            "us" => Ok(Region::Us),
            "kr" => Ok(Region::Kr),
            "tw" => Ok(Region::Tw),
            other => Err(MarketError::UnknownRegion(other.to_string())),
        }
    }
}

/// The auction house a listing lives in. Faction houses are only reachable
/// by that faction; the neutral house (goblin towns) is shared and charges a
/// much higher cut.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum House {
    Alliance,
    Horde,
    Neutral,
}

impl House {
    pub const ALL: [House; 3] = [House::Alliance, House::Horde, House::Neutral];

    pub fn as_str(self) -> &'static str {
        match self {
            House::Alliance => "alliance",
            House::Horde => "horde",
            House::Neutral => "neutral",
        }
    }

    /// The faction house a character of `faction` uses in capital cities.
    pub fn for_faction(faction: &str) -> Option<House> {
        match faction.trim().to_ascii_lowercase().as_str() {
            "alliance" => Some(House::Alliance),
            "horde" => Some(House::Horde),
            _ => None,
        }
    }

    /// The other faction's house (for cross-faction arbitrage).
    pub fn opposite(self) -> Option<House> {
        match self {
            House::Alliance => Some(House::Horde),
            House::Horde => Some(House::Alliance),
            House::Neutral => None,
        }
    }
}

impl fmt::Display for House {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.as_str())
    }
}

impl FromStr for House {
    type Err = MarketError;
    fn from_str(s: &str) -> Result<Self, Self::Err> {
        match s.trim().to_ascii_lowercase().as_str() {
            "alliance" | "a" => Ok(House::Alliance),
            "horde" | "h" => Ok(House::Horde),
            "neutral" | "n" | "goblin" => Ok(House::Neutral),
            other => Err(MarketError::UnknownHouse(other.to_string())),
        }
    }
}

/// Canonical ruleset slugs. Rulesets are kept as strings because Blizzard
/// may add new ones (seasonal, hardcore…) and the engine must not break.
pub mod ruleset {
    pub const NORMAL: &str = "normal";
    pub const PVP: &str = "pvp";
    pub const RP: &str = "rp";
    pub const RP_PVP: &str = "rp-pvp";

    pub const KNOWN: [&str; 4] = [NORMAL, PVP, RP, RP_PVP];

    /// Normalises the spellings found in sources and user input
    /// (`RPPVP`, `rp_pvp`, `PvE`…) to the canonical slug.
    pub fn normalize(raw: &str) -> String {
        let s: String = raw
            .trim()
            .to_ascii_lowercase()
            .chars()
            .filter(|c| c.is_ascii_alphanumeric())
            .collect();
        match s.as_str() {
            "normal" | "pve" | "standard" => NORMAL.to_string(),
            "pvp" => PVP.to_string(),
            "rp" | "roleplay" | "rppve" => RP.to_string(),
            "rppvp" | "roleplaypvp" => RP_PVP.to_string(),
            _ => raw.trim().to_ascii_lowercase(),
        }
    }
}

/// One auction house: region + ruleset + house.
#[derive(Clone, Debug, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
pub struct MarketKey {
    pub region: Region,
    pub ruleset: String,
    pub house: House,
}

impl MarketKey {
    pub fn new(region: Region, ruleset: &str, house: House) -> Self {
        MarketKey { region, ruleset: ruleset::normalize(ruleset), house }
    }

    /// Stable textual key, e.g. `eu/normal/alliance`. Used as database key.
    pub fn id(&self) -> String {
        format!("{}/{}/{}", self.region, self.ruleset, self.house)
    }

    /// The same region and ruleset, another house.
    pub fn with_house(&self, house: House) -> MarketKey {
        MarketKey { region: self.region, ruleset: self.ruleset.clone(), house }
    }

    pub fn fees(&self) -> FeeSchedule {
        FeeSchedule::for_house(self.house)
    }
}

impl fmt::Display for MarketKey {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.id())
    }
}

impl FromStr for MarketKey {
    type Err = MarketError;
    fn from_str(s: &str) -> Result<Self, Self::Err> {
        let parts: Vec<&str> = s.split('/').collect();
        if parts.len() != 3 || parts[1].trim().is_empty() {
            return Err(MarketError::InvalidKey(s.to_string()));
        }
        Ok(MarketKey::new(parts[0].parse()?, parts[1], parts[2].parse()?))
    }
}

#[derive(Debug, thiserror::Error, PartialEq, Eq)]
pub enum MarketError {
    #[error("unknown region `{0}` (expected eu, us, kr or tw)")]
    UnknownRegion(String),
    #[error("unknown auction house `{0}` (expected alliance, horde or neutral)")]
    UnknownHouse(String),
    #[error("invalid market key `{0}` (expected region/ruleset/house)")]
    InvalidKey(String),
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn market_key_round_trip() {
        let k = MarketKey::new(Region::Eu, "RPPVP", House::Horde);
        assert_eq!(k.id(), "eu/rp-pvp/horde");
        assert_eq!(k.id().parse::<MarketKey>().unwrap(), k);
        assert!("eu//horde".parse::<MarketKey>().is_err());
        assert!("xx/normal/horde".parse::<MarketKey>().is_err());
    }

    #[test]
    fn ruleset_normalisation() {
        assert_eq!(ruleset::normalize("PvE"), "normal");
        assert_eq!(ruleset::normalize("rp_pvp"), "rp-pvp");
        assert_eq!(ruleset::normalize("Hardcore"), "hardcore");
    }

    #[test]
    fn houses() {
        assert_eq!(House::for_faction("Alliance"), Some(House::Alliance));
        assert_eq!(House::for_faction("neutral"), None);
        assert_eq!(House::Horde.opposite(), Some(House::Alliance));
        assert_eq!("goblin".parse::<House>().unwrap(), House::Neutral);
    }
}
