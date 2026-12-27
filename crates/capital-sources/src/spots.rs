//! The items bargains come back on, house by house, as the website
//! publishes them (`/prices/spots.json`, `site/spots.py`,
//! docs/MARKET-DATA.md): of the last seven days, how many each item was on
//! sale under the bargains' ceiling, the ones to look at first, first. Here
//! they are only read and checked: the prices to buy them under are worked
//! out by the engine, at the prices of the moment.

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};

use capital_core::market::MarketKey;
use capital_core::{ItemId, Timestamp};

use crate::http::HttpClient;
use crate::{Result, SourceError};

/// Where the website publishes them, brought up to date every hour.
pub const PUBLISHED: &str = "https://azerothcapital.com/prices/spots.json";
const MAX: usize = 1024 * 1024;
const VERSION: u32 = 1;
/// The days counted, and the most items a house has.
pub const DAYS: u8 = 7;
pub const LIMIT: usize = 270;
/// How old the list may be and still be used: items bargains come back on
/// change over weeks, but not for ever.
const OLD: i64 = 7 * 86_400;

/// Every house's items ([`Spots::at`]).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Spots {
    /// When the prices they come from were read.
    pub updated: Timestamp,
    /// House ([`crate::marketdata::house_key`]) → (item, days of the last
    /// [`DAYS`] it had a bargain).
    pub houses: BTreeMap<String, Vec<(ItemId, u8)>>,
}

impl Spots {
    /// The items of `market`; none for a house not listed, or once the list
    /// is old.
    pub fn at(&self, market: &MarketKey, now: Timestamp) -> &[(ItemId, u8)] {
        if now - self.updated > OLD || self.updated - now > 86_400 {
            return &[];
        }
        self.houses.get(&crate::marketdata::house_key(market.region, &market.ruleset, market.house)).map_or(&[], Vec::as_slice)
    }
}

#[derive(Deserialize)]
struct Raw {
    version: u32,
    updated: Option<Timestamp>,
    days: u8,
    houses: BTreeMap<String, Vec<(ItemId, u8)>>,
}

/// Reads the published list. One that does not add up is refused whole.
pub fn parse(body: &[u8]) -> Result<Spots> {
    let bad = |detail: String| SourceError::Schema { service: "bargain spots", detail };
    let raw: Raw = serde_json::from_slice(body).map_err(|e| bad(e.to_string()))?;
    if raw.version != VERSION || raw.days != DAYS {
        return Err(bad(format!("version {}, {} days", raw.version, raw.days)));
    }
    let updated = raw.updated.filter(|t| *t > 0).ok_or_else(|| bad("without a date".into()))?;
    if raw.houses.len() > 200 || raw.houses.values().any(|l| l.len() > LIMIT || l.iter().any(|&(id, k)| id == 0 || k == 0 || k > DAYS)) {
        return Err(bad("numbers that do not add up".into()));
    }
    Ok(Spots { updated, houses: raw.houses })
}

/// Downloads and reads it. Nothing about the player is sent.
pub fn published(http: &dyn HttpClient) -> Result<Spots> {
    let resp = crate::updates::get(http, PUBLISHED, MAX, "application/json")?;
    parse(&resp.body)
}

#[cfg(test)]
mod tests {
    use super::*;
    use capital_core::market::{House, Region};

    const T: i64 = 1_798_345_616;

    #[test]
    fn a_house_has_its_items_in_order_while_they_are_fresh() {
        let s = parse(format!(r#"{{"version":1,"updated":{T},"days":7,"houses":{{"eu-normal-blackwater":[[8831,7],[2447,1]],"eu-rp-blackwater":[]}}}}"#).as_bytes()).unwrap();
        let m = MarketKey::new(Region::Eu, "normal", House::Neutral);
        assert_eq!(s.at(&m, T + 86_400), &[(8831, 7), (2447, 1)]);
        assert!(s.at(&MarketKey::new(Region::Us, "normal", House::Neutral), T).is_empty(), "a house not listed");
        assert!(s.at(&m, T + 8 * 86_400).is_empty(), "a week old says nothing any more");
    }

    #[test]
    fn a_list_that_does_not_add_up_is_refused() {
        for body in [
            "{}".to_string(),
            format!(r#"{{"version":2,"updated":{T},"days":7,"houses":{{}}}}"#),
            r#"{"version":1,"updated":null,"days":7,"houses":{}}"#.into(),
            format!(r#"{{"version":1,"updated":{T},"days":7,"houses":{{"eu-normal-horde":[[8831,8]]}}}}"#),
            format!(r#"{{"version":1,"updated":{T},"days":7,"houses":{{"eu-normal-horde":[[0,3]]}}}}"#),
            format!(r#"{{"version":1,"updated":{T},"days":7,"houses":{{"eu-normal-horde":[{}]}}}}"#, vec!["[1,1]"; LIMIT + 1].join(",")),
        ] {
            assert!(parse(body.as_bytes()).is_err(), "{body}");
        }
    }
}
