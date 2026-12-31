//! The desktop app's own work, the same as the Mac app's model
//! (`apple/Sources/AzerothCapital/AppModel.swift`): prices refreshed on a
//! timer, the game's saves imported and the addon's data written back, the
//! addon kept up to date, Battle.net and notification channels, demo mode.
//! The window reads one state and asks for actions by name; everything
//! that touches files, credentials or addresses is done here, with values
//! this layer holds itself.

use std::cell::Cell;
use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::{Arc, Condvar, Mutex, RwLock};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use capital_ffi::*;
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::api::{arg, ok, ApiError};

/// What the system around the app provides: where data lives, the bundled
/// addon, the credential store, notifications, the browser.
pub trait Host: Send + Sync + 'static {
    /// Where the database, preferences and caches live.
    fn data_dir(&self) -> PathBuf;
    /// The addon shipped with the app (`…/AzerothCapital`, with its .toc).
    fn bundled_addon(&self) -> Option<PathBuf>;
    fn credentials(&self) -> Option<BattleNetCredentials>;
    fn save_credentials(&self, c: &BattleNetCredentials) -> Result<(), String>;
    fn delete_credentials(&self);
    /// Discord / ntfy addresses (they are secrets: whoever has one can post).
    fn channels(&self) -> Vec<String>;
    fn save_channels(&self, urls: &[String]) -> Result<(), String>;
    fn notify(&self, title: &str, body: &str);
    fn open_url(&self, url: &str) -> Result<(), String>;
    /// Shows a folder in the system's file manager.
    fn open_path(&self, _path: &Path) -> Result<(), String> {
        Err("not available".into())
    }
    /// Starts with the system (None: not offered here).
    fn autostart(&self) -> Option<bool> {
        None
    }
    fn set_autostart(&self, _on: bool) -> Result<(), String> {
        Err("not available".into())
    }
    /// The system's folder picker (None: cancelled, or not offered here).
    fn pick_folder(&self, _title: &str, _start: Option<&Path>) -> Option<PathBuf> {
        None
    }
    /// The system's save dialog for a file named `suggested`.
    fn pick_save_file(&self, _suggested: &str) -> Option<PathBuf> {
        None
    }
    /// The release file this platform installs from (`None`: no in-app
    /// updates here).
    fn installer_name(&self) -> Option<&'static str> {
        None
    }
    /// Starts the downloaded installer ([`crate::start_installer`]) and
    /// closes the app.
    fn run_installer(&self, _path: &Path) -> Result<(), String> {
        Err("not available".into())
    }
    /// The state changed, or some seconds went by (a text that tells an
    /// age): the shell may have something to show at once.
    fn changed(&self) {}
    /// `windows`, `macos`, `linux`.
    fn platform(&self) -> &'static str {
        std::env::consts::OS
    }
}

/// Everything the window shows about the app itself.
#[derive(Clone, Debug, Serialize)]
pub struct AppState {
    /// Bumped on every change (the window waits on it).
    pub version: u64,
    pub status: String,
    pub busy: bool,
    /// The failure the dialog shows, in plain words (only the player's own
    /// actions open it: see `Desktop::fail`).
    pub error: Option<PlainErrorInfo>,
    /// Bumped after every data change: pages reload.
    pub revision: u64,
    pub demo: bool,
    pub market: MarketId,
    pub played_market: Option<MarketId>,
    pub settings: Option<AppSettings>,
    pub has_credentials: bool,
    /// The game's `_forever_` folder, while it is there.
    pub wow_folder: Option<String>,
    /// The folder chosen, when it is not there now (its disk unplugged, a
    /// network drive still to come, the game moved): looked for again at
    /// every check, never said to be a missing addon.
    pub folder_away: Option<String>,
    /// `unknown`, `missing`, `outdated`, `current`.
    pub addon_status: String,
    pub addon_bundled: bool,
    pub game_restart_needed: bool,
    pub auto_sync: bool,
    pub last_game_sync: Option<i64>,
    /// When fresh prices and the plan were written for the addon and the
    /// game has not loaded them yet: Today says that /reload (or logging
    /// in) loads them. None once the game saved after them (it has read
    /// them, or reads them at the next login) or the notice was hidden.
    pub addon_ready_at: Option<i64>,
    pub linking_battlenet: bool,
    pub show_onboarding: bool,
    pub last_refresh: Option<RefreshResult>,
    pub next_refresh_at: Option<i64>,
    pub app_version: String,
    /// The CI run that built the app, and its commit ("dev" locally).
    pub build: String,
    pub commit: Option<String>,
    /// What the bundled addon's self-test reports as its build.
    pub addon_build: Option<String>,
    pub platform: String,
    pub autostart: Option<bool>,
    /// The latest release, when it is newer than this app.
    pub update: Option<UpdateInfo>,
    pub updating: bool,
    /// The version this one was updated from, and what going back to it
    /// does (Settings › About); None when there is none.
    pub rollback: Option<RollbackInfo>,
}

/// Preferences kept beside the database (`desktop.json`).
#[derive(Clone, Debug, Default, Serialize, Deserialize)]
struct Prefs {
    #[serde(default = "yes")]
    auto_sync: bool,
    /// Modification time of the last SavedVariables imported.
    #[serde(default)]
    last_game_sync: Option<i64>,
    #[serde(default)]
    game_restart_needed: bool,
}

fn yes() -> bool {
    true
}

pub struct Desktop {
    host: Arc<dyn Host>,
    engine: RwLock<Arc<AzerothEngine>>,
    state: Mutex<AppState>,
    changed: Condvar,
    prefs: Mutex<Prefs>,
    /// The alerts already told, by market (`notices::news`).
    notified: Mutex<HashMap<String, HashSet<String>>>,
    syncing: AtomicBool,
    /// When the addon in the game is compared with the app's (None: done
    /// for this launch).
    addon_check: Mutex<Option<Instant>>,
    /// A refresh asked while one was running (`force` or not): it runs
    /// when that one ends.
    asked: Mutex<Option<bool>>,
    /// What the status line still has to say of a house followed: the
    /// refresh that comes with it writes its own words.
    followed_note: Mutex<Option<String>>,
    /// Downloads failed in a row: the next is tried sooner.
    failures: AtomicU32,
    /// The error a failed download put up, while it is up: the next one that
    /// works takes away that one alone.
    refresh_error: Mutex<Option<PlainErrorInfo>>,
    /// The market shown last and when its prices are from (the icon's
    /// text).
    prices: Mutex<Option<(MarketId, i64)>>,
    /// Held while the addon's data is written: one at a time, so what was
    /// asked last is what the game reads.
    exporting: Mutex<()>,
    /// The quiet write asked for by the pages: one runs, one waits.
    export_turn: Mutex<()>,
    export_waits: AtomicBool,
    stop: AtomicBool,
    /// The player stopped the Battle.net login that is waiting.
    link_stopped: AtomicBool,
    next_refresh: Mutex<Option<Instant>>,
}

thread_local! {
    /// Set while the app does its own work (the timers' thread, the
    /// automatic sync with the game), not what a click asked for: what fails
    /// there is said in the status line and never opens a dialog. The Mac
    /// app's `EngineClient.background`.
    static BY_ITSELF: Cell<bool> = const { Cell::new(false) };
}

/// Whether the work running is the app's own (see [`BY_ITSELF`]).
fn by_itself() -> bool {
    BY_ITSELF.with(Cell::get)
}

/// Runs `work` as the app's own work (see [`BY_ITSELF`]).
fn as_own_work<R>(work: impl FnOnce() -> R) -> R {
    let before = BY_ITSELF.with(|b| b.replace(true));
    let r = work();
    BY_ITSELF.with(|b| b.set(before));
    r
}

/// What a call from the window was doing, for its failure in plain words
/// (`plain_error`).
fn doing_of(method: &str) -> &'static str {
    match method {
        "app.refresh" => "refresh",
        "app.import_game" => "import",
        "app.export_addon_data" => "export",
        "app.install_addon" => "install",
        "app.save_settings" | "app.switch_market" | "set_goal" | "set_profession_goal" => "settings",
        "app.check_update" | "app.install_update" | "app.go_back" => "update",
        "app.link_battlenet" | "app.sync_profiles" | "app.refresh_journal" => "battlenet",
        _ => "",
    }
}

pub(crate) fn now() -> i64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0)
}

/// How long after a failed update of the addon it is tried again.
const ADDON_RETRY: Duration = Duration::from_secs(10 * 60);

/// Minutes to the next automatic refresh: the interval set; sooner after
/// `failures` downloads failed in a row (5, 10, 20, 40, never more than the
/// interval).
fn minutes_to_refresh(interval: u32, failures: u32) -> u32 {
    let interval = interval.max(15);
    match failures {
        0 => interval,
        n => interval.min(5 << (n - 1).min(10)),
    }
}

/// Which prices a refresh is for: the market, the source, the sales figures.
fn prices_of(s: &AppState) -> [String; 5] {
    let (source, sales) = s.settings.as_ref().map(|s| (s.source.clone(), s.tk_sales)).unwrap_or_default();
    [s.market.region.clone(), s.market.ruleset.clone(), s.market.house.clone(), source, sales.to_string()]
}

fn mtime(p: &Path) -> Option<i64> {
    std::fs::metadata(p).ok()?.modified().ok()?.duration_since(UNIX_EPOCH).ok().map(|d| d.as_secs() as i64)
}

fn source_name(slug: &str) -> String {
    match slug {
        "blizzard" => "Blizzard API".into(),
        "umbral" => "Umbral Market".into(),
        "demo" => "DEMO".into(),
        "addon_scan" => "in-game scan".into(),
        s => s.into(),
    }
}

/// The database in the host's data folder.
fn database(data_dir: &Path) -> PathBuf {
    data_dir.join("capital.sqlite")
}

/// Notes this launch first thing, before [`Desktop::open`] opens the data
/// (see `capital_engine::rollback`): an update is seen here and the
/// launches that did not finish starting are counted. None when the note
/// could not be written (the app starts anyway).
pub fn launch_check(data_dir: &Path) -> Option<LaunchCheckInfo> {
    std::fs::create_dir_all(data_dir).ok()?;
    capital_ffi::launch_check(database(data_dir).to_string_lossy().into_owned(), env!("CARGO_PKG_VERSION").to_string()).ok()
}

/// The question asked before anything opens, when two launches in a row of
/// this version did not finish starting: go back to the version before, or
/// start anyway. In the system's language (the settings are in the data,
/// not open yet).
#[derive(Clone, Debug, PartialEq)]
pub struct LaunchOffer {
    pub title: String,
    pub message: String,
    pub go_back: String,
    pub start_anyway: String,
}

