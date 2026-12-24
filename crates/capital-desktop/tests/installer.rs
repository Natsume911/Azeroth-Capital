//! The Windows installer's settings, read as text (it is built and run on
//! Windows only: scripts/check-installer-windows.ps1): the uninstaller
//! deletes the player's data only when asked to, and never in an update.
//! And the guides, which name that installer.

use std::path::Path;

// (A checkout on Windows ends its lines with \r\n.)
fn shell(file: &str) -> String {
    std::fs::read_to_string(Path::new(env!("CARGO_MANIFEST_DIR")).join("../../desktop/src-tauri").join(file)).unwrap().replace("\r\n", "\n")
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

/// Who follows the guides on Windows installs the app, and meets the
/// companion only after it.
#[test]
fn the_guides_name_the_apps_installer() {
    let main = shell("src/main.rs");
    let installer = main.split("const INSTALLER: &str = \"").nth(1).and_then(|s| s.split('"').next()).unwrap();
    for guide in ["../../docs/GETTING-STARTED.md", "../../README.md"] {
        let text = shell(guide);
        let windows = text.split("\n## Windows\n").nth(1).and_then(|s| s.split("\n## ").next()).unwrap_or_else(|| panic!("{guide}: no Windows section"));
        let app = windows.find(installer).unwrap_or_else(|| panic!("{guide}: {installer} not named"));
        let companion = windows.find("AzerothCapital-Windows.zip").unwrap_or(usize::MAX);
        assert!(app < companion, "{guide}: the companion comes first");
    }
}

/// The installer speaks every language the app does.
#[test]
fn the_installer_speaks_the_apps_languages() {
    let config: serde_json::Value = serde_json::from_str(&shell("tauri.conf.json")).unwrap();
    assert_eq!(config["bundle"]["windows"]["nsis"]["languages"], serde_json::json!(["English", "Italian", "German", "French", "Spanish"]));
}
