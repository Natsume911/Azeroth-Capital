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
    /// Notification addresses saved, and where the save dialog answers.
    channels: Vec<String>,
    save_to: Option<PathBuf>,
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
        self.channels.clone()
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
    fn pick_save_file(&self, suggested: &str) -> Option<PathBuf> {
        self.save_to.as_ref().map(|dir| dir.join(suggested))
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
        channels: Vec::new(),
        save_to: None,
    });
    let d = Desktop::open(host.clone()).unwrap();
    let state = d.state();
    assert!(state.wow_folder.is_none() && state.addon_bundled);

    // Not a game folder: refused, nothing remembered.
    assert!(d.call("app.set_game_folder", &json!({ "path": tmp.path().to_string_lossy() })).is_err());
    assert!(d.state().wow_folder.is_none());

    // The game folder, or the "World of Warcraft" above it: remembered; the
    // addon is missing until installed.
    d.call("app.set_game_folder", &json!({ "path": forever.parent().unwrap().to_string_lossy() })).unwrap();
    assert_eq!(d.state().wow_folder.as_deref(), Some(forever.to_string_lossy().as_ref()));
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

/// The market follows the character played, not the one who chooses it.
#[test]
fn the_market_follows_the_character_played() {
    let tmp = tempfile::tempdir().unwrap();
    let forever = game(tmp.path());
    let sv = forever.join("WTF/Account/ACC/SavedVariables/AzerothCapital.lua");
    let alliance = std::fs::read_to_string(&sv).unwrap();
    let play = |faction: &str| {
        let text = alliance.replace("[\"faction\"] = \"Alliance\"", &format!("[\"faction\"] = \"{faction}\""));
        std::fs::write(&sv, text).unwrap();
    };
    let host = Arc::new(TestHost {
        data: tmp.path().join("data"),
        addon: root().join("addon/AzerothCapital"),
        credentials: Mutex::new(None),
        notified: Mutex::new(Vec::new()),
        channels: Vec::new(),
        save_to: None,
    });
    let d = Desktop::open(host).unwrap();
    d.call("app.set_game_folder", &json!({ "path": forever.to_string_lossy() })).unwrap();
    let house = |h: &str| {
        let mut s = serde_json::to_value(d.state().settings.unwrap()).unwrap();
        s["house"] = json!(h);
        s["terms_acknowledged"] = json!(true);
        d.call("app.save_settings", &json!({ "settings": s })).unwrap();
    };
    let read = || {
        d.call("app.import_game", &json!({})).unwrap();
        (d.state().market.house, d.state().settings.unwrap().house)
    };
    let is = |h: &str| (h.to_string(), h.to_string());

    // The game is found, and its save read, with the first window still
    // open: nothing is decided, and the window knows whose house to propose.
    play("Horde");
    assert_eq!(read(), is("alliance"));
    assert_eq!(d.state().played_market.unwrap().house, "horde");
    // Start on the other faction all the same: the next save says it.
    house("alliance");
    assert_eq!(read(), is("horde"));
    play("Alliance");
    assert_eq!(read(), is("alliance"));
    assert!(d.state().status.ends_with("the character you play.") || d.state().status.ends_with("del personaggio che giochi."), "{}", d.state().status);
    assert!(d.state().next_refresh_at.is_some(), "its prices are asked for");

    // Looking at another house is the player's choice: the same character
    // saving again does not undo it.
    house("horde");
    assert_eq!(read(), is("horde"));
    // The neutral house serves both.
    house("neutral");
    play("Horde");
    assert_eq!(read(), is("neutral"));
    // A character of the other faction played, on a house it cannot use.
    house("horde");
    play("Alliance");
    assert_eq!(read(), is("alliance"));
    play("Horde");
    assert_eq!(read(), is("horde"));

    // The demo has its own market: a save read there does not move it.
    d.call("app.set_demo", &json!({ "on": true })).unwrap();
    let demo = d.state().market.house;
    play(if demo == "horde" { "Alliance" } else { "Horde" });
    assert_eq!(read(), is(&demo));
    d.call("app.set_demo", &json!({ "on": false })).unwrap();
    assert_eq!(read().0, if demo == "horde" { "alliance" } else { "horde" });
}

/// The same computer with a download that never ends: the worker stops for
/// good where a refresh begins (it asks for the credentials there).
struct SlowHost {
    host: TestHost,
    began: Mutex<std::sync::mpsc::Sender<()>>,
}

