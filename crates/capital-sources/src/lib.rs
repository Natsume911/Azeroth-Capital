//! # capital-sources
//!
//! Market data providers for WoW Forever.
//!
//! * [`blizzard`]: the official Game Data API. Undocumented for Forever but
//!   stable since launch; requires the **user's own** Battle.net API client
//!   (client credentials), stored in the OS keychain by the front-end and
//!   passed per call. Raw auctions are aggregated locally and diffed hour
//!   by hour to infer sales.
//! * [`umbral`]: Umbral Market, a free community API with pre-aggregated
//!   prices for every house, item metadata, recipes and daily history. No
//!   key; visible attribution required.
//! * [`eglink`]: Efficient Games' EG Link output data set (CC BY 4.0):
//!   merchants, trainers, loot counts and creatures of the world, read at
//!   most once a day, only the files that changed.
//! * [`tk`]: auctionhouse.tk.gg, a free hobby project with an open, keyless
//!   API: the sales of every hour measured at each house, the cheapest ask
//!   of every hour, item histories of 30 days and daily candles. Polled at
//!   most once an hour per house; item histories one at a time.
//! * [`share`]: the one thing that leaves the computer about the player's
//!   results, and only after their yes: the weekly card, without a name.
//! * [`marketdata`]: the website's public market data: every Forever house
//!   of every region read hourly with the project's own Battle.net client
//!   (never a user's), aggregated with the engine's statistics.
//!
//! Providers never persist anything: they return domain values and the
//! engine decides what to store. All requests go to a fixed allowlist of
//! HTTPS hosts (see [`ALLOWED_HOSTS`]).

pub mod blizzard;
pub mod eglink;
pub mod http;
pub mod houses;
pub mod journal;
pub mod marketdata;
pub mod moves;
pub mod notify;
pub mod profile;
pub mod recipes;
pub mod sales_check;
pub mod scorecard;
pub mod spots;
pub mod share;
pub mod tk;
pub mod umbral;
pub mod updates;

use capital_core::auctions::MarketSnapshot;
use capital_core::item::ItemInfo;
use capital_core::recipe::Recipe;
use capital_core::velocity::RawAuction;

/// The only hosts the providers may contact.
pub const ALLOWED_HOSTS: &[&str] = &[
    "oauth.battle.net",
    "eu.api.blizzard.com",
    "us.api.blizzard.com",
    "kr.api.blizzard.com",
    "tw.api.blizzard.com",
    "umbralmarket.com",
    // Sales and hourly prices measured per house (a GET of public data;
    // generic User-Agent, nothing about the player).
    "auctionhouse.tk.gg",
    // The event calendar file of this project, and Efficient Games' world
    // data set (GETs of public files; nothing about the player is sent).
    "raw.githubusercontent.com",
    // This project's website: the items' names in the other languages, a
    // GET of a public file once a day; and, only after the player's yes,
    // the weekly card of their results ([`share`]).
    "azerothcapital.com",
    // Notifications the player sets up (webhook URLs stay in the keychain).
    "discord.com",
    "ntfy.sh",
    // The app's own updates: this repository's latest release, its files,
    // and the file host GitHub redirects their downloads to.
    "api.github.com",
    "github.com",
    "release-assets.githubusercontent.com",
    "objects.githubusercontent.com",
];

/// User agent sent with every request (Umbral requires naming the tool).
pub const USER_AGENT: &str = concat!("AzerothCapital/", env!("CARGO_PKG_VERSION"), " (desktop app; +https://github.com/Natsume911/Azeroth-Capital)");

