//! Shared results: what came of the advice a player followed, sent to the
//! project's site once a day when the player said yes, so that everybody's
//! figures can be learned from and checked on real results.
//!
//! Nothing is sent before the player's own yes; the answer is asked once,
//! it can be changed at any time, and "stop and delete" asks the site to
//! delete every card of this install.
//!
//! What is sent is the text of [`Engine::share_preview`], to the letter:
//! the cards of the weeks still open ([`capital_core::share`]), built from
//! the addon's records of the last two weeks, which every import refreshes.
//! It goes out at most once a day, on the round of the daily downloads
//! ([`Engine::share_daily`]), to one address; a failure says nothing and is
//! tried again the next day.
//!
//! The install is the random number the addon keeps in the game's save (so
//! two computers on one save are one player); without one, a number made
//! here. When the save's appears later, the cards sent under the first are
//! deleted.

use capital_core::share::{body, cards, Input, ID_LEN, KEY_LEN};
use capital_core::Timestamp;
use capital_savedvars::share::{Identity, Shared};
use capital_sources::share::{self as site, Site};
use serde::{Deserialize, Serialize};

use crate::refresh::DAILY;
use crate::{Engine, EngineError, Result};

/// Setting: the player's answer (`yes`, `no`; none: never asked).
pub(crate) const ANSWER_KEY: &str = "share.answer";
/// Settings: the saves' records of the last two weeks; the number made
/// here; what the site said of itself; what was last sent; the installs
/// whose cards are still to be deleted.
const SAVES_KEY: &str = "share.saves";
const OWN_KEY: &str = "share.identity";
const SITE_KEY: &str = "share.site";
const SENT_KEY: &str = "share.sent";
const DELETE_KEY: &str = "share.delete";
/// Saves kept (accounts of the same player).
const MAX_SAVES: usize = 8;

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

/// A save's records, without a name: who it is (the characters' ids, kept
/// on this computer alone) tells a newer copy of it from another account's.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
struct Save {
    characters: Vec<String>,
    identity: Option<Identity>,
    input: Input,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
struct Checked {
    site: Site,
    at: Timestamp,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
struct Sent {
    /// The install it was sent for.
    id: String,
    key: String,
    /// The text the site last took, and when.
    body: String,
    at: Option<Timestamp>,
    cards: u32,
    /// The last try, taken or not.
    tried: Timestamp,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
struct Deletes {
    installs: Vec<Identity>,
    tried: Timestamp,
}

/// Whether something of `at` is due again at `now`: a day later, or when
/// the clock went back.
fn due(at: Timestamp, now: Timestamp) -> bool {
    at > now || now - at >= DAILY
}

/// A random token of letters and digits, from the system's generator.
fn token(len: usize) -> Result<String> {
    const LETTERS: &[u8; 62] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";
    let mut out = String::with_capacity(len);
    let mut bytes = [0u8; 64];
    while out.len() < len {
        getrandom::getrandom(&mut bytes).map_err(|e| EngineError::Io(format!("random generator: {e}")))?;
        // The bytes past the last whole 62 would favour the first letters.
        out.extend(bytes.iter().filter(|b| **b < 248).map(|b| LETTERS[usize::from(b % 62)] as char).take(len - out.len()));
    }
    Ok(out)
}

impl Engine {
    fn share_read<T: Default + serde::de::DeserializeOwned>(&self, key: &str) -> Result<T> {
        Ok(self.db().setting(key)?.and_then(|t| serde_json::from_str(&t).ok()).unwrap_or_default())
    }

    fn share_write<T: Serialize>(&self, key: &str, value: &T) -> Result<()> {
        let text = serde_json::to_string(value).map_err(|e| EngineError::Io(e.to_string()))?;
        self.db().set_setting(key, &text)?;
        Ok(())
    }

    /// Keeps what a save has to share, in place of what the same account's
    /// save had. It stays on this computer until the player says yes.
    pub(crate) fn keep_share(&self, shared: &Shared, now: Timestamp) -> Result<()> {
        if shared.characters.is_empty() {
            return Ok(());
        }
        let old: Vec<Save> = self.share_read(SAVES_KEY)?;
        let mut input = shared.input.clone();
        input.keep_open(now);
        let mut saves: Vec<Save> = old.iter().filter(|s| !s.characters.iter().any(|c| shared.characters.contains(c))).cloned().collect();
        saves.push(Save { characters: shared.characters.clone(), identity: shared.identity.clone(), input });
        let extra = saves.len().saturating_sub(MAX_SAVES);
        saves.drain(..extra);
        if saves != old {
            self.share_write(SAVES_KEY, &saves)?;
        }
        Ok(())
    }

