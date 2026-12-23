//! # capital-savedvars
//!
//! Reads the files World of Warcraft writes in
//! `WTF/Account/<ACCOUNT>/SavedVariables/`. They are Lua source, but the
//! app never runs them: [`lua`] parses only literals, and [`export`] maps
//! the Azeroth Capital addon's table to domain types.

pub mod export;
pub mod lua;
pub mod share;

pub use export::{decode_file, AddonExport, ClientInfo, ExportError, MapPoint};
