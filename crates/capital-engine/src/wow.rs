//! Locating the game installation, its SavedVariables and installing the
//! addon. Cross-platform: only `std::fs`, and on Windows two questions to
//! the system (where the game was installed, which drives are fixed).

use std::path::{Path, PathBuf};
use std::time::SystemTime;

use crate::{EngineError, Result};

pub const ADDON_NAME: &str = "AzerothCapital";
/// The world catalogue: a load-on-demand addon of its own that travels
/// beside the addon (its data file is generated at release).
pub const WORLD_NAME: &str = "AzerothCapital_World";
const WORLD_DATA: &str = "WorldData.lua";
pub const SAVED_VARIABLES_FILE: &str = "AzerothCapital.lua";

/// Usual locations of the `_forever_` folder.
pub fn default_install_candidates() -> Vec<PathBuf> {
    #[cfg(windows)]
    {
        windows_candidates(installed_path().as_deref(), &fixed_drives())
    }
    #[cfg(not(windows))]
    {
        let mut v = Vec::new();
        if cfg!(target_os = "macos") {
            v.push(PathBuf::from("/Applications/World of Warcraft/_forever_"));
            if let Some(home) = std::env::var_os("HOME") {
                v.push(PathBuf::from(home).join("Applications/World of Warcraft/_forever_"));
            }
        }
        v
    }
}

/// Where the game may be on Windows: beside the World of Warcraft that
/// Battle.net says it installed (`installed`: its folder, or that of one of
/// its versions, `_retail_`), then in the usual folders of every drive.
#[cfg(any(windows, test))]
fn windows_candidates(installed: Option<&str>, drives: &[char]) -> Vec<PathBuf> {
    let mut games = Vec::new();
    let installed = installed.unwrap_or("").trim().trim_end_matches('\\');
    if !installed.is_empty() {
        games.push(match installed.rsplit_once('\\') {
            Some((game, version)) if version.starts_with('_') && version.ends_with('_') => game.to_string(),
            _ => installed.to_string(),
        });
    }
    for drive in drives {
        for folder in ["Program Files (x86)\\", "Program Files\\", "Games\\", ""] {
            games.push(format!("{drive}:\\{folder}World of Warcraft"));
        }
    }
    games.iter().map(|game| PathBuf::from(format!("{game}\\_forever_"))).collect()
}

/// The folder Battle.net wrote in the registry when it installed World of
/// Warcraft. Only a hint: like the others it is used if the game is there.
#[cfg(windows)]
fn installed_path() -> Option<String> {
    #[link(name = "advapi32")]
    extern "system" {
        fn RegGetValueW(key: isize, sub_key: *const u16, value: *const u16, flags: u32, kind: *mut u32, data: *mut u16, bytes: *mut u32) -> i32;
    }
    const HKEY_LOCAL_MACHINE: isize = 0x8000_0002_u32 as i32 as isize;
    const RRF_RT_REG_SZ: u32 = 2;
    let wide = |s: &str| s.encode_utf16().chain([0]).collect::<Vec<u16>>();
    let (key, value) = (wide("SOFTWARE\\WOW6432Node\\Blizzard Entertainment\\World of Warcraft"), wide("InstallPath"));
    let mut path = [0_u16; 1024];
    let mut bytes = std::mem::size_of_val(&path) as u32;
    // SAFETY: the two names end with a NUL and `path` holds `bytes` bytes;
    // all outlive the call, which writes no more than that and a NUL.
    let status = unsafe { RegGetValueW(HKEY_LOCAL_MACHINE, key.as_ptr(), value.as_ptr(), RRF_RT_REG_SZ, std::ptr::null_mut(), path.as_mut_ptr(), &mut bytes) };
    let length = path.iter().position(|c| *c == 0)?;
    (status == 0).then(|| String::from_utf16_lossy(&path[..length]))
}