    /// The install these cards go under: the save's (of several accounts,
    /// always the same one, whichever was read last), else one made here.
    fn share_identity(&self, saves: &[Save]) -> Result<Identity> {
        if let Some(own) = saves.iter().filter_map(|s| s.identity.as_ref()).min_by(|a, b| a.id.cmp(&b.id)) {
            return Ok(own.clone());
        }
        let made: Option<Identity> = self.share_read(OWN_KEY)?;
        if let Some(own) = made {
            return Ok(own);
        }
        let own = Identity { id: token(ID_LEN)?, key: token(KEY_LEN)? };
        self.share_write(OWN_KEY, &own)?;
        Ok(own)
    }

    /// The install, its cards' text and how many cards are in it.
    fn share_body(&self, now: Timestamp) -> Result<(Identity, String, usize)> {
        let saves: Vec<Save> = self.share_read(SAVES_KEY)?;
        let mut input = Input::default();
        for s in &saves {
            input.add(&s.input);
        }
        let own = self.share_identity(&saves)?;
        let cards = cards(&input, now);
        Ok((own.clone(), body(&own.id, &cards), cards.len()))
    }

    pub fn share_status(&self) -> Result<ShareStatus> {
        self.share_status_at(crate::analysis::wall_clock())
    }

    fn share_status_at(&self, now: Timestamp) -> Result<ShareStatus> {
        let answer = self.db().setting(ANSWER_KEY)?;
        let checked: Checked = self.share_read(SITE_KEY)?;
        let sent: Sent = self.share_read(SENT_KEY)?;
        // What the site said two days ago says nothing of today. After a no
        // it is not asked again: what it said last stands, so that the
        // settings can still turn sharing on.
        let fresh = checked.at <= now && now - checked.at < 2 * DAILY;
        Ok(ShareStatus {
            open: may_send(&checked.site) && (fresh || answer.as_deref() == Some("no")),
            asked: answer.is_some(),
            on: answer.as_deref() == Some("yes"),
            last_sent: sent.at,
            cards: sent.cards,
        })
    }

    /// The player's answer. It is asked once; the settings change it.
    pub fn share_answer(&self, yes: bool) -> Result<()> {
        self.db().set_setting(ANSWER_KEY, if yes { "yes" } else { "no" })?;
        if yes {
            // Said again after a "stop and delete" that could not reach the
            // site: what is sent from now on stays.
            let (own, ..) = self.share_body(crate::analysis::wall_clock())?;
            let mut pending: Deletes = self.share_read(DELETE_KEY)?;
            pending.installs.retain(|i| i.id != own.id);
            self.share_write(DELETE_KEY, &pending)?;
        }
        Ok(())
    }

    /// What is sent, as readable JSON: this very text.
    pub fn share_preview(&self) -> Result<String> {
        Ok(self.share_body(crate::analysis::wall_clock())?.1)
    }

    /// What must outlive the data being put back to an older copy: a "no",
    /// and the installs whose cards are still to be deleted.
    pub(crate) fn share_refusal(&self) -> (bool, Option<String>) {
        let db = self.db();
        // (Damaged data may not say: then nothing is kept of it.)
        (db.setting(ANSWER_KEY).ok().flatten().as_deref() == Some("no"), db.setting(DELETE_KEY).ok().flatten())
    }

    /// Writes [`Engine::share_refusal`] into the data put back.
    pub(crate) fn keep_share_refusal(&self, (no, pending): (bool, Option<String>)) -> Result<()> {
        if no {
            self.db().set_setting(ANSWER_KEY, "no")?;
        }
        if let Some(pending) = pending {
            self.db().set_setting(DELETE_KEY, &pending)?;
        }
        Ok(())
    }

    /// The player's answer is a yes, now.
    fn share_on(&self) -> Result<bool> {
        Ok(self.db().setting(ANSWER_KEY)?.as_deref() == Some("yes"))
    }