impl Host for SlowHost {
    fn data_dir(&self) -> PathBuf {
        self.host.data_dir()
    }
    fn bundled_addon(&self) -> Option<PathBuf> {
        self.host.bundled_addon()
    }
    fn credentials(&self) -> Option<BattleNetCredentials> {
        if std::thread::current().name() == Some("azeroth-capital") {
            let _ = self.began.lock().unwrap().send(());
            loop {
                std::thread::park();
            }
        }
        self.host.credentials()
    }
    fn save_credentials(&self, c: &BattleNetCredentials) -> Result<(), String> {
        self.host.save_credentials(c)
    }
    fn delete_credentials(&self) {
        self.host.delete_credentials()
    }
    fn channels(&self) -> Vec<String> {
        self.host.channels()
    }
    fn save_channels(&self, urls: &[String]) -> Result<(), String> {
        self.host.save_channels(urls)
    }
    fn notify(&self, title: &str, body: &str) {
        self.host.notify(title, body)
    }
    fn open_url(&self, url: &str) -> Result<(), String> {
        self.host.open_url(url)
    }
    fn pick_save_file(&self, suggested: &str) -> Option<PathBuf> {
        self.host.pick_save_file(suggested)
    }
}

/// An app just updated, opened: the addon in the game is the new one before
/// the first download, which can take minutes (the player opens the game
/// meanwhile), not after it.
#[test]
fn the_addon_is_updated_before_the_first_download() {
    let tmp = tempfile::tempdir().unwrap();
    let forever = game(tmp.path());
    let host = || TestHost {
        data: tmp.path().join("data"),
        addon: root().join("addon/AzerothCapital"),
        credentials: Mutex::new(None),
        notified: Mutex::new(Vec::new()),
        channels: Vec::new(),
        save_to: None,
    };
    let d = Desktop::open(Arc::new(host())).unwrap();
    d.call("app.set_game_folder", &json!({ "path": forever.to_string_lossy() })).unwrap();
    d.call("app.install_addon", &json!({})).unwrap();
    let mut s = d.call("settings", &json!({})).unwrap();
    s["terms_acknowledged"] = json!(true);
    d.call("app.save_settings", &json!({ "settings": s })).unwrap();
    // The game has the addon of the app before this one.
    let core = forever.join("Interface/AddOns/AzerothCapital/Core.lua");
    std::fs::write(&core, "-- an older one").unwrap();
    drop(d);

    let (began, first) = std::sync::mpsc::channel();
    let d = Desktop::open(Arc::new(SlowHost { host: host(), began: Mutex::new(began) })).unwrap();
    assert_eq!(d.state().addon_status, "unknown");
    d.start(false);
    first.recv_timeout(Duration::from_secs(60)).expect("the first download begins");
    assert_eq!(d.state().addon_status, "current");
    assert_eq!(std::fs::read(&core).unwrap(), std::fs::read(root().join("addon/AzerothCapital/Core.lua")).unwrap());
    assert!(d.state().addon_ready_at.is_some(), "Today says /reload loads it");
    d.stop();
}

