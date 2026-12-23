//! Minimal HTTP abstraction so providers can be tested with recorded
//! responses and the transport can be swapped per platform.

use std::collections::BTreeMap;
use std::time::Duration;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Method {
    Get,
    Post,
    Delete,
}

#[derive(Clone, PartialEq)]
pub struct HttpRequest {
    pub method: Method,
    pub url: String,
    pub headers: Vec<(String, String)>,
    /// `application/x-www-form-urlencoded` body for POST.
    pub form: Vec<(String, String)>,
    /// Raw POST body with its content type (used instead of `form`).
    pub body: Option<(String, Vec<u8>)>,
    pub timeout: Duration,
    /// Largest response body accepted, after decompression.
    pub max_body: usize,
}

/// Debug output shows where a request goes, never what authorises it: the
/// headers' values (`Authorization`), the form (credentials) and the path
/// (a Discord webhook's token, an ntfy topic) are left out.
impl std::fmt::Debug for HttpRequest {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        let host = self.url.splitn(4, '/').take(3).collect::<Vec<_>>().join("/");
        f.debug_struct("HttpRequest")
            .field("method", &self.method)
            .field("url", &format!("{host}/<path>"))
            .field("headers", &self.headers.iter().map(|(k, _)| k.as_str()).collect::<Vec<_>>())
            .field("form", &self.form.iter().map(|(k, _)| k.as_str()).collect::<Vec<_>>())
            .field("body", &self.body.as_ref().map(|(t, b)| format!("{t}, {} bytes", b.len())))
            .finish()
    }
}

impl HttpRequest {
    pub fn get(url: impl Into<String>) -> HttpRequest {
        HttpRequest { method: Method::Get, url: url.into(), headers: Vec::new(), form: Vec::new(), body: None, timeout: Duration::from_secs(60), max_body: DEFAULT_MAX_BODY }
    }

    pub fn post_form(url: impl Into<String>, form: Vec<(String, String)>) -> HttpRequest {
        HttpRequest { method: Method::Post, url: url.into(), headers: Vec::new(), form, body: None, timeout: Duration::from_secs(30), max_body: SMALL_BODY }
    }

    /// POST with a raw body (`application/json`, `text/plain`…).
    pub fn post_body(url: impl Into<String>, content_type: &str, body: Vec<u8>) -> HttpRequest {
        HttpRequest {
            method: Method::Post,
            url: url.into(),
            headers: Vec::new(),
            form: Vec::new(),
            body: Some((content_type.to_string(), body)),
            timeout: Duration::from_secs(20),
            max_body: SMALL_BODY,
        }
    }

    /// DELETE, without a body.
    pub fn delete(url: impl Into<String>) -> HttpRequest {
        HttpRequest { method: Method::Delete, url: url.into(), headers: Vec::new(), form: Vec::new(), body: None, timeout: Duration::from_secs(20), max_body: SMALL_BODY }
    }

    /// Accepts a larger response (full auction house dumps).
    pub fn max_body(mut self, bytes: usize) -> HttpRequest {
        self.max_body = bytes.min(MAX_BODY);
        self
    }

    pub fn header(mut self, name: &str, value: impl Into<String>) -> HttpRequest {
        self.headers.push((name.to_string(), value.into()));
        self
    }

    pub fn query(mut self, params: &[(&str, &str)]) -> HttpRequest {
        let mut first = !self.url.contains('?');
        for (k, v) in params {
            self.url.push(if first { '?' } else { '&' });
            first = false;
            self.url.push_str(&encode(k));
            self.url.push('=');
            self.url.push_str(&encode(v));
        }
        self
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct HttpResponse {
    pub status: u16,
    /// Header names lowercased.
    pub headers: BTreeMap<String, String>,
    pub body: Vec<u8>,
}

impl HttpResponse {
    pub fn header(&self, name: &str) -> Option<&str> {
        self.headers.get(&name.to_ascii_lowercase()).map(String::as_str)
    }
}

#[derive(Debug, thiserror::Error)]
pub enum HttpError {
    #[error("network error: {0}")]
    Transport(String),
    #[error("response too large (> {0} bytes)")]
    TooLarge(usize),
}

pub trait HttpClient: Send + Sync {
    fn send(&self, request: &HttpRequest) -> Result<HttpResponse, HttpError>;
}

/// Percent-encoding for query strings and form bodies (RFC 3986
/// unreserved characters are kept).
pub fn encode(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for b in s.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => out.push(b as char),
            _ => out.push_str(&format!("%{b:02X}")),
        }
    }
    out
}

/// Absolute ceiling of a response body (full auction house dumps).
pub const MAX_BODY: usize = 256 * 1024 * 1024;
/// Default ceiling: catalogue and history documents. Parsed into JSON
/// values, they take tens of times their size in memory.
pub const DEFAULT_MAX_BODY: usize = 16 * 1024 * 1024;
/// Tokens, profiles, notifications.
pub const SMALL_BODY: usize = 2 * 1024 * 1024;

#[cfg(feature = "http")]
pub use ureq_client::UreqClient;

#[cfg(feature = "http")]
mod ureq_client {
    use super::*;
    use std::io::Read;

    /// Production client: ureq with rustls, gzip, honouring the
    /// `HTTPS_PROXY`/`HTTP_PROXY` environment variables.
    pub struct UreqClient {
        agent: ureq::Agent,
        user_agent: String,
    }

    impl UreqClient {
        pub fn new(user_agent: impl Into<String>) -> UreqClient {
            // No redirects: every URL the app contacts passes the host
            // allowlist, and a redirect would lead elsewhere. HTTPS only.
            let config = ureq::Agent::config_builder()
                .http_status_as_error(false)
                .max_redirects(0)
                .https_only(true)
                .timeout_global(Some(Duration::from_secs(180)))
                .build();
            UreqClient { agent: ureq::Agent::new_with_config(config), user_agent: user_agent.into() }
        }
    }