pub fn launch_offer(check: &LaunchCheckInfo) -> Option<LaunchOffer> {
    let previous = check.previous.clone().filter(|_| check.offer)?;
    let lang = capital_ffi::i18n::system_language();
    let current = env!("CARGO_PKG_VERSION");
    Some(LaunchOffer {
        title: capital_ffi::i18n::text(lang, "Azeroth Capital non si è avviato", "Azeroth Capital did not start"),
        message: capital_ffi::i18n::text_with(
            lang,
            "La versione {current} non ha finito di avviarsi le ultime due volte. Puoi tornare alla {previous}, quella di prima dell'aggiornamento: i tuoi dati restano (se la {current} li ha aggiornati, tornano alla copia presa prima dell'aggiornamento e quelli di adesso restano in una copia a parte).",
            "Version {current} did not finish starting the last two times. You can go back to {previous}, the one before the update: your data stays (if {current} updated it, it goes back to the copy taken before the update and the data now stays in a copy of its own).",
            &[("current", &current), ("previous", &previous)],
        ),
        go_back: capital_ffi::i18n::text_with(lang, "Torna alla {previous}", "Go back to {previous}", &[("previous", &previous)]),
        start_anyway: capital_ffi::i18n::text(lang, "Avvia comunque", "Start anyway"),
    })
}

/// Going back from the launch offer, with the data not open: the previous
/// version's installer `installer` (kept, or downloaded from its release
/// and checked against its list) and the data set back when that version
/// cannot read it. The installer to start, or what went wrong in the
/// system's language.
pub fn go_back_at_launch(data_dir: &Path, installer: &str) -> Result<PathBuf, String> {
    capital_ffi::go_back_without_engine(database(data_dir).to_string_lossy().into_owned(), env!("CARGO_PKG_VERSION").to_string(), installer.to_string()).map(PathBuf::from).map_err(|e| {
        let lang = capital_ffi::i18n::system_language();
        capital_ffi::i18n::text_with(lang, "Ritorno alla versione precedente non riuscito: {error}", "Going back to the previous version failed: {error}", &[("error", &e)])
    })
}

/// Asked before the data opens when a newer version left it (the way back
/// did not set it back): put back the newest copy this version reads, or
/// quit. In the system's language.
#[derive(Clone, Debug, PartialEq)]
pub struct NewerDataOffer {
    pub title: String,
    pub message: String,
    /// The copy to put back and its button (None: no copy this version
    /// reads is left; the message says what to do).
    pub copy: Option<String>,
    pub put_back: String,
    pub quit: String,
}

pub fn newer_data_offer(data_dir: &Path) -> Option<NewerDataOffer> {
    let n = capital_ffi::newer_data(database(data_dir).to_string_lossy().into_owned()).ok()??;
    let lang = capital_ffi::i18n::system_language();
    let version = env!("CARGO_PKG_VERSION");
    let message = match &n.copy {
        Some(c) => {
            let (y, m, d) = civil(c.at.div_euclid(86_400));
            let date = format!("{y:04}-{m:02}-{d:02}");
            capital_ffi::i18n::text_with(
                lang,
                "La versione {version} non sa leggere i tuoi dati come li ha lasciati una versione più recente di Azeroth Capital. Rimettere la copia del {date}, che questa versione sa leggere? I dati di adesso restano in una copia a parte, che la versione più recente può ripristinare.",
                "Version {version} cannot read your data as a newer version of Azeroth Capital left it. Put back the copy of {date}, which this version reads? Your data as it is now stays in a copy of its own, which the newer version can restore.",
                &[("version", &version), ("date", &date)],
            )
        }
        None => capital_ffi::i18n::text_with(
            lang,
            "La versione {version} non sa leggere i tuoi dati come li ha lasciati una versione più recente di Azeroth Capital, e non resta una copia che sappia leggere. Installa di nuovo la versione più recente: azerothcapital.com/download",
            "Version {version} cannot read your data as a newer version of Azeroth Capital left it, and no copy it can read is left. Install the newer version again: azerothcapital.com/download",
            &[("version", &version)],
        ),
    };
    Some(NewerDataOffer {
        title: capital_ffi::i18n::text(lang, "I tuoi dati sono di una versione più recente", "Your data is from a newer version"),
        message,
        copy: n.copy.map(|c| c.name),
        put_back: capital_ffi::i18n::text(lang, "Rimetti la copia", "Put back the copy"),
        quit: capital_ffi::i18n::text(lang, "Esci", "Quit"),
    })
}

/// Puts back the copy of [`NewerDataOffer`]; what went wrong in the
/// system's language.
pub fn put_back_readable_copy(data_dir: &Path, name: &str) -> Result<(), String> {
    capital_ffi::put_back_readable_copy(database(data_dir).to_string_lossy().into_owned(), name.to_string()).map(|_| ()).map_err(|e| e.to_string())
}

/// The data did not open because its file is damaged (`error`, from
/// [`Desktop::open`]): the newest copy that can go in its place is offered,
/// or empty data when none is left, or quit. In the system's language. None
/// for any other failure.
pub fn damaged_data_offer(data_dir: &Path, error: &ApiError) -> Option<NewerDataOffer> {
    let low = error.message.to_lowercase();
    if error.kind != "storage" || !(low.contains("malformed") || low.contains("not a database")) {
        return None;
    }
    let lang = capital_ffi::i18n::system_language();
    let copy = capital_ffi::copy_for_damaged_data(database(data_dir).to_string_lossy().into_owned());
    let message = match &copy {
        Some(c) => {
            let (y, m, d) = civil(c.at.div_euclid(86_400));
            let date = format!("{y:04}-{m:02}-{d:02}");
            capital_ffi::i18n::text_with(
                lang,
                "Il file dei dati è rovinato. Rimettere la copia del {date}? Il file rovinato resta accanto, nella cartella dell'app.",
                "The data file is damaged. Put back the copy of {date}? The damaged file stays beside it, in the app's folder.",
                &[("date", &date)],
            )
        }
        None => capital_ffi::i18n::text(
            lang,
            "Il file dei dati è rovinato e non c'è una copia da rimettere. Puoi ripartire da zero: prezzi e personaggi tornano con il prossimo download e la prossima volta che giochi. Il file rovinato resta accanto, nella cartella dell'app.",
            "The data file is damaged and there is no copy to put back. You can start afresh: prices and characters come back with the next download and the next time you play. The damaged file stays beside it, in the app's folder.",
        ),
    };
    Some(NewerDataOffer {
        title: capital_ffi::i18n::text(lang, "Impossibile leggere i tuoi dati", "Couldn't read your data"),
        message,
        put_back: if copy.is_some() { capital_ffi::i18n::text(lang, "Rimetti la copia", "Put back the copy") } else { capital_ffi::i18n::text(lang, "Riparti da zero", "Start afresh") },
        copy: copy.map(|c| c.name),
        quit: capital_ffi::i18n::text(lang, "Esci", "Quit"),
    })
}

/// Puts the copy of [`damaged_data_offer`] (None: empty data) in place of
/// the damaged file. The game's save may hold more than the copy: it is read
/// again.
pub fn replace_damaged_data(data_dir: &Path, name: Option<&str>) -> Result<(), String> {
    capital_ffi::replace_damaged_data(database(data_dir).to_string_lossy().into_owned(), name.map(str::to_string)).map_err(|e| e.to_string())?;
    let file = data_dir.join("desktop.json");
    if let Some(mut prefs) = std::fs::read_to_string(&file).ok().and_then(|t| serde_json::from_str::<Prefs>(&t).ok()) {
        prefs.last_game_sync = None;
        if let Ok(t) = serde_json::to_string(&prefs) {
            let _ = std::fs::write(&file, t);
        }
    }
    Ok(())
}

impl Desktop {
    /// Opens the database in the host's data folder. The work starts with
    /// [`Desktop::start`].
    pub fn open(host: Arc<dyn Host>) -> Result<Arc<Desktop>, ApiError> {
        let dir = host.data_dir();
        std::fs::create_dir_all(&dir).map_err(|e| ApiError::invalid(format!("{}: {e}", dir.display())))?;
        let engine = AzerothEngine::open(database(&dir).to_string_lossy().into_owned())?;
        let prefs: Prefs = std::fs::read_to_string(dir.join("desktop.json")).ok().and_then(|t| serde_json::from_str(&t).ok()).unwrap_or(Prefs { auto_sync: true, ..Default::default() });
        let state = AppState {
            version: 1,
            status: String::new(),
            busy: false,
            error: None,
            revision: 0,
            demo: false,
            market: MarketId { region: "eu".into(), ruleset: "normal".into(), house: "alliance".into() },
            played_market: None,
            settings: None,
            has_credentials: host.credentials().is_some(),
            wow_folder: None,
            folder_away: None,
            addon_status: "unknown".into(),
            addon_bundled: host.bundled_addon().is_some(),
            game_restart_needed: prefs.game_restart_needed,
            auto_sync: prefs.auto_sync,
            last_game_sync: prefs.last_game_sync,
            addon_ready_at: None,
            linking_battlenet: false,
            show_onboarding: false,
            last_refresh: None,
            next_refresh_at: None,
            app_version: env!("CARGO_PKG_VERSION").into(),
            build: option_env!("AC_BUILD").unwrap_or("dev").into(),
            commit: option_env!("AC_COMMIT").filter(|c| !c.is_empty()).map(str::to_string),
            addon_build: match (option_env!("AC_BUILD"), option_env!("AC_COMMIT")) {
                (Some(b), Some(c)) if !c.is_empty() => Some(format!("{b}-{c}")),
                _ => None,
            },
            platform: host.platform().into(),
            autostart: host.autostart(),
            update: None,
            updating: false,
            rollback: None,
        };
        let d = Arc::new(Desktop {
            host,
            engine: RwLock::new(engine),
            state: Mutex::new(state),
            changed: Condvar::new(),
            prefs: Mutex::new(prefs),
            notified: Mutex::new(HashMap::new()),
            syncing: AtomicBool::new(false),
            addon_check: Mutex::new(Some(Instant::now())),
            asked: Mutex::new(None),
            followed_note: Mutex::new(None),
            failures: AtomicU32::new(0),
            refresh_error: Mutex::new(None),
            prices: Mutex::new(None),
            exporting: Mutex::new(()),
            export_turn: Mutex::new(()),
            export_waits: AtomicBool::new(false),
            stop: AtomicBool::new(false),
            link_stopped: AtomicBool::new(false),
            next_refresh: Mutex::new(None),
        });
        d.load_settings();
        Ok(d)
    }

