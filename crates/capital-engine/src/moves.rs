//! What the items' prices did in the whole world, for the price book.
//!
//! A house's own week does not tell a dump from a fall: what every house did
//! together stays, what one did alone mostly goes in three days
//! ([`capital_core::pricing::toward_world`]). The website works the world's
//! part out every hour from the prices of all of them
//! ([`capital_sources::moves`], docs/MARKET-DATA.md); the engine reads it
//! with its own prices, and the book uses it while the two were read about
//! the same time. Without it every price is judged by the house's own week,
//! as before.

use std::collections::HashMap;

use capital_core::{ItemId, Timestamp};
use capital_sources::moves::{self, Moves};
use capital_store::{FetchLog, Store};

use crate::refresh::{too_soon, FAILURE_BACKOFF};
use crate::{Engine, EngineError, Result};

/// Setting: the moves last read, as JSON; and their fetch log.
const KEY: &str = "market.moves";
const LOG: (&str, &str) = ("market-data", "moves");
/// The website brings them up to date once an hour.
const HOURLY: i64 = 3_000;

impl Engine {
    /// Reads the moves the website publishes, at most once an hour (after a
    /// failure, again in a few minutes). Returns whether they were read.
    pub fn refresh_moves(&self, now: Timestamp) -> Result<bool> {
        let log = self.db().fetch_log(LOG.0, LOG.1)?;
        let wait = if log.last_error.is_some() { FAILURE_BACKOFF } else { HOURLY };
        if too_soon(log.last_attempt, wait, now) {
            return Ok(false);
        }
        match moves::published(self.http.as_ref()) {
            Ok(m) => {
                let text = serde_json::to_string(&m).map_err(|e| EngineError::Io(e.to_string()))?;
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
}

/// The moves to set beside a house's prices read at `taken_at`; none before
/// the first reading, or when the two are hours apart.
pub(crate) fn world_moves(db: &Store, taken_at: Timestamp) -> Result<HashMap<ItemId, f64>> {
    let known: Option<Moves> = db.setting(KEY)?.and_then(|t| serde_json::from_str(&t).ok());
    Ok(known.map(|m| m.at(taken_at)).unwrap_or_default())
}

#[cfg(test)]
mod tests {
    use super::*;
    use capital_sources::http::MockClient;
    use std::sync::Arc;

    const T: i64 = 1_798_345_616;

    #[test]
    fn the_moves_are_read_once_an_hour_and_kept_after_a_failure() {
        let mock = Arc::new(MockClient::new());
        mock.route(moves::PUBLISHED, 200, format!(r#"{{"version":1,"updated":{T},"items":[[2447,-223]]}}"#));
        let e = Engine::in_memory(mock.clone()).unwrap();
        assert!(world_moves(&e.db(), T).unwrap().is_empty(), "nothing read yet");
        assert!(e.refresh_moves(T).unwrap());
        assert!(!e.refresh_moves(T + 600).unwrap(), "once an hour");
        assert_eq!(mock.requests.lock().unwrap().len(), 1);
        assert_eq!(world_moves(&e.db(), T + 600).unwrap(), HashMap::from([(2447, -0.223)]));
        mock.route(moves::PUBLISHED, 500, "");
        assert!(e.refresh_moves(T + 3_600).is_err());
        assert!(!e.refresh_moves(T + 3_660).unwrap(), "not at once");
        assert_eq!(world_moves(&e.db(), T + 3_600).unwrap().len(), 1);
        assert!(world_moves(&e.db(), T + 86_400).unwrap().is_empty(), "yesterday's say nothing of today's prices");
    }
}
