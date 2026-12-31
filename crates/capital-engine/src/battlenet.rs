//! Battle.net account link and character profiles.
//!
//! * **Link** (once): the app opens Blizzard's login page in the browser;
//!   Blizzard sends the browser back to `http://127.0.0.1:47615/callback`
//!   (an IP literal, as RFC 8252 advises: `localhost` could resolve to an
//!   IPv6 port another program holds), where a listener bound to the IPv4
//!   loopback only, for a few minutes, receives the authorization code.
//!   The `state` value (128 random bits) must match and the `Host` header
//!   must name the loopback address, so no other page can inject a code
//!   (CSRF, DNS rebinding). The code becomes a user token, used once to list
//!   the account's characters and then dropped.
//! * **Sync** (any time, no login): the public profile and professions of
//!   every known character, with the app's own client-credentials token.
//!
//! Profile data is Blizzard API content: it is refreshed at every sync and
//! expires after 30 days without one ([`Engine::expire_profile_data`]).

use std::collections::BTreeMap;
use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::atomic::Ordering;
use std::time::{Duration, Instant};

use serde::{Deserialize, Serialize};

use capital_core::character::{Character, PROFILE_ID_PREFIX};
use capital_core::market::Region;
use capital_core::{Timestamp, DAY};
use capital_sources::blizzard::{AccessToken, Blizzard, Credentials};
use capital_sources::profile::{authorize_url, AccountCharacter, CharacterProfessions, CharacterProfile};

use crate::i18n::{tr, trf};
use crate::{Engine, EngineError, Result};

/// Port of the redirect URL. The player registers
/// `http://127.0.0.1:47615/callback` on their Battle.net API client.
pub const REDIRECT_PORT: u16 = 47615;
/// How long Blizzard profile data may be kept without a refresh.
pub const PROFILE_TTL: i64 = 30 * DAY;
/// Characters refreshed per sync, at two requests each.
pub const MAX_PROFILE_SYNC: usize = 60;
/// Automatic syncs happen at most this often.
pub const AUTO_SYNC_INTERVAL: i64 = 6 * 3_600;
const MAX_REQUEST: usize = 8 * 1024;
/// A connection must deliver its request within this time.
const REQUEST_DEADLINE: Duration = Duration::from_secs(3);
const SYNCED_AT: &str = "profiles.synced_at";

pub fn redirect_uri_for(port: u16) -> String {
    format!("http://127.0.0.1:{port}/callback")
}

pub fn redirect_uri() -> String {
    redirect_uri_for(REDIRECT_PORT)
}

pub(crate) struct LinkSession {
    listeners: Vec<TcpListener>,
    state: String,
    region: Region,
    creds: Credentials,
    port: u16,
}

/// Outcome of a link or sync.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct ProfileSyncReport {
    /// Characters listed by the account (link only).
    pub account_characters: u32,
    /// New characters, known only from Battle.net so far.
    pub added: u32,
    /// Characters whose profile was refreshed.
    pub updated: u32,
    /// Characters without a public profile: below level 10, never logged
    /// out, or hidden by the player's privacy settings.
    pub hidden: u32,
    /// Known recipes across the refreshed characters.
    pub known_recipes: u32,
}

/// What the browser brought back to the listener.
#[derive(Debug, PartialEq, Eq)]
pub(crate) enum Callback {
    Code(String),
    Denied(String),
    /// Another path, a missing or wrong `state`: not ours, keep waiting.
    Ignored,
}

fn random_state() -> Result<String> {
    let mut bytes = [0u8; 16];
    getrandom::getrandom(&mut bytes).map_err(|e| EngineError::Io(format!("random generator: {e}")))?;
    Ok(bytes.iter().map(|b| format!("{b:02x}")).collect())
}

fn percent_decode(s: &str) -> Option<String> {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        match bytes[i] {
            b'%' => {
                let hex = std::str::from_utf8(bytes.get(i + 1..i + 3)?).ok()?;
                out.push(u8::from_str_radix(hex, 16).ok()?);
                i += 3;
            }
            b'+' => {
                out.push(b' ');
                i += 1;
            }
            b => {
                out.push(b);
                i += 1;
            }
        }
    }
    String::from_utf8(out).ok()
}

