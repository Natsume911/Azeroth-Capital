//! Blizzard Battle.net Game Data API for WoW Forever.
//!
//! Endpoints (namespace `dynamic-forever-{region}`):
//! * `GET /data/wow/ruleset/{rulesetId}/auctions/{houseId}` — non-commodity
//!   auctions (`buyout` is the total for the listing);
//! * `GET /data/wow/ruleset/{rulesetId}/auctions/{houseId}/commodities` —
//!   stackable goods (`unit_price`).
//!
//! Both documents refresh roughly hourly, each with its own
//! `Last-Modified`, and answer `304 Not Modified` to `If-Modified-Since`.
//! The `auctions` key is absent when a house is empty.
//!
//! Authentication is the OAuth client-credentials flow with the user's own
//! API client (https://develop.battle.net/access/clients). Shipping a shared
//! secret inside a distributed app would violate the API terms, so the app
//! never does: credentials come from the keychain on every call and are
//! never logged or persisted by the engine.

use serde::Deserialize;

use capital_core::auctions::{aggregate, Listing, MarketSnapshot, SourceKind};
use capital_core::item::{Binding, ItemInfo, Quality};
use capital_core::market::{MarketKey, Region};
use capital_core::velocity::{dedup_auctions, RawAuction, TimeLeft};
use capital_core::Timestamp;

use crate::houses::HouseMap;
use crate::http::{HttpClient, HttpRequest, HttpResponse};
use crate::{check_url, FetchedMarket, MarketFetch, Result, SourceError};

const SERVICE: &str = "Battle.net";
pub const TOKEN_URL: &str = "https://oauth.battle.net/token";

/// API client credentials. `Debug` never prints the secret.
#[derive(Clone, PartialEq, Eq)]
pub struct Credentials {
    pub client_id: String,
    pub client_secret: String,
}

impl std::fmt::Debug for Credentials {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Credentials").field("client_id", &self.client_id).field("client_secret", &"<redacted>").finish()
    }
}

impl Credentials {
    /// Basic sanity checks before contacting Blizzard.
    pub fn validate(&self) -> Result<()> {
        let ok = |s: &str| !s.is_empty() && s.len() <= 128 && s.chars().all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_');
        if ok(&self.client_id) && ok(&self.client_secret) {
            Ok(())
        } else {
            Err(SourceError::Auth("client ID or secret is empty or contains unexpected characters".into()))
        }
    }
}

/// A bearer token. `Debug` never prints it.
#[derive(Clone, PartialEq, Eq)]
pub struct AccessToken {
    pub token: String,
    pub expires_at: Timestamp,
}

impl std::fmt::Debug for AccessToken {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("AccessToken").field("token", &"<redacted>").field("expires_at", &self.expires_at).finish()
    }
}

impl AccessToken {
    /// Valid for at least five more minutes.
    pub fn is_valid(&self, now: Timestamp) -> bool {
        self.expires_at - 300 > now
    }
}

pub struct Blizzard<'a> {
    pub(crate) http: &'a dyn HttpClient,
    pub(crate) region: Region,
}

impl<'a> Blizzard<'a> {
    pub fn new(http: &'a dyn HttpClient, region: Region) -> Self {
        Blizzard { http, region }
    }

    pub fn api_base(&self) -> String {
        format!("https://{}.api.blizzard.com", self.region)
    }

    pub fn dynamic_namespace(&self) -> String {
        format!("dynamic-forever-{}", self.region)
    }

    pub fn static_namespace(&self) -> String {
        format!("static-forever-{}", self.region)
    }

    /// Client-credentials token (valid about 24 h).
    pub fn request_token(&self, creds: &Credentials, now: Timestamp) -> Result<AccessToken> {
        creds.validate()?;
        check_url(TOKEN_URL)?;
        let basic = base64(format!("{}:{}", creds.client_id, creds.client_secret).as_bytes());
        let req = HttpRequest::post_form(TOKEN_URL, vec![("grant_type".into(), "client_credentials".into())])
            .header("Authorization", format!("Basic {basic}"));
        let resp = self.http.send(&req)?;
        match resp.status {
            200 => {}
            400 | 401 | 403 => return Err(SourceError::Auth(format!("token endpoint answered HTTP {}", resp.status))),
            429 => return Err(rate_limited(&resp)),
            s => return Err(SourceError::Status { service: SERVICE, status: s, what: "token".into() }),
        }
        #[derive(Deserialize)]
        struct Token {
            access_token: String,
            expires_in: i64,
        }
        let t: Token = serde_json::from_slice(&resp.body).map_err(|e| schema(format!("token: {e}")))?;
        if t.access_token.is_empty() || t.access_token.len() > 4_096 {
            return Err(schema("empty or oversized access token".into()));
        }
        Ok(AccessToken { token: t.access_token, expires_at: now + t.expires_in.clamp(60, 7 * 86_400) })
    }