/// The letters of the fixed drives (a network drive that does not answer
/// would hold the search up).
#[cfg(windows)]
fn fixed_drives() -> Vec<char> {
    #[link(name = "kernel32")]
    extern "system" {
        fn GetDriveTypeW(root: *const u16) -> u32;
    }
    const DRIVE_FIXED: u32 = 3;
    ('A'..='Z')
        .filter(|letter| {
            let root = [*letter as u16, u16::from(b':'), u16::from(b'\\'), 0];
            // SAFETY: `root` ends with a NUL and outlives the call, which
            // only reads it.
            unsafe { GetDriveTypeW(root.as_ptr()) == DRIVE_FIXED }
        })
        .collect()
}

/// The Forever installation at a usual place; of two, the one played last
/// (a copy left on an old drive is not the player's game).
pub fn detect_install() -> Option<PathBuf> {
    played_last(default_install_candidates())
}

fn played_last(candidates: Vec<PathBuf>) -> Option<PathBuf> {
    // (`max_by_key` keeps the last of two equals: turned round, the first.)
    candidates.into_iter().rev().filter(|p| looks_like_install(p)).max_by_key(|p| last_played(p))
}

/// When the game at `forever_root` last wrote to disk: its own settings,
/// as it closes, or the addon's saves.
fn last_played(forever_root: &Path) -> Option<SystemTime> {
    let mut files = find_saved_variables(forever_root);
    files.push(forever_root.join("WTF").join("Config.wtf"));
    files.iter().filter_map(|p| std::fs::metadata(p).ok()?.modified().ok()).max()
}

/// A `_forever_` folder contains `Interface` or `WTF` (created on first run).
/// One just installed, never opened, is known by its name and the game's
/// program in it: the addon can go in before the first run.
pub fn looks_like_install(path: &Path) -> bool {
    path.is_dir() && (path.join("Interface").is_dir() || path.join("WTF").is_dir() || (path.file_name().is_some_and(|n| n.eq_ignore_ascii_case("_forever_")) && holds_the_program(path)))
}

/// Whether the game's program is in `dir`: `Wow….exe`, or an app on the Mac.
fn holds_the_program(dir: &Path) -> bool {
    let Ok(entries) = std::fs::read_dir(dir) else { return false };
    entries.flatten().any(|e| {
        let name = e.file_name().to_string_lossy().to_ascii_lowercase();
        name.ends_with(".app") || (name.starts_with("wow") && name.ends_with(".exe"))
    })
}

/// Whether `path` is a real directory (`dir`) or regular file, not a
/// symbolic link to one.
fn is_plain(path: &Path, dir: bool) -> bool {
    std::fs::symlink_metadata(path).map(|m| if dir { m.file_type().is_dir() } else { m.file_type().is_file() }).unwrap_or(false)
}

pub fn addon_dir(forever_root: &Path) -> PathBuf {
    forever_root.join("Interface").join("AddOns").join(ADDON_NAME)
}

/// Every `WTF/Account/<ACCOUNT>/SavedVariables/AzerothCapital.lua` (one
/// Battle.net login can have several game accounts).
pub fn find_saved_variables(forever_root: &Path) -> Vec<PathBuf> {
    let accounts = forever_root.join("WTF").join("Account");
    let Ok(entries) = std::fs::read_dir(&accounts) else { return Vec::new() };
    let mut out: Vec<PathBuf> = entries
        .filter_map(|e| e.ok())
        .filter(|e| e.file_type().map(|t| t.is_dir()).unwrap_or(false))
        .map(|e| e.path().join("SavedVariables").join(SAVED_VARIABLES_FILE))
        .filter(|p| p.is_file())
        .collect();
    out.sort();
    out
}