/// Compares without stopping at the first difference.
fn same_secret(a: &str, b: &str) -> bool {
    a.len() == b.len() && a.bytes().zip(b.bytes()).fold(0u8, |acc, (x, y)| acc | (x ^ y)) == 0
}

/// Reads the request target of the redirect (`/callback?code=…&state=…`).
pub(crate) fn parse_callback(target: &str, state: &str) -> Callback {
    let (path, query) = target.split_once('?').unwrap_or((target, ""));
    if path != "/callback" {
        return Callback::Ignored;
    }
    let mut params: BTreeMap<String, String> = BTreeMap::new();
    for pair in query.split('&').filter(|p| !p.is_empty()).take(16) {
        let (k, v) = pair.split_once('=').unwrap_or((pair, ""));
        if let (Some(k), Some(v)) = (percent_decode(k), percent_decode(v)) {
            params.entry(k).or_insert(v);
        }
    }
    match params.get("state") {
        Some(s) if same_secret(s, state) => {}
        _ => return Callback::Ignored,
    }
    if let Some(err) = params.get("error") {
        let detail = params.get("error_description").unwrap_or(err);
        return Callback::Denied(detail.chars().filter(|c| !c.is_control()).take(200).collect());
    }
    match params.get("code") {
        Some(code) if !code.is_empty() && code.len() <= 512 && code.chars().all(|c| c.is_ascii_graphic()) => Callback::Code(code.clone()),
        _ => Callback::Denied("no authorization code".into()),
    }
}

fn page(title: &str, text: &str) -> String {
    format!(
        "<!doctype html><html lang=\"it\"><meta charset=\"utf-8\"><title>Azeroth Capital</title>\
         <body style=\"font:16px -apple-system,system-ui,sans-serif;background:#111318;color:#e8e2d0;display:flex;align-items:center;justify-content:center;height:90vh\">\
         <div style=\"max-width:460px;text-align:center\"><h2 style=\"color:#d9b866\">{title}</h2><p>{text}</p></div></body></html>"
    )
}

fn respond(stream: &mut TcpStream, status: &str, body: &str) {
    let head = format!(
        "HTTP/1.1 {status}\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\
         Cache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\n\
         Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'\r\n\r\n",
        body.len()
    );
    let _ = stream.write_all(head.as_bytes()).and_then(|_| stream.write_all(body.as_bytes()));
}

/// The `Host` header of the request, lowercased.
fn host_header(head: &str) -> Option<String> {
    head.lines().skip(1).find_map(|l| {
        let (k, v) = l.split_once(':')?;
        k.trim().eq_ignore_ascii_case("host").then(|| v.trim().to_ascii_lowercase())
    })
}

fn handle(mut stream: TcpStream, state: &str, port: u16) -> Callback {
    let _ = stream.set_nonblocking(false);
    let _ = stream.set_write_timeout(Some(Duration::from_secs(2)));
    // One deadline for the whole request: a slow sender cannot hold the
    // listener.
    let deadline = Instant::now() + REQUEST_DEADLINE;
    let mut buf = Vec::with_capacity(1024);
    let mut chunk = [0u8; 1024];
    while buf.len() < MAX_REQUEST && !buf.windows(4).any(|w| w == b"\r\n\r\n") {
        let left = deadline.saturating_duration_since(Instant::now());
        if left.is_zero() || stream.set_read_timeout(Some(left)).is_err() {
            return Callback::Ignored;
        }
        match stream.read(&mut chunk) {
            Ok(0) | Err(_) => break,
            Ok(n) => buf.extend_from_slice(&chunk[..n]),
        }
    }
    let head = String::from_utf8_lossy(&buf);
    let mut parts = head.lines().next().unwrap_or_default().split(' ');
    let (method, target) = (parts.next().unwrap_or_default(), parts.next().unwrap_or_default());
    // DNS rebinding: a page on another domain that resolves to 127.0.0.1
    // still sends its own name as Host.
    let host_ok = host_header(&head).is_some_and(|h| h == format!("127.0.0.1:{port}"));
    let result = if method == "GET" && host_ok { parse_callback(target, state) } else { Callback::Ignored };
    match &result {
        Callback::Code(_) => respond(
            &mut stream,
            "200 OK",
            &page("Account collegato", "Puoi chiudere questa finestra e tornare ad Azeroth Capital.<br><small>Account linked: you can close this window.</small>"),
        ),
        Callback::Denied(_) => respond(
            &mut stream,
            "200 OK",
            &page("Accesso non concesso", "Battle.net non ha autorizzato l'accesso. Torna all'app per riprovare.<br><small>Access was not granted.</small>"),
        ),
        Callback::Ignored => respond(&mut stream, "404 Not Found", &page("Azeroth Capital", "Pagina non trovata.")),
    }
    result
}