    pub(crate) fn get(&self, token: &AccessToken, path: &str, namespace: &str, extra: &[(&str, &str)], if_modified_since: Option<&str>) -> Result<HttpResponse> {
        let url = format!("{}{}", self.api_base(), path);
        check_url(&url)?;
        // Full auction house dumps are large; everything else is small.
        let cap = if path.contains("/auctions/") { crate::http::MAX_BODY } else { crate::http::DEFAULT_MAX_BODY };
        let mut req = HttpRequest::get(url)
            .max_body(cap)
            .query(extra)
            .header("Battlenet-Namespace", namespace)
            .header("Authorization", format!("Bearer {}", token.token))
            .header("Accept-Encoding", "gzip");
        if let Some(ims) = if_modified_since {
            req = req.header("If-Modified-Since", ims);
        }
        let resp = self.http.send(&req)?;
        match resp.status {
            200 | 304 | 404 => Ok(resp),
            401 | 403 => Err(SourceError::Auth(format!("API answered HTTP {} for {path}", resp.status))),
            429 => Err(rate_limited(&resp)),
            s => Err(SourceError::Status { service: SERVICE, status: s, what: path.to_string() }),
        }
    }

    /// Downloads both documents of the market's house. `validators` holds
    /// the `Last-Modified` values of the previous download, keyed
    /// `auctions` and `commodities`.
    pub fn fetch_market(&self, token: &AccessToken, market: &MarketKey, houses: &HouseMap, validators: &[(String, String)]) -> Result<MarketFetch> {
        if market.region != self.region {
            return Err(SourceError::Unsupported("market region differs from client region".into()));
        }
        let entry = houses
            .get(&market.ruleset)
            .ok_or_else(|| SourceError::Unsupported(format!("no auction house known for ruleset `{}`", market.ruleset)))?;
        let (rid, hid) = (entry.blizzard_ruleset_id, entry.house_id(market.house));
        let paths = [
            ("auctions", format!("/data/wow/ruleset/{rid}/auctions/{hid}")),
            ("commodities", format!("/data/wow/ruleset/{rid}/auctions/{hid}/commodities")),
        ];
        let ns = self.dynamic_namespace();
        let previous = |k: &str| validators.iter().find(|(name, _)| name == k).map(|(_, v)| v.as_str());

        let mut responses = Vec::with_capacity(2);
        for (key, path) in &paths {
            responses.push(self.get(token, path, &ns, &[], previous(key))?);
        }
        if responses.iter().all(|r| r.status == 304) {
            return Ok(MarketFetch::NotModified);
        }
        // The two documents flip independently: re-read an unchanged one in
        // full so the snapshot is complete.
        for (i, (_, path)) in paths.iter().enumerate() {
            if responses[i].status == 304 {
                responses[i] = self.get(token, path, &ns, &[], None)?;
            }
            if responses[i].status == 404 {
                return Err(SourceError::Status { service: SERVICE, status: 404, what: path.clone() });
            }
        }

        let mut raw = parse_auctions(&responses[0].body, false)?;
        raw.extend(parse_auctions(&responses[1].body, true)?);
        dedup_auctions(&mut raw);

        let mut validators_out = Vec::new();
        let mut taken_at: Option<Timestamp> = None;
        for (i, (key, _)) in paths.iter().enumerate() {
            if let Some(lm) = responses[i].header("last-modified") {
                validators_out.push((key.to_string(), lm.to_string()));
                if let Some(t) = parse_http_date(lm) {
                    taken_at = Some(taken_at.map_or(t, |x: Timestamp| x.max(t)));
                }
            }
        }
        let taken_at = taken_at
            .or_else(|| responses[0].header("date").and_then(parse_http_date))
            .ok_or_else(|| schema("no Last-Modified or Date header".into()))?;

        let listings: Vec<Listing> = raw
            .iter()
            .filter(|a| a.unit_price > 0)
            .map(|a| Listing { item_id: a.item_id, variant: a.variant.clone(), quantity: a.quantity, unit_buyout: a.unit_price })
            .collect();
        let snapshot = MarketSnapshot { market: market.clone(), source: SourceKind::Blizzard, taken_at, quotes: aggregate(&listings) };
        Ok(MarketFetch::Fetched(Box::new(FetchedMarket { snapshot, items: Vec::new(), raw: Some(raw), validators: validators_out, suffixes: Vec::new() })))
    }

