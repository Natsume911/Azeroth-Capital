//! The Windows app's own work end to end, without a window: a game folder
//! is chosen, the addon installed, a save imported, the addon's data
//! written, and a new save picked up by the automatic sync.

use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use capital_desktop::engine::BattleNetCredentials;
use capital_desktop::{Desktop, Host};
use serde_json::json;

struct TestHost {
    data: PathBuf,
    addon: PathBuf,
    credentials: Mutex<Option<BattleNetCredentials>>,
    notified: Mutex<Vec<String>>,
}

impl Host for TestHost {
    fn data_dir(&self) -> PathBuf {
        self.data.clone()
    }
    fn bundled_addon(&self) -> Option<PathBuf> {
        Some(self.addon.clone())
    }
    fn credentials(&self) -> Option<BattleNetCredentials> {
        self.credentials.lock().unwrap().clone()
    }
    fn save_credentials(&self, c: &BattleNetCredentials) -> Result<(), String> {
        *self.credentials.lock().unwrap() = Some(c.clone());
        Ok(())
    }
    fn delete_credentials(&self) {
        *self.credentials.lock().unwrap() = None;
    }
    fn channels(&self) -> Vec<String> {
        Vec::new()
    }
    fn save_channels(&self, _urls: &[String]) -> Result<(), String> {
        Ok(())
    }
    fn notify(&self, title: &str, _body: &str) {
        self.notified.lock().unwrap().push(title.to_string());
    }
    fn open_url(&self, _url: &str) -> Result<(), String> {
        Ok(())
    }
}

fn root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("../..")
}

/// A `_forever_` folder with one account's SavedVariables (the addon's
/// own test output, the same file the engine's tests read).
fn game(dir: &Path) -> PathBuf {
    let forever = dir.join("World of Warcraft").join("_forever_");
    let sv = forever.join("WTF").join("Account").join("ACC").join("SavedVariables");
    std::fs::create_dir_all(&sv).unwrap();
    std::fs::create_dir_all(forever.join("Interface").join("AddOns")).unwrap();
    std::fs::copy(root().join("fixtures/addon_harness_output.lua"), sv.join("AzerothCapital.lua")).unwrap();
    forever
}

#[test]
fn choose_install_import_export_and_sync() {
    let tmp = tempfile::tempdir().unwrap();
    let forever = game(tmp.path());
    let host = Arc::new(TestHost {
        data: tmp.path().join("data"),
        addon: root().join("addon/AzerothCapital"),
        credentials: Mutex::new(None),
        notified: Mutex::new(Vec::new()),
    });
    let d = Desktop::open(host.clone()).unwrap();
    let state = d.state();
    assert!(state.wow_folder.is_none() && state.addon_bundled);

    // Not a game folder: refused, nothing remembered.
    assert!(d.call("app.set_game_folder", &json!({ "path": tmp.path().to_string_lossy() })).is_err());
    assert!(d.state().wow_folder.is_none());

    // The game folder: remembered; the addon is missing until installed.
    d.call("app.set_game_folder", &json!({ "path": forever.to_string_lossy() })).unwrap();
    let state = d.state();
    assert_eq!(state.wow_folder.as_deref(), Some(forever.to_string_lossy().as_ref()));
    let toc = forever.join("Interface/AddOns/AzerothCapital/AzerothCapital.toc");
    // The first check installs an addon that is not there yet only by the
    // button; an outdated one is replaced by itself.
    if !toc.is_file() {
        assert_eq!(state.addon_status, "missing");
        d.call("app.install_addon", &json!({})).unwrap();
    }
    assert!(toc.is_file(), "addon installed");
    assert_eq!(d.state().addon_status, "current");

    // Import the save by hand: characters and ledger arrive.
    let r = d.call("app.import_game", &json!({})).unwrap();
    assert!(r["characters_updated"].as_u64().unwrap() >= 1, "{r}");
    let chars = d.call("characters", &json!({})).unwrap();
    assert!(!chars.as_array().unwrap().is_empty());

    // The window may not reach the engine's file calls directly.
    let refused = d.call("import_from_game_folder", &json!({ "forever_root": "/" })).unwrap_err();
    assert_eq!(refused.kind, "unknown_call");
    let refused = d.call("export_addon_data", &json!({})).unwrap_err();
    assert_eq!(refused.kind, "unknown_call");

    // Demo prices, then the addon's data: written into the addon's folder.
    d.call("app.set_demo", &json!({ "on": true })).unwrap();
    assert!(d.state().demo);
    assert!(d.call("app.export_addon_data", &json!({ "character_id": null })).is_err(), "demo writes nothing to the game");
    d.call("app.set_demo", &json!({ "on": false })).unwrap();
    assert!(!d.state().demo);

    // Automatic sync: a newer save is imported by itself.
    let before = d.state().last_game_sync;
    let sv = forever.join("WTF/Account/ACC/SavedVariables/AzerothCapital.lua");
    std::thread::sleep(Duration::from_millis(1_100));
    let text = std::fs::read_to_string(&sv).unwrap();
    std::fs::write(&sv, text).unwrap();
    // A save of the last 3 seconds may still be being written: it waits
    // (file times count in whole seconds, hence a little over 4).
    std::thread::sleep(Duration::from_millis(4_200));
    d.check_game();
    let after = d.state().last_game_sync;
    assert!(after.is_some() && after != before, "{before:?} → {after:?}");

    // Credentials: saved through the host, the window only learns the id.
    assert!(d.call("app.save_credentials", &json!({ "client_id": "not a key!", "client_secret": "y" })).is_err(), "keys with spaces or symbols refused");
    let id = "a".repeat(32);
    d.call("app.save_credentials", &json!({ "client_id": id, "client_secret": "b".repeat(32) })).unwrap();
    assert!(d.state().has_credentials);
    assert_eq!(d.call("app.credentials_id", &json!({})).unwrap(), json!(id));
    d.call("app.delete_credentials", &json!({})).unwrap();
    assert!(!d.state().has_credentials);

    // Only https addresses open; only text exports are saved.
    assert!(d.call("app.open_url", &json!({ "url": "file:///etc/passwd" })).is_err());
    assert!(d.call("app.save_text", &json!({ "name": "evil.exe", "text": "x" })).is_err());
}

#[test]
fn the_state_wakes_a_waiting_window() {
    let tmp = tempfile::tempdir().unwrap();
    let host = Arc::new(TestHost { data: tmp.path().to_path_buf(), addon: root().join("addon/AzerothCapital"), credentials: Mutex::new(None), notified: Mutex::new(Vec::new()) });
    let d = Desktop::open(host).unwrap();
    let v = d.state().version;
    let waiter = {
        let d = Arc::clone(&d);
        std::thread::spawn(move || d.wait_state(v, Duration::from_secs(10)).version)
    };
    std::thread::sleep(Duration::from_millis(100));
    d.call("app.set_auto_sync", &json!({ "on": false })).unwrap();
    assert!(waiter.join().unwrap() > v, "the change wakes the long poll");
    // Unchanged state: the wait ends at its timeout.
    let v = d.state().version;
    let started = std::time::Instant::now();
    assert_eq!(d.wait_state(v, Duration::from_millis(200)).version, v);
    assert!(started.elapsed() >= Duration::from_millis(190));
}