/// Files the addon is made of: anything else in the source folder is
/// ignored when installing.
fn allowed_addon_file(name: &str) -> bool {
    let lower = name.to_ascii_lowercase();
    !lower.starts_with('.') && [".toc", ".lua", ".xml", ".md", ".txt", ".tga", ".blp", ".ttf"].iter().any(|ext| lower.ends_with(ext))
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct InstallReport {
    pub path: String,
    pub files: u32,
    pub replaced_previous: bool,
    /// The .toc changed (a file added or removed): the game reads it only
    /// when it starts, so /reload is not enough.
    pub restart_game: bool,
}

/// Installs (or updates) the addon from `source` (a folder containing
/// `AzerothCapital.toc`) into the game's AddOns folder.
///
/// The copy goes to a temporary sibling folder first and is swapped in
/// with a rename, so a failure never leaves a half-installed addon.
/// Symbolic links are never followed and only addon file types are copied.
/// The generated `Data/AppData.lua` of a previous installation is kept.
pub fn install_addon(source: &Path, forever_root: &Path) -> Result<InstallReport> {
    if !source.join("AzerothCapital.toc").is_file() {
        return Err(EngineError::Invalid(format!("{} does not contain AzerothCapital.toc", source.display())));
    }
    if !looks_like_install(forever_root) {
        return Err(EngineError::Invalid(format!("{} does not look like a WoW Forever folder (_forever_)", forever_root.display())));
    }
    let addons = forever_root.join("Interface").join("AddOns");
    std::fs::create_dir_all(&addons).map_err(io)?;
    let target = addons.join(ADDON_NAME);
    let staging = addons.join(format!(".{ADDON_NAME}.installing"));
    if staging.exists() {
        std::fs::remove_dir_all(&staging).map_err(io)?;
    }
    let files = copy_tree(source, &staging, 0)?;
    let previous_data = target.join("Data").join(crate::addon_data::FILE_NAME);
    // Only a plain file is carried over: a symbolic link (here or as the
    // Data folder) is not followed.
    if is_plain(&target.join("Data"), true) && is_plain(&previous_data, false) {
        let dst = staging.join("Data").join(crate::addon_data::FILE_NAME);
        std::fs::create_dir_all(dst.parent().expect("has parent")).map_err(io)?;
        std::fs::copy(&previous_data, &dst).map_err(io)?;
    }
    let replaced = target.exists();
    let toc = |dir: &Path| std::fs::read(dir.join("AzerothCapital.toc")).ok();
    let restart_game = replaced && (toc(&target) != toc(source) || lacks_a_file(source, &target, 0));
    if replaced {
        let old = addons.join(format!(".{ADDON_NAME}.old"));
        if old.exists() {
            std::fs::remove_dir_all(&old).map_err(io)?;
        }
        std::fs::rename(&target, &old).map_err(io)?;
        if let Err(e) = std::fs::rename(&staging, &target) {
            let _ = std::fs::rename(&old, &target);
            return Err(io(e));
        }
        let _ = std::fs::remove_dir_all(&old);
    } else {
        std::fs::rename(&staging, &target).map_err(io)?;
    }
    // The world catalogue beside it, when the app carries one (with its
    // data): installed the same way. A new or changed addon folder is read
    // by the game only at start.
    let (mut files, mut restart_game) = (files, restart_game);
    if let Some(world) = bundled_world(source) {
        let (copied, changed) = install_world(&world, &addons)?;
        files += copied;
        restart_game = restart_game || changed;
    }
    Ok(InstallReport { path: target.display().to_string(), files, replaced_previous: replaced, restart_game })
}

/// The world catalogue the app carries beside the addon at `source`: its
/// folder, when it holds the .toc and the data file (the data is generated
/// at release: a folder without it is not a catalogue).
fn bundled_world(source: &Path) -> Option<PathBuf> {
    source.parent().map(|p| p.join(WORLD_NAME)).filter(|w| w.join(format!("{WORLD_NAME}.toc")).is_file() && w.join(WORLD_DATA).is_file())
}

/// The installed world catalogue against the bundled one at `bundled`,
/// compared cheaply: its .toc byte for byte (it carries the version), the
/// size of its data file and that no file is missing. `WorldMissing` when it is not installed (or
/// lacks its data), `Outdated` when it differs, `None` when it matches.
fn world_state(bundled: &Path, addons: &Path) -> Option<AddonState> {
    let target = addons.join(WORLD_NAME);
    let toc = format!("{WORLD_NAME}.toc");
    if !target.join(&toc).is_file() || !target.join(WORLD_DATA).is_file() {
        return Some(AddonState::WorldMissing);
    }
    let size = |dir: &Path| std::fs::metadata(dir.join(WORLD_DATA)).ok().map(|m| m.len());
    let same = std::fs::read(target.join(&toc)).ok() == std::fs::read(bundled.join(&toc)).ok() && size(&target) == size(bundled) && !lacks_a_file(bundled, &target, 0);
    (!same).then_some(AddonState::Outdated)
}

/// Swaps in the world catalogue folder; returns the files copied and
/// whether the installed one was missing or different.
fn install_world(source: &Path, addons: &Path) -> Result<(u32, bool)> {
    let target = addons.join(WORLD_NAME);
    let staging = addons.join(format!(".{WORLD_NAME}.installing"));
    if staging.exists() {
        std::fs::remove_dir_all(&staging).map_err(io)?;
    }
    let files = copy_tree(source, &staging, 0)?;
    let toc = |dir: &Path| std::fs::read(dir.join(format!("{WORLD_NAME}.toc"))).ok();
    let changed = toc(&target) != toc(source) || lacks_a_file(source, &target, 0);
    if target.exists() {
        let old = addons.join(format!(".{WORLD_NAME}.old"));
        if old.exists() {
            std::fs::remove_dir_all(&old).map_err(io)?;
        }
        std::fs::rename(&target, &old).map_err(io)?;
        if let Err(e) = std::fs::rename(&staging, &target) {
            let _ = std::fs::rename(&old, &target);
            return Err(io(e));
        }
        let _ = std::fs::remove_dir_all(&old);
    } else {
        std::fs::rename(&staging, &target).map_err(io)?;
    }
    Ok((files, changed))
}

/// Where the installed addon stands against the copy bundled with the app.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AddonState {
    Missing,
    Outdated,
    /// The addon is the app's, but the world catalogue the app carries
    /// beside it is not installed: an update puts it in.
    WorldMissing,
    Current,
}