/// Splits a stored name ("First Surname") into its two parts.
pub(crate) fn split_name(full: &str) -> (String, Option<String>) {
    match full.trim().split_once(' ') {
        Some((first, rest)) => (first.to_string(), Some(rest.trim().to_string()).filter(|s| !s.is_empty())),
        None => (full.trim().to_string(), None),
    }
}

fn full_name(name: &str, surname: Option<&str>) -> String {
    match surname {
        Some(s) => format!("{name} {s}"),
        None => name.to_string(),
    }
}

/// Folds Battle.net data into a character. Data the addon observed in the
/// game wins where both exist; the profile fills what the addon lacks.
pub(crate) fn apply_profile(
    c: &mut Character,
    account: Option<&AccountCharacter>,
    profile: Option<&CharacterProfile>,
    professions: Option<&CharacterProfessions>,
    now: Timestamp,
) {
    let only = c.profile_only();
    if let Some(a) = account {
        c.battlenet_id = Some(a.id);
        c.level = c.level.max(a.level);
        if only || c.faction.is_empty() {
            c.faction = a.faction.clone().unwrap_or_else(|| c.faction.clone());
        }
        c.class = c.class.clone().or_else(|| a.class.clone());
        c.race = c.race.clone().or_else(|| a.race.clone());
    }
    if let Some(p) = profile {
        c.battlenet_id = Some(p.id);
        c.level = c.level.max(p.level);
        if let Some(r) = &p.ruleset {
            if only || c.ruleset.is_empty() || c.ruleset == "unknown" {
                c.ruleset = r.clone();
            }
        }
        if only || c.faction.is_empty() {
            c.faction = p.faction.clone().unwrap_or_else(|| c.faction.clone());
        }
        c.class = c.class.clone().or_else(|| p.class.clone());
        c.race = c.race.clone().or_else(|| p.race.clone());
    }
    if let Some(pr) = professions {
        c.profile_recipes = pr.known_recipes.clone();
        // The addon's skill levels are newer only if it saw the
        // professions after the last logout Blizzard knows of.
        let addon_seen = c.observed.get("professions").copied().unwrap_or(0);
        let last_login = profile.and_then(|p| p.last_login).unwrap_or(now);
        if !pr.professions.is_empty() && (only || c.professions.is_empty() || addon_seen < last_login) {
            // What the player said in game of a profession stays.
            let off: Vec<_> = c.professions.iter().filter(|p| p.not_levelled).filter_map(|p| crate::leveling::profession_slug(&p.name)).collect();
            c.professions = pr.professions.clone();
            for p in &mut c.professions {
                p.not_levelled = crate::leveling::profession_slug(&p.name).is_some_and(|s| off.contains(&s));
            }
        }
    }
    c.observed.insert("battlenet".into(), now);
}

/// Carries Battle.net data from an older record into a fresh addon import.
pub(crate) fn carry_profile(from: &Character, to: &mut Character) {
    if to.profile_recipes.is_empty() {
        to.profile_recipes = from.profile_recipes.clone();
    }
    to.battlenet_id = to.battlenet_id.or(from.battlenet_id);
    if let Some(at) = from.observed.get("battlenet") {
        to.observed.entry("battlenet".into()).or_insert(*at);
    }
    if to.professions.is_empty() {
        to.professions = from.professions.clone();
    }
}

struct Target {
    name: String,
    surname: Option<String>,
    account: Option<AccountCharacter>,
}

impl Engine {
    /// Starts linking the Battle.net account: binds the loopback listener
    /// and returns the login URL to open in the browser. Then call
    /// [`Engine::complete_battlenet_link`].
    pub fn begin_battlenet_link(&self, region: Region, creds: &Credentials) -> Result<String> {
        self.begin_battlenet_link_on(region, creds, REDIRECT_PORT)
    }

