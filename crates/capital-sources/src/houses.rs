//! Mapping between rulesets, factions and auction house ids.
//!
//! The official API lists the same 15 houses under every ruleset and does
//! not say which house belongs to which ruleset (the ruleset in the URL is
//! ignored). The mapping below is the community consensus, confirmed in
//! game for Normal (houses 111/114/117) and price-matched for the others in
//! EU and US. Houses 112/115/118 have been empty since launch (reserved,
//! possibly for Hardcore). It is data, not code: the engine lets the user
//! override it from the settings if Blizzard changes it.

use capital_core::market::{ruleset, House};
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct RulesetHouses {
    /// Canonical ruleset slug (`normal`, `pvp`, `rp`, `rp-pvp`, …).
    pub ruleset: String,
    /// Ruleset id in the Blizzard API (`/data/wow/ruleset/{id}`).
    pub blizzard_ruleset_id: u32,
    /// Umbral Market `set` letter.
    pub umbral_set: String,
    pub alliance: u32,
    pub horde: u32,
    /// Blackwater (neutral) house.
    pub neutral: u32,
}

impl RulesetHouses {
    pub fn house_id(&self, house: House) -> u32 {
        match house {
            House::Alliance => self.alliance,
            House::Horde => self.horde,
            House::Neutral => self.neutral,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct HouseMap {
    pub rulesets: Vec<RulesetHouses>,
}

impl Default for HouseMap {
    fn default() -> Self {
        let r = |slug: &str, id: u32, set: &str, a: u32, h: u32, n: u32| RulesetHouses {
            ruleset: slug.to_string(),
            blizzard_ruleset_id: id,
            umbral_set: set.to_string(),
            alliance: a,
            horde: h,
            neutral: n,
        };
        HouseMap {
            rulesets: vec![
                r(ruleset::PVP, 1, "A", 110, 113, 116),
                r(ruleset::NORMAL, 2, "B", 111, 114, 117),
                r(ruleset::RP, 3, "D", 119, 120, 121),
                r(ruleset::RP_PVP, 15, "E", 123, 124, 125),
            ],
        }
    }
}

impl HouseMap {
    pub fn get(&self, ruleset_slug: &str) -> Option<&RulesetHouses> {
        let slug = ruleset::normalize(ruleset_slug);
        self.rulesets.iter().find(|r| r.ruleset == slug)
    }

    /// Reverse lookup: which ruleset and house an id belongs to.
    pub fn locate(&self, house_id: u32) -> Option<(&RulesetHouses, House)> {
        self.rulesets.iter().find_map(|r| {
            House::ALL.iter().find(|h| r.house_id(**h) == house_id).map(|h| (r, *h))
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn default_map() {
        let m = HouseMap::default();
        let normal = m.get("PvE").unwrap();
        assert_eq!(normal.blizzard_ruleset_id, 2);
        assert_eq!(normal.house_id(House::Horde), 114);
        assert_eq!(m.get("rppvp").unwrap().house_id(House::Neutral), 125);
        let (r, h) = m.locate(119).unwrap();
        assert_eq!((r.ruleset.as_str(), h), ("rp", House::Alliance));
        assert!(m.get("hardcore").is_none());
        assert!(m.locate(112).is_none());
    }
}
