//! Copies of the database, kept beside it in `backups/`: one before every
//! migration of the schema, one a day, one before a copy is restored (so a
//! restore can be undone), and any taken by hand. Each is a whole, compact
//! database made by SQLite itself (`VACUUM INTO`, a consistent snapshot
//! even while the app writes), written under a temporary name and renamed
//! once complete, so a copy listed is never half written. The newest
//! [`BACKUPS_KEPT`] are kept, and the newest copy taken before a migration
//! besides, however old: the data as the previous version of the app left
//! it, which going back to that version puts in place ([`restore_file`]).
//!
//! A copy's file name says whose it is and what it is:
//! `<database name>-<unix time>-<kind>-v<schema>.sqlite`
//! (`capital-1797000000-daily-v21.sqlite`); the demo's copies are its own.

use std::path::{Path, PathBuf};

use capital_core::{Timestamp, DAY};
use rusqlite::{Connection, OpenFlags, OptionalExtension};

use crate::{Result, Store, StoreError};

/// Copies kept; older ones are deleted when a new one is made.
pub const BACKUPS_KEPT: usize = 7;
/// The folder beside the database.
pub const BACKUP_DIR: &str = "backups";
/// A daily copy is made when the newest is older than this.
pub const DAILY_SECS: i64 = DAY;

const SUFFIX: &str = ".sqlite";

/// What the names of a database's copies start with: its file's name.
fn prefix(db: &Path) -> String {
    let stem = db.file_stem().and_then(|s| s.to_str()).filter(|s| !s.is_empty()).unwrap_or("capital");
    format!("{stem}-")
}

/// Why a copy was made.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BackupKind {
    /// Before the schema is migrated to a new version.
    Migration,
    /// The copy of the day.
    Daily,
    /// The data as it was before a copy was restored over it.
    Restore,
    /// Asked for by the user.
    Manual,
}

impl BackupKind {
    pub fn as_str(&self) -> &'static str {
        match self {
            BackupKind::Migration => "migration",
            BackupKind::Daily => "daily",
            BackupKind::Restore => "restore",
            BackupKind::Manual => "manual",
        }
    }

    fn parse(s: &str) -> Option<BackupKind> {
        Some(match s {
            "migration" => BackupKind::Migration,
            "daily" => BackupKind::Daily,
            "restore" => BackupKind::Restore,
            "manual" => BackupKind::Manual,
            _ => return None,
        })
    }
}

/// One copy kept.
#[derive(Clone, Debug, PartialEq)]
pub struct BackupInfo {
    /// The file's name (what a restore asks for).
    pub name: String,
    pub path: PathBuf,
    pub at: Timestamp,
    pub kind: BackupKind,
    /// The schema version of the data in the copy.
    pub schema: i64,
    pub bytes: u64,
}

/// The backups folder of the database at `db`.
pub fn backup_dir(db: &Path) -> PathBuf {
    db.parent().map(|p| p.join(BACKUP_DIR)).unwrap_or_else(|| PathBuf::from(BACKUP_DIR))
}

fn file_name(prefix: &str, at: Timestamp, kind: BackupKind, schema: i64) -> String {
    format!("{prefix}{at}-{}-v{schema}{SUFFIX}", kind.as_str())
}

/// The copy a file name stands for (None for any other file).
fn parse_name(prefix: &str, name: &str) -> Option<(Timestamp, BackupKind, i64)> {
    let core = name.strip_prefix(prefix)?.strip_suffix(SUFFIX)?;
    let mut parts = core.split('-');
    let at = parts.next()?.parse::<Timestamp>().ok().filter(|t| *t >= 0)?;
    let kind = BackupKind::parse(parts.next()?)?;
    let schema = parts.next()?.strip_prefix('v')?.parse::<i64>().ok().filter(|v| *v >= 0)?;
    if parts.next().is_some() {
        return None;
    }
    Some((at, kind, schema))
}

/// The copies of the database at `db`, newest first.
pub fn list(db: &Path) -> Vec<BackupInfo> {
    list_in(&backup_dir(db), &prefix(db))
}