#[test]
fn the_state_wakes_a_waiting_window() {
    let tmp = tempfile::tempdir().unwrap();
    let host = Arc::new(TestHost { data: tmp.path().to_path_buf(), addon: root().join("addon/AzerothCapital"), credentials: Mutex::new(None), notified: Mutex::new(Vec::new()), channels: Vec::new(), save_to: None });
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

/// The diagnostics file: saved where the dialog says, with no secret the
/// app holds and no name; the engine's own call is not the window's. A
/// copy of the data restored: the settings follow it.
#[test]
fn diagnostics_are_saved_without_secrets_and_a_copy_restores() {
    let tmp = tempfile::tempdir().unwrap();
    let forever = game(tmp.path());
    let out = tmp.path().join("out");
    std::fs::create_dir_all(&out).unwrap();
    let webhook = "https://discord.com/api/webhooks/42/SecretWebhookToken";
    let host = Arc::new(TestHost {
        data: tmp.path().join("data"),
        addon: root().join("addon/AzerothCapital"),
        credentials: Mutex::new(Some(BattleNetCredentials { client_id: "c".repeat(32), client_secret: "SuperSecretValue1234".into() })),
        notified: Mutex::new(Vec::new()),
        channels: vec![webhook.into()],
        save_to: Some(out.clone()),
    });
    let d = Desktop::open(host).unwrap();
    d.call("app.set_game_folder", &json!({ "path": forever.to_string_lossy() })).unwrap();
    if d.state().addon_status != "current" {
        d.call("app.install_addon", &json!({})).unwrap();
    }
    d.call("app.import_game", &json!({})).unwrap();
    // An error that carried the secrets and a name into the log.
    d.call("log_error", &json!({ "message": format!("posting to {webhook} with SuperSecretValue1234 for Liraen failed") })).unwrap();

    let refused = d.call("diagnostics_report", &json!({ "context": {} })).unwrap_err();
    assert_eq!(refused.kind, "unknown_call");
    let saved = d.call("app.save_diagnostics", &json!({})).unwrap();
    let path = PathBuf::from(saved.as_str().expect("where it went"));
    assert!(path.starts_with(&out) && path.file_name().unwrap().to_string_lossy().starts_with("AzerothCapital-diagnostics-"));
    let text = std::fs::read_to_string(&path).unwrap();
    for gone in ["SecretWebhookToken", "discord.com", "SuperSecretValue1234", &"c".repeat(32), "Liraen", "ACC"] {
        assert!(!text.contains(gone), "{gone} in the diagnostics:\n{text}");
    }
    assert!(text.contains("Character 1") && text.contains("== Addon performance") && text.contains("Addon: current"), "{text}");
    assert!(d.state().status.contains(&path.display().to_string()), "the app says where it went");

    // A copy now, a change, the copy back.
    let copy = d.call("backup_now", &json!({})).unwrap();
    let name = copy["name"].as_str().unwrap().to_string();
    let mut s = d.state().settings.unwrap();
    s.house = "horde".into();
    d.call("app.save_settings", &json!({ "settings": s })).unwrap();
    assert_eq!(d.state().market.house, "horde");
    let back = d.call("app.restore_backup", &json!({ "name": name })).unwrap();
    assert!(back["name"].as_str().is_some_and(|n| n.contains("-restore-")), "{back}");
    assert_eq!(d.state().market.house, "alliance", "the settings follow the restored data");
    let list = d.call("backups", &json!({})).unwrap();
    assert!(list.as_array().unwrap().len() >= 2);
    assert!(d.call("app.restore_backup", &json!({ "name": "../../capital.sqlite" })).is_err());
}

/// The data's file is damaged and does not open: the newest whole copy is
/// offered before anything opens, and the app opens on it.
#[test]
fn damaged_data_gives_way_to_the_newest_copy() {
    let tmp = tempfile::tempdir().unwrap();
    let data = tmp.path().join("data");
    let open = || {
        Desktop::open(Arc::new(TestHost {
            data: data.clone(),
            addon: root().join("addon/AzerothCapital"),
            credentials: Mutex::new(None),
            notified: Mutex::new(Vec::new()),
            channels: Vec::new(),
            save_to: None,
        }))
    };
    let d = open().unwrap();
    let mut s = d.state().settings.unwrap();
    s.house = "horde".into();
    d.call("app.save_settings", &json!({ "settings": s })).unwrap();
    let copy = d.call("backup_now", &json!({})).unwrap()["name"].as_str().unwrap().to_string();
    drop(d);
    let db = data.join("capital.sqlite");
    for journal in ["capital.sqlite-wal", "capital.sqlite-shm"] {
        let _ = std::fs::remove_file(data.join(journal));
    }
    let whole = std::fs::read(&db).unwrap();
    // The page that holds the settings alone: without them no page of the
    // app could offer the copy.
    let mark = b"settings.v1{\"";
    let mut file = whole.clone();
    let hit: Vec<usize> = (4096..file.len()).step_by(4096).filter(|p| file[*p..*p + 4096].windows(mark.len()).any(|w| w == mark)).collect();
    assert!(!hit.is_empty());
    for p in hit {
        file[p..p + 4096].fill(0xA5);
    }
    std::fs::write(&db, file).unwrap();
    let e = open().err().expect("settings that cannot be read: it does not open");
    assert_eq!(capital_desktop::damaged_data_offer(&data, &e).expect("an offer").copy.as_deref(), Some(copy.as_str()));

    // The first page.
    let mut file = whole;
    file[..4096].fill(0);
    std::fs::write(&db, file).unwrap();

    let e = open().err().expect("it does not open");
    let offer = capital_desktop::damaged_data_offer(&data, &e).expect("an offer");
    assert_eq!(offer.copy.as_deref(), Some(copy.as_str()));
    assert!(capital_desktop::damaged_data_offer(&data, &capital_desktop::ApiError::invalid("something else")).is_none());
    capital_desktop::replace_damaged_data(&data, offer.copy.as_deref()).unwrap();
    assert_eq!(open().unwrap().state().market.house, "horde", "the copy's data");
    assert!(std::fs::read_dir(&data).unwrap().flatten().any(|f| f.file_name().to_string_lossy().starts_with("capital-damaged-")), "the damaged file is kept");
}

#[test]
fn an_update_that_does_not_start_offers_the_way_back() {
    let tmp = tempfile::tempdir().unwrap();
    let data = tmp.path().join("data");
    std::fs::create_dir_all(&data).unwrap();
    let host = || {
        Arc::new(TestHost {
            data: data.clone(),
            addon: root().join("addon/AzerothCapital"),
            credentials: Mutex::new(None),
            notified: Mutex::new(Vec::new()),
            channels: Vec::new(),
            save_to: None,
        })
    };
    let version = env!("CARGO_PKG_VERSION");
    // A fresh install: nothing to go back to.
    let first = capital_desktop::launch_check(&data).expect("noted");
    assert!(first.previous.is_none() && !first.offer);
    let d = Desktop::open(host()).unwrap();
    d.call("app.started", &json!({})).unwrap();
    assert!(d.state().rollback.is_none());
    drop(d);
    // As if 0.1.0 ran last here: this launch is an update from it.
    let state = data.join("update-state.json");
    let mut st: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(&state).unwrap()).unwrap();
    st["current"] = json!("0.1.0");
    std::fs::write(&state, st.to_string()).unwrap();
    let c = capital_desktop::launch_check(&data).unwrap();
    assert_eq!(c.previous.as_deref(), Some("0.1.0"));
    assert!(capital_desktop::launch_offer(&c).is_none(), "the first launch of the update is not questioned");
    // It crashes twice before its first page: the next launch asks.
    capital_desktop::launch_check(&data).unwrap();
    let c = capital_desktop::launch_check(&data).unwrap();
    let offer = capital_desktop::launch_offer(&c).expect("going back offered");
    assert!(offer.go_back.contains("0.1.0") && offer.message.contains(version), "{offer:?}");
    // Started anyway: once its first page shows, Settings › About offers
    // going back, and the launches are counted afresh.
    let d = Desktop::open(host()).unwrap();
    d.call("app.started", &json!({})).unwrap();
    let plan = d.state().rollback.expect("a way back");
    assert_eq!((plan.previous.as_str(), plan.data.as_str(), plan.kept), ("0.1.0", "unchanged", false));
    assert!(capital_desktop::launch_offer(&capital_desktop::launch_check(&data).unwrap()).is_none());
    // Not from the demo, and not where the app cannot install (this host
    // has no installer).
    assert!(d.call("app.go_back", &json!({})).is_err());
    d.call("app.set_demo", &json!({ "on": true })).unwrap();
    d.call("app.started", &json!({})).unwrap();
    assert!(d.state().rollback.is_none(), "the demo's data is not the one going back sets back");
}

