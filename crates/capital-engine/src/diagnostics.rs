//! What the user can hand over when something goes wrong: one text file
//! the engine writes and the apps save where the user chooses.
//!
//! It holds what helps a diagnosis: the versions, the system, the
//! settings that shape the figures, the counts of the store, the last
//! refreshes and errors, the market data's freshness, the addon's
//! self-test and its last `/ac perf` report. It never holds a secret or
//! anything personal:
//!
//!   * it is written from chosen fields only, never a dump: no Battle.net
//!     key, token or link, no notification address, no game folder path;
//!   * then a pass over the whole text takes out what may still have
//!     slipped in through an error's words: the exact secrets the app
//!     holds (it passes them, they are never written), every web address
//!     (webhooks, the feedback form's address, any link with a token),
//!     e-mail addresses, long keys and tokens;
//!   * the characters' names become "Character 1", "Character 2"… (by
//!     their id, the same number every time), their ids "Player-…", the
//!     game account folders "Account 1"…, the game's folder "[game
//!     folder]", the app's data folder "[data folder]", the user's home
//!     folder "~".
//!
//! Also here: the app's own small error log (the last [`ERRORS_KEPT`],
//! rotating) and the copies of the database (backups, restore).

use std::collections::BTreeMap;

use capital_core::{Timestamp, DAY};
use capital_store::{BackupInfo, BackupKind};
use serde::{Deserialize, Serialize};

use crate::i18n::tr;
use crate::{Engine, Result};

/// Setting: the app's error log (JSON, oldest first).
const ERRORS_KEY: &str = "app.errors";
/// Setting: why the last copy of the day could not be made (`damaged`,
/// `refused`; none: it was made).
pub(crate) const NO_BACKUP_KEY: &str = "backup.failed";
/// Errors kept; the oldest goes first.
pub const ERRORS_KEPT: usize = 30;
/// An error's text kept, at most (characters).
const ERROR_TEXT: usize = 400;

/// One error the app logged.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct LoggedError {
    pub at: Timestamp,
    pub message: String,
    /// How many times in a row the same message came.
    #[serde(default = "one")]
    pub count: u32,
}

fn one() -> u32 {
    1
}

/// What the app knows and the engine does not, for the diagnostics.
#[derive(Clone, Debug, Default)]
pub struct DiagnosticsContext {
    pub app_version: String,
    /// The build ("123 · abc1234", "dev").
    pub app_build: String,
    /// The system: "macOS 14.5 (arm64)", "Windows 10.0.22631 (x86_64)".
    pub platform: String,
    /// The addon installed against the app's: `current`, `outdated`,
    /// `missing`… (None: unknown).
    pub addon_state: Option<String>,
    /// The last import of the game's saves.
    pub last_game_sync: Option<Timestamp>,
    /// Values that must never appear (the credentials and notification
    /// addresses the app holds): taken out wherever they show up.
    pub secrets: Vec<String>,
}

// ------------------------------------------------------------ error log

impl Engine {
    /// Logs an error the app met (shown to the user, or not): the last
    /// [`ERRORS_KEPT`] are kept for the diagnostics. The same message again
    /// counts on its line.
    pub fn log_error(&self, message: &str, now: Timestamp) -> Result<()> {
        let text: String = message.chars().filter(|c| !c.is_control() || *c == ' ').take(ERROR_TEXT).collect();
        let text = text.trim().to_string();
        if text.is_empty() {
            return Ok(());
        }
        let db = self.db();
        let mut log: Vec<LoggedError> = db.setting(ERRORS_KEY)?.and_then(|v| serde_json::from_str(&v).ok()).unwrap_or_default();
        match log.last_mut() {
            Some(last) if last.message == text => {
                last.count = last.count.saturating_add(1);
                last.at = now;
            }
            _ => log.push(LoggedError { at: now, message: text, count: 1 }),
        }
        let excess = log.len().saturating_sub(ERRORS_KEPT);
        log.drain(..excess);
        db.set_setting(ERRORS_KEY, &serde_json::to_string(&log).unwrap_or_default())?;
        Ok(())
    }

