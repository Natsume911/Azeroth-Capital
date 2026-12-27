//! Where bargains come back: the items to ask the auction house for, each
//! with the price to buy it under.
//!
//! Bargains go, one in three within the hour, but they come back on the same
//! items: the website lists them for every house from the days it has seen
//! ([`capital_sources::spots`], docs/MARKET-DATA.md). The engine reads that
//! list once a day and works out each item's ceiling at the prices of the
//! moment, by the bargains' own rule ([`capital_core::trading::bargain_spots`]):
//! the Trade page shows them, and in game (`spots` in the addon's data) one
//! search asks for all of them at once.

use capital_core::market::MarketKey;
use capital_core::{ItemId, Timestamp};
use capital_sources::spots::{self, Spots};
use capital_store::FetchLog;

use crate::refresh::{too_soon, DAILY, FAILURE_BACKOFF};
use crate::{Engine, EngineError, Result};

/// Setting: the list last read, as JSON; and its fetch log.
const KEY: &str = "market.spots";
const LOG: (&str, &str) = ("market-data", "spots");

impl Engine {
    /// Reads the list the website publishes, at most once a day (after a
    /// failure, again in a few minutes). Returns whether it was read.
    pub fn refresh_spots(&self, now: Timestamp, force: bool) -> Result<bool> {
        let log = self.db().fetch_log(LOG.0, LOG.1)?;
        let wait = if log.last_error.is_some() { FAILURE_BACKOFF } else { DAILY };
        if !force && too_soon(log.last_attempt, wait, now) {
            return Ok(false);
        }
        match spots::published(self.http.as_ref()) {
            Ok(list) => {
                let text = serde_json::to_string(&list).map_err(|e| EngineError::Io(e.to_string()))?;
                let db = self.db();
                db.set_setting(KEY, &text)?;
                db.put_fetch_log(LOG.0, LOG.1, &FetchLog { last_attempt: Some(now), last_success: Some(now), ..Default::default() })?;
                Ok(true)
            }
            Err(e) => {
                self.db().put_fetch_log(LOG.0, LOG.1, &FetchLog { last_attempt: Some(now), last_error: Some(e.to_string()), ..log })?;
                Err(e.into())
            }
        }
    }

    /// A list of its own for the demo's houses.
    pub(crate) fn keep_spots(&self, markets: &[&MarketKey], items: &[(ItemId, u8)], now: Timestamp) -> Result<()> {
        let list = Spots { updated: now, houses: markets.iter().map(|m| (capital_sources::marketdata::house_key(m.region, &m.ruleset, m.house), items.to_vec())).collect() };
        self.db().set_setting(KEY, &serde_json::to_string(&list).map_err(|e| EngineError::Io(e.to_string()))?)?;
        Ok(())
    }

    /// The items of `market` from the list last read, the ones to ask for
    /// first, first; none before the first time.
    pub(crate) fn spot_items(&self, market: &MarketKey, now: Timestamp) -> Result<Vec<(ItemId, u8)>> {
        let list: Option<Spots> = self.db().setting(KEY)?.and_then(|t| serde_json::from_str(&t).ok());
        Ok(list.map(|l| l.at(market, now).to_vec()).unwrap_or_default())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use capital_core::market::{House, Region};
    use capital_core::DAY;
    use capital_sources::http::MockClient;
    use std::sync::Arc;

    const T: i64 = 1_798_345_616;

    #[test]
    fn the_list_is_read_once_a_day_and_kept_after_a_failure() {
        let mock = Arc::new(MockClient::new());
        mock.route(spots::PUBLISHED, 200, format!(r#"{{"version":1,"updated":{T},"days":7,"houses":{{"eu-normal-horde":[[8831,7]]}}}}"#));
        let e = Engine::in_memory(mock.clone()).unwrap();
        let horde = MarketKey::new(Region::Eu, "normal", House::Horde);
        assert!(e.spot_items(&horde, T).unwrap().is_empty(), "nothing read yet");
        assert!(e.refresh_spots(T, false).unwrap());
        assert!(!e.refresh_spots(T + 3_600, false).unwrap(), "once a day");
        assert_eq!(mock.requests.lock().unwrap().len(), 1);
        assert_eq!(e.spot_items(&horde, T).unwrap(), vec![(8831, 7)]);
        mock.route(spots::PUBLISHED, 500, "");
        assert!(e.refresh_spots(T + 2 * DAY, false).is_err());
        assert!(!e.refresh_spots(T + 2 * DAY + 60, false).unwrap(), "not at once");
        assert_eq!(e.spot_items(&horde, T + 2 * DAY).unwrap(), vec![(8831, 7)]);
    }

    #[test]
    fn a_bargain_seen_hours_ago_counts_for_the_chance_it_is_still_there() {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        let market = e.active_market().unwrap();
        let tv = e.trading(&market, None, now).unwrap();
        assert!(!tv.spots.is_empty(), "the demo has a list");
        let priced = tv.priced_at.unwrap();
        let days: std::collections::HashMap<ItemId, u8> = tv.spots.iter().map(|s| (s.item_id, s.days)).collect();
        let flips = |at: i64| {
            let t = e.today_at(&e.settings().unwrap(), &market, None, at, false, Some(10_000_000)).unwrap();
            t.lines.iter().filter(|l| l.kind == "flip").map(|l| (l.item_id, l.quantity, l.outcome.mean as f64, l.why.clone())).collect::<Vec<_>>()
        };
        let (fresh, old) = (flips(priced), flips(priced + 5 * 3_600));
        assert!(!fresh.is_empty(), "the demo has a bargain");
        let mut seen = 0;
        for (item, n, mean, why) in &old {
            let Some((_, m, whole, first)) = fresh.iter().find(|f| f.0 == *item) else { continue };
            assert_eq!(n, m);
            let there = capital_core::trading::still_there(5.0, days.get(item).copied().unwrap_or(0));
            assert!((mean / whole - there).abs() < 0.02, "{item}: {mean} of {whole}, not {there}");
            assert!(why.contains("5 ore fa") || why.contains("5 hours ago"), "{why}");
            assert!(!first.contains("ore fa") && !first.contains("hours ago"), "{first}");
            seen += 1;
        }
        assert!(seen > 0, "still a bargain five hours later");
    }

    #[test]
    fn the_age_of_the_prices_in_words() {
        let s = crate::settings::Settings { language: "en".into(), ..Default::default() };
        let say = |secs| crate::analysis::still_words(&s, secs);
        assert_eq!(say(60), "Prices read less than an hour ago: at this age about 9 bargains in 10 are still there.");
        assert_eq!(say(3_700), "Prices read an hour ago: at this age about 7 bargains in 10 are still there.");
        assert_eq!(say(5 * 3_600), "Prices read 5 hours ago: at this age about 5 bargains in 10 are still there.");
        assert_eq!(say(3 * 86_400), "Prices read 3 days ago: at this age about 2 bargains in 10 are still there.");
    }
}
