//! Going back to the previous version of the app when an update goes
//! wrong, for both desktop apps.
//!
//! A small file beside the database ([`STATE_FILE`]) follows the versions
//! that run on this computer:
//!
//! * every launch is noted first thing, before the data is opened
//!   ([`launch`]): a version newer than the one that ran last is an update,
//!   and the one before it becomes the version to go back to (one only);
//! * the app says when it has started fully, the data open and the first
//!   page shown ([`Engine::launch_healthy`]). A version that fails to get
//!   there twice in a row (it crashes, or cannot open the data) is offered
//!   the way back at its next launch, before it opens anything;
//! * before an in-app update replaces the app, the installer or disk image
//!   of the running version is kept in [`KEPT_DIR`], checked against its
//!   release's SHA256SUMS ([`Engine::keep_for_rollback`]), so going back
//!   needs no download; without it, going back downloads that version's
//!   file from its release, checked the same way;
//! * going back sets the data back too when the newer version changed the
//!   data's schema: the copy the store took just before that change
//!   (`capital_store`'s backups, the newest of which it never rotates out)
//!   is put in place as it is, and the data as it is now is kept in a copy
//!   of its own. When no copy the older version can read is left, going
//!   back is refused rather than starting it on data it cannot open. If
//!   the older version is not installed after all and this one starts
//!   again, the data is put back as this version left it.
//!
//! The file holds versions, schema numbers, a file name and its SHA-256:
//! nothing personal.

use std::path::{Path, PathBuf};

use capital_core::Timestamp;
use capital_sources::http::HttpClient;
use capital_sources::updates;
use capital_store::{BackupInfo, BackupKind, Store};
use serde::{Deserialize, Serialize};

use crate::{Engine, EngineError, Result};

/// Beside the database: which versions ran here, and how the last start
/// went.
pub const STATE_FILE: &str = "update-state.json";
/// Beside the database: the previous version's installer or disk image,
/// in a folder named after its version (`previous/0.15.0/…`).
pub const KEPT_DIR: &str = "previous";
/// Launches in a row that do not finish starting before the way back is
/// offered.
pub const FAILED_LAUNCHES: u32 = 2;

/// What the file beside the database remembers.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct VersionState {
    /// The version that started last.
    #[serde(default)]
    pub current: Option<String>,
    /// When it first started here.
    #[serde(default)]
    pub since: Option<Timestamp>,
    /// The data's schema when it last finished starting (None: not yet).
    #[serde(default)]
    pub schema: Option<i64>,
    /// Its launches since it last finished starting, this one included.
    #[serde(default)]
    pub unfinished: u32,
    /// The version it was updated from: the one to go back to.
    #[serde(default)]
    pub previous: Option<String>,
    /// The data's schema that version last used (None: not known, it ran
    /// before this file existed).
    #[serde(default)]
    pub previous_schema: Option<i64>,
    /// The installer or disk image kept for going back.
    #[serde(default)]
    pub kept: Option<KeptFile>,
    /// Going back was prepared (the older version's installer handed over)
    /// and has not been seen to happen yet.
    #[serde(default)]
    pub going_back: Option<GoingBack>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct KeptFile {
    pub version: String,
    pub file: String,
    pub sha256: String,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct GoingBack {
    pub to: String,
    /// The copy holding the data as this version left it, when the data
    /// was set back for the older one.
    #[serde(default)]
    pub set_aside: Option<String>,
    pub at: Timestamp,
}

/// What a launch found, before the data is opened.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct LaunchCheck {
    /// The version to go back to, if any.
    pub previous: Option<String>,
    /// The launches in a row before this one that did not finish starting.
    pub unfinished: u32,
    /// Offer going back now: [`FAILED_LAUNCHES`] launches in a row did not
    /// finish starting and there is a version to go back to.
    pub offer: bool,
    /// Going back had been prepared but this version started again: the
    /// data is as this version left it again.
    pub data_put_back: bool,
}

/// What going back to the previous version does.
#[derive(Clone, Debug, PartialEq)]
pub struct RollbackPlan {
    pub previous: String,
    /// Its installer or disk image is kept on this computer (no download).
    pub kept: bool,
    pub data: DataPlan,
}