/// A failure in plain words: the player's own import opens the dialog
/// (through the call's error, its technical text apart); the automatic
/// sync never does, it says it in the status line. The addon's data
/// written: Today's notice waits for the game's next save, or for "Got it".
#[test]
fn failures_in_plain_words_and_the_addon_notice() {
    let tmp = tempfile::tempdir().unwrap();
    let forever = game(tmp.path());
    let host = Arc::new(TestHost {
        data: tmp.path().join("data"),
        addon: root().join("addon/AzerothCapital"),
        credentials: Mutex::new(None),
        notified: Mutex::new(Vec::new()),
        channels: Vec::new(),
        save_to: None,
    });
    let d = Desktop::open(host).unwrap();
    let mut s = d.state().settings.unwrap();
    s.language = "en".into();
    d.call("app.save_settings", &json!({ "settings": s })).unwrap();
    // The app's own words come as they are, with nothing behind them.
    let e = d.call("app.import_game", &json!({})).unwrap_err();
    assert_eq!((e.message.as_str(), e.detail.as_deref()), ("Choose the game folder first.", None));

    d.call("app.set_game_folder", &json!({ "path": forever.to_string_lossy() })).unwrap();
    if d.state().addon_status != "current" {
        d.call("app.install_addon", &json!({})).unwrap();
    }
    d.call("app.import_game", &json!({})).unwrap();

    // The plan written for the addon: the notice shows until hidden.
    assert!(d.state().addon_ready_at.is_none());
    d.call("app.export_addon_data", &json!({ "character_id": null })).unwrap();
    assert!(d.state().addon_ready_at.is_some());
    d.call("app.dismiss_addon_ready", &json!({})).unwrap();
    assert!(d.state().addon_ready_at.is_none());
    // Written again: it shows again, and the game's next save takes it away.
    d.call("app.export_addon_data", &json!({ "character_id": null })).unwrap();
    d.check_game();
    assert!(d.state().addon_ready_at.is_some(), "no save since: the game has not read it");
    let sv = forever.join("WTF/Account/ACC/SavedVariables/AzerothCapital.lua");
    std::thread::sleep(Duration::from_millis(1_100));
    std::fs::write(&sv, "AzerothCapitalDB = {").unwrap();
    d.check_game();
    assert!(d.state().addon_ready_at.is_none(), "a save after it: the game has read it");

    // That save cannot be read. The automatic sync says so in the status
    // line, never in the dialog (a save of the last 3 seconds waits; file
    // times count in whole seconds)...
    std::thread::sleep(Duration::from_millis(4_200));
    d.check_game();
    let st = d.state();
    assert!(st.error.is_none(), "{:?}", st.error);
    assert!(st.status.starts_with("Couldn't read the addon's saved data."), "{}", st.status);
    // ...the player's own import answers with it, the technical text behind.
    let e = d.call("app.import_game", &json!({})).unwrap_err();
    assert!(e.message.starts_with("Couldn't read the addon's saved data."), "{}", e.message);
    assert!(e.detail.as_deref().is_some_and(|t| t.contains("parse error")), "{:?}", e.detail);

    // An update with new files asks for a restart of the game, and goes on
    // asking for it at the next one: the game has not started again.
    let toc = forever.join("Interface/AddOns/AzerothCapital/AzerothCapital.toc");
    std::fs::write(&toc, std::fs::read_to_string(&toc).unwrap() + "\nOld.lua\n").unwrap();
    for _ in 0..2 {
        d.call("app.install_addon", &json!({})).unwrap();
        let st = d.state();
        assert!(st.game_restart_needed);
        assert_eq!(st.status, "Addon updated with new files: quit and restart WoW.");
        assert!(st.addon_ready_at.is_none());
    }
    // Until then nothing says that /reload is enough...
    d.call("app.export_addon_data", &json!({ "character_id": null })).unwrap();
    let st = d.state();
    assert!(st.addon_ready_at.is_none());
    assert!(st.status.starts_with("Exported ") && st.status.ends_with(" routes. Quit and restart WoW."), "{}", st.status);
    // ...and the save of a /reload, written by the old addon still in the
    // game's memory, does not take the notice away: the new one's does.
    let ours = st.addon_build.unwrap_or_else(|| "dev".into());
    let save = std::fs::read_to_string(root().join("fixtures/addon_harness_output.lua")).unwrap();
    let from = |build: &str| save.replacen("[\"b\"] = \"dev\"", &format!("[\"b\"] = \"{build}\""), 1);
    std::fs::write(&sv, from("412-0abc123")).unwrap();
    d.call("app.import_game", &json!({})).unwrap();
    assert!(d.state().game_restart_needed, "a report of the addon before");
    std::fs::write(&sv, from(&ours)).unwrap();
    d.call("app.import_game", &json!({})).unwrap();
    assert!(!d.state().game_restart_needed);
    d.call("app.export_addon_data", &json!({ "character_id": null })).unwrap();
    assert!(d.state().addon_ready_at.is_some() && d.state().status.ends_with(" routes. /reload in game."));
}