    impl HttpClient for UreqClient {
        fn send(&self, request: &HttpRequest) -> Result<HttpResponse, HttpError> {
            // A request may name its own User-Agent (a source that asks for
            // a generic one): it replaces the app's, never joins it.
            let agent = request.headers.iter().find(|(k, _)| k.eq_ignore_ascii_case("user-agent")).map(|(_, v)| v.as_str()).unwrap_or(&self.user_agent);
            let others = || request.headers.iter().filter(|(k, _)| !k.eq_ignore_ascii_case("user-agent"));
            let result = match request.method {
                Method::Get => {
                    let mut req = self.agent.get(&request.url).header("User-Agent", agent);
                    for (k, v) in others() {
                        req = req.header(k.as_str(), v.as_str());
                    }
                    req.config().timeout_global(Some(request.timeout)).build().call()
                }
                Method::Delete => {
                    let mut req = self.agent.delete(&request.url).header("User-Agent", agent);
                    for (k, v) in others() {
                        req = req.header(k.as_str(), v.as_str());
                    }
                    req.config().timeout_global(Some(request.timeout)).build().call()
                }
                Method::Post => {
                    let mut req = self.agent.post(&request.url).header("User-Agent", agent);
                    for (k, v) in others() {
                        req = req.header(k.as_str(), v.as_str());
                    }
                    match &request.body {
                        Some((content_type, body)) => {
                            req.header("Content-Type", content_type.as_str()).config().timeout_global(Some(request.timeout)).build().send(body.as_slice())
                        }
                        None => {
                            let form: Vec<(&str, &str)> = request.form.iter().map(|(k, v)| (k.as_str(), v.as_str())).collect();
                            req.config().timeout_global(Some(request.timeout)).build().send_form(form)
                        }
                    }
                }
            };
            let mut response = result.map_err(|e| HttpError::Transport(e.to_string()))?;
            let status = response.status().as_u16();
            let headers = response
                .headers()
                .iter()
                .filter_map(|(k, v)| Some((k.as_str().to_ascii_lowercase(), v.to_str().ok()?.to_string())))
                .collect();
            let mut body = Vec::new();
            response
                .body_mut()
                .as_reader()
                .take(request.max_body as u64 + 1)
                .read_to_end(&mut body)
                .map_err(|e| HttpError::Transport(e.to_string()))?;
            if body.len() > request.max_body {
                return Err(HttpError::TooLarge(request.max_body));
            }
            Ok(HttpResponse { status, headers, body })
        }
    }
}

/// Test double: returns canned responses by URL prefix and records requests.
#[derive(Default)]
pub struct MockClient {
    routes: std::sync::Mutex<Vec<(String, HttpResponse)>>,
    pub requests: std::sync::Mutex<Vec<HttpRequest>>,
}

impl MockClient {
    pub fn new() -> MockClient {
        MockClient::default()
    }

    pub fn route(&self, url_prefix: &str, status: u16, body: impl Into<Vec<u8>>) -> &Self {
        self.route_with_headers(url_prefix, status, body, &[])
    }

    pub fn route_with_headers(&self, url_prefix: &str, status: u16, body: impl Into<Vec<u8>>, headers: &[(&str, &str)]) -> &Self {
        let headers = headers.iter().map(|(k, v)| (k.to_ascii_lowercase(), v.to_string())).collect();
        self.routes.lock().unwrap().push((url_prefix.to_string(), HttpResponse { status, headers, body: body.into() }));
        self
    }
}

impl HttpClient for MockClient {
    fn send(&self, request: &HttpRequest) -> Result<HttpResponse, HttpError> {
        self.requests.lock().unwrap().push(request.clone());
        let routes = self.routes.lock().unwrap();
        // Longest matching prefix wins.
        routes
            .iter()
            .filter(|(prefix, _)| request.url.starts_with(prefix.as_str()))
            .max_by_key(|(prefix, _)| prefix.len())
            .map(|(_, r)| r.clone())
            .ok_or_else(|| HttpError::Transport(format!("no mock route for {}", request.url)))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn debug_output_shows_no_secrets() {
        let r = HttpRequest::post_form("https://discord.com/api/webhooks/123/tok3n-secret", vec![("client_secret".into(), "s3cr3t".into())]).header("Authorization", "Bearer abc123");
        let shown = format!("{r:?}");
        assert!(shown.contains("discord.com") && shown.contains("Authorization") && shown.contains("client_secret"), "{shown}");
        assert!(!shown.contains("tok3n") && !shown.contains("s3cr3t") && !shown.contains("abc123"), "{shown}");
    }

    #[test]
    fn encodes_queries() {
        let r = HttpRequest::get("https://x.test/a").query(&[("namespace", "dynamic-forever-eu"), ("q", "a b&c")]);
        assert_eq!(r.url, "https://x.test/a?namespace=dynamic-forever-eu&q=a%20b%26c");
        let r = HttpRequest::get("https://x.test/a?x=1").query(&[("y", "2")]);
        assert_eq!(r.url, "https://x.test/a?x=1&y=2");
    }

    #[test]
    fn mock_routes_by_longest_prefix() {
        let m = MockClient::new();
        m.route("https://x.test/", 404, "no").route("https://x.test/ok", 200, "yes");
        assert_eq!(m.send(&HttpRequest::get("https://x.test/ok?z=1")).unwrap().body, b"yes");
        assert_eq!(m.send(&HttpRequest::get("https://x.test/other")).unwrap().status, 404);
        assert!(m.send(&HttpRequest::get("https://y.test/")).is_err());
    }
}