    /// Item metadata from `static-forever`. About 40–50 % of Forever items
    /// answer 404: callers must fall back to other catalogues.
    pub fn item(&self, token: &AccessToken, id: u32) -> Result<Option<ItemInfo>> {
        let resp = self.get(token, &format!("/data/wow/item/{id}"), &self.static_namespace(), &[("locale", "en_US")], None)?;
        if resp.status == 404 {
            return Ok(None);
        }
        parse_item(&resp.body).map(Some)
    }

    /// The item and its stats as the API previews them (primary stats,
    /// armor, weapon damage per second; equip effects are not stats there).
    /// `None` for the items the API does not know.
    pub fn item_with_stats(&self, token: &AccessToken, id: u32) -> Result<Option<(ItemInfo, std::collections::BTreeMap<String, f64>)>> {
        let resp = self.get(token, &format!("/data/wow/item/{id}"), &self.static_namespace(), &[("locale", "en_US")], None)?;
        if resp.status == 404 {
            return Ok(None);
        }
        Ok(Some((parse_item(&resp.body)?, parse_item_stats(&resp.body)?)))
    }

    /// Ruleset ids currently served (sanity check of the house map).
    pub fn ruleset_ids(&self, token: &AccessToken) -> Result<Vec<u32>> {
        let resp = self.get(token, "/data/wow/ruleset/index", &self.dynamic_namespace(), &[], None)?;
        #[derive(Deserialize)]
        struct Index {
            #[serde(default)]
            rulesets: Vec<Entry>,
        }
        #[derive(Deserialize)]
        struct Entry {
            id: u32,
        }
        let idx: Index = serde_json::from_slice(&resp.body).map_err(|e| schema(format!("ruleset index: {e}")))?;
        Ok(idx.rulesets.into_iter().map(|e| e.id).collect())
    }
}

/// Parses an auctions or commodities document into raw auctions.
pub fn parse_auctions(body: &[u8], commodities: bool) -> Result<Vec<RawAuction>> {
    #[derive(Deserialize)]
    struct Doc {
        #[serde(default)]
        auctions: Vec<Entry>,
    }
    #[derive(Deserialize)]
    struct Entry {
        id: u64,
        item: Item,
        #[serde(default)]
        buyout: Option<i64>,
        #[serde(default)]
        unit_price: Option<i64>,
        quantity: u64,
        #[serde(default)]
        time_left: Option<String>,
    }
    #[derive(Deserialize)]
    struct Item {
        id: u32,
        #[serde(default)]
        bonus_lists: Vec<u32>,
    }
    let doc: Doc = serde_json::from_slice(body).map_err(|e| schema(format!("auctions document: {e}")))?;
    Ok(doc
        .auctions
        .into_iter()
        .filter(|e| e.quantity > 0 && e.item.id > 0)
        .map(|e| {
            let unit_price = if commodities {
                e.unit_price.unwrap_or(0)
            } else {
                e.buyout
                    .and_then(|b| b.checked_div(i64::try_from(e.quantity.max(1)).ok()?))
                    .filter(|p| *p > 0)
                    .unwrap_or(0)
            };
            let mut bonus = e.item.bonus_lists;
            bonus.sort_unstable();
            let variant = if bonus.is_empty() {
                String::new()
            } else {
                format!("b:{}", bonus.iter().map(|b| b.to_string()).collect::<Vec<_>>().join(","))
            };
            RawAuction {
                id: e.id,
                item_id: e.item.id,
                variant,
                quantity: e.quantity,
                unit_price: unit_price.max(0),
                time_left: e.time_left.as_deref().and_then(TimeLeft::parse).unwrap_or(TimeLeft::Short),
            }
        })
        .collect())
}

/// Parses an item document requested with `locale=en_US`.
pub fn parse_item(body: &[u8]) -> Result<ItemInfo> {
    let v: serde_json::Value = serde_json::from_slice(body).map_err(|e| schema(format!("item: {e}")))?;
    let id = v["id"].as_u64().and_then(|i| u32::try_from(i).ok()).ok_or_else(|| schema("item without id".into()))?;
    let name = match &v["name"] {
        serde_json::Value::String(s) => s.clone(),
        serde_json::Value::Object(m) => m.get("en_US").and_then(|s| s.as_str()).unwrap_or_default().to_string(),
        _ => String::new(),
    };
    let mut info = ItemInfo::named(id, name);
    info.quality = v["quality"]["type"].as_str().and_then(Quality::parse);
    info.vendor_sell = v["sell_price"].as_i64().filter(|p| *p >= 0);
    info.vendor_buy = v["purchase_price"].as_i64().filter(|p| *p > 0);
    info.binding = v["preview_item"]["binding"]["type"].as_str().and_then(Binding::parse).or(Some(Binding::None));
    info.item_level = v["level"].as_u64().map(|l| l as u32);
    info.required_level = v["required_level"].as_u64().map(|l| l as u32);
    info.class_name = v["item_class"]["name"].as_str().map(|s| capital_core::item::clean_text(s, 64));
    info.subclass_name = v["item_subclass"]["name"].as_str().map(|s| capital_core::item::clean_text(s, 64));
    if v["is_stackable"].as_bool() == Some(false) {
        info.max_stack = Some(1);
    }
    Ok(info)
}