    /// The errors logged, newest first.
    pub fn logged_errors(&self) -> Result<Vec<LoggedError>> {
        let mut log: Vec<LoggedError> = self.db().setting(ERRORS_KEY)?.and_then(|v| serde_json::from_str(&v).ok()).unwrap_or_default();
        log.reverse();
        Ok(log)
    }

    // ------------------------------------------------------------ backups

    /// The copies of the database kept beside it, newest first.
    pub fn backups(&self) -> Vec<BackupInfo> {
        self.db().backups()
    }

    /// The last copy of the day could not be made: said among the alerts,
    /// with what to do.
    pub(crate) fn backup_alert(&self) -> Result<Option<crate::Alert>> {
        let Some(why) = self.db().setting(NO_BACKUP_KEY)? else { return Ok(None) };
        let s = self.settings()?;
        let detail = if why == "damaged" {
            tr(&s, "Il file dei dati è rovinato in un punto. Rimetti una copia in Impostazioni › Dati: il file di adesso resta accanto.", "The data file is damaged in one place. Put back a copy in Settings › Data: the file as it is now stays beside it.")
        } else {
            tr(&s, "Il disco potrebbe essere pieno. Libera spazio, poi premi Copia adesso in Impostazioni › Dati.", "The disk may be full. Free some space, then press Back up now in Settings › Data.")
        };
        Ok(Some(crate::Alert { kind: crate::AlertKind::NoBackup, item_id: None, title: tr(&s, "La copia dei dati di oggi non è riuscita", "Today's copy of your data did not work"), detail, price: None, reference: None, severity: 3 }))
    }

    /// Copies the database now (Settings › Data).
    pub fn backup_now(&self, now: Timestamp) -> Result<Option<BackupInfo>> {
        let copy = self.db().backup(BackupKind::Manual, now)?;
        self.db().delete_setting(NO_BACKUP_KEY)?;
        Ok(copy)
    }

    /// The copy of the day, when none is newer than a day (done with the
    /// maintenance, at launch and once a day).
    pub fn daily_backup(&self, now: Timestamp) -> Result<Option<BackupInfo>> {
        Ok(self.db().daily_backup(now)?)
    }

    /// Puts a copy back in place of the data and opens the database again
    /// on it. The data as it was is copied first: returns that copy (the
    /// way back; None when it is damaged and is set aside as it is).
    ///
    /// What the player answered on sharing results is not data that goes
    /// back in time: a "no" given after the copy was made stays a "no", and
    /// a deletion still to be confirmed by the site goes on being asked.
    pub fn restore_backup(&self, name: &str, now: Timestamp) -> Result<Option<BackupInfo>> {
        let refused = self.share_refusal();
        let before = self.db().restore_backup(name, now)?;
        self.keep_share_refusal(refused)?;
        // (A copy made right after one that failed says so inside it.)
        self.db().delete_setting(NO_BACKUP_KEY)?;
        // Anything kept from the data that was replaced goes.
        self.clear_session();
        Ok(before)
    }

    // -------------------------------------------------------- diagnostics

