//! # capital-core
//!
//! The economic domain of Azeroth Capital, the market terminal for
//! *World of Warcraft: Forever*.
//!
//! This crate is deliberately free of I/O: no network, no filesystem, no
//! clock. Every function is deterministic and receives "now" as a parameter
//! when it needs it. That keeps the engine testable and lets the same code
//! run unchanged behind the macOS (SwiftUI) and the future Windows (WinUI)
//! front-ends.
//!
//! Money is always an integer amount of **copper** ([`money::Copper`]).
//! Timestamps are Unix seconds (UTC).

#![allow(clippy::too_many_arguments, clippy::type_complexity)]

pub mod allocate;
pub mod anomaly;
pub mod auctions;
pub mod backtest;
pub mod calibration;
pub mod character;
pub mod crafting;
pub mod cross;
pub mod demand;
pub mod dip;
pub mod disenchant;
pub mod doubt;
pub mod duration;
pub mod fees;
pub mod goal;
pub mod ladder;
pub mod forecast;
pub mod hotfix;
#[cfg(test)]
mod invariants;
pub mod item;
pub mod learn;
pub mod ledger;
pub mod leveling;
pub mod liquidity;
pub mod lives;
pub mod market;
pub mod merchant;
pub mod money;
pub mod moves;
pub mod outcome;
pub mod planner;
pub mod pool;
pub mod portfolio;
pub mod pricing;
pub mod recipe;
pub mod record;
pub mod routes;
pub mod services;
pub mod session;
pub mod share;
pub mod stats;
pub mod track;
pub mod trading;
pub mod velocity;
pub mod vendor_flip;
pub mod weekly;
pub mod world;

pub use money::Copper;

/// Item identifier as used by the game client and the Blizzard API.
pub type ItemId = u32;

/// Unix timestamp in seconds (UTC).
pub type Timestamp = i64;

/// Seconds in a day, used by liquidity and history computations.
pub const DAY: i64 = 86_400;
