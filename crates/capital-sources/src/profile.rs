//! Battle.net Profile API for WoW Forever (namespace
//! `profile-forever-{region}`) and the OAuth authorization-code flow.
//!
//! * `GET /profile/user/wow` lists every character of the player's account.
//!   It needs a **user** token (authorization code, scope `wow.profile`),
//!   which lasts about a day and is used once, then dropped.
//! * `GET /profile/wow/character/{name}-{surname}` and `/professions` work
//!   with the app's own client-credentials token, so the app refreshes the
//!   characters it knows without asking the player to log in again.
//!
//! Characters appear in the profile endpoints only from level 10, after a
//! logout; a privacy setting (Community Sites and Apps) hides them (404).
//! The OAuth client is the player's own, as for the auction data: the
//! secret never leaves the machine.

use serde_json::Value;

use capital_core::character::ProfessionSkill;
use capital_core::Timestamp;

use crate::blizzard::{base64, rate_limited, schema, AccessToken, Blizzard, Credentials, TOKEN_URL};
use crate::http::{encode, HttpRequest};
use crate::{check_url, Result, SourceError};

pub const AUTHORIZE_URL: &str = "https://oauth.battle.net/authorize";
/// Scopes requested at login: only the WoW profile.
pub const SCOPES: &str = "openid wow.profile";
/// At most this many characters are read from an account summary.
pub const MAX_ACCOUNT_CHARACTERS: usize = 200;

/// A character listed in the account summary.
#[derive(Clone, Debug, PartialEq)]
pub struct AccountCharacter {
    pub id: u64,
    pub name: String,
    pub surname: Option<String>,
    pub level: u32,
    /// `alliance` / `horde`.
    pub faction: Option<String>,
    pub class: Option<String>,
    pub race: Option<String>,
}

/// The public profile of a character.
#[derive(Clone, Debug, PartialEq)]
pub struct CharacterProfile {
    pub id: u64,
    pub name: String,
    pub surname: Option<String>,
    pub level: u32,
    pub faction: Option<String>,
    pub class: Option<String>,
    pub race: Option<String>,
    /// Ruleset slug: `normal`, `pvp`, `rp`, `rp-pvp`, `hardcore`.
    pub ruleset: Option<String>,
    pub last_login: Option<Timestamp>,
}

/// Professions of a character with the recipes it knows (Web API ids).
#[derive(Clone, Debug, PartialEq, Default)]
pub struct CharacterProfessions {
    pub professions: Vec<ProfessionSkill>,
    pub known_recipes: Vec<u32>,
}

/// URL the player opens to log in and grant the `wow.profile` scope.
pub fn authorize_url(client_id: &str, redirect_uri: &str, state: &str) -> String {
    format!(
        "{AUTHORIZE_URL}?response_type=code&client_id={}&redirect_uri={}&scope={}&state={}",
        encode(client_id),
        encode(redirect_uri),
        encode(SCOPES),
        encode(state)
    )
}

/// Path segment of a character: `name-surname`, lowercased, encoded.
pub fn character_slug(name: &str, surname: Option<&str>) -> Option<String> {
    let name = name.trim();
    if name.is_empty() || name.len() > 64 {
        return None;
    }
    let surname = surname.map(str::trim).filter(|s| !s.is_empty())?;
    if surname.len() > 64 {
        return None;
    }
    Some(format!("{}-{}", encode(&name.to_lowercase()), encode(&surname.to_lowercase())))
}

fn text(v: &Value) -> Option<String> {
    v.as_str().map(str::trim).filter(|s| !s.is_empty() && s.len() <= 96).map(|s| capital_core::item::clean_text(s, 96)).filter(|s| !s.is_empty())
}

fn faction(v: &Value) -> Option<String> {
    match v["type"].as_str()? {
        "ALLIANCE" => Some("alliance".into()),
        "HORDE" => Some("horde".into()),
        _ => None,
    }
}