#[derive(Clone, Debug, PartialEq)]
pub enum DataPlan {
    /// The previous version reads the data as it is.
    Unchanged,
    /// The data goes back to this copy, taken before this version changed
    /// it; the data as it is now is kept in a copy of its own.
    Restore(BackupInfo),
    /// The previous version cannot read the data and no copy it can read
    /// is left: going back is refused.
    Impossible,
}

fn io(e: std::io::Error) -> EngineError {
    EngineError::Io(e.to_string())
}

fn folder(db: &Path) -> PathBuf {
    db.parent().map(Path::to_path_buf).unwrap_or_default()
}

/// The state beside the database at `db` (a missing or unreadable file is
/// a fresh start).
pub fn state(db: &Path) -> VersionState {
    std::fs::read_to_string(folder(db).join(STATE_FILE)).ok().and_then(|t| serde_json::from_str(&t).ok()).unwrap_or_default()
}

fn save(db: &Path, st: &VersionState) -> Result<()> {
    let dir = folder(db);
    std::fs::create_dir_all(&dir).map_err(io)?;
    let part = dir.join(format!("{STATE_FILE}.part"));
    let json = serde_json::to_string_pretty(st).map_err(|e| EngineError::Invalid(e.to_string()))?;
    std::fs::write(&part, json).map_err(io)?;
    std::fs::rename(&part, dir.join(STATE_FILE)).map_err(io)
}

/// Where the installer or disk image `file` of `version` is kept.
pub fn kept_path(db: &Path, version: &str, file: &str) -> PathBuf {
    folder(db).join(KEPT_DIR).join(version).join(file)
}

/// Removes every kept file but `version`'s (all with None): one previous
/// version only.
fn clear_kept(db: &Path, except: Option<&str>) {
    let Ok(entries) = std::fs::read_dir(folder(db).join(KEPT_DIR)) else { return };
    for e in entries.flatten() {
        if except.is_some_and(|v| e.file_name().to_str() == Some(v)) {
            continue;
        }
        let _ = std::fs::remove_dir_all(e.path());
    }
}

/// A release file's name, as the apps pass it: never a path.
fn safe_name(name: &str) -> Result<()> {
    let ok = !name.is_empty() && name.len() <= 120 && !name.starts_with('.') && name.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.'));
    if ok {
        Ok(())
    } else {
        Err(EngineError::Invalid(format!("not a file name: {name}")))
    }
}

fn version_ok(version: &str) -> Result<()> {
    if updates::parse_version(version).is_some() && version.chars().all(|c| c.is_ascii_digit() || c == '.') {
        Ok(())
    } else {
        Err(EngineError::Invalid(format!("not a version: {version}")))
    }
}

/// Notes the launch of `version` before the data at `db` is opened: an
/// update or a step back is seen here, the launches that do not finish
/// starting are counted, and the data is put back as this version left it
/// when going back was prepared but did not happen.
pub fn launch(db: &Path, version: &str, now: Timestamp) -> Result<LaunchCheck> {
    let mut st = state(db);
    let mut put_back = false;
    if st.current.as_deref() != Some(version) {
        let last = st.current.clone();
        match last.as_deref() {
            // An update: the version before is the one to go back to, with
            // the schema it used. A file kept for another version goes.
            Some(prev) if updates::is_newer(prev, version) => {
                st.previous = Some(prev.to_string());
                st.previous_schema = st.schema;
                if st.kept.as_ref().is_some_and(|k| k.version != prev) {
                    st.kept = None;
                }
                clear_kept(db, st.kept.as_ref().map(|k| k.version.as_str()));
            }
            // No note yet: the first launch of a version that keeps them.
            // An update from a version before them is read from what that
            // version's update check left in the data.
            None => {
                st.previous = previous_from_last_check(db, version);
                st.previous_schema = None;
                st.kept = None;
                clear_kept(db, None);
            }
            // An older version, or one that does not compare (a build of
            // its own): nothing to go back to.
            _ => {
                st.previous = None;
                st.previous_schema = None;
                st.kept = None;
                clear_kept(db, None);
            }
        }
        st.current = Some(version.to_string());
        st.since = Some(now);
        st.schema = None;
        st.unfinished = 0;
        // Another version runs: going back happened (or something else
        // was installed); nothing to put back.
        st.going_back = None;
    } else if let Some(gb) = st.going_back.take() {
        // This version again, after going back was prepared: the older one
        // was not installed. The data as this version left it, back. (If
        // that copy cannot be put back, the data stays the older one's,
        // which this version brings up to date as it opens it; the copy,
        // if any, stays in the backups folder.)
        if let Some(copy) = gb.set_aside {
            put_back = capital_store::restore_file(db, &copy, now).is_ok();
        }
    }
    let check = LaunchCheck {
        previous: st.previous.clone(),
        unfinished: st.unfinished,
        offer: st.unfinished >= FAILED_LAUNCHES && st.previous.is_some(),
        data_put_back: put_back,
    };
    st.unfinished = st.unfinished.saturating_add(1);
    save(db, &st)?;
    Ok(check)
}