    /// The diagnostics as text (see the module): what to attach to a
    /// report.
    pub fn diagnostics_report(&self, ctx: &DiagnosticsContext, now: Timestamp) -> Result<String> {
        let settings = self.settings()?;
        let market = settings.market();
        let addon = self.addon_diagnostics()?;
        let errors = self.logged_errors()?;
        let backups = self.backups();
        let db = self.db();
        let stats = db.stats()?;
        let schema = db.schema_version()?;
        let size = db.size_bytes().unwrap_or(0);
        let data_dir = db.path().and_then(|p| p.parent()).map(|p| p.display().to_string());
        let characters = db.characters()?;
        let (first, last, days) = db.history_days(&market)?;
        let snapshots = db.snapshot_infos()?;
        let fetches = db.fetch_logs()?;
        drop(db);

        let mut out = String::new();
        let mut line = |s: String| {
            out.push_str(&s);
            out.push('\n');
        };
        line("Azeroth Capital diagnostics".into());
        line(format!("Written {}", when(now)));
        line("No secrets and nothing personal: no keys, tokens or web addresses; characters and game account folders are replaced by placeholders (Character 1, Account 1).".into());

        line(String::new());
        line("== App".into());
        line(format!("Version: {} (build {})", ctx.app_version, ctx.app_build));
        line(format!("Engine: {}", env!("CARGO_PKG_VERSION")));
        line(format!("System: {}", ctx.platform));
        line(format!(
            "Language: {}{} · Level of detail: {}",
            settings.language,
            if settings.language_auto { " (automatic)" } else { "" },
            settings.detail_mode
        ));
        line(format!("Market: {} / {} / {}", market.region.as_str(), market.ruleset, market.house.as_str()));
        line(format!(
            "Price source: {} · Refresh every {} min · History kept {} days · Measured sales (tk): {} · Notifications: {}",
            match settings.source {
                crate::SourcePreference::Auto => "automatic",
                crate::SourcePreference::Blizzard => "blizzard",
                crate::SourcePreference::Umbral => "umbral",
            },
            settings.refresh_interval_minutes,
            settings.history_days,
            on_off(settings.tk_sales),
            on_off(settings.notifications)
        ));
        line(format!(
            "Game folder: {} · Addon: {}",
            match &settings.wow_path {
                Some(p) if crate::wow::looks_like_install(std::path::Path::new(p)) => "set",
                Some(_) => "set, not found",
                None => "not set",
            },
            ctx.addon_state.as_deref().unwrap_or("unknown")
        ));
        line(format!("Database: schema {schema} · {:.1} MB", size as f64 / 1_048_576.0));
        match backups.first() {
            Some(b) => line(format!("Backups: {} kept · newest {} ({}, schema {})", backups.len(), when(b.at), b.kind.as_str(), b.schema)),
            None => line("Backups: none yet".into()),
        }

        line(String::new());
        line("== Data".into());
        line(stats.iter().map(|(t, n)| format!("{t} {n}")).collect::<Vec<_>>().join(" · "));
        let playable: Vec<_> = characters.iter().filter(|c| !c.profile_only()).collect();
        line(format!("Characters: {} ({} from the game, {} from Battle.net only)", characters.len(), playable.len(), characters.len() - playable.len()));
        match (first, last) {
            (Some(f), Some(l)) => line(format!("History of {}: {days} days with prices, from {} to {}", market.id(), day(f), day(l))),
            _ => line(format!("History of {}: none", market.id())),
        }
        line(format!("Last game import: {}", ctx.last_game_sync.map(|t| ago(t, now)).unwrap_or_else(|| "never".into())));

        line(String::new());
        line(format!("== Market data's freshness ({})", market.id()));
        let mut newest: BTreeMap<String, &capital_store::SnapshotInfo> = BTreeMap::new();
        for s in snapshots.iter().filter(|s| s.market == market.id()) {
            let e = newest.entry(s.source.as_str().to_string()).or_insert(s);
            if s.taken_at > e.taken_at {
                *e = s;
            }
        }
        if newest.is_empty() {
            line("No prices for this market yet.".into());
        }
        for (source, s) in &newest {
            line(format!("{source}: prices of {} ({}), fetched {}, {} items", when(s.taken_at), ago(s.taken_at, now), ago(s.fetched_at, now), s.quote_count));
        }
        let others = snapshots.iter().filter(|s| s.market != market.id()).map(|s| s.market.as_str()).collect::<std::collections::BTreeSet<_>>();
        if !others.is_empty() {
            line(format!("Other markets with prices: {}", others.into_iter().collect::<Vec<_>>().join(", ")));
        }

        line(String::new());
        line("== Last downloads".into());
        if fetches.is_empty() {
            line("None yet.".into());
        }
        for (source, key, f) in fetches.iter().take(15) {
            let mut l = format!(
                "{source} {key}: last success {}, last attempt {}",
                f.last_success.map(|t| ago(t, now)).unwrap_or_else(|| "never".into()),
                f.last_attempt.map(|t| ago(t, now)).unwrap_or_else(|| "never".into())
            );
            if let Some(e) = f.last_error.as_deref().filter(|e| !e.is_empty()) {
                l.push_str(&format!(" · last error: {e}"));
            }
            line(l);
        }

        line(String::new());
        line(format!("== Errors the app logged (newest first, at most {ERRORS_KEPT})"));
        if errors.is_empty() {
            line("None.".into());
        }
        for e in &errors {
            line(format!("{}{}  {}", when(e.at), if e.count > 1 { format!(" ×{}", e.count) } else { String::new() }, e.message));
        }

        line(String::new());
        line("== Addon".into());
        match &addon {
            None => line("No data from the addon yet (it comes with the game's saves).".into()),
            Some(d) => {
                line(format!(
                    "Self-test: {} of {} fine{}{}",
                    d.passed,
                    d.total,
                    d.selftest_at.map(|t| format!(", {}", when(t))).unwrap_or_default(),
                    d.addon_build.as_deref().map(|b| format!(", build {b}")).unwrap_or_default()
                ));
                for (name, _, detail) in d.checks.iter().filter(|c| !c.1) {
                    line(format!("  NO {name}{}", detail.as_deref().map(|x| format!(" — {x}")).unwrap_or_default()));
                }
                if !d.coexist.is_empty() {
                    line(format!(
                        "Other addons: {}{}",
                        d.coexist.join(", "),
                        if d.coexist_adapted.is_empty() { String::new() } else { format!(" · adapted: {}", d.coexist_adapted.join(", ")) }
                    ));
                }
                line("Notes:".into());
                for n in &d.notes {
                    line(format!("  · {n}"));
                }
                let older = d.errors.iter().filter(|e| d.older(e)).count();
                line(format!("Errors recorded: {}{}", d.errors.len(), if older > 0 { format!(" ({older} by another version of the addon)") } else { String::new() }));
                if d.error_total > 0 {
                    let places: Vec<String> = d.error_places.iter().take(10).map(|(p, n)| format!("{p} ×{n}")).collect();
                    line(format!(
                        "  {} in all{}, by place: {}",
                        d.error_total,
                        d.error_version.as_deref().map(|v| format!(" under addon {v}")).unwrap_or_default(),
                        places.join(", ")
                    ));
                }
                for e in d.errors.iter().rev().take(20) {
                    line(format!("  {} ×{}{}  {}", when(e.at), e.count, e.version.as_deref().map(|v| format!(" (addon {v})")).unwrap_or_default(), e.message));
                    for s in &e.steps {
                        line(format!("      {s}"));
                    }
                }
            }
        }

        line(String::new());
        line("== Addon full check (/ac check)".into());
        match addon.as_ref().and_then(|d| d.check.as_ref()) {
            None => line("None yet: /ac check in the game, then /reload or log out.".into()),
            Some(c) => {
                line(format!(
                    "Check of {}{}: {} to look at",
                    c.at.map(when).unwrap_or_else(|| "?".into()),
                    c.version.as_deref().map(|v| format!(", addon {v}")).unwrap_or_default(),
                    c.problems
                ));
                for l in &c.look {
                    line(format!("  !! {l}"));
                }
                for l in &c.lines {
                    // (Its headings are not the file's.)
                    line(if l.is_empty() { String::new() } else { format!("  {}", l.replacen("== ", "-- ", 1)) });
                }
            }
        }

        line(String::new());
        line("== Addon performance (/ac perf)".into());
        match addon.as_ref().and_then(|d| d.perf.as_ref()) {
            None => line("No report yet: /ac perf in the game, then /reload or log out.".into()),
            Some(p) => {
                line(format!(
                    "Report of {}{}{}",
                    p.at.map(when).unwrap_or_else(|| "?".into()),
                    p.version.as_deref().map(|v| format!(", addon {v}")).unwrap_or_default(),
                    p.since.map(|s| format!(", counted since {}", when(s))).unwrap_or_default()
                ));
                line(match (p.memory_kb, p.peak_kb) {
                    (Some(now), Some(peak)) => format!("Memory: {} now · peak {}", megabytes(now), megabytes(peak)),
                    (Some(now), None) => format!("Memory: {} now", megabytes(now)),
                    _ => "Memory: not read (this client does not tell it)".into(),
                });
                line(match p.cpu_ms {
                    Some(ms) => format!("CPU: {} since login (scriptProfile on)", millis(ms)),
                    None => "CPU: not measured (scriptProfile off)".into(),
                });
                for j in &p.jobs {
                    line(format!("  {}", measure(j)));
                }
                if !p.events.is_empty() {
                    line("Events that cost the most:".into());
                    for e in &p.events {
                        line(format!("  {}", measure(e)));
                    }
                }
            }
        }

        // Every name, id, folder and secret out, whatever line it got into.
        let mut scrub = Scrub::new(ctx);
        let mut ids: Vec<&capital_core::character::Character> = characters.iter().collect();
        ids.sort_by(|a, b| a.id.cmp(&b.id));
        for (i, c) in ids.iter().enumerate() {
            scrub.name(&c.name, &format!("Character {}", i + 1));
        }
        if let Some(path) = settings.wow_path.as_deref() {
            scrub.accounts(std::path::Path::new(path));
            scrub.folder(path, "[game folder]");
        }
        if let Some(dir) = data_dir.as_deref() {
            scrub.folder(dir, "[data folder]");
        }
        Ok(scrub.apply(&out))
    }
}