/// Any setting saved leaves the next download where it is, unless the
/// interval chosen asks for a sooner one; a new language leaves no status
/// line behind in the old one.
#[test]
fn a_setting_saved_does_not_put_the_download_off() {
    let tmp = tempfile::tempdir().unwrap();
    let d = Desktop::open(Arc::new(TestHost {
        data: tmp.path().join("data"),
        addon: root().join("addon/AzerothCapital"),
        credentials: Mutex::new(None),
        notified: Mutex::new(Vec::new()),
        channels: Vec::new(),
        save_to: None,
    }))
    .unwrap();
    let save = |change: &dyn Fn(&mut serde_json::Value)| {
        let mut s = serde_json::to_value(d.state().settings.unwrap()).unwrap();
        change(&mut s);
        d.call("app.save_settings", &json!({ "settings": s })).unwrap();
        d.state()
    };
    let at = save(&|s| s["language"] = json!("en")).next_refresh_at.unwrap();
    std::thread::sleep(Duration::from_millis(2_100));
    assert_eq!(save(&|s| s["planner_reserve"] = json!(0.3)).next_refresh_at, Some(at), "another setting");
    assert_eq!(save(&|s| s["refresh_interval_minutes"] = json!(720)).next_refresh_at, Some(at), "never later");
    let sooner = save(&|s| s["refresh_interval_minutes"] = json!(15)).next_refresh_at.unwrap();
    assert!(sooner < at - 30 * 60, "sooner when asked: {sooner} {at}");
    // A folder that is not the game's: what to do next, in the status line's
    // language too.
    let e = d.call("app.set_game_folder", &json!({ "path": tmp.path().to_string_lossy() })).unwrap_err();
    assert!(e.message.contains("open it once"), "{}", e.message);
    d.call("app.set_demo", &json!({ "on": true })).unwrap();
    d.call("app.refresh", &json!({ "force": true })).unwrap();
    assert_eq!(d.state().status, "Demo mode: fictional data, no downloads.");
    assert_eq!(save(&|s| s["risk_profile"] = json!("balanced")).status, "Demo mode: fictional data, no downloads.");
    assert_eq!(save(&|s| s["language"] = json!("it")).status, "");
}

/// A game installed and never opened has no Interface nor WTF yet: its
/// folder is taken all the same, and the addon goes in.
#[test]
fn a_game_never_opened_is_connected() {
    let tmp = tempfile::tempdir().unwrap();
    let wow = tmp.path().join("World of Warcraft");
    std::fs::create_dir_all(wow.join("_forever_").join("Data")).unwrap();
    std::fs::write(wow.join("_forever_").join("WowForever.exe"), "x").unwrap();
    let d = Desktop::open(Arc::new(TestHost {
        data: tmp.path().join("data"),
        addon: root().join("addon/AzerothCapital"),
        credentials: Mutex::new(None),
        notified: Mutex::new(Vec::new()),
        channels: Vec::new(),
        save_to: None,
    }))
    .unwrap();
    d.call("app.set_game_folder", &json!({ "path": wow.to_string_lossy() })).unwrap();
    assert!(d.state().wow_folder.is_some_and(|p| p.ends_with("_forever_")));
    if d.state().addon_status != "current" {
        d.call("app.install_addon", &json!({})).unwrap();
    }
    assert_eq!(d.state().addon_status, "current");
}

