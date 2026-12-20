//! Failures in plain words ([`crate::plain_error`]): what happened and what
//! to do, in the player's language, for the common ones (no connection, a
//! service too slow to answer, the game folder gone or closed to the app, a
//! save that cannot be read, a full disk); the technical text stays apart,
//! for the dialog's Details and bug reports. Both apps say their failures
//! through it: the Windows app in its app layer, the Mac app in its model.

use capital_engine::i18n::text;

use crate::PlainErrorInfo;

/// `kind`: the error's (`invalid`, `authentication`, `network`, `storage`;
/// empty when it is not the engine's). `raw`: its text. `doing`: what was
/// being done (`refresh`, `import`, `export`, `install`, `settings`,
/// `update`, `battlenet`, or empty).
pub(crate) fn plain(kind: &str, raw: &str, doing: &str, lang: &str) -> PlainErrorInfo {
    let raw = raw.trim();
    let low = raw.to_lowercase();
    let has = |needles: &[&str]| needles.iter().any(|n| low.contains(n));
    let explained = |message: String| PlainErrorInfo { message, detail: (!raw.is_empty()).then(|| raw.to_string()) };

    if kind == "authentication" {
        return explained(text(
            lang,
            "Battle.net non ha accettato le tue chiavi API. Controlla ID e segreto in Impostazioni › Battle.net.",
            "Battle.net did not accept your API keys. Check the client ID and secret in Settings › Battle.net.",
        ));
    }
    // A full disk, in the words of each system and of the database.
    if has(&["no space left", "(os error 28)", "disk is full", "not enough space", "(os error 112)", "(os error 39)"]) {
        return explained(text(lang, "Il disco è pieno. Libera un po' di spazio, poi riprova.", "The disk is full. Free up some space, then try again."));
    }
    // The addon's save: not written yet, or not readable.
    if has(&["no azerothcapital.lua found"]) {
        return explained(text(
            lang,
            "Il gioco non ha ancora salvato i dati dell'addon. Entra con l'addon attivo e scrivi /reload: l'app li legge da sola.",
            "The game has not saved the addon's data yet. Log in with the addon enabled and type /reload: the app reads it by itself.",
        ));
    }
    if has(&["savedvariables parse error", "is this the azerothcapital.lua savedvariables file"]) || (doing == "import" && has(&["is not a table"])) {
        return explained(text(
            lang,
            "I dati salvati dall'addon non si leggono. In gioco scrivi /reload per salvarli di nuovo: l'app li legge da sola.",
            "Couldn't read the addon's saved data. In game, type /reload to save it again: the app reads it by itself.",
        ));
    }
    // A folder that is gone, or that the app may not use (Windows, macOS
    // with its sandbox, Linux; the database opened read-only).
    let missing = has(&["no such file", "(os error 2)", "(os error 3)", "cannot find the path", "cannot find the file", "is not a plain folder", "addon is not installed in"]);
    let denied = has(&["permission denied", "(os error 13)", "access is denied", "(os error 5)", "operation not permitted", "(os error 1)", "read-only file system", "(os error 30)", "readonly database"]);
    if matches!(doing, "import" | "export" | "install") && (missing || denied) {
        return explained(text(lang, "Impossibile aprire la cartella del gioco. Sceglila di nuovo in Impostazioni › Gioco e addon.", "Couldn't open the game folder. Choose it again in Settings › Game & addon."));
    }
    // The engine's own files (the data, a download): a folder closed to the
    // app. (A refusal the app layer words itself, the system's credential
    // store or a program, is no folder's: it stays in its own words.)
    if denied && kind == "storage" {
        return explained(text(lang, "L'app non ha il permesso di usare quella cartella. Controllane i permessi, poi riprova.", "The app is not allowed to use that folder. Check its permissions, then try again."));
    }
    if kind == "storage" && has(&["malformed", "not a database"]) {
        return explained(text(lang, "Impossibile leggere i tuoi dati salvati. Rimetti una copia in Impostazioni › Dati.", "Couldn't read your saved data. Put back a copy in Settings › Data."));
    }
    // The connection: down, too slow, or a service that did not answer.
    if kind == "network" || low.starts_with("network error") {
        if has(&["timed out", "timeout", "(os error 110)", "(os error 10060)"]) {
            return explained(if doing == "refresh" {
                text(lang, "Il servizio dei prezzi ci mette troppo a rispondere. L'app riprova da sola.", "The price service is taking too long to answer. The app tries again by itself.")
            } else {
                text(lang, "La connessione ci ha messo troppo. Controlla la connessione e riprova.", "The connection took too long. Check your connection and try again.")
            });
        }
        if doing == "refresh" {
            return explained(text(
                lang,
                "Impossibile raggiungere il servizio dei prezzi. Controlla la connessione; l'app riprova da sola.",
                "Couldn't reach the price service. Check your connection; the app tries again by itself.",
            ));
        }
        // A service that answered, with a refusal or something unreadable:
        // the connection is fine.
        if !has(&["answered http", "unexpected response"]) {
            return explained(match doing {
                "battlenet" => text(lang, "Impossibile raggiungere Battle.net. Controlla la connessione e riprova.", "Couldn't reach Battle.net. Check your connection and try again."),
                "update" => text(lang, "Impossibile raggiungere il server degli aggiornamenti. Controlla la connessione e riprova.", "Couldn't reach the update server. Check your connection and try again."),
                _ => text(lang, "Impossibile connettersi. Controlla la connessione e riprova.", "Couldn't connect. Check your connection and try again."),
            });
        }
    }
    // The app's own words (a choice refused, a step missing): as they are.
    if (kind == "invalid" || kind.is_empty()) && !raw.is_empty() {
        return PlainErrorInfo { message: raw.to_string(), detail: None };
    }
    explained(match doing {
        "refresh" => text(lang, "L'aggiornamento dei prezzi non è riuscito. L'app riprova da sola.", "Refreshing the prices did not work. The app tries again by itself."),
        "import" => text(lang, "La lettura dei dati del gioco non è riuscita. Riprova tra poco.", "Reading the game's data did not work. Try again in a moment."),
        "export" => text(lang, "La scrittura del piano per l'addon non è riuscita. Riprova tra poco.", "Writing the plan for the addon did not work. Try again in a moment."),
        "install" => text(lang, "L'installazione dell'addon non è riuscita. Riprova tra poco.", "Installing the addon did not work. Try again in a moment."),
        "settings" => text(lang, "Il salvataggio delle impostazioni non è riuscito. Riprova tra poco.", "Saving the settings did not work. Try again in a moment."),
        "update" => text(lang, "L'aggiornamento dell'app non è riuscito. Riprova tra poco.", "Updating the app did not work. Try again in a moment."),
        "battlenet" => text(lang, "Lo scambio con Battle.net non è riuscito. Riprova tra poco.", "Talking to Battle.net did not work. Try again in a moment."),
        _ => text(lang, "Non ha funzionato. Riprova tra poco.", "That did not work. Try again in a moment."),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn en(kind: &str, raw: &str, doing: &str) -> PlainErrorInfo {
        plain(kind, raw, doing, "en")
    }

    #[test]
    fn no_connection_says_what_to_do_and_keeps_the_technical_text() {
        let raw = "network error: io: Connection refused (os error 111)";
        let e = en("network", raw, "refresh");
        assert_eq!(e.message, "Couldn't reach the price service. Check your connection; the app tries again by itself.");
        assert_eq!(e.detail.as_deref(), Some(raw));
        // Windows' words, a name that does not resolve, a service down.
        for raw in ["network error: io: No connection could be made because the target machine actively refused it. (os error 10061)", "network error: host not found", "Umbral Market answered HTTP 503 for the market"] {
            assert!(en("network", raw, "refresh").message.starts_with("Couldn't reach the price service"), "{raw}");
        }
        assert_eq!(en("network", raw, "battlenet").message, "Couldn't reach Battle.net. Check your connection and try again.");
        assert_eq!(en("network", raw, "update").message, "Couldn't reach the update server. Check your connection and try again.");
        assert_eq!(en("network", raw, "").message, "Couldn't connect. Check your connection and try again.");
        // A text that says it, whatever its kind (an app's own wrapping).
        assert!(en("", raw, "").message.starts_with("Couldn't connect"));
        // In the player's language.
        assert_eq!(plain("network", raw, "refresh", "it").message, "Impossibile raggiungere il servizio dei prezzi. Controlla la connessione; l'app riprova da sola.");
        assert_eq!(plain("network", raw, "refresh", "de").message, "Der Preisdienst ist nicht erreichbar. Prüfe deine Verbindung; die App versucht es von selbst erneut.");
    }

    #[test]
    fn a_slow_service_is_not_a_missing_connection() {
        let e = en("network", "network error: timeout: global", "refresh");
        assert_eq!(e.message, "The price service is taking too long to answer. The app tries again by itself.");
        assert_eq!(en("network", "network error: io: connection timed out (os error 110)", "battlenet").message, "The connection took too long. Check your connection and try again.");
    }

    #[test]
    fn a_service_that_answered_is_not_a_connection_problem() {
        let e = en("network", "Discord answered HTTP 404 for the webhook", "");
        assert_eq!(e.message, "That did not work. Try again in a moment.");
        assert!(e.detail.unwrap().contains("HTTP 404"));
    }

    #[test]
    fn the_game_folder_and_the_addon_save() {
        let gone = en("storage", "C:\\Games\\World of Warcraft\\_forever_\\WTF: The system cannot find the path specified. (os error 3)", "import");
        assert_eq!(gone.message, "Couldn't open the game folder. Choose it again in Settings › Game & addon.");
        assert!(gone.detail.unwrap().contains("os error 3"));
        // macOS's sandbox: the folder's permission was lost.
        assert!(en("storage", "/Applications/World of Warcraft/_forever_/Interface: Operation not permitted (os error 1)", "export").message.starts_with("Couldn't open the game folder"));
        assert!(en("invalid", "the addon is not installed in /x/Interface/AddOns/AzerothCapital", "export").message.starts_with("Couldn't open the game folder"));
        let unread = en("invalid", "/x/WTF/Account/A/SavedVariables/AzerothCapital.lua: SavedVariables parse error at line 3, column 9: unexpected '}'", "import");
        assert_eq!(unread.message, "Couldn't read the addon's saved data. In game, type /reload to save it again: the app reads it by itself.");
        let none = en("invalid", "no AzerothCapital.lua found under /x/WTF/Account/*/SavedVariables — log out or /reload once with the addon enabled", "import");
        assert!(none.message.starts_with("The game has not saved the addon's data yet."), "{}", none.message);
    }

    #[test]
    fn disk_permissions_and_the_saved_data() {
        for raw in ["No space left on device (os error 28)", "There is not enough space on the disk. (os error 112)", "database or disk is full"] {
            assert_eq!(en("storage", raw, "settings").message, "The disk is full. Free up some space, then try again.", "{raw}");
        }
        assert_eq!(en("storage", "C:\\Users\\x\\AppData\\Roaming\\AzerothCapital\\updates: Zugriff verweigert (os error 5)", "update").message, "The app is not allowed to use that folder. Check its permissions, then try again.");
        assert_eq!(en("storage", "attempt to write a readonly database", "settings").message, "The app is not allowed to use that folder. Check its permissions, then try again.");
        // A refusal the app words itself is no folder's: as it is.
        let keys = "The credentials were not saved: the previous ones are kept. (Couldn't access platform secure storage: Access is denied. (os error 5))";
        assert_eq!(en("invalid", keys, "").message, keys);
        assert_eq!(en("storage", "database disk image is malformed", "").message, "Couldn't read your saved data. Put back a copy in Settings › Data.");
        // os error 2 is not os error 28: a missing file is not a full disk.
        assert_eq!(en("storage", "No such file or directory (os error 2)", "settings").message, "Saving the settings did not work. Try again in a moment.");
    }

    #[test]
    fn keys_refused_the_apps_own_words_and_the_rest() {
        let e = en("authentication", "Battle.net authentication failed: invalid_client. Check the client ID and secret in Settings.", "battlenet");
        assert!(e.message.starts_with("Battle.net did not accept your API keys."));
        assert!(e.detail.is_some());
        // The app's own messages are already plain: shown as they are.
        let own = en("invalid", "Choose the game folder first.", "import");
        assert_eq!(own, PlainErrorInfo { message: "Choose the game folder first.".into(), detail: None });
        assert_eq!(en("", "Notifications not sent: x", "").detail, None);
        // Anything else: what was being done, the technical text behind it.
        let other = en("storage", "database is locked", "refresh");
        assert_eq!(other.message, "Refreshing the prices did not work. The app tries again by itself.");
        assert_eq!(other.detail.as_deref(), Some("database is locked"));
        assert_eq!(en("storage", "", "").message, "That did not work. Try again in a moment.");
        assert_eq!(en("storage", "", "").detail, None);
    }
}
