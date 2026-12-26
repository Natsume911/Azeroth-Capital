//! The bargain scorecard's numbers as the website publishes them
//! (`/prices/scorecard.json`, `site/scorecard.py`, docs/MARKET-DATA.md): of
//! the bargains the app's own rule finds in every auction house's hourly
//! data, how many were back at their resale price within three days. The
//! record starts and is kept there; here it is only read, checked, and
//! asked for the bargains like one.

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};

use capital_core::market::MarketKey;
use capital_core::Timestamp;

use crate::http::HttpClient;
use crate::{Result, SourceError};

/// Where the website publishes them, brought up to date every hour.
pub const PUBLISHED: &str = "https://azerothcapital.com/prices/scorecard.json";
/// The page that explains them.
pub const PAGE: &str = "https://azerothcapital.com/markets/bargain-scorecard/";
const MAX: usize = 512 * 1024;
const VERSION: u32 = 1;
const DAY: i64 = 86_400;
/// The days a share is given for, and the hours a bargain is followed.
pub const DAYS: i64 = 7;
const FOLLOWED: i64 = 72 * 3_600;
/// Bargains scored under which a share says nothing (`MIN_SCORED`).
pub const LEAST: u64 = 20;
/// Days of results under which even many bargains are one market's mood.
pub const LEAST_DAYS: i64 = 3;
/// How old the numbers may be and still be given.
const OLD: i64 = 7 * DAY;

/// Shown, scored, back at their resale price.
type Counts = (u64, u64, u64);

/// The numbers of the last [`DAYS`] days: by house (`all`: every house)
/// and by sales a day (`steady`, `fast`, `all`).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Scorecard {
    /// When the rule began to be followed, when its first bargain was
    /// scored, and when these numbers were worked out.
    pub since: Timestamp,
    pub first: Timestamp,
    pub now: Timestamp,
    pub houses: BTreeMap<String, BTreeMap<String, Counts>>,
}

/// How the bargains like one did: `worked` of `scored`, at the house alone
/// or (`house` false) at every house; `since`, the day the first of them was
/// shown, when the record is younger than [`DAYS`] days of results.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Share {
    pub worked: u64,
    pub scored: u64,
    pub house: bool,
    pub since: Option<Timestamp>,
}

impl Share {
    /// Of a hundred: never 100 unless every one worked, nor 0 unless none.
    pub fn percent(&self) -> u32 {
        if self.worked >= self.scored {
            return 100;
        }
        if self.worked == 0 {
            return 0;
        }
        ((self.worked as f64 * 100.0 / self.scored as f64).round() as u32).clamp(1, 99)
    }
}

/// The group of a bargain by its sales a day (`site/scorecard.py`
/// `bucket`): the rule asks 5 at least.
pub fn group(sold_per_day: Option<f64>) -> &'static str {
    match sold_per_day {
        Some(s) if s >= 50.0 => "fast",
        Some(s) if s >= 5.0 => "steady",
        _ => "all",
    }
}

impl Scorecard {
    /// The bargains like one at `market` that sells `sold_per_day` (none:
    /// all of the house's): this house's that sell as much, else every
    /// house's that do, else every one. `None` before three days of results
    /// ([`LEAST_DAYS`]), with too few, or once the numbers are old.
    pub fn like(&self, market: &MarketKey, sold_per_day: Option<f64>, now: Timestamp) -> Option<Share> {
        if self.first <= 0 || self.now < self.first + LEAST_DAYS * DAY || now - self.now > OLD || self.now - now > DAY {
            return None;
        }
        let since = (self.now - self.first < DAYS * DAY).then_some(self.since);
        let key = crate::marketdata::house_key(market.region, &market.ruleset, market.house);
        let g = group(sold_per_day);
        let of = |house: &str, group: &str, own: bool| {
            let &(_, scored, worked) = self.houses.get(house)?.get(group)?;
            (scored >= LEAST).then_some(Share { worked, scored, house: own, since })
        };
        of(&key, g, true).or_else(|| of("all", g, false)).or_else(|| of("all", "all", false))
    }
}

#[derive(Deserialize)]
struct Raw {
    version: u32,
    app: Option<RawApp>,
}

#[derive(Deserialize)]
struct RawApp {
    since: Option<Timestamp>,
    first: Option<Timestamp>,
    now: Timestamp,
    periods: BTreeMap<String, BTreeMap<String, BTreeMap<String, Counts>>>,
}