/// The automatic sync after the computer's clock was ahead (the last sync
/// is still to come), and after a copy older than the game's save is put
/// back: the save on disk is read.
#[test]
fn a_save_is_read_after_a_wrong_clock_and_after_a_copy_put_back() {
    let tmp = tempfile::tempdir().unwrap();
    let forever = game(tmp.path());
    let data = tmp.path().join("data");
    let host = Arc::new(TestHost { data: data.clone(), addon: root().join("addon/AzerothCapital"), credentials: Mutex::new(None), notified: Mutex::new(Vec::new()), channels: Vec::new(), save_to: None });
    let now = std::time::SystemTime::now();
    let secs = |t: std::time::SystemTime| t.duration_since(std::time::UNIX_EPOCH).unwrap().as_secs() as i64;
    let sv = forever.join("WTF/Account/ACC/SavedVariables/AzerothCapital.lua");
    let saved = now - Duration::from_secs(60);
    std::fs::File::options().write(true).open(&sv).unwrap().set_modified(saved).unwrap();
    // Another account's save, written while the clock was ahead: it does
    // not hide the one just made.
    let other = forever.join("WTF/Account/OTHER/SavedVariables/AzerothCapital.lua");
    std::fs::create_dir_all(other.parent().unwrap()).unwrap();
    std::fs::copy(&sv, &other).unwrap();
    std::fs::File::options().write(true).open(&other).unwrap().set_modified(now + Duration::from_secs(3 * 86_400)).unwrap();
    std::fs::create_dir_all(&data).unwrap();
    std::fs::write(data.join("desktop.json"), json!({ "auto_sync": true, "last_game_sync": secs(now) + 3 * 86_400, "game_restart_needed": false }).to_string()).unwrap();

    let d = Desktop::open(host).unwrap();
    let characters = |d: &Arc<Desktop>| d.call("characters", &json!({})).unwrap().as_array().unwrap().len();
    let copy = d.call("backup_now", &json!({})).unwrap()["name"].as_str().unwrap().to_string();
    d.call("app.set_game_folder", &json!({ "path": forever.to_string_lossy() })).unwrap();
    assert!(characters(&d) > 0, "the save is read");
    assert_eq!(d.state().last_game_sync, Some(secs(saved)));

    d.call("app.restore_backup", &json!({ "name": copy })).unwrap();
    assert_eq!(characters(&d), 0);
    // (The folder is a setting: the copy is from before it was chosen.)
    d.call("app.set_game_folder", &json!({ "path": forever.to_string_lossy() })).unwrap();
    assert!(characters(&d) > 0, "the save on disk is read again");
}

/// An update of the addon that cannot be written says so, and the state
/// keeps the addon as the old one it is.
#[test]
fn an_addon_that_cannot_be_updated_says_so() {
    let tmp = tempfile::tempdir().unwrap();
    let forever = game(tmp.path());
    let host = Arc::new(TestHost { data: tmp.path().join("data"), addon: root().join("addon/AzerothCapital"), credentials: Mutex::new(None), notified: Mutex::new(Vec::new()), channels: Vec::new(), save_to: None });
    let d = Desktop::open(host).unwrap();
    let mut s = d.state().settings.unwrap();
    s.language = "en".into();
    d.call("app.save_settings", &json!({ "settings": s })).unwrap();
    d.call("app.set_auto_sync", &json!({ "on": false })).unwrap();
    d.call("app.set_game_folder", &json!({ "path": forever.to_string_lossy() })).unwrap();
    d.call("app.install_addon", &json!({})).unwrap();
    let addons = forever.join("Interface/AddOns");
    let core = addons.join("AzerothCapital/Core.lua");
    std::fs::write(&core, "-- an older one").unwrap();
    // A file where the old addon goes while the new one takes its place.
    let held = addons.join(".AzerothCapital.old");
    std::fs::write(&held, "x").unwrap();
    d.call("app.set_game_folder", &json!({ "path": forever.to_string_lossy() })).unwrap();
    let st = d.state();
    assert_eq!((st.addon_status.as_str(), st.status.as_str()), ("outdated", "Installing the addon did not work. Try again in a moment."));
    assert!(st.error.is_none() && st.addon_ready_at.is_none());
    // Not at every look at the game: a little later.
    std::fs::remove_file(&held).unwrap();
    d.check_game();
    assert_eq!(d.state().addon_status, "outdated");
    assert_eq!(std::fs::read_to_string(&core).unwrap(), "-- an older one");
}