impl AddonState {
    pub fn as_str(self) -> &'static str {
        match self {
            AddonState::Missing => "missing",
            AddonState::Outdated => "outdated",
            AddonState::WorldMissing => "world_missing",
            AddonState::Current => "current",
        }
    }
}

/// `## Version: 1.2.3` of a TOC, as numbers.
fn toc_version(dir: &Path) -> Option<(u32, u32, u32)> {
    let text = std::fs::read_to_string(dir.join("AzerothCapital.toc")).ok()?;
    let v = text.lines().find_map(|l| l.trim().strip_prefix("## Version:"))?.trim().to_string();
    let mut parts = v.split('.').map(|p| p.trim().parse::<u32>().ok());
    Some((parts.next()??, parts.next().flatten().unwrap_or(0), parts.next().flatten().unwrap_or(0)))
}

/// Compares the installed addon with `source`, file by file. The generated
/// `Data/AppData.lua` is the app's export, not part of the addon. A newer
/// version installed another way (an addon manager such as CurseForge) is
/// current: the app never puts an older copy over it. When the app carries
/// the world catalogue beside the addon, an addon current without it (or
/// with another copy of it) is not: updated another way, or installed
/// before the app carried one, it would never get it otherwise.
pub fn addon_state(source: &Path, forever_root: &Path) -> AddonState {
    let addons = forever_root.join("Interface").join("AddOns");
    let target = addons.join(ADDON_NAME);
    if !target.join("AzerothCapital.toc").is_file() {
        return AddonState::Missing;
    }
    if let (Some(installed), Some(bundled)) = (toc_version(&target), toc_version(source)) {
        if installed > bundled {
            return AddonState::Current;
        }
    }
    if !same_tree(source, &target, 0) {
        return AddonState::Outdated;
    }
    bundled_world(source).and_then(|world| world_state(&world, &addons)).unwrap_or(AddonState::Current)
}