    /// The first refresh (or the welcome), then the timers: the game every
    /// ten seconds, prices on the interval set. `demo`: start in the
    /// fictional demo market (screenshots, trying it out).
    pub fn start(self: &Arc<Self>, demo: bool) {
        let me = Arc::clone(self);
        std::thread::Builder::new()
            .name("azeroth-capital".into())
            .spawn(move || {
                lower_priority();
                BY_ITSELF.with(|b| b.set(true));
                if demo {
                    me.set_demo(true);
                    return;
                }
                let _ = me.engine().maintenance();
                // The game before the download, which can take minutes: an
                // app just updated puts its addon in before the player opens
                // the game, and the prices that arrive are written for an
                // addon already known.
                me.check_game();
                if me.state().settings.as_ref().is_some_and(|s| s.terms_acknowledged) {
                    me.refresh(false);
                } else {
                    me.update(|s| s.show_onboarding = true);
                    me.schedule_refresh();
                }
                me.reload();
                // A newer release is looked for a minute after start, then daily;
                // the housekeeping (and the copy of the day) runs daily too.
                let mut next_update_check = Instant::now() + Duration::from_secs(60);
                let mut next_maintenance = Instant::now() + Duration::from_secs(24 * 3600);
                while !me.stop.load(Ordering::Relaxed) {
                    std::thread::sleep(Duration::from_secs(10));
                    me.host.changed();
                    if Instant::now() >= next_update_check {
                        // No answer (no network yet): asked again in an hour.
                        let hours = if me.check_update().is_ok() { 24 } else { 1 };
                        next_update_check = Instant::now() + Duration::from_secs(hours * 3600);
                    }
                    if Instant::now() >= next_maintenance && !me.state().demo {
                        next_maintenance = Instant::now() + Duration::from_secs(24 * 3600);
                        let _ = me.engine().maintenance();
                    }
                    if me.state().demo {
                        continue;
                    }
                    me.check_game();
                    let due = me.next_refresh.lock().unwrap().is_some_and(|t| Instant::now() >= t);
                    if due {
                        me.refresh(false);
                    }
                }
            })
            .expect("worker thread");
    }

    pub fn stop(&self) {
        self.stop.store(true, Ordering::Relaxed);
    }

    /// What the launch found (see [`launch_check`]), said once the app is
    /// open: going back was prepared but did not happen, and the data is
    /// as this version left it again.
    pub fn launched(&self, check: &LaunchCheckInfo) {
        if check.data_put_back {
            let previous = check.previous.clone().unwrap_or_default();
            self.status(self.tf(
                "Il ritorno alla {previous} non è stato completato: i tuoi dati sono di nuovo come li ha lasciati questa versione.",
                "Going back to {previous} was not completed: your data is again as this version left it.",
                &[("previous", &previous)],
            ));
        }
    }

    // ------------------------------------------------------------ state

    pub fn engine(&self) -> Arc<AzerothEngine> {
        Arc::clone(&self.engine.read().unwrap())
    }

    pub fn state(&self) -> AppState {
        self.state.lock().unwrap().clone()
    }

    fn update(&self, f: impl FnOnce(&mut AppState)) {
        {
            let mut s = self.state.lock().unwrap();
            f(&mut s);
            s.version += 1;
        }
        self.changed.notify_all();
        self.host.changed();
    }

    /// The state once its version is past `since`, or after `timeout`.
    pub fn wait_state(&self, since: u64, timeout: Duration) -> AppState {
        let guard = self.state.lock().unwrap();
        let (guard, _) = self.changed.wait_timeout_while(guard, timeout, |s| s.version <= since).unwrap();
        guard.clone()
    }

    /// The language spoken: the one chosen, or the system's for `auto`.
    fn lang(&self) -> String {
        let chosen = self.state.lock().unwrap().settings.as_ref().map(|s| s.language.clone()).unwrap_or_else(|| "en".into());
        if chosen == "auto" {
            capital_ffi::i18n::system_language().to_string()
        } else {
            chosen
        }
    }

    /// A message in the app's language (the engine's catalogues).
    pub(crate) fn t(&self, it: &str, en: &str) -> String {
        capital_ffi::i18n::text(&self.lang(), it, en)
    }

    /// A message with values in the app's language: `self.tf("Circa {n}
    /// minuti", "About {n} minutes", &[("n", &n)])`.
    pub(crate) fn tf(&self, it: &str, en: &str, values: &[(&str, &dyn std::fmt::Display)]) -> String {
        capital_ffi::i18n::text_with(&self.lang(), it, en, values)
    }

    /// When the prices of the market in use are from (None: none yet, or
    /// not read yet).
    pub(crate) fn prices_at(&self) -> Option<i64> {
        let of = |m: &MarketId| [m.region.clone(), m.ruleset.clone(), m.house.clone()];
        let shown = of(&self.state().market);
        self.prices.lock().unwrap().as_ref().filter(|(m, _)| of(m) == shown).map(|(_, at)| *at)
    }

    fn status(&self, text: String) {
        self.update(|s| s.status = text);
    }

    /// A failure, in plain words (`plain_error`, with what was being done)
    /// and kept in the engine's error log with its technical text, for the
    /// diagnostics file. What the player's own action started opens the
    /// dialog; the app's own work (the timers, the automatic sync) says it
    /// in the status line and never interrupts.
    fn fail(&self, e: &ApiError, doing: &str) {
        let _ = self.engine().log_error(e.message.clone());
        let plain = capital_ffi::plain_error(e.kind.clone(), e.message.clone(), doing.to_string(), self.lang());
        if by_itself() {
            self.status(plain.message);
        } else {
            self.update(|s| s.error = Some(plain));
        }
    }

    /// The error of a call, as the window shows it: in plain words, its
    /// technical text in `detail` (the dialog's Details).
    fn explain(&self, e: ApiError, doing: &str) -> ApiError {
        if e.kind == "unknown_call" || e.detail.is_some() {
            return e;
        }
        let plain = capital_ffi::plain_error(e.kind.clone(), e.message, doing.to_string(), self.lang());
        ApiError { kind: e.kind, message: plain.message, detail: plain.detail }
    }

    fn save_prefs(&self) {
        let p = self.prefs.lock().unwrap().clone();
        if let Ok(text) = serde_json::to_string_pretty(&p) {
            let _ = std::fs::write(self.host.data_dir().join("desktop.json"), text);
        }
    }

    fn load_settings(&self) {
        match self.engine().settings() {
            Ok(s) => {
                let market = MarketId { region: s.region.clone(), ruleset: s.ruleset.clone(), house: s.house.clone() };
                let (here, away) = folder_now(s.wow_path.as_deref());
                self.update(|st| {
                    st.market = market;
                    st.wow_folder = here;
                    st.folder_away = away;
                    st.settings = Some(s);
                });
            }
            Err(e) => self.fail(&e.into(), ""),
        }
    }

    /// The next automatic refresh, from now.
    fn schedule_refresh(&self) {
        self.refresh_in(self.minutes_to_refresh() * 60);
    }

    fn minutes_to_refresh(&self) -> u32 {
        let interval = self.state().settings.map(|s| s.refresh_interval_minutes).unwrap_or(60);
        minutes_to_refresh(interval, self.failures.load(Ordering::Relaxed))
    }

    fn refresh_in(&self, seconds: u32) {
        *self.next_refresh.lock().unwrap() = Some(Instant::now() + Duration::from_secs(u64::from(seconds)));
        let at = now() + i64::from(seconds);
        self.update(|s| s.next_refresh_at = Some(at));
    }

    // -------------------------------------------------------------- data

    /// Downloads prices (each source's own limits respected), the other
    /// houses, the recipe catalogue and history (daily), profiles and the
    /// Adventure Guide with Battle.net keys; then reloads, and writes the
    /// addon's data when prices changed. Asked while one runs, it runs when
    /// that one ends (another market chosen meanwhile has its prices too).
    pub fn refresh(&self, mut force: bool) {
        {
            let mut s = self.state.lock().unwrap();
            if s.busy {
                let mut asked = self.asked.lock().unwrap();
                *asked = Some(force || *asked == Some(true));
                return;
            }
            if s.demo {
                drop(s);
                let text = self.t("Modalità demo: dati fittizi, nessun download.", "Demo mode: fictional data, no downloads.");
                self.status(text);
                return;
            }
            s.busy = true;
            s.version += 1;
        }
        self.changed.notify_all();
        loop {
            let st = self.state();
            let (market, asked_for) = (st.market.clone(), prices_of(&st));
            let (failed, export) = self.download(market.clone(), force);
            // A refresh asked meanwhile: for the same prices again only if
            // they did not come and the player insists. (Under the state's
            // lock: one asked now is either seen here or finds the app free
            // and runs by itself.)
            let mut again = None;
            self.update(|s| {
                again = self.asked.lock().unwrap().take().filter(|f| !s.demo && (prices_of(s) != asked_for || (failed && *f)));
                s.busy = again.is_some();
            });
            self.reload();
            let st = self.state();
            // (The played character's house may be another of the same
            // economy: its prices came too. Another economy has its own.)
            let same_economy = st.market.region == market.region && st.market.ruleset == market.ruleset;
            if export && same_economy && st.auto_sync && self.addon_installed() && self.export_addon_data(None, true).is_ok() {
                self.addon_ready(Some((
                    format!("{} {}", st.status, self.t("Dati per l'addon pronti: /reload in gioco.", "Data for the addon ready: /reload in game.")),
                    format!("{} {}", st.status, self.t("Dati per l'addon pronti: chiudi e riapri WoW.", "Data for the addon ready: quit and restart WoW.")),
                )));
            }
            match again {
                Some(f) => force = f,
                None => {
                    // The house of the played character's prices came: that
                    // the app moved there is still to be read.
                    let st = self.state();
                    if same_economy && st.market.house == market.house {
                        if let Some(note) = self.followed_note.lock().unwrap().take() {
                            self.update(|s| s.status = format!("{note} {}", s.status));
                        }
                    }
                    return;
                }
            }
        }
    }