fn on_off(on: bool) -> &'static str {
    if on {
        "on"
    } else {
        "off"
    }
}

fn megabytes(kb: u64) -> String {
    format!("{:.1} MB", kb as f64 / 1024.0)
}

fn millis(ms: f64) -> String {
    if ms >= 100.0 {
        format!("{} ms", ms.round() as i64)
    } else if ms >= 1.0 {
        format!("{ms:.1} ms")
    } else {
        format!("{ms:.2} ms")
    }
}

/// The addon's last `/ac perf` report as lines (technical, in English, as
/// in the diagnostics), for the apps' Settings.
pub fn perf_lines(p: &capital_savedvars::export::AddonPerf) -> Vec<String> {
    let mut out = Vec::new();
    out.push(match (p.memory_kb, p.peak_kb) {
        (Some(now), Some(peak)) => format!("Memory: {} now · peak {}", megabytes(now), megabytes(peak)),
        (Some(now), None) => format!("Memory: {} now", megabytes(now)),
        _ => "Memory: not read".into(),
    });
    out.push(match p.cpu_ms {
        Some(ms) => format!("CPU: {} since login (scriptProfile on)", millis(ms)),
        None => "CPU: not measured (scriptProfile off)".into(),
    });
    out.extend(p.jobs.iter().map(measure));
    out.extend(p.events.iter().take(3).map(|e| format!("event {}", measure(e))));
    out
}

