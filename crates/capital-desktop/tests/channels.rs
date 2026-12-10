//! Notification channels from the window: each one saved on its own, the
//! other kept; the window sees which are saved, masked, never the address.

use std::path::PathBuf;
use std::sync::{Arc, Mutex};

use capital_desktop::engine::BattleNetCredentials;
use capital_desktop::{Desktop, Host};
use serde_json::{json, Value};

struct ChannelHost {
    data: PathBuf,
    channels: Mutex<Vec<String>>,
}

impl Host for ChannelHost {
    fn data_dir(&self) -> PathBuf {
        self.data.clone()
    }
    fn bundled_addon(&self) -> Option<PathBuf> {
        None
    }
    fn credentials(&self) -> Option<BattleNetCredentials> {
        None
    }
    fn save_credentials(&self, _c: &BattleNetCredentials) -> Result<(), String> {
        Ok(())
    }
    fn delete_credentials(&self) {}
    fn channels(&self) -> Vec<String> {
        self.channels.lock().unwrap().clone()
    }
    fn save_channels(&self, urls: &[String]) -> Result<(), String> {
        *self.channels.lock().unwrap() = urls.to_vec();
        Ok(())
    }
    fn notify(&self, _title: &str, _body: &str) {}
    fn open_url(&self, _url: &str) -> Result<(), String> {
        Ok(())
    }
}

const DISCORD: &str = "https://discord.com/api/webhooks/123456789012345678/AbCdEfGhIjKlMnOpQrStUvWx-yz_0123";
const DISCORD_NEW: &str = "https://discord.com/api/webhooks/876543210987654321/ZyXwVuTsRqPoNmLkJiHgFeDc-ba_9876";
const NTFY: &str = "https://ntfy.sh/my-long-secret-topic-42";

fn kinds(v: &Value) -> Vec<String> {
    v.as_array().unwrap().iter().map(|c| c["kind"].as_str().unwrap().to_string()).collect()
}

#[test]
fn one_channel_saved_keeps_the_other() {
    let tmp = tempfile::tempdir().unwrap();
    let host = Arc::new(ChannelHost { data: tmp.path().join("data"), channels: Mutex::new(Vec::new()) });
    let d = Desktop::open(host.clone()).unwrap();

    // Nothing saved yet.
    assert_eq!(d.call("app.saved_channels", &json!({})).unwrap(), json!([]));

    // The Discord webhook alone.
    let saved = d.call("app.update_channels", &json!({ "discord": DISCORD, "ntfy": "" })).unwrap();
    assert_eq!(kinds(&saved), ["discord"]);

    // Then ntfy alone: the webhook stays.
    let saved = d.call("app.update_channels", &json!({ "discord": null, "ntfy": NTFY })).unwrap();
    assert_eq!(kinds(&saved), ["discord", "ntfy"]);
    assert_eq!(*host.channels.lock().unwrap(), [DISCORD, NTFY]);
    assert_eq!(d.call("app.channels", &json!({})).unwrap(), json!(2));

    // A new webhook replaces the old one, ntfy stays.
    d.call("app.update_channels", &json!({ "discord": DISCORD_NEW })).unwrap();
    assert_eq!(*host.channels.lock().unwrap(), [NTFY, DISCORD_NEW]);

    // The window sees kinds and masked addresses, never a secret.
    let seen = d.call("app.saved_channels", &json!({})).unwrap();
    assert_eq!(kinds(&seen), ["ntfy", "discord"]);
    let text = seen.to_string();
    assert!(text.contains("ntfy.sh/…c-42") && text.contains("discord.com/api/webhooks/…9876"), "{text}");
    assert!(!text.contains("secret-topic") && !text.contains("ZyXwVu") && !text.contains("876543210987654321"), "{text}");

    // An address in the wrong field, or not valid, changes nothing.
    assert!(d.call("app.update_channels", &json!({ "discord": NTFY })).is_err());
    assert!(d.call("app.update_channels", &json!({ "ntfy": "https://ntfy.sh/bad topic" })).is_err());
    assert!(d.call("app.update_channels", &json!({ "discord": "", "ntfy": "  " })).is_err());
    assert_eq!(*host.channels.lock().unwrap(), [NTFY, DISCORD_NEW]);

    // Removing the channels removes them all.
    d.call("app.save_channels", &json!({ "urls": [] })).unwrap();
    assert!(host.channels.lock().unwrap().is_empty());
    assert_eq!(d.call("app.saved_channels", &json!({})).unwrap(), json!([]));
}
