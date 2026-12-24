//! The app's own updates: the latest release of this repository on GitHub,
//! and one of its files downloaded and checked against the release's
//! `SHA256SUMS.txt` before anything uses it.
//!
//! Only this repository's releases are read: `api.github.com` answers for
//! `/repos/Natsume911/Azeroth-Capital/` alone, `github.com` for its release
//! files alone, and the redirect GitHub sends a download to must land on its
//! own file host (see [`crate::check_url`]).

use std::time::Duration;

use serde::Deserialize;
use sha2::{Digest, Sha256};

use crate::http::{HttpClient, HttpRequest, HttpResponse};
use crate::{check_url, Result, SourceError};

pub const REPO: &str = "Natsume911/Azeroth-Capital";
const LATEST: &str = "https://api.github.com/repos/Natsume911/Azeroth-Capital/releases/latest";
/// One release by its tag: the version an update came from, to go back to.
const BY_TAG: &str = "https://api.github.com/repos/Natsume911/Azeroth-Capital/releases/tags/v";
/// An installer or disk image: well under this.
const MAX_FILE: usize = 200 * 1024 * 1024;
/// How long such a file may take: a slow line needs more than the minute a
/// request is given (20 MB at 2 Mbit/s take 80 seconds).
const FILE_TIMEOUT: Duration = Duration::from_secs(15 * 60);

