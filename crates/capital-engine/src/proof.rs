//! The proof beside the advice: how the bargains like one turned out.
//!
//! The website follows every bargain the app's rule finds at every auction
//! house and scores it three days later
//! ([`capital_sources::scorecard`], docs/MARKET-DATA.md): it worked when it
//! was back at its resale price and enough units had sold. The engine reads
//! those numbers once a day and says them where it advises a bargain: over
//! the list on the Trade page, under "how reliable" of a line of today's
//! plan, and in game (`proof` in the addon's data). They are the market's
//! results, not the player's: his own are said beside them
//! ([`crate::advice_log`]). Nothing is said without enough of them.

use capital_core::market::MarketKey;
use capital_core::Timestamp;
use capital_sources::scorecard::{self, Scorecard, Share};
use capital_store::FetchLog;

use crate::i18n::{tr, trf};
use crate::refresh::{too_soon, DAILY, FAILURE_BACKOFF};
use crate::settings::Settings;
use crate::{Engine, EngineError, Result};

/// Setting: the numbers last read, as JSON; and their fetch log.
const KEY: &str = "market.scorecard";
const LOG: (&str, &str) = ("market-data", "scorecard");

/// The proof in the addon's data (`proof` in AppData): when the numbers
/// are of, since when (a record under a week old), and of a bargain that
/// sells 5 to 50 a day and one that sells more, how many of a hundred
/// worked.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ProofLines {
    pub at: Timestamp,
    pub steady: Option<Share>,
    pub fast: Option<Share>,
}

/// What a share says: of the bargains like one (`like`), or of those shown.
pub fn words(settings: &Settings, s: &Share, like: bool) -> String {
    let place = if s.house { tr(settings, "in questa casa d'aste", "at this auction house") } else { tr(settings, "in tutte le case d'asta", "at every auction house") };
    let when = match s.since {
        Some(at) => trf(settings, "dal {date}", "since {date}", &[("date", &crate::reset_stock::date_words(at, &settings.language))]),
        None => tr(settings, "negli ultimi 7 giorni", "in the last 7 days"),
    };
    let n = s.percent();
    let args: &[(&str, &dyn std::fmt::Display)] = &[("place", &place), ("when", &when), ("n", &n), ("cases", &s.scored)];
    if like {
        trf(settings, "Occasioni come questa {place} {when}: {n} su 100 sono tornate al prezzo di rivendita entro 3 giorni ({cases} seguite).", "Bargains like this one {place} {when}: {n} in 100 were back at their resale price within 3 days ({cases} followed).", args)
    } else {
        trf(settings, "Occasioni trovate {place} {when}: {n} su 100 sono tornate al prezzo di rivendita entro 3 giorni ({cases} seguite).", "Bargains found {place} {when}: {n} in 100 were back at their resale price within 3 days ({cases} followed).", args)
    }
}