/// Today's goal card (desktop/src/pages/ZeroGoal.tsx) through the calls
/// the window makes, as JSON: the presets with the character they are for,
/// the goal set from them, its odds, rungs and steps in the fields the card
/// reads, the steps alone, the goal cleared.
#[test]
fn the_goal_cards_calls_answer_as_the_window_reads_them() {
    let tmp = tempfile::tempdir().unwrap();
    let host = Arc::new(TestHost {
        data: tmp.path().join("data"),
        addon: root().join("addon/AzerothCapital"),
        credentials: Mutex::new(None),
        notified: Mutex::new(Vec::new()),
        channels: Vec::new(),
        save_to: None,
    });
    let d = Desktop::open(host).unwrap();
    d.call("app.set_demo", &json!({ "on": true })).unwrap();
    let market = json!(d.state().market);
    // Without a goal: nothing, and the presets the invitation offers.
    assert_eq!(d.call("zero_goal", &json!({ "market": market, "character_id": null })).unwrap(), json!(null));
    let p = d.call("goal_presets", &json!({ "market": market, "character_id": null })).unwrap();
    let who = p["character_id"].as_str().expect("the character the goal is for").to_string();
    assert!(p["character"].is_string() && p["gold"].is_i64());
    // The demo's character has more than 100 gold: only what is above it.
    assert_eq!(p["targets"], json!([2_500_000, 5_000_000, 10_000_000]));
    assert!(p["gold"].as_i64().unwrap() < 2_500_000);
    assert_eq!(p["deadlines"], json!([7, 14, 30]));
    let chips: Vec<&str> = p["chips"].as_array().unwrap().iter().map(|c| c["chip"].as_str().unwrap()).collect();
    assert_eq!(chips, vec!["short", "usual", "long"]);
    assert!(p["chips"].as_array().unwrap().iter().all(|c| c["minutes"].is_f64() && c["measured"].is_boolean()));
    // A goal only from the presets.
    assert!(d.call("set_zero_goal", &json!({ "character_id": who, "target": 2_500_000, "days": 10, "chip": "usual" })).is_err());
    d.call("set_zero_goal", &json!({ "character_id": who, "target": 2_500_000, "days": 14, "chip": "usual" })).unwrap();
    // The card's fields.
    let g = d.call("zero_goal", &json!({ "market": market, "character_id": null })).unwrap();
    assert_eq!((g["character_id"].as_str(), g["target"].as_i64(), g["days"].as_u64(), g["chip"].as_str()), (Some(who.as_str()), Some(2_500_000), Some(14), Some("usual")));
    for key in ["gold", "level", "deadline", "minutes", "stages", "steps", "levers", "checkpoints", "notes", "realisation", "best_lever"] {
        assert!(g.get(key).is_some(), "{key}");
    }
    let o = &g["odds"];
    assert!(o["headline"].as_str().is_some_and(|h| h.starts_with("250")), "{o}");
    assert!(o["by_day"].is_array() && o["paths"].is_u64() && o["sentence"].is_string() && o["percent"].is_string());
    let stage = &g["stages"][0];
    for key in ["rung", "name", "day", "date", "what", "location", "source", "minutes", "gold_day", "per_hour"] {
        assert!(stage.get(key).is_some(), "stage {key}: {stage}");
    }
    let steps = g["steps"].as_array().unwrap();
    assert!(!steps.is_empty() && steps.len() <= 3 && steps.iter().all(|s| s["text"].as_str().is_some_and(|t| !t.is_empty())));
    assert!(g["realisation"]["text"].as_str().is_some_and(|t| !t.is_empty()));
    // The steps alone: the same three as the goal's.
    let alone = d.call("zero_goal_steps", &json!({ "market": market, "character_id": null, "n": 3 })).unwrap();
    assert_eq!(&alone, &g["steps"]);
    // Cleared: nothing again.
    d.call("clear_zero_goal", &json!({ "character_id": who })).unwrap();
    assert_eq!(d.call("zero_goal", &json!({ "market": market, "character_id": null })).unwrap(), json!(null));
    assert_eq!(d.call("zero_goal_steps", &json!({ "market": market, "character_id": null, "n": 3 })).unwrap(), json!([]));
}