/// The stats of an item document's preview, keyed as the game client names
/// them (`AGILITY`, `ARMOR`, `DAMAGE_PER_SECOND`). Empty when it has none.
pub fn parse_item_stats(body: &[u8]) -> Result<std::collections::BTreeMap<String, f64>> {
    let v: serde_json::Value = serde_json::from_slice(body).map_err(|e| schema(format!("item: {e}")))?;
    let p = &v["preview_item"];
    let mut out = std::collections::BTreeMap::new();
    for s in p["stats"].as_array().into_iter().flatten() {
        if s["is_negated"].as_bool() == Some(true) {
            continue;
        }
        let (Some(kind), Some(value)) = (s["type"]["type"].as_str(), s["value"].as_f64()) else { continue };
        if kind.is_empty() || kind.len() > 40 || !kind.bytes().all(|b| b.is_ascii_uppercase() || b.is_ascii_digit() || b == b'_') || !value.is_finite() {
            continue;
        }
        *out.entry(kind.to_string()).or_insert(0.0) += value;
    }
    if let Some(a) = p["armor"]["value"].as_f64().filter(|a| a.is_finite() && *a > 0.0) {
        out.insert("ARMOR".to_string(), a);
    }
    if let Some(d) = p["weapon"]["dps"]["value"].as_f64().filter(|d| d.is_finite() && *d > 0.0) {
        out.insert("DAMAGE_PER_SECOND".to_string(), (d * 10.0).round() / 10.0);
    }
    Ok(out)
}

pub(crate) fn rate_limited(resp: &HttpResponse) -> SourceError {
    let retry = resp.header("retry-after").and_then(|v| v.trim().parse().ok()).unwrap_or(1);
    SourceError::RateLimited { service: SERVICE, retry_after_secs: retry }
}

pub(crate) fn schema(detail: String) -> SourceError {
    SourceError::Schema { service: SERVICE, detail }
}

/// Standard base64 (RFC 4648) encoding.
pub fn base64(input: &[u8]) -> String {
    const T: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(input.len().div_ceil(3) * 4);
    for chunk in input.chunks(3) {
        let b = [chunk[0], *chunk.get(1).unwrap_or(&0), *chunk.get(2).unwrap_or(&0)];
        let n = ((b[0] as u32) << 16) | ((b[1] as u32) << 8) | b[2] as u32;
        out.push(T[(n >> 18) as usize & 63] as char);
        out.push(T[(n >> 12) as usize & 63] as char);
        out.push(if chunk.len() > 1 { T[(n >> 6) as usize & 63] as char } else { '=' });
        out.push(if chunk.len() > 2 { T[n as usize & 63] as char } else { '=' });
    }
    out
}

/// Parses an RFC 7231 HTTP date (`Fri, 6 Nov 2026 14:17:20 GMT`). Blizzard
/// does not zero-pad the day, so the parser accepts both forms.
pub fn parse_http_date(s: &str) -> Option<Timestamp> {
    let parts: Vec<&str> = s.split_whitespace().collect();
    if parts.len() != 6 || parts[5] != "GMT" {
        return None;
    }
    let day: i64 = parts[1].parse().ok()?;
    let month = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"].iter().position(|m| *m == parts[2])? as i64 + 1;
    let year: i64 = parts[3].parse().ok()?;
    let hms: Vec<i64> = parts[4].split(':').map(|x| x.parse().ok()).collect::<Option<_>>()?;
    if hms.len() != 3 || !(1..=31).contains(&day) || hms[0] > 23 || hms[1] > 59 || hms[2] > 60 {
        return None;
    }
    Some(days_from_civil(year, month, day) * 86_400 + hms[0] * 3_600 + hms[1] * 60 + hms[2])
}

/// Days since 1970-01-01 for a proleptic Gregorian date (H. Hinnant).
pub(crate) fn days_from_civil(y: i64, m: i64, d: i64) -> i64 {
    let y = if m <= 2 { y - 1 } else { y };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let mp = (m + 9) % 12;
    let doy = (153 * mp + 2) / 5 + d - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146_097 + doe - 719_468
}

#[cfg(test)]
mod tests;
