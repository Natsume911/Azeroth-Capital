//! Sends the alerts that matter away from the Mac (Discord, ntfy), once
//! each: an alert a channel already had is not sent there again for 12
//! hours.

use std::collections::{BTreeMap, BTreeSet};

use serde::{Deserialize, Serialize};

use capital_core::market::MarketKey;
use capital_core::Timestamp;
use capital_sources::notify::{send, Channel, Message};

use crate::analysis::{tr, Alert, AlertKind};
use crate::i18n::trf;
use crate::settings::Settings;
use crate::{Engine, EngineError, Result};

const SENT_KEY: &str = "notify.sent";
/// An alert is sent again only after this long.
pub const RESEND_AFTER: i64 = 12 * 3_600;
/// At most this many alerts per message.
const MAX_PER_MESSAGE: usize = 10;

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct PushReport {
    /// Alerts included in the message.
    pub sent: u32,
    /// Alerts already sent recently.
    pub skipped: u32,
    /// Channels that accepted the message.
    pub channels: u32,
    /// Channels that refused it, with the reason.
    pub errors: Vec<String>,
}

pub(crate) fn worth_pushing(a: &Alert) -> bool {
    // An undercut not worth chasing (severity 1) is listed, not pushed.
    (a.kind != AlertKind::Undercut || a.severity >= 2) && matches!(a.kind, AlertKind::Undercut | AlertKind::Sold | AlertKind::CooldownReady | AlertKind::BelowTarget | AlertKind::AboveTarget | AlertKind::Bargain | AlertKind::PriceSpike | AlertKind::SupplyDrop)
}

fn key(a: &Alert) -> String {
    format!("{:?}|{}|{}", a.kind, a.item_id.unwrap_or(0), a.title)
}

/// An alert sent to one channel: the channel by a sum of its address (the
/// address itself is a secret, and stays in the settings).
fn channel_key(ch: &Channel, a: &Alert) -> String {
    let address = match ch {
        Channel::Discord { url } => url,
        Channel::Ntfy { topic } => topic,
    };
    let sum = address.bytes().fold(0xcbf2_9ce4_8422_2325_u64, |h, b| (h ^ u64::from(b)).wrapping_mul(0x0100_0000_01b3));
    format!("{sum:016x}|{}", key(a))
}

/// The alerts in one message, the gravest first.
fn message(settings: &Settings, mut fresh: Vec<&Alert>) -> Message {
    fresh.sort_by_key(|a| std::cmp::Reverse(a.severity));
    let shown = &fresh[..fresh.len().min(MAX_PER_MESSAGE)];
    let mut body: String = shown.iter().map(|a| format!("• {} — {}", a.title, a.detail)).collect::<Vec<_>>().join("\n");
    if fresh.len() > shown.len() {
        body.push_str(&trf(settings, "\n…e altri {n}.", "\n…and {n} more.", &[("n", &(fresh.len() - shown.len()))]));
    }
    let title = if fresh.len() == 1 {
        fresh[0].title.clone()
    } else {
        trf(settings, "{n} avvisi da Azeroth Capital", "{n} alerts from Azeroth Capital", &[("n", &fresh.len())])
    };
    let priority = if fresh.iter().any(|a| a.kind == AlertKind::Undercut || a.severity >= 3) { 4 } else { 3 };
    Message { title, body, priority }
}

impl Engine {
    /// Parses and checks channel URLs (Discord webhook, ntfy.sh topic).
    pub fn parse_channels(urls: &[String]) -> Result<Vec<Channel>> {
        urls.iter().filter(|u| !u.trim().is_empty()).map(|u| Channel::parse(u).map_err(EngineError::from)).collect()
    }

    /// Sends the new alerts of `market` to every channel, in one message.
    pub fn push_alerts(&self, market: &MarketKey, channel_urls: &[String], now: Timestamp) -> Result<PushReport> {
        let channels = Self::parse_channels(channel_urls)?;
        let mut report = PushReport::default();
        if channels.is_empty() {
            return Ok(report);
        }
        let settings = self.settings()?;
        let alerts: Vec<Alert> = self.alerts(market, now)?.into_iter().filter(worth_pushing).collect();
        let mut sent: BTreeMap<String, Timestamp> = self.db().setting(SENT_KEY)?.and_then(|s| serde_json::from_str(&s).ok()).unwrap_or_default();
        sent.retain(|_, at| now - *at < 3 * RESEND_AFTER);
        // Each channel's own, or one that was down for a while never hears
        // of what the others got. (An alert kept with no channel is from
        // before 0.29: it went to all.)
        let recent = |key: &str| sent.get(key).is_some_and(|at| now - at < RESEND_AFTER);
        let todo: Vec<Vec<&Alert>> = channels.iter().map(|ch| alerts.iter().filter(|a| !recent(&key(a)) && !recent(&channel_key(ch, a))).collect()).collect();
        report.skipped = alerts.iter().filter(|a| !todo.iter().any(|t| t.iter().any(|x| std::ptr::eq(*x, *a)))).count() as u32;
        let mut delivered: BTreeSet<String> = BTreeSet::new();
        for (ch, fresh) in channels.iter().zip(todo) {
            if fresh.is_empty() {
                continue;
            }
            match send(self.http.as_ref(), ch, &message(&settings, fresh.clone())) {
                Ok(()) => {
                    report.channels += 1;
                    for a in fresh {
                        delivered.insert(key(a));
                        sent.insert(channel_key(ch, a), now);
                    }
                }
                Err(e) => report.errors.push(format!("{}: {e}", ch.kind())),
            }
        }
        if report.channels > 0 {
            report.sent = delivered.len() as u32;
            self.db().set_setting(SENT_KEY, &serde_json::to_string(&sent).unwrap_or_default())?;
        }
        Ok(report)
    }