/// The version that ran before `version`, as its update check left it in the
/// data: it saw `version` as the newer release (read only, nothing opened
/// for writing).
fn previous_from_last_check(db: &Path, version: &str) -> Option<String> {
    let json = capital_store::peek_setting(db, crate::updates::KEY).ok().flatten()?;
    let known: crate::updates::KnownUpdate = serde_json::from_str(&json).ok()?;
    (known.latest == version && updates::is_newer(&known.current, version) && version_ok(&known.current).is_ok()).then_some(known.current)
}

/// What going back would do, from the state, the data's schema now and
/// the copies kept.
pub fn plan(st: &VersionState, version: &str, schema_now: i64, copies: &[BackupInfo], kept: bool) -> Option<RollbackPlan> {
    let previous = st.previous.clone()?;
    if st.current.as_deref() != Some(version) || !updates::is_newer(&previous, version) {
        return None;
    }
    // The schema the previous version reads: as it last used it, or (it
    // ran before this file) the schema of the copy taken when this version
    // first changed the data, or the data as it is.
    let first_migration = copies
        .iter()
        .filter(|c| c.kind == BackupKind::Migration && st.since.is_some_and(|s| c.at >= s))
        .min_by_key(|c| c.at)
        .map(|c| c.schema);
    let target = st.previous_schema.or(first_migration).unwrap_or(schema_now);
    let data = if schema_now <= target {
        DataPlan::Unchanged
    } else {
        match copies.iter().filter(|c| c.schema <= target).max_by_key(|c| c.at) {
            Some(c) => DataPlan::Restore(c.clone()),
            None => DataPlan::Impossible,
        }
    };
    Some(RollbackPlan { previous, kept, data })
}

fn kept_ok(db: &Path, st: &VersionState, version: &str) -> bool {
    st.kept.as_ref().is_some_and(|k| k.version == version && kept_path(db, &k.version, &k.file).is_file())
}

/// The file `file` of release `version`, kept beside the database (the one
/// kept already when its fingerprint still matches, else downloaded and
/// checked against the release's SHA256SUMS): its path.
fn fetch(db: &Path, st: &mut VersionState, http: &dyn HttpClient, version: &str, file: &str) -> Result<PathBuf> {
    version_ok(version)?;
    safe_name(file)?;
    let path = kept_path(db, version, file);
    if let Some(k) = st.kept.as_ref().filter(|k| k.version == version && k.file == file) {
        if std::fs::read(&path).is_ok_and(|bytes| updates::sha256_hex(&bytes) == k.sha256) {
            return Ok(path);
        }
    }
    let release = updates::release(http, version)?;
    let bytes = updates::download(http, &release, file)?;
    clear_kept(db, None);
    let dir = path.parent().map(Path::to_path_buf).unwrap_or_default();
    std::fs::create_dir_all(&dir).map_err(io)?;
    let part = dir.join(format!("{file}.part"));
    std::fs::write(&part, &bytes).map_err(io)?;
    std::fs::rename(&part, &path).map_err(io)?;
    st.kept = Some(KeptFile { version: version.to_string(), file: file.to_string(), sha256: updates::sha256_hex(&bytes) });
    Ok(path)
}