    /// One download of [`Desktop::refresh`] and what follows it: whether it
    /// failed, and whether new prices came. The next automatic one is set.
    fn download(&self, market: MarketId, force: bool) -> (bool, bool) {
        let engine = self.engine();
        let credentials = self.host.credentials();
        self.status(self.t("Aggiornamento del mercato…", "Refreshing the market…"));
        let mut export = false;
        // How long the source still asks to wait: nothing was downloaded.
        let mut wait = None;
        let result = engine.refresh_market(market.clone(), credentials.clone(), force);
        let failed = result.is_err();
        match result {
            Ok(r) => {
                let text = match r.outcome.as_str() {
                    "updated" => {
                        export = true;
                        self.tf("Aggiornato: {n} prezzi da {source}.", "Updated: {n} prices from {source}.", &[("n", &r.quotes), ("source", &source_name(&r.source))])
                    }
                    "not_modified" => self.t("Nessun dato più recente.", "No newer data."),
                    _ => {
                        wait = r.next_allowed_at.map(|t| (t - now()).max(0));
                        let mins = (wait.unwrap_or(0) + 59) / 60;
                        self.tf("Prossimo aggiornamento: tra {mins} min.", "Next update: in {mins} min.", &[("mins", &mins)])
                    }
                };
                let ours = self.refresh_error.lock().unwrap().take();
                self.update(|s| {
                    s.last_refresh = Some(r);
                    s.status = text;
                    // (Another error is still being read.)
                    s.error = s.error.take().filter(|e| Some(e) != ours.as_ref());
                    // New prices show as soon as they are in: what follows
                    // (the other houses, recipes, history) can take a while.
                    if export {
                        s.revision += 1;
                    }
                });
                let _ = engine.refresh_other_houses(market.clone());
                let _ = engine.refresh_recipes(false);
                let _ = engine.backfill_history(market.clone(), false);
                if let Some(c) = credentials {
                    let _ = engine.sync_profiles(market.region.clone(), c.clone(), false);
                    let _ = engine.refresh_journal(market.region.clone(), c, false);
                }
                self.push_alerts();
            }
            Err(e) => {
                // The player's refresh: the dialog says why. The app's own:
                // the status line does, and the timer tries again.
                if !by_itself() {
                    self.status(self.t("Aggiornamento non riuscito.", "Refresh failed."));
                }
                self.fail(&e.into(), "refresh");
                if !by_itself() {
                    *self.refresh_error.lock().unwrap() = self.state().error;
                }
            }
        }
        match wait {
            None => {
                let failures = if failed { self.failures.load(Ordering::Relaxed).saturating_add(1) } else { 0 };
                self.failures.store(failures, Ordering::Relaxed);
                self.schedule_refresh();
            }
            // Too early for the timer: as soon as the source allows. (The
            // player's click leaves the timer where it is.)
            Some(seconds) if !force || self.state().next_refresh_at.is_none() => self.refresh_in((seconds.max(60) as u32).min(self.minutes_to_refresh() * 60)),
            Some(_) => {}
        }
        (failed, export)
    }

    /// The addon's data was written: Today says that /reload loads it, and
    /// so does the status line (`said`: its words, then those for a game
    /// that has to be restarted, which never speak of /reload: it is not
    /// enough, and Today says nothing then).
    fn addon_ready(&self, said: Option<(String, String)>) {
        let at = now();
        self.update(|s| {
            s.addon_ready_at = (!s.game_restart_needed).then_some(at);
            if let Some((reload, restart)) = said {
                s.status = if s.game_restart_needed { restart } else { reload };
            }
        });
    }

    /// The pages reload; new alerts become notifications.
    pub fn reload(&self) {
        let engine = self.engine();
        let market = self.state().market;
        match engine.dashboard(market.clone()) {
            Ok(d) => {
                *self.prices.lock().unwrap() = d.snapshot_at.map(|at| (market, at));
                self.notify_alerts(&d.alerts);
            }
            Err(e) => self.fail(&e.into(), ""),
        }
        let played = engine.last_played_market().ok().flatten();
        self.update(|s| {
            s.played_market = played;
            s.revision += 1;
        });
    }

    fn notify_alerts(&self, alerts: &[AlertItem]) {
        let st = self.state();
        if st.demo || !st.settings.as_ref().is_some_and(|s| s.notifications) {
            return;
        }
        let mut told = self.notified.lock().unwrap();
        let of = told.entry(format!("{}|{}|{}", st.market.region, st.market.ruleset, st.market.house)).or_default();
        let (send, more, now) = crate::notices::news(alerts, of);
        *of = now;
        for a in send {
            self.host.notify(&a.title, &a.detail);
        }
        if more > 0 {
            self.host.notify(&self.tf("Altri {n} avvisi", "{n} more alerts", &[("n", &more)]), &self.t("Li trovi nell'app, in Patrimonio › Panoramica.", "They are in the app, under Wealth › Overview."));
        }
    }

    fn push_alerts(&self) {
        let urls = self.host.channels();
        if urls.is_empty() || self.state().demo {
            return;
        }
        let market = self.state().market;
        if let Ok(r) = self.engine().push_alerts(market, urls) {
            if !r.errors.is_empty() {
                let text = format!("{}{}", self.t("Notifiche non inviate: ", "Notifications not sent: "), r.errors.join("; "));
                self.fail(&ApiError::invalid(text), "");
            }
        }
    }

    // -------------------------------------------------------------- game

    fn addon_installed(&self) -> bool {
        let s = self.state();
        s.wow_folder.is_some() && matches!(s.addon_status.as_str(), "current" | "outdated" | "world_missing")
    }

    /// Remembers the game's `_forever_` folder, when it is one.
    pub fn set_game_folder(&self, path: &str) -> Result<(), ApiError> {
        let path = path.trim().to_string();
        // "World of Warcraft", the folder everyone knows, is the one above.
        let inside = Path::new(&path).join("_forever_").to_string_lossy().into_owned();
        let Some(path) = [inside, path].into_iter().find(|p| looks_like_wow_install(p.clone())) else {
            return Err(ApiError::invalid(self.t(
                "Questa non è la cartella di WoW Forever: scegli World of Warcraft, o _forever_ al suo interno. Se il gioco è appena installato, aprilo una volta.",
                "This is not WoW Forever's folder: choose World of Warcraft, or _forever_ inside it. If the game was just installed, open it once.",
            )));
        };
        let engine = self.engine();
        let mut s = engine.settings()?;
        s.wow_path = Some(path);
        engine.save_settings(s)?;
        self.load_settings();
        *self.addon_check.lock().unwrap() = Some(Instant::now());
        self.check_game();
        Ok(())
    }

    /// The game's folder, or why there is none to work with.
    fn game_folder(&self) -> Result<String, ApiError> {
        let st = self.state();
        st.wow_folder.ok_or_else(|| {
            ApiError::invalid(if st.folder_away.is_some() {
                self.t("La cartella del gioco non si trova: collega il suo disco, o sceglila di nuovo.", "The game's folder is not there: connect its disk, or choose it again.")
            } else {
                self.t("Scegli prima la cartella del gioco.", "Choose the game folder first.")
            })
        })
    }

    /// The folder chosen, looked for again: its disk may be back, or gone.
    /// Once back, the addon in it is looked at again.
    fn look_for_folder(&self) {
        let st = self.state();
        let Some(settings) = &st.settings else { return };
        let (here, away) = folder_now(settings.wow_path.as_deref());
        if (&here, &away) == (&st.wow_folder, &st.folder_away) {
            return;
        }
        if here.is_some() {
            *self.addon_check.lock().unwrap() = Some(Instant::now());
        }
        self.update(|s| {
            s.wow_folder = here;
            s.folder_away = away;
        });
    }

    /// The game where it is usually installed, remembered when found.
    pub fn detect_game_folder(&self) -> Option<String> {
        let found = detect_wow_install()?;
        self.set_game_folder(&found).ok()?;
        Some(found)
    }

    /// Imports the addon's SavedVariables.
    pub fn import_game(&self, quiet: bool) -> Result<ImportResult, ApiError> {
        let folder = self.game_folder()?;
        let engine = self.engine();
        let r = engine.import_from_game_folder(folder)?;
        let text = if quiet {
            self.tf("Sincronizzato col gioco. Personaggi: {characters}, movimenti: {entries}.", "Synced with the game. Characters: {characters}, ledger entries: {entries}.", &[("characters", &r.characters_updated), ("entries", &r.ledger_new)])
        } else {
            self.tf("Importati dal gioco. Personaggi: {characters}, movimenti: {entries}, ricette: {recipes}.", "Imported from the game. Characters: {characters}, ledger entries: {entries}, recipes: {recipes}.", &[("characters", &r.characters_updated), ("entries", &r.ledger_new), ("recipes", &r.recipes)])
        };
        // Farming sessions: the addon's new ones, and the Yield addon's
        // imported the first time; the enchanting services new to the app.
        let mut text = text;
        if r.farm_sessions > 0 || r.yield_sessions > 0 || r.services > 0 || r.raid_nights > 0 {
            let mut parts = Vec::new();
            if r.farm_sessions > 0 {
                parts.push(self.tf("sessioni di farming: {n}", "farming sessions: {n}", &[("n", &r.farm_sessions)]));
            }
            if r.yield_sessions > 0 {
                parts.push(self.tf("sessioni da Yield: {n}", "sessions from Yield: {n}", &[("n", &r.yield_sessions)]));
            }
            if r.services > 0 {
                parts.push(self.tf("servizi di incantamento: {n}", "enchanting services: {n}", &[("n", &r.services)]));
            }
            if r.raid_nights > 0 {
                parts.push(self.tf("serate di raid: {n}", "raid nights: {n}", &[("n", &r.raid_nights)]));
            }
            text = format!("{}, {}.", text.trim_end_matches('.'), parts.join(", "));
        }
        // A character of another house is played: the app looks at that one
        // from now on (its prices, if they are not in yet, at the next turn
        // of the timer).
        if !self.state().demo && matches!(engine.follow_played_market(), Ok(Some(_))) {
            self.load_settings();
            let note = self.t("Ora guardi la casa d'aste del personaggio che giochi.", "You now look at the auction house of the character you play.");
            text = format!("{text} {note}");
            *self.followed_note.lock().unwrap() = Some(note);
            self.refresh_in(0);
        }
        self.status(text);
        if !r.warnings.is_empty() {
            self.fail(&ApiError::invalid(r.warnings.join("\n")), "import");
        }
        // A restart was needed for an addon with new files: the first
        // report from that addon with every file loaded clears it. (The
        // save of a /reload comes from the old addon, still in memory.)
        if self.state().game_restart_needed {
            if let Ok(Some(d)) = engine.addon_diagnostics() {
                let all_files = !d.checks.iter().any(|c| !c.ok && c.detail.as_deref().unwrap_or("").contains(".lua"));
                // (A build of one's own carries the addon as it is, "dev".)
                let ours = self.state().addon_build.unwrap_or_else(|| "dev".into());
                if all_files && d.addon_build == Some(ours) {
                    self.prefs.lock().unwrap().game_restart_needed = false;
                    self.save_prefs();
                    self.update(|s| s.game_restart_needed = false);
                }
            }
        }
        self.reload();
        Ok(r)
    }