    /// Sends a test message to one channel.
    pub fn test_channel(&self, url: &str) -> Result<()> {
        let settings = self.settings()?;
        let ch = Channel::parse(url)?;
        let msg = Message {
            title: "Azeroth Capital".into(),
            body: tr(&settings, "Notifiche attive: qui arriveranno le aste superate e gli altri avvisi.", "Notifications on: undercut auctions and other alerts will arrive here."),
            priority: 3,
        };
        Ok(send(self.http.as_ref(), &ch, &msg)?)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Arc;

    use capital_core::character::{Holding, Location};
    use capital_sources::http::MockClient;

    #[test]
    fn pushes_new_alerts_once() {
        let http = Arc::new(MockClient::new());
        http.route("https://ntfy.sh/", 200, "{}");
        let e = Engine::in_memory(http.clone()).unwrap();
        let now = 1_796_400_000;
        e.seed_demo(now).unwrap();
        let market = e.active_market().unwrap();
        // An auction listed far above the market: undercut.
        let mut c = e.characters().unwrap().remove(0);
        c.holdings.push(Holding {
            item_id: 900_004,
            variant: String::new(),
            quantity: 3,
            location: Location::Auctions,
            bound: false,
            listed_unit_price: Some(1_000_000),
            expires_at: Some(now + 3_600),
            listed_house: None,
            auction_id: None,
        });
        c.updated_at += 1;
        e.db().upsert_character(&c).unwrap();

        let urls = vec!["https://ntfy.sh/my-topic".to_string(), String::new()];
        assert!(e.push_alerts(&market, &["https://evil.test/x".into()], now).is_err());
        let r = e.push_alerts(&market, &urls, now).unwrap();
        assert!(r.sent >= 1 && r.channels == 1 && r.errors.is_empty(), "{r:?}");
        let body = String::from_utf8(http.requests.lock().unwrap().last().unwrap().body.clone().unwrap().1).unwrap();
        assert!(body.contains("my-topic"));

        let again = e.push_alerts(&market, &urls, now + 600).unwrap();
        assert_eq!(again.sent, 0, "not repeated");
        assert!(again.skipped >= 1);
        let later = e.push_alerts(&market, &urls, now + RESEND_AFTER + 1).unwrap();
        assert!(later.sent >= 1, "sent again after 12 hours");

        // A failing channel is reported, and nothing is marked as sent.
        let failing = Arc::new(MockClient::new());
        failing.route("https://ntfy.sh/", 500, "");
        let e2 = Engine::in_memory(failing).unwrap();
        e2.seed_demo(now).unwrap();
        e2.db().upsert_character(&c).unwrap();
        let r = e2.push_alerts(&market, &urls, now).unwrap();
        assert_eq!((r.sent, r.channels, r.errors.len()), (0, 0, 1));

        // One of two channels down: once back it gets what it missed, the
        // other nothing twice.
        let both = vec!["https://ntfy.sh/my-topic".to_string(), "https://discord.com/api/webhooks/123456789012345678/secret-token-secret-token".to_string()];
        let http = Arc::new(MockClient::new());
        http.route("https://ntfy.sh/", 200, "{}");
        http.route("https://discord.com/", 500, "");
        let e3 = Engine::in_memory(http.clone()).unwrap();
        e3.seed_demo(now).unwrap();
        e3.db().upsert_character(&c).unwrap();
        let r = e3.push_alerts(&market, &both, now).unwrap();
        assert!(r.sent >= 1 && r.channels == 1 && r.errors.len() == 1, "{r:?}");
        assert!(!e3.db().setting(SENT_KEY).unwrap().unwrap().contains("secret-token"), "no address in what is kept");
        http.route("https://discord.com/", 204, "");
        let asked = |to: &str| http.requests.lock().unwrap().iter().filter(|r| r.url.starts_with(to)).count();
        let ntfy = asked("https://ntfy.sh/");
        let r = e3.push_alerts(&market, &both, now + 600).unwrap();
        assert!(r.sent >= 1 && r.channels == 1 && r.errors.is_empty(), "{r:?}");
        assert_eq!(asked("https://ntfy.sh/"), ntfy, "not twice");
        assert_eq!(e3.push_alerts(&market, &both, now + 1_200).unwrap().sent, 0);
    }
}