/// Reads the published numbers of the app's own rule. Numbers that do not
/// add up are refused whole.
pub fn parse(body: &[u8]) -> Result<Scorecard> {
    let bad = |detail: String| SourceError::Schema { service: "bargain scorecard", detail };
    let raw: Raw = serde_json::from_slice(body).map_err(|e| bad(e.to_string()))?;
    if raw.version != VERSION {
        return Err(bad(format!("version {}", raw.version)));
    }
    let app = raw.app.ok_or_else(|| bad("without the app's rule".into()))?;
    let (Some(since), Some(first)) = (app.since, app.first) else { return Err(bad("not started".into())) };
    let mut houses = app.periods.into_iter().find(|(d, _)| *d == DAYS.to_string()).map(|(_, h)| h).ok_or_else(|| bad(format!("without the last {DAYS} days")))?;
    if since <= 0 || first < since + FOLLOWED || houses.len() > 200 || houses.values().flat_map(|h| h.values()).any(|&(shown, scored, worked)| worked > scored || scored > shown) {
        return Err(bad("numbers that do not add up".into()));
    }
    for groups in houses.values_mut() {
        groups.retain(|g, _| matches!(g.as_str(), "steady" | "fast" | "all"));
    }
    Ok(Scorecard { since, first, now: app.now, houses })
}

/// Downloads and reads them. Nothing about the player is sent.
pub fn published(http: &dyn HttpClient) -> Result<Scorecard> {
    let resp = crate::updates::get(http, PUBLISHED, MAX, "application/json")?;
    parse(&resp.body)
}

#[cfg(test)]
mod tests {
    use super::*;
    use capital_core::market::{House, Region};

    const T0: i64 = 1_798_017_981;

    fn body(first: i64, now: i64, houses: &str) -> String {
        format!(r#"{{"version":1,"since":1,"first":2,"now":3,"open":0,"scored":0,"periods":{{"7":{{}},"30":{{}}}},"app":{{"since":{T0},"first":{first},"now":{now},"open":1685,"scored":2850,"periods":{{"7":{houses},"30":{{}}}}}}}}"#)
    }

    const HOUSES: &str = r#"{"all":{"all":[5140,2850,2690],"fast":[3972,2269,2171],"steady":[1168,581,519]},"eu-normal-horde":{"all":[245,142,133],"fast":[195,120,111],"steady":[50,22,22]},"eu-normal-blackwater":{"all":[40,19,19],"fast":[40,19,19]}}"#;

    #[test]
    fn a_bargain_is_told_how_the_ones_like_it_did() {
        let first = T0 + 73 * 3_600;
        let now = first + 8 * DAY;
        let card = parse(body(first, now, HOUSES).as_bytes()).unwrap();
        let house = |h| MarketKey::new(Region::Eu, "normal", h);
        let of = |h, s| card.like(&house(h), s, now + 3_600).unwrap();
        // Its own house's that sell as much.
        assert_eq!(of(House::Horde, Some(300.0)), Share { worked: 111, scored: 120, house: true, since: None });
        assert_eq!(of(House::Horde, Some(300.0)).percent(), 93);
        assert_eq!(of(House::Horde, Some(5.0)).percent(), 100, "every one of 22");
        assert_eq!(of(House::Horde, None).scored, 142, "the house's, whatever they sell");
        // Too few there: every house's.
        assert_eq!(of(House::Neutral, Some(60.0)), Share { worked: 2171, scored: 2269, house: false, since: None });
        assert_eq!(of(House::Alliance, Some(20.0)).percent(), 89);
        // Never 100 of 100 when one did not.
        assert_eq!(Share { worked: 999, scored: 1000, house: true, since: None }.percent(), 99);
        assert_eq!(Share { worked: 1, scored: 1000, house: true, since: None }.percent(), 1);
    }

    #[test]
    fn a_young_or_an_old_record_says_so_or_nothing() {
        let first = T0 + 73 * 3_600;
        let m = MarketKey::new(Region::Eu, "normal", House::Horde);
        let at = |now: i64| parse(body(first, now, HOUSES).as_bytes()).unwrap();
        assert!(at(first + 2 * DAY).like(&m, None, first + 2 * DAY).is_none(), "two days of results: nothing yet");
        assert_eq!(at(first + 3 * DAY).like(&m, None, first + 3 * DAY).unwrap().since, Some(T0), "under a week: since when");
        assert_eq!(at(first + 7 * DAY).like(&m, None, first + 7 * DAY).unwrap().since, None);
        let old = at(first + 9 * DAY);
        assert!(old.like(&m, None, first + 15 * DAY).is_some());
        assert!(old.like(&m, None, first + 17 * DAY).is_none(), "a week old");
        assert!(old.like(&m, None, first).is_none(), "from days to come");
    }

    #[test]
    fn what_does_not_add_up_is_refused() {
        let first = T0 + 73 * 3_600;
        let ok = body(first, first + DAY, HOUSES);
        assert!(parse(ok.as_bytes()).is_ok());
        for broken in [
            ok.replace("\"version\":1", "\"version\":2"),
            ok.replace("[245,142,133]", "[245,142,143]"),
            ok.replace("[245,142,133]", "[141,142,133]"),
            ok.replace("[245,142,133]", "[245,-1,133]"),
            ok.replace(&format!("\"first\":{first}"), &format!("\"first\":{T0}")),
            ok.replace(&format!("\"first\":{first}"), "\"first\":null"),
            ok.replace("\"app\"", "\"other\""),
            "<html>".to_string(),
        ] {
            assert!(parse(broken.as_bytes()).is_err(), "{broken}");
        }
    }
}