    pub(crate) fn begin_battlenet_link_on(&self, region: Region, creds: &Credentials, port: u16) -> Result<String> {
        creds.validate()?;
        // IPv4 loopback only: the redirect URL is the IP literal.
        let v4 = TcpListener::bind(("127.0.0.1", port)).map_err(|e| {
            self.link_words(|s| trf(s, "La porta {port} è occupata ({error}): chiudi l'altra applicazione che la usa e riprova.", "Port {port} is taken ({error}): close the other application that uses it and try again.", &[("port", &port as &dyn std::fmt::Display), ("error", &e)]))
        })?;
        let listeners = vec![v4];
        for l in &listeners {
            l.set_nonblocking(true).map_err(|e| EngineError::Io(e.to_string()))?;
        }
        let state = random_state()?;
        let url = authorize_url(&creds.client_id, &redirect_uri_for(port), &state);
        self.link_cancel.store(false, Ordering::SeqCst);
        *self.link.lock().unwrap_or_else(|p| p.into_inner()) = Some(LinkSession { listeners, state, region, creds: creds.clone(), port });
        Ok(url)
    }

    /// Waits (blocking, up to `timeout`) for the browser to come back from
    /// Blizzard's login, then imports every character of the account.
    pub fn complete_battlenet_link(&self, timeout: Duration, now: Timestamp) -> Result<ProfileSyncReport> {
        let session = self
            .link
            .lock()
            .unwrap_or_else(|p| p.into_inner())
            .take()
            .ok_or_else(|| self.link_words(|s| tr(s, "Nessun collegamento Battle.net in corso.", "No Battle.net link in progress.")))?;
        let code = self.wait_for_code(&session, timeout)?;
        let LinkSession { listeners, region, creds, port, .. } = session;
        drop(listeners);
        let api = Blizzard::new(self.http.as_ref(), region);
        let user: AccessToken = api.exchange_code(&creds, &code, &redirect_uri_for(port), now)?;
        let account = api.account_characters(&user)?;
        drop(user);
        self.sync_profiles_with(region, &creds, Some(account), now)
    }

    /// Stops a pending link (the user closed the dialog).
    pub fn cancel_battlenet_link(&self) {
        self.link_cancel.store(true, Ordering::SeqCst);
        *self.link.lock().unwrap_or_else(|p| p.into_inner()) = None;
    }

    /// A failure of the link in the player's language.
    fn link_words(&self, words: impl Fn(&crate::Settings) -> String) -> EngineError {
        EngineError::Invalid(words(&self.settings().unwrap_or_default()))
    }

    fn wait_for_code(&self, s: &LinkSession, timeout: Duration) -> Result<String> {
        let deadline = Instant::now() + timeout;
        while Instant::now() < deadline {
            if self.link_cancel.load(Ordering::SeqCst) {
                return Err(self.link_words(|s| tr(s, "Collegamento annullato.", "Link cancelled.")));
            }
            for l in &s.listeners {
                match l.accept() {
                    Ok((stream, peer)) => {
                        // Stray or hostile requests are answered and
                        // ignored; they cannot end the wait.
                        if !peer.ip().is_loopback() {
                            continue;
                        }
                        match handle(stream, &s.state, s.port) {
                            Callback::Code(code) => return Ok(code),
                            Callback::Denied(why) => return Err(self.link_words(|s| trf(s, "Battle.net non ha concesso l'accesso: {why}", "Battle.net did not grant access: {why}", &[("why", &why)]))),
                            Callback::Ignored => {}
                        }
                    }
                    Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {}
                    Err(e) => return Err(EngineError::Io(e.to_string())),
                }
            }
            std::thread::sleep(Duration::from_millis(40));
        }
        Err(self.link_words(|s| tr(s, "Tempo scaduto: l'accesso a Battle.net non è stato completato. Riprova.", "Out of time: the Battle.net login was not completed. Try again.")))
    }

    /// Refreshes the profile of every character of `region` known to the
    /// app, with the app's own token (no login).
    pub fn sync_profiles(&self, region: Region, creds: &Credentials, now: Timestamp) -> Result<ProfileSyncReport> {
        self.sync_profiles_with(region, creds, None, now)
    }

