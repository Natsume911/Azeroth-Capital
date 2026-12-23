//! The address the weekly cards of shared results go to, on the project's
//! website: whether it takes them (a GET that carries nothing), the cards
//! of an install (a POST, only after the player's yes) and their deletion.
//!
//! The install is a random number; its secret travels in a header and lets
//! that install alone replace or delete its cards. No redirect is followed
//! and nothing but the expected answer is believed: anything else means the
//! site takes no cards.

use serde::Deserialize;

use crate::http::{HttpClient, HttpRequest, HttpResponse};
use crate::{check_url, Result, SourceError};

pub(crate) const PATH: &str = "/api/share";
pub const ADDRESS: &str = "https://azerothcapital.com/api/share";
/// The headers of the secret and, for a deletion, of the install.
pub const KEY_HEADER: &str = "X-Share-Key";
pub const ID_HEADER: &str = "X-Share-Id";
/// An answer is a line of JSON.
const MAX_ANSWER: usize = 64 * 1024;

/// What the site says of itself.
#[derive(Clone, Debug, Default, PartialEq, Eq, serde::Serialize, Deserialize)]
pub struct Site {
    pub open: bool,
    /// The oldest version of the app that may ask and send.
    pub oldest: String,
}

/// What the site answers to a card: the weeks of this install it holds.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Taken {
    pub cards: u32,
}

fn json<T: serde::de::DeserializeOwned>(r: &HttpResponse, what: &str) -> Result<T> {
    if r.status != 200 {
        return Err(SourceError::Status { service: "azerothcapital.com", status: r.status, what: what.to_string() });
    }
    serde_json::from_slice(&r.body).map_err(|e| SourceError::Schema { service: "azerothcapital.com", detail: e.to_string() })
}

fn send(http: &dyn HttpClient, request: HttpRequest) -> Result<HttpResponse> {
    check_url(&request.url)?;
    Ok(http.send(&request.max_body(MAX_ANSWER).header("Accept", "application/json"))?)
}

/// Whether the site takes cards, and from which version.
pub fn site(http: &dyn HttpClient) -> Result<Site> {
    #[derive(Deserialize)]
    struct Answer {
        open: bool,
        v: u32,
        oldest: String,
    }
    let a: Answer = json(&send(http, HttpRequest::get(ADDRESS))?, "whether results can be shared")?;
    if crate::updates::parse_version(&a.oldest).is_none() {
        return Err(SourceError::Schema { service: "azerothcapital.com", detail: "no version".into() });
    }
    // Another format of the card is another version's business.
    Ok(Site { open: a.open && a.v == capital_core::share::VERSION, oldest: a.oldest })
}

/// Sends an install's cards: `body` is what the preview shows, to the
/// letter.
pub fn post(http: &dyn HttpClient, body: &str, key: &str) -> Result<Taken> {
    #[derive(Deserialize)]
    struct Answer {
        ok: bool,
        cards: u32,
    }
    let request = HttpRequest::post_body(ADDRESS, "application/json", body.as_bytes().to_vec()).header(KEY_HEADER, key);
    let a: Answer = json(&send(http, request)?, "the shared results")?;
    if !a.ok {
        return Err(SourceError::Schema { service: "azerothcapital.com", detail: "not taken".into() });
    }
    Ok(Taken { cards: a.cards })
}

/// Deletes every card of an install.
pub fn delete(http: &dyn HttpClient, id: &str, key: &str) -> Result<()> {
    #[derive(Deserialize)]
    struct Answer {
        ok: bool,
    }
    let a: Answer = json(&send(http, HttpRequest::delete(ADDRESS).header(ID_HEADER, id).header(KEY_HEADER, key))?, "the deletion of the shared results")?;
    if a.ok { Ok(()) } else { Err(SourceError::Schema { service: "azerothcapital.com", detail: "not deleted".into() }) }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::http::{Method, MockClient};

    #[test]
    fn only_the_expected_answer_is_open() {
        let ask = |status: u16, body: &str| {
            let m = MockClient::new();
            m.route(ADDRESS, status, body);
            let s = site(&m);
            let sent = m.requests.lock().unwrap();
            assert!(sent.len() == 1 && sent[0].method == Method::Get && sent[0].body.is_none() && !sent[0].headers.iter().any(|(k, _)| k.starts_with("X-Share")));
            s
        };
        assert_eq!(ask(200, r#"{"open":true,"v":1,"oldest":"0.20.0"}"#).unwrap(), Site { open: true, oldest: "0.20.0".into() });
        assert!(!ask(200, r#"{"open":false,"v":1,"oldest":"0.20.0"}"#).unwrap().open);
        assert!(!ask(200, r#"{"open":true,"v":2,"oldest":"0.20.0"}"#).unwrap().open, "another format");
        for (status, body) in [(200, "<!doctype html>"), (200, r#"{"open":true}"#), (200, r#"{"open":"yes","v":1,"oldest":"0.20.0"}"#), (200, r#"{"open":true,"v":1,"oldest":"soon"}"#), (301, r#"{"open":true,"v":1,"oldest":"0.20.0"}"#), (404, ""), (503, "")] {
            assert!(ask(status, body).is_err(), "{status} {body}");
        }
    }

    #[test]
    fn the_secret_travels_in_a_header_and_never_in_what_is_shown() {
        let m = MockClient::new();
        m.route(ADDRESS, 200, r#"{"ok":true,"stored":1,"cards":3}"#);
        assert_eq!(post(&m, "{}", "s3cret").unwrap(), Taken { cards: 3 });
        delete(&m, "abc", "s3cret").unwrap();
        let sent = m.requests.lock().unwrap();
        assert_eq!(sent[0].body.as_ref().unwrap().1, b"{}");
        assert_eq!((sent[1].method.clone(), sent[1].url.as_str()), (Method::Delete, ADDRESS));
        assert!(sent.iter().all(|r| r.headers.iter().any(|(k, v)| k == KEY_HEADER && v == "s3cret") && !format!("{r:?}").contains("s3cret")));
        let m = MockClient::new();
        m.route(ADDRESS, 403, r#"{"ok":false}"#);
        assert!(post(&m, "{}", "k").is_err() && delete(&m, "abc", "k").is_err());
    }
}