#[derive(Clone, Debug, PartialEq)]
pub struct Release {
    pub tag: String,
    /// The tag without its `v`: `0.6.0`.
    pub version: String,
    /// The release's page (made from its version: what the app opens is
    /// always this repository's).
    pub page: String,
    pub published_at: Option<String>,
    pub assets: Vec<Asset>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Asset {
    pub name: String,
    pub url: String,
    pub size: u64,
}

#[derive(Deserialize)]
struct ApiRelease {
    tag_name: String,
    #[serde(default)]
    published_at: Option<String>,
    #[serde(default)]
    draft: bool,
    #[serde(default)]
    prerelease: bool,
    #[serde(default)]
    assets: Vec<ApiAsset>,
}

#[derive(Deserialize)]
struct ApiAsset {
    name: String,
    browser_download_url: String,
    #[serde(default)]
    size: u64,
}

fn schema(what: &str) -> SourceError {
    SourceError::Schema { service: "GitHub", detail: what.to_string() }
}

/// A GET that follows GitHub's download redirects, every hop checked
/// against the allowlist.
pub(crate) fn get(http: &dyn HttpClient, url: &str, max_body: usize, accept: &str) -> Result<HttpResponse> {
    let mut url = url.to_string();
    for _ in 0..3 {
        check_url(&url)?;
        let mut request = HttpRequest::get(url.clone()).header("Accept", accept).max_body(max_body);
        if max_body == MAX_FILE {
            request.timeout = FILE_TIMEOUT;
        }
        let r = http.send(&request)?;
        if matches!(r.status, 301 | 302 | 303 | 307 | 308) {
            url = r.header("location").ok_or_else(|| schema("redirect without a location"))?.to_string();
            continue;
        }
        if r.status != 200 {
            return Err(SourceError::Status { service: "GitHub", status: r.status, what: url });
        }
        return Ok(r);
    }
    Err(schema("too many redirects"))
}

/// The latest published release (drafts and pre-releases are skipped by
/// GitHub's `latest`; checked again here).
pub fn latest(http: &dyn HttpClient) -> Result<Release> {
    let r = get(http, LATEST, 2 * 1024 * 1024, "application/vnd.github+json")?;
    parse_latest(&r.body)
}

/// The published release of `version` (`0.14.3`): going back to it.
pub fn release(http: &dyn HttpClient, version: &str) -> Result<Release> {
    let wanted = parse_version(version).ok_or_else(|| schema("not a version"))?;
    let (a, b, c) = wanted;
    let r = get(http, &format!("{BY_TAG}{a}.{b}.{c}"), 2 * 1024 * 1024, "application/vnd.github+json")?;
    let release = parse_latest(&r.body)?;
    if parse_version(&release.version) != Some(wanted) {
        return Err(schema("the release found is another version"));
    }
    Ok(release)
}

pub fn parse_latest(body: &[u8]) -> Result<Release> {
    let api: ApiRelease = serde_json::from_slice(body).map_err(|e| schema(&e.to_string()))?;
    if api.draft || api.prerelease {
        return Err(schema("not a published release"));
    }
    let version = api.tag_name.trim_start_matches('v').to_string();
    let Some((a, b, c)) = parse_version(&version) else { return Err(schema("tag is not a version")) };
    let assets = api
        .assets
        .into_iter()
        .filter(|a| a.name.len() <= 120 && a.name.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.')))
        .filter(|a| a.browser_download_url.starts_with(&format!("https://github.com/{REPO}/releases/download/")))
        .map(|a| Asset { name: a.name, url: a.browser_download_url, size: a.size })
        .collect();
    Ok(Release { tag: api.tag_name, version, page: format!("https://github.com/{REPO}/releases/tag/v{a}.{b}.{c}"), published_at: api.published_at, assets })
}

/// `0.6.0` → (0, 6, 0).
pub fn parse_version(v: &str) -> Option<(u32, u32, u32)> {
    let mut it = v.trim().trim_start_matches('v').split('.');
    let out = (it.next()?.parse().ok()?, it.next()?.parse().ok()?, it.next()?.parse().ok()?);
    it.next().is_none().then_some(out)
}

/// Whether `candidate` is a later version than `current`.
pub fn is_newer(current: &str, candidate: &str) -> bool {
    match (parse_version(current), parse_version(candidate)) {
        (Some(a), Some(b)) => b > a,
        _ => false,
    }
}

/// The file `name` of the release, checked against its line in one of the
/// release's `SHA256SUMS*.txt` lists: a file no list names, or whose bytes
/// differ, is refused.
pub fn download(http: &dyn HttpClient, release: &Release, name: &str) -> Result<Vec<u8>> {
    let asset = release.assets.iter().find(|a| a.name == name).ok_or_else(|| schema(&format!("no file {name} in {}", release.tag)))?;
    // Each build job lists its own files: `SHA256SUMS.txt` (Mac),
    // `SHA256SUMS-windows.txt` (Windows).
    let mut expected = None;
    for sums in release.assets.iter().filter(|a| a.name.starts_with("SHA256SUMS") && a.name.ends_with(".txt")) {
        let list = get(http, &sums.url, 64 * 1024, "application/octet-stream")?;
        if let Some(h) = expected_sum(&String::from_utf8_lossy(&list.body), name) {
            expected = Some(h);
            break;
        }
    }
    let expected = expected.ok_or_else(|| schema(&format!("{name} is in no SHA256SUMS list of the release")))?;
    let file = get(http, &asset.url, MAX_FILE, "application/octet-stream")?;
    let actual = sha256_hex(&file.body);
    if actual != expected {
        return Err(schema(&format!("{name}: fingerprint {actual} differs from the release's {expected}")));
    }
    Ok(file.body)
}

/// The hash of `name` in a `sha256sum` list (`<hex>  <name>` or `<hex> *<name>`).
pub fn expected_sum(list: &str, name: &str) -> Option<String> {
    list.lines().find_map(|line| {
        let (hash, file) = line.trim().split_once(char::is_whitespace)?;
        let file = file.trim().trim_start_matches('*');
        (file == name && hash.len() == 64 && hash.bytes().all(|b| b.is_ascii_hexdigit())).then(|| hash.to_ascii_lowercase())
    })
}

pub fn sha256_hex(bytes: &[u8]) -> String {
    Sha256::digest(bytes).iter().map(|b| format!("{b:02x}")).collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::http::MockClient;

    fn release_json() -> String {
        r#"{"tag_name":"v0.6.0","html_url":"https://github.com/Natsume911/Azeroth-Capital/releases/tag/v0.6.0","published_at":"2026-12-10T10:00:00Z",
            "assets":[
              {"name":"AzerothCapital-Windows-Setup.exe","browser_download_url":"https://github.com/Natsume911/Azeroth-Capital/releases/download/v0.6.0/AzerothCapital-Windows-Setup.exe","size":5},
              {"name":"SHA256SUMS.txt","browser_download_url":"https://github.com/Natsume911/Azeroth-Capital/releases/download/v0.6.0/SHA256SUMS.txt","size":100},
              {"name":"evil.exe","browser_download_url":"https://evil.test/evil.exe","size":1}
            ]}"#
        .into()
    }

    #[test]
    fn versions_compare_as_numbers() {
        assert!(is_newer("0.5.2", "0.6.0"));
        assert!(is_newer("0.9.9", "0.10.0"));
        assert!(!is_newer("0.6.0", "0.6.0"));
        assert!(!is_newer("0.6.1", "0.6.0"));
        assert!(!is_newer("0.6.0", "v0.6.0-beta"));
        assert_eq!(parse_version("v1.2.3"), Some((1, 2, 3)));
        assert_eq!(parse_version("1.2"), None);
    }

    #[test]
    fn a_release_keeps_only_this_repositorys_files() {
        let r = parse_latest(release_json().as_bytes()).unwrap();
        assert_eq!(r.version, "0.6.0");
        assert_eq!(r.assets.len(), 2, "a file hosted elsewhere is dropped");
        assert!(parse_latest(br#"{"tag_name":"nightly","html_url":"x","assets":[]}"#).is_err());
        assert!(parse_latest(br#"{"tag_name":"v1.0.0","html_url":"x","draft":true,"assets":[]}"#).is_err());
    }

    #[test]
    fn a_download_is_checked_against_the_release_list() {
        let body = b"hello".to_vec();
        let sum = sha256_hex(&body);
        assert_eq!(sum, "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824");
        let release = parse_latest(release_json().as_bytes()).unwrap();
        let file_url = "https://github.com/Natsume911/Azeroth-Capital/releases/download/v0.6.0/AzerothCapital-Windows-Setup.exe";
        let sums_url = "https://github.com/Natsume911/Azeroth-Capital/releases/download/v0.6.0/SHA256SUMS.txt";
        let signed = "https://release-assets.githubusercontent.com/github-production-release-asset/1/abc?sig=1";
        let mock = MockClient::new();
        mock.route_with_headers(file_url, 302, "", &[("Location", signed)]);
        mock.route(signed, 200, body.clone());
        mock.route(sums_url, 200, format!("{sum}  AzerothCapital-Windows-Setup.exe\n"));
        assert_eq!(download(&mock, &release, "AzerothCapital-Windows-Setup.exe").unwrap(), body);
        // The file has the time a slow line needs, also after the redirect; the list the usual minute.
        for r in mock.requests.lock().unwrap().iter() {
            assert_eq!(r.timeout == FILE_TIMEOUT, r.url != sums_url, "{}", r.url);
        }

        // A list that does not match the file: refused.
        let mock = MockClient::new();
        mock.route(file_url, 200, body);
        mock.route(sums_url, 200, format!("{}  AzerothCapital-Windows-Setup.exe\n", "0".repeat(64)));
        assert!(download(&mock, &release, "AzerothCapital-Windows-Setup.exe").is_err());

        // A redirect off GitHub's hosts: refused.
        let mock = MockClient::new();
        mock.route_with_headers(sums_url, 302, "", &[("Location", "https://evil.test/sums")]);
        assert!(download(&mock, &release, "AzerothCapital-Windows-Setup.exe").is_err());
    }

    #[test]
    fn a_release_is_found_by_its_version() {
        let mock = MockClient::new();
        mock.route("https://api.github.com/repos/Natsume911/Azeroth-Capital/releases/tags/v0.6.0", 200, release_json());
        let r = release(&mock, "0.6.0").unwrap();
        assert_eq!((r.tag.as_str(), r.assets.len()), ("v0.6.0", 2));
        // The answer must be the version asked for; a name that is not a
        // version is never sent.
        let mock = MockClient::new();
        mock.route("https://api.github.com/repos/Natsume911/Azeroth-Capital/releases/tags/v0.5.0", 200, release_json());
        assert!(release(&mock, "0.5.0").is_err());
        assert!(release(&mock, "../../evil").is_err());
        assert!(release(&mock, "dev").is_err());
    }

    #[test]
    fn sums_are_read_in_both_formats() {
        let h = "a".repeat(64);
        assert_eq!(expected_sum(&format!("{h}  file.exe\n{h} *other.dmg"), "other.dmg"), Some(h.clone()));
        assert_eq!(expected_sum(&format!("{h}  file.exe"), "file"), None);
    }
}