/// A goal from nothing set or removed in the window reaches the game at its
/// next /reload: the addon's data is written again at once (the game reads
/// it only at a login or /reload), with the character's goal or when it was
/// removed.
#[test]
fn a_goal_set_in_the_window_is_written_for_the_addon() {
    let tmp = tempfile::tempdir().unwrap();
    let forever = game(tmp.path());
    let host = Arc::new(TestHost {
        data: tmp.path().join("data"),
        addon: root().join("addon/AzerothCapital"),
        credentials: Mutex::new(None),
        notified: Mutex::new(Vec::new()),
        channels: Vec::new(),
        save_to: None,
    });
    let d = Desktop::open(host).unwrap();
    d.call("app.set_game_folder", &json!({ "path": forever.to_string_lossy() })).unwrap();
    if d.state().addon_status != "current" {
        d.call("app.install_addon", &json!({})).unwrap();
    }
    d.call("app.import_game", &json!({})).unwrap();
    // Prices for the market (without them the addon's data has no
    // character's lists).
    d.engine().seed_demo().unwrap();
    let data = forever.join("Interface/AddOns/AzerothCapital/Data/AppData.lua");
    let _ = std::fs::remove_file(&data);
    let market = json!(d.state().market);
    let p = d.call("goal_presets", &json!({ "market": market, "character_id": null })).unwrap();
    let who = p["character_id"].as_str().expect("the character the goal is for").to_string();
    // The card's call answers without waiting for the file: it is written
    // apart, and comes soon after.
    let written = |what: &str, wanted: &dyn Fn(&str) -> bool| {
        let end = std::time::Instant::now() + std::time::Duration::from_secs(180);
        while !std::fs::read_to_string(&data).is_ok_and(|t| wanted(&t)) {
            assert!(std::time::Instant::now() < end, "{what}");
            std::thread::sleep(std::time::Duration::from_millis(50));
        }
    };
    d.call("set_zero_goal", &json!({ "character_id": who, "target": 1_000_000, "days": 7, "chip": "usual" })).unwrap();
    assert!(!data.exists(), "the card waited for the addon's data");
    written("the goal for Goal.lua", &|t| t.contains("\t\t\tgoal = { t = 1000000, d = 7, chip = \"usual\", at = "));
    d.call("clear_zero_goal", &json!({ "character_id": who })).unwrap();
    written("when it was removed", &|t| t.contains("\t\t\tgoal = { off = ") && !t.contains("goal = { t = "));
    // Set and removed at once: what was asked last is what the game reads.
    d.call("set_zero_goal", &json!({ "character_id": who, "target": 1_000_000, "days": 7, "chip": "usual" })).unwrap();
    d.call("set_zero_goal", &json!({ "character_id": who, "target": 2_500_000, "days": 14, "chip": "usual" })).unwrap();
    written("the last goal", &|t| t.contains("\t\t\tgoal = { t = 2500000, d = 14, "));
    d.call("app.export_addon_data", &json!({ "character_id": null })).unwrap();
    written("still the last goal", &|t| t.contains("\t\t\tgoal = { t = 2500000, d = 14, "));
    // An item never to be offered: the game knows it at its next /reload,
    // and again when it is allowed. Many clicks in a row: the last one.
    d.call("set_item_excluded", &json!({ "item_id": 2447, "excluded": true })).unwrap();
    written("the item left out", &|t| t.contains("\texcluded = {") && t.contains("2447"));
    for excluded in [false, true, false, true, false] {
        d.call("set_item_excluded", &json!({ "item_id": 2447, "excluded": excluded })).unwrap();
    }
    written("the item allowed again", &|t| !t.contains("\texcluded = {"));
    d.call("app.export_addon_data", &json!({ "character_id": null })).unwrap();
    // The demo writes nothing to the game.
    d.call("app.set_demo", &json!({ "on": true })).unwrap();
    std::fs::remove_file(&data).unwrap();
    let p = d.call("goal_presets", &json!({ "market": json!(d.state().market), "character_id": null })).unwrap();
    d.call("set_zero_goal", &json!({ "character_id": p["character_id"], "target": 1_000_000, "days": 7, "chip": "usual" })).unwrap();
    assert!(!data.exists(), "nothing written in the demo");
}

/// The game on an external disk: unplugged, the folder is said to be away
/// (never the addon to be missing) and not forgotten; plugged back, it is
/// found again by itself.
#[test]
fn the_games_folder_that_goes_away_is_found_when_it_comes_back() {
    let tmp = tempfile::tempdir().unwrap();
    let forever = game(tmp.path());
    let path = forever.to_string_lossy().into_owned();
    let make = || Arc::new(TestHost { data: tmp.path().join("data"), addon: root().join("addon/AzerothCapital"), credentials: Mutex::new(None), notified: Mutex::new(Vec::new()), channels: Vec::new(), save_to: None });
    let d = Desktop::open(make()).unwrap();
    d.call("app.set_game_folder", &json!({ "path": path })).unwrap();
    if d.state().addon_status != "current" {
        d.call("app.install_addon", &json!({})).unwrap();
    }
    let unplugged = tmp.path().join("unplugged");
    std::fs::rename(forever.parent().unwrap(), &unplugged).unwrap();
    d.check_game();
    let s = d.state();
    assert_eq!((s.wow_folder, s.folder_away.as_deref()), (None, Some(path.as_str())));
    let version = s.version;
    let e = d.call("app.import_game", &json!({})).unwrap_err();
    assert!(e.message.contains("cartella del gioco non si trova") || e.message.contains("game's folder is not there"), "{}", e.message);
    // Still away: nothing new to say, the folder still remembered.
    d.check_game();
    assert_eq!(d.state().folder_away.as_deref(), Some(path.as_str()));
    assert_eq!(d.state().version, version, "the window is not told again");
    // The app opened with the disk unplugged says the same.
    drop(d);
    let d = Desktop::open(make()).unwrap();
    assert_eq!(d.state().folder_away.as_deref(), Some(path.as_str()));
    std::fs::rename(&unplugged, forever.parent().unwrap()).unwrap();
    d.check_game();
    let s = d.state();
    assert_eq!((s.wow_folder.as_deref(), s.folder_away), (Some(path.as_str()), None));
    assert_eq!(s.addon_status, "current", "the addon in it is looked at again");
    d.call("app.import_game", &json!({})).unwrap();
}