    /// The day's round: the deletions still to be done, whether the site
    /// takes cards (asked at most once a day, unless the answer was no),
    /// and, after a yes, the cards. Failures are left for tomorrow.
    pub(crate) fn share_daily(&self, now: Timestamp) -> Result<()> {
        let pending: Deletes = self.share_read(DELETE_KEY)?;
        if !pending.installs.is_empty() && due(pending.tried, now) {
            self.share_delete_pending(now)?;
        }
        let answer = self.db().setting(ANSWER_KEY)?;
        if answer.as_deref() == Some("no") {
            return Ok(());
        }
        let mut checked: Checked = self.share_read(SITE_KEY)?;
        if due(checked.at, now) {
            // Anything but the expected answer: it takes none.
            checked = Checked { site: site::site(self.http.as_ref()).unwrap_or_default(), at: now };
            self.share_write(SITE_KEY, &checked)?;
        }
        if answer.as_deref() != Some("yes") || !may_send(&checked.site) {
            return Ok(());
        }
        let mut sent: Sent = self.share_read(SENT_KEY)?;
        if !due(sent.tried, now) {
            return Ok(());
        }
        let (own, text, n) = self.share_body(now)?;
        if n == 0 || (sent.body == text && sent.at.is_some()) {
            return Ok(());
        }
        // Another number than the last time (the save's, in place of the
        // one made here): the first one's cards would count twice.
        if !sent.id.is_empty() && sent.id != own.id {
            let mut pending: Deletes = self.share_read(DELETE_KEY)?;
            pending.installs.push(Identity { id: sent.id.clone(), key: sent.key.clone() });
            self.share_write(DELETE_KEY, &pending)?;
            self.share_delete_pending(now)?;
        }
        // The site can take a minute to answer: a no said meanwhile holds.
        if !self.share_on()? {
            return Ok(());
        }
        sent.tried = now;
        (sent.id, sent.key) = (own.id.clone(), own.key.clone());
        // Written before the answer comes: a site that took the card and
        // did not say so can still be asked to delete it.
        self.share_write(SENT_KEY, &sent)?;
        let answer = site::post(self.http.as_ref(), &text, &own.key);
        if !self.share_on()? {
            // "Stop and delete" while the card was on its way: it goes too.
            let mut pending: Deletes = self.share_read(DELETE_KEY)?;
            pending.installs.push(own);
            self.share_write(DELETE_KEY, &pending)?;
            self.db().delete_setting(SENT_KEY)?;
            return self.share_delete_pending(now);
        }
        if let Ok(taken) = answer {
            (sent.body, sent.at, sent.cards) = (text, Some(now), taken.cards);
            self.share_write(SENT_KEY, &sent)?;
        }
        Ok(())
    }

    /// Asks the site to delete the cards of the installs still waiting for
    /// it; the ones it could not are kept for the next day.
    fn share_delete_pending(&self, now: Timestamp) -> Result<()> {
        let asked: Deletes = self.share_read(DELETE_KEY)?;
        let done: Vec<&Identity> = asked.installs.iter().filter(|i| site::delete(self.http.as_ref(), &i.id, &i.key).is_ok()).collect();
        // Read again: a yes said meanwhile took its install off the list.
        let mut pending: Deletes = self.share_read(DELETE_KEY)?;
        pending.tried = now;
        pending.installs.retain(|i| !done.contains(&i));
        self.share_write(DELETE_KEY, &pending)
    }