    /// [`Engine::sync_profiles`] at most every six hours, and only once a
    /// character is known.
    pub fn sync_profiles_if_due(&self, region: Region, creds: &Credentials, now: Timestamp) -> Result<Option<ProfileSyncReport>> {
        let last: i64 = self.db().setting(SYNCED_AT)?.and_then(|s| s.parse().ok()).unwrap_or(0);
        if crate::refresh::too_soon(Some(last), AUTO_SYNC_INTERVAL, now) || !self.db().characters()?.iter().any(|c| c.region == region) {
            return Ok(None);
        }
        self.sync_profiles(region, creds, now).map(Some)
    }

    fn sync_profiles_with(&self, region: Region, creds: &Credentials, account: Option<Vec<AccountCharacter>>, now: Timestamp) -> Result<ProfileSyncReport> {
        let token = self.app_token(region, creds, now)?;
        let mut report = ProfileSyncReport { account_characters: account.as_ref().map(|a| a.len() as u32).unwrap_or(0), ..Default::default() };
        let mut targets: Vec<Target> = account
            .unwrap_or_default()
            .into_iter()
            .map(|a| Target { name: a.name.clone(), surname: a.surname.clone(), account: Some(a) })
            .collect();
        for c in self.db().characters()?.into_iter().filter(|c| c.region == region) {
            let (name, surname) = split_name(&c.name);
            if !targets.iter().any(|t| full_name(&t.name, t.surname.as_deref()).eq_ignore_ascii_case(&c.name)) {
                targets.push(Target { name, surname, account: None });
            }
        }
        targets.truncate(MAX_PROFILE_SYNC);

        // Network first, without holding the database.
        let api = Blizzard::new(self.http.as_ref(), region);
        let mut fetched = Vec::with_capacity(targets.len());
        for t in targets {
            let profile = api.character_profile(&token, &t.name, t.surname.as_deref())?;
            let professions = match profile {
                Some(_) => api.character_professions(&token, &t.name, t.surname.as_deref())?,
                None => None,
            };
            fetched.push((t, profile, professions));
        }

        let db = self.db();
        let current = db.characters()?;
        for (t, profile, professions) in fetched {
            let name = full_name(&t.name, t.surname.as_deref());
            if profile.is_none() {
                report.hidden += 1;
            }
            report.known_recipes += professions.as_ref().map(|p| p.known_recipes.len() as u32).unwrap_or(0);
            // Prefer the addon's record (its id is the game's GUID).
            let existing = current
                .iter()
                .filter(|c| c.region == region && c.name.eq_ignore_ascii_case(&name))
                .min_by_key(|c| c.profile_only());
            let mut c = match existing {
                Some(c) => c.clone(),
                None => {
                    let Some(id) = profile.as_ref().map(|p| p.id).or_else(|| t.account.as_ref().map(|a| a.id)) else { continue };
                    report.added += 1;
                    Character {
                        id: format!("{PROFILE_ID_PREFIX}{region}-{id}"),
                        name: name.clone(),
                        region,
                        ruleset: "unknown".into(),
                        faction: String::new(),
                        race: None,
                        class: None,
                        level: 0,
                        money: 0,
                        holdings: Vec::new(),
                        professions: Vec::new(),
                        known_recipes: Vec::new(),
                        profile_recipes: Vec::new(),
                        battlenet_id: Some(id),
                        cooldowns: BTreeMap::new(),
                        trainer_reach: BTreeMap::new(),
                        money_log: Vec::new(),
                        currencies: Vec::new(),
                        reputations: Vec::new(),
                        observed: BTreeMap::new(),
                        gear: Vec::new(),
                        talents: Vec::new(),
                        unspent_talents: None,
                        spec: None,
                        stats: Default::default(),
                        purchases: Vec::new(),
                        sold_waiting: Vec::new(),
                        updated_at: 0,
                    }
                }
            };
            apply_profile(&mut c, t.account.as_ref(), profile.as_ref(), professions.as_ref(), now);
            if c.profile_only() {
                c.updated_at = c.updated_at.max(profile.as_ref().and_then(|p| p.last_login).unwrap_or(now));
            }
            if existing.is_some() {
                report.updated += 1;
            }
            db.upsert_character(&c)?;
        }
        db.set_setting(SYNCED_AT, &now.to_string())?;
        Ok(report)
    }