/// `"RP-PvP"` → `rp-pvp`, `"Normal"` → `normal`.
pub fn ruleset_slug(name: &str) -> Option<String> {
    let s: String = name.trim().to_ascii_lowercase().chars().map(|c| if c == ' ' || c == '_' { '-' } else { c }).collect();
    match s.as_str() {
        "normal" | "pvp" | "rp" | "rp-pvp" | "hardcore" => Some(s),
        _ => None,
    }
}

pub fn parse_account(body: &[u8]) -> Result<Vec<AccountCharacter>> {
    let v: Value = serde_json::from_slice(body).map_err(|e| schema(format!("account profile: {e}")))?;
    let accounts = v["wow_accounts"].as_array().ok_or_else(|| schema("`wow_accounts` missing".into()))?;
    let mut out = Vec::new();
    for c in accounts.iter().filter_map(|a| a["characters"].as_array()).flatten() {
        let (Some(id), Some(name)) = (c["id"].as_u64(), text(&c["name"])) else { continue };
        out.push(AccountCharacter {
            id,
            name,
            surname: text(&c["surname"]),
            level: c["level"].as_u64().unwrap_or(0).min(1_000) as u32,
            faction: faction(&c["faction"]),
            class: text(&c["playable_class"]["name"]),
            race: text(&c["playable_race"]["name"]),
        });
        if out.len() >= MAX_ACCOUNT_CHARACTERS {
            break;
        }
    }
    Ok(out)
}

pub fn parse_profile(body: &[u8]) -> Result<CharacterProfile> {
    let v: Value = serde_json::from_slice(body).map_err(|e| schema(format!("character profile: {e}")))?;
    let (Some(id), Some(name)) = (v["id"].as_u64(), text(&v["name"])) else {
        return Err(schema("character profile without id or name".into()));
    };
    Ok(CharacterProfile {
        id,
        name,
        surname: text(&v["surname"]),
        level: v["level"].as_u64().unwrap_or(0).min(1_000) as u32,
        faction: faction(&v["faction"]),
        class: text(&v["character_class"]["name"]),
        race: text(&v["race"]["name"]),
        ruleset: v["ruleset"]["name"].as_str().and_then(ruleset_slug),
        last_login: v["last_login_timestamp"].as_i64().filter(|t| *t > 0).map(|ms| ms / 1000),
    })
}

pub fn parse_professions(body: &[u8]) -> Result<CharacterProfessions> {
    let v: Value = serde_json::from_slice(body).map_err(|e| schema(format!("professions: {e}")))?;
    let mut out = CharacterProfessions::default();
    let groups = [v["primaries"].as_array(), v["secondaries"].as_array()];
    for p in groups.into_iter().flatten().flatten() {
        let Some(name) = text(&p["profession"]["name"]) else { continue };
        let tiers = p["tiers"].as_array().map(Vec::as_slice).unwrap_or(&[]);
        let mut rank = p["skill_points"].as_u64().unwrap_or(0);
        let mut max = p["max_skill_points"].as_u64().unwrap_or(0);
        for t in tiers {
            rank = rank.max(t["skill_points"].as_u64().unwrap_or(0));
            max = max.max(t["max_skill_points"].as_u64().unwrap_or(0));
            for r in t["known_recipes"].as_array().map(Vec::as_slice).unwrap_or(&[]) {
                if let Some(id) = r["id"].as_u64().and_then(|i| u32::try_from(i).ok()).filter(|i| *i > 0) {
                    out.known_recipes.push(id);
                }
            }
        }
        out.professions.push(ProfessionSkill { name, rank: rank.min(10_000) as u32, max_rank: max.min(10_000) as u32, not_levelled: false });
    }
    out.known_recipes.sort_unstable();
    out.known_recipes.dedup();
    Ok(out)
}