impl Engine {
    /// Reads the scorecard's numbers the website publishes, at most once a
    /// day (after a failure, again in a few minutes). Returns whether they
    /// were read.
    pub fn refresh_scorecard(&self, now: Timestamp, force: bool) -> Result<bool> {
        let log = self.db().fetch_log(LOG.0, LOG.1)?;
        let wait = if log.last_error.is_some() { FAILURE_BACKOFF } else { DAILY };
        if !force && too_soon(log.last_attempt, wait, now) {
            return Ok(false);
        }
        match scorecard::published(self.http.as_ref()) {
            Ok(card) => {
                let text = serde_json::to_string(&card).map_err(|e| EngineError::Io(e.to_string()))?;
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

    /// The numbers last read; none before the first time.
    pub(crate) fn scorecard(&self) -> Result<Option<Scorecard>> {
        Ok(self.db().setting(KEY)?.and_then(|t| serde_json::from_str(&t).ok()))
    }

    /// How the bargains at `market` did, all of them, in words.
    pub(crate) fn bargains_proof(&self, settings: &Settings, market: &MarketKey, now: Timestamp) -> Result<Option<String>> {
        Ok(self.scorecard()?.and_then(|c| c.like(market, None, now)).map(|s| words(settings, &s, false)))
    }

    /// The same for the addon, by the sales a day.
    pub(crate) fn proof_lines(&self, market: &MarketKey, now: Timestamp) -> Result<Option<ProofLines>> {
        let Some(card) = self.scorecard()? else { return Ok(None) };
        let (steady, fast) = (card.like(market, Some(5.0), now), card.like(market, Some(50.0), now));
        Ok((steady.is_some() || fast.is_some()).then_some(ProofLines { at: card.now, steady, fast }))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use capital_core::market::{House, Region};
    use capital_core::DAY;
    use capital_sources::http::MockClient;
    use std::sync::Arc;

    const SINCE: i64 = 1_798_017_981; // 23 December 2026
    const FIRST: i64 = SINCE + 73 * 3_600;

    fn body(now: i64) -> String {
        format!(
            r#"{{"version":1,"app":{{"since":{SINCE},"first":{FIRST},"now":{now},"open":0,"scored":2850,"periods":{{"7":{{"all":{{"all":[5140,2850,2690],"fast":[3972,2269,2171],"steady":[1168,581,519]}},"eu-normal-horde":{{"all":[245,142,133],"fast":[195,120,111],"steady":[10,9,9]}}}}}}}}}}"#
        )
    }

    fn settings(lang: &str) -> Settings {
        Settings { language: lang.into(), ..Settings::default() }
    }

    #[test]
    fn the_numbers_are_read_once_a_day_and_said_in_words() {
        let now = FIRST + 8 * DAY;
        let mock = Arc::new(MockClient::new());
        mock.route(scorecard::PUBLISHED, 200, body(now));
        let e = Engine::in_memory(mock.clone()).unwrap();
        let horde = MarketKey::new(Region::Eu, "normal", House::Horde);
        assert_eq!(e.bargains_proof(&settings("en"), &horde, now).unwrap(), None, "nothing read yet");
        assert!(e.refresh_scorecard(now, false).unwrap());
        assert!(!e.refresh_scorecard(now + 3_600, false).unwrap(), "once a day");
        assert_eq!(mock.requests.lock().unwrap().len(), 1);
        assert_eq!(
            e.bargains_proof(&settings("en"), &horde, now).unwrap().unwrap(),
            "Bargains found at this auction house in the last 7 days: 94 in 100 were back at their resale price within 3 days (142 followed)."
        );
        // Nine that sell slowly are too few to speak for the house.
        let lines = e.proof_lines(&horde, now).unwrap().unwrap();
        assert_eq!(lines.fast.map(|s| (s.percent(), s.scored, s.house)), Some((93, 120, true)));
        assert_eq!(lines.steady.map(|s| (s.percent(), s.scored, s.house)), Some((89, 581, false)));
        assert_eq!(
            words(&settings("it"), &lines.steady.unwrap(), true),
            "Occasioni come questa in tutte le case d'asta negli ultimi 7 giorni: 89 su 100 sono tornate al prezzo di rivendita entro 3 giorni (581 seguite)."
        );
        // Two weeks without the site: the numbers say nothing any more.
        assert_eq!(e.proof_lines(&horde, now + 14 * DAY).unwrap(), None);
    }

    #[test]
    fn a_young_record_says_since_when() {
        let now = FIRST + 4 * DAY;
        let mock = Arc::new(MockClient::new());
        mock.route(scorecard::PUBLISHED, 200, body(now));
        let e = Engine::in_memory(mock).unwrap();
        e.refresh_scorecard(now, false).unwrap();
        let text = e.bargains_proof(&settings("it"), &MarketKey::new(Region::Eu, "normal", House::Horde), now).unwrap().unwrap();
        assert_eq!(text, "Occasioni trovate in questa casa d'aste dal 23 dicembre: 94 su 100 sono tornate al prezzo di rivendita entro 3 giorni (142 seguite).");
    }

    #[test]
    fn a_failure_is_tried_again_in_a_few_minutes_and_keeps_what_was_read() {
        let now = FIRST + 8 * DAY;
        let down = Arc::new(MockClient::new());
        down.route(scorecard::PUBLISHED, 500, "");
        let e = Engine::in_memory(down.clone()).unwrap();
        assert!(e.refresh_scorecard(now, false).is_err());
        assert!(!e.refresh_scorecard(now + 60, false).unwrap());
        assert!(e.refresh_scorecard(now + 3_600, false).is_err());
        assert_eq!(down.requests.lock().unwrap().len(), 2);
        assert!(e.scorecard().unwrap().is_none());
    }
}
