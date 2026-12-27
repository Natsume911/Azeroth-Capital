//! What each item's price did in the whole world, as the website publishes
//! it (`/prices/moves.json`, `site/moves.py`, docs/MARKET-DATA.md): the
//! median, over the houses that have it, of `ln(today's price / its usual
//! one)`. Here the file is only read and checked; what it says of the days
//! ahead is [`capital_core::pricing::toward_world`]'s.

use std::collections::HashMap;

use serde::{Deserialize, Serialize};

use capital_core::{ItemId, Timestamp};

use crate::http::HttpClient;
use crate::{Result, SourceError};

/// Where the website publishes them, brought up to date every hour.
pub const PUBLISHED: &str = "https://azerothcapital.com/prices/moves.json";
const MAX: usize = 1024 * 1024;
const VERSION: u32 = 1;
const LIMIT: usize = 30_000;
/// The furthest a move may be from the usual price, in thousandths of a
/// logarithm (a thousand times it): more is no price.
const FURTHEST: i32 = 6_908;
/// How far apart in time the moves and a house's prices may be read and
/// still be set side by side.
pub const TOGETHER: i64 = 6 * 3_600;

/// Every item's move ([`Moves::at`]).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Moves {
    /// When the prices they come from were read.
    pub updated: Timestamp,
    /// (item, `ln(today / usual)` in thousandths).
    pub items: Vec<(ItemId, i32)>,
}

impl Moves {
    /// The moves to set beside prices read at `taken_at`: none when the two
    /// are more than [`TOGETHER`] apart.
    pub fn at(&self, taken_at: Timestamp) -> HashMap<ItemId, f64> {
        if (taken_at - self.updated).abs() > TOGETHER {
            return HashMap::new();
        }
        self.items.iter().map(|&(id, w)| (id, f64::from(w) / 1000.0)).collect()
    }
}

#[derive(Deserialize)]
struct Raw {
    version: u32,
    updated: Option<Timestamp>,
    items: Vec<(ItemId, i32)>,
}

/// Reads the published file. One that does not add up is refused whole.
pub fn parse(body: &[u8]) -> Result<Moves> {
    let bad = |detail: String| SourceError::Schema { service: "world price moves", detail };
    let raw: Raw = serde_json::from_slice(body).map_err(|e| bad(e.to_string()))?;
    if raw.version != VERSION {
        return Err(bad(format!("version {}", raw.version)));
    }
    let updated = raw.updated.filter(|t| *t > 0).ok_or_else(|| bad("without a date".into()))?;
    if raw.items.len() > LIMIT || raw.items.iter().any(|&(id, w)| id == 0 || !(-FURTHEST..=FURTHEST).contains(&w)) {
        return Err(bad("numbers that do not add up".into()));
    }
    Ok(Moves { updated, items: raw.items })
}

/// Downloads and reads it. Nothing about the player is sent.
pub fn published(http: &dyn HttpClient) -> Result<Moves> {
    let resp = crate::updates::get(http, PUBLISHED, MAX, "application/json")?;
    parse(&resp.body)
}

#[cfg(test)]
mod tests {
    use super::*;

    const T: i64 = 1_798_345_616;

    #[test]
    fn the_moves_go_with_prices_read_about_when_they_were() {
        let m = parse(format!(r#"{{"version":1,"updated":{T},"items":[[2447,-223],[8831,95]]}}"#).as_bytes()).unwrap();
        assert_eq!(m.at(T + 3_600), HashMap::from([(2447, -0.223), (8831, 0.095)]));
        assert_eq!(m.at(T - TOGETHER).len(), 2);
        assert!(m.at(T + TOGETHER + 1).is_empty() && m.at(T - TOGETHER - 1).is_empty());
    }

    #[test]
    fn a_file_that_does_not_add_up_is_refused() {
        for body in [
            "{}".to_string(),
            format!(r#"{{"version":2,"updated":{T},"items":[]}}"#),
            r#"{"version":1,"updated":null,"items":[]}"#.into(),
            format!(r#"{{"version":1,"updated":{T},"items":[[0,1]]}}"#),
            format!(r#"{{"version":1,"updated":{T},"items":[[7,-6909]]}}"#),
            format!(r#"{{"version":1,"updated":{T},"items":[[7,1.5]]}}"#),
            format!(r#"{{"version":1,"updated":{T},"items":[{}]}}"#, vec!["[1,1]"; LIMIT + 1].join(",")),
        ] {
            assert!(parse(body.as_bytes()).is_err(), "{}", &body[..body.len().min(80)]);
        }
    }
}
