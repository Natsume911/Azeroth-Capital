//! The app's own updates, for both desktop apps: whether a newer release
//! exists, and one of its files downloaded and checked (see
//! `capital_sources::updates`).

use std::path::{Path, PathBuf};

use capital_sources::updates;

use crate::{Engine, EngineError, Result};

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
        Ok(UpdateCheck {
            current: current.to_string(),
            newer: updates::is_newer(current, &r.version),
            latest: r.version,
            page: r.page,
            published_at: r.published_at,
            files: r.assets.into_iter().map(|a| a.name).collect(),
        })
    }

    /// Downloads the file `name` of the latest release into `dir`, checked
    /// against the release's SHA256SUMS.txt; the path written.
    pub fn download_update(&self, name: &str, dir: &Path) -> Result<PathBuf> {
        if name.contains(['/', '\\']) || name.contains("..") {
            return Err(EngineError::Invalid(format!("not a file name: {name}")));
        }
        let release = updates::latest(self.http.as_ref())?;
        let bytes = updates::download(self.http.as_ref(), &release, name)?;
        let io = |e: std::io::Error| EngineError::Io(e.to_string());
        std::fs::create_dir_all(dir).map_err(io)?;
        let path = dir.join(name);
        std::fs::write(&path, bytes).map_err(io)?;
        Ok(path)
    }
}