/// Going back without the engine open (offered at launch, before the data
/// is opened): the previous version's `file` (kept, or downloaded and
/// checked), the data set back when it must be. Returns the installer or
/// disk image to hand to the system.
pub fn go_back(db: &Path, version: &str, file: &str, http: &dyn HttpClient, now: Timestamp) -> Result<PathBuf> {
    let schema = capital_store::peek_schema(db)?.unwrap_or(0);
    go_back_with(db, version, file, http, now, schema, || Ok(()), || Ok(()))
}

/// The steps of going back: the file first (a download that fails changes
/// nothing), then the data, with `close` called before it is set back and
/// `reopen` when that fails.
fn go_back_with(
    db: &Path,
    version: &str,
    file: &str,
    http: &dyn HttpClient,
    now: Timestamp,
    schema: i64,
    close: impl FnOnce() -> Result<()>,
    reopen: impl FnOnce() -> Result<()>,
) -> Result<PathBuf> {
    let mut st = state(db);
    let copies = capital_store::backups_of(db);
    let p = plan(&st, version, schema, &copies, kept_ok(db, &st, st.previous.as_deref().unwrap_or(""))).ok_or_else(|| EngineError::Invalid("there is no previous version to go back to".into()))?;
    if p.data == DataPlan::Impossible {
        return Err(EngineError::Invalid(format!("version {} cannot read the data as it is now, and no copy it can read is left", p.previous)));
    }
    let package = fetch(db, &mut st, http, &p.previous, file)?;
    save(db, &st)?;
    let set_aside = match &p.data {
        DataPlan::Restore(copy) => {
            close()?;
            match capital_store::restore_file(db, &copy.name, now) {
                Ok(before) => Some(before.name),
                Err(e) => {
                    reopen()?;
                    return Err(e.into());
                }
            }
        }
        _ => None,
    };
    st.going_back = Some(GoingBack { to: p.previous.clone(), set_aside, at: now });
    save(db, &st)?;
    Ok(package)
}

/// Data newer than this version reads: a newer version left it (going back
/// by hand, or with the Terminal script, sets the data back on no side).
#[derive(Clone, Debug, PartialEq)]
pub struct NewerData {
    pub schema: i64,
    pub supported: i64,
    /// The newest copy this version reads (normally the one taken before
    /// the newer version updated the data), to put in place; None when no
    /// copy it can read is left.
    pub copy: Option<BackupInfo>,
}

/// Whether the data at `db` is newer than this version reads, checked
/// before opening it (opening would refuse it).
pub fn newer_data(db: &Path) -> Result<Option<NewerData>> {
    let supported = capital_store::schema_supported();
    let Some(schema) = capital_store::peek_schema(db)? else { return Ok(None) };
    if schema <= supported {
        return Ok(None);
    }
    let copy = capital_store::backups_of(db).into_iter().filter(|c| c.schema <= supported).max_by_key(|c| c.at);
    Ok(Some(NewerData { schema, supported, copy }))
}

/// Puts the copy `name` in place of data this version cannot read (see
/// [`newer_data`]); the data as it was is kept in a copy of its own (the
/// newer version can restore it). Refused for a copy this version cannot
/// read either.
pub fn put_back_readable_copy(db: &Path, name: &str, now: Timestamp) -> Result<BackupInfo> {
    let copy = capital_store::backups_of(db).into_iter().find(|c| c.name == name).ok_or_else(|| EngineError::Invalid(format!("no copy named {name}")))?;
    if copy.schema > capital_store::schema_supported() {
        return Err(EngineError::Invalid(format!("the copy {name} is newer than this version reads")));
    }
    Ok(capital_store::restore_file(db, name, now)?)
}

/// The data at `db` does not open because its file is damaged: the newest
/// copy that is whole and that this version reads.
pub fn copy_for_damaged_data(db: &Path) -> Option<BackupInfo> {
    capital_store::newest_whole(db, capital_store::schema_supported())
}

/// Puts the copy `name` (None: empty data) in place of data that is
/// damaged and does not open; the damaged file stays beside it.
pub fn replace_damaged_data(db: &Path, name: Option<&str>, now: Timestamp) -> Result<()> {
    Ok(capital_store::put_back_over_damaged(db, name, now)?)
}

impl Engine {
    /// The database file, when not in memory.
    fn db_path(&self) -> Option<PathBuf> {
        self.db().path().map(Path::to_path_buf)
    }

