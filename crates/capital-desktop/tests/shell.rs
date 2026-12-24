//! The words of the icon in the notification area: the language chosen in
//! Settings, `auto` being the system's, and what the hover text says.

use std::path::{Path, PathBuf};
use std::sync::Arc;

use capital_desktop::engine::BattleNetCredentials;
use capital_desktop::{Desktop, Host};
use serde_json::json;

struct Quiet(PathBuf);

impl Host for Quiet {
    fn data_dir(&self) -> PathBuf {
        self.0.join("data")
    }
    fn bundled_addon(&self) -> Option<PathBuf> {
        Some(Path::new(env!("CARGO_MANIFEST_DIR")).join("../../addon/AzerothCapital"))
    }
    fn credentials(&self) -> Option<BattleNetCredentials> {
        None
    }
    fn save_credentials(&self, _c: &BattleNetCredentials) -> Result<(), String> {
        Ok(())
    }
    fn delete_credentials(&self) {}
    fn channels(&self) -> Vec<String> {
        Vec::new()
    }
    fn save_channels(&self, _urls: &[String]) -> Result<(), String> {
        Ok(())
    }
    fn notify(&self, _title: &str, _body: &str) {}
    fn open_url(&self, _url: &str) -> Result<(), String> {
        Ok(())
    }
}

#[test]
fn the_icon_speaks_the_apps_language_and_says_how_old_the_prices_are() {
    // An Italian computer.
    capital_desktop::engine::set_system_language("it".into());
    let tmp = tempfile::tempdir().unwrap();
    let d = Desktop::open(Arc::new(Quiet(tmp.path().to_path_buf()))).unwrap();
    let speak = |code: &str| {
        let mut s = d.state().settings.unwrap();
        s.language = code.into();
        d.call("app.save_settings", &json!({ "settings": s })).unwrap();
        d.tray_words()
    };
    let it = speak("auto");
    assert_eq!((it.open.as_str(), it.quit.as_str(), it.tooltip.as_str()), ("Apri Azeroth Capital", "Esci", "Azeroth Capital"));
    assert_eq!(d.keeps_running().title, "Azeroth Capital resta attivo");
    let en = speak("en");
    assert_eq!((en.open.as_str(), en.quit.as_str()), ("Open Azeroth Capital", "Quit"));

    // Prices, and the addon's data written: both on hover, in no language
    // more than Windows shows.
    let forever = tmp.path().join("World of Warcraft/_forever_");
    std::fs::create_dir_all(forever.join("Interface/AddOns")).unwrap();
    d.engine().seed_demo().unwrap();
    d.reload();
    d.call("app.set_game_folder", &json!({ "path": forever.to_string_lossy() })).unwrap();
    d.call("app.install_addon", &json!({})).unwrap();
    d.call("app.export_addon_data", &json!({ "character_id": null })).unwrap();
    let text = d.tray_words().tooltip;
    let lines: Vec<&str> = text.lines().collect();
    assert_eq!((lines.len(), lines[0], lines[2]), (3, "Azeroth Capital", "New data for the addon: /reload in game"), "{text}");
    assert!(lines[1].starts_with("Prices from ") && lines[1].ends_with(" ago"), "{text}");
    for code in ["it", "de", "fr", "es"] {
        let w = speak(code);
        assert!(w.tooltip.lines().count() == 3 && w.tooltip.encode_utf16().count() < 127, "{code}: {}", w.tooltip);
    }
    d.call("app.dismiss_addon_ready", &json!({})).unwrap();
    assert_eq!(d.tray_words().tooltip.lines().count(), 2);
}
