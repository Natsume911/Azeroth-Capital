//! Push notifications to channels the player sets up: a Discord webhook or
//! an ntfy.sh topic (phone and desktop apps). No server of ours in between:
//! the app posts directly, only to these two hosts, and the URLs live in the
//! keychain (a webhook URL is a credential: whoever has it can post).

use serde_json::json;

use crate::http::{HttpClient, HttpRequest};
use crate::{check_url, Result, SourceError};

/// Longest message body sent (Discord's limit is 2,000 characters).
pub const MAX_BODY_CHARS: usize = 1_800;
/// The longest message Discord takes (escaping lengthens the text).
const DISCORD_MAX_CHARS: usize = 2_000;

#[derive(Clone, PartialEq, Eq)]
pub enum Channel {
    /// `https://discord.com/api/webhooks/{id}/{token}`
    Discord { url: String },
    /// `https://ntfy.sh/{topic}`
    Ntfy { topic: String },
}

impl std::fmt::Debug for Channel {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        // Both identify a secret: never print them.
        match self {
            Channel::Discord { .. } => f.write_str("Discord(<redacted>)"),
            Channel::Ntfy { .. } => f.write_str("Ntfy(<redacted>)"),
        }
    }
}

fn token_chars(s: &str, min: usize, max: usize) -> bool {
    (min..=max).contains(&s.len()) && s.chars().all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_')
}

impl Channel {
    /// Recognises a Discord webhook URL or an ntfy.sh topic URL; anything
    /// else is refused.
    pub fn parse(url: &str) -> Result<Channel> {
        let url = url.trim();
        let bad = || SourceError::HostNotAllowed("not a Discord webhook or ntfy.sh topic URL".into());
        if let Some(rest) = url.strip_prefix("https://discord.com/api/webhooks/").or_else(|| url.strip_prefix("https://discordapp.com/api/webhooks/")) {
            let mut parts = rest.trim_end_matches('/').split('/');
            let (Some(id), Some(token), None) = (parts.next(), parts.next(), parts.next()) else { return Err(bad()) };
            if !(id.len() >= 15 && id.len() <= 25 && id.chars().all(|c| c.is_ascii_digit())) || !token_chars(token, 20, 120) {
                return Err(bad());
            }
            return Ok(Channel::Discord { url: format!("https://discord.com/api/webhooks/{id}/{token}") });
        }
        if let Some(topic) = url.strip_prefix("https://ntfy.sh/") {
            let topic = topic.trim_end_matches('/');
            if token_chars(topic, 1, 64) {
                return Ok(Channel::Ntfy { topic: topic.to_string() });
            }
        }
        Err(bad())
    }