    /// Installs (or updates) the bundled addon in the game.
    pub fn install_addon(&self, quiet: bool) -> Result<AddonInstallResult, ApiError> {
        let source = self.host.bundled_addon().ok_or_else(|| ApiError::invalid(self.t("Addon non incluso in questa build.", "Addon not bundled in this build.")))?;
        let folder = self.game_folder()?;
        let r = install_addon(source.to_string_lossy().into_owned(), folder)?;
        if r.restart_game {
            self.prefs.lock().unwrap().game_restart_needed = true;
            self.save_prefs();
        }
        let text = if !r.replaced_previous {
            self.t("Addon installato. Riavvia WoW e abilitalo.", "Addon installed. Restart WoW and enable it.")
        } else if r.restart_game || self.state().game_restart_needed {
            // (A restart still to be done is asked again: /reload is not enough.)
            self.t("Addon aggiornato con file nuovi: chiudi e riapri WoW.", "Addon updated with new files: quit and restart WoW.")
        } else {
            self.t("Addon aggiornato alla versione dell'app. Fai /reload in gioco.", "Addon updated to the app's version. /reload in game.")
        };
        let restart = r.restart_game;
        self.update(|s| {
            s.addon_status = "current".into();
            s.status = text;
            if restart {
                s.game_restart_needed = true;
                s.addon_ready_at = None;
            }
        });
        if !quiet {
            let _ = self.export_addon_data(None, true);
        }
        Ok(r)
    }

    /// Writes Data/AppData.lua for the addon. `quiet`: the automatic sync,
    /// for the character played last, in its own faction's house.
    pub fn export_addon_data(&self, character_id: Option<String>, quiet: bool) -> Result<AddonExportResult, ApiError> {
        let _one = self.exporting.lock().unwrap_or_else(|e| e.into_inner());
        let st = self.state();
        if st.demo {
            return Err(ApiError::invalid(self.t("In modalità demo non si scrive nulla nel gioco.", "Demo mode writes nothing to the game.")));
        }
        let folder = self.game_folder()?;
        let engine = self.engine();
        let mut market = st.market;
        if quiet {
            if let Ok(Some(p)) = engine.last_played_market() {
                if p.region == market.region && p.ruleset == market.ruleset {
                    market = p;
                }
            }
        }
        let zones = engine.zones().unwrap_or_default();
        let r = engine.export_addon_data(folder, market, character_id, zones)?;
        if !quiet {
            let values: [(&str, &dyn std::fmt::Display); 3] = [("prices", &r.priced_items), ("lines", &r.shopping_lines), ("routes", &r.routes)];
            self.addon_ready(Some((
                self.tf(
                    "Esportati {prices} prezzi, {lines} righe di spesa, {routes} percorsi. Fai /reload in gioco.",
                    "Exported {prices} prices, {lines} shopping lines, {routes} routes. /reload in game.",
                    &values,
                ),
                self.tf(
                    "Esportati {prices} prezzi, {lines} righe di spesa, {routes} percorsi. Chiudi e riapri WoW.",
                    "Exported {prices} prices, {lines} shopping lines, {routes} routes. Quit and restart WoW.",
                    &values,
                ),
            )));
        }
        Ok(r)
    }

    /// The addon's data written again, quietly and apart, so the page does
    /// not wait for it (some seconds of work). One turn waits at most: it
    /// begins after the write under way and reads what was decided last.
    fn export_soon(self: &Arc<Self>) {
        let st = self.state();
        if st.demo || !st.auto_sync || !self.addon_installed() || self.export_waits.swap(true, Ordering::SeqCst) {
            return;
        }
        let me = Arc::clone(self);
        std::thread::spawn(move || {
            lower_priority();
            let _turn = me.export_turn.lock().unwrap_or_else(|e| e.into_inner());
            me.export_waits.store(false, Ordering::SeqCst);
            if me.export_addon_data(None, true).is_ok() {
                me.addon_ready(Some((
                    me.t("Dati per l'addon pronti: /reload in gioco.", "Data for the addon ready: /reload in game."),
                    me.t("Dati per l'addon pronti: chiudi e riapri WoW.", "Data for the addon ready: quit and restart WoW."),
                )));
            }
        });
    }

    /// Keeps app and game in step: the addon updated once per launch when
    /// older than the app's; each new save imported, and the addon's data
    /// written back. The app's own work, wherever it is started from: what
    /// fails is said in the status line.
    pub fn check_game(&self) {
        as_own_work(|| self.sync_with_game());
    }

    fn sync_with_game(&self) {
        self.look_for_folder();
        let st = self.state();
        let Some(folder) = st.wow_folder.clone() else { return };
        if st.demo || self.syncing.swap(true, Ordering::Acquire) {
            return;
        }
        let check = {
            let mut at = self.addon_check.lock().unwrap();
            let due = at.is_some_and(|t| Instant::now() >= t);
            if due {
                *at = None;
            }
            due
        };
        if check {
            if let Some(source) = self.host.bundled_addon() {
                let state = addon_state(source.to_string_lossy().into_owned(), folder.clone());
                self.update(|s| s.addon_status = state.clone());
                // (An addon without the world catalogue the app carries is
                // updated too: it gets the catalogue.)
                if state == "outdated" || state == "world_missing" {
                    match self.install_addon(true) {
                        // (Today says /reload loads it, or the restart it
                        // needs: the status line soon speaks of the download.)
                        Ok(_) => {
                            if self.export_addon_data(None, true).is_ok() {
                                self.addon_ready(None);
                            }
                        }
                        // The old one stays in the game: said, and tried
                        // again (a file held open is let go sooner or later).
                        Err(e) => {
                            self.fail(&e, "install");
                            *self.addon_check.lock().unwrap() = Some(Instant::now() + ADDON_RETRY);
                        }
                    }
                }
            } else {
                // Without a bundled addon, whether it is there at all.
                let there = Path::new(&folder).join("Interface").join("AddOns").join("AzerothCapital").join("AzerothCapital.toc").is_file();
                self.update(|s| s.addon_status = if there { "current".into() } else { "missing".into() });
            }
        }
        let ready = st.addon_ready_at;
        if st.auto_sync || ready.is_some() {
            // (A time still to come is of a clock that was ahead: neither a
            // save nor the last one read is waited for until then.)
            let saved = find_saved_variables(folder).iter().filter_map(|p| mtime(Path::new(p))).filter(|t| *t <= now()).max();
            // The game saved after the addon's data was written: it has
            // loaded it (/reload), or loads it at the next login.
            if let Some(t) = saved.filter(|t| ready.is_some_and(|r| *t > r)) {
                self.update(|s| {
                    if s.addon_ready_at.is_some_and(|r| t > r) {
                        s.addon_ready_at = None;
                    }
                });
            }
            let last = self.prefs.lock().unwrap().last_game_sync.filter(|l| *l <= now());
            if let Some(saved) = saved.filter(|t| st.auto_sync && last.map_or(true, |l| *t > l) && now() - *t > 3) {
                // The same file is never retried: a broken one says so once.
                self.prefs.lock().unwrap().last_game_sync = Some(saved);
                self.save_prefs();
                self.update(|s| s.last_game_sync = Some(saved));
                match self.import_game(true) {
                    Ok(_) if self.addon_installed() => {
                        let _ = self.export_addon_data(None, true);
                    }
                    Ok(_) => {}
                    Err(e) => self.fail(&e, "import"),
                }
            }
        }
        self.syncing.store(false, Ordering::Release);
    }

    pub fn set_auto_sync(&self, on: bool) {
        self.prefs.lock().unwrap().auto_sync = on;
        self.save_prefs();
        self.update(|s| s.auto_sync = on);
        if on {
            self.check_game();
        }
    }

    /// The real map of a zone, as an image the window can show (a `data:`
    /// address), or what is missing in words.
    pub fn game_map(&self, map_id: u32) -> Result<Value, ApiError> {
        let Some(folder) = self.state().wow_folder else {
            return ok(serde_json::json!({ "image": null, "note": null }));
        };
        // The storage is the World of Warcraft folder, above `_forever_`.
        let root = Path::new(&folder).parent().map(Path::to_path_buf).unwrap_or_else(|| PathBuf::from(&folder));
        let cache = self.host.data_dir().join("cache").join("maps");
        let _ = std::fs::create_dir_all(&cache);
        let map = self.engine().game_map(root.to_string_lossy().into_owned(), cache.to_string_lossy().into_owned(), map_id)?;
        match map.path {
            Some(p) => {
                let bytes = std::fs::read(&p).map_err(|e| ApiError::invalid(e.to_string()))?;
                ok(serde_json::json!({ "image": format!("data:image/png;base64,{}", base64(&bytes)), "note": null }))
            }
            None => ok(serde_json::json!({ "image": null, "note": self.t(
                "L'addon non ha ancora annotato la mappa di questa zona: entra in gioco con l'addon aggiornato (la legge da solo all'accesso), poi sincronizza.",
                "The addon has not noted this zone's map yet: log in with the updated addon (it reads it by itself at login), then sync.",
            ) })),
        }
    }

    // -------------------------------------------------------------- demo

    pub fn set_demo(&self, on: bool) {
        let dir = self.host.data_dir();
        let path = dir.join(if on { "demo.sqlite" } else { "capital.sqlite" });
        if on {
            // A fresh demo: the database and its journal files, or a new
            // database would read the old one's journal and be malformed.
            // (A file the open demo still holds stays, and is seeded again.)
            for suffix in ["", "-wal", "-shm"] {
                let mut file = path.clone().into_os_string();
                file.push(suffix);
                let _ = std::fs::remove_file(PathBuf::from(file));
            }
        }
        let result = (|| -> Result<(), ApiError> {
            let engine = AzerothEngine::open(path.to_string_lossy().into_owned())?;
            if on {
                if let Some(s) = self.state().settings {
                    engine.save_settings(s)?;
                }
                engine.seed_demo()?;
            }
            *self.engine.write().unwrap() = engine;
            Ok(())
        })();
        match result {
            Ok(()) => {
                // (The character played is of the other database.)
                *self.followed_note.lock().unwrap() = None;
                self.update(|s| {
                    s.demo = on;
                    s.played_market = None;
                });
                self.load_settings();
                self.reload();
                let text = if on {
                    self.t("Demo: mercato fittizio, oggetti inventati.", "Demo: fictional market, invented items.")
                } else {
                    self.t("Dati reali.", "Real data.")
                };
                self.status(text);
            }
            Err(e) => self.fail(&e, ""),
        }
    }