fn measure(m: &capital_savedvars::export::PerfMeasure) -> String {
    let mut s = format!("{}: {} × · {} in all · worst {}", m.key, m.count, millis(m.total_ms), millis(m.worst_ms));
    if m.count > 1 {
        s.push_str(&format!(" · mean {}", millis(m.total_ms / m.count as f64)));
    }
    if let (Some(f), Some(w)) = (m.frames, m.worst_frame_ms) {
        if f > m.count {
            s.push_str(&format!(" · over {f} frames, worst frame {}", millis(w)));
            if let Some(piece) = &m.worst_piece {
                s.push_str(&format!(" ({piece})"));
            }
        }
    }
    s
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

fn day(at: Timestamp) -> String {
    let (y, m, d) = civil(at.div_euclid(DAY));
    format!("{y:04}-{m:02}-{d:02}")
}

/// `2026-12-19 09:05 UTC`.
fn when(at: Timestamp) -> String {
    let secs = at.rem_euclid(DAY);
    format!("{} {:02}:{:02} UTC", day(at), secs / 3_600, secs % 3_600 / 60)
}

/// `3 h ago`, `2 d ago`, `in 5 min` (a clock ahead).
fn ago(at: Timestamp, now: Timestamp) -> String {
    let d = now - at;
    let (n, unit) = match d.abs() {
        s if s < 3_600 => (s / 60, "min"),
        s if s < 2 * DAY => (s / 3_600, "h"),
        s => (s / DAY, "d"),
    };
    if d < 0 {
        format!("in {n} {unit}")
    } else {
        format!("{n} {unit} ago")
    }
}

// ----------------------------------------------------------- the scrub

/// The pass that takes secrets and personal data out of a text.
struct Scrub {
    secrets: Vec<String>,
    /// (what, placeholder), the longest first when applied.
    names: Vec<(String, String)>,
    accounts: Vec<String>,
    /// (folder, placeholder): whole paths, before the home folder.
    folders: Vec<(String, String)>,
    homes: Vec<String>,
}

impl Scrub {
    fn new(ctx: &DiagnosticsContext) -> Scrub {
        let mut homes = Vec::new();
        for var in ["HOME", "USERPROFILE"] {
            if let Ok(h) = std::env::var(var) {
                let h = h.trim_end_matches(['/', '\\']).to_string();
                if h.len() > 3 {
                    homes.push(h);
                }
            }
        }
        Scrub {
            secrets: ctx.secrets.iter().map(|s| s.trim().to_string()).filter(|s| s.len() >= 4).collect(),
            names: Vec::new(),
            accounts: Vec::new(),
            folders: Vec::new(),
            homes,
        }
    }

    /// A character's name (and its first word, as the game shows it
    /// alone) becomes `with`.
    fn name(&mut self, name: &str, with: &str) {
        let name = name.trim();
        if name.chars().count() < 2 {
            return;
        }
        self.names.push((name.to_string(), with.to_string()));
        if let Some(first) = name.split_whitespace().next().filter(|f| *f != name && f.chars().count() >= 2) {
            self.names.push((first.to_string(), with.to_string()));
        }
    }

    /// A folder whose path is said as `with`.
    fn folder(&mut self, path: &str, with: &str) {
        let path = path.trim_end_matches(['/', '\\']);
        if path.len() > 3 {
            self.folders.push((path.to_string(), with.to_string()));
        }
    }

    /// The game account folders under `<_forever_>/WTF/Account`.
    fn accounts(&mut self, forever: &std::path::Path) {
        let Ok(entries) = std::fs::read_dir(forever.join("WTF").join("Account")) else { return };
        let mut names: Vec<String> = entries
            .filter_map(|e| e.ok())
            .filter(|e| e.file_type().map(|t| t.is_dir()).unwrap_or(false))
            .filter_map(|e| e.file_name().to_str().map(str::to_string))
            .filter(|n| n != "SavedVariables" && n.len() >= 2)
            .collect();
        names.sort();
        self.accounts = names;
    }

    fn apply(&self, text: &str) -> String {
        let mut s = text.to_string();
        // The exact secrets first, whole or inside anything.
        for secret in &self.secrets {
            s = s.replace(secret.as_str(), "[secret removed]");
        }
        // Web and e-mail addresses, keys and tokens.
        s = words(&s, |w| {
            let lower = w.to_ascii_lowercase();
            if lower.contains("://") || lower.starts_with("www.") || lower.contains("discord.gg/") || lower.contains("ntfy.sh/") {
                return Some("[address removed]".into());
            }
            if w.contains('@') && w.contains('.') && w.split('@').all(|p| !p.is_empty()) {
                return Some("[address removed]".into());
            }
            if token_like(w) {
                return Some("[removed]".into());
            }
            None
        });
        // The user's home folder, then the game account folders in paths
        // and alone.
        let mut folders = self.folders.clone();
        folders.sort_by_key(|f| std::cmp::Reverse(f.0.len()));
        for (folder, with) in &folders {
            s = s.replace(folder.as_str(), with);
        }
        for home in &self.homes {
            s = s.replace(home.as_str(), "~");
        }
        s = user_folders(&s);
        s = account_paths(&s, &self.accounts);
        for (i, a) in self.accounts.iter().enumerate() {
            s = replace_word(&s, a, &format!("Account {}", i + 1));
        }
        // Character ids, then names (the longest first: a full name before
        // its first word).
        s = guids(&s);
        let mut names = self.names.clone();
        names.sort_by_key(|n| std::cmp::Reverse(n.0.chars().count()));
        for (name, with) in &names {
            s = replace_word(&s, name, with);
        }
        s
    }
}

/// Each run of non-space characters (trimmed of punctuation around it)
/// that `f` replaces is replaced.
fn words(text: &str, f: impl Fn(&str) -> Option<String>) -> String {
    let mut out = String::with_capacity(text.len());
    let mut word = String::new();
    let flush = |word: &mut String, out: &mut String| {
        if word.is_empty() {
            return;
        }
        // The word without the punctuation around it.
        let core = word.trim_start_matches(['(', '[', '<', '"', '\'', '«']);
        let lead = word.len() - core.len();
        let core = core.trim_end_matches([')', ']', '>', '"', '\'', '»', ',', ';', '.', ':', '!', '?']);
        let end = lead + core.len();
        match f(core) {
            Some(r) => {
                out.push_str(&word[..lead]);
                out.push_str(&r);
                out.push_str(&word[end..]);
            }
            None => out.push_str(word),
        }
        word.clear();
    };
    for c in text.chars() {
        if c.is_whitespace() {
            flush(&mut word, &mut out);
            out.push(c);
        } else {
            word.push(c);
        }
    }
    flush(&mut word, &mut out);
    out
}

/// A key or a token: 24 characters or more of letters, digits, `_`, `-`,
/// `+`, `/`, `=`, with both letters and digits.
fn token_like(w: &str) -> bool {
    w.len() >= 24
        && w.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '-' | '+' | '/' | '='))
        && w.chars().any(|c| c.is_ascii_digit())
        && w.chars().any(|c| c.is_ascii_alphabetic())
}

