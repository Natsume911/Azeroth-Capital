//! The Windows installer's settings, read as text (it is built and run on
//! Windows only: scripts/check-installer-windows.ps1): the uninstaller
//! deletes the player's data only when asked to, and never in an update.

use std::path::Path;

fn shell(file: &str) -> String {
    std::fs::read_to_string(Path::new(env!("CARGO_MANIFEST_DIR")).join("../../desktop/src-tauri").join(file)).unwrap()
}

#[test]
fn the_uninstaller_deletes_the_data_only_when_asked() {
    let config: serde_json::Value = serde_json::from_str(&shell("tauri.conf.json")).unwrap();
    let nsis = &config["bundle"]["windows"]["nsis"];
    assert_eq!(nsis["installerHooks"], "installer-hooks.nsh");

    let hooks = shell("installer-hooks.nsh");
    let lines: Vec<&str> = hooks.lines().map(str::trim).filter(|l| !l.is_empty() && !l.starts_with(';')).collect();
    // One hook, all of it under the three conditions.
    assert_eq!(
        (&lines[..4], &lines[lines.len() - 2..]),
        (
            &["!macro NSIS_HOOK_POSTUNINSTALL", "${If} $DeleteAppDataCheckboxState = 1", "${AndIf} $UpdateMode <> 1", "${AndIf} $APPDATA != \"\""][..],
            &["${EndIf}", "!macroend"][..]
        )
    );
    let inside = &lines[4..lines.len() - 2];
    assert!(!inside.iter().any(|l| l.contains("If}") || l.contains("Else") || l.starts_with('!')), "{inside:?}");

    // What it deletes is what the shell writes: the data folder and the
    // two saved secrets (named `user.service` by the keyring crate).
    let main = shell("src/main.rs");
    assert!(main.contains("data_dir()?.join(\"AzerothCapital\")") && main.contains("const SERVICE: &str = \"Azeroth Capital\";"));
    let mut deleted = vec!["SetShellVarContext current".to_string(), "RmDir /r \"$APPDATA\\AzerothCapital\"".to_string()];
    for user in ["battlenet", "channels"] {
        assert!(main.contains(&format!("set_secret(\"{user}\"")), "{user}");
        deleted.push(format!("System::Call 'advapi32::CredDeleteW(w \"{user}.Azeroth Capital\", i 1, i 0)'"));
    }
    assert_eq!(main.matches("set_secret(\"").count(), 2, "a secret the uninstaller does not know");
    assert_eq!(inside, deleted);
}

/// The installer speaks every language the app does.
#[test]
fn the_installer_speaks_the_apps_languages() {
    let config: serde_json::Value = serde_json::from_str(&shell("tauri.conf.json")).unwrap();
    assert_eq!(config["bundle"]["windows"]["nsis"]["languages"], serde_json::json!(["English", "Italian", "German", "French", "Spanish"]));
}