    // ------------------------------------------------ diagnostics, backups

    /// The diagnostics file (the engine writes it, without the secrets the
    /// app holds and without names), saved where the user chooses. Returns
    /// where it went (None: cancelled).
    pub fn save_diagnostics(&self) -> Result<Option<String>, ApiError> {
        let st = self.state();
        let mut secrets: Vec<String> = self.host.channels();
        if let Some(c) = self.host.credentials() {
            secrets.push(c.client_id);
            secrets.push(c.client_secret);
        }
        let context = DiagnosticsContextInfo {
            app_version: st.app_version.clone(),
            app_build: match &st.commit {
                Some(c) => format!("{} · {c}", st.build),
                None => st.build.clone(),
            },
            platform: platform_line(self.host.platform()),
            addon_state: Some(st.addon_status.clone()),
            last_game_sync: st.last_game_sync,
            secrets,
        };
        let text = self.engine().diagnostics_report(context)?;
        let (y, m, d) = civil(now().div_euclid(86_400));
        let name = format!("AzerothCapital-diagnostics-{y:04}{m:02}{d:02}.txt");
        match self.host.pick_save_file(&name) {
            Some(path) => {
                std::fs::write(&path, text).map_err(|e| ApiError::invalid(e.to_string()))?;
                let shown = path.display().to_string();
                self.status(self.tf("Diagnostica salvata in {path}", "Diagnostics saved to {path}", &[("path", &shown)]));
                Ok(Some(shown))
            }
            None => Ok(None),
        }
    }

    /// Puts a copy of the database back and opens it again: the settings,
    /// the pages and the state follow the restored data.
    pub fn restore_backup(&self, name: &str) -> Result<Option<BackupEntryInfo>, ApiError> {
        if self.state().demo {
            return Err(ApiError::invalid(self.t("Esci dalla demo per ripristinare i tuoi dati.", "Leave the demo to restore your data.")));
        }
        let before = self.engine().restore_backup(name.to_string())?;
        // The game's save on disk may be newer than the copy: the next
        // check reads it again.
        self.prefs.lock().unwrap().last_game_sync = None;
        self.save_prefs();
        self.update(|s| s.last_game_sync = None);
        self.load_settings();
        self.schedule_refresh();
        self.reload();
        self.status(match &before {
            Some(_) => self.t("Dati ripristinati dalla copia scelta; quelli di prima sono in una copia a parte.", "Data restored from the copy chosen; the data from before is in a copy of its own."),
            None => self.t("Dati ripristinati dalla copia scelta; il file rovinato resta accanto, nella cartella dell'app.", "Data restored from the copy chosen; the damaged file stays beside it, in the app's folder."),
        });
        Ok(before)
    }

    // ---------------------------------------------------------- settings

    pub fn save_settings(&self, new: AppSettings) -> Result<(), ApiError> {
        let spoken = self.lang();
        self.engine().save_settings(new)?;
        self.load_settings();
        // Sooner when the interval chosen asks for it, never later: another
        // setting does not put the download off.
        let soonest = now() + i64::from(self.minutes_to_refresh()) * 60;
        if self.state().next_refresh_at.map_or(true, |at| at > soonest) {
            self.schedule_refresh();
        }
        // What the status line said is in the language before.
        let words = if self.lang() == spoken { None } else { Some(self.t("Aggiornamento del mercato…", "Refreshing the market…")) };
        self.update(|s| {
            s.revision += 1;
            if let Some(refreshing) = words {
                s.status = if s.busy { refreshing } else { String::new() };
            }
        });
        Ok(())
    }

    pub fn switch_market(&self, m: MarketId) -> Result<(), ApiError> {
        let mut s = self.engine().settings()?;
        s.region = m.region;
        s.ruleset = m.ruleset;
        s.house = m.house;
        self.save_settings(s)?;
        self.refresh(false);
        Ok(())
    }

    // ------------------------------------------------------- credentials

    pub fn save_credentials(&self, id: &str, secret: &str) -> Result<(), ApiError> {
        let c = BattleNetCredentials { client_id: id.trim().to_string(), client_secret: secret.trim().to_string() };
        if !credentials_look_valid(c.clone()) {
            return Err(ApiError::invalid(self.t("ID o segreto non validi.", "Invalid client ID or secret.")));
        }
        self.host.save_credentials(&c).map_err(|e| {
            ApiError::invalid(format!(
                "{} ({e})",
                self.t("Le credenziali non sono state salvate: restano quelle di prima.", "The credentials were not saved: the previous ones are kept.")
            ))
        })?;
        self.engine().clear_session();
        self.update(|s| s.has_credentials = true);
        Ok(())
    }

    pub fn delete_credentials(&self) {
        self.host.delete_credentials();
        self.engine().clear_session();
        self.update(|s| s.has_credentials = false);
    }

    /// Battle.net's login in the browser; every character of the account
    /// imported when the browser comes back (at most five minutes).
    pub fn link_battlenet(&self) -> Result<ProfileSync, ApiError> {
        let c = self.host.credentials().ok_or_else(|| ApiError::invalid(self.t("Salva prima le credenziali Battle.net.", "Save your Battle.net credentials first.")))?;
        if self.state().linking_battlenet {
            return Err(ApiError::invalid(self.t("Collegamento già in corso.", "Already linking.")));
        }
        self.link_stopped.store(false, Ordering::SeqCst);
        self.update(|s| s.linking_battlenet = true);
        let engine = self.engine();
        let region = self.state().market.region;
        let result = (|| -> Result<ProfileSync, ApiError> {
            let url = engine.begin_battlenet_link(region, c)?;
            if !url.starts_with("https://oauth.battle.net/") {
                engine.cancel_battlenet_link();
                return Err(ApiError::invalid("unexpected login address"));
            }
            self.host.open_url(&url).map_err(ApiError::invalid)?;
            self.status(self.t("Accedi a Battle.net nel browser…", "Log in to Battle.net in your browser…"));
            Ok(engine.complete_battlenet_link(300)?)
        })();
        self.update(|s| s.linking_battlenet = false);
        match &result {
            Ok(r) => {
                let text = self.tf(
                    "Account collegato: {characters} personaggi ({added} nuovi), {recipes} ricette note.",
                    "Account linked: {characters} characters ({added} new), {recipes} known recipes.",
                    &[("characters", &r.account_characters), ("added", &r.added), ("recipes", &r.known_recipes)],
                );
                self.update(|s| {
                    s.status = text;
                    s.error = None;
                });
            }
            Err(_) => self.status(self.t("Collegamento non completato.", "Link not completed.")),
        }
        self.reload();
        // Stopped by the player: the status says so, it is no failure.
        if self.link_stopped.swap(false, Ordering::SeqCst) && result.is_err() {
            return Ok(ProfileSync { account_characters: 0, added: 0, updated: 0, hidden: 0, known_recipes: 0 });
        }
        result
    }

    pub fn cancel_link(&self) {
        self.link_stopped.store(self.state().linking_battlenet, Ordering::SeqCst);
        self.engine().cancel_battlenet_link();
    }

    pub fn sync_profiles(&self) -> Result<Option<ProfileSync>, ApiError> {
        let c = self.host.credentials().ok_or_else(|| ApiError::invalid(self.t("Salva prima le credenziali Battle.net.", "Save your Battle.net credentials first.")))?;
        let region = self.state().market.region;
        let r = self.engine().sync_profiles(region, c, true)?;
        if let Some(r) = &r {
            let mut text = self.tf("Profili aggiornati: {characters} personaggi, {recipes} ricette note.", "Profiles refreshed: {characters} characters, {recipes} known recipes.", &[("characters", &r.updated), ("recipes", &r.known_recipes)]);
            if r.hidden > 0 {
                text += &self.tf(" {n} senza profilo pubblico (sotto il livello 10 o nascosti).", " {n} without a public profile (below level 10 or hidden).", &[("n", &r.hidden)]);
            }
            self.update(|s| {
                s.status = text;
                s.error = None;
            });
        }
        self.reload();
        Ok(r)
    }

    /// The Adventure Guide now (the Atlas's button).
    pub fn refresh_journal(&self) -> Result<Option<u32>, ApiError> {
        let c = self.host.credentials().ok_or_else(|| ApiError::invalid(self.t("Salva prima le credenziali Battle.net.", "Save your Battle.net credentials first.")))?;
        self.status(self.t("Scarico dungeon e incursioni da Battle.net…", "Downloading dungeons and raids from Battle.net…"));
        let region = self.state().market.region;
        let n = self.engine().refresh_journal(region, c, true)?;
        if let Some(n) = n {
            let text = self.tf("{n} dungeon e incursioni ufficiali scaricati.", "{n} official dungeons and raids downloaded.", &[("n", &n)]);
            self.status(text);
        }
        self.reload();
        Ok(n)
    }

    // ----------------------------------------------------------- updates

    /// The latest release against this app; remembered when newer.
    pub fn check_update(&self) -> Result<UpdateInfo, ApiError> {
        let u = self.engine().check_update(env!("CARGO_PKG_VERSION").to_string())?;
        let installable = self.host.installer_name().is_some_and(|n| u.files.iter().any(|f| f == n));
        let show = (u.newer && installable).then(|| u.clone());
        self.update(|s| s.update = show);
        Ok(u)
    }

    /// Downloads the latest installer, checks it against the release's
    /// fingerprints, starts it and closes the app.
    pub fn install_update(&self) -> Result<(), ApiError> {
        let name = self.host.installer_name().ok_or_else(|| ApiError::invalid(self.t("Aggiornamento automatico non disponibile qui.", "Automatic update not available here.")))?;
        if self.state().updating {
            return Ok(());
        }
        self.update(|s| s.updating = true);
        // The installer of this version first, kept for going back to it
        // if the new one fails; an update goes on without it (a version
        // whose release lacks it), and the error is logged.
        if !self.state().demo {
            self.status(self.t("Conservo questa versione per poterci tornare…", "Keeping this version to be able to go back to it…"));
            if let Err(e) = self.engine().keep_for_rollback(env!("CARGO_PKG_VERSION").to_string(), name.to_string()) {
                let _ = self.engine().log_error(format!("keeping {} for going back: {e}", env!("CARGO_PKG_VERSION")));
            }
        }
        self.status(self.t("Scarico l'aggiornamento e ne verifico l'impronta…", "Downloading the update and checking its fingerprint…"));
        let dir = self.host.data_dir().join("updates");
        let result = self
            .engine()
            .download_update(name.to_string(), dir.to_string_lossy().into_owned())
            .map_err(ApiError::from)
            .and_then(|path| self.host.run_installer(Path::new(&path)).map_err(ApiError::invalid));
        if let Err(e) = &result {
            self.update(|s| s.updating = false);
            self.status(self.t("Aggiornamento non riuscito.", "Update failed."));
            self.fail(e, "update");
        }
        result
    }