/// Whether a file of the addon at `from` is not in the copy at `to`: a copy
/// left incomplete, and a file the running game does not know (it reads the
/// list of files only when it starts, whatever the .toc says).
fn lacks_a_file(from: &Path, to: &Path, depth: u32) -> bool {
    let Ok(entries) = std::fs::read_dir(from) else { return false };
    entries.flatten().any(|entry| {
        let Ok(kind) = entry.file_type() else { return false };
        let name = entry.file_name();
        let name_str = name.to_string_lossy();
        if kind.is_dir() {
            return depth < 4 && !name_str.starts_with('.') && lacks_a_file(&entry.path(), &to.join(&name), depth + 1);
        }
        kind.is_file() && allowed_addon_file(&name_str) && name_str != crate::addon_data::FILE_NAME && !to.join(&name).is_file()
    })
}

fn same_tree(from: &Path, to: &Path, depth: u32) -> bool {
    if depth > 4 {
        return true;
    }
    let Ok(entries) = std::fs::read_dir(from) else { return false };
    for entry in entries.flatten() {
        let Ok(kind) = entry.file_type() else { return false };
        let name = entry.file_name();
        let name_str = name.to_string_lossy();
        if kind.is_symlink() || name_str.starts_with('.') || name_str == crate::addon_data::FILE_NAME {
            continue;
        }
        if kind.is_dir() {
            if !same_tree(&entry.path(), &to.join(&name), depth + 1) {
                return false;
            }
        } else if kind.is_file() && allowed_addon_file(&name_str) {
            match (std::fs::read(entry.path()), std::fs::read(to.join(&name))) {
                (Ok(a), Ok(b)) if a == b => {}
                _ => return false,
            }
        }
    }
    true
}

fn copy_tree(from: &Path, to: &Path, depth: u32) -> Result<u32> {
    if depth > 4 {
        return Ok(0);
    }
    std::fs::create_dir_all(to).map_err(io)?;
    let mut n = 0;
    for entry in std::fs::read_dir(from).map_err(io)? {
        let entry = entry.map_err(io)?;
        let kind = entry.file_type().map_err(io)?; // does not follow symlinks
        let name = entry.file_name();
        let name_str = name.to_string_lossy();
        if kind.is_symlink() || name_str.starts_with('.') {
            continue;
        }
        if kind.is_dir() {
            n += copy_tree(&entry.path(), &to.join(&name), depth + 1)?;
        } else if kind.is_file() && allowed_addon_file(&name_str) {
            std::fs::copy(entry.path(), to.join(&name)).map_err(io)?;
            n += 1;
        }
    }
    Ok(n)
}

