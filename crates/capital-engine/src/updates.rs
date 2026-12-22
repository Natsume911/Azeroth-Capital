//! The app's own updates, for both desktop apps: whether a newer release
//! exists, and one of its files downloaded and checked (see
//! `capital_sources::updates`).

use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

use capital_sources::updates;

use crate::{Engine, EngineError, Result};

/// Where the last check's newer release is kept (the settings table): the
/// addon's data says it, so the game can tell the player.
pub(crate) const KEY: &str = "app_update";

/// A newer release the last check found, kept until a check finds the
/// running version is the latest.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct KnownUpdate {
    pub latest: String,
    /// The app's version when it checked.
    pub current: String,
    pub page: String,
    pub checked_at: i64,
}

/// What the latest release offers against the running version.
#[derive(Clone, Debug, PartialEq)]
pub struct UpdateCheck {
    pub current: String,
    pub latest: String,
    pub newer: bool,
    pub page: String,
    pub published_at: Option<String>,
    pub files: Vec<String>,
}

impl Engine {
    pub fn check_update(&self, current: &str) -> Result<UpdateCheck> {
        let r = updates::latest(self.http.as_ref())?;
        let check = UpdateCheck {
            current: current.to_string(),
            newer: updates::is_newer(current, &r.version),
            latest: r.version,
            page: r.page,
            published_at: r.published_at,
            files: r.assets.into_iter().map(|a| a.name).collect(),
        };
        let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0);
        self.keep_update(&check, now)?;
        Ok(check)
    }

    /// Keeps a newer release in the settings for the addon's data, or
    /// forgets it once the running version is the latest.
    pub fn keep_update(&self, check: &UpdateCheck, now: i64) -> Result<()> {
        let db = self.db();
        if check.newer {
            let known = KnownUpdate { latest: check.latest.clone(), current: check.current.clone(), page: check.page.clone(), checked_at: now };
            let json = serde_json::to_string(&known).map_err(|e| EngineError::Invalid(e.to_string()))?;
            db.set_setting(KEY, &json)?;
        } else {
            db.delete_setting(KEY)?;
        }
        Ok(())
    }

    /// The newer release the last check found, while there is one: nothing
    /// once this build is that release or a later one (the app was
    /// updated and has not checked since).
    pub fn known_update(&self) -> Result<Option<KnownUpdate>> {
        let Some(json) = self.db().setting(KEY)? else { return Ok(None) };
        let Ok(known) = serde_json::from_str::<KnownUpdate>(&json) else { return Ok(None) };
        let newer = updates::is_newer(&known.current, &known.latest) && updates::is_newer(env!("CARGO_PKG_VERSION"), &known.latest);
        Ok(newer.then_some(known))
    }

    /// Downloads the file `name` of the latest release into `dir`, checked
    /// against the release's SHA256SUMS.txt; the path written. Refused when
    /// that release is not newer than this build (withdrawn since it was
    /// offered): an older version may not read the data.
    pub fn download_update(&self, name: &str, dir: &Path) -> Result<PathBuf> {
        if name.contains(['/', '\\']) || name.contains("..") {
            return Err(EngineError::Invalid(format!("not a file name: {name}")));
        }
        let release = updates::latest(self.http.as_ref())?;
        if !updates::is_newer(env!("CARGO_PKG_VERSION"), &release.version) {
            return Err(EngineError::Invalid(format!("the latest release is {}: nothing newer to install", release.version)));
        }
        let bytes = updates::download(self.http.as_ref(), &release, name)?;
        let io = |e: std::io::Error| EngineError::Io(e.to_string());
        std::fs::create_dir_all(dir).map_err(io)?;
        let path = dir.join(name);
        std::fs::write(&path, bytes).map_err(io)?;
        Ok(path)
    }
}