    /// The window has shown its first page: this version started fully.
    /// Its failed launches are forgotten, and what going back to the
    /// version before does is read for Settings › About.
    pub fn started(&self) {
        let engine = self.engine();
        if let Err(e) = engine.launch_healthy(env!("CARGO_PKG_VERSION").to_string()) {
            let _ = engine.log_error(format!("launch noted: {e}"));
        }
        self.load_rollback();
    }

    fn load_rollback(&self) {
        // The demo's database is not the one going back would set back.
        let plan = if self.state().demo { None } else { self.engine().rollback_plan(env!("CARGO_PKG_VERSION").to_string()).ok().flatten() };
        self.update(|s| s.rollback = plan);
    }

    /// Goes back to the version this one was updated from: its installer
    /// (kept, or downloaded and checked against its release's list), the
    /// data set back when that version cannot read it as it is (the data
    /// now stays in a copy); then the installer starts and the app closes.
    pub fn go_back(&self) -> Result<(), ApiError> {
        let name = self.host.installer_name().ok_or_else(|| ApiError::invalid(self.t("Aggiornamento automatico non disponibile qui.", "Automatic update not available here.")))?;
        let st = self.state();
        if st.demo {
            return Err(ApiError::invalid(self.t("Esci dalla demo per tornare alla versione precedente.", "Leave the demo to go back to the previous version.")));
        }
        if st.updating {
            return Ok(());
        }
        let plan = self.engine().rollback_plan(env!("CARGO_PKG_VERSION").to_string())?.ok_or_else(|| ApiError::invalid(self.t("Non c'è una versione precedente a cui tornare.", "There is no previous version to go back to.")))?;
        if plan.data == "impossible" {
            return Err(ApiError::invalid(self.tf(
                "La versione {previous} non sa leggere i tuoi dati come sono ora e non resta una copia che sappia leggere: non si torna indietro.",
                "Version {previous} cannot read your data as it is now and no copy it can read is left: going back is not possible.",
                &[("previous", &plan.previous)],
            )));
        }
        self.update(|s| s.updating = true);
        self.status(self.tf("Preparo la versione {previous}…", "Preparing version {previous}…", &[("previous", &plan.previous)]));
        let result = self
            .engine()
            .prepare_rollback(env!("CARGO_PKG_VERSION").to_string(), name.to_string())
            .map_err(ApiError::from)
            .and_then(|path| {
                // The data may now be the older version's: nothing more
                // runs on it here.
                self.stop();
                self.host.run_installer(Path::new(&path)).map_err(ApiError::invalid)
            });
        if let Err(e) = &result {
            self.update(|s| s.updating = false);
            self.status(self.t("Ritorno alla versione precedente non riuscito.", "Going back to the previous version failed."));
            self.fail(e, "update");
        }
        result
    }

    // ---------------------------------------------------------- channels

    /// Replaces every saved channel with these (none: all removed).
    pub fn save_channels(&self, urls: &[String]) -> Result<(), ApiError> {
        let clean: Vec<String> = urls.iter().map(|u| u.trim().to_string()).filter(|u| !u.is_empty()).collect();
        if !clean.iter().all(|u| notification_channel_valid(u.clone())) {
            return Err(ApiError::invalid(self.t("Indirizzo non valido: usa un webhook Discord o https://ntfy.sh/argomento.", "Invalid address: use a Discord webhook or https://ntfy.sh/topic.")));
        }
        self.host.save_channels(&clean).map_err(ApiError::invalid)
    }

    /// The saved channels as the window may see them: the kind and a
    /// masked address (the address itself never leaves this layer).
    pub fn saved_channels(&self) -> Vec<SavedChannel> {
        self.host.channels().iter().map(|u| SavedChannel { kind: channel_kind(u).into(), masked: mask_channel(u) }).collect()
    }

    /// Saves a Discord webhook, an ntfy topic or both, each in place of the
    /// saved one of its kind: a channel left empty keeps what is saved.
    pub fn update_channels(&self, discord: Option<&str>, ntfy: Option<&str>) -> Result<Vec<SavedChannel>, ApiError> {
        let given = |u: Option<&str>| u.map(str::trim).filter(|u| !u.is_empty()).map(str::to_string);
        let fresh: Vec<(&str, String)> = [("discord", given(discord)), ("ntfy", given(ntfy))].into_iter().filter_map(|(k, u)| u.map(|u| (k, u))).collect();
        if fresh.is_empty() {
            return Err(ApiError::invalid(self.t("Scrivi prima un indirizzo.", "Type an address first.")));
        }
        for (kind, url) in &fresh {
            if channel_kind(url) != *kind || !notification_channel_valid(url.clone()) {
                return Err(ApiError::invalid(if *kind == "discord" {
                    self.t("Webhook non valido: usa un indirizzo https://discord.com/api/webhooks/….", "Invalid webhook: use a https://discord.com/api/webhooks/… address.")
                } else {
                    self.t("Argomento non valido: usa un indirizzo https://ntfy.sh/argomento.", "Invalid topic: use a https://ntfy.sh/topic address.")
                }));
            }
        }
        let mut urls: Vec<String> = self.host.channels().into_iter().filter(|u| !fresh.iter().any(|(k, _)| channel_kind(u) == *k)).collect();
        urls.extend(fresh.into_iter().map(|(_, u)| u));
        self.host.save_channels(&urls).map_err(ApiError::invalid)?;
        Ok(self.saved_channels())
    }

    pub fn test_channel(&self, url: &str) -> Result<(), ApiError> {
        let url = url.trim().to_string();
        if !notification_channel_valid(url.clone()) {
            return Err(ApiError::invalid(self.t("Indirizzo non valido.", "Invalid address.")));
        }
        self.engine().test_notification_channel(url)?;
        let lang = self.lang();
        self.update(|s| {
            s.status = capital_ffi::i18n::text(&lang, "Messaggio di prova inviato.", "Test message sent.");
            s.error = None;
        });
        Ok(())
    }

    // -------------------------------------------------------------- calls

    /// A call from the window: the app's own (`app.…`) or the engine's.
    /// What fails comes back in plain words, its technical text apart.
    pub fn call(self: &Arc<Self>, method: &str, args: &Value) -> Result<Value, ApiError> {
        self.answer(method, args).map_err(|e| self.explain(e, doing_of(method)))
    }

    fn answer(self: &Arc<Self>, method: &str, args: &Value) -> Result<Value, ApiError> {
        if let Some(name) = method.strip_prefix("app.") {
            return self.app_call(name, args);
        }
        let engine = self.engine();
        if let Some(r) = crate::generated::engine_call(&engine, method, args) {
            // The goal lives in the settings: the app's copy follows it, or
            // a later save from the window would write the old goal back.
            if method == "set_goal" && r.is_ok() {
                self.load_settings();
            }
            // What is decided in the window (a goal from nothing, a move
            // skipped, an item never offered) reaches the game at its next
            // /reload.
            if matches!(method, "set_zero_goal" | "set_item_goal" | "clear_zero_goal" | "skip_move" | "set_item_excluded") && r.is_ok() {
                self.export_soon();
            }
            return r;
        }
        if let Some(r) = crate::generated::free_call(method, args) {
            return r;
        }
        Err(ApiError { kind: "unknown_call".into(), message: format!("unknown call `{method}`"), detail: None })
    }