fn list_in(dir: &Path, prefix: &str) -> Vec<BackupInfo> {
    let Ok(entries) = std::fs::read_dir(dir) else { return Vec::new() };
    let mut out: Vec<BackupInfo> = entries
        .filter_map(|e| e.ok())
        .filter_map(|e| {
            let name = e.file_name().to_str()?.to_string();
            let (at, kind, schema) = parse_name(prefix, &name)?;
            let meta = e.metadata().ok().filter(|m| m.is_file())?;
            Some(BackupInfo { path: e.path(), name, at, kind, schema, bytes: meta.len() })
        })
        .collect();
    out.sort_by(|a, b| b.at.cmp(&a.at).then_with(|| b.name.cmp(&a.name)));
    out
}

/// Deletes all but the newest `keep` copies; `spare` (a copy about to be
/// restored) is never deleted, nor the newest copy taken before a
/// migration (the way back to the previous version's data).
fn rotate(db: &Path, keep: usize, spare: Option<&str>) {
    let mut kept = 0;
    let mut migration_seen = false;
    for b in list(db) {
        if Some(b.name.as_str()) == spare {
            continue;
        }
        let last_migration = b.kind == BackupKind::Migration && !migration_seen;
        migration_seen |= b.kind == BackupKind::Migration;
        kept += 1;
        if kept > keep && !last_migration {
            let _ = std::fs::remove_file(&b.path);
        }
    }
}

fn io(e: std::io::Error, what: &Path) -> StoreError {
    StoreError::Invalid(format!("{}: {e}", what.display()))
}

/// Copies the data `conn` holds (the database at `db`) into the backups
/// folder, then rotates the copies.
fn copy_of(conn: &Connection, db: &Path, kind: BackupKind, now: Timestamp, spare: Option<&str>) -> Result<BackupInfo> {
    let dir = backup_dir(db);
    let prefix = prefix(db);
    std::fs::create_dir_all(&dir).map_err(|e| io(e, &dir))?;
    let schema: i64 = conn.pragma_query_value(None, "user_version", |r| r.get(0))?;
    // Two copies in the same second get distinct names.
    let mut at = now.max(0);
    while dir.join(file_name(&prefix, at, kind, schema)).exists() {
        at += 1;
    }
    let name = file_name(&prefix, at, kind, schema);
    let path = dir.join(&name);
    let part = dir.join(format!("{name}.part"));
    // Copies cut halfway (the app closed, the computer shut down): never
    // finished, never listed, each as large as the data.
    for e in std::fs::read_dir(&dir).into_iter().flatten().flatten() {
        let left = e.file_name().to_str().and_then(|n| n.strip_suffix(".part")).is_some_and(|n| parse_name(&prefix, n).is_some());
        if left {
            let _ = std::fs::remove_file(e.path());
        }
    }
    let target = part.to_str().ok_or_else(|| StoreError::Invalid(format!("{}: not a valid path", part.display())))?;
    if let Err(e) = conn.execute("VACUUM INTO ?1", [target]) {
        let _ = std::fs::remove_file(&part);
        return Err(e.into());
    }
    std::fs::rename(&part, &path).map_err(|e| io(e, &path))?;
    rotate(db, BACKUPS_KEPT, spare);
    let bytes = std::fs::metadata(&path).map(|m| m.len()).unwrap_or(0);
    Ok(BackupInfo { name, path, at, kind, schema, bytes })
}

/// The schema version of the database at `db`, read without opening it
/// for writing or migrating it (None: there is no database there).
pub fn peek_schema(db: &Path) -> Result<Option<i64>> {
    if !db.is_file() {
        return Ok(None);
    }
    let conn = Connection::open_with_flags(db, OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX)?;
    Ok(Some(conn.pragma_query_value(None, "user_version", |r| r.get(0))?))
}

/// A setting of the database at `db`, read without opening it for writing
/// or migrating it (None: no database, or no such setting).
pub fn peek_setting(db: &Path, key: &str) -> Result<Option<String>> {
    if !db.is_file() {
        return Ok(None);
    }
    let conn = Connection::open_with_flags(db, OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX)?;
    Ok(conn.query_row("SELECT value FROM settings WHERE key = ?1", [key], |r| r.get(0)).optional()?)
}