#[derive(Debug, thiserror::Error)]
pub enum SourceError {
    #[error(transparent)]
    Http(#[from] http::HttpError),
    #[error("{service} answered HTTP {status} for {what}")]
    Status { service: &'static str, status: u16, what: String },
    #[error("Battle.net authentication failed: {0}. Check the client ID and secret in Settings.")]
    Auth(String),
    #[error("rate limited by {service}; retry in {retry_after_secs} s")]
    RateLimited { service: &'static str, retry_after_secs: u64 },
    #[error("unexpected response from {service}: {detail}")]
    Schema { service: &'static str, detail: String },
    #[error("{0}")]
    Unsupported(String),
    #[error("refusing to contact non-allowlisted host in {0}")]
    HostNotAllowed(String),
}

pub type Result<T> = std::result::Result<T, SourceError>;

/// A market download.
#[derive(Clone, Debug, PartialEq)]
pub struct FetchedMarket {
    pub snapshot: MarketSnapshot,
    /// Item metadata learned along the way (names, quality, icons…).
    pub items: Vec<ItemInfo>,
    /// Raw auctions, when the source provides them (for sales inference).
    pub raw: Option<Vec<RawAuction>>,
    /// HTTP validators to send next time (`If-Modified-Since`).
    pub validators: Vec<(String, String)>,
    /// Names of random suffixes by variant key (`u:12718` → `of the Eagle`).
    pub suffixes: Vec<(String, String)>,
}

#[derive(Clone, Debug, PartialEq)]
pub enum MarketFetch {
    /// The source has nothing newer than what we have.
    NotModified,
    Fetched(Box<FetchedMarket>),
}

#[derive(Clone, Debug, PartialEq)]
pub struct FetchedRecipes {
    pub recipes: Vec<Recipe>,
    pub items: Vec<ItemInfo>,
    /// Every recipe with its skill thresholds, enchantments included (the
    /// leveling path's view of the catalogue).
    pub skills: Vec<capital_core::leveling::SkillRecipe>,
}

/// Checks a URL against [`ALLOWED_HOSTS`] and requires HTTPS.
pub fn check_url(url: &str) -> Result<()> {
    let denied = || SourceError::HostNotAllowed(url.to_string());
    let rest = url.strip_prefix("https://").ok_or_else(denied)?;
    // The authority ends at the first path, query or fragment delimiter.
    let authority = rest.split(['/', '?', '#']).next().unwrap_or("");
    // No user info (`host@other`), no backslashes or spaces, no ports but 443.
    if authority.contains(['@', '\\', ' ', '%']) {
        return Err(denied());
    }
    let (host, port) = match authority.rsplit_once(':') {
        Some((h, p)) => (h, Some(p)),
        None => (authority, None),
    };
    if port.is_some_and(|p| p != "443") {
        return Err(denied());
    }
    if !ALLOWED_HOSTS.contains(&host) {
        return Err(denied());
    }
    // On the shared file host, only this project's own files.
    let path = &rest[authority.len()..];
    let own = |prefix: &str| path.starts_with(prefix) && !path.contains("..") && !path.contains("//");
    if host == "raw.githubusercontent.com" && !own(OWN_FILES) && !own(WORLD_FILES) {
        return Err(denied());
    }
    // On this project's website, the public market data and the address of
    // the shared results.
    if host == "azerothcapital.com" && !own("/prices/") && path != share::PATH {
        return Err(denied());
    }
    // On GitHub, only this repository's releases.
    if host == "api.github.com" && !own("/repos/Natsume911/Azeroth-Capital/releases") {
        return Err(denied());
    }
    if host == "github.com" && !own("/Natsume911/Azeroth-Capital/releases/download/") {
        return Err(denied());
    }
    Ok(())
}

/// The folders read from raw.githubusercontent.com: this project's own
/// files, and the world data set's ([`eglink`]).
const OWN_FILES: &str = "/Natsume911/Azeroth-Capital/main/";
const WORLD_FILES: &str = "/JIVESCORP/eg-link-output-wowf/main/data/";

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn url_allowlist() {
        assert!(check_url("https://eu.api.blizzard.com/data/wow/ruleset/index").is_ok());
        assert!(check_url("https://umbralmarket.com/api/forever/v1/items?region=eu").is_ok());
        assert!(check_url("https://auctionhouse.tk.gg/api/m/eu-2-119?v=1796938637000").is_ok());
        assert!(check_url("https://auctionhouse.tk.gg.evil.test/api/markets").is_err());
        assert!(check_url("http://umbralmarket.com/").is_err(), "plain HTTP refused");
        assert!(check_url("https://umbralmarket.com.evil.test/").is_err());
        assert!(check_url("https://discord.com:443@evil.test/").is_err(), "user info");
        assert!(check_url("https://discord.com@evil.test/").is_err());
        assert!(check_url("https://ntfy.sh:8080/").is_err(), "other ports");
        assert!(check_url("https://ntfy.sh:443/x").is_ok());
        assert!(check_url("https://NTFY.SH/").is_err(), "exact host only");
        assert!(check_url("https://ntfy.sh./").is_err(), "trailing dot");
        assert!(check_url("https://ntfy.sh\\@evil.test/").is_err());
        assert!(check_url("http://ntfy.sh/").is_err(), "HTTPS only");
        assert!(check_url("https://api.github.com/repos/Natsume911/Azeroth-Capital/releases/latest").is_ok());
        assert!(check_url("https://api.github.com/repos/someone/else/releases/latest").is_err(), "only this repository");
        assert!(check_url("https://api.github.com/user").is_err());
        assert!(check_url("https://github.com/Natsume911/Azeroth-Capital/releases/download/v0.6.0/SHA256SUMS.txt").is_ok());
        assert!(check_url("https://github.com/Natsume911/Azeroth-Capital/releases/download/../../x").is_err());
        assert!(check_url("https://github.com/login").is_err());
        assert!(check_url("https://evil.test/?u=https://umbralmarket.com").is_err());
        assert!(check_url("https://raw.githubusercontent.com/Natsume911/Azeroth-Capital/main/crates/capital-engine/data/events.json").is_ok());
        assert!(check_url("https://azerothcapital.com/prices/names.json").is_ok() && check_url("https://azerothcapital.com/api/share").is_ok());
        for url in ["https://azerothcapital.com/", "https://azerothcapital.com/api/feedback", "https://azerothcapital.com/api/share/x", "https://azerothcapital.com/api/share?x=1", "https://azerothcapital.com/prices/../api/x", "https://www.azerothcapital.com/api/share", "http://azerothcapital.com/api/share"] {
            assert!(check_url(url).is_err(), "{url}");
        }
        assert!(check_url("https://github.com/").is_err() && check_url("https://gist.githubusercontent.com/").is_err());
        assert!(check_url("https://raw.githubusercontent.com/evil/x/main/a.json").is_err(), "another repository on the shared host");
        assert!(check_url("https://raw.githubusercontent.com/Natsume911/Azeroth-Capital/main/../../evil/x/a").is_err());
        assert!(check_url("https://raw.githubusercontent.com/Natsume911/Azeroth-Capital-evil/main/a").is_err());
        assert!(check_url("https://raw.githubusercontent.com/JIVESCORP/eg-link-output-wowf/main/data/wowf/1.60.1.71346/loot.json").is_ok());
        assert!(check_url("https://raw.githubusercontent.com/JIVESCORP/eg-link-output-wowf/main/README.md").is_err(), "only its data folder");
        assert!(check_url("https://raw.githubusercontent.com/JIVESCORP/eg-link-output-wowf/main/data/../../evil/x").is_err());
    }
}
