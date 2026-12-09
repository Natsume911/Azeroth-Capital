//! The real map of a zone, drawn from the game installed on the player's
//! computer.
//!
//! The addon notes what each zone's map is made of (sizes and the game's
//! file numbers of its textures, see `MapArt.lua`); here the textures are
//! read from the installation's own storage, put together as the game's
//! world map draws them, and written as PNG files to a cache folder the app
//! chooses. Nothing of the game's is shipped, downloaded or sent anywhere.
//! A cache is kept per build of the game: a new build draws the maps again.

use std::collections::HashMap;
use std::path::{Path, PathBuf};

use capital_core::routes::MapArt;
use capital_gamefiles::{blp, map, png, Storage};

use crate::{Engine, EngineError, Result};

/// The flavour folder of WoW Forever in the installation.
pub const FLAVOUR: &str = "_forever_";

/// What a request for a zone's map found.
#[derive(Clone, Debug, PartialEq)]
pub enum GameMap {
    /// The image, ready.
    Ready(PathBuf),
    /// The addon has not noted this zone's map yet (log in once with the
    /// addon after updating, or open the zone's map in game).
    NotNoted,
}

fn gamefiles(e: capital_gamefiles::Error) -> EngineError {
    EngineError::Invalid(format!("game files: {e}"))
}

/// The cache file of a map: its explored areas are in the name, so that
/// exploring more draws it again.
fn file_name(art: &MapArt) -> String {
    let mut h: u64 = 1469598103934665603;
    for o in &art.overlays {
        for f in o.files.iter().take(1) {
            h = (h ^ *f as u64).wrapping_mul(1099511628211);
        }
    }
    format!("{}-{:x}.png", art.map_id, h)
}

fn convert(art: &MapArt) -> map::MapArt {
    map::MapArt {
        layer: map::Layer { width: art.width, height: art.height, tile_width: art.tile_width, tile_height: art.tile_height, files: art.files.clone() },
        overlays: art
            .overlays
            .iter()
            .map(|o| map::Overlay {
                width: o.width,
                height: o.height,
                x: o.x,
                y: o.y,
                wide: o.width.div_ceil(256).max(1),
                tall: o.height.div_ceil(256).max(1),
                files: o.files.clone(),
            })
            .collect(),
    }
}

/// Draws one map from the textures read (a missing texture leaves a gap).
fn draw(storage: &mut Storage, art: &MapArt, keys: &HashMap<u32, [u8; 16]>) -> Option<blp::Image> {
    let art = convert(art);
    if !art.valid() {
        return None;
    }
    let mut textures = HashMap::new();
    for f in art.files() {
        if let Some(img) = keys.get(&f).and_then(|k| storage.read_ckey(k).ok()).and_then(|b| blp::decode(&b).ok()) {
            textures.insert(f, img);
        }
    }
    // Not one tile of the base art: the image would be empty.
    if !art.layer.files.iter().any(|f| textures.contains_key(f)) {
        return None;
    }
    Some(map::render(&art, &textures))
}

fn write_png(path: &Path, img: &blp::Image) -> Result<()> {
    let dir = path.parent().ok_or_else(|| EngineError::Io("invalid path".into()))?;
    std::fs::create_dir_all(dir).map_err(|e| EngineError::Io(format!("{}: {e}", dir.display())))?;
    let mut tmp = tempfile::Builder::new().prefix(".map.").suffix(".tmp").tempfile_in(dir).map_err(|e| EngineError::Io(e.to_string()))?;
    std::io::Write::write_all(&mut tmp, &png::encode(img)).map_err(|e| EngineError::Io(e.to_string()))?;
    tmp.persist(path).map_err(|e| EngineError::Io(format!("{}: {e}", path.display())))?;
    Ok(())
}

impl Engine {
    /// The real map of `map_id`: from the cache when it is there for this
    /// build of the game, else drawn now from the game installed at
    /// `game_root` (the folder with `.build.info` and `Data`).
    pub fn game_map(&self, game_root: &Path, cache_dir: &Path, map_id: u32) -> Result<GameMap> {
        let Some(wanted) = self.db().map_art(map_id)? else { return Ok(GameMap::NotNoted) };
        let (_, version, _) = Storage::build(game_root, FLAVOUR).map_err(gamefiles)?;
        let folder = cache_dir.join(version.chars().filter(|c| c.is_ascii_alphanumeric() || *c == '.').take(40).collect::<String>());
        let path = folder.join(file_name(&wanted));
        if path.is_file() {
            return Ok(GameMap::Ready(path));
        }
        // One map at a time: each call is short, and the app's other
        // requests (they wait their turn) are never held for long. The
        // storage stays open between calls for as long as the
        // installation and its build stay the same.
        let mut opened = OPENED.lock().unwrap_or_else(|p| p.into_inner());
        let reuse = matches!(opened.as_ref(), Some((root, s)) if root == game_root && s.version() == version);
        if !reuse {
            *opened = None;
            *opened = Some((game_root.to_path_buf(), Storage::open(game_root, FLAVOUR).map_err(gamefiles)?));
        }
        let Some((_, storage)) = opened.as_mut() else { return Ok(GameMap::NotNoted) };
        let keys = storage.resolve(&convert(&wanted).files()).map_err(gamefiles)?;
        let Some(img) = draw(storage, &wanted, &keys) else {
            return Err(EngineError::Invalid(format!(
                "the textures of this map are not in the installation at {} (build {})",
                game_root.display(),
                storage.version()
            )));
        };
        write_png(&path, &img)?;
        Ok(GameMap::Ready(path))
    }
}

/// The game's storage opened last, and the installation it is of: opening
/// it reads its indices and its encoding table, which takes a moment, and
/// the Atlas asks for some fifty maps in a row.
static OPENED: std::sync::Mutex<Option<(PathBuf, Storage)>> = std::sync::Mutex::new(None);