/// Whether a failure says that the database's file is damaged (a page
/// that cannot be right, or no database at all), and not that the disk is
/// full or the file closed to the app.
pub fn is_damage(e: &StoreError) -> bool {
    matches!(e, StoreError::Sql(rusqlite::Error::SqliteFailure(f, _)) if matches!(f.code, rusqlite::ErrorCode::DatabaseCorrupt | rusqlite::ErrorCode::NotADatabase))
}

/// Whether the copy at `path` is a database SQLite finds whole.
fn whole(path: &Path) -> bool {
    let check = || -> rusqlite::Result<bool> {
        let conn = Connection::open_with_flags(path, OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_NO_MUTEX)?;
        conn.query_row("PRAGMA quick_check(1)", [], |r| Ok(r.get::<_, String>(0)? == "ok"))
    };
    check().unwrap_or(false)
}

/// The newest copy of the database at `db` that is whole and of a schema up
/// to `supported`: what to put in place of data that is damaged.
pub fn newest_whole(db: &Path, supported: i64) -> Option<BackupInfo> {
    list(db).into_iter().find(|b| b.schema <= supported && whole(&b.path))
}

/// Puts `copy` (None: nothing, and the app starts on empty data) in place
/// of the damaged database at `db`, which is set aside beside it with its
/// journal (`<name>-damaged-<time>.sqlite`; nothing is deleted). No
/// connection of this process may hold it open.
fn replace_damaged(db: &Path, copy: Option<&Path>, now: Timestamp) -> Result<()> {
    let beside = |extra: &str| {
        let mut name = db.as_os_str().to_owned();
        name.push(extra);
        PathBuf::from(name)
    };
    // The copy is written whole beside it first: a full disk leaves the
    // data as it is.
    let part = beside(".part");
    if let Some(copy) = copy {
        if !whole(copy) {
            return Err(StoreError::Invalid(format!("the copy {} is damaged too", copy.display())));
        }
        std::fs::copy(copy, &part).map_err(|e| {
            let _ = std::fs::remove_file(&part);
            io(e, &part)
        })?;
    }
    let mut at = now.max(0);
    let aside = |at: Timestamp| db.with_file_name(format!("{}damaged-{at}{SUFFIX}", prefix(db)));
    while aside(at).exists() {
        at += 1;
    }
    let aside = aside(at);
    for extra in ["-wal", "-shm", ""] {
        let from = beside(extra);
        if from.exists() {
            let mut to = aside.as_os_str().to_owned();
            to.push(extra);
            std::fs::rename(&from, PathBuf::from(to)).map_err(|e| io(e, &from))?;
        }
    }
    if copy.is_some() {
        std::fs::rename(&part, db).map_err(|e| io(e, db))?;
    }
    Ok(())
}

/// The database at `db` is damaged and does not open: puts the copy `name`
/// (one of [`list`]; None: empty data) in its place, the damaged file set
/// aside beside it.
pub fn put_back_over_damaged(db: &Path, name: Option<&str>, now: Timestamp) -> Result<()> {
    let copy = match name {
        Some(name) => Some(list(db).into_iter().find(|b| b.name == name).ok_or_else(|| StoreError::Invalid(format!("no copy named {name}")))?.path),
        None => None,
    };
    replace_damaged(db, copy.as_deref(), now)
}