    /// Blizzard's 30-day rule for profile data: characters known only from
    /// Battle.net disappear, and recipes learned from the profile are
    /// dropped, when not refreshed for 30 days.
    pub fn expire_profile_data(&self, now: Timestamp) -> Result<usize> {
        let db = self.db();
        let mut changed = 0;
        for mut c in db.characters()? {
            let Some(at) = c.observed.get("battlenet").copied() else { continue };
            if now - at <= PROFILE_TTL {
                continue;
            }
            if c.profile_only() {
                db.delete_character(&c.id)?;
            } else {
                c.profile_recipes.clear();
                c.observed.remove("battlenet");
                db.upsert_character(&c)?;
            }
            changed += 1;
        }
        Ok(changed)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Arc;

    use capital_sources::http::MockClient;

    const ACCOUNT: &str = include_str!("../../../fixtures/blizzard/profile_account.json");
    const PROFILE: &str = include_str!("../../../fixtures/blizzard/profile_character.json");
    const PROFESSIONS: &str = include_str!("../../../fixtures/blizzard/profile_professions.json");

    fn creds() -> Credentials {
        Credentials { client_id: "client".into(), client_secret: "secret".into() }
    }

    fn mock() -> Arc<MockClient> {
        let http = Arc::new(MockClient::new());
        http.route("https://oauth.battle.net/token", 200, r#"{"access_token":"t","token_type":"bearer","expires_in":86399}"#)
            .route("https://eu.api.blizzard.com/profile/user/wow", 200, ACCOUNT)
            .route("https://eu.api.blizzard.com/profile/wow/character/liraen-ashwood/professions", 200, PROFESSIONS)
            .route("https://eu.api.blizzard.com/profile/wow/character/liraen-ashwood", 200, PROFILE)
            .route("https://eu.api.blizzard.com/profile/wow/character/", 404, "");
        http
    }

    #[test]
    fn callback_parsing() {
        let st = "0123456789abcdef0123456789abcdef";
        assert_eq!(parse_callback(&format!("/callback?code=abc%2B1&state={st}"), st), Callback::Code("abc+1".into()));
        assert_eq!(parse_callback(&format!("/callback?state={st}&code=xyz"), st), Callback::Code("xyz".into()));
        assert_eq!(parse_callback("/callback?code=abc&state=wrong", st), Callback::Ignored);
        assert_eq!(parse_callback("/callback?code=abc", st), Callback::Ignored);
        assert_eq!(parse_callback(&format!("/favicon.ico?state={st}"), st), Callback::Ignored);
        assert!(matches!(parse_callback(&format!("/callback?error=access_denied&state={st}"), st), Callback::Denied(_)));
        assert!(matches!(parse_callback(&format!("/callback?state={st}&code=a%0Ab"), st), Callback::Denied(_)));
        assert_eq!(split_name("Liraen Ashwood"), ("Liraen".into(), Some("Ashwood".into())));
        assert_eq!(split_name("Solo"), ("Solo".into(), None));
        assert_eq!(random_state().unwrap().len(), 32);
        assert_ne!(random_state().unwrap(), random_state().unwrap());
    }

    #[test]
    fn link_imports_the_whole_account_through_the_loopback_listener() {
        let http = mock();
        let e = Engine::in_memory(http.clone()).unwrap();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        // The demo character becomes "Liraen Ashwood", as the addon
        // would record her.
        let mut demo = e.characters().unwrap().remove(0);
        demo.name = "Liraen Ashwood".into();
        demo.region = Region::Eu;
        e.db().upsert_character(&demo).unwrap();

        let port = 47_000 + (std::process::id() % 2_000) as u16;
        let url = e.begin_battlenet_link_on(Region::Eu, &creds(), port).unwrap();
        assert!(url.contains("scope=openid%20wow.profile"));
        let state = url.split("state=").nth(1).unwrap().to_string();
        for (language, words) in [("it", format!("La porta {port} è occupata")), ("en", format!("Port {port} is taken"))] {
            let mut settings = e.settings().unwrap();
            settings.language = language.into();
            e.save_settings(&settings).unwrap();
            let taken = e.begin_battlenet_link_on(Region::Eu, &creds(), port).unwrap_err().to_string();
            assert!(taken.contains(&words), "in the player's language: {taken}");
        }

        // The "browser": first a stray request, then a forged state, then
        // the real redirect.
        let browser = std::thread::spawn(move || {
            let get = |target: String| {
                let mut s = TcpStream::connect(("127.0.0.1", port)).unwrap();
                write!(s, "GET {target} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\n\r\n").unwrap();
                let mut answer = String::new();
                let _ = s.read_to_string(&mut answer);
                answer
            };
            assert!(get("/favicon.ico".into()).starts_with("HTTP/1.1 404"));
            // DNS rebinding: right state, foreign Host header.
            let mut s = TcpStream::connect(("127.0.0.1", port)).unwrap();
            write!(s, "GET /callback?code=rebind&state={state} HTTP/1.1\r\nHost: evil.test:{port}\r\n\r\n").unwrap();
            let mut answer = String::new();
            let _ = s.read_to_string(&mut answer);
            assert!(answer.starts_with("HTTP/1.1 404"), "foreign Host refused");
            // Many stray requests no longer abort the link.
            for _ in 0..80 {
                assert!(get("/x".into()).starts_with("HTTP/1.1 404"));
            }
            assert!(get("/callback?code=evil&state=forged".into()).starts_with("HTTP/1.1 404"));
            let ok = get(format!("/callback?code=good&state={state}"));
            assert!(ok.starts_with("HTTP/1.1 200") && ok.contains("Account collegato") && ok.contains("no-referrer"));
        });
        let report = e.complete_battlenet_link(Duration::from_secs(10), now).unwrap();
        browser.join().unwrap();

        assert_eq!(report.account_characters, 3);
        assert_eq!(report.added, 2, "Korrag and Lowbie are new");
        assert_eq!(report.hidden, 2, "no public profile for them");
        let token_call = http.requests.lock().unwrap().iter().find(|r| r.form.iter().any(|(k, v)| k == "code" && v == "good")).cloned();
        assert!(token_call.is_some(), "only the code with the right state is exchanged");

        let chars = e.characters().unwrap();
        let v = chars.iter().find(|c| c.name == "Liraen Ashwood").unwrap();
        assert!(!v.profile_only(), "merged into the addon's record");
        assert_eq!(v.level, demo.level.max(38), "levels only go up");
        assert_eq!(v.battlenet_id, Some(900_001));
        let raw = e.db().characters().unwrap();
        let v_raw = raw.iter().find(|c| c.id == v.id).unwrap();
        assert_eq!(v_raw.profile_recipes, vec![2330, 3170, 3448]);
        assert_eq!(v_raw.money, demo.money, "gold from the addon kept");
        let k = chars.iter().find(|c| c.name == "Korrag Stonehew").unwrap();
        assert!(k.id.starts_with("bnet-eu-") && k.level == 22);
        assert_eq!(raw.iter().find(|c| c.id == k.id).unwrap().faction, "horde");

        // The listener is gone after the link.
        assert!(TcpStream::connect(("127.0.0.1", port)).is_err());
    }

    #[test]
    fn sync_refreshes_known_characters_and_data_expires() {
        let http = mock();
        let e = Engine::in_memory(http).unwrap();
        let now = 1_796_400_000;
        let c = Character {
            id: "bnet-eu-900001".into(),
            name: "Liraen Ashwood".into(),
            region: Region::Eu,
            ruleset: "unknown".into(),
            faction: String::new(),
            race: None,
            class: None,
            level: 30,
            money: 0,
            holdings: vec![],
            professions: vec![capital_core::character::ProfessionSkill { name: "Alchimie".into(), rank: 1, max_rank: 75, not_levelled: true }],
            known_recipes: vec![],
            profile_recipes: vec![],
            battlenet_id: Some(900_001),
            cooldowns: BTreeMap::new(),
            trainer_reach: BTreeMap::new(),
            money_log: vec![],
            currencies: vec![],
            reputations: vec![],
            observed: BTreeMap::new(),
            gear: Vec::new(),
            talents: Vec::new(),
            unspent_talents: None,
            spec: None,
            stats: Default::default(),
            purchases: Vec::new(),
            sold_waiting: Vec::new(),
            updated_at: 1,
        };
        e.db().upsert_character(&c).unwrap();
        let r = e.sync_profiles(Region::Eu, &creds(), now).unwrap();
        assert_eq!((r.updated, r.added, r.hidden), (1, 0, 0));
        let c = e.db().characters().unwrap().remove(0);
        assert_eq!((c.level, c.ruleset.as_str(), c.faction.as_str()), (38, "normal", "alliance"));
        assert_eq!(c.professions.len(), 3);
        assert_eq!(c.professions.iter().filter(|p| p.not_levelled).map(|p| p.name.as_str()).collect::<Vec<_>>(), vec!["Alchemy"], "what the player said in game of a profession stays");
        assert!(e.sync_profiles_if_due(Region::Eu, &creds(), now + 60).unwrap().is_none(), "throttled");
        assert!(e.sync_profiles_if_due(Region::Eu, &creds(), now + AUTO_SYNC_INTERVAL).unwrap().is_some());

        // An addon import of the same character takes over its record and
        // keeps what Battle.net knows.
        let text = include_str!("../../../fixtures/AzerothCapital.sample.lua")
            .replacen("[\"name\"] = \"Liraen\",", "[\"name\"] = \"Liraen\",\n\t\t\t[\"surname\"] = \"Ashwood\",", 1);
        e.import_saved_variables(&text, now).unwrap();
        let after = e.db().characters().unwrap();
        assert!(!after.iter().any(|x| x.profile_only()), "the Battle.net record is replaced by the addon's");
        let addon = after.iter().find(|x| x.name == "Liraen Ashwood").unwrap();
        assert_eq!(addon.profile_recipes, vec![2330, 3170, 3448]);
        assert_eq!(addon.battlenet_id, Some(900_001));

        // Thirty days without a sync: the profile recipes go, the addon's
        // own data stays.
        // (the last sync above ran at now + AUTO_SYNC_INTERVAL)
        let later = now + AUTO_SYNC_INTERVAL + PROFILE_TTL + 1;
        assert_eq!(e.expire_profile_data(later - 2).unwrap(), 0, "still fresh");
        assert_eq!(e.expire_profile_data(later).unwrap(), 1);
        let kept = e.db().characters().unwrap().into_iter().find(|x| x.name == "Liraen Ashwood").unwrap();
        assert!(kept.profile_recipes.is_empty() && kept.money > 0);

        // A character known only from Battle.net disappears.
        let mut ghost = kept.clone();
        ghost.id = "bnet-eu-1".into();
        ghost.name = "Ghost Walker".into();
        ghost.observed.insert("battlenet".into(), now);
        e.db().upsert_character(&ghost).unwrap();
        assert_eq!(e.expire_profile_data(later).unwrap(), 1);
        assert!(e.db().characters().unwrap().iter().all(|x| !x.profile_only()));
    }

    #[test]
    fn a_recipe_known_under_either_id_is_known() {
        use capital_core::recipe::{Reagent, Recipe};
        let e = Engine::in_memory(mock()).unwrap();
        let recipe = |id: u32| Recipe {
            spell_id: id,
            name: "Lesser Invisibility Potion".into(),
            profession: "alchemy".into(),
            product_id: 3823,
            yield_min: 1,
            yield_max: 1,
            reagents: vec![Reagent { item_id: 3818, quantity: 1 }, Reagent { item_id: 3355, quantity: 1 }],
            recipe_item_id: None,
            taught_by: vec![],
            skill_required: Some(165),
            cooldown_secs: None,
            aliases: vec![],
        };
        e.db().upsert_recipes("umbral", &[recipe(3448)], 1).unwrap(); // Web API id
        e.db().upsert_recipes("addon", &[recipe(11_449)], 1).unwrap(); // spell id
        let merged = crate::analysis::merged_recipes(&e.db()).unwrap();
        assert_eq!(merged.len(), 1);
        assert_eq!(merged[0].spell_id, 11_449, "the addon's id is kept");
        // The catalogue's number is kept as a Web API recipe id, apart
        // from the game's spell ids.
        assert_eq!(merged[0].aliases, vec![capital_core::recipe::api_id(3448)]);
        assert_eq!(merged[0].skill_required, Some(165));
        assert!(merged[0].is_known_by(&[capital_core::recipe::api_id(3448)].into_iter().collect()), "known from the Battle.net profile");
        assert!(merged[0].is_known_by(&[11_449].into_iter().collect()), "known from the addon");
        assert!(!merged[0].is_known_by(&[3448].into_iter().collect()), "the game's spell 3448 is another recipe");
    }

}
