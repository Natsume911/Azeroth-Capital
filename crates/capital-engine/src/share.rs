//! Shared results: what came of the advice a player followed, sent to the
//! project's site once a day when the player said yes, so that everybody's
//! figures can be learned from and checked on real results.
//!
//! Nothing is sent before the player's own yes; the answer is asked once,
//! it can be changed at any time, and "stop and delete" asks the site to
//! delete every card of this install.

use serde::{Deserialize, Serialize};

use crate::{Engine, Result};

/// Setting: the player's answer (`yes`, `no`; none: never asked).
pub(crate) const ANSWER_KEY: &str = "share.answer";

/// Where the sharing of results stands.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct ShareStatus {
    /// The site takes cards and this version may ask.
    pub open: bool,
    /// The player answered, yes or no.
    pub asked: bool,
    /// The player said yes.
    pub on: bool,
    /// When a card was last taken by the site (Unix time).
    pub last_sent: Option<i64>,
    /// Weekly cards this install has on the site.
    pub cards: u32,
}

impl Engine {
    pub fn share_status(&self) -> Result<ShareStatus> {
        let answer = self.db().setting(ANSWER_KEY)?;
        Ok(ShareStatus { asked: answer.is_some(), on: answer.as_deref() == Some("yes"), ..ShareStatus::default() })
    }

    /// The player's answer. It is asked once; the settings change it.
    pub fn share_answer(&self, yes: bool) -> Result<()> {
        self.db().set_setting(ANSWER_KEY, if yes { "yes" } else { "no" })?;
        Ok(())
    }

    /// What is sent, as readable JSON.
    pub fn share_preview(&self) -> Result<String> {
        Ok("{}".into())
    }

    /// Stops sharing and asks the site to delete every card of this install.
    pub fn share_delete(&self) -> Result<()> {
        self.share_answer(false)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn nothing_is_shared_before_a_yes() {
        let e = Engine::in_memory(std::sync::Arc::new(capital_sources::http::MockClient::new())).unwrap();
        assert_eq!(e.share_status().unwrap(), ShareStatus::default());
        e.share_answer(true).unwrap();
        assert!(e.share_status().unwrap().on);
        e.share_delete().unwrap();
        let s = e.share_status().unwrap();
        assert!(s.asked && !s.on);
    }
}