    /// `version` has started fully (the data open, the first page shown):
    /// its failed launches are forgotten and the data's schema noted (the
    /// one to go back to after the next update).
    pub fn launch_healthy(&self, version: &str) -> Result<()> {
        let Some(db) = self.db_path() else { return Ok(()) };
        let mut st = state(&db);
        if st.current.as_deref() != Some(version) {
            return Ok(());
        }
        st.unfinished = 0;
        st.schema = Some(self.db().schema_version()?);
        save(&db, &st)
    }

    /// What going back to the previous version would do (None: there is
    /// none to go back to).
    pub fn rollback_plan(&self, version: &str) -> Result<Option<RollbackPlan>> {
        let Some(db) = self.db_path() else { return Ok(None) };
        let st = state(&db);
        let schema = self.db().schema_version()?;
        let kept = st.previous.as_deref().is_some_and(|p| kept_ok(&db, &st, p));
        Ok(plan(&st, version, schema, &capital_store::backups_of(&db), kept))
    }

    /// Before an in-app update replaces `version`: keeps its installer or
    /// disk image `file` (from its release, checked against the release's
    /// SHA256SUMS) beside the data, for going back to it.
    pub fn keep_for_rollback(&self, version: &str, file: &str) -> Result<PathBuf> {
        let db = self.db_path().ok_or_else(|| EngineError::Invalid("the database is in memory".into()))?;
        let mut st = state(&db);
        let path = fetch(&db, &mut st, self.http.as_ref(), version, file)?;
        save(&db, &st)?;
        Ok(path)
    }