/// `needle` replaced where it stands as a word of its own (no letter or
/// digit right before or after it).
fn replace_word(text: &str, needle: &str, with: &str) -> String {
    if needle.is_empty() {
        return text.to_string();
    }
    let mut out = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(i) = rest.find(needle) {
        let before = rest[..i].chars().next_back();
        let after = rest[i + needle.len()..].chars().next();
        let alone = !before.is_some_and(char::is_alphanumeric) && !after.is_some_and(char::is_alphanumeric);
        out.push_str(&rest[..i]);
        out.push_str(if alone { with } else { needle });
        rest = &rest[i + needle.len()..];
    }
    out.push_str(rest);
    out
}

/// `…/Account/<folder>/…` (either slash): the folder becomes its
/// placeholder (one of `known`, else the next number).
fn account_paths(text: &str, known: &[String]) -> String {
    let mut out = String::with_capacity(text.len());
    let mut rest = text;
    let mut extra: Vec<String> = Vec::new();
    while let Some(i) = rest.find("Account") {
        let (head, tail) = rest.split_at(i + "Account".len());
        out.push_str(head);
        let mut chars = tail.chars();
        match chars.next() {
            Some(sep @ ('/' | '\\')) => {
                let after = &tail[1..];
                let end = after.find(['/', '\\']).unwrap_or(after.len());
                let folder = &after[..end];
                if folder.is_empty() || folder.starts_with("Account ") {
                    rest = tail;
                    continue;
                }
                let n = match known.iter().position(|k| k == folder) {
                    Some(p) => p + 1,
                    None => {
                        if !extra.iter().any(|e| e == folder) {
                            extra.push(folder.to_string());
                        }
                        known.len() + extra.iter().position(|e| e == folder).unwrap_or(0) + 1
                    }
                };
                out.push(sep);
                out.push_str(&format!("Account {n}"));
                rest = &after[end..];
            }
            _ => rest = tail,
        }
    }
    out.push_str(rest);
    out
}