    pub fn kind(&self) -> &'static str {
        match self {
            Channel::Discord { .. } => "discord",
            Channel::Ntfy { .. } => "ntfy",
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Message {
    pub title: String,
    pub body: String,
    /// 1 (min) … 5 (urgent), ntfy's scale.
    pub priority: u8,
}

fn clip(s: &str, max: usize) -> String {
    let clean: String = s.chars().filter(|c| !c.is_control() || *c == '\n').collect();
    if clean.chars().count() <= max {
        return clean;
    }
    let mut out: String = clean.chars().take(max.saturating_sub(1)).collect();
    out.push('…');
    out
}

/// Neutralises Discord markdown, so third-party item names cannot become
/// masked links or formatting.
fn discord_escape(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for c in s.chars() {
        if matches!(c, '\\' | '*' | '_' | '~' | '`' | '|' | '>' | '[' | ']' | '(' | ')' | '#' | '-' | '<' | ':') {
            out.push('\\');
        }
        out.push(c);
    }
    out
}

/// Builds the request for a channel (kept apart from sending for tests).
pub fn request(channel: &Channel, msg: &Message) -> Result<HttpRequest> {
    let title = clip(&msg.title, 200);
    let body = clip(&msg.body, MAX_BODY_CHARS);
    let req = match channel {
        Channel::Discord { url } => {
            let payload = json!({
                "username": "Azeroth Capital",
                "content": clip(&format!("**{}**\n{}", discord_escape(&title), discord_escape(&body)), DISCORD_MAX_CHARS),
                // Never ping anyone, whatever an item name contains.
                "allowed_mentions": { "parse": [] },
            });
            HttpRequest::post_body(url.clone(), "application/json", payload.to_string().into_bytes())
        }
        Channel::Ntfy { topic } => {
            let payload = json!({
                "topic": topic,
                "title": title,
                "message": body,
                "priority": msg.priority.clamp(1, 5),
                "tags": ["moneybag"],
            });
            HttpRequest::post_body("https://ntfy.sh/", "application/json", payload.to_string().into_bytes())
        }
    };
    check_url(&req.url)?;
    Ok(req)
}

pub fn send(http: &dyn HttpClient, channel: &Channel, msg: &Message) -> Result<()> {
    let req = request(channel, msg)?;
    let resp = http.send(&req)?;
    match resp.status {
        200..=299 => Ok(()),
        429 => Err(SourceError::RateLimited {
            service: "notifications",
            retry_after_secs: resp.header("retry-after").and_then(|v| v.trim().parse().ok()).unwrap_or(60),
        }),
        401 | 403 | 404 => Err(SourceError::Auth(format!("{} answered HTTP {}: check the URL", channel.kind(), resp.status))),
        s => Err(SourceError::Status { service: "notifications", status: s, what: channel.kind().into() }),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::http::MockClient;

    const HOOK: &str = "https://discord.com/api/webhooks/123456789012345678/abcdefghijklmnopqrstuvwxyz_ABCDEF-123";

    #[test]
    fn parses_only_known_channels() {
        assert_eq!(Channel::parse(HOOK).unwrap().kind(), "discord");
        assert_eq!(Channel::parse(&HOOK.replace("discord.com", "discordapp.com")).unwrap(), Channel::parse(HOOK).unwrap());
        assert_eq!(Channel::parse("https://ntfy.sh/azeroth_capital-42").unwrap(), Channel::Ntfy { topic: "azeroth_capital-42".into() });
        for bad in [
            "http://ntfy.sh/topic",
            "https://ntfy.sh/",
            "https://ntfy.sh/a/b",
            "https://ntfy.sh/top ic",
            "https://evil.test/api/webhooks/1/2",
            "https://discord.com/api/webhooks/123/short",
            "https://discord.com/api/webhooks/123456789012345678/abcdefghijklmnopqrstuvwxyz/extra",
            "https://discord.com.evil.test/api/webhooks/123456789012345678/abcdefghijklmnopqrstuvwxyz",
        ] {
            assert!(Channel::parse(bad).is_err(), "{bad}");
        }
        assert_eq!(format!("{:?}", Channel::parse(HOOK).unwrap()), "Discord(<redacted>)");
    }

    #[test]
    fn builds_safe_payloads() {
        let msg = Message { title: "Undercut".into(), body: "@everyone Peacebloom\u{0}\n".repeat(200), priority: 9 };
        let d = request(&Channel::parse(HOOK).unwrap(), &msg).unwrap();
        let v: serde_json::Value = serde_json::from_slice(&d.body.as_ref().unwrap().1).unwrap();
        assert_eq!(v["allowed_mentions"]["parse"], json!([]));
        assert!(v["content"].as_str().unwrap().chars().count() <= MAX_BODY_CHARS + 20);
        assert!(!v["content"].as_str().unwrap().contains('\u{0}'));
        // Names full of characters to escape: still within the 2,000
        // characters Discord takes (past them it refuses the message).
        let full = Message { title: "*".repeat(300), body: "[Peace-bloom]\n".repeat(300), priority: 3 };
        let d = request(&Channel::parse(HOOK).unwrap(), &full).unwrap();
        let v: serde_json::Value = serde_json::from_slice(&d.body.as_ref().unwrap().1).unwrap();
        assert!(v["content"].as_str().unwrap().chars().count() <= 2_000, "{}", v["content"].as_str().unwrap().chars().count());
        let link = Message { title: "x".into(), body: "[Peacebloom](https://evil.test)".into(), priority: 3 };
        let d = request(&Channel::parse(HOOK).unwrap(), &link).unwrap();
        let v: serde_json::Value = serde_json::from_slice(&d.body.as_ref().unwrap().1).unwrap();
        assert!(v["content"].as_str().unwrap().contains("\\[Peacebloom\\]\\(https\\:"), "no masked links: {}", v["content"]);
        let n = request(&Channel::parse("https://ntfy.sh/t").unwrap(), &msg).unwrap();
        assert_eq!(n.url, "https://ntfy.sh/");
        let v: serde_json::Value = serde_json::from_slice(&n.body.as_ref().unwrap().1).unwrap();
        assert_eq!((v["topic"].as_str(), v["priority"].as_u64()), (Some("t"), Some(5)));
    }

    #[test]
    fn sends_and_reports_errors() {
        let http = MockClient::new();
        http.route("https://ntfy.sh/", 200, "{}").route("https://discord.com/api/webhooks/", 404, "");
        let msg = Message { title: "t".into(), body: "b".into(), priority: 3 };
        send(&http, &Channel::parse("https://ntfy.sh/t").unwrap(), &msg).unwrap();
        assert!(matches!(send(&http, &Channel::parse(HOOK).unwrap(), &msg), Err(SourceError::Auth(_))));
    }
}