    /// Prepares going back to the previous version: its installer or disk
    /// image `file` (kept, or downloaded and checked), and the data set
    /// back when that version cannot read it as it is. Once the data is set
    /// back the engine leaves the file (it works on an empty database in
    /// memory): the app must quit and hand over to the installer returned.
    pub fn prepare_rollback(&self, version: &str, file: &str, now: Timestamp) -> Result<PathBuf> {
        let db = self.db_path().ok_or_else(|| EngineError::Invalid("the database is in memory".into()))?;
        let schema = self.db().schema_version()?;
        go_back_with(
            &db,
            version,
            file,
            self.http.as_ref(),
            now,
            schema,
            || {
                *self.db() = Store::open_in_memory()?;
                self.clear_session();
                Ok(())
            },
            || {
                *self.db() = Store::open(&db)?;
                Ok(())
            },
        )
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use capital_sources::http::MockClient;
    use std::sync::Arc;

    // In the past: the store dates its own copies by the clock.
    const T0: Timestamp = 1_700_000_000;

    fn release_json(v: &str, file: &str) -> String {
        format!(
            r#"{{"tag_name":"v{v}","html_url":"https://github.com/Natsume911/Azeroth-Capital/releases/tag/v{v}","assets":[
              {{"name":"{file}","browser_download_url":"https://github.com/Natsume911/Azeroth-Capital/releases/download/v{v}/{file}","size":5}},
              {{"name":"SHA256SUMS-windows.txt","browser_download_url":"https://github.com/Natsume911/Azeroth-Capital/releases/download/v{v}/SHA256SUMS-windows.txt","size":100}}]}}"#
        )
    }

    /// GitHub as the release of `v` serves it: its file and its list.
    fn github(v: &str, file: &str, body: &[u8]) -> MockClient {
        let mock = MockClient::new();
        mock.route(&format!("https://api.github.com/repos/Natsume911/Azeroth-Capital/releases/tags/v{v}"), 200, release_json(v, file));
        let base = format!("https://github.com/Natsume911/Azeroth-Capital/releases/download/v{v}/");
        mock.route(&format!("{base}{file}"), 200, body.to_vec());
        mock.route(&format!("{base}SHA256SUMS-windows.txt"), 200, format!("{}  {file}\n", updates::sha256_hex(body)));
        mock
    }

    const SETUP: &str = "AzerothCapital-Windows-Setup.exe";

    #[test]
    fn launches_note_updates_and_the_ones_that_do_not_finish() {
        let dir = tempfile::tempdir().unwrap();
        let db = dir.path().join("capital.sqlite");
        // The first launch with this file: nothing to go back to.
        let c = launch(&db, "0.15.0", T0).unwrap();
        assert_eq!(c, LaunchCheck::default());
        let st = state(&db);
        assert_eq!((st.current.as_deref(), st.unfinished), (Some("0.15.0"), 1));
        // It finishes starting: the schema is noted.
        {
            let e = Engine::open_with_http(&db, Arc::new(MockClient::new())).unwrap();
            e.launch_healthy("0.15.0").unwrap();
        }
        let st = state(&db);
        assert_eq!(st.unfinished, 0);
        let schema = st.schema.expect("noted");
        // An update: 0.15.0 is the one to go back to, with its schema.
        let c = launch(&db, "0.15.1", T0 + 100).unwrap();
        assert_eq!((c.previous.as_deref(), c.unfinished, c.offer), (Some("0.15.0"), 0, false));
        assert_eq!(state(&db).previous_schema, Some(schema));
        // It crashes twice at start: the third launch offers going back.
        assert!(!launch(&db, "0.15.1", T0 + 200).unwrap().offer);
        let c = launch(&db, "0.15.1", T0 + 300).unwrap();
        assert!(c.offer && c.unfinished == 2, "{c:?}");
        // Started anyway, and it works: no offer any more.
        {
            let e = Engine::open_with_http(&db, Arc::new(MockClient::new())).unwrap();
            e.launch_healthy("0.15.1").unwrap();
        }
        assert!(!launch(&db, "0.15.1", T0 + 400).unwrap().offer);
        // Back on 0.15.0 (going back happened): nothing more to go back to.
        let c = launch(&db, "0.15.0", T0 + 500).unwrap();
        assert_eq!(c.previous, None);
        // A build that does not compare is no update either.
        launch(&db, "0.15.1", T0 + 600).unwrap();
        assert_eq!(launch(&db, "dev", T0 + 700).unwrap().previous, None);
        // Nor does a launch that is not noted offer anything: a fresh file.
        std::fs::write(dir.path().join(STATE_FILE), "not json").unwrap();
        assert_eq!(launch(&db, "0.15.1", T0 + 800).unwrap(), LaunchCheck::default());
    }

    #[test]
    fn an_update_from_before_this_file_is_read_from_the_last_check() {
        let dir = tempfile::tempdir().unwrap();
        let db = dir.path().join("capital.sqlite");
        {
            // 0.14.3 checked for updates and saw 0.15.0.
            let e = Engine::open_with_http(&db, Arc::new(MockClient::new())).unwrap();
            let check = crate::updates::UpdateCheck { current: "0.14.3".into(), latest: "0.15.0".into(), newer: true, page: String::new(), published_at: None, files: vec![] };
            e.keep_update(&check, T0).unwrap();
        }
        // Known at the first launch, before the data opens: an update that
        // never starts is offered the way back too.
        assert_eq!(launch(&db, "0.15.0", T0 + 10).unwrap().previous.as_deref(), Some("0.14.3"));
        let e = Engine::open_with_http(&db, Arc::new(MockClient::new())).unwrap();
        e.launch_healthy("0.15.0").unwrap();
        assert_eq!(state(&db).previous.as_deref(), Some("0.14.3"));
        let p = e.rollback_plan("0.15.0").unwrap().expect("a way back");
        assert_eq!((p.previous.as_str(), p.kept, &p.data), ("0.14.3", false, &DataPlan::Unchanged));
        assert_eq!(e.rollback_plan("0.15.1").unwrap(), None, "only for the version running");
    }

    /// A database made by an older schema, then opened by this version (a
    /// migration, with its copy), as an update leaves it.
    fn updated_data(db: &Path, old_schema: usize) -> i64 {
        launch(db, "0.15.0", T0).unwrap();
        {
            let old = Store::open_at_schema(db, old_schema).unwrap();
            old.set_setting("market", "us/pvp/neutral").unwrap();
        }
        let st = VersionState { schema: Some(old_schema as i64), ..state(db) };
        save(db, &st).unwrap();
        launch(db, "0.15.1", T0 + 100).unwrap();
        let e = Engine::open_with_http(db, Arc::new(MockClient::new())).unwrap();
        e.db().set_setting("market", "eu/normal/horde").unwrap();
        e.launch_healthy("0.15.1").unwrap();
        let schema = e.db().schema_version().unwrap();
        drop(e);
        schema
    }

    #[test]
    fn going_back_sets_the_data_back_and_puts_it_back_if_it_did_not_happen() {
        let dir = tempfile::tempdir().unwrap();
        let db = dir.path().join("capital.sqlite");
        let newest = updated_data(&db, 5);
        let setup = b"the 0.15.0 installer".to_vec();
        let e = Engine::open_with_http(&db, Arc::new(github("0.15.0", SETUP, &setup))).unwrap();
        let p = e.rollback_plan("0.15.1").unwrap().unwrap();
        assert_eq!(p.previous, "0.15.0");
        assert!(!p.kept);
        let DataPlan::Restore(copy) = &p.data else { panic!("{:?}", p.data) };
        assert_eq!((copy.kind, copy.schema), (BackupKind::Migration, 5));
        // Going back: the installer downloaded and checked, the data set
        // back as 0.15.0 left it, the engine off the file.
        let path = e.prepare_rollback("0.15.1", SETUP, T0 + 200).unwrap();
        assert_eq!(path, kept_path(&db, "0.15.0", SETUP));
        assert_eq!(std::fs::read(&path).unwrap(), setup);
        assert_eq!(capital_store::peek_schema(&db).unwrap(), Some(5));
        assert!(e.db().path().is_none(), "nothing more is written to the file");
        drop(e);
        // 0.15.0 was not installed after all: 0.15.1 starts again and its
        // data is back.
        let c = launch(&db, "0.15.1", T0 + 300).unwrap();
        assert!(c.data_put_back);
        assert_eq!(capital_store::peek_schema(&db).unwrap(), Some(newest));
        let e = Engine::open_with_http(&db, Arc::new(MockClient::new())).unwrap();
        assert_eq!(e.db().setting("market").unwrap().as_deref(), Some("eu/normal/horde"));
        // Going back again: the installer kept is used, no download.
        let p = e.rollback_plan("0.15.1").unwrap().unwrap();
        assert!(p.kept);
        let again = e.prepare_rollback("0.15.1", SETUP, T0 + 400).unwrap();
        assert_eq!(again, path);
        drop(e);
        // This time 0.15.0 starts: the data is the copy it reads.
        let c = launch(&db, "0.15.0", T0 + 500).unwrap();
        assert!(!c.data_put_back && c.previous.is_none());
        let old = Store::open_at_schema(&db, 5).unwrap();
        assert_eq!(old.setting("market").unwrap().as_deref(), Some("us/pvp/neutral"));
        assert!(!kept_path(&db, "0.15.0", SETUP).exists(), "the file kept goes once it is installed");
    }

    #[test]
    fn going_back_is_refused_without_a_copy_the_older_version_reads() {
        let dir = tempfile::tempdir().unwrap();
        let db = dir.path().join("capital.sqlite");
        updated_data(&db, 5);
        for c in capital_store::backups_of(&db) {
            std::fs::remove_file(c.path).unwrap();
        }
        let e = Engine::open_with_http(&db, Arc::new(github("0.15.0", SETUP, b"x"))).unwrap();
        assert_eq!(e.rollback_plan("0.15.1").unwrap().unwrap().data, DataPlan::Impossible);
        assert!(e.prepare_rollback("0.15.1", SETUP, T0 + 200).is_err());
        assert!(e.db().path().is_some(), "the data stays open as it was");
        assert!(!kept_path(&db, "0.15.0", SETUP).exists(), "nothing downloaded");
    }

    #[test]
    fn a_file_that_does_not_match_its_release_is_never_kept() {
        let dir = tempfile::tempdir().unwrap();
        let db = dir.path().join("capital.sqlite");
        launch(&db, "0.15.0", T0).unwrap();
        // The bytes served differ from the release's list: refused.
        let tampered = MockClient::new();
        tampered.route("https://api.github.com/repos/Natsume911/Azeroth-Capital/releases/tags/v0.15.0", 200, release_json("0.15.0", SETUP));
        tampered.route("https://github.com/Natsume911/Azeroth-Capital/releases/download/v0.15.0/AzerothCapital-Windows-Setup.exe", 200, b"tampered".to_vec());
        tampered.route("https://github.com/Natsume911/Azeroth-Capital/releases/download/v0.15.0/SHA256SUMS-windows.txt", 200, format!("{}  {SETUP}\n", updates::sha256_hex(b"genuine")));
        let e = Engine::open_with_http(&db, Arc::new(tampered)).unwrap();
        assert!(e.keep_for_rollback("0.15.0", SETUP).is_err());
        assert!(!kept_path(&db, "0.15.0", SETUP).exists());
        drop(e);
        let e = Engine::open_with_http(&db, Arc::new(github("0.15.0", SETUP, b"genuine"))).unwrap();
        let kept = e.keep_for_rollback("0.15.0", SETUP).unwrap();
        assert_eq!(std::fs::read(&kept).unwrap(), b"genuine");
        // A file kept that was altered since is downloaded again.
        std::fs::write(&kept, b"altered").unwrap();
        assert_eq!(std::fs::read(e.keep_for_rollback("0.15.0", SETUP).unwrap()).unwrap(), b"genuine");
        // Names and versions from outside are checked.
        assert!(e.keep_for_rollback("0.15.0", "../evil.exe").is_err());
        assert!(e.keep_for_rollback("../0.15.0", SETUP).is_err());
        assert!(e.keep_for_rollback("dev", SETUP).is_err());
        // Kept for 0.15.0, the update to 0.15.1 keeps it; the next update
        // drops it (one previous version only).
        launch(&db, "0.15.1", T0 + 100).unwrap();
        assert!(kept.exists());
        launch(&db, "0.15.2", T0 + 200).unwrap();
        assert!(!kept.exists());
    }

    #[test]
    fn data_left_by_a_newer_version_is_offered_its_copy_from_before() {
        let dir = tempfile::tempdir().unwrap();
        let db = dir.path().join("capital.sqlite");
        assert_eq!(newer_data(&db).unwrap(), None, "no data yet");
        {
            let s = Store::open(&db).unwrap();
            s.set_setting("market", "eu/normal/horde").unwrap();
            s.backup(BackupKind::Daily, T0).unwrap();
        }
        assert_eq!(newer_data(&db).unwrap(), None, "this version's own data");
        // A newer version updated the data (one migration more).
        let supported = capital_store::schema_supported();
        {
            let conn = capital_store::rusqlite::Connection::open(&db).unwrap();
            conn.execute_batch("CREATE TABLE from_the_future (x INTEGER);").unwrap();
            conn.pragma_update(None, "user_version", supported + 1).unwrap();
        }
        assert!(Store::open(&db).is_err(), "opening refuses it");
        let n = newer_data(&db).unwrap().expect("newer");
        assert_eq!((n.schema, n.supported), (supported + 1, supported));
        let copy = n.copy.expect("the copy from before");
        let before = put_back_readable_copy(&db, &copy.name, T0 + 10).unwrap();
        assert_eq!(before.schema, supported + 1, "the newer data stays in a copy");
        assert!(put_back_readable_copy(&db, &before.name, T0 + 20).is_err(), "a copy this version cannot read is never put back");
        let s = Store::open(&db).unwrap();
        assert_eq!(s.setting("market").unwrap().as_deref(), Some("eu/normal/horde"));
        drop(s);
        // With no copy it reads: said, nothing to offer.
        capital_store::restore_file(&db, &before.name, T0 + 30).unwrap();
        for c in capital_store::backups_of(&db).into_iter().filter(|c| c.schema <= supported) {
            std::fs::remove_file(c.path).unwrap();
        }
        assert_eq!(newer_data(&db).unwrap().map(|n| n.copy), Some(None));
    }

    #[test]
    fn going_back_from_the_launch_offer_works_without_the_engine() {
        let dir = tempfile::tempdir().unwrap();
        let db = dir.path().join("capital.sqlite");
        updated_data(&db, 5);
        let mock = github("0.15.0", SETUP, b"setup");
        let path = go_back(&db, "0.15.1", SETUP, &mock, T0 + 200).unwrap();
        assert_eq!(std::fs::read(path).unwrap(), b"setup");
        assert_eq!(capital_store::peek_schema(&db).unwrap(), Some(5));
        assert!(go_back(&db, "0.15.2", SETUP, &mock, T0 + 300).is_err(), "only from the version that ran");
    }
}