/// Puts the copy `name` (one of [`list`]) in place of the data at `db` as
/// the copy is, whatever its schema, never migrated: going back to an older
/// version of the app, which reads only its own schema, or forward again to
/// the data a newer one left. The data as it is now is copied first (kind
/// `restore`) and returned: the way back. Works on the file itself, so no
/// [`Store`] of this process may hold it open (a connection that went on
/// writing would write into data of another schema).
pub fn restore_file(db: &Path, name: &str, now: Timestamp) -> Result<BackupInfo> {
    let chosen = list(db).into_iter().find(|b| b.name == name).ok_or_else(|| StoreError::Invalid(format!("no copy named {name}")))?;
    if !db.is_file() {
        return Err(StoreError::Invalid(format!("no database at {}", db.display())));
    }
    let mut conn = Connection::open(db)?;
    conn.busy_timeout(std::time::Duration::from_secs(5))?;
    let before = copy_of(&conn, db, BackupKind::Restore, now, Some(name))?;
    conn.restore("main", &chosen.path, rusqlite::backup::NO_PROGRESS)?;
    // Everything into the file itself before it is left to another
    // version (a journal of this connection's is not read by an older one
    // that opens it otherwise).
    conn.query_row("PRAGMA wal_checkpoint(TRUNCATE)", [], |_| Ok(())).ok();
    Ok(before)
}

impl Store {
    /// The database file (None in memory).
    pub fn path(&self) -> Option<&Path> {
        self.path.as_deref()
    }

    /// The backups folder (None in memory).
    pub fn backup_dir(&self) -> Option<PathBuf> {
        self.path().map(backup_dir)
    }

    /// The copies kept, newest first.
    pub fn backups(&self) -> Vec<BackupInfo> {
        self.path().map(list).unwrap_or_default()
    }

    /// Copies the database now. None in memory.
    pub fn backup(&self, kind: BackupKind, now: Timestamp) -> Result<Option<BackupInfo>> {
        self.backup_sparing(kind, now, None)
    }

    pub(crate) fn backup_sparing(&self, kind: BackupKind, now: Timestamp, spare: Option<&str>) -> Result<Option<BackupInfo>> {
        let Some(db) = self.path.clone() else { return Ok(None) };
        copy_of(&self.conn, &db, kind, now, spare).map(Some)
    }

    /// The copy of the day: made when none is newer than a day.
    pub fn daily_backup(&self, now: Timestamp) -> Result<Option<BackupInfo>> {
        if self.backups().first().is_some_and(|b| now - b.at < DAILY_SECS && b.at <= now) {
            return Ok(None);
        }
        self.backup(BackupKind::Daily, now)
    }