fn io(e: std::io::Error) -> EngineError {
    EngineError::Io(e.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fake_install(root: &Path) {
        std::fs::create_dir_all(root.join("Interface/AddOns")).unwrap();
        for acc in ["12345#1", "12345#2", "EMPTY"] {
            std::fs::create_dir_all(root.join("WTF/Account").join(acc).join("SavedVariables")).unwrap();
        }
        for acc in ["12345#1", "12345#2"] {
            std::fs::write(root.join("WTF/Account").join(acc).join("SavedVariables").join(SAVED_VARIABLES_FILE), "x").unwrap();
        }
    }

    #[test]
    fn finds_saved_variables_of_every_account() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().join("_forever_");
        fake_install(&root);
        assert!(looks_like_install(&root));
        assert_eq!(find_saved_variables(&root).len(), 2);
        assert!(find_saved_variables(dir.path()).is_empty());
    }

    #[test]
    fn looks_for_the_game_on_every_drive_and_beside_the_installed_one() {
        let at = |installed: Option<&str>, drives: &[char]| -> Vec<String> { windows_candidates(installed, drives).iter().map(|p| p.display().to_string()).collect() };
        // Battle.net names the folder of one version, or the game's.
        for installed in ["E:\\Giochi\\World of Warcraft\\_retail_\\", "E:\\Giochi\\World of Warcraft\\_forever_", "E:\\Giochi\\World of Warcraft\\", "E:\\Giochi\\World of Warcraft"] {
            assert_eq!(at(Some(installed), &[]), ["E:\\Giochi\\World of Warcraft\\_forever_"], "{installed}");
        }
        assert!(at(Some(""), &[]).is_empty() && at(None, &[]).is_empty());
        // The usual folders of each fixed drive, the four of before included.
        let all = at(None, &['C', 'D', 'E']);
        assert_eq!(all.len(), 12);
        for usual in ["C:\\Program Files (x86)", "C:\\Program Files", "C:\\Games", "D:\\Games", "E:\\Games", "E:"] {
            assert!(all.contains(&format!("{usual}\\World of Warcraft\\_forever_")), "{usual}");
        }
    }

    #[test]
    fn of_two_installations_takes_the_one_played_last() {
        let dir = tempfile::tempdir().unwrap();
        let root = |name: &str| dir.path().join(name).join("_forever_");
        let candidates = || vec![root("gone"), root("old"), root("new")];
        assert_eq!(played_last(candidates()), None);
        for name in ["old", "new"] {
            std::fs::create_dir_all(root(name).join("Interface")).unwrap();
        }
        assert_eq!(played_last(candidates()), Some(root("old")), "never played: the likeliest place");
        let closed = |name: &str, at: u64| {
            std::fs::create_dir_all(root(name).join("WTF")).unwrap();
            let file = std::fs::File::create(root(name).join("WTF/Config.wtf")).unwrap();
            file.set_modified(SystemTime::UNIX_EPOCH + std::time::Duration::from_secs(at)).unwrap();
        };
        closed("new", 1_000);
        assert_eq!(played_last(candidates()), Some(root("new")));
        closed("old", 2_000);
        assert_eq!(played_last(candidates()), Some(root("old")));
        // The addon's saves say it too.
        fake_install(&root("new"));
        assert_eq!(played_last(candidates()), Some(root("new")));
    }

    /// Every file of the addon in this repository reaches the game: a kind
    /// of file the copy does not know would be left out in silence.
    #[test]
    fn installs_every_file_of_the_real_addon() {
        fn files(dir: &Path, base: &Path, out: &mut Vec<PathBuf>) {
            for entry in std::fs::read_dir(dir).unwrap().flatten() {
                if entry.file_name().to_string_lossy().starts_with('.') {
                    continue;
                }
                let path = entry.path();
                if path.is_dir() { files(&path, base, out) } else { out.push(path.strip_prefix(base).unwrap().to_path_buf()) }
            }
        }
        let source = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../addon/AzerothCapital");
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().join("_forever_");
        fake_install(&root);
        install_addon(&source, &root).unwrap();
        let (mut ours, mut theirs) = (Vec::new(), Vec::new());
        files(&source, &source, &mut ours);
        files(&addon_dir(&root), &addon_dir(&root), &mut theirs);
        ours.sort();
        theirs.sort();
        assert!(ours.iter().any(|p| p.ends_with("Media/Fonts/Text.ttf")));
        assert_eq!(ours, theirs);
        assert_ne!(addon_state(&source, &root), AddonState::Outdated);
        // One left out by an earlier app is put back, with the game to restart.
        std::fs::remove_file(addon_dir(&root).join("Media/Fonts/Text.ttf")).unwrap();
        assert_eq!(addon_state(&source, &root), AddonState::Outdated);
        assert!(install_addon(&source, &root).unwrap().restart_game);
        assert!(addon_dir(&root).join("Media/Fonts/Text.ttf").is_file());
    }

    #[test]
    fn installs_and_updates_addon_safely() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().join("_forever_");
        fake_install(&root);
        let src = dir.path().join("src");
        std::fs::create_dir_all(src.join("Data")).unwrap();
        std::fs::write(src.join("AzerothCapital.toc"), "## Interface: 16001").unwrap();
        std::fs::write(src.join("Core.lua"), "-- core").unwrap();
        std::fs::write(src.join("evil.sh"), "rm -rf /").unwrap();
        std::fs::write(src.join(".hidden.lua"), "x").unwrap();
        std::fs::write(src.join("Data/AppData.lua"), "AzerothCapitalAppData = {}").unwrap();
        #[cfg(unix)]
        std::os::unix::fs::symlink("/etc/passwd", src.join("link.lua")).unwrap();

        assert_eq!(addon_state(&src, &root), AddonState::Missing);
        let r = install_addon(&src, &root).unwrap();
        assert!(!r.replaced_previous);
        assert_eq!(addon_state(&src, &root), AddonState::Current);
        let target = addon_dir(&root);
        assert!(target.join("Core.lua").is_file());
        assert!(!target.join("evil.sh").exists());
        assert!(!target.join(".hidden.lua").exists());
        assert!(!target.join("link.lua").exists());

        // The user's generated data survives an update.
        std::fs::write(target.join("Data/AppData.lua"), "AzerothCapitalAppData = { version = 1 }").unwrap();
        let r = install_addon(&src, &root).unwrap();
        assert!(r.replaced_previous);
        assert!(!r.restart_game, "same file list: /reload is enough");
        assert!(std::fs::read_to_string(target.join("Data/AppData.lua")).unwrap().contains("version = 1"));
        assert_eq!(addon_state(&src, &root), AddonState::Current, "the app's export is not part of the addon");
        std::fs::write(src.join("Core.lua"), "-- core, new version").unwrap();
        assert_eq!(addon_state(&src, &root), AddonState::Outdated);
        std::fs::write(src.join("AzerothCapital.toc"), "## Interface: 16001\nCore.lua\nNew.lua").unwrap();
        assert!(install_addon(&src, &root).unwrap().restart_game, "a file added to the .toc needs a restart");
        // A newer version from an addon manager is left alone.
        std::fs::write(target.join("AzerothCapital.toc"), "## Interface: 16001\n## Version: 0.4.0\nCore.lua").unwrap();
        std::fs::write(src.join("AzerothCapital.toc"), "## Interface: 16001\n## Version: 0.3.9\nCore.lua").unwrap();
        assert_eq!(addon_state(&src, &root), AddonState::Current, "never downgraded");
        std::fs::write(src.join("AzerothCapital.toc"), "## Interface: 16001\n## Version: 0.4.1\nCore.lua").unwrap();
        assert_eq!(addon_state(&src, &root), AddonState::Outdated, "the app's newer copy replaces it");
        let leftovers: Vec<_> = std::fs::read_dir(root.join("Interface/AddOns")).unwrap().filter_map(|e| e.ok()).map(|e| e.file_name()).collect();
        assert_eq!(leftovers.len(), 1, "{leftovers:?}");
    }

    #[test]
    fn installs_the_world_catalogue_beside_it() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().join("_forever_");
        fake_install(&root);
        let src = dir.path().join("Addon").join(ADDON_NAME);
        std::fs::create_dir_all(&src).unwrap();
        std::fs::write(src.join("AzerothCapital.toc"), "## Interface: 16001").unwrap();
        // Without its data file, the catalogue is not installed.
        let world = dir.path().join("Addon").join(WORLD_NAME);
        std::fs::create_dir_all(&world).unwrap();
        std::fs::write(world.join("AzerothCapital_World.toc"), "## Interface: 16001\n## LoadOnDemand: 1\nWorldData.lua").unwrap();
        install_addon(&src, &root).unwrap();
        assert!(!root.join("Interface/AddOns").join(WORLD_NAME).exists());
        std::fs::write(world.join(WORLD_DATA), "AzerothCapitalWorld = {}").unwrap();
        let r = install_addon(&src, &root).unwrap();
        assert!(root.join("Interface/AddOns").join(WORLD_NAME).join(WORLD_DATA).is_file());
        assert!(r.restart_game, "a new addon folder is read at start");
        let r = install_addon(&src, &root).unwrap();
        assert!(!r.restart_game, "the same catalogue again: /reload is enough");
        let leftovers: Vec<_> = std::fs::read_dir(root.join("Interface/AddOns")).unwrap().filter_map(|e| e.ok()).map(|e| e.file_name()).collect();
        assert_eq!(leftovers.len(), 2, "{leftovers:?}");
    }

    #[test]
    fn an_addon_without_the_world_catalogue_the_app_carries_is_not_current() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().join("_forever_");
        fake_install(&root);
        let src = dir.path().join("Addon").join(ADDON_NAME);
        std::fs::create_dir_all(&src).unwrap();
        std::fs::write(src.join("AzerothCapital.toc"), "## Interface: 16001\n## Version: 0.10.0").unwrap();
        std::fs::write(src.join("Core.lua"), "-- core").unwrap();
        // The addon installed before the app carried a catalogue.
        install_addon(&src, &root).unwrap();
        assert_eq!(addon_state(&src, &root), AddonState::Current);
        // The app now carries one: the addon is the same, the catalogue
        // is missing (what the 0.10.0 self-test found).
        let world = dir.path().join("Addon").join(WORLD_NAME);
        std::fs::create_dir_all(&world).unwrap();
        std::fs::write(world.join("AzerothCapital_World.toc"), "## Interface: 16001\n## Version: 0.10.0\nWorldData.lua").unwrap();
        std::fs::write(world.join(WORLD_DATA), "AzerothCapitalWorld = { merchants = {} }").unwrap();
        assert_eq!(addon_state(&src, &root), AddonState::WorldMissing);
        assert_eq!(AddonState::WorldMissing.as_str(), "world_missing");
        // The update puts it in.
        install_addon(&src, &root).unwrap();
        assert_eq!(addon_state(&src, &root), AddonState::Current);
        // A catalogue of another size, or another .toc: out of date.
        let installed = root.join("Interface/AddOns").join(WORLD_NAME);
        std::fs::write(installed.join(WORLD_DATA), "AzerothCapitalWorld = {}").unwrap();
        assert_eq!(addon_state(&src, &root), AddonState::Outdated);
        install_addon(&src, &root).unwrap();
        std::fs::write(installed.join("AzerothCapital_World.toc"), "## Interface: 16001\n## Version: 0.9.9\nWorldData.lua").unwrap();
        assert_eq!(addon_state(&src, &root), AddonState::Outdated);
        // Another file of it gone (0.20's prices, which its .toc named: the
        // game said "Error loading" at every login): put back, and the game
        // needs a restart to know it, whatever the .toc says.
        std::fs::write(world.join("Extra.lua"), "Extra = 1").unwrap();
        assert!(install_addon(&src, &root).unwrap().restart_game);
        assert_eq!(addon_state(&src, &root), AddonState::Current);
        std::fs::remove_file(installed.join("Extra.lua")).unwrap();
        assert_eq!(addon_state(&src, &root), AddonState::Outdated);
        assert!(install_addon(&src, &root).unwrap().restart_game);
        assert!(!install_addon(&src, &root).unwrap().restart_game);
        // Its data file gone: missing again.
        install_addon(&src, &root).unwrap();
        std::fs::remove_file(installed.join(WORLD_DATA)).unwrap();
        assert_eq!(addon_state(&src, &root), AddonState::WorldMissing);
        // A newer addon from an addon manager is still never downgraded.
        std::fs::write(addon_dir(&root).join("AzerothCapital.toc"), "## Interface: 16001\n## Version: 0.11.0").unwrap();
        assert_eq!(addon_state(&src, &root), AddonState::Current);
    }

    #[test]
    fn rejects_bad_folders() {
        let dir = tempfile::tempdir().unwrap();
        assert!(install_addon(dir.path(), dir.path()).is_err());
    }

    #[test]
    fn a_game_just_installed_is_known_before_its_first_run() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().join("_forever_");
        std::fs::create_dir_all(root.join("Data")).unwrap();
        assert!(!looks_like_install(&root), "no program yet");
        std::fs::write(root.join("WowF.exe"), "x").unwrap();
        assert!(looks_like_install(&root));
        // Another folder with a program in it is not the game.
        let other = dir.path().join("Downloads");
        std::fs::create_dir_all(&other).unwrap();
        std::fs::write(other.join("wow-setup.exe"), "x").unwrap();
        assert!(!looks_like_install(&other));
        // The addon goes in before the game has made its folders.
        let addon = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../addon/AzerothCapital");
        install_addon(&addon, &root).unwrap();
        assert_eq!(addon_state(&addon, &root), AddonState::Current);
    }
}
