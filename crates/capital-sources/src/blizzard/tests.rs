use super::*;
use crate::http::MockClient;
use capital_core::market::House;

const AUCTIONS: &str = include_str!("../../../../fixtures/blizzard/auctions.json");
const COMMODITIES: &str = include_str!("../../../../fixtures/blizzard/commodities.json");
const EMPTY: &str = include_str!("../../../../fixtures/blizzard/empty_house.json");
const ITEM: &str = include_str!("../../../../fixtures/blizzard/item_4368.json");
const TOKEN: &str = include_str!("../../../../fixtures/blizzard/token.json");

fn creds() -> Credentials {
    Credentials { client_id: "abc123".into(), client_secret: "s3cr3t".into() }
}

fn token() -> AccessToken {
    AccessToken { token: "TEST".into(), expires_at: 10_000 }
}

fn market() -> MarketKey {
    MarketKey::new(Region::Us, "normal", House::Horde)
}

#[test]
fn requests_token_with_basic_auth() {
    let m = MockClient::new();
    m.route(TOKEN_URL, 200, TOKEN);
    let b = Blizzard::new(&m, Region::Eu);
    let t = b.request_token(&creds(), 1_000).unwrap();
    assert_eq!(t.token, "TEST-TOKEN-NOT-REAL");
    assert_eq!(t.expires_at, 1_000 + 86_399);
    assert!(t.is_valid(1_000) && !t.is_valid(1_000 + 86_399 - 100));
    let reqs = m.requests.lock().unwrap();
    let auth = reqs[0].headers.iter().find(|(k, _)| k == "Authorization").unwrap();
    assert_eq!(auth.1, format!("Basic {}", base64(b"abc123:s3cr3t")));
    assert_eq!(reqs[0].form, vec![("grant_type".to_string(), "client_credentials".to_string())]);
}

#[test]
fn bad_credentials_are_auth_errors() {
    let m = MockClient::new();
    m.route(TOKEN_URL, 401, "{}");
    let b = Blizzard::new(&m, Region::Eu);
    assert!(matches!(b.request_token(&creds(), 0), Err(SourceError::Auth(_))));
    let bad = Credentials { client_id: "x y".into(), client_secret: "z".into() };
    assert!(matches!(b.request_token(&bad, 0), Err(SourceError::Auth(_))));
    assert_eq!(m.requests.lock().unwrap().len(), 1, "invalid credentials never sent");
}

#[test]
fn secrets_are_redacted_in_debug() {
    let s = format!("{:?} {:?}", creds(), token());
    assert!(!s.contains("s3cr3t") && !s.contains("TEST\""), "{s}");
}

#[test]
fn parses_auction_documents() {
    let a = parse_auctions(AUCTIONS.as_bytes(), false).unwrap();
    assert_eq!(a.len(), 7);
    let bid_only = a.iter().find(|x| x.id == 1419761).unwrap();
    assert_eq!(bid_only.unit_price, 0);
    let pair = a.iter().find(|x| x.id == 1419762).unwrap();
    assert_eq!(pair.unit_price, 600, "buyout is per listing: 1200 / 2");
    assert_eq!(pair.time_left, TimeLeft::VeryLong);
    let suffix = a.iter().find(|x| x.id == 1437667).unwrap();
    assert_eq!(suffix.variant, "b:12743");
    let c = parse_auctions(COMMODITIES.as_bytes(), true).unwrap();
    assert_eq!(c.iter().find(|x| x.id == 1448282).unwrap().unit_price, 29);
    assert!(parse_auctions(EMPTY.as_bytes(), true).unwrap().is_empty(), "missing `auctions` = empty house");
    assert!(parse_auctions(b"not json", true).is_err());
}

#[test]
fn fetches_and_aggregates_a_market() {
    let m = MockClient::new();
    let base = "https://us.api.blizzard.com/data/wow/ruleset/2/auctions/114";
    m.route_with_headers(base, 200, AUCTIONS, &[("Last-Modified", "Fri, 6 Nov 2026 14:17:20 GMT")]);
    m.route_with_headers(&format!("{base}/commodities"), 200, COMMODITIES, &[("Last-Modified", "Fri, 6 Nov 2026 14:17:15 GMT")]);
    let b = Blizzard::new(&m, Region::Us);
    let MarketFetch::Fetched(f) = b.fetch_market(&token(), &market(), &HouseMap::default(), &[]).unwrap() else { panic!("expected data") };
    assert_eq!(f.snapshot.taken_at, parse_http_date("Fri, 6 Nov 2026 14:17:20 GMT").unwrap());
    assert_eq!(f.raw.as_ref().unwrap().len(), 11, "duplicate auction removed");
    let q = f.snapshot.quotes.iter().find(|q| q.item_id == 2854 && q.is_base()).unwrap();
    assert_eq!(q.min_buyout, 500);
    assert_eq!(q.quantity, 3, "bid-only auction excluded, duplicate counted once");
    let ore = f.snapshot.quotes.iter().find(|q| q.item_id == 3464).unwrap();
    assert_eq!((ore.min_buyout, ore.quantity), (29, 250));
    assert!(f.validators.iter().any(|(k, v)| k == "auctions" && v.starts_with("Fri, 6 Nov")));
    let reqs = m.requests.lock().unwrap();
    assert!(reqs.iter().all(|r| r.headers.iter().any(|(k, v)| k == "Battlenet-Namespace" && v == "dynamic-forever-us")));
}