    /// Stops sharing and asks the site to delete every card of this install
    /// (also one pasted by hand on the site, under the number of a save).
    pub fn share_delete(&self) -> Result<()> {
        let now = crate::analysis::wall_clock();
        self.db().set_setting(ANSWER_KEY, "no")?;
        let saves: Vec<Save> = self.share_read(SAVES_KEY)?;
        let sent: Sent = self.share_read(SENT_KEY)?;
        let mut pending: Deletes = self.share_read(DELETE_KEY)?;
        pending.installs.extend(saves.into_iter().filter_map(|s| s.identity));
        pending.installs.extend(self.share_read::<Option<Identity>>(OWN_KEY)?);
        if !sent.id.is_empty() {
            pending.installs.push(Identity { id: sent.id, key: sent.key });
        }
        pending.installs.sort_by(|a, b| a.id.cmp(&b.id));
        pending.installs.dedup_by(|a, b| a.id == b.id);
        self.share_write(DELETE_KEY, &pending)?;
        self.db().delete_setting(SENT_KEY)?;
        self.share_delete_pending(now)?;
        let left: Deletes = self.share_read(DELETE_KEY)?;
        if left.installs.is_empty() {
            return Ok(());
        }
        let settings = self.settings()?;
        Err(EngineError::Invalid(crate::i18n::tr(
            &settings,
            "La condivisione è spenta e da qui non parte più niente. Il sito non ha risposto: chiedo di nuovo la cancellazione ogni giorno, finché riesce.",
            "Sharing is off and nothing more is sent. The site did not answer: the deletion is asked again every day until it succeeds.",
        )))
    }
}

/// The site takes cards, and from this version.
fn may_send(s: &Site) -> bool {
    s.open && !capital_sources::updates::is_newer(env!("CARGO_PKG_VERSION"), &s.oldest)
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use capital_core::DAY;
    use capital_sources::http::{HttpRequest, Method, MockClient};
    use capital_sources::share::ADDRESS;

    use super::*;

    /// The time both sides read the shared save at (23 December 2026).
    const NOW: i64 = 1_798_027_200;
    const SAVE: &str = include_str!("../../../fixtures/share_save.lua");
    const OPEN: &str = r#"{"open":true,"v":1,"oldest":"0.1.0","ok":true,"stored":2,"cards":2}"#;

    fn engine(status: u16, body: &str) -> (Engine, Arc<MockClient>) {
        let mock = Arc::new(MockClient::new());
        mock.route(ADDRESS, status, body);
        (Engine::in_memory(mock.clone()).unwrap(), mock)
    }

    fn sent(mock: &MockClient) -> Vec<HttpRequest> {
        std::mem::take(&mut *mock.requests.lock().unwrap())
    }

    fn methods(mock: &MockClient) -> Vec<Method> {
        sent(mock).into_iter().map(|r| r.method).collect()
    }

    #[test]
    fn nothing_is_shared_before_a_yes() {
        let (e, mock) = engine(200, OPEN);
        assert_eq!(e.share_status().unwrap(), ShareStatus::default());
        e.import_saved_variables(SAVE, NOW).unwrap();
        // Not asked yet: only whether the site is open, once a day.
        for hour in 0..30 {
            e.share_daily(NOW + hour * 3_600).unwrap();
        }
        let got = sent(&mock);
        assert_eq!(got.len(), 2);
        assert!(got.iter().all(|r| r.method == Method::Get && r.body.is_none()));
        assert!(e.share_status_at(NOW + DAY).unwrap().open);
        // A no: not even that.
        e.share_answer(false).unwrap();
        e.share_daily(NOW + 5 * DAY).unwrap();
        assert!(sent(&mock).is_empty());
        let s = e.share_status_at(NOW + 5 * DAY).unwrap();
        assert!(s.asked && !s.on && s.last_sent.is_none());
        assert!(s.open, "a no can become a yes months later, in the settings");
    }

    #[test]
    fn after_a_yes_what_the_preview_shows_goes_once_a_day() {
        let (e, mock) = engine(200, OPEN);
        e.import_saved_variables(SAVE, NOW).unwrap();
        e.share_answer(true).unwrap();
        e.share_daily(NOW).unwrap();
        let got = sent(&mock);
        assert_eq!(got.iter().map(|r| r.method.clone()).collect::<Vec<_>>(), [Method::Get, Method::Post]);
        let text = String::from_utf8(got[1].body.clone().unwrap().1).unwrap();
        assert_eq!(text, include_str!("../../../fixtures/share_body.json"), "the text the addon writes too");
        assert_eq!(text, e.share_body(NOW).unwrap().1, "and the preview's");
        for private in ["Liraen", "Ashwood", "Player-", "DemoSecret"] {
            assert!(!text.contains(private), "{private}");
        }
        assert!(got.iter().all(|r| r.url == ADDRESS));
        let s = e.share_status_at(NOW).unwrap();
        assert_eq!((s.on, s.open, s.last_sent, s.cards), (true, true, Some(NOW), 2));
        // Within the day, nothing; the day after, nothing new to say.
        e.share_daily(NOW + 3_600).unwrap();
        e.share_daily(NOW + DAY).unwrap();
        assert_eq!(methods(&mock), [Method::Get]);
        // The week after, the older card is closed: the text changed.
        e.share_daily(NOW + 7 * DAY).unwrap();
        let got = sent(&mock);
        assert_eq!(got.len(), 2);
        let text = String::from_utf8(got[1].body.clone().unwrap().1).unwrap();
        assert!(!text.contains("2026-W51") && text.contains("2026-W52"), "{text}");
        // Two weeks after, there is nothing left to send.
        e.share_daily(NOW + 14 * DAY).unwrap();
        assert_eq!(methods(&mock), [Method::Get]);
    }

    #[test]
    fn a_failure_is_silent_and_tried_the_next_day() {
        let (e, mock) = engine(503, "");
        e.import_saved_variables(SAVE, NOW).unwrap();
        e.share_answer(true).unwrap();
        e.share_daily(NOW).unwrap();
        assert_eq!(methods(&mock), [Method::Get], "closed: no card goes");
        assert!(!e.share_status_at(NOW).unwrap().open);
        // Open, but the card is not taken.
        let (e, mock) = engine(200, r#"{"open":true,"v":1,"oldest":"0.1.0"}"#);
        e.import_saved_variables(SAVE, NOW).unwrap();
        e.share_answer(true).unwrap();
        e.share_daily(NOW).unwrap();
        e.share_daily(NOW + 7_200).unwrap();
        assert_eq!(methods(&mock), [Method::Get, Method::Post]);
        assert_eq!(e.share_status_at(NOW).unwrap().last_sent, None);
        e.share_daily(NOW + DAY).unwrap();
        assert_eq!(methods(&mock), [Method::Get, Method::Post], "tried again");
        // A version older than the site's oldest neither asks nor sends.
        let (e, mock) = engine(200, r#"{"open":true,"v":1,"oldest":"99.0.0"}"#);
        e.import_saved_variables(SAVE, NOW).unwrap();
        e.share_answer(true).unwrap();
        e.share_daily(NOW).unwrap();
        assert_eq!(methods(&mock), [Method::Get]);
        assert!(!e.share_status_at(NOW).unwrap().open);
    }

    #[test]
    fn stop_and_delete_deletes_everything_and_keeps_trying() {
        let (e, mock) = engine(200, OPEN);
        e.import_saved_variables(SAVE, NOW).unwrap();
        e.share_answer(true).unwrap();
        e.share_daily(NOW).unwrap();
        sent(&mock);
        e.share_delete().unwrap();
        let got = sent(&mock);
        assert_eq!(got.len(), 1);
        assert_eq!(got[0].method, Method::Delete);
        let header = |k: &str| got[0].headers.iter().find(|h| h.0 == k).map(|h| h.1.clone());
        assert_eq!(header("X-Share-Id").as_deref(), Some("Demo0000000000000Card1"));
        assert_eq!(header("X-Share-Key").as_deref(), Some("DemoSecret00000000000000000000000000000Card"));
        let s = e.share_status().unwrap();
        assert!(s.asked && !s.on && s.last_sent.is_none() && s.cards == 0);
        e.share_daily(NOW + DAY).unwrap();
        assert!(sent(&mock).is_empty(), "done: nothing more");

        // The site does not answer: off at once, the deletion asked daily.
        let (e, mock) = engine(503, "");
        e.import_saved_variables(SAVE, NOW).unwrap();
        e.share_answer(true).unwrap();
        let said = e.share_delete().unwrap_err().to_string();
        assert!(said.contains("Sharing is off") || said.contains("spenta"), "{said}");
        assert!(!e.share_status().unwrap().on);
        sent(&mock);
        let today = crate::analysis::wall_clock();
        e.share_daily(today + 60).unwrap();
        assert!(sent(&mock).is_empty());
        mock.route(ADDRESS, 200, OPEN);
        e.share_daily(today + 2 * DAY).unwrap();
        assert_eq!(methods(&mock), [Method::Delete]);
    }

    /// A site that answers slowly: while the first request of a kind is on
    /// its way, the player does something.
    struct Slow {
        site: MockClient,
        during: std::sync::Mutex<Option<(Method, fn(&Engine))>>,
        engine: std::sync::OnceLock<std::sync::Weak<Engine>>,
    }

    impl capital_sources::http::HttpClient for Slow {
        fn send(&self, request: &HttpRequest) -> std::result::Result<capital_sources::http::HttpResponse, capital_sources::http::HttpError> {
            let mut during = self.during.lock().unwrap();
            let meets = during.as_ref().is_some_and(|(m, _)| *m == request.method);
            let act = if meets { during.take() } else { None };
            drop(during);
            if let Some((_, act)) = act {
                act(&self.engine.get().and_then(std::sync::Weak::upgrade).unwrap());
            }
            self.site.send(request)
        }
    }

    fn slow(status: u16, during: Method, act: fn(&Engine)) -> (Arc<Engine>, Arc<Slow>) {
        let s = Arc::new(Slow { site: MockClient::new(), during: std::sync::Mutex::new(Some((during, act))), engine: Default::default() });
        s.site.route(ADDRESS, status, OPEN);
        let e = Arc::new(Engine::in_memory(s.clone()).unwrap());
        s.engine.set(Arc::downgrade(&e)).unwrap();
        e.import_saved_variables(SAVE, NOW).unwrap();
        (e, s)
    }

    #[test]
    fn switched_off_while_the_site_is_asked_nothing_goes() {
        for off in [(|e| e.share_answer(false).unwrap()) as fn(&Engine), |e| e.share_delete().unwrap()] {
            let (e, s) = slow(200, Method::Get, off);
            e.share_answer(true).unwrap();
            e.share_daily(NOW).unwrap();
            assert!(!methods(&s.site).contains(&Method::Post), "the player had said no before the card left");
            assert!(!e.share_status().unwrap().on);
        }
    }

    #[test]
    fn a_yes_while_a_deletion_waits_for_the_site_stands() {
        let (e, s) = slow(503, Method::Delete, |e| e.share_answer(true).unwrap());
        e.share_answer(true).unwrap();
        e.share_delete().unwrap();
        assert!(e.share_status().unwrap().on);
        // The deletion that failed is not asked again: the cards sent since
        // the new yes would go with it.
        sent(&s.site);
        s.site.route(ADDRESS, 200, OPEN);
        let today = crate::analysis::wall_clock();
        e.share_daily(today + 2 * DAY).unwrap();
        assert!(!methods(&s.site).contains(&Method::Delete));
    }

    #[test]
    fn the_install_is_the_saves_and_a_number_made_here_gives_way() {
        let (e, mock) = engine(200, OPEN);
        // A save of an addon that keeps no number yet.
        let old = SAVE.replace("Demo0000000000000Card1", "none");
        e.import_saved_variables(&old, NOW).unwrap();
        e.share_answer(true).unwrap();
        e.share_daily(NOW).unwrap();
        let first = String::from_utf8(sent(&mock)[1].body.clone().unwrap().1).unwrap();
        let made: Option<Identity> = e.share_read(OWN_KEY).unwrap();
        let made = made.unwrap();
        assert!(capital_core::share::valid_token(&made.id, ID_LEN) && capital_core::share::valid_token(&made.key, KEY_LEN) && first.contains(&made.id));
        // The addon updated: its number takes over, the first's cards go.
        e.import_saved_variables(SAVE, NOW + DAY).unwrap();
        e.share_daily(NOW + DAY).unwrap();
        let got = sent(&mock);
        assert_eq!(got.iter().map(|r| r.method.clone()).collect::<Vec<_>>(), [Method::Get, Method::Delete, Method::Post]);
        assert!(got[1].headers.iter().any(|h| h.1 == made.id));
        // Another account's save adds up under one install.
        let second = SAVE.replace("Player-0000-", "Player-0001-").replace("Demo0000000000000Card1", "Demo0000000000000Card2");
        e.import_saved_variables(&second, NOW + DAY).unwrap();
        let (own, text, _) = e.share_body(NOW + DAY).unwrap();
        assert_eq!(own.id, "Demo0000000000000Card1");
        assert!(text.contains(r#""minutes": 91, "coins": 7200"#), "{text}");
        // The same save read again changes nothing.
        e.import_saved_variables(SAVE, NOW + DAY).unwrap();
        assert_eq!(e.share_body(NOW + DAY).unwrap().1, text);
    }
}