    fn app_call(&self, name: &str, args: &Value) -> Result<Value, ApiError> {
        match name {
            "state" => ok(self.state()),
            "wait_state" => {
                let since: u64 = arg(args, "since")?;
                let ms: Option<u64> = arg(args, "timeout_ms")?;
                ok(self.wait_state(since, Duration::from_millis(ms.unwrap_or(25_000).min(60_000))))
            }
            "refresh" => {
                self.refresh(arg::<Option<bool>>(args, "force")?.unwrap_or(false));
                ok(self.state())
            }
            "reload" => {
                self.reload();
                ok(())
            }
            "clear_error" => {
                self.update(|s| s.error = None);
                ok(())
            }
            "dismiss_addon_ready" => {
                self.update(|s| s.addon_ready_at = None);
                ok(())
            }
            "dismiss_restart" => {
                self.prefs.lock().unwrap().game_restart_needed = false;
                self.save_prefs();
                self.update(|s| s.game_restart_needed = false);
                ok(())
            }
            "dismiss_onboarding" => {
                self.update(|s| s.show_onboarding = false);
                ok(())
            }
            "set_game_folder" => ok(self.set_game_folder(&arg::<String>(args, "path")?)?),
            "detect_game_folder" => ok(self.detect_game_folder()),
            "import_game" => ok(self.import_game(false)?),
            "install_addon" => ok(self.install_addon(false)?),
            // `quiet`: what a page writes by itself after a choice, for the
            // house played last, whatever house the window shows.
            "export_addon_data" => ok(self.export_addon_data(arg(args, "character_id")?, arg::<Option<bool>>(args, "quiet")?.unwrap_or(false))?),
            "set_auto_sync" => {
                self.set_auto_sync(arg(args, "on")?);
                ok(())
            }
            // The window knows the computer's time zone: the hours in the
            // engine's sentences follow it from the next reading.
            "set_clock" => {
                crate::engine::set_clock(arg(args, "stretches")?);
                self.update(|s| s.revision += 1);
                ok(())
            }
            "game_map" => self.game_map(arg(args, "map_id")?),
            "set_demo" => {
                self.set_demo(arg(args, "on")?);
                ok(())
            }
            "save_settings" => ok(self.save_settings(arg(args, "settings")?)?),
            "switch_market" => ok(self.switch_market(arg(args, "market")?)?),
            "save_credentials" => ok(self.save_credentials(&arg::<String>(args, "client_id")?, &arg::<String>(args, "client_secret")?)?),
            "delete_credentials" => {
                self.delete_credentials();
                ok(())
            }
            "credentials_id" => ok(self.host.credentials().map(|c| c.client_id)),
            "link_battlenet" => ok(self.link_battlenet()?),
            "cancel_link" => {
                self.cancel_link();
                ok(())
            }
            "sync_profiles" => ok(self.sync_profiles()?),
            "refresh_journal" => ok(self.refresh_journal()?),
            "channels" => ok(self.host.channels().len()),
            "saved_channels" => ok(self.saved_channels()),
            "save_channels" => ok(self.save_channels(&arg::<Vec<String>>(args, "urls")?)?),
            "update_channels" => ok(self.update_channels(arg::<Option<String>>(args, "discord")?.as_deref(), arg::<Option<String>>(args, "ntfy")?.as_deref())?),
            "test_channel" => ok(self.test_channel(&arg::<String>(args, "url")?)?),
            "set_autostart" => {
                let on: bool = arg(args, "on")?;
                self.host.set_autostart(on).map_err(ApiError::invalid)?;
                let now_on = self.host.autostart();
                self.update(|s| s.autostart = now_on);
                ok(())
            }
            "open_url" => {
                let url: String = arg(args, "url")?;
                if !url.starts_with("https://") || url.len() > 2_000 || url.chars().any(char::is_control) {
                    return Err(ApiError::invalid("only https addresses open"));
                }
                ok(self.host.open_url(&url).map_err(ApiError::invalid)?)
            }
            "check_update" => ok(self.check_update()?),
            "install_update" => ok(self.install_update()?),
            "started" => {
                self.started();
                ok(())
            }
            "go_back" => ok(self.go_back()?),
            "maintenance" => {
                let removed = self.engine().maintenance()?;
                self.reload();
                ok(removed)
            }
            "show_data_folder" => {
                let dir = self.host.data_dir();
                ok(self.host.open_path(&dir).map_err(ApiError::invalid)?)
            }
            "show_backups_folder" => {
                let dir = self.host.data_dir().join("backups");
                std::fs::create_dir_all(&dir).map_err(|e| ApiError::invalid(e.to_string()))?;
                ok(self.host.open_path(&dir).map_err(ApiError::invalid)?)
            }
            "save_diagnostics" => ok(self.save_diagnostics()?),
            "restore_backup" => ok(self.restore_backup(&arg::<String>(args, "name")?)?),
            "choose_game_folder" => {
                // The folder picker opens on the game where it usually is.
                let st = self.state();
                let current = st.wow_folder.or(st.folder_away).or_else(detect_wow_install);
                let title = self.t("Scegli la cartella World of Warcraft (o _forever_ al suo interno)", "Choose the World of Warcraft folder (or _forever_ inside it)");
                match self.host.pick_folder(&title, current.as_deref().map(Path::new)) {
                    Some(p) => {
                        self.set_game_folder(&p.to_string_lossy())?;
                        ok(true)
                    }
                    None => ok(false),
                }
            }
            "save_text" => {
                // Text exports (CSV) to a file the user names in the system's
                // save dialog: the window never names a path itself.
                let name: String = arg(args, "name")?;
                let text: String = arg(args, "text")?;
                let clean: String = name.chars().filter(|c| c.is_alphanumeric() || matches!(c, '-' | '_' | '.' | ' ')).take(80).collect();
                let lower = clean.to_ascii_lowercase();
                if !(lower.ends_with(".csv") || lower.ends_with(".txt")) {
                    return Err(ApiError::invalid("only .csv and .txt files are saved"));
                }
                match self.host.pick_save_file(&clean) {
                    Some(path) => {
                        std::fs::write(&path, text).map_err(|e| ApiError::invalid(e.to_string()))?;
                        ok(true)
                    }
                    None => ok(false),
                }
            }
            _ => Err(ApiError { kind: "unknown_call".into(), message: format!("unknown call `app.{name}`"), detail: None }),
        }
    }
}

/// The game's folder as it stands: there, or chosen and not there now.
fn folder_now(chosen: Option<&str>) -> (Option<String>, Option<String>) {
    match chosen.map(str::trim).filter(|p| !p.is_empty()).map(str::to_string) {
        Some(p) if looks_like_wow_install(p.clone()) => (Some(p), None),
        away => (None, away),
    }
}

/// The system, for the diagnostics: "windows 10.0.22631 (x86_64)".
fn platform_line(platform: &str) -> String {
    let version = os_version();
    let arch = std::env::consts::ARCH;
    match version {
        Some(v) => format!("{platform} {v} ({arch})"),
        None => format!("{platform} ({arch})"),
    }
}

/// The system's version, where it is cheap to read: on Windows, what `ver`
/// says ("10.0.22631.4602"; 22000 and later is Windows 11).
#[cfg(windows)]
fn os_version() -> Option<String> {
    use std::os::windows::process::CommandExt;
    let out = std::process::Command::new("cmd").args(["/C", "ver"]).creation_flags(0x0800_0000).output().ok()?;
    let text = String::from_utf8_lossy(&out.stdout);
    let start = text.find(|c: char| c.is_ascii_digit())?;
    let version: String = text[start..].chars().take_while(|c| c.is_ascii_digit() || *c == '.').collect();
    (!version.is_empty()).then_some(version)
}

#[cfg(not(windows))]
fn os_version() -> Option<String> {
    None
}

/// (year, month, day) of a day number (H. Hinnant).
fn civil(days: i64) -> (i64, i64, i64) {
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    (yoe + era * 400 + i64::from(m <= 2), m, d)
}

/// A saved notification channel as the window sees it.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct SavedChannel {
    /// `discord`, `ntfy` or `other`.
    pub kind: String,
    /// The address with its secret part hidden: `discord.com/api/webhooks/…x9Kq`.
    pub masked: String,
}

const DISCORD_PREFIXES: [&str; 2] = ["https://discord.com/api/webhooks/", "https://discordapp.com/api/webhooks/"];
const NTFY_PREFIX: &str = "https://ntfy.sh/";

/// `discord`, `ntfy` or `other`, from the address.
fn channel_kind(url: &str) -> &'static str {
    let u = url.trim();
    if DISCORD_PREFIXES.iter().any(|p| u.starts_with(p)) {
        "discord"
    } else if u.starts_with(NTFY_PREFIX) {
        "ntfy"
    } else {
        "other"
    }
}

/// The public start of an address and at most the last four characters of
/// its secret part (fewer when the secret is short), never the rest.
fn mask_channel(url: &str) -> String {
    let u = url.trim().trim_end_matches('/');
    let (shown, secret) = match DISCORD_PREFIXES.iter().find(|p| u.starts_with(*p)) {
        Some(p) => ("discord.com/api/webhooks/", &u[p.len()..]),
        None if u.starts_with(NTFY_PREFIX) => ("ntfy.sh/", &u[NTFY_PREFIX.len()..]),
        None => (u.split("://").nth(1).and_then(|r| r.split('/').next()).unwrap_or(""), u),
    };
    let chars: Vec<char> = secret.chars().collect();
    let tail = match chars.len() {
        n if n >= 16 => 4,
        n if n >= 8 => 2,
        _ => 0,
    };
    let end: String = chars[chars.len() - tail..].iter().collect();
    format!("{}{}…{}", shown, if shown.ends_with('/') || shown.is_empty() { "" } else { "/" }, end)
}

/// Standard base64, for images handed to the window.
fn base64(bytes: &[u8]) -> String {
    const T: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for chunk in bytes.chunks(3) {
        let b = [chunk[0], *chunk.get(1).unwrap_or(&0), *chunk.get(2).unwrap_or(&0)];
        let n = (u32::from(b[0]) << 16) | (u32::from(b[1]) << 8) | u32::from(b[2]);
        out.push(T[(n >> 18) as usize & 63] as char);
        out.push(T[(n >> 12) as usize & 63] as char);
        out.push(if chunk.len() > 1 { T[(n >> 6) as usize & 63] as char } else { '=' });
        out.push(if chunk.len() > 2 { T[n as usize & 63] as char } else { '=' });
    }
    out
}

/// The timers' thread (the game every ten seconds, prices on their interval)
/// runs below normal priority: its bursts, an import after a logout or a
/// price refresh, never take time from the game. The window's own calls
/// keep their priority.
fn lower_priority() {
    #[cfg(windows)]
    // SAFETY: GetCurrentThread returns a pseudo-handle for the calling
    // thread, valid for this call; SetThreadPriority only changes its
    // scheduling priority.
    unsafe {
        use windows_sys::Win32::System::Threading::{GetCurrentThread, SetThreadPriority, THREAD_PRIORITY_BELOW_NORMAL};
        SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_BELOW_NORMAL);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn base64_matches_the_standard() {
        assert_eq!(base64(b""), "");
        assert_eq!(base64(b"f"), "Zg==");
        assert_eq!(base64(b"fo"), "Zm8=");
        assert_eq!(base64(b"foo"), "Zm9v");
        assert_eq!(base64(b"foobar"), "Zm9vYmFy");
    }

    #[test]
    fn a_failed_download_is_tried_sooner_never_later_than_the_interval() {
        let waits = |interval| [0, 1, 2, 3, 4, 5, 6, 99].map(|failures| minutes_to_refresh(interval, failures));
        assert_eq!(waits(60), [60, 5, 10, 20, 40, 60, 60, 60]);
        assert_eq!(waits(15), [15, 5, 10, 15, 15, 15, 15, 15]);
        assert_eq!(waits(24 * 60), [1440, 5, 10, 20, 40, 80, 160, 1440]);
        assert_eq!(minutes_to_refresh(0, 0), 15);
    }

    #[test]
    fn channels_are_told_apart_and_masked() {
        let discord = "https://discord.com/api/webhooks/123456789012345678/AbCdEfGhIjKlMnOpQrStUvWx-yz_0123";
        let ntfy = "https://ntfy.sh/my-long-secret-topic-42";
        assert_eq!(channel_kind(discord), "discord");
        assert_eq!(channel_kind("https://discordapp.com/api/webhooks/1/2"), "discord");
        assert_eq!(channel_kind(ntfy), "ntfy");
        assert_eq!(channel_kind("https://example.com/hook"), "other");
        assert_eq!(mask_channel(discord), "discord.com/api/webhooks/…0123");
        assert_eq!(mask_channel(ntfy), "ntfy.sh/…c-42");
        // A short secret shows less of itself, or nothing.
        assert_eq!(mask_channel("https://ntfy.sh/abcdefgh"), "ntfy.sh/…gh");
        assert_eq!(mask_channel("https://ntfy.sh/abc"), "ntfy.sh/…");
        assert_eq!(mask_channel("https://example.com/hook/secret-path-value"), "example.com/…alue");
        for m in [mask_channel(discord), mask_channel(ntfy)] {
            assert!(!m.contains("AbCdEf") && !m.contains("secret") && !m.contains("123456789012345678"), "{m}");
        }
    }
}