impl Blizzard<'_> {
    pub fn profile_namespace(&self) -> String {
        format!("profile-forever-{}", self.region)
    }

    /// Exchanges the code of the authorization-code flow for a user token.
    /// `redirect_uri` must be the one used to obtain the code.
    pub fn exchange_code(&self, creds: &Credentials, code: &str, redirect_uri: &str, now: Timestamp) -> Result<AccessToken> {
        creds.validate()?;
        if code.is_empty() || code.len() > 512 || !code.chars().all(|c| c.is_ascii_graphic()) {
            return Err(SourceError::Auth("invalid authorization code".into()));
        }
        check_url(TOKEN_URL)?;
        let basic = base64(format!("{}:{}", creds.client_id, creds.client_secret).as_bytes());
        let req = HttpRequest::post_form(
            TOKEN_URL,
            vec![
                ("grant_type".into(), "authorization_code".into()),
                ("code".into(), code.into()),
                ("redirect_uri".into(), redirect_uri.into()),
            ],
        )
        .header("Authorization", format!("Basic {basic}"));
        let resp = self.http.send(&req)?;
        match resp.status {
            200 => {}
            400 | 401 | 403 => return Err(SourceError::Auth(format!("token endpoint answered HTTP {} (is the redirect URL registered on your client?)", resp.status))),
            429 => return Err(rate_limited(&resp)),
            s => return Err(SourceError::Status { service: "Battle.net", status: s, what: "token".into() }),
        }
        let v: Value = serde_json::from_slice(&resp.body).map_err(|e| schema(format!("token: {e}")))?;
        let token = v["access_token"].as_str().unwrap_or_default();
        if token.is_empty() || token.len() > 4_096 {
            return Err(schema("empty or oversized access token".into()));
        }
        let expires_in = v["expires_in"].as_i64().unwrap_or(3_600).clamp(60, 7 * 86_400);
        Ok(AccessToken { token: token.to_string(), expires_at: now + expires_in })
    }

    /// Every character of the account (user token only).
    pub fn account_characters(&self, user_token: &AccessToken) -> Result<Vec<AccountCharacter>> {
        let resp = self.get(user_token, "/profile/user/wow", &self.profile_namespace(), &[("locale", "en_US")], None)?;
        if resp.status == 404 {
            return Ok(Vec::new());
        }
        parse_account(&resp.body)
    }

    /// Public profile; `None` below level 10, before the first logout, or
    /// when the player hides it.
    pub fn character_profile(&self, token: &AccessToken, name: &str, surname: Option<&str>) -> Result<Option<CharacterProfile>> {
        let Some(slug) = character_slug(name, surname) else { return Ok(None) };
        let resp = self.get(token, &format!("/profile/wow/character/{slug}"), &self.profile_namespace(), &[("locale", "en_US")], None)?;
        if resp.status == 404 {
            return Ok(None);
        }
        parse_profile(&resp.body).map(Some)
    }

    pub fn character_professions(&self, token: &AccessToken, name: &str, surname: Option<&str>) -> Result<Option<CharacterProfessions>> {
        let Some(slug) = character_slug(name, surname) else { return Ok(None) };
        let resp = self.get(token, &format!("/profile/wow/character/{slug}/professions"), &self.profile_namespace(), &[("locale", "en_US")], None)?;
        if resp.status == 404 {
            return Ok(None);
        }
        parse_professions(&resp.body).map(Some)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::http::MockClient;
    use capital_core::market::Region;

    const ACCOUNT: &str = include_str!("../../../fixtures/blizzard/profile_account.json");
    const PROFILE: &str = include_str!("../../../fixtures/blizzard/profile_character.json");
    const PROFESSIONS: &str = include_str!("../../../fixtures/blizzard/profile_professions.json");

    #[test]
    fn authorize_url_is_encoded() {
        let url = authorize_url("abc", "http://localhost:47615/callback", "s t&x");
        assert!(url.starts_with("https://oauth.battle.net/authorize?response_type=code&client_id=abc&"));
        assert!(url.contains("redirect_uri=http%3A%2F%2Flocalhost%3A47615%2Fcallback"));
        assert!(url.contains("scope=openid%20wow.profile"));
        assert!(url.ends_with("state=s%20t%26x"));
    }

    #[test]
    fn slugs() {
        assert_eq!(character_slug("Brumboldt", Some("Doomlet")).as_deref(), Some("brumboldt-doomlet"));
        assert_eq!(character_slug("Sédexus", Some("Shimizu")).as_deref(), Some("s%C3%A9dexus-shimizu"));
        assert_eq!(character_slug("Solo", None), None);
        assert_eq!(character_slug("../x", Some("y")).as_deref(), Some("..%2Fx-y"));
        assert_eq!(ruleset_slug("RP-PvP").as_deref(), Some("rp-pvp"));
        assert_eq!(ruleset_slug("Seasonal"), None);
    }

    #[test]
    fn parses_fixtures() {
        let a = parse_account(ACCOUNT.as_bytes()).unwrap();
        assert_eq!(a.len(), 3);
        assert_eq!(a[0].name, "Liraen");
        assert_eq!(a[0].surname.as_deref(), Some("Ashwood"));
        assert_eq!(a[0].faction.as_deref(), Some("alliance"));
        assert_eq!(a[2].level, 7);

        let p = parse_profile(PROFILE.as_bytes()).unwrap();
        assert_eq!(p.level, 38);
        assert_eq!(p.ruleset.as_deref(), Some("normal"));
        assert_eq!(p.last_login, Some(1_796_390_000));
        assert_eq!(p.class.as_deref(), Some("Priest"));

        let pr = parse_professions(PROFESSIONS.as_bytes()).unwrap();
        assert_eq!(pr.professions.len(), 3);
        assert_eq!(pr.professions[0], ProfessionSkill { name: "Alchemy".into(), rank: 165, max_rank: 225, not_levelled: false });
        assert_eq!(pr.known_recipes, vec![2330, 3170, 3448]);
        assert!(parse_professions(b"{}").unwrap().professions.is_empty());
        assert!(parse_account(b"{}").is_err());
    }

    #[test]
    fn calls_the_profile_endpoints() {
        let http = MockClient::new();
        http.route("https://eu.api.blizzard.com/profile/user/wow", 200, ACCOUNT)
            .route("https://eu.api.blizzard.com/profile/wow/character/liraen-ashwood/professions", 200, PROFESSIONS)
            .route("https://eu.api.blizzard.com/profile/wow/character/liraen-ashwood", 200, PROFILE)
            .route("https://eu.api.blizzard.com/profile/wow/character/", 404, "")
            .route("https://oauth.battle.net/token", 200, r#"{"access_token":"u","token_type":"bearer","expires_in":86399}"#);
        let api = Blizzard::new(&http, Region::Eu);
        let creds = Credentials { client_id: "id".into(), client_secret: "secret".into() };
        let user = api.exchange_code(&creds, "code123", "http://localhost:47615/callback", 1_000).unwrap();
        assert_eq!(user.expires_at, 1_000 + 86_399);
        assert!(api.exchange_code(&creds, "bad code\n", "x", 0).is_err());
        assert_eq!(api.account_characters(&user).unwrap().len(), 3);
        assert_eq!(api.character_profile(&user, "Liraen", Some("Ashwood")).unwrap().unwrap().level, 38);
        assert!(api.character_professions(&user, "Liraen", Some("Ashwood")).unwrap().is_some());
        assert!(api.character_profile(&user, "Lowbie", Some("Smallfeet")).unwrap().is_none());
        let sent = http.requests.lock().unwrap().clone();
        let account = sent.iter().find(|r| r.url.contains("/profile/user/wow")).unwrap();
        assert!(account.headers.iter().any(|(k, v)| k == "Battlenet-Namespace" && v == "profile-forever-eu"));
        let token_call = sent.iter().find(|r| r.url == TOKEN_URL).unwrap();
        assert!(token_call.form.contains(&("grant_type".into(), "authorization_code".into())));
        assert!(token_call.form.contains(&("code".into(), "code123".into())));
    }
}