/// A user's folder in any path left (`/Users/<name>/`, `C:\\Users\\<name>\\`,
/// `/home/<name>/`): the name becomes `~`.
fn user_folders(text: &str) -> String {
    let mut s = text.to_string();
    for (root, sep) in [("/Users/", '/'), ("\\Users\\", '\\'), ("/home/", '/')] {
        let mut out = String::with_capacity(s.len());
        let mut rest = s.as_str();
        while let Some(i) = rest.find(root) {
            let (head, tail) = rest.split_at(i + root.len());
            out.push_str(head);
            // A Windows user name may hold spaces: it ends at the next
            // backslash (or the line's end, or a quote).
            let end = tail
                .find(|c: char| c == sep || c == '\n' || c == '"' || c == '\'' || (sep == '/' && c.is_whitespace()))
                .unwrap_or(tail.len());
            if end > 0 && tail[..end] != *"~" {
                out.push('~');
            } else {
                out.push_str(&tail[..end]);
            }
            rest = &tail[end..];
        }
        out.push_str(rest);
        s = out;
    }
    s
}

/// Character ids (`Player-1403-0A1B2C3D`) become `Player-…`.
fn guids(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(i) = rest.find("Player-") {
        out.push_str(&rest[..i]);
        let after = &rest[i + "Player-".len()..];
        let len = after.find(|c: char| !(c.is_ascii_alphanumeric() || c == '-')).unwrap_or(after.len());
        if len >= 4 {
            out.push_str("Player-…");
        } else {
            out.push_str("Player-");
            out.push_str(&after[..len]);
        }
        rest = &after[len..];
    }
    out.push_str(rest);
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dates_and_ages_read_plainly() {
        assert_eq!(when(1_797_671_590), "2026-12-19 09:13 UTC");
        assert_eq!(ago(1_000, 1_000 + 3 * 3_600), "3 h ago");
        assert_eq!(ago(1_000, 1_000 + 5 * DAY), "5 d ago");
        assert_eq!(ago(1_000 + 600, 1_000), "in 10 min");
    }

    #[test]
    fn the_scrub_takes_out_addresses_tokens_names_and_folders() {
        let ctx = DiagnosticsContext { secrets: vec!["hunter2secret".into()], ..Default::default() };
        let mut s = Scrub::new(&ctx);
        s.name("Liraen Ashwood", "Character 1");
        s.name("Bo", "Character 2");
        s.accounts = vec!["MYACCOUNT".into()];
        assert_eq!(user_folders("at /Users/johnny/Library/x and C:\\Users\\Jo Ann\\AppData, /home/kim/.cfg"), "at /Users/~/Library/x and C:\\Users\\~\\AppData, /home/~/.cfg");
        let text = "Liraen sold to Liraenne; Liraen Ashwood (Player-1403-0A1B2C3D) at https://discord.com/api/webhooks/1/abc, \
                    mail me@example.org, key 0123456789abcdef0123456789abcdef, AUCTION_HOUSE_SHOW_ERROR, \
                    C:\\Games\\_forever_\\WTF\\Account\\MYACCOUNT\\SavedVariables and /WTF/Account/OTHER/x, MYACCOUNT, pw hunter2secret! Bob";
        let out = s.apply(text);
        for gone in ["Liraen ", "Ashwood", "1403-0A1B2C3D", "discord.com", "me@example.org", "0123456789abcdef", "MYACCOUNT", "OTHER", "hunter2secret"] {
            assert!(!out.contains(gone), "{gone} in {out}");
        }
        for kept in ["Character 1 sold to Liraenne", "Character 1 (Player-…)", "[address removed]", "[removed]", "AUCTION_HOUSE_SHOW_ERROR", "Account\\Account 1\\SavedVariables", "/Account/Account 2/x", "Account 1,", "[secret removed]!", "Bob"] {
            assert!(out.contains(kept), "{kept} missing in {out}");
        }
    }
}