#[test]
fn not_modified_and_partial_refresh() {
    let m = MockClient::new();
    let base = "https://us.api.blizzard.com/data/wow/ruleset/2/auctions/114";
    m.route(base, 304, "");
    m.route(&format!("{base}/commodities"), 304, "");
    let b = Blizzard::new(&m, Region::Us);
    let v = vec![("auctions".to_string(), "x".to_string()), ("commodities".to_string(), "y".to_string())];
    assert_eq!(b.fetch_market(&token(), &market(), &HouseMap::default(), &v).unwrap(), MarketFetch::NotModified);
    let ims = m.requests.lock().unwrap().iter().filter(|r| r.headers.iter().any(|(k, _)| k == "If-Modified-Since")).count();
    assert_eq!(ims, 2);
}

#[test]
fn errors_are_classified() {
    let m = MockClient::new();
    m.route("https://us.api.blizzard.com/", 429, "").route_with_headers("https://us.api.blizzard.com/data", 429, "", &[("Retry-After", "7")]);
    let b = Blizzard::new(&m, Region::Us);
    assert!(matches!(
        b.fetch_market(&token(), &market(), &HouseMap::default(), &[]),
        Err(SourceError::RateLimited { retry_after_secs: 7, .. })
    ));
    let unknown = MarketKey::new(Region::Us, "hardcore", House::Horde);
    assert!(matches!(b.fetch_market(&token(), &unknown, &HouseMap::default(), &[]), Err(SourceError::Unsupported(_))));
    let wrong_region = MarketKey::new(Region::Eu, "normal", House::Horde);
    assert!(b.fetch_market(&token(), &wrong_region, &HouseMap::default(), &[]).is_err());
}

#[test]
fn parses_items_and_404() {
    let i = parse_item(ITEM.as_bytes()).unwrap();
    assert_eq!(i.name, "Flying Tiger Goggles");
    assert_eq!(i.quality, Some(Quality::Uncommon));
    assert_eq!(i.vendor_sell, Some(408));
    assert_eq!(i.binding, Some(Binding::OnEquip));
    assert_eq!(i.max_stack, Some(1));
    let m = MockClient::new();
    m.route("https://eu.api.blizzard.com/data/wow/item/13127", 404, "");
    assert_eq!(Blizzard::new(&m, Region::Eu).item(&token(), 13127).unwrap(), None);
    assert!(parse_item_stats(ITEM.as_bytes()).unwrap().is_empty(), "this document previews no stats");
}

#[test]
fn parses_item_stats() {
    // The preview's shape in the Game Data API (stats, armor, weapon).
    let doc = r#"{"id": 15210, "name": "Raider Shortsword", "preview_item": {
        "stats": [
            {"type": {"type": "AGILITY", "name": "Agility"}, "value": 5},
            {"type": {"type": "STAMINA", "name": "Stamina"}, "value": 4},
            {"type": {"type": "INTELLECT", "name": "Intellect"}, "value": 9, "is_negated": true},
            {"type": {"type": "bad key", "name": "x"}, "value": 1}
        ],
        "armor": {"value": 0},
        "weapon": {"dps": {"value": 9.4567, "display_string": "(9.5 damage per second)"}}
    }}"#;
    let s = parse_item_stats(doc.as_bytes()).unwrap();
    assert_eq!(s.get("AGILITY"), Some(&5.0));
    assert_eq!(s.get("STAMINA"), Some(&4.0));
    assert_eq!(s.get("DAMAGE_PER_SECOND"), Some(&9.5));
    assert!(!s.contains_key("INTELLECT") && !s.contains_key("ARMOR") && s.len() == 3, "{s:?}");
}

#[test]
fn helpers() {
    assert_eq!(base64(b""), "");
    assert_eq!(base64(b"f"), "Zg==");
    assert_eq!(base64(b"fo"), "Zm8=");
    assert_eq!(base64(b"foobar"), "Zm9vYmFy");
    assert_eq!(parse_http_date("Thu, 01 Jan 1970 00:00:00 GMT"), Some(0));
    assert_eq!(parse_http_date("Fri, 6 Nov 2026 14:17:20 GMT"), Some(1_793_974_640));
    assert_eq!(parse_http_date("Fri, 06 Nov 2026 14:17:20 GMT"), Some(1_793_974_640));
    assert_eq!(parse_http_date("garbage"), None);
}
