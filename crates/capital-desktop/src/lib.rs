//! # capital-desktop
//!
//! The core of the desktop app for Windows (and any system with a web
//! view): the window is a web page that asks for everything by name.
//!
//! - [`api`]: calls in and errors out, as JSON;
//! - `generated`: the engine's own calls, generated from `capital-ffi` by
//!   `scripts/gen-desktop-api.py`, so the window gets exactly what the Mac
//!   app gets;
//! - [`app`]: the app's own work (prices on a timer, game sync, the addon,
//!   credentials, notifications), the same as the Mac app's model;
//! - [`shell`]: the words and the installer of the shell itself.
//!
//! The shell around it (Tauri on Windows, a small local server in
//! development and tests) provides a [`app::Host`].

pub mod api;
pub mod app;
mod generated;
mod notices;
pub mod shell;

pub use api::ApiError;
pub use app::{damaged_data_offer, go_back_at_launch, replace_damaged_data, launch_check, launch_offer, newer_data_offer, put_back_readable_copy, AppState, Desktop, Host, LaunchOffer, NewerDataOffer};
pub use capital_ffi as engine;
pub use shell::start_installer;