    /// Puts the copy `name` (one of [`Store::backups`]) in place of the
    /// data: the data as it is now is copied first (kind `restore`, so this
    /// can be undone), the copy is written into the database by SQLite's
    /// backup API, then the connection is opened again (and migrated, for
    /// a copy made by an older version). Returns the copy of the data as
    /// it was; None when the data is damaged and cannot be copied: its file
    /// is then set aside beside the new one ([`put_back_over_damaged`]).
    pub fn restore_backup(&mut self, name: &str, now: Timestamp) -> Result<Option<BackupInfo>> {
        let path = self.path.clone().ok_or_else(|| StoreError::Invalid("the database is in memory".into()))?;
        let chosen = self.backups().into_iter().find(|b| b.name == name).ok_or_else(|| StoreError::Invalid(format!("no copy named {name}")))?;
        if chosen.schema > crate::schema::MIGRATIONS.len() as i64 {
            return Err(StoreError::TooNew { found: chosen.schema, supported: crate::schema::MIGRATIONS.len() as i64 });
        }
        let before = match self.backup_sparing(BackupKind::Restore, now, Some(name)) {
            Ok(before) => before,
            Err(e) if is_damage(&e) => {
                // The file is let go of before it is moved (Windows moves
                // no file that is open).
                self.conn = Connection::open_in_memory()?;
                let put = replace_damaged(&path, Some(&chosen.path), now);
                *self = Store::open(&path)?;
                return put.map(|()| None);
            }
            Err(e) => return Err(e),
        };
        self.conn.restore("main", &chosen.path, rusqlite::backup::NO_PROGRESS)?;
        // A fresh connection on the restored data: no statement or cache
        // of the data that was replaced survives.
        *self = Store::open(&path)?;
        Ok(before)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A database with a copy, then damaged by `harm`.
    fn harmed(harm: impl Fn(&mut Vec<u8>)) -> (tempfile::TempDir, PathBuf, String) {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("capital.sqlite");
        let s = Store::open(&path).unwrap();
        for k in 0..3_000 {
            s.set_setting(&format!("k{k:05}"), &"x".repeat(300)).unwrap();
        }
        let copy = s.backup(BackupKind::Manual, 1_800_000_000).unwrap().unwrap();
        s.vacuum().unwrap();
        drop(s);
        let mut file = std::fs::read(&path).unwrap();
        harm(&mut file);
        std::fs::write(&path, file).unwrap();
        (dir, path, copy.name)
    }

    fn aside(dir: &Path) -> usize {
        std::fs::read_dir(dir).unwrap().flatten().filter(|e| e.file_name().to_string_lossy().starts_with("capital-damaged-") && e.file_name().to_string_lossy().ends_with(".sqlite")).count()
    }

    /// One bad page among the data: the app opens, no copy of it can be
    /// made, and a copy kept goes back in all the same.
    #[test]
    fn a_copy_is_put_back_over_a_damaged_page() {
        let (dir, path, name) = harmed(|f| {
            let mid = f.len() / 4096 / 2 * 4096;
            f[mid..mid + 4096].fill(0xA5);
        });
        let mut s = Store::open(&path).expect("it still opens");
        assert!(is_damage(&s.backup(BackupKind::Manual, 1_800_000_100).unwrap_err()));
        assert_eq!(s.restore_backup(&name, 1_800_000_200).unwrap(), None, "no copy of damaged data");
        assert_eq!(s.setting("k02999").unwrap().map(|v| v.len()), Some(300));
        s.set_setting("after", "1").unwrap();
        s.backup(BackupKind::Manual, 1_800_000_300).unwrap().expect("copies are made again");
        assert_eq!(aside(dir.path()), 1);
    }

    /// The head of the file gone: it does not open, the newest whole copy
    /// is found (not a newer damaged one) and put in its place.
    #[test]
    fn data_that_does_not_open_gives_way_to_the_newest_whole_copy() {
        let (dir, path, name) = harmed(|f| f[..4096].fill(0));
        let e = Store::open(&path).err().expect("it does not open");
        assert!(is_damage(&e), "{e}");
        std::fs::write(backup_dir(&path).join("capital-1800000900-daily-v1.sqlite"), vec![7u8; 9_000]).unwrap();
        let supported = crate::schema::MIGRATIONS.len() as i64;
        assert_eq!(newest_whole(&path, supported).map(|b| b.name), Some(name.clone()));
        assert!(newest_whole(&path, 0).is_none());
        assert!(put_back_over_damaged(&path, Some("capital-1800000900-daily-v1.sqlite"), 5).is_err() && aside(dir.path()) == 0, "a damaged copy changes nothing");
        put_back_over_damaged(&path, Some(&name), 1_800_001_000).unwrap();
        assert_eq!(Store::open(&path).unwrap().setting("k00000").unwrap().map(|v| v.len()), Some(300));
        assert_eq!(aside(dir.path()), 1);
        put_back_over_damaged(&path, None, 1_800_001_000).unwrap();
        assert_eq!(Store::open(&path).unwrap().setting("k00000").unwrap(), None, "empty data");
        assert_eq!(aside(dir.path()), 2);
    }

    #[test]
    fn names_say_whose_and_what_a_copy_is() {
        let p = prefix(Path::new("/data/capital.sqlite"));
        let n = file_name(&p, 1_797_000_000, BackupKind::Migration, 26);
        assert_eq!(n, "capital-1797000000-migration-v26.sqlite");
        assert_eq!(parse_name(&p, &n), Some((1_797_000_000, BackupKind::Migration, 26)));
        for bad in ["capital-1-daily-v2.sqlite.part", "capital-x-daily-v2.sqlite", "capital-1-other-v2.sqlite", "capital-1-daily-2.sqlite", "notes.txt", "capital-1-daily-v2-x.sqlite", "capital--1-daily-v2.sqlite", "demo-1-daily-v2.sqlite"] {
            assert_eq!(parse_name(&p, bad), None, "{bad}");
        }
        assert_eq!(prefix(Path::new("/data/demo.sqlite")), "demo-");
        assert_eq!(backup_dir(Path::new("/data/capital.sqlite")), Path::new("/data/backups"));
    }
}
