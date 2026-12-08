//! The map art of the game installed on the player's computer.
//!
//! The game keeps its files in one local storage under
//! `World of Warcraft/Data`. A file is found in four steps, each through a
//! table of the storage itself:
//!
//! 1. `.build.info` names the build of each installed product; the build's
//!    configuration names the `encoding` and `root` tables;
//! 2. `root` turns a file number (the game's FileDataID, which the addon
//!    reads from the game's own map functions) into a content key;
//! 3. `encoding` turns a content key into an encoded key;
//! 4. the `Data/data/*.idx` indexes turn an encoded key into an archive, an
//!    offset and a size; the bytes there are BLTE (chunks, stored raw or
//!    compressed with zlib).
//!
//! Map tiles are BLP textures (DXT or palettised), decoded here to RGBA and
//! put together as the game's world map draws them.
//!
//! Everything is read, never written. Sizes read from the files are checked
//! before they are trusted, and every output is capped. Nothing of the
//! game's is shipped with the app or sent anywhere: the images are made on
//! the player's computer from the player's own installation.

pub mod blp;
pub mod blte;
pub mod map;
pub mod png;
pub mod storage;
#[cfg(any(test, feature = "testing"))]
pub mod testing;

pub use blp::Image;
pub use map::{Layer, MapArt, Overlay};
pub use storage::Storage;

#[derive(Debug, thiserror::Error)]
pub enum Error {
    /// What was asked for is not in the installation.
    #[error("{0}")]
    NotFound(String),
    /// A file of the installation is not as expected.
    #[error("{0}")]
    Format(String),
    #[error("{0}")]
    Io(String),
}

pub type Result<T> = std::result::Result<T, Error>;

fn format_error(what: impl Into<String>) -> Error {
    Error::Format(what.into())
}

fn u32_le(d: &[u8], at: usize) -> Option<u32> {
    d.get(at..at + 4).map(|b| u32::from_le_bytes([b[0], b[1], b[2], b[3]]))
}

fn u32_be(d: &[u8], at: usize) -> Option<u32> {
    d.get(at..at + 4).map(|b| u32::from_be_bytes([b[0], b[1], b[2], b[3]]))
}

fn u16_le(d: &[u8], at: usize) -> Option<u16> {
    d.get(at..at + 2).map(|b| u16::from_le_bytes([b[0], b[1]]))
}

fn u16_be(d: &[u8], at: usize) -> Option<u16> {
    d.get(at..at + 2).map(|b| u16::from_be_bytes([b[0], b[1]]))
}
