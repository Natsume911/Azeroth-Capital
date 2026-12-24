//! What the shell around the window (`desktop/src-tauri`) shows and starts
//! by itself: the words of the icon in the notification area and of its
//! notices, in the app's language, and the app's installer.

use std::path::Path;

use crate::app::{now, Desktop};

/// The icon's menu and the text shown on hover.
#[derive(Clone, Debug, PartialEq)]
pub struct TrayWords {
    pub open: String,
    pub refresh: String,
    pub quit: String,
    /// The app's name, how old the prices are, and whether /reload loads
    /// new data in game.
    pub tooltip: String,
}

/// A notice of the system: its title and its text.
#[derive(Clone, Debug, PartialEq)]
pub struct Notice {
    pub title: String,
    pub body: String,
}

/// Windows shows this much of an icon's text (UTF-16 units, less the end).
const TOOLTIP_MAX: usize = 127;

impl Desktop {
    pub fn tray_words(&self) -> TrayWords {
        let st = self.state();
        let mut lines = vec!["Azeroth Capital".to_string()];
        if !st.demo {
            lines.extend(self.prices_at().map(|at| self.prices_age(now() - at)));
            if st.addon_ready_at.is_some() {
                lines.push(self.t("Dati nuovi per l'addon: /reload in gioco", "New data for the addon: /reload in game"));
            }
        }
        TrayWords {
            open: self.t("Apri Azeroth Capital", "Open Azeroth Capital"),
            refresh: self.t("Aggiorna i prezzi", "Refresh prices"),
            quit: self.t("Esci", "Quit"),
            tooltip: up_to(&lines.join("\n"), TOOLTIP_MAX),
        }
    }

    fn prices_age(&self, seconds: i64) -> String {
        let minutes = (seconds / 60).max(1);
        match minutes {
            0..=59 => self.tf("Prezzi di {n} min fa", "Prices from {n} min ago", &[("n", &minutes)]),
            60..=2879 => self.tf("Prezzi di {n} h fa", "Prices from {n} h ago", &[("n", &(minutes / 60))]),
            _ => self.tf("Prezzi di {n} giorni fa", "Prices from {n} days ago", &[("n", &(minutes / 1_440))]),
        }
    }

    /// The window closed for the first time: the app goes on in the
    /// notification area.
    pub fn keeps_running(&self) -> Notice {
        Notice {
            title: self.t("Azeroth Capital resta attivo", "Azeroth Capital keeps running"),
            body: self.t(
                "È nell'area di notifica e tiene aggiornati prezzi e addon. Per uscire: clic destro sull'icona, Esci.",
                "It is in the notification area, keeping prices and the addon up to date. To quit: right-click the icon, Quit.",
            ),
        }
    }

    /// The companion was there and has been stopped.
    pub fn companion_retired(&self) -> Notice {
        Notice {
            title: self.t("Il companion non serve più", "The companion is no longer needed"),
            body: self.t(
                "L'app fa lo stesso lavoro: il companion è stato fermato e non partirà più con Windows. I tuoi dati restano.",
                "The app does the same work: the companion was stopped and will no longer start with Windows. Your data stays.",
            ),
        }
    }
}

/// `text` cut to `max` UTF-16 units.
fn up_to(text: &str, max: usize) -> String {
    let mut units = 0;
    text.chars()
        .take_while(|c| {
            units += c.len_utf16();
            units <= max
        })
        .collect()
}

/// How the installer (Tauri's) is started over the app it replaces: only
/// its progress bar (`/P`), the app opened again at the end (`/R`), and as
/// an update (`/UPDATE`): without it the version installed is uninstalled
/// first, and "Start with Windows" and the shortcuts go with it.
const INSTALLER_ARGUMENTS: [&str; 3] = ["/P", "/R", "/UPDATE"];

/// Starts an installer of the app, newer or older than this version; the
/// caller then closes the app.
pub fn start_installer(path: &Path) -> Result<(), String> {
    std::process::Command::new(path).args(INSTALLER_ARGUMENTS).spawn().map(|_| ()).map_err(|e| e.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_text_is_cut_between_letters() {
        assert_eq!(up_to("abc", 3), "abc");
        assert_eq!(up_to("abcd", 3), "abc");
        // (A letter of two units is never halved.)
        assert_eq!(up_to("ab😀", 3), "ab");
    }

    /// The installer is started as an update, whoever asks for it.
    #[cfg(unix)]
    #[test]
    fn the_installer_is_started_as_an_update() {
        use std::os::unix::fs::PermissionsExt;
        let tmp = tempfile::tempdir().unwrap();
        let (setup, out) = (tmp.path().join("setup.sh"), tmp.path().join("arguments"));
        std::fs::write(&setup, format!("#!/bin/sh\necho \"$@\" > '{0}.part' && mv '{0}.part' '{0}'\n", out.display())).unwrap();
        std::fs::set_permissions(&setup, std::fs::Permissions::from_mode(0o755)).unwrap();
        start_installer(&setup).unwrap();
        let started = std::time::Instant::now();
        while !out.exists() && started.elapsed().as_secs() < 30 {
            std::thread::sleep(std::time::Duration::from_millis(20));
        }
        assert_eq!(std::fs::read_to_string(&out).unwrap().trim(), "/P /R /UPDATE");
        assert!(start_installer(&tmp.path().join("missing.exe")).is_err());
    }
}
