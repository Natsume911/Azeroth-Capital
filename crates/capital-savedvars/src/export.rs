//! Decoding of the Azeroth Capital addon's SavedVariables
//! (`AzerothCapitalDB`, schema 2) into domain types.
//!
//! The schema is documented in `docs/ADDON.md`. Decoding is tolerant: a
//! missing or malformed field never discards the whole character, it is
//! skipped and reported in [`AddonExport::warnings`].

use std::collections::BTreeMap;

use capital_core::character::{
    Character, CurrencyAmount, Holding, Location, ProfessionSkill, ReputationStanding, WaitingSales,
};
use capital_core::fees::FeeSchedule;
use capital_core::item::{build_number, class_names, Binding, GameFacts, ItemInfo, Quality};
use capital_core::ledger::{invoice_id, invoice_id_from_key, EntryKind, LedgerEntry};
use capital_core::merchant::{MerchantOffer, SeenOffer};
use capital_core::market::{ruleset, House, Region};
use capital_core::recipe::{known_cooldown, Reagent, Recipe};
use capital_core::Timestamp;
use serde::{Deserialize, Serialize};

use crate::lua::{LuaTable, LuaValue};

/// Name of the global table the addon saves.
pub const DB_VARIABLE: &str = "AzerothCapitalDB";
/// Highest schema version this reader understands.
pub const SCHEMA: i64 = 2;

/// A map point the player marked in game (`/ac mark`).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct MapPoint {
    pub id: String,
    pub zone: String,
    pub map_id: Option<u32>,
    /// Map coordinates in percent (0–100).
    pub x: f64,
    pub y: f64,
    pub name: String,
    pub kind: String,
    pub at: Timestamp,
    pub character_id: Option<String>,
}

/// Client information recorded by the addon.
#[derive(Clone, Debug, PartialEq, Default, Serialize, Deserialize)]
pub struct ClientInfo {
    pub interface: Option<u32>,
    pub build: Option<String>,
    pub locale: Option<String>,
    pub region: Option<String>,
    pub addon_version: Option<String>,
}

/// Vendor flipping (`flips.last`): the last scan's listings under the
/// merchant's price, with the prices they were kept at, the gold and the
/// reserve of the character who scanned. The app works the opportunities
/// and the plan out again from them with the addon's rules
/// (capital-core's vendor_flip.rs).
#[derive(Clone, Debug, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct FlipSnapshot {
    pub at: Timestamp,
    pub market: String,
    /// The client build the prices were read under.
    pub build: Option<i64>,
    pub gold: i64,
    pub reserve: i64,
    pub reserve_pct: u32,
    /// The free bag slots the plan was fitted in, when it was.
    pub slots: Option<u64>,
    pub listings: Vec<capital_core::vendor_flip::Listing>,
    /// `"item|variant"` → what a merchant pays for one unit (the client's).
    pub prices: BTreeMap<String, i64>,
    /// `"item|variant"` → `live`, `cache`, `checked`.
    pub states: BTreeMap<String, String>,
    pub stacks: BTreeMap<u32, u64>,
    pub commodities: BTreeMap<u32, bool>,
    pub diag: FlipDiag,
}

/// The numbers of the scan the snapshot comes from.
#[derive(Clone, Debug, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct FlipDiag {
    pub listings: i64,
    pub items: i64,
    pub priced: i64,
    pub unsellable: i64,
    pub missing: i64,
    pub pending: i64,
    pub errors: i64,
    pub changed: i64,
    pub found: i64,
    pub withdrawn: i64,
    pub seconds: i64,
}

#[derive(Clone, Debug, PartialEq, Default)]
pub struct AddonExport {
    pub schema: i64,
    pub client: ClientInfo,
    /// The language chosen in game (`/ac lang`, the options); `None`: the
    /// app's, or the client's.
    pub language: Option<String>,
    pub characters: Vec<Character>,
    pub ledger: Vec<LedgerEntry>,
    pub points: Vec<MapPoint>,
    /// Recipe schematics read from the client's profession window: the
    /// first-party recipe catalogue of everything the player can craft.
    pub recipes: Vec<Recipe>,
    /// Item facts from the client (vendor sell price, required level,
    /// class, binding). Names are left empty: they come from the catalogue.
    pub items: Vec<ItemInfo>,
    /// What the game client itself said of items, each with the client
    /// build it was read under: how they bind and how many make a stack
    /// (`items`), that one cannot be disenchanted (`noDisenchant`). The
    /// app puts them over its catalogues' word.
    pub game_facts: Vec<GameFacts>,
    /// Merchant inventories the player opened: each offer with the client
    /// build it was seen under and the character who saw it (the other
    /// characters' own prices at that merchant too).
    pub merchant_offers: Vec<SeenOffer>,
    /// What the profession trainers the player opened teach, at which skill.
    pub trainer_lines: Vec<capital_core::leveling::TrainerLine>,
    /// Item stats the game computed: `"<id>"` for the plain item,
    /// `"<id>|<suffix>"` for a random-suffix variant (`"15210|of the Monkey"`).
    pub item_stats: Vec<(String, BTreeMap<String, f64>)>,
    /// What `/ac selftest` found and the errors the addon caught.
    pub diagnostics: AddonDiagnostics,
    /// The last full auction house scan made in game, if any.
    pub scan: Option<AuctionScan>,
    /// The last scan of each other house the addon keeps (a week at most).
    pub other_scans: Vec<AuctionScan>,
    /// What each zone's map is made of (sizes and the game's file numbers).
    pub map_art: Vec<capital_core::routes::MapArt>,
    /// Trainers, merchants, auction houses, banks and mailboxes the
    /// characters used, where they stand.
    pub places: Vec<capital_core::routes::NotedPlace>,
    /// Crafts made in game (any window), batch by batch, for the accounting.
    pub produced: Vec<Production>,
    /// The auctions the characters posted, and how each ended.
    pub posts: Vec<OwnPost>,
    pub ends: Vec<AuctionEnd>,
    /// The characters' auctions on sale when the auction house was last
    /// open, with the game's ids (sold ones wait for the mail).
    pub owned: Vec<OwnedAuction>,
    /// Days of play, as the addon measured them.
    pub play: Vec<capital_core::record::PlayDay>,
    /// Undercuts the addon counted between two scans of a house close
    /// together: (market, item, pairs of scans, times the lowest price fell).
    pub undercuts: Vec<(String, u32, i64, i64)>,
    /// The deposit the game asked, as a share of the merchant's price, by
    /// kind of house (`faction`, `neutral`) and length (2, 8, 24 h).
    pub deposit_rates: Vec<(String, [Option<f64>; 3])>,
    /// Purchases made at the auction house from a line of the app's lists:
    /// (character, time, item, advice number).
    pub purchase_advice: Vec<(String, Timestamp, u32, i64)>,
    /// The game's own calendar as the addon last read it in game.
    pub calendar: Option<GameCalendar>,
    /// The player's own disenchants (`disenchants`): each band's running
    /// totals (its key as the addon writes it, `"2:armor:25"`), and the
    /// last ones one by one.
    pub disenchant_bands: Vec<(String, capital_core::disenchant::ObservedBand)>,
    pub disenchant_log: Vec<DisenchantRecord>,
    /// Recipes that make no item (enchantments), as the profession window
    /// described them (`effects`, the account's; a character knows those
    /// among its recipes).
    pub effects: Vec<KnownEffect>,
    /// The addon's own price history of each house it scanned (`history`):
    /// a point a day, the day's latest prices.
    pub history: Vec<AddonHistoryDay>,
    /// How long each profession cooldown lasts, as the client said it
    /// (`cdlen`: the time left the game gave when one started), by spell.
    pub cooldown_lengths: BTreeMap<u32, u32>,
    /// What the game client says of where recipes not learned yet come
    /// from (`sources`, `C_TradeSkillUI.GetRecipeSourceText`), by the
    /// recipe's spell, as the client says it.
    pub recipe_sources: Vec<(u32, String)>,
    /// Each character's farming sessions as the addon measured them
    /// (`farm.s`, the last 200) and each source's running totals
    /// (`farm.t`), see [`capital_core::session`].
    pub farm_sessions: Vec<capital_core::session::FarmSession>,
    pub farm_totals: Vec<capital_core::session::FarmTotal>,
    /// Each character's enchanting services (`services`, the last 200),
    /// the ones the player took off the log (`servicesRemoved`, 30 days),
    /// and the hours and weeks of listening for enchanting requests
    /// (`demand.h`, `demand.w`), see [`capital_core::services`].
    pub services: Vec<capital_core::services::ServiceRecord>,
    pub services_removed: Vec<capital_core::services::ServiceRemoval>,
    pub demand: Vec<capital_core::services::DemandBucket>,
    /// Vendor flipping (`flips`): the last scan's listings under the
    /// merchant's price, the record of what was found, withdrawn, bought
    /// and sold to a merchant, and the units bought for a merchant not
    /// sold yet (item, units, their cost).
    pub flip_snapshot: Option<FlipSnapshot>,
    pub flip_events: Vec<capital_core::vendor_flip::FlipEvent>,
    pub flip_hold: Vec<(u32, u64, i64)>,
    /// Each character's raid nights (`raid`, the last [`RAID_NIGHTS`]):
    /// the consumables its bags used up inside raid instances, an evening
    /// at a time.
    pub raid_nights: Vec<RaidNight>,
    /// What came of each kind of advice, case by case (`learn.o`, each
    /// character's newest [`capital_core::learn::KEEP_PER_CHARACTER`] of
    /// [`capital_core::learn::KEEP_DAYS`] days): see
    /// [`capital_core::learn`].
    pub outcomes: Vec<capital_core::learn::OwnCase>,
    /// Each character's goal from nothing (`goal`: the target, the days,
    /// the time chip, when it was set) and the sessions it checked
    /// (`goal.cp`), see [`capital_core::ladder`].
    pub goals: Vec<AddonGoal>,
    /// "Never this item" chosen in game (`never`, account-wide): the item,
    /// whether it is never to be offered (`false`: allowed again) and when.
    pub never: Vec<(u32, bool, Timestamp)>,
    /// What the weekly card of shared results is made of, without a name
    /// in it, and the install's random number and secret (`share`).
    pub share: crate::share::Shared,
    pub warnings: Vec<String>,
}

/// Items never to be offered read from one save at most (the addon keeps
/// 300).
const MAX_NEVER: usize = 400;

/// A character's goal from nothing as the addon keeps it.
#[derive(Clone, Debug, PartialEq, Default)]
pub struct AddonGoal {
    pub character_id: String,
    /// The target (copper), the days, the chip and when it was set; `None`
    /// when the goal was cleared (its checkpoints may stay).
    pub target: Option<i64>,
    pub days: Option<u32>,
    pub chip: Option<String>,
    pub set_at: Option<Timestamp>,
    pub checkpoints: Vec<capital_core::ladder::Checkpoint>,
    /// When the goal was last cleared in game (`goalOff`), so a goal set
    /// before then elsewhere does not come back.
    pub cleared_at: Option<Timestamp>,
    /// The item the goal is for (`i`), its price when chosen (`t0`, when
    /// the target followed it since), when its gold was there (`done`).
    pub item_id: Option<u32>,
    pub first_target: Option<i64>,
    pub reached_at: Option<Timestamp>,
    /// The goals that ended (`goals`, Want.lua).
    pub past: Vec<capital_core::ladder::PastGoal>,
}

/// Raid nights kept per character (the addon keeps as many).
pub const RAID_NIGHTS: usize = 8;

/// One raid night of a character, as the addon measured it: the raids of
/// one evening (a night that passes midnight stays one; a new one starts
/// after six hours outside any raid) and the units of each consumable its
/// bags used up there. Moves are not use: what was traded, mailed, banked,
/// sold or destroyed is not counted. Only nights that used something are
/// kept.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct RaidNight {
    pub character_id: String,
    /// When the night began (the first raid entered) and the last moment
    /// seen inside a raid.
    pub started_at: Timestamp,
    pub ended_at: Timestamp,
    /// The raids of the night: the game's instance id and its name, in the
    /// client's language.
    pub raids: Vec<(u32, String)>,
    /// Units used, by item id.
    pub used: Vec<(u32, u64)>,
}

/// One of the player's own disenchants, as the addon logged it.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct DisenchantRecord {
    pub at: Timestamp,
    pub item_id: u32,
    pub band: String,
    pub quality: Option<u8>,
    pub item_level: Option<u32>,
    /// (result, units that came out).
    pub results: Vec<(u32, u64)>,
}

/// A recipe that makes no item (an enchantment): its name, profession and
/// materials.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct KnownEffect {
    pub spell_id: u32,
    pub name: String,
    pub profession: Option<String>,
    pub reagents: Vec<Reagent>,
}

/// A day of an item at a house, as the addon's own scans saw it: the
/// market value, the lowest price and the units on sale at the day's last
/// scan. `day`: days since 1970-01-01 (UTC).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct AddonHistoryDay {
    pub market: String,
    pub item_id: u32,
    pub day: i64,
    pub market_value: i64,
    pub min_buyout: i64,
    pub quantity: u64,
}

/// A band of the player's own disenchants as the addon keys it
/// (`D.Facts`): `"<2|3|4>:<armor|weapon|any>:<top level|top>"`.
fn valid_band(key: &str) -> bool {
    let mut parts = key.split(':');
    let (Some(q), Some(gear), Some(top), None) = (parts.next(), parts.next(), parts.next(), parts.next()) else { return false };
    matches!(q, "2" | "3" | "4") && matches!(gear, "armor" | "weapon" | "any") && (top == "top" || top.parse::<u32>().is_ok_and(|t| (1..=1_000).contains(&t)))
}

/// `{ [item] = units }`: what came out, at most `max` kinds.
fn result_units(t: &LuaTable, max: usize) -> Vec<(u32, u64)> {
    let mut out: Vec<(u32, u64)> = t
        .entries
        .iter()
        .filter_map(|(k, v)| match k {
            crate::lua::LuaKey::Int(id) => Some((u32::try_from(*id).ok().filter(|i| *i > 0)?, u64::try_from(v.as_i64()?).ok().filter(|u| *u <= 100_000_000)?)),
            _ => None,
        })
        .take(max)
        .collect();
    out.sort_unstable();
    out
}

/// `disenchants = { bands = { [band] = { n, r = { [item] = units } } }, log = { { at, i, q, l, b, r }, … } }`.
fn disenchants(t: &LuaTable, out: &mut AddonExport) {
    if let Some(bands) = t.get("bands").and_then(LuaValue::as_table) {
        for (key, value) in bands.entries.iter().take(200) {
            let (crate::lua::LuaKey::Str(key), Some(b)) = (key, value.as_table()) else { continue };
            let Some(n) = int(b, "n").and_then(|v| u32::try_from(v).ok()).filter(|n| (1..=1_000_000).contains(n)) else { continue };
            if !valid_band(key) {
                continue;
            }
            let results = b.get("r").and_then(LuaValue::as_table).map(|r| result_units(r, 16)).unwrap_or_default();
            out.disenchant_bands.push((key.clone(), capital_core::disenchant::ObservedBand { n, results }));
        }
        out.disenchant_bands.sort_by(|a, b| a.0.cmp(&b.0));
    }
    for e in list(t, "log").take(200) {
        let (Some(at), Some(item), Some(band)) = (int(e, "at").filter(|a| *a > 0), int(e, "i").and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0), string(e, "b")) else { continue };
        if !valid_band(&band) {
            continue;
        }
        let results = e.get("r").and_then(LuaValue::as_table).map(|r| result_units(r, 16)).unwrap_or_default();
        if results.is_empty() {
            continue;
        }
        out.disenchant_log.push(DisenchantRecord {
            at,
            item_id: item,
            band,
            quality: int(e, "q").and_then(|q| u8::try_from(q).ok()).filter(|q| (2..=4).contains(q)),
            item_level: int(e, "l").and_then(|l| u32::try_from(l).ok()).filter(|l| (1..=1_000).contains(l)),
            results,
        });
    }
}

/// `effects = { [recipeID] = { name, prof, r = { { itemID, qty }, … } } }`.
fn known_effects(t: &LuaTable) -> Vec<KnownEffect> {
    let mut out = Vec::new();
    for (key, value) in t.entries.iter().take(1_000) {
        let (crate::lua::LuaKey::Int(id), Some(e)) = (key, value.as_table()) else { continue };
        let Some(spell_id) = u32::try_from(*id).ok().filter(|i| *i > 0) else { continue };
        let Some(name) = string(e, "name").map(|n| n.chars().take(120).collect::<String>()) else { continue };
        let reagents: Vec<Reagent> = e
            .get("r")
            .and_then(LuaValue::as_table)
            .map(|r| {
                r.entries
                    .values()
                    .filter_map(|v| {
                        let pair = v.as_table()?;
                        Some(Reagent { item_id: u32::try_from(pair.get_index(1)?.as_i64()?).ok()?, quantity: u32::try_from(pair.get_index(2)?.as_i64()?).ok()? })
                    })
                    .filter(|g| g.item_id > 0 && (1..=1_000).contains(&g.quantity))
                    .take(12)
                    .collect()
            })
            .unwrap_or_default();
        if reagents.is_empty() {
            continue;
        }
        let profession = string(e, "prof").map(|p| p.chars().take(40).collect());
        out.push(KnownEffect { spell_id, name, profession, reagents });
    }
    out.sort_by_key(|e| e.spell_id);
    out
}

/// `history = { [market] = { day, hours, items = { [itemID] = "day:mv:min:qty:gone;…" } } }`.
fn addon_history(t: &LuaTable) -> Vec<AddonHistoryDay> {
    let mut out = Vec::new();
    for (market, value) in t.entries.iter().take(8) {
        let (crate::lua::LuaKey::Str(market), Some(h)) = (market, value.as_table()) else { continue };
        if market.len() > 40 || market.split('/').count() != 3 {
            continue;
        }
        let Some(items) = h.get("items").and_then(LuaValue::as_table) else { continue };
        for (item, days) in items.entries.iter().take(20_000) {
            let (crate::lua::LuaKey::Int(item), Some(days)) = (item, days.as_str()) else { continue };
            let Some(item_id) = u32::try_from(*item).ok().filter(|i| *i > 0) else { continue };
            for day in days.split(';').take(10) {
                let f: Vec<Option<i64>> = day.split(':').map(|x| x.parse::<i64>().ok()).collect();
                let (Some(Some(d)), Some(Some(mv)), Some(Some(min)), Some(Some(qty))) = (f.first(), f.get(1), f.get(2), f.get(3)) else { continue };
                let ok = |v: i64| (0..1_000_000_000_000).contains(&v);
                if !(1..1_000_000).contains(d) || !ok(*mv) || !ok(*min) || !(0..100_000_000).contains(qty) || (*mv == 0 && *min == 0) {
                    continue;
                }
                out.push(AddonHistoryDay { market: market.clone(), item_id, day: *d, market_value: *mv, min_buyout: *min, quantity: *qty as u64 });
            }
        }
    }
    out
}

/// The game's own calendar, read in game by the addon (`calendar`): the
/// holidays, the Darkmoon Faire and the other public events the client
/// listed for this month and the next two, times in UTC.
#[derive(Clone, Debug, PartialEq, Default, Serialize, Deserialize)]
pub struct GameCalendar {
    /// When it was read.
    pub read_at: Timestamp,
    /// The client's region (`eu`) and language (`itIT`) at the time.
    pub region: Option<String>,
    pub locale: Option<String>,
    /// How far the game's calendar time was ahead of UTC, in seconds.
    pub offset: Option<i64>,
    /// The span read: every event starting in it that the game listed is
    /// here (the first day of the month to the end of the third).
    pub from: Timestamp,
    pub to: Timestamp,
    pub events: Vec<GameCalendarEvent>,
}

/// One event of the game's calendar.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct GameCalendarEvent {
    /// The game's id of the event (the holiday's).
    pub game_id: u32,
    /// `holiday`, `faire`, `raid` or `other`.
    pub kind: String,
    /// In the client's language.
    pub title: String,
    /// The game's description, in the client's language (may be empty).
    #[serde(default)]
    pub detail: String,
    pub starts_at: Timestamp,
    pub ends_at: Option<Timestamp>,
}

/// Kinds of the game's calendar the app reads.
pub const CALENDAR_KINDS: [&str; 4] = ["holiday", "faire", "raid", "other"];
/// Events read from one save at most (the addon keeps 60).
const MAX_CALENDAR: usize = 100;

/// `calendar = { at, region, locale, tz, from, to, ev = { { id, k, t, d, s, e }, … } }`.
fn game_calendar(t: &LuaTable) -> Option<GameCalendar> {
    let read_at = int(t, "at").filter(|v| *v > 0)?;
    let (from, to) = (int(t, "from").unwrap_or(0), int(t, "to").unwrap_or(0));
    let region = string(t, "region").map(|r| r.to_ascii_lowercase()).filter(|r| r.len() == 2 && r.bytes().all(|b| b.is_ascii_lowercase()));
    let locale = string(t, "locale").filter(|l| l.len() == 4 && l.bytes().all(|b| b.is_ascii_alphabetic()));
    let mut events: Vec<GameCalendarEvent> = Vec::new();
    for e in list(t, "ev").take(MAX_CALENDAR) {
        let (Some(id), Some(kind), Some(title), Some(starts_at)) = (int(e, "id"), string(e, "k"), string(e, "t"), int(e, "s").filter(|s| *s > 0)) else { continue };
        let Some(game_id) = u32::try_from(id).ok().filter(|i| *i > 0) else { continue };
        if !CALENDAR_KINDS.contains(&kind.as_str()) || events.iter().any(|x| x.game_id == game_id && x.starts_at == starts_at) {
            continue;
        }
        events.push(GameCalendarEvent {
            game_id,
            kind,
            title: title.chars().take(120).collect(),
            detail: string(e, "d").map(|d| d.chars().take(300).collect()).unwrap_or_default(),
            starts_at,
            ends_at: int(e, "e").filter(|end| *end > starts_at),
        });
    }
    events.sort_by_key(|e| (e.starts_at, e.game_id));
    Some(GameCalendar { read_at, region, locale, offset: int(t, "tz").filter(|o| o.abs() <= 14 * 3_600), from, to: if to > from { to } else { from }, events })
}

/// An auction a character posted, as the addon recorded it at the moment
/// (`posts`: `id:item:qty:price:at:hours:deposit:ahead:lowest:advice:house`).
#[derive(Clone, Debug, PartialEq)]
pub struct OwnPost {
    pub character_id: String,
    /// The house (`eu/normal/alliance`).
    pub market: String,
    /// The game's id of the auction (once the game created it).
    pub auction_id: Option<i64>,
    pub item_id: u32,
    pub quantity: u64,
    pub unit_price: i64,
    pub at: Timestamp,
    /// 2, 8 or 24.
    pub hours: u32,
    pub deposit: i64,
    /// Units of others cheaper when it was posted, and the lowest price.
    pub ahead: Option<u64>,
    pub lowest: Option<i64>,
    /// The number of the advice it answers.
    pub advice: Option<i64>,
}

/// How one of a character's auctions ended, as the addon saw it
/// (`ends`: `id:item:qty:outcome:at:source`).
#[derive(Clone, Debug, PartialEq)]
pub struct AuctionEnd {
    pub character_id: String,
    pub auction_id: Option<i64>,
    pub item_id: u32,
    /// The units the end is about: sold, or come back by mail.
    pub quantity: u64,
    pub outcome: capital_core::record::Outcome,
    pub at: Timestamp,
    /// `list` (the auctions while the house was open), `mail` (an invoice
    /// or a letter returning the goods), `system` (the game's message),
    /// `cancel` (cancelled from the addon's panel).
    pub source: String,
}

/// One of a character's auctions as the house listed it.
#[derive(Clone, Debug, PartialEq)]
pub struct OwnedAuction {
    pub character_id: String,
    pub market: String,
    pub auction_id: i64,
    pub item_id: u32,
    pub quantity: u64,
    /// Sold, waiting for the mail.
    pub sold: bool,
    pub seen_at: Timestamp,
}

/// A batch of crafts of one recipe by one character, as the addon logged it.
#[derive(Clone, Debug, PartialEq)]
pub struct Production {
    pub character_id: String,
    /// When the batch began: the same for the whole batch, so a batch that
    /// grows keeps its identity.
    pub started_at: Timestamp,
    /// The last craft of the batch.
    pub at: Timestamp,
    pub spell_id: u32,
    pub crafts: u32,
    /// The number of the advice it answers, when crafted from the app's
    /// list.
    pub advice: Option<i64>,
}

/// A full auction house scan made in game: per item, the lowest unit price,
/// the units and auctions on sale, a market value and the cheapest price
/// levels.
#[derive(Clone, Debug, PartialEq, Default)]
pub struct AuctionScan {
    pub at: Timestamp,
    /// `eu/normal/alliance`, as the app names markets.
    pub market: String,
    pub listings: u64,
    pub items: Vec<ScannedItem>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct ScannedItem {
    pub item_id: u32,
    pub min_unit: i64,
    pub quantity: u64,
    pub auctions: u32,
    pub market_value: i64,
    /// (unit price, units), cheapest first.
    pub levels: Vec<(i64, u64)>,
    /// Its versions on sale ("of the Bear"…), when the scan kept them apart:
    /// the figures above count every version together.
    pub variants: Vec<ScannedVariant>,
}

/// One version of a piece of gear in the scan, under its key as the app
/// writes it (`s:<suffix>`, `b:<bonus ids>`).
#[derive(Clone, Debug, PartialEq)]
pub struct ScannedVariant {
    pub variant: String,
    pub min_unit: i64,
    pub quantity: u64,
    pub auctions: u32,
    pub market_value: i64,
    /// (unit price, units), cheapest first.
    pub levels: Vec<(i64, u64)>,
}

/// The addon's own health, for the app's Settings.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct AddonDiagnostics {
    pub selftest_at: Option<Timestamp>,
    /// The app build the addon that ran the self-test came with
    /// ("<build>-<commit>", "dev" when not packaged).
    pub addon_build: Option<String>,
    /// The addon's version that wrote the file (`db.addon`, set as it
    /// loads; the self-test, which runs later, may still be the one
    /// before's): an error recorded under another one is listed apart
    /// (`AddonDiagnostics::older`).
    #[serde(default)]
    pub version: Option<String>,
    pub passed: u32,
    pub total: u32,
    /// (feature, works, missing functions or detail)
    pub checks: Vec<(String, bool, Option<String>)>,
    pub notes: Vec<String>,
    pub errors: Vec<AddonError>,
    /// The errors the addon's version `error_version` caught, in all and
    /// by place (`db.errorCount`: the file and line they were raised at,
    /// else the loop that caught them; `?` for the rest), the most first.
    #[serde(default)]
    pub error_total: u32,
    #[serde(default)]
    pub error_places: Vec<(String, u32)>,
    #[serde(default)]
    pub error_version: Option<String>,
    /// The last `/ac perf` report (also written at logout).
    #[serde(default)]
    pub perf: Option<AddonPerf>,
    /// The last full check (`/ac check`).
    #[serde(default)]
    pub check: Option<AddonCheck>,
    /// The well-known addons running beside it, as last noted, and what it
    /// adapted for them.
    #[serde(default)]
    pub coexist: Vec<String>,
    #[serde(default)]
    pub coexist_adapted: Vec<String>,
}

/// The addon's full check of itself in the game (`/ac check`,
/// `db.check`): what to look at first, then every line of its report.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct AddonCheck {
    pub at: Option<Timestamp>,
    pub version: Option<String>,
    /// How many things to look at.
    pub problems: u32,
    pub look: Vec<String>,
    pub lines: Vec<String>,
}

/// What the addon measured of itself (`/ac perf`, `db.perf`).
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct AddonPerf {
    pub at: Option<Timestamp>,
    pub version: Option<String>,
    /// Since when the counts run (the login, or `/ac perf reset`).
    pub since: Option<Timestamp>,
    /// The addon's memory in KB, as last read, and the highest reading.
    pub memory_kb: Option<u64>,
    pub peak_kb: Option<u64>,
    /// Processor time since login (ms), only with scriptProfile on.
    pub cpu_ms: Option<f64>,
    pub profiling: bool,
    pub jobs: Vec<PerfMeasure>,
    /// The events whose handlers cost the most.
    pub events: Vec<PerfMeasure>,
}

/// One measure: runs (or calls), total, worst and last in ms; frames and
/// the worst frame for work spread over frames.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct PerfMeasure {
    pub key: String,
    pub count: u64,
    pub total_ms: f64,
    pub worst_ms: f64,
    pub last_ms: Option<f64>,
    pub frames: Option<u64>,
    pub worst_frame_ms: Option<f64>,
    /// The piece of the work that frame was busy with, a short word.
    #[serde(default)]
    pub worst_piece: Option<String>,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct AddonError {
    pub at: Timestamp,
    pub message: String,
    pub count: u32,
    pub version: Option<String>,
    /// The addon's last steps before its first time.
    #[serde(default)]
    pub steps: Vec<String>,
}

impl AddonDiagnostics {
    /// Whether an error was recorded by another version of the addon than
    /// the one running now: its cause may be fixed already (the addon keeps
    /// it until «Svuota gli errori»).
    pub fn older(&self, e: &AddonError) -> bool {
        matches!((&self.version, &e.version), (Some(now), Some(then)) if now != then)
    }
}

/// The addon's `/ac perf` report: numbers only (a measure's key is a short
/// word or an event's name), within sane bounds.
fn perf_report(p: &LuaTable) -> AddonPerf {
    let ms = |t: &LuaTable, key: &str| num(t, key).filter(|v| *v >= 0.0 && *v < 1e9);
    let key_ok = |k: &str| !k.is_empty() && k.len() <= 48 && k.chars().all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '.');
    let measures = |key: &str, limit: usize| -> Vec<PerfMeasure> {
        list(p, key)
            .take(limit)
            .filter_map(|m| {
                let k = string(m, "k").filter(|k| key_ok(k))?;
                Some(PerfMeasure {
                    key: k,
                    count: int(m, "n").and_then(|n| u64::try_from(n).ok())?,
                    total_ms: ms(m, "sum").unwrap_or(0.0),
                    worst_ms: ms(m, "max").unwrap_or(0.0),
                    last_ms: ms(m, "last"),
                    frames: int(m, "f").and_then(|n| u64::try_from(n).ok()),
                    worst_frame_ms: ms(m, "fmax"),
                    worst_piece: string(m, "w").filter(|w| key_ok(w)),
                })
            })
            .collect()
    };
    let kb = |key: &str| num(p, key).filter(|v| *v >= 0.0 && *v < 1e9).map(|v| v.round() as u64);
    AddonPerf {
        at: int(p, "at"),
        version: string(p, "v").map(|v| v.chars().take(24).collect()),
        since: int(p, "since"),
        memory_kb: kb("mem"),
        peak_kb: kb("peak"),
        cpu_ms: ms(p, "cpu"),
        profiling: p.get("profiling").and_then(LuaValue::as_bool).unwrap_or(false),
        jobs: measures("jobs", 40),
        events: measures("events", 8),
    }
}

/// Stats as the client reports them: short upper-case names, finite values.
fn stat_table(t: &crate::lua::LuaTable) -> BTreeMap<String, f64> {
    t.entries
        .iter()
        .filter_map(|(k, v)| match k {
            crate::lua::LuaKey::Str(name) if !name.is_empty() && name.len() <= 40 && name.bytes().all(|b| b.is_ascii_uppercase() || b.is_ascii_digit() || b == b'_') => {
                Some((name.clone(), v.as_f64().filter(|x| x.is_finite() && x.abs() < 1e6)?))
            }
            _ => None,
        })
        .take(40)
        .collect()
}

/// `"<id>"` or `"<id>|<suffix>"`, the suffix in plain words.
fn valid_stats_key(key: &str) -> bool {
    let (id, suffix) = key.split_once('|').map_or((key, None), |(a, b)| (a, Some(b)));
    id.parse::<u32>().is_ok_and(|i| i > 0)
        && suffix.map_or(true, |s| !s.is_empty() && s.len() <= 48 && s.chars().all(|c| c.is_alphanumeric() || c == ' ' || c == '\'' || c == '-'))
}

#[derive(Debug, thiserror::Error)]
pub enum ExportError {
    #[error(transparent)]
    Parse(#[from] crate::lua::ParseError),
    #[error("`{DB_VARIABLE}` not found: is this the AzerothCapital.lua SavedVariables file? Log out or /reload after installing the addon.")]
    Missing,
    #[error("`{DB_VARIABLE}` is not a table")]
    NotATable,
    #[error("unsupported export schema {0} (this version reads up to {SCHEMA}); update Azeroth Capital")]
    UnsupportedSchema(i64),
}

/// Parses the text of `WTF/Account/<ACCOUNT>/SavedVariables/AzerothCapital.lua`.
pub fn decode_file(text: &str) -> Result<AddonExport, ExportError> {
    let vars = crate::lua::parse_file(text)?;
    let db = vars.get(DB_VARIABLE).ok_or(ExportError::Missing)?;
    decode_db(db.as_table().ok_or(ExportError::NotATable)?)
}

pub fn decode_db(db: &LuaTable) -> Result<AddonExport, ExportError> {
    let schema = db.get("schema").and_then(LuaValue::as_i64).unwrap_or(0);
    if schema > SCHEMA || schema < 2 {
        return Err(ExportError::UnsupportedSchema(schema));
    }
    let mut out = AddonExport { schema, share: crate::share::read(db), ..Default::default() };
    // `never = { [itemID] = when }`, the time negative once allowed again.
    if let Some(never) = db.get("never").and_then(LuaValue::as_table) {
        for (k, v) in never.entries.iter().take(MAX_NEVER) {
            let (crate::lua::LuaKey::Int(item), Some(at)) = (k, v.as_i64()) else { continue };
            if let (Ok(item @ 1..), true) = (u32::try_from(*item), at != 0) {
                out.never.push((item, at > 0, at.saturating_abs()));
            }
        }
    }

    if let Some(c) = db.get("client").and_then(LuaValue::as_table) {
        out.client = ClientInfo {
            interface: int(c, "interface").and_then(|v| u32::try_from(v).ok()),
            build: string(c, "build"),
            locale: string(c, "locale"),
            region: string(c, "region"),
            addon_version: string(db, "addon"),
        };
    } else {
        out.client.addon_version = string(db, "addon");
    }
    let default_region = out.client.region.clone();
    let default_ruleset = db
        .get("settings")
        .and_then(LuaValue::as_table)
        .and_then(|s| string(s, "ruleset"));
    out.language = db.get("settings").and_then(LuaValue::as_table).and_then(|s| string(s, "lang")).filter(|l| l.len() <= 8);

    if let Some(chars) = db.get("characters").and_then(LuaValue::as_table) {
        // An account has a few dozen characters at most.
        for (key, value) in chars.entries.iter().take(200) {
            let Some(t) = value.as_table() else { continue };
            match decode_character(&key.to_string(), t, default_region.as_deref(), default_ruleset.as_deref()) {
                Ok((c, ledger, mut warnings)) => {
                    out.ledger.extend(ledger);
                    out.warnings.append(&mut warnings);
                    out.characters.push(c);
                }
                Err(w) => out.warnings.push(w),
            }
        }
    }

    // The own record of each character: auctions posted and how they
    // ended, the auctions on sale with their ids, the days of play.
    if let Some(chars) = db.get("characters").and_then(LuaValue::as_table) {
        for (_, value) in chars.entries.iter().take(200) {
            let Some(t) = value.as_table() else { continue };
            let Some(c) = string(t, "guid").and_then(|g| out.characters.iter().find(|c| c.id == g)) else { continue };
            let (id, region, ruleset, faction) = (c.id.clone(), c.region.as_str().to_string(), c.ruleset.clone(), c.faction.clone());
            let (first_post, first_end) = (out.posts.len(), out.ends.len());
            let market = |neutral: bool| format!("{region}/{ruleset}/{}", if neutral { "neutral" } else if faction.is_empty() { "alliance" } else { faction.as_str() });
            for p in strings(t, "posts", MAX_RECORDS) {
                if let Some(post) = own_post(&id, p, &market) {
                    out.posts.push(post);
                }
            }
            for e in strings(t, "ends", MAX_RECORDS) {
                if let Some(end) = auction_end(&id, e) {
                    out.ends.push(end);
                }
            }
            let seen = t.get("seen").and_then(LuaValue::as_table).and_then(|s| int(s, "auctions")).unwrap_or(0);
            for a in list(t, "auctions").take(500) {
                let (Some(auction_id), Some(item)) = (int(a, "a").filter(|v| *v > 0), int(a, "i").and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0)) else { continue };
                out.owned.push(OwnedAuction {
                    character_id: id.clone(),
                    market: market(string(a, "h").as_deref() == Some("neutral")),
                    auction_id,
                    item_id: item,
                    quantity: int(a, "n").unwrap_or(1).max(0) as u64,
                    sold: int(a, "s") == Some(1),
                    seen_at: seen,
                });
            }
            let waiting = waiting_sales(t, &out.posts[first_post..], &out.ends[first_end..]);
            if let Some(c) = out.characters.iter_mut().find(|c| c.id == id) {
                c.sold_waiting = waiting;
            }
            if let Some(farm) = t.get("farm").and_then(LuaValue::as_table) {
                farm_record(&id, farm, &mut out);
            }
            if let Some(raid) = t.get("raid").and_then(LuaValue::as_table) {
                raid_record(&id, raid, &mut out);
            }
            let removed = t.get("servicesRemoved").and_then(LuaValue::as_table).map(|r| services_removed(&id, r)).unwrap_or_default();
            if let Some(services) = t.get("services").and_then(LuaValue::as_table) {
                service_record(&id, services, &removed, &mut out);
            }
            out.services_removed.extend(removed);
            if let Some(demand) = t.get("demand").and_then(LuaValue::as_table) {
                demand_record(&id, demand, &mut out);
            }
            let cleared_at = int(t, "goalOff").filter(|v| *v > 0);
            let past = past_goals(t);
            match t.get("goal").and_then(LuaValue::as_table) {
                Some(goal) => out.goals.push(AddonGoal { cleared_at, past, ..goal_record(&id, goal) }),
                None if cleared_at.is_some() || !past.is_empty() => out.goals.push(AddonGoal { character_id: id.clone(), cleared_at, past, ..Default::default() }),
                None => {}
            }
            if let Some(learn) = t.get("learn").and_then(LuaValue::as_table) {
                learn_record(&id, learn, &mut out);
            }
            if let Some(play) = t.get("play").and_then(LuaValue::as_table) {
                for (k, v) in play.entries.iter().take(40) {
                    let (crate::lua::LuaKey::Int(day), Some(text)) = (k, v.as_str()) else { continue };
                    if let Some(d) = play_day(&id, *day, text) {
                        out.play.push(d);
                    }
                }
            }
        }
    }
    // { [market] = { [item] = "pairs:falls" } }
    if let Some(under) = db.get("under").and_then(LuaValue::as_table) {
        for (market, items) in under.entries.iter().take(8) {
            let (crate::lua::LuaKey::Str(market), Some(items)) = (market, items.as_table()) else { continue };
            if market.len() > 40 || market.split('/').count() != 3 {
                continue;
            }
            for (item, v) in items.entries.iter().take(300) {
                let (crate::lua::LuaKey::Int(item), Some(text)) = (item, v.as_str()) else { continue };
                let mut parts = text.split(':').map(|x| x.parse::<i64>().ok());
                if let (Some(Some(pairs)), Some(Some(falls)), Ok(item)) = (parts.next(), parts.next(), u32::try_from(*item)) {
                    if pairs > 0 && (0..=pairs).contains(&falls) {
                        out.undercuts.push((market.clone(), item, pairs, falls));
                    }
                }
            }
        }
    }
    // { faction = { r2, r8, r24 }, neutral = { … } }: shares of the merchant price.
    if let Some(rates) = db.get("depositRates").and_then(LuaValue::as_table) {
        for kind in ["faction", "neutral"] {
            if let Some(r) = rates.get(kind).and_then(LuaValue::as_table) {
                let at = |i: i64| r.get_index(i).and_then(LuaValue::as_f64).filter(|v| v.is_finite() && *v > 0.0 && *v < 20.0);
                out.deposit_rates.push((kind.to_string(), [at(1), at(2), at(3)]));
            }
        }
    }

    // { [uiMapID] = { n = name, w, h, tw, th, f = { file, … }, o = { [first file] = { w, h, x, y, f = { … } } } } }
    if let Some(maps) = db.get("mapArt").and_then(LuaValue::as_table) {
        for (key, value) in maps.entries.iter().take(300) {
            let (crate::lua::LuaKey::Int(id), Some(t)) = (key, value.as_table()) else { continue };
            if let Some(art) = map_art(*id, t) {
                out.map_art.push(art);
            }
        }
    }

    // { ["npc:<id>" | "mail:<map>:<x>:<y>"] = { k, n, id, map, x, y, z, f, h, at } }
    if let Some(places) = db.get("places").and_then(LuaValue::as_table) {
        for (key, value) in places.entries.iter().take(400) {
            let (crate::lua::LuaKey::Str(key), Some(t)) = (key, value.as_table()) else { continue };
            if let Some(p) = noted_place(key, t) {
                out.places.push(p);
            }
        }
    }

    // Auction house purchases: { log = { { at, c = GUID, i, n, s }, … } }
    if let Some(log) = db.get("purchases").and_then(LuaValue::as_table).and_then(|p| p.get("log")).and_then(LuaValue::as_table) {
        for e in log.entries.values().filter_map(LuaValue::as_table).take(1_000) {
            let (Some(at), Some(owner), Some(item), Some(n)) = (int(e, "at"), string(e, "c"), int(e, "i"), int(e, "n")) else { continue };
            let (Ok(item_id), Ok(quantity)) = (u32::try_from(item), u64::try_from(n)) else { continue };
            if at <= 0 || item_id == 0 || quantity == 0 || quantity > 1_000_000 {
                continue;
            }
            if let Some(c) = out.characters.iter_mut().find(|c| c.id == owner) {
                let copper = int(e, "s").unwrap_or(0).clamp(0, i64::MAX / 4);
                let vendor = e.get("v").and_then(LuaValue::as_bool).unwrap_or(false);
                c.purchases.push(capital_core::character::Purchase { at, item_id, quantity, copper, vendor });
                if let Some(k) = int(e, "k").filter(|k| *k > 0) {
                    out.purchase_advice.push((owner.clone(), at, item_id, k));
                }
            }
        }
        for c in &mut out.characters {
            c.purchases.sort_by_key(|p| p.at);
        }
    }

    // Vendor flipping: { last = {…}, log = { {…}, … }, hold = { [item] = { n, c, at } } }.
    if let Some(f) = db.get("flips").and_then(LuaValue::as_table) {
        out.flip_snapshot = f.get("last").and_then(LuaValue::as_table).and_then(parse_flip_snapshot);
        out.flip_events = list(f, "log").take(1_000).filter_map(parse_flip_event).collect();
        // hold = { [character GUID] = { [item] = { n, c, at } } }: each
        // character's own units, summed by item.
        if let Some(hold) = f.get("hold").and_then(LuaValue::as_table) {
            let mut by_item: BTreeMap<u32, (u64, i64)> = BTreeMap::new();
            for (guid, items) in hold.entries.iter().take(100) {
                let (crate::lua::LuaKey::Str(guid), Some(items)) = (guid, items.as_table()) else { continue };
                if !valid_guid(guid) {
                    continue;
                }
                for (key, value) in items.entries.iter().take(1_000) {
                    let (crate::lua::LuaKey::Int(id), Some(h)) = (key, value.as_table()) else { continue };
                    let (Some(item), Some(n)) = (u32::try_from(*id).ok().filter(|i| *i > 0), int(h, "n").filter(|n| *n > 0 && *n <= 1_000_000)) else { continue };
                    let e = by_item.entry(item).or_default();
                    e.0 += n as u64;
                    e.1 += int(h, "c").unwrap_or(0).clamp(0, MAX_COPPER);
                }
            }
            out.flip_hold = by_item.into_iter().map(|(item, (n, c))| (item, n, c)).collect();
        }
    }

    let text = |v: &LuaValue, max: usize| v.as_str().map(|s| s.chars().take(max).collect::<String>());
    if let Some(st) = db.get("selftest").and_then(LuaValue::as_table) {
        let d = &mut out.diagnostics;
        d.selftest_at = int(st, "at");
        d.addon_build = st.get("b").and_then(|v| text(v, 60));
        d.passed = int(st, "ok").and_then(|v| u32::try_from(v).ok()).unwrap_or(0);
        d.total = int(st, "total").and_then(|v| u32::try_from(v).ok()).unwrap_or(0);
        d.checks = list(st, "r")
            .take(60)
            .filter_map(|r| Some((string(r, "n")?.chars().take(80).collect(), r.get("ok").and_then(LuaValue::as_bool).unwrap_or(false), string(r, "x").map(|x| x.chars().take(300).collect()))))
            .collect();
        d.notes = st.get("notes").and_then(LuaValue::as_table).map(|n| n.entries.values().filter_map(|v| text(v, 300)).take(20).collect()).unwrap_or_default();
    }
    out.diagnostics.version = string(db, "addon").or_else(|| db.get("selftest").and_then(LuaValue::as_table).and_then(|st| string(st, "v"))).filter(|v| v.len() <= 24);
    if let Some(p) = db.get("perf").and_then(LuaValue::as_table) {
        out.diagnostics.perf = Some(perf_report(p));
    }
    let texts = |t: &LuaTable, key: &str, max: usize| -> Vec<String> {
        t.get(key).and_then(LuaValue::as_table).map(|l| l.entries.values().filter_map(|v| text(v, 300)).take(max).collect()).unwrap_or_default()
    };
    if let Some(c) = db.get("check").and_then(LuaValue::as_table) {
        out.diagnostics.check = Some(AddonCheck {
            at: int(c, "at"),
            version: string(c, "v").filter(|v| v.len() <= 24),
            problems: int(c, "n").and_then(|n| u32::try_from(n).ok()).unwrap_or(0),
            look: texts(c, "look", 60),
            lines: texts(c, "l", 800),
        });
    }
    if let Some(c) = db.get("coexist").and_then(LuaValue::as_table) {
        // Addon folder names only: letters, digits, `_` and `-`.
        let names = |key: &str| -> Vec<String> {
            c.get(key)
                .and_then(LuaValue::as_table)
                .map(|t| t.entries.values().filter_map(|v| text(v, 64)).filter(|n| !n.is_empty()).take(20).collect())
                .unwrap_or_default()
        };
        out.diagnostics.coexist = names("seen").into_iter().filter(|n| n.chars().all(|ch| ch.is_ascii_alphanumeric() || ch == '_' || ch == '-')).collect();
        out.diagnostics.coexist_adapted = names("adapted");
    }
    // errorCount = { v = version, n = total, at = { ["Guard.lua:12"] = n, … } }
    if let Some(c) = db.get("errorCount").and_then(LuaValue::as_table) {
        let place_ok = |p: &str| !p.is_empty() && p.len() <= 48 && p.chars().all(|ch| ch.is_ascii_alphanumeric() || "_-.:?".contains(ch));
        let mut places: Vec<(String, u32)> = c
            .get("at")
            .and_then(LuaValue::as_table)
            .map(|t| {
                t.entries
                    .iter()
                    .filter_map(|(k, v)| match k {
                        crate::lua::LuaKey::Str(p) if place_ok(p) => Some((p.clone(), u32::try_from(v.as_i64()?).ok()?)),
                        _ => None,
                    })
                    .collect()
            })
            .unwrap_or_default();
        places.sort_by(|a, b| b.1.cmp(&a.1).then_with(|| a.0.cmp(&b.0)));
        places.truncate(30);
        out.diagnostics.error_total = int(c, "n").and_then(|n| u32::try_from(n).ok()).unwrap_or(0);
        out.diagnostics.error_places = places;
        out.diagnostics.error_version = string(c, "v").filter(|v| v.len() <= 24);
    }
    if let Some(errors) = db.get("errors").and_then(LuaValue::as_table) {
        out.diagnostics.errors = errors
            .entries
            .values()
            .filter_map(LuaValue::as_table)
            .take(20)
            .filter_map(|e| {
                Some(AddonError {
                    at: int(e, "at").unwrap_or(0),
                    message: e.get("m").and_then(|m| text(m, 300))?,
                    count: int(e, "n").and_then(|v| u32::try_from(v).ok()).unwrap_or(1),
                    version: string(e, "v"),
                    steps: texts(e, "t", 20),
                })
            })
            .collect();
    }

    if let Some(schematics) = db.get("schematics").and_then(LuaValue::as_table) {
        for (key, value) in schematics.entries.iter().take(MAX_LIST) {
            let Some(t) = value.as_table() else { continue };
            let spell = match key {
                crate::lua::LuaKey::Int(i) => u32::try_from(*i).ok(),
                _ => None,
            };
            if let Some(r) = spell.and_then(|id| schematic(id, t)) {
                out.recipes.push(r);
            }
        }
    }

    // produced = { { t = start, at = last, c = guid, s = spell, n = crafts }, … }
    if let Some(list) = db.get("produced").and_then(LuaValue::as_table) {
        for value in list.entries.values().take(2_000) {
            let Some(e) = value.as_table() else { continue };
            let (Some(spell), Some(guid)) = (int(e, "s").and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0), string(e, "c")) else { continue };
            if !valid_guid(&guid) {
                continue;
            }
            let at = int(e, "at").unwrap_or(0);
            let started_at = int(e, "t").filter(|t| *t > 0 && *t <= at).unwrap_or(at);
            let crafts = int(e, "n").and_then(|v| u32::try_from(v).ok()).filter(|n| (1..=10_000).contains(n));
            if let (true, Some(crafts)) = (at > 0, crafts) {
                out.produced.push(Production { character_id: guid, started_at, at, spell_id: spell, crafts, advice: int(e, "k").filter(|k| *k > 0) });
            }
        }
    }

    // The newest scan, then the last one of every other house the addon
    // keeps (`scans`, by market; Blackwater's beside the faction's).
    if let Some(t) = db.get("scan").and_then(LuaValue::as_table) {
        out.scan = parse_scan(t);
    }
    if let Some(others) = db.get("scans").and_then(LuaValue::as_table) {
        for (_, value) in others.entries.iter().take(8) {
            if let Some(scan) = value.as_table().and_then(parse_scan) {
                if !out.scan.as_ref().is_some_and(|s| s.market == scan.market) && !out.other_scans.iter().any(|o| o.market == scan.market) {
                    out.other_scans.push(scan);
                }
            }
        }
    }

    // { ["<id>"] or ["<id>|<suffix>"] = { at, s = { AGILITY = 7, … } } }
    if let Some(cache) = db.get("itemStats").and_then(LuaValue::as_table) {
        for (key, value) in cache.entries.iter().take(6_000) {
            let crate::lua::LuaKey::Str(key) = key else { continue };
            let Some(stats) = value.as_table().and_then(|t| t.get("s")).and_then(LuaValue::as_table) else { continue };
            if valid_stats_key(key) {
                out.item_stats.push((key.clone(), stat_table(stats)));
            }
        }
    }
    if let Some(items) = db.get("items").and_then(LuaValue::as_table) {
        for (key, value) in items.entries.iter().take(50_000) {
            let (crate::lua::LuaKey::Int(id), Some(t)) = (key, value.as_table()) else { continue };
            let Some(id) = u32::try_from(*id).ok().filter(|i| *i > 0) else { continue };
            let mut info = ItemInfo::named(id, "");
            info.vendor_sell = int(t, "s").filter(|v| *v > 0 && *v < 1_000_000_000_000);
            info.required_level = int(t, "r").and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0 && *v <= 100);
            let (class, sub) = class_names(int(t, "c"), int(t, "u"));
            info.class_name = class.map(str::to_string);
            info.subclass_name = sub.map(str::to_string);
            info.quality = int(t, "q").and_then(|q| u8::try_from(q).ok()).and_then(Quality::from_index);
            info.max_stack = int(t, "st").and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0);
            info.binding = int(t, "b").and_then(Binding::from_client);
            info.item_level = int(t, "l").and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0 && *v < 10_000);
            info.equip_slot = string(t, "e").filter(|e| valid_slot(e));
            // How it binds and its stack, the client's word under build `v`.
            let said = GameFacts { item_id: id, build: int(t, "v").and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0), binding: info.binding, max_stack: info.max_stack.filter(|s| *s <= 10_000), disenchantable: None };
            if !said.is_empty() {
                out.game_facts.push(said);
            }
            out.items.push(info);
        }
    }
    // noDisenchant = { [item] = "1.60.1.71309" (the client build whose
    // tooltip said it cannot be disenchanted; true in a save before builds
    // were kept) | false (a later client's tooltip says it can be) }.
    if let Some(never) = db.get("noDisenchant").and_then(LuaValue::as_table) {
        for (key, value) in never.entries.iter().take(1_000) {
            let crate::lua::LuaKey::Int(id) = key else { continue };
            let Some(item_id) = u32::try_from(*id).ok().filter(|i| *i > 0) else { continue };
            let (disenchantable, build) = match value {
                LuaValue::String(b) => (false, build_number(b)),
                LuaValue::Bool(true) => (false, None),
                LuaValue::Bool(false) => (true, None),
                _ => continue,
            };
            out.game_facts.push(GameFacts { item_id, build, disenchantable: Some(disenchantable), ..Default::default() });
        }
    }
    // { [item] = "INVTYPE_…" }: the slot of the items the app prices.
    if let Some(slots) = db.get("slots").and_then(LuaValue::as_table) {
        for (key, value) in slots.entries.iter().take(50_000) {
            let (crate::lua::LuaKey::Int(id), Some(slot)) = (key, value.as_str()) else { continue };
            let Some(id) = u32::try_from(*id).ok().filter(|i| *i > 0) else { continue };
            if valid_slot(slot) {
                let mut info = ItemInfo::named(id, "");
                info.equip_slot = Some(slot.to_string());
                out.items.push(info);
            }
        }
    }

    // merchants = { [npc] = { name, at, faction, b = build, c = guid,
    // items = { { i, n, p, a, f }, … }, own = { [guid] = { at, b, f,
    // p = { [item] = price } } } }: the latest visit (`c` saw it under the
    // client build `b`), and the gold prices the other characters who saw
    // that merchant paid at their own visit.
    if let Some(merchants) = db.get("merchants").and_then(LuaValue::as_table) {
        let build_of = |t: &LuaTable| string(t, "b").filter(|b| b.len() <= 40);
        for (key, value) in merchants.entries.iter().take(1_000) {
            let (crate::lua::LuaKey::Int(npc), Some(m)) = (key, value.as_table()) else { continue };
            let Some(npc_id) = u32::try_from(*npc).ok() else { continue };
            let merchant = string(m, "name").unwrap_or_else(|| format!("NPC {npc_id}"));
            let faction = string(m, "faction").map(|f| f.to_ascii_lowercase());
            let seen_at = int(m, "at").unwrap_or(0);
            let build = build_of(m);
            let visitor = string(m, "c").filter(|g| valid_guid(g));
            let mut base: Vec<MerchantOffer> = Vec::new();
            for line in list(m, "items").take(500) {
                let Some(item_id) = int(line, "i").and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0) else { continue };
                let price = int(line, "p").filter(|v| *v > 0);
                let favor = int(line, "f").and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0);
                if price.is_none() && favor.is_none() {
                    continue;
                }
                base.push(MerchantOffer {
                    npc_id,
                    merchant: merchant.clone(),
                    faction: faction.clone(),
                    item_id,
                    price,
                    stack: int(line, "n").and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0).unwrap_or(1),
                    available: int(line, "a").and_then(|v| u32::try_from(v).ok()),
                    favor,
                    seen_at,
                });
            }
            if let Some(own) = m.get("own").and_then(LuaValue::as_table) {
                for (who, v) in own.entries.iter().take(12) {
                    let (crate::lua::LuaKey::Str(guid), Some(o)) = (who, v.as_table()) else { continue };
                    if !valid_guid(guid) || visitor.as_deref() == Some(guid.as_str()) {
                        continue;
                    }
                    let at = int(o, "at").unwrap_or(0).min(seen_at);
                    let side = string(o, "f").map(|f| f.to_ascii_lowercase()).or_else(|| faction.clone());
                    let Some(prices) = o.get("p").and_then(LuaValue::as_table) else { continue };
                    for (k, v) in prices.entries.iter().take(500) {
                        let (crate::lua::LuaKey::Int(item), Some(price)) = (k, v.as_i64().filter(|p| *p > 0)) else { continue };
                        let Some(item_id) = u32::try_from(*item).ok().filter(|i| *i > 0) else { continue };
                        let like = base.iter().find(|b| b.item_id == item_id);
                        let offer = MerchantOffer {
                            npc_id,
                            merchant: merchant.clone(),
                            faction: side.clone(),
                            item_id,
                            price: Some(price),
                            stack: like.map_or(1, |b| b.stack),
                            available: like.and_then(|b| b.available),
                            favor: None,
                            seen_at: at,
                        };
                        out.merchant_offers.push(SeenOffer { offer, build: build_of(o), character: Some(guid.clone()) });
                    }
                }
            }
            out.merchant_offers.extend(base.into_iter().map(|offer| SeenOffer { offer, build: build.clone(), character: visitor.clone() }));
        }
    }

    // cdlen = { [spell] = seconds }: how long a profession cooldown lasts,
    // read from the game (at most a month).
    if let Some(cd) = db.get("cdlen").and_then(LuaValue::as_table) {
        for (k, v) in cd.entries.iter().take(200) {
            let (crate::lua::LuaKey::Int(spell), Some(secs)) = (k, v.as_i64()) else { continue };
            if let (Ok(spell), Ok(secs)) = (u32::try_from(*spell), u32::try_from(secs)) {
                if spell > 0 && (60..=31 * 86_400).contains(&secs) {
                    out.cooldown_lengths.insert(spell, secs);
                }
            }
        }
    }

    // sources = { [spell] = "Vendor: …; Zone: …" }: the client's own words
    // on where a recipe comes from, cut to a sensible length.
    if let Some(src) = db.get("sources").and_then(LuaValue::as_table) {
        for (k, v) in src.entries.iter().take(1_000) {
            let (crate::lua::LuaKey::Int(spell), Some(text)) = (k, v.as_str()) else { continue };
            let text = text.trim();
            if let Ok(spell) = u32::try_from(*spell) {
                if spell > 0 && !text.is_empty() {
                    out.recipe_sources.push((spell, text.chars().take(300).collect()));
                }
            }
        }
    }

    // trainers = { [profession] = { at, lines = { [name] = { s, c, i, lv, t } } } }
    if let Some(trainers) = db.get("trainers").and_then(LuaValue::as_table) {
        for (key, value) in trainers.entries.iter().take(40) {
            let (crate::lua::LuaKey::Str(profession), Some(t)) = (key, value.as_table()) else { continue };
            if profession.is_empty() || profession.len() > 32 || !profession.bytes().all(|b| b.is_ascii_lowercase() || b == b'-') {
                continue;
            }
            let seen = int(t, "at").unwrap_or(0);
            let Some(lines) = t.get("lines").and_then(LuaValue::as_table) else { continue };
            for (name, line) in lines.entries.iter().take(600) {
                let (crate::lua::LuaKey::Str(name), Some(l)) = (name, line.as_table()) else { continue };
                let name = name.trim();
                if name.is_empty() || name.chars().count() > 120 {
                    continue;
                }
                let Some(skill) = int(l, "s").and_then(|v| u32::try_from(v).ok()).filter(|v| *v <= 1_000) else { continue };
                out.trainer_lines.push(capital_core::leveling::TrainerLine {
                    profession: profession.clone(),
                    name: name.to_string(),
                    skill,
                    cost: int(l, "c").filter(|c| *c >= 0),
                    product_id: int(l, "i").and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0),
                    level: int(l, "lv").and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0 && *v <= 100),
                    seen_at: int(l, "t").unwrap_or(seen),
                });
            }
        }
    }

    if let Some(calendar) = db.get("calendar").and_then(LuaValue::as_table) {
        out.calendar = game_calendar(calendar);
    }

    // The player's own disenchants, the recipes that make no item and the
    // addon's own price history of each house.
    if let Some(t) = db.get("disenchants").and_then(LuaValue::as_table) {
        disenchants(t, &mut out);
    }
    if let Some(t) = db.get("effects").and_then(LuaValue::as_table) {
        out.effects = known_effects(t);
    }
    if let Some(t) = db.get("history").and_then(LuaValue::as_table) {
        out.history = addon_history(t);
    }

    if let Some(points) = db.get("points").and_then(LuaValue::as_table) {
        for (i, p) in points.entries.values().take(MAX_LIST).enumerate() {
            let Some(p) = p.as_table() else { continue };
            let (Some(x), Some(y)) = (num(p, "x"), num(p, "y")) else { continue };
            if !(0.0..=100.0).contains(&x) || !(0.0..=100.0).contains(&y) {
                out.warnings.push(format!("point {} ignored: coordinates out of range", i + 1));
                continue;
            }
            let at = int(p, "at").unwrap_or(0);
            let character_id = string(p, "by");
            out.points.push(MapPoint {
                id: string(p, "id").unwrap_or_else(|| format!("{}:{}:{}", character_id.clone().unwrap_or_default(), at, i + 1)),
                zone: string(p, "zone").unwrap_or_else(|| "?".into()),
                map_id: int(p, "map").and_then(|v| u32::try_from(v).ok()),
                x,
                y,
                name: string(p, "name").unwrap_or_default(),
                kind: string(p, "kind").unwrap_or_else(|| "manual".into()),
                at,
                character_id,
            });
        }
    }
    Ok(out)
}

type Decoded = (Character, Vec<LedgerEntry>, Vec<String>);

fn decode_character(key: &str, t: &LuaTable, default_region: Option<&str>, default_ruleset: Option<&str>) -> Result<Decoded, String> {
    let mut warnings = Vec::new();
    let id = string(t, "guid").unwrap_or_else(|| key.to_string());
    if !valid_guid(&id) {
        return Err("a character with an invalid id was ignored".to_string());
    }
    let first = string(t, "name").ok_or_else(|| format!("character {id} ignored: no name"))?;
    // Forever characters have a surname; names are unique per region only
    // together with it.
    let name = match string(t, "surname") {
        Some(surname) => format!("{first} {surname}"),
        None => first,
    };
    let region_raw = string(t, "region").or(default_region.map(str::to_string));
    let region: Region = match region_raw.as_deref().map(str::parse) {
        Some(Ok(r)) => r,
        _ => {
            warnings.push(format!("{name}: unknown region, assuming EU (set it with /ac region)"));
            Region::Eu
        }
    };
    let ruleset_raw = string(t, "ruleset").or(default_ruleset.map(str::to_string));
    let ruleset_slug = match ruleset_raw {
        Some(r) => ruleset::normalize(&r),
        None => {
            warnings.push(format!("{name}: ruleset not set, assuming Normal (set it with /ac ruleset)"));
            ruleset::NORMAL.to_string()
        }
    };
    let faction = string(t, "faction").unwrap_or_default().to_ascii_lowercase();

    let mut holdings = Vec::new();
    for loc in Location::ALL {
        if let Some(list) = t.get(loc.as_str()).and_then(LuaValue::as_table) {
            for entry in list.entries.values().take(MAX_LIST) {
                let seen_at = t.get("seen").and_then(LuaValue::as_table).and_then(|s| int(s, loc.as_str()));
                if let Some(h) = entry.as_table().and_then(|e| holding(e, loc, seen_at)) {
                    holdings.push(h);
                }
            }
        }
    }

    let professions = list(t, "professions")
        .filter_map(|p| {
            Some(ProfessionSkill {
                name: string(p, "name")?,
                rank: int(p, "rank").unwrap_or(0).max(0) as u32,
                max_rank: int(p, "max").unwrap_or(0).max(0) as u32,
                not_levelled: p.get("off").and_then(LuaValue::as_bool).unwrap_or(false),
            })
        })
        .collect();

    let mut known_recipes: Vec<u32> = match t.get("recipes").and_then(LuaValue::as_table) {
        // Either a list of ids or a set { [id] = true }.
        Some(r) if r.is_sequence() => r.entries.values().take(MAX_LIST).filter_map(|v| v.as_i64()).filter_map(|v| u32::try_from(v).ok()).collect(),
        Some(r) => r
            .entries
            .iter()
            .filter(|(_, v)| v.as_bool().unwrap_or(false))
            .filter_map(|(k, _)| match k {
                crate::lua::LuaKey::Int(i) => u32::try_from(*i).ok(),
                _ => None,
            })
            .take(MAX_LIST)
            .collect(),
        None => Vec::new(),
    };
    known_recipes.sort_unstable();
    known_recipes.dedup();

    let currencies = list(t, "currencies")
        .filter_map(|c| {
            Some(CurrencyAmount {
                id: u32::try_from(int(c, "id")?).ok()?,
                name: string(c, "name").unwrap_or_default(),
                quantity: int(c, "n").unwrap_or(0).max(0) as u64,
            })
        })
        .collect();

    let reputations = list(t, "reputations")
        .filter_map(|r| {
            Some(ReputationStanding {
                faction_id: u32::try_from(int(r, "id")?).ok()?,
                name: string(r, "name").unwrap_or_default(),
                reaction: int(r, "reaction").unwrap_or(0).clamp(0, 8) as u8,
                value: int(r, "value").unwrap_or(0),
                max: int(r, "max").unwrap_or(0),
            })
        })
        .collect();

    let mut observed = BTreeMap::new();
    if let Some(seen) = t.get("seen").and_then(LuaValue::as_table) {
        for (k, v) in seen.entries.iter().take(40) {
            if let Some(ts) = v.as_i64() {
                observed.insert(k.to_string(), ts);
            }
        }
    }

    // Copies of one invoice key are numbered again in the order of the
    // list, the name the addon used to keep in the key left out: as the
    // addon numbers them when it rewrites its file, and as the app's
    // database was keyed when names were forgotten.
    let mut copies: BTreeMap<String, u32> = BTreeMap::new();
    let mut ledger: Vec<LedgerEntry> = list(t, "invoices").filter_map(|i| invoice(&id, i, &mut copies)).collect();
    drop_nameless_twins(&mut ledger);

    // { [profession] = { r = highest skill a line with an item asked, t = when } }
    let trainer_reach: BTreeMap<String, u32> = t
        .get("trainers")
        .and_then(LuaValue::as_table)
        .map(|tr| {
            tr.entries
                .iter()
                .filter_map(|(k, v)| match k {
                    crate::lua::LuaKey::Str(slug) if slug.len() <= 24 && slug.chars().all(|c| c.is_ascii_lowercase() || c == '-') => {
                        let reach = v.as_table().and_then(|e| int(e, "r")).filter(|r| (1..=1_000).contains(r))?;
                        Some((slug.clone(), reach as u32))
                    }
                    _ => None,
                })
                .take(20)
                .collect()
        })
        .unwrap_or_default();

    // { [recipeID] = readyAt }
    let cooldowns: BTreeMap<u32, i64> = t
        .get("cooldowns")
        .and_then(LuaValue::as_table)
        .map(|cd| {
            cd.entries
                .iter()
                .filter_map(|(k, v)| match k {
                    crate::lua::LuaKey::Int(i) => Some((u32::try_from(*i).ok()?, v.as_i64().filter(|t| *t > 0)?)),
                    _ => None,
                })
                .take(500)
                .collect()
        })
        .unwrap_or_default();
    // { { time, copper }, … }
    let mut money_log: Vec<(i64, i64)> = t
        .get("moneyLog")
        .and_then(LuaValue::as_table)
        .map(|log| {
            log.entries
                .values()
                .filter_map(|p| {
                    let p = p.as_table()?;
                    Some((p.get_index(1)?.as_i64()?, p.get_index(2)?.as_i64()?.max(0)))
                })
                .filter(|(at, _)| *at > 0)
                .take(MAX_LIST)
                .collect()
        })
        .unwrap_or_default();
    money_log.sort_by_key(|(at, _)| *at);
    money_log.dedup_by_key(|(at, _)| *at);
    if money_log.len() > 1_000 {
        money_log.drain(..money_log.len() - 1_000);
    }

    // { { s = slot, i = item, l = level, e = enchant, g = { gems }, q } }
    let gear: Vec<capital_core::character::GearPiece> = list(t, "gear")
        .filter_map(|g| {
            let slot = u8::try_from(int(g, "s")?).ok().filter(|s| (1..=19).contains(s))?;
            let item_id = u32::try_from(int(g, "i")?).ok().filter(|i| *i > 0)?;
            let gems = g
                .get("g")
                .and_then(LuaValue::as_table)
                .map(|gs| gs.entries.values().filter_map(|v| v.as_i64().and_then(|x| u32::try_from(x).ok())).take(4).collect())
                .unwrap_or_default();
            Some(capital_core::character::GearPiece {
                slot,
                item_id,
                name: string(g, "n").map(|n| n.chars().take(80).collect()),
                item_level: int(g, "l").and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0 && *v < 10_000),
                enchant: int(g, "e").and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0),
                gems,
                quality: int(g, "q").and_then(|v| u8::try_from(v).ok()),
                stats: g.get("st").and_then(LuaValue::as_table).map(stat_table).unwrap_or_default(),
            })
        })
        .take(19)
        .collect();
    // { { n = tree, p = points, t = { { n, r, m, y, x } } } }
    let talents: Vec<capital_core::character::TalentTree> = list(t, "talents")
        .filter_map(|tree| {
            let name = string(tree, "n")?;
            let talents = list(tree, "t")
                .filter_map(|x| {
                    Some(capital_core::character::Talent {
                        name: string(x, "n")?,
                        rank: u32::try_from(int(x, "r")?).ok()?,
                        max_rank: int(x, "m").and_then(|v| u32::try_from(v).ok()).unwrap_or(1),
                        tier: int(x, "y").and_then(|v| u32::try_from(v).ok()).unwrap_or(0),
                        column: int(x, "x").and_then(|v| u32::try_from(v).ok()).unwrap_or(0),
                    })
                })
                .take(60)
                .collect();
            Some(capital_core::character::TalentTree { name, points: int(tree, "p").and_then(|v| u32::try_from(v).ok()).unwrap_or(0), talents })
        })
        .take(5)
        .collect();
    let stats: BTreeMap<String, f64> = t
        .get("stats")
        .and_then(LuaValue::as_table)
        .map(|s| {
            s.entries
                .iter()
                .filter_map(|(k, v)| match k {
                    crate::lua::LuaKey::Str(name) if name.len() <= 20 => Some((name.clone(), v.as_f64().filter(|x| x.is_finite())?)),
                    _ => None,
                })
                .collect()
        })
        .unwrap_or_default();

    let character = Character {
        id: id.clone(),
        name,
        region,
        ruleset: ruleset_slug,
        faction,
        race: string(t, "race"),
        class: string(t, "class"),
        level: int(t, "level").unwrap_or(0).clamp(0, 1_000) as u32,
        money: int(t, "money").unwrap_or(0).max(0),
        holdings,
        professions,
        known_recipes,
        profile_recipes: Vec::new(),
        battlenet_id: None,
        cooldowns,
        trainer_reach,
        money_log,
        currencies,
        reputations,
        observed,
        gear,
        talents,
        unspent_talents: int(t, "freeTalents").and_then(|v| u32::try_from(v).ok()).filter(|v| *v <= 100),
        spec: string(t, "spec").map(|s| s.chars().take(40).collect()),
        stats,
        purchases: Vec::new(),
        sold_waiting: Vec::new(),
        updated_at: int(t, "updated").unwrap_or(0),
    };
    Ok((character, ledger, warnings))
}

/// `INVTYPE_` followed by capitals and underscores.
fn valid_slot(s: &str) -> bool {
    s.len() <= 32 && s.strip_prefix("INVTYPE_").is_some_and(|rest| !rest.is_empty() && rest.bytes().all(|b| b.is_ascii_uppercase() || b == b'_' || b.is_ascii_digit()))
}

fn schematic(spell_id: u32, t: &LuaTable) -> Option<Recipe> {
    let product_id = u32::try_from(int(t, "out")?).ok().filter(|v| *v > 0)?;
    let reagents: Vec<Reagent> = t
        .get("r")
        .and_then(LuaValue::as_table)?
        .entries
        .values()
        .take(MAX_LIST)
        .filter_map(|v| {
            let pair = v.as_table()?;
            Some(Reagent {
                item_id: u32::try_from(pair.get_index(1)?.as_i64()?).ok()?,
                quantity: u32::try_from(pair.get_index(2)?.as_i64()?).ok()?,
            })
        })
        .filter(|r| r.item_id > 0 && r.quantity > 0)
        .collect();
    if reagents.is_empty() {
        return None;
    }
    let name = string(t, "name").unwrap_or_else(|| format!("Recipe #{spell_id}"));
    let yield_min = int(t, "min").and_then(|v| u32::try_from(v).ok()).unwrap_or(1).max(1);
    let yield_max = int(t, "max").and_then(|v| u32::try_from(v).ok()).unwrap_or(yield_min).max(yield_min);
    Some(Recipe {
        spell_id,
        cooldown_secs: int(t, "cd").and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0).or_else(|| known_cooldown(&name)),
        aliases: Vec::new(),
        name,
        profession: string(t, "prof").unwrap_or_else(|| "unknown".into()).to_ascii_lowercase(),
        product_id,
        yield_min,
        yield_max,
        reagents,
        recipe_item_id: None,
        taught_by: Vec::new(),
        skill_required: None,
    })
}

/// `seen_at`: when the section was observed (own auctions record the
/// seconds left at that moment in `t`).
fn holding(e: &LuaTable, location: Location, seen_at: Option<Timestamp>) -> Option<Holding> {
    let item_id = u32::try_from(int(e, "i")?).ok().filter(|i| *i > 0)?;
    let quantity = int(e, "n").unwrap_or(1).max(0) as u64;
    // An auction sold and waiting for the mail (`s = 1`) is no longer the
    // player's to sell: kept for the record of its outcome, not as goods.
    if quantity == 0 || (location == Location::Auctions && int(e, "s") == Some(1)) {
        return None;
    }
    Some(Holding {
        item_id,
        variant: string(e, "v").unwrap_or_default(),
        quantity,
        location,
        bound: e.get("b").and_then(LuaValue::as_bool).unwrap_or(false),
        listed_unit_price: int(e, "p").filter(|p| *p > 0),
        expires_at: match (int(e, "t"), seen_at) {
            (Some(t), Some(seen)) if t > 0 => Some(seen + t),
            _ => None,
        },
        listed_house: string(e, "h"),
        auction_id: int(e, "a").filter(|a| *a > 0),
    })
}

/// An invoice the addon read before the client had the item's name (saved
/// by versions before 0.9.1) is the same letter as the one read after with
/// it: the nameless copy goes when a named one of the same kind, quantity
/// and amount sits within the hour.
pub fn drop_nameless_twins(entries: &mut Vec<LedgerEntry>) {
    let named: Vec<(EntryKind, u64, i64, i64)> = entries.iter().filter(|e| !e.item_name.is_empty()).map(|e| (e.kind, e.quantity, e.amount, e.at)).collect();
    entries.retain(|e| !e.item_name.is_empty() || !named.iter().any(|(k, q, a, at)| *k == e.kind && *q == e.quantity && *a == e.amount && (at - e.at).abs() < 3_600));
}

fn invoice(character_id: &str, i: &LuaTable, copies: &mut BTreeMap<String, u32>) -> Option<LedgerEntry> {
    let kind = match string(i, "kind")?.as_str() {
        "sale" | "seller" => EntryKind::Sale,
        "purchase" | "buyer" => EntryKind::Purchase,
        "expired" | "cancelled" | "deposit_lost" => EntryKind::DepositLost,
        _ => return None,
    };
    let at = int(i, "at")?;
    let item_name = string(i, "item").unwrap_or_default();
    let raw_amount = int(i, "amount").unwrap_or(0).max(0);
    let amount = match kind {
        EntryKind::Sale => raw_amount,
        _ => -raw_amount,
    };
    let id = match string(i, "id") {
        Some(key) => match capital_core::ledger::split_invoice_key(&key) {
            Some((base, _)) => {
                let n = copies.entry(base.clone()).or_insert(0);
                *n += 1;
                invoice_id_from_key(character_id, &format!("{base}#{n}"))
            }
            None => invoice_id_from_key(character_id, &key),
        },
        None => invoice_id(character_id, kind, &item_name, amount, at),
    };
    // The name of the buyer or seller an older addon kept (`who`) is not
    // read: no other player's name enters the app.
    Some(LedgerEntry {
        id,
        at,
        character_id: character_id.to_string(),
        kind,
        item_id: int(i, "itemId").and_then(|v| u32::try_from(v).ok()),
        item_name,
        quantity: int(i, "n").unwrap_or(1).max(0) as u64,
        amount,
        fee: int(i, "cut").unwrap_or(0).max(0),
        counterparty: None,
        note: None,
    })
}

/// Records kept per character (posts, ends).
const MAX_RECORDS: usize = 1_000;

/// `"item:units,item:units"`: at most 24 kinds, each a sensible count.
fn farm_items(text: &str) -> Vec<(u32, u64)> {
    let mut out: Vec<(u32, u64)> = text
        .split(',')
        .filter_map(|p| {
            let (item, units) = p.split_once(':')?;
            Some((item.trim().parse::<u32>().ok().filter(|i| *i > 0)?, units.trim().parse::<u64>().ok().filter(|u| (1..=1_000_000).contains(u))?))
        })
        .take(24)
        .collect();
    out.sort_unstable();
    out.dedup_by_key(|e| e.0);
    out
}

/// A session's source: `"count;coins;items"`.
fn farm_source(key: &str, text: &str) -> Option<capital_core::session::SessionSource> {
    capital_core::session::SourceKey::parse(key)?;
    let f: Vec<&str> = text.split(';').collect();
    let count = f.first()?.parse::<u64>().ok().filter(|n| *n <= 100_000)?;
    let coins = f.get(1).and_then(|c| c.parse::<i64>().ok()).filter(|c| (0..1_000_000_000_000).contains(c)).unwrap_or(0);
    Some(capital_core::session::SessionSource { key: key.to_string(), count, coins, items: f.get(2).map(|i| farm_items(i)).unwrap_or_default() })
}

/// `farm = { s = { { m, at, e, s, k, c, x, r, src = { [key] = "n;c;items" } }, … },
/// t = { [key] = "n;active;sessions;coins;at;items" } }`: a character's
/// farming sessions and each source's totals (quantities and times).
fn farm_record(character_id: &str, farm: &LuaTable, out: &mut AddonExport) {
    use capital_core::session::{FarmSession, FarmTotal, SourceKey, KEEP_SESSIONS};
    for s in list(farm, "s").take(KEEP_SESSIONS) {
        let (Some(map_id), Some(started_at)) = (int(s, "m").and_then(|m| u32::try_from(m).ok()).filter(|m| (1..1_000_000).contains(m)), int(s, "at").filter(|a| *a > 0)) else { continue };
        let ended_at = int(s, "e").filter(|e| *e >= started_at).unwrap_or(started_at);
        let Some(active_secs) = int(s, "s").filter(|a| (1..=2 * 86_400).contains(a) && *a <= ended_at - started_at + 600) else { continue };
        let mut sources: Vec<capital_core::session::SessionSource> = s
            .get("src")
            .and_then(LuaValue::as_table)
            .map(|src| {
                src.entries
                    .iter()
                    .take(200)
                    .filter_map(|(k, v)| match (k, v.as_str()) {
                        (crate::lua::LuaKey::Str(k), Some(text)) => farm_source(k, text),
                        _ => None,
                    })
                    .collect()
            })
            .unwrap_or_default();
        sources.sort_by(|a, b| a.key.cmp(&b.key));
        let kills = sources.iter().filter(|x| matches!(SourceKey::parse(&x.key), Some(SourceKey::Creature(_)))).map(|x| x.count).sum();
        let level = int(s, "l").filter(|l| (1..=100).contains(l));
        out.farm_sessions.push(FarmSession {
            character_id: character_id.to_string(),
            started_at,
            ended_at,
            map_id,
            active_secs,
            kills,
            coins: int(s, "c").filter(|c| (0..1_000_000_000_000).contains(c)).unwrap_or(0),
            xp: int(s, "x").filter(|x| (0..100_000_000).contains(x)).unwrap_or(0),
            repairs: int(s, "r").filter(|r| (1..1_000_000_000).contains(r)),
            sources,
            level: level.map(|l| l as u32),
            // Kept with the level since the same version: without it nobody
            // noted whether there was a group.
            group: level.map(|_| int(s, "g") == Some(1)),
        });
    }
    if let Some(totals) = farm.get("t").and_then(LuaValue::as_table) {
        for (k, v) in totals.entries.iter().take(300) {
            let (crate::lua::LuaKey::Str(key), Some(text)) = (k, v.as_str()) else { continue };
            if SourceKey::parse(key).is_none() {
                continue;
            }
            let f: Vec<&str> = text.split(';').collect();
            let field = |i: usize| f.get(i).and_then(|x| x.parse::<i64>().ok()).filter(|x| *x >= 0);
            let (Some(count), Some(active_secs), Some(sessions)) = (field(0).filter(|n| *n <= 100_000_000), field(1), field(2).and_then(|n| u32::try_from(n).ok())) else { continue };
            out.farm_totals.push(FarmTotal {
                character_id: character_id.to_string(),
                key: key.clone(),
                count: count as u64,
                active_secs,
                sessions,
                coins: field(3).unwrap_or(0),
                seen_at: field(4).unwrap_or(0),
                items: f.get(5).map(|i| farm_items(i)).unwrap_or_default(),
            });
        }
    }
}

/// Units of one item a raid night may have used: more is no raid night.
const MAX_NIGHT_UNITS: i64 = 1_000;
/// The longest a raid night may last (the addon starts a new one after six
/// hours outside any raid).
const MAX_NIGHT_SECS: i64 = 2 * 86_400;

/// `raid = { { at, e, r = { [instance] = name }, u = { [item] = units } }, … }`:
/// a character's raid nights, oldest first. A night that used nothing is
/// left out (the one in progress before its first use, a raid only passed
/// through), as is an odd entry; the last [`RAID_NIGHTS`] are kept.
fn raid_record(character_id: &str, list: &LuaTable, out: &mut AddonExport) {
    use crate::lua::LuaKey;
    let mut nights: Vec<RaidNight> = list
        .entries
        .values()
        .filter_map(LuaValue::as_table)
        .take(4 * RAID_NIGHTS)
        .filter_map(|t| {
            let started_at = int(t, "at").filter(|a| *a > 0)?;
            let ended_at = int(t, "e").filter(|e| *e >= started_at && *e - started_at <= MAX_NIGHT_SECS).unwrap_or(started_at);
            let mut used: Vec<(u32, u64)> = t
                .get("u")
                .and_then(LuaValue::as_table)
                .map(|u| {
                    u.entries
                        .iter()
                        .take(200)
                        .filter_map(|(k, v)| match k {
                            LuaKey::Int(item) => Some((u32::try_from(*item).ok().filter(|i| *i > 0)?, v.as_i64().filter(|n| (1..=MAX_NIGHT_UNITS).contains(n))? as u64)),
                            _ => None,
                        })
                        .collect()
                })
                .unwrap_or_default();
            if used.is_empty() {
                return None;
            }
            used.sort_unstable();
            let raids: Vec<(u32, String)> = t
                .get("r")
                .and_then(LuaValue::as_table)
                .map(|r| {
                    r.entries
                        .iter()
                        .take(8)
                        .filter_map(|(k, v)| match (k, v.as_str()) {
                            (LuaKey::Int(id), Some(name)) => Some((u32::try_from(*id).ok()?, clean(name).chars().take(60).collect::<String>())),
                            _ => None,
                        })
                        .collect()
                })
                .unwrap_or_default();
            Some(RaidNight { character_id: character_id.to_string(), started_at, ended_at, raids, used })
        })
        .collect();
    nights.sort_by_key(|n| n.started_at);
    nights.dedup_by_key(|n| n.started_at);
    let excess = nights.len().saturating_sub(RAID_NIGHTS);
    nights.drain(..excess);
    out.raid_nights.extend(nights);
}

/// The longest service id kept (the addon writes `<at>-<spell>` and a
/// short suffix).
const MAX_SERVICE_ID: usize = 40;

/// A service id as the addon writes it: printable, short.
fn service_id(e: &LuaTable) -> Option<String> {
    let id = string(e, "id")?;
    (id.chars().count() <= MAX_SERVICE_ID && id.chars().all(|c| c.is_ascii_graphic())).then_some(id)
}

/// `servicesRemoved = { [id] = time, … }`: the services the player took off
/// the log (kept 30 days by the addon).
fn services_removed(character_id: &str, t: &LuaTable) -> Vec<capital_core::services::ServiceRemoval> {
    t.entries
        .iter()
        .filter_map(|(k, v)| match k {
            crate::lua::LuaKey::Str(id) if !id.is_empty() && id.chars().count() <= MAX_SERVICE_ID && id.chars().all(|c| c.is_ascii_graphic()) => {
                Some(capital_core::services::ServiceRemoval { character_id: character_id.to_string(), id: id.clone(), at: v.as_i64().filter(|a| *a > 0)? })
            }
            _ => None,
        })
        .take(500)
        .collect()
}

/// `services = { { id, at, s, e, m, r = { [item] = units }, ti = { [item] =
/// units }, tv, mats, v, c, t, u, fix, presumed }, … }`: a character's
/// enchanting services (no other player's name). An entry without its time
/// is left out; any other odd field is skipped. An entry saved before ids
/// gets the one the addon gives it at login: `<at>-<spell or 0>`, with
/// `-2`, `-3` when taken, in the log's order (an id in the log or taken off
/// it is taken). An entry the addon only presumes (`presumed = true`: both
/// accepted a trade that moved no money, and the game did not say it
/// completed) is left out until the player confirms it in game: the save
/// after says it without the flag, `u` the time, and the app adds it then.
fn service_record(character_id: &str, list: &LuaTable, removed: &[capital_core::services::ServiceRemoval], out: &mut AddonExport) {
    use capital_core::services::{derived_id, ServiceRecord, KEEP_SERVICES, MATS};
    let money = |v: i64| (-1_000_000_000_000..1_000_000_000_000).contains(&v);
    let entries: Vec<&LuaTable> = list.entries.values().filter_map(LuaValue::as_table).collect();
    let mut used: std::collections::HashSet<String> = entries.iter().filter_map(|e| service_id(e)).collect();
    used.extend(removed.iter().map(|r| r.id.clone()));
    // The last suffix given to each time and spell: the next one starts
    // from there, not from the first again.
    let mut last: std::collections::HashMap<String, usize> = std::collections::HashMap::new();
    let mut kept = Vec::new();
    for e in entries {
        let Some(at) = int(e, "at").filter(|a| *a > 0) else { continue };
        let spell_id = int(e, "s").and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0);
        let id = service_id(e).unwrap_or_else(|| {
            let base = derived_id(at, spell_id);
            let mut id = base.clone();
            let k = last.entry(base.clone()).or_insert(1);
            while used.contains(&id) {
                *k += 1;
                id = format!("{base}-{k}");
            }
            used.insert(id.clone());
            id
        });
        // (After its id: one presumed still takes its place in the order.)
        if e.get("presumed").and_then(LuaValue::as_bool) == Some(true) {
            continue;
        }
        kept.push(ServiceRecord {
            character_id: character_id.to_string(),
            id,
            at,
            spell_id,
            enchant: string(e, "e").map(|n| n.chars().take(120).collect()),
            money: int(e, "m").filter(|m| *m >= 0 && money(*m)).unwrap_or(0),
            received: e.get("r").and_then(LuaValue::as_table).map(|r| result_units(r, 16)).unwrap_or_default(),
            mats: string(e, "mats").filter(|m| MATS.contains(&m.as_str())).unwrap_or_default(),
            own_value: int(e, "v").filter(|v| *v >= 0 && money(*v)),
            own_cost: int(e, "c").filter(|c| *c >= 0 && money(*c)),
            tip: int(e, "t").filter(|t| money(*t)),
            tip_items: e.get("ti").and_then(LuaValue::as_table).map(|r| result_units(r, 16)).unwrap_or_default(),
            items_value: int(e, "tv").filter(|v| *v >= 0 && money(*v)),
            updated: int(e, "u").filter(|u| *u >= at),
            fixed: e.get("fix").and_then(LuaValue::as_bool) == Some(true),
        });
    }
    // The newest first, should a save hold more than the addon keeps.
    out.services.extend(kept.into_iter().rev().take(KEEP_SERVICES * 2));
}

/// `demand = { v = 1, h = { [hourStart] = bucket }, w = { [weekStart] = bucket } }`,
/// `bucket = { l = seconds listened, g = generic asks, u = unread lines,
/// k = { [spell] = asks }, x = { [key] = asks }, p = replies prepared,
/// s = replies sent, o = trades opened, c = services completed }` (the last
/// four may be missing: none): a character's listening
/// for enchanting requests. A start that is not one of its span's, an odd
/// count or an unknown key is skipped.
fn demand_record(character_id: &str, demand: &LuaTable, out: &mut AddonExport) {
    use capital_core::services::{DemandBucket, DemandKey, HOUR, WEEK};
    let count = |v: &LuaValue| v.as_i64().filter(|n| (1..=1_000_000).contains(n)).map(|n| n as u64);
    for (field, weekly, span, max) in [("h", false, HOUR, 31 * 24), ("w", true, WEEK, 60)] {
        let Some(buckets) = demand.get(field).and_then(LuaValue::as_table) else { continue };
        let mut kept = Vec::new();
        for (key, value) in buckets.entries.iter().take(5_000) {
            let (crate::lua::LuaKey::Int(start), Some(b)) = (key, value.as_table()) else { continue };
            if *start <= 0 || start % span != 0 {
                continue;
            }
            let mut known: Vec<(u32, u64)> = b
                .get("k")
                .and_then(LuaValue::as_table)
                .map(|k| {
                    k.entries
                        .iter()
                        .filter_map(|(id, n)| match id {
                            crate::lua::LuaKey::Int(id) => Some((u32::try_from(*id).ok().filter(|i| *i > 0)?, count(n)?)),
                            _ => None,
                        })
                        .take(200)
                        .collect()
                })
                .unwrap_or_default();
            known.sort_unstable();
            let mut unknown: Vec<(String, u64)> = b
                .get("x")
                .and_then(LuaValue::as_table)
                .map(|x| {
                    x.entries
                        .iter()
                        .filter_map(|(k, n)| match k {
                            crate::lua::LuaKey::Str(k) => Some((DemandKey::parse(k)?.as_key(), count(n)?)),
                            _ => None,
                        })
                        .take(200)
                        .collect()
                })
                .unwrap_or_default();
            unknown.sort();
            let tally = |k: &str| int(b, k).filter(|n| (0..=1_000_000).contains(n)).unwrap_or(0) as u64;
            kept.push(DemandBucket {
                character_id: character_id.to_string(),
                weekly,
                start: *start,
                listen_secs: int(b, "l").unwrap_or(0).clamp(0, span),
                generic: tally("g"),
                unread: tally("u"),
                known,
                unknown,
                prepared: tally("p"),
                sent: tally("s"),
                opened: tally("o"),
                completed: tally("c"),
            });
        }
        // The newest first when a save holds more than the addon keeps.
        kept.sort_by_key(|b| std::cmp::Reverse(b.start));
        kept.truncate(max as usize);
        out.demand.extend(kept);
    }
}

/// The strings of a list (`{ "a:b:c", … }`), at most `max`, each at most
/// 200 characters.
/// `learn = { o = { "kind:key:at:end:exp:got:mins:emins:adv", … } }`: a
/// character's cases, oldest first; an odd line is left out, the newest
/// [`capital_core::learn::KEEP_PER_CHARACTER`] kept.
fn learn_record(character_id: &str, learn: &LuaTable, out: &mut AddonExport) {
    use capital_core::learn::{OwnCase, KEEP_PER_CHARACTER};
    let mut cases: Vec<OwnCase> = strings(learn, "o", 4 * KEEP_PER_CHARACTER).filter_map(|text| OwnCase::decode(character_id, text)).collect();
    if cases.len() > KEEP_PER_CHARACTER {
        cases.drain(..cases.len() - KEEP_PER_CHARACTER);
    }
    out.outcomes.extend(cases);
}

pub(crate) fn strings<'a>(t: &'a LuaTable, key: &str, max: usize) -> impl Iterator<Item = &'a str> + 'a {
    t.get(key).and_then(LuaValue::as_table).into_iter().flat_map(|l| l.entries.values()).filter_map(LuaValue::as_str).filter(|s| s.len() <= 200).take(max)
}

/// Colon-separated fields; an empty one is unknown.
pub(crate) fn fields(text: &str) -> Vec<Option<i64>> {
    text.split(':').map(|f| f.parse::<i64>().ok()).collect()
}

/// `id:item:qty:price:at:hours:deposit:ahead:lowest:advice:house`.
fn own_post(character_id: &str, text: &str, market: &dyn Fn(bool) -> String) -> Option<OwnPost> {
    let f = fields(text);
    let get = |i: usize| f.get(i).copied().flatten();
    let item = get(1).and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0)?;
    let quantity = get(2).filter(|v| (1..=1_000_000).contains(v))? as u64;
    let unit_price = get(3).filter(|v| *v > 0 && *v < 1_000_000_000_000)?;
    let at = get(4).filter(|v| *v > 0)?;
    let hours = match get(5)? {
        h @ (2 | 8 | 24) => h as u32,
        // The game's own numbering: 1, 2, 3.
        1 => 2,
        3 => 24,
        _ => return None,
    };
    let house = text.rsplit(':').next().unwrap_or("");
    Some(OwnPost {
        character_id: character_id.to_string(),
        market: market(house == "n"),
        auction_id: get(0).filter(|v| *v > 0),
        item_id: item,
        quantity,
        unit_price,
        at,
        hours,
        deposit: get(6).unwrap_or(0).max(0),
        ahead: get(7).filter(|v| *v >= 0).map(|v| v as u64),
        lowest: get(8).filter(|v| *v > 0),
        advice: get(9).filter(|v| *v > 0),
    })
}

/// The character's sales whose gold waits at the mailbox, by the addon's own
/// rule (Auctions.lua `A.Untaken`, `A.Waiting`): the sale letters there when
/// it was last read (`mailSales`), then each sale the game told of whose
/// letter was not read, nor could have been.
fn waiting_sales(t: &LuaTable, posts: &[OwnPost], ends: &[AuctionEnd]) -> Vec<WaitingSales> {
    /// Seconds within which the letter of an auction comes.
    const LETTER: Timestamp = 3_600;
    let read = t.get("seen").and_then(LuaValue::as_table).and_then(|s| int(s, "mail")).unwrap_or(0);
    let mut out = Vec::new();
    if let Some(m) = t.get("mailSales").and_then(LuaValue::as_table) {
        let (sales, gold) = (int(m, "n").unwrap_or(0).clamp(0, 100_000) as u64, int(m, "gold").unwrap_or(0).max(0));
        if sales > 0 {
            out.push(WaitingSales { at: read, sales, gold, up_to: gold });
        }
    }
    // A letter takes its units off what was told; one that names no auction,
    // the oldest of its item.
    let mut told: Vec<AuctionEnd> = Vec::new();
    for e in ends.iter().filter(|e| e.outcome == capital_core::record::Outcome::Sold) {
        let known = told.iter().position(|x| x.auction_id == e.auction_id && (e.auction_id.is_some() || x.item_id == e.item_id));
        match known {
            Some(k) if e.source == "mail" => {
                if e.quantity > 0 && told[k].quantity > e.quantity {
                    told[k].quantity -= e.quantity;
                } else {
                    told.remove(k);
                }
            }
            Some(k) if e.auction_id.is_some() => {
                if e.quantity > 0 {
                    told[k].quantity = e.quantity;
                }
            }
            _ if e.source == "mail" => {}
            _ => told.push(e.clone()),
        }
    }
    for e in told.iter().filter(|e| e.at + LETTER > read) {
        // Its price and units: the post's (several posted at once have no
        // id), else the list of the player's auctions.
        let post = posts
            .iter()
            .find(|p| p.auction_id.is_some() && p.auction_id == e.auction_id)
            .or_else(|| posts.iter().rev().find(|p| p.auction_id.is_none() && p.item_id == e.item_id && p.at <= e.at + 60))
            .map(|p| (p.unit_price, p.quantity, p.market.ends_with("/neutral")))
            .or_else(|| {
                list(t, "auctions")
                    .find(|a| e.auction_id.is_some() && int(a, "a") == e.auction_id && int(a, "i") == Some(i64::from(e.item_id)))
                    .and_then(|a| Some((int(a, "p").filter(|p| *p > 0)?, int(a, "n").unwrap_or(1).max(1) as u64, string(a, "h").as_deref() == Some("neutral"))))
            });
        let net = |units: u64| {
            let (price, _, neutral) = post.unwrap_or_default();
            let house = if neutral { House::Neutral } else { House::Alliance };
            FeeSchedule::for_house(house).net_of_cut(price.saturating_mul(units as i64))
        };
        let units = |unsaid: u64| if e.quantity > 0 { e.quantity } else { unsaid };
        out.push(WaitingSales { at: e.at, sales: 1, gold: net(units(1)), up_to: net(units(post.map_or(1, |p| p.1))) });
    }
    out
}

/// `id:item:qty:outcome:at:source` (outcome `s`, `e` or `c`; source `l`,
/// `m`, `y` or `x`).
fn auction_end(character_id: &str, text: &str) -> Option<AuctionEnd> {
    let parts: Vec<&str> = text.split(':').collect();
    if parts.len() < 6 {
        return None;
    }
    let num = |i: usize| parts[i].parse::<i64>().ok();
    Some(AuctionEnd {
        character_id: character_id.to_string(),
        auction_id: num(0).filter(|v| *v > 0),
        item_id: num(1).and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0)?,
        quantity: num(2).filter(|v| (0..=1_000_000).contains(v))? as u64,
        outcome: capital_core::record::Outcome::parse(parts[3])?,
        at: num(4).filter(|v| *v > 0)?,
        source: match parts[5] {
            "l" => "list",
            "m" => "mail",
            "y" => "system",
            "x" => "cancel",
            _ => return None,
        }
        .to_string(),
    })
}

/// `seconds:auction:mail:craft:posts:buys:crafts:cancels:hours` of a day.
/// `goal = { t, d, chip, at, cp = { "at:minutes×10:gold:planned:planned
/// minutes", … } }` (Goal.lua; `planned` `-` when the plan had no figure).
fn goal_record(character_id: &str, t: &LuaTable) -> AddonGoal {
    let checkpoints = strings(t, "cp", capital_core::ladder::KEEP_CHECKPOINTS)
        .filter_map(|s| {
            let f = fields(s);
            let get = |i: usize| f.get(i).copied().flatten();
            let at = get(0).filter(|v| *v > 0)?;
            let tenths = get(1).filter(|v| (0..=14_400).contains(v))?;
            let gold = get(2).filter(|v| v.abs() < 1_000_000_000_000)?;
            let planned = get(3).filter(|v| (0..1_000_000_000_000).contains(v));
            let planned_minutes = get(4).filter(|v| (0..=1_440).contains(v)).unwrap_or(0);
            Some(capital_core::ladder::Checkpoint { at, minutes: tenths as f64 / 10.0, gold, planned, planned_minutes: planned_minutes as f64 })
        })
        .collect();
    AddonGoal {
        character_id: character_id.to_string(),
        target: int(t, "t").filter(|v| *v > 0 && *v < 1_000_000_000_000),
        days: int(t, "d").and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0 && *v <= 366),
        chip: string(t, "chip").filter(|c| c.len() <= 10),
        set_at: int(t, "at").filter(|v| *v > 0),
        checkpoints,
        cleared_at: None,
        item_id: int(t, "i").and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0),
        first_target: int(t, "t0").filter(|v| *v > 0 && *v < 1_000_000_000_000),
        reached_at: int(t, "done").filter(|v| *v > 0),
        past: Vec::new(),
    }
}

/// The goals that ended: `goals = { "set:ended:how:target:gold:days:chance
/// in hundredths:likely day:minutes:item", … }` (Want.lua; `-`: not known;
/// how: `r` reached, `m` its deadline passed, `c` dropped before).
fn past_goals(t: &LuaTable) -> Vec<capital_core::ladder::PastGoal> {
    use capital_core::ladder::{GoalEnd, PastGoal, KEEP_PAST};
    strings(t, "goals", KEEP_PAST)
        .filter_map(|s| {
            let f = fields(s);
            let get = |i: usize| f.get(i).copied().flatten();
            let how = match s.split(':').nth(2)? {
                "r" => GoalEnd::Reached,
                "m" => GoalEnd::Missed,
                "c" => GoalEnd::Dropped,
                _ => return None,
            };
            let copper = |i: usize| get(i).filter(|v| (0..1_000_000_000_000).contains(v));
            Some(PastGoal {
                set_at: get(0).filter(|v| *v > 0)?,
                ended_at: get(1).filter(|v| *v > 0)?,
                how,
                target: copper(3).filter(|v| *v > 0)?,
                gold: copper(4),
                days: get(5).and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0 && *v <= 366)?,
                p: get(6).filter(|v| (0..=100).contains(v)).map(|v| v as f64 / 100.0),
                likely_day: get(7).and_then(|v| u32::try_from(v).ok()).filter(|v| *v <= 366),
                minutes: get(8).filter(|v| (0..=600_000).contains(v)).map(|v| v as f64),
                item_id: get(9).and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0),
            })
        })
        .collect()
}

fn play_day(character_id: &str, day: i64, text: &str) -> Option<capital_core::record::PlayDay> {
    let f = fields(text);
    let get = |i: usize| f.get(i).copied().flatten().filter(|v| (0..=u32::MAX as i64).contains(v)).unwrap_or(0) as u32;
    if !(10_000..=100_000).contains(&day) || f.len() < 9 {
        return None;
    }
    Some(capital_core::record::PlayDay {
        character_id: character_id.to_string(),
        day,
        seconds: get(0).min(86_400),
        auction: get(1).min(86_400),
        mail: get(2).min(86_400),
        craft: get(3).min(86_400),
        posts: get(4),
        buys: get(5),
        crafts: get(6),
        cancels: get(7),
        hours: get(8) & 0x00ff_ffff,
    })
}

/// A zone's map art; `None` when the numbers make no sense.
fn map_art(id: i64, t: &LuaTable) -> Option<capital_core::routes::MapArt> {
    let side = |k: &str| int(t, k).and_then(|v| u32::try_from(v).ok()).filter(|v| (1..=4_096).contains(v));
    let files = |t: &LuaTable| -> Option<Vec<u32>> {
        let list = t.get("f")?.as_table()?;
        let out: Vec<u32> = list.entries.values().take(64).filter_map(|v| v.as_i64()).filter_map(|v| u32::try_from(v).ok()).filter(|v| *v > 0).collect();
        (!out.is_empty()).then_some(out)
    };
    let mut overlays = Vec::new();
    if let Some(o) = t.get("o").and_then(LuaValue::as_table) {
        for v in o.entries.values().take(150).filter_map(LuaValue::as_table) {
            let dim = |k: &str| int(v, k).and_then(|x| u32::try_from(x).ok()).filter(|x| (1..=4_096).contains(x));
            let at = |k: &str| int(v, k).and_then(|x| i32::try_from(x).ok()).filter(|x| (-4_096..=4_096).contains(x));
            if let (Some(width), Some(height), Some(x), Some(y), Some(files)) = (dim("w"), dim("h"), at("x"), at("y"), files(v)) {
                overlays.push(capital_core::routes::MapOverlay { width, height, x, y, files });
            }
        }
    }
    // Named places on the map: { name, x, y [, faction] }, in percent.
    let labels = |key: &str, max: usize| -> Vec<capital_core::routes::MapLabel> {
        let Some(list) = t.get(key).and_then(LuaValue::as_table) else { return Vec::new() };
        list.entries
            .values()
            .take(max)
            .filter_map(LuaValue::as_table)
            .filter_map(|l| {
                let name = match l.get_index(1)? {
                    LuaValue::String(s) => clean(s).chars().take(60).collect::<String>(),
                    _ => return None,
                };
                let x = l.get_index(2)?.as_f64().filter(|v| (0.0..=100.0).contains(v))?;
                let y = l.get_index(3)?.as_f64().filter(|v| (0.0..=100.0).contains(v))?;
                let faction = l.get_index(4).and_then(LuaValue::as_i64).and_then(|v| u8::try_from(v).ok());
                (!name.is_empty()).then_some(capital_core::routes::MapLabel { name, x, y, faction })
            })
            .collect()
    };
    let levels = t.get("lv").and_then(LuaValue::as_table).and_then(|l| {
        let lo = u32::try_from(l.get_index(1)?.as_i64()?).ok()?;
        let hi = u32::try_from(l.get_index(2)?.as_i64()?).ok()?;
        (lo >= 1 && lo <= hi && hi <= 1_000).then_some((lo, hi))
    });
    Some(capital_core::routes::MapArt {
        map_id: u32::try_from(id).ok().filter(|v| *v > 0)?,
        name: string(t, "n").map(|n| n.chars().take(60).collect()).unwrap_or_default(),
        width: side("w")?,
        height: side("h")?,
        tile_width: side("tw")?,
        tile_height: side("th")?,
        files: files(t)?,
        overlays,
        parent: int(t, "p").and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0),
        kind: int(t, "ty").and_then(|v| u8::try_from(v).ok()).filter(|v| (1..=6).contains(v)),
        levels,
        flights: labels("fp", 40),
        entrances: labels("de", 20),
    })
}

/// A place noted in game: a known kind, on a map, inside it.
fn noted_place(key: &str, t: &LuaTable) -> Option<capital_core::routes::NotedPlace> {
    const KINDS: [&str; 5] = ["trainer", "merchant", "auction", "bank", "mail"];
    let key: String = key.chars().take(48).collect();
    if !key.chars().all(|c| c.is_ascii_alphanumeric() || c == ':' || c == '-') {
        return None;
    }
    let kind = string(t, "k").filter(|k| KINDS.contains(&k.as_str()))?;
    let coord = |k: &str| t.get(k).and_then(LuaValue::as_f64).filter(|v| (0.0..=100.0).contains(v));
    let short = |k: &str| string(t, k).map(|s| s.chars().take(60).collect::<String>());
    Some(capital_core::routes::NotedPlace {
        key,
        kind,
        name: short("n").unwrap_or_default(),
        npc_id: int(t, "id").and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0),
        map_id: int(t, "map").and_then(|v| u32::try_from(v).ok()).filter(|v| *v > 0)?,
        x: coord("x")?,
        y: coord("y")?,
        zone: short("z").unwrap_or_default(),
        faction: short("f").map(|f| f.to_ascii_lowercase()).filter(|f| f == "alliance" || f == "horde"),
        house: short("h").filter(|h| h == "neutral" || h == "faction"),
        at: int(t, "at").unwrap_or(0).max(0),
    })
}

/// Longest text kept from the file. Any other addon can write into the
/// table this file is saved from: a name of megabytes, copied into every
/// row it belongs to, would exhaust memory.
const MAX_TEXT: usize = 256;

/// A text field: control characters (terminal escapes, newlines) dropped,
/// at most [`MAX_TEXT`] characters.
pub(crate) fn string(t: &LuaTable, key: &str) -> Option<String> {
    match t.get(key)? {
        LuaValue::String(s) => Some(clean(s)).filter(|s| !s.is_empty()),
        LuaValue::Number(n) => Some(n.to_string()),
        _ => None,
    }
}

fn clean(s: &str) -> String {
    s.chars().filter(|c| !c.is_control()).take(MAX_TEXT).collect()
}

/// A character's id as the game writes it (`Player-1234-0ABCDEF0`).
fn valid_guid(id: &str) -> bool {
    !id.is_empty() && id.len() <= 64 && id.chars().all(|c| c.is_ascii_alphanumeric() || c == '-')
}

pub(crate) fn int(t: &LuaTable, key: &str) -> Option<i64> {
    t.get(key)?.as_i64()
}

fn num(t: &LuaTable, key: &str) -> Option<f64> {
    t.get(key)?.as_f64().filter(|v| v.is_finite())
}

/// Most entries read from one list (a character's invoices and holdings, the
/// points marked, the recipes read…).
const MAX_LIST: usize = 5_000;

pub(crate) fn list<'a>(t: &'a LuaTable, key: &str) -> impl Iterator<Item = &'a LuaTable> + 'a {
    t.get(key)
        .and_then(LuaValue::as_table)
        .into_iter()
        .flat_map(|l| l.entries.values())
        .filter_map(LuaValue::as_table)
        .take(MAX_LIST)
}

/// The most copper an amount of the vendor flipping record may be.
const MAX_COPPER: i64 = 1_000_000_000_000;

/// A variant's key as the addon writes it (`b:1,2`, `s:5`), or "".
fn valid_variant(k: &str) -> bool {
    k.is_empty() || (k.len() <= 64 && (k.starts_with("b:") || k.starts_with("s:")) && k[2..].bytes().all(|b| b.is_ascii_digit() || b == b',' || b == b'-'))
}

fn valid_market(m: &str) -> bool {
    m.split('/').count() == 3 && m.len() <= 64 && m.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'/' || b == b'-')
}

/// `flips.last`: { at, m, b, gold, reserve, pct, slots, l = { { i, k, n, b }, … },
/// p = { ["i|k"] = price }, s = { ["i|k"] = state }, st = { [i] = stack },
/// cm = { [i] = 1 | 0 }, diag = { … } }.
fn parse_flip_snapshot(t: &LuaTable) -> Option<FlipSnapshot> {
    let at = int(t, "at").filter(|a| *a > 0)?;
    let market = string(t, "m").filter(|m| valid_market(m))?;
    let mut s = FlipSnapshot {
        at,
        market,
        build: int(t, "b").filter(|b| *b > 0),
        gold: int(t, "gold").unwrap_or(0).clamp(0, MAX_COPPER),
        reserve: int(t, "reserve").unwrap_or(0).clamp(0, MAX_COPPER),
        reserve_pct: int(t, "pct").and_then(|p| u32::try_from(p).ok()).filter(|p| *p <= 100).unwrap_or(0),
        slots: int(t, "slots").filter(|s| (0..=1_000).contains(s)).map(|s| s as u64),
        ..FlipSnapshot::default()
    };
    for l in list(t, "l").take(2_000) {
        let at_i = |i: i64| l.get_index(i).and_then(LuaValue::as_i64);
        let variant = l.get_index(2).and_then(LuaValue::as_str).unwrap_or("").to_string();
        let (Some(item), Some(units), Some(buyout)) = (at_i(1).and_then(|i| u32::try_from(i).ok()).filter(|i| *i > 0), at_i(3).filter(|n| (1..=1_000_000).contains(n)), at_i(4).filter(|b| *b > 0 && *b < MAX_COPPER)) else { continue };
        if !valid_variant(&variant) {
            continue;
        }
        s.listings.push(capital_core::vendor_flip::Listing { item_id: item, variant, units: units as u64, buyout });
    }
    let key_ok = |k: &str| k.split_once('|').is_some_and(|(i, v)| i.parse::<u32>().is_ok_and(|i| i > 0) && valid_variant(v));
    if let Some(p) = t.get("p").and_then(LuaValue::as_table) {
        for (key, value) in p.entries.iter().take(4_000) {
            let (crate::lua::LuaKey::Str(key), Some(price)) = (key, value.as_i64()) else { continue };
            if key_ok(key) && price > 0 && price < MAX_COPPER {
                s.prices.insert(key.clone(), price);
            }
        }
    }
    if let Some(st) = t.get("s").and_then(LuaValue::as_table) {
        for (key, value) in st.entries.iter().take(4_000) {
            let (crate::lua::LuaKey::Str(key), Some(state)) = (key, value.as_str()) else { continue };
            if key_ok(key) && matches!(state, "live" | "cache" | "checked" | "unknown") {
                s.states.insert(key.clone(), state.to_string());
            }
        }
    }
    let by_item = |name: &str, max: i64| -> BTreeMap<u32, i64> {
        let mut out = BTreeMap::new();
        if let Some(m) = t.get(name).and_then(LuaValue::as_table) {
            for (key, value) in m.entries.iter().take(4_000) {
                let (crate::lua::LuaKey::Int(id), Some(v)) = (key, value.as_i64()) else { continue };
                if let Some(id) = u32::try_from(*id).ok().filter(|i| *i > 0) {
                    if (0..=max).contains(&v) {
                        out.insert(id, v);
                    }
                }
            }
        }
        out
    };
    s.stacks = by_item("st", 10_000).into_iter().filter(|(_, v)| *v > 0).map(|(k, v)| (k, v as u64)).collect();
    s.commodities = by_item("cm", 1).into_iter().map(|(k, v)| (k, v == 1)).collect();
    if let Some(d) = t.get("diag").and_then(LuaValue::as_table) {
        let n = |k: &str| int(d, k).unwrap_or(0).clamp(0, 100_000_000);
        s.diag = FlipDiag {
            listings: n("listings"),
            items: n("items"),
            priced: n("priced"),
            unsellable: n("unsellable"),
            missing: n("missing"),
            pending: n("pending"),
            errors: n("errors"),
            changed: n("changed"),
            found: n("found"),
            withdrawn: n("withdrawn"),
            seconds: n("seconds"),
        };
    }
    Some(s)
}

/// One line of `flips.log`: { at, g, e, i, k, n, c, p, r, d, m, why }.
fn parse_flip_event(e: &LuaTable) -> Option<capital_core::vendor_flip::FlipEvent> {
    use capital_core::vendor_flip::{EventKind, FlipEvent};
    let at = int(e, "at").filter(|a| *a > 0)?;
    let kind = EventKind::from_code(&string(e, "e")?)?;
    let item_id = int(e, "i").and_then(|i| u32::try_from(i).ok()).filter(|i| *i > 0)?;
    let variant = string(e, "k").unwrap_or_default();
    if !valid_variant(&variant) {
        return None;
    }
    let money = |k: &str| int(e, k).map(|v| v.clamp(-MAX_COPPER, MAX_COPPER));
    Some(FlipEvent {
        at,
        character_id: string(e, "g").filter(|g| valid_guid(g)),
        kind,
        item_id,
        variant,
        units: int(e, "n").filter(|n| (0..=1_000_000).contains(n)).unwrap_or(0) as u64,
        cost: money("c").unwrap_or(0).max(0),
        profit: money("p").unwrap_or(0),
        revenue: money("r").map(|r| r.max(0)),
        found_at: int(e, "d").filter(|d| *d > 0 && *d <= at),
        market: string(e, "m").filter(|m| valid_market(m)),
        why: string(e, "why").filter(|w| matches!(w.as_str(), "gone" | "changed" | "none")),
    })
}

/// The versions of one item in a scan, at most 200.
fn parse_versions(t: &crate::lua::LuaTable) -> Vec<ScannedVariant> {
    let mut out = Vec::new();
    for (key, value) in t.entries.iter().take(200) {
        let (crate::lua::LuaKey::Str(variant), Some(text)) = (key, value.as_str()) else { continue };
        let ids = variant.strip_prefix("s:").or_else(|| variant.strip_prefix("b:")).unwrap_or("");
        if ids.is_empty() || variant.len() > 64 || !ids.bytes().all(|b| b.is_ascii_digit() || b == b',' || b == b'-') || text.len() > 400 {
            continue;
        }
        let Ok(v) = text.split(' ').map(str::parse::<i64>).collect::<Result<Vec<i64>, _>>() else { continue };
        if v.len() < 4 || v[..4].iter().any(|x| *x <= 0 || *x >= 1_000_000_000_000) {
            continue;
        }
        out.push(ScannedVariant {
            variant: variant.clone(),
            min_unit: v[0],
            quantity: v[1] as u64,
            auctions: u32::try_from(v[2]).unwrap_or(1),
            market_value: v[3],
            levels: v[4..].chunks_exact(2).filter(|l| l[0] > 0 && l[1] > 0).map(|l| (l[0], l[1] as u64)).collect(),
        });
    }
    out.sort_by(|a, b| a.variant.cmp(&b.variant));
    out
}

/// One full auction house scan made in game:
/// `{ at, market, listings, items = { [id] = { min, qty, auctions, mv, { p1, q1, p2, q2, … } } } }`.
/// A newer addon also notes who sells each item (`names`, and a sixth
/// field per item, "sellers top share level…"): the app reads the prices
/// and leaves the names alone. It keeps the versions of a piece of gear
/// apart too: `variants = { [id] = { ["s:5"] = "min qty auctions mv p1 q1 …" } }`.
fn parse_scan(t: &crate::lua::LuaTable) -> Option<AuctionScan> {
    let versions = t.get("variants").and_then(LuaValue::as_table);
    let at = t.get("at").and_then(LuaValue::as_i64).unwrap_or(0);
    let market = t.get("market").and_then(LuaValue::as_str).unwrap_or("").to_string();
    let valid_market = market.split('/').count() == 3 && market.len() <= 64 && market.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'/' || b == b'-');
    if at > 0 && valid_market {
        let mut scan = AuctionScan { at, market, listings: t.get("listings").and_then(LuaValue::as_i64).unwrap_or(0).max(0) as u64, items: Vec::new() };
        if let Some(items) = t.get("items").and_then(LuaValue::as_table) {
            for (key, value) in items.entries.iter().take(60_000) {
                let (crate::lua::LuaKey::Int(id), Some(row)) = (key, value.as_table()) else { continue };
                let Some(item_id) = u32::try_from(*id).ok().filter(|i| *i > 0) else { continue };
                let num = |i: i64| row.get_index(i).and_then(LuaValue::as_i64);
                let (Some(min), Some(qty)) = (num(1).filter(|v| *v > 0 && *v < 1_000_000_000_000), num(2).filter(|v| *v > 0)) else { continue };
                let mut levels = Vec::new();
                if let Some(flat) = row.get_index(5).and_then(LuaValue::as_table) {
                    let mut i = 1;
                    while let (Some(p), Some(q)) = (flat.get_index(i).and_then(LuaValue::as_i64), flat.get_index(i + 1).and_then(LuaValue::as_i64)) {
                        if p > 0 && q > 0 {
                            levels.push((p, q as u64));
                        }
                        i += 2;
                        if i > 40 {
                            break;
                        }
                    }
                }
                scan.items.push(ScannedItem {
                    item_id,
                    min_unit: min,
                    quantity: qty as u64,
                    auctions: num(3).and_then(|v| u32::try_from(v).ok()).unwrap_or(1),
                    market_value: num(4).filter(|v| *v > 0).unwrap_or(min),
                    levels,
                    variants: versions.and_then(|v| v.get_index(*id)).and_then(LuaValue::as_table).map(parse_versions).unwrap_or_default(),
                });
            }
        }
        scan.items.sort_by_key(|i| i.item_id);
        return Some(scan);
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The gold waiting at the mailbox, as the addon counts it (Auctions.lua
    /// `A.Waiting`).
    #[test]
    fn sales_not_collected_are_the_letters_there_and_those_told_of_since() {
        let t = 1_796_400_000;
        let waiting = |ends: &str, rest: &str| {
            let text = format!(
                r#"AzerothCapitalDB = {{ schema = 2, characters = {{ ["Player-1-0A"] = {{ guid = "Player-1-0A", name = "Testa", region = "eu", ruleset = "normal", faction = "Alliance",
                    seen = {{ mail = {t} }}, posts = {{ "7:118:20:100:{p}:24:60::::f", "8:118:1:1000:{p}:24:60::::n", "0:119:5:200:{p}:24:60::::f" }}, ends = {{ {ends} }}, {rest} }} }} }}"#,
                p = t - 7_200
            );
            let c = decode_file(&text).unwrap().characters.remove(0);
            let w = c.waiting(t + 7_200);
            (w.sales, w.gold, w.up_to)
        };
        let end = |id: i64, item: u32, n: u32, at: i64, source: char| format!("\"{id}:{item}:{n}:s:{}:{source}\"", t + at);
        assert_eq!(waiting("", ""), (0, 0, 0));
        assert_eq!(waiting("", "mailSales = { n = 3, gold = 1200 }"), (3, 1_200, 1_200));
        // Told since: a stack of unknown units (one is sure), Blackwater's cut.
        assert_eq!(waiting(&[end(7, 118, 0, 60, 'y'), end(8, 118, 1, 70, 'y')].join(","), "mailSales = { n = 1, gold = 500 }"), (3, 500 + 95 + 850, 500 + 1_900 + 850));
        // The letter takes its sale off; one of a stack told twice leaves the rest.
        assert_eq!(waiting(&[end(8, 118, 1, 60, 'y'), end(8, 118, 1, 70, 'm')].join(","), ""), (0, 0, 0));
        assert_eq!(waiting(&[end(7, 118, 0, -600, 'y'), end(7, 118, 4, -500, 'm'), end(7, 118, 0, 60, 'y')].join(","), ""), (1, 95, 1_900));
        // Of several posted at once, one unit each.
        assert_eq!(waiting(&[end(0, 119, 1, 60, 'y'), end(0, 119, 1, 70, 'y'), end(0, 119, 1, 80, 'm')].join(","), ""), (1, 190, 190));
        // A mailbox read over an hour after the sale has shown its letter.
        assert_eq!(waiting(&end(8, 118, 1, -3_700, 'y'), ""), (0, 0, 0));
        // Posted without the addon: its price is in the list; in neither, it
        // counts and its gold does not.
        assert_eq!(waiting(&end(9, 120, 2, 60, 'l'), "auctions = { { i = 120, n = 2, a = 9, p = 300, s = 1 } }"), (1, 570, 570));
        assert_eq!(waiting(&end(9, 120, 2, 60, 'l'), ""), (1, 0, 0));
        // A letter is kept 30 days.
        let old = decode_file(&format!(r#"AzerothCapitalDB = {{ schema = 2, characters = {{ ["Player-1-0A"] = {{ guid = "Player-1-0A", name = "Testa", region = "eu", ruleset = "normal", faction = "Alliance", seen = {{ mail = {t} }}, mailSales = {{ n = 1, gold = 9 }} }} }} }}"#)).unwrap();
        assert_eq!(old.characters[0].waiting(t + 29 * 86_400).gold, 9);
        assert_eq!(old.characters[0].waiting(t + 31 * 86_400).gold, 0);
    }

    /// The same cases as the addon's (`fixtures/parity.lua`'s `waiting`,
    /// addon/tests/test_parity.lua).
    #[test]
    fn the_gold_waiting_at_the_mailbox_is_the_addon_s() {
        let file = crate::lua::parse_file(include_str!("../../../fixtures/parity.lua")).unwrap();
        let parity = file.get("Parity").and_then(LuaValue::as_table).unwrap();
        let market = |neutral: bool| format!("eu/normal/{}", if neutral { "neutral" } else { "alliance" });
        let posts: Vec<OwnPost> = strings(parity, "waiting_posts", 10).filter_map(|p| own_post("C1", p, &market)).collect();
        assert_eq!(posts.len(), 3);
        let mut n = 0;
        for c in list(parity, "waiting") {
            let letters = c.get("letters").and_then(LuaValue::as_table).map_or(String::new(), |l| format!("mailSales = {{ n = {}, gold = {} }}", int(l, "n").unwrap(), int(l, "gold").unwrap()));
            let read = crate::lua::parse_file(&format!("C = {{ seen = {{ mail = 1000000 }}, {letters} }}")).unwrap();
            let ends: Vec<AuctionEnd> = strings(c, "ends", 10).filter_map(|e| auction_end("C1", e)).collect();
            let mut who = decode_file(SAMPLE).unwrap().characters.remove(0);
            who.sold_waiting = waiting_sales(read["C"].as_table().unwrap(), &posts, &ends);
            let w = who.waiting(1_007_200);
            let expect: Vec<i64> = c.get("expect").and_then(LuaValue::as_table).unwrap().entries.values().filter_map(LuaValue::as_i64).collect();
            assert_eq!([w.sales as i64, w.gold, w.up_to], expect[..], "waiting {}", n + 1);
            n += 1;
        }
        assert!(n >= 7);
    }

    const SAMPLE: &str = include_str!("../../../fixtures/AzerothCapital.sample.lua");

    #[test]
    fn decodes_sample_export() {
        let e = decode_file(SAMPLE).unwrap();
        assert_eq!(e.schema, 2);
        assert_eq!(e.client.interface, Some(16001));
        assert_eq!(e.characters.len(), 2);
        let v = e.characters.iter().find(|c| c.name == "Liraen").unwrap();
        assert_eq!(v.region, Region::Eu);
        assert_eq!(v.ruleset, "normal");
        assert_eq!(v.faction, "alliance");
        assert_eq!(v.money, 312_045);
        assert_eq!(v.known_recipes, vec![2330, 2332, 3170, 7836]);
        assert_eq!(v.stock(&[Location::Bags]).get(&2447), Some(&40));
        assert_eq!(
            v.purchases,
            vec![
                capital_core::character::Purchase { at: 1_765_002_500, item_id: 2447, quantity: 10, copper: 1000, vendor: false },
                capital_core::character::Purchase { at: 1_765_002_800, item_id: 3371, quantity: 20, copper: 400, vendor: true },
            ],
            "own purchases only, invalid ones dropped"
        );
        assert!(v.holdings.iter().any(|h| h.location == Location::Bank && h.item_id == 3371));
        assert!(v.holdings.iter().any(|h| h.bound));
        assert!(v.holdings.iter().any(|h| !h.variant.is_empty()));
        let auction = v.holdings.iter().find(|h| h.location == Location::Auctions).unwrap();
        assert_eq!(auction.listed_unit_price, Some(4_500));
        assert_eq!(auction.expires_at, Some(1_765_002_000 + 43_200));
        assert_eq!(auction.listed_house, None);
        assert_eq!(v.currency(3402), Some(37));
        assert_eq!(v.observed_at("bank"), Some(1_765_000_000));
        assert_eq!(e.ledger.len(), 2);
        let sale = e.ledger.iter().find(|l| l.kind == EntryKind::Sale).unwrap();
        assert_eq!(sale.amount, 42_750);
        assert_eq!(sale.fee, 2_250);
        assert_eq!(e.points.len(), 1, "out-of-range point skipped");
        assert!(!e.warnings.is_empty());
        assert_eq!(e.recipes.len(), 2, "schematic without reagents skipped");
        let r = e.recipes.iter().find(|r| r.spell_id == 2330).unwrap();
        assert_eq!(r.product_id, 118);
        assert_eq!(r.profession, "alchemy");
        assert_eq!(r.reagents.len(), 3);
        let t = e.recipes.iter().find(|r| r.spell_id == 7836).unwrap();
        assert_eq!((t.yield_min, t.yield_max), (1, 3));
        let alt = e.characters.iter().find(|c| c.name == "Gorvash").unwrap();
        assert_eq!(alt.ruleset, "rp-pvp");
        assert_eq!(alt.faction, "horde");
    }

    /// A scan that notes who sells each item, as the addon writes it since
    /// it names sellers: the names once (`names`), and per item a sixth
    /// field after the price levels. The prices are read as before; the
    /// names are not the app's to read.
    #[test]
    fn reads_a_profession_the_player_does_not_level() {
        let read = |text: &str| decode_file(text).unwrap().characters.remove(0).professions;
        assert!(read(SAMPLE).iter().all(|p| !p.not_levelled));
        let first = "[\"max\"] = ";
        let at = SAMPLE.find("[\"professions\"] = {").unwrap();
        let (head, tail) = SAMPLE.split_at(at);
        let list = read(&format!("{head}{}", tail.replacen(first, "[\"off\"] = true, [\"max\"] = ", 1)));
        assert_eq!(list.iter().map(|p| p.not_levelled).filter(|off| *off).count(), 1);
    }

    #[test]
    fn reads_a_scan_that_names_its_sellers() {
        let text = r#"AzerothCapitalDB = {
            ["schema"] = 2,
            ["characters"] = {},
            ["scan"] = {
                ["at"] = 1765003876, ["market"] = "eu/normal/alliance", ["listings"] = 9,
                ["names"] = { [1] = "Varek", [2] = "Thalia-Stormrage" },
                ["items"] = {
                    [2447] = { [1] = 20, [2] = 55, [3] = 6, [4] = 21, [5] = { [1] = 18, [2] = 5, [3] = 20, [4] = 30, [5] = 22, [6] = 7 }, [6] = "4 1 64 0 1 1" },
                    [4368] = { 5000, 1, 1, 5000, { 5000, 1 }, "1 2 100 2", },
                    [765] = { 3, 6, 2, 3, { 3, 6 } },
                },
            },
            ["scans"] = {
                ["eu/normal/neutral"] = {
                    at = 1765000000, market = "eu/normal/neutral", listings = 1, names = { "Ama" },
                    items = { [2447] = { 30, 2, 1, 30, { 30, 2 }, "1 1 100 1" } },
                },
            },
        }"#;
        let e = decode_file(text).unwrap();
        assert!(e.warnings.is_empty(), "{:?}", e.warnings);
        let scan = e.scan.expect("the newest scan");
        assert_eq!((scan.market.as_str(), scan.listings, scan.items.len()), ("eu/normal/alliance", 9, 3));
        let peacebloom = scan.items.iter().find(|i| i.item_id == 2447).unwrap();
        assert_eq!((peacebloom.min_unit, peacebloom.quantity, peacebloom.auctions, peacebloom.market_value), (20, 55, 6, 21));
        assert_eq!(peacebloom.levels, vec![(18, 5), (20, 30), (22, 7)]);
        let goggles = scan.items.iter().find(|i| i.item_id == 4368).unwrap();
        assert_eq!(goggles.min_unit, 5000);
        assert_eq!(goggles.levels, vec![(5000, 1)]);
        assert_eq!(scan.items.iter().find(|i| i.item_id == 765).unwrap().levels, vec![(3, 6)], "an item no seller was named for");
        assert_eq!(e.other_scans.len(), 1);
        assert_eq!((e.other_scans[0].market.as_str(), e.other_scans[0].items[0].min_unit), ("eu/normal/neutral", 30));
    }

    /// Output of the addon's own test harness (addon/tests), regenerated in
    /// CI and compared with this golden file: the Lua writer and the Rust
    /// reader must agree on the schema.
    #[test]
    fn decodes_the_addons_performance_report_and_neighbours() {
        let text = r#"AzerothCapitalDB = { schema = 2, characters = {},
            perf = { at = 1765000000, v = "0.14.3", since = 1764990000, mem = 14321.6, peak = 18000, cpu = 1234.5, profiling = true,
                jobs = { { k = "scan", n = 2, sum = 410.25, max = 207.5, last = 202.75, f = 140, fmax = 3.4, w = "day" },
                         { k = "bad key|x", n = 1, sum = 1 }, { k = "tooltip", n = -1, sum = 1 }, { k = "facts", n = 1, sum = -5, w = "bad word|x" } },
                events = { { k = "BAG_UPDATE_DELAYED", n = 120, sum = 48.5, max = 2.1 } } },
            coexist = { at = 1765000000, seen = { "Auctionator", "ElvUI", "Bad Name!" }, adapted = { "full scan left to Auctionator's autoscan" } } }"#;
        let e = decode_file(text).unwrap();
        let p = e.diagnostics.perf.expect("read");
        assert_eq!((p.memory_kb, p.peak_kb, p.cpu_ms, p.profiling), (Some(14322), Some(18000), Some(1234.5), true));
        assert_eq!(p.jobs.len(), 2, "a key that is not a word and a negative count are left out");
        assert_eq!((p.jobs[0].key.as_str(), p.jobs[0].count, p.jobs[0].frames, p.jobs[0].worst_frame_ms), ("scan", 2, Some(140), Some(3.4)));
        assert_eq!((p.jobs[1].key.as_str(), p.jobs[1].total_ms), ("facts", 0.0), "a negative time reads as none");
        assert_eq!((p.jobs[0].worst_piece.as_deref(), p.jobs[1].worst_piece.as_deref()), (Some("day"), None), "the piece of the heaviest frame, when it is a word");
        assert_eq!(p.events[0].key, "BAG_UPDATE_DELAYED");
        assert_eq!(e.diagnostics.coexist, vec!["Auctionator".to_string(), "ElvUI".to_string()]);
        assert_eq!(e.diagnostics.coexist_adapted.len(), 1);
    }

    #[test]
    fn decodes_the_addons_full_check_and_the_steps_before_an_error() {
        let text = r#"AzerothCapitalDB = { schema = 2, characters = {}, addon = "0.30.0",
            errors = { { at = 1765000000, m = "Guard.lua:12: boom", n = 2, v = "0.30.0", t = { "-3.2s page sell", "-0.1s merchant opens" } }, { at = 1765000001, m = "Sets.lua:3: x" } },
            check = { at = 1765000100, v = "0.30.0", b = "400-abc", n = 2, s = 12, look = { "the scan: item 5: cheapest 0", "sell: nil x1" },
                l = { "", "== client", "level 58", 7, "== pages" } } }"#;
        let d = decode_file(text).unwrap().diagnostics;
        assert_eq!(d.errors[0].steps, vec!["-3.2s page sell".to_string(), "-0.1s merchant opens".to_string()]);
        assert!(d.errors[1].steps.is_empty());
        let c = d.check.expect("read");
        assert_eq!((c.at, c.version.as_deref(), c.problems, c.look.len()), (Some(1_765_000_100), Some("0.30.0"), 2, 2));
        assert_eq!(c.lines, ["", "== client", "level 58", "== pages"], "in order, texts alone");
    }

    #[test]
    fn decodes_addon_harness_output() {
        let e = decode_file(include_str!("../../../fixtures/addon_harness_output.lua")).unwrap();
        assert_eq!(e.client.interface, Some(16001));
        let c = &e.characters[0];
        assert_eq!(c.name, "Liraen Ashwood");
        assert_eq!((c.region, c.ruleset.as_str(), c.faction.as_str()), (Region::Eu, "normal", "alliance"));
        assert_eq!(c.known_recipes, vec![2330, 2332, 3170]);
        assert_eq!(c.stock(&[Location::Bags]).get(&2447), Some(&40));
        assert_eq!(c.stock(&[Location::Bank]).get(&3371), Some(&60));
        assert!(c.holdings.iter().any(|h| h.variant == "b:12743"));
        assert_eq!(c.currency(3402), Some(37));
        assert_eq!(c.cooldowns.get(&3170), Some(&1_765_072_000));
        assert_eq!(c.gear.len(), 1);
        assert_eq!((c.gear[0].slot, c.gear[0].item_id, c.gear[0].item_level, c.gear[0].enchant), (1, 4368, Some(28), None));
        assert_eq!(c.talents.iter().map(|t| (t.name.as_str(), t.points)).collect::<Vec<_>>(), vec![("Discipline", 5), ("Holy", 21), ("Shadow", 0)]);
        assert_eq!(c.talents[1].talents[1].name, "Spiritual Healing");
        assert_eq!(c.unspent_talents, Some(3));
        // A raid night: two potions used inside Molten Core (a third was
        // traded: no use).
        assert_eq!(e.raid_nights.len(), 1);
        assert_eq!((e.raid_nights[0].character_id.as_str(), e.raid_nights[0].used.clone()), (c.id.as_str(), vec![(13_444, 2)]));
        assert_eq!(e.raid_nights[0].raids, vec![(409, "Molten Core".to_string())]);
        assert!(e.diagnostics.total >= 10 && e.diagnostics.passed >= 1 && e.diagnostics.checks.len() as u32 == e.diagnostics.total);
        assert_eq!(e.diagnostics.addon_build.as_deref(), Some("dev"), "the unpackaged addon says so");
        // The last /ac perf report, written at logout: the measures that
        // ran (the harness's clock stands still), the costliest events.
        let perf = e.diagnostics.perf.as_ref().expect("the addon's figures");
        assert!(perf.version.is_some() && perf.at.is_some());
        let keys: Vec<&str> = perf.jobs.iter().map(|j| j.key.as_str()).collect();
        assert!(["files", "appdata", "login"].iter().all(|k| keys.contains(k)), "{keys:?}");
        assert!(perf.jobs.iter().all(|j| j.count >= 1 && j.total_ms >= 0.0));
        assert!(!perf.events.is_empty() && perf.events.len() <= 8);
        assert!(!perf.profiling && perf.cpu_ms.is_none());
        assert!(e.diagnostics.coexist.is_empty(), "no other addon in the harness");
        assert_eq!(c.stats.get("int"), Some(&54.0));
        assert!(e.items.iter().any(|i| i.id == 4368 && i.equip_slot.as_deref() == Some("INVTYPE_HEAD")));
        assert_eq!(c.money_log, vec![(1_765_000_000, 312_100), (1_765_000_700, 312_045)]);
        let peacebloom = e.items.iter().find(|i| i.id == 2447).unwrap();
        assert_eq!((peacebloom.vendor_sell, peacebloom.class_name.as_deref(), peacebloom.max_stack), (Some(5), Some("Tradeskill"), Some(20)));
        let goggles = e.items.iter().find(|i| i.id == 4368).unwrap();
        assert_eq!((goggles.required_level, goggles.subclass_name.as_deref(), goggles.binding), (Some(23), Some("Leather"), Some(Binding::OnEquip)));
        assert_eq!(e.items.iter().find(|i| i.id == 6948).unwrap().binding, Some(Binding::OnPickup));
        // What the game said of items, with the client build: how they bind
        // and stack (`items`), a piece its tooltip says cannot be
        // disenchanted (`noDisenchant`).
        let said = |id: u32| e.game_facts.iter().find(|f| f.item_id == id && (f.binding.is_some() || f.disenchantable.is_some())).cloned();
        assert_eq!(said(6948).map(|f| (f.binding, f.build)), Some((Some(Binding::OnPickup), Some(71_309))));
        assert_eq!(said(2447).map(|f| (f.binding, f.max_stack)), Some((Some(Binding::None), Some(20))));
        assert_eq!(said(990_601).map(|f| (f.disenchantable, f.build)), Some((Some(false), Some(71_309))));
        // A profession trainer's window: the skill and price of each line.
        assert_eq!(e.trainer_lines.len(), 2, "{:?}", e.trainer_lines);
        let sausage = e.trainer_lines.iter().find(|l| l.name == "Spider Sausage").unwrap();
        assert_eq!((sausage.profession.as_str(), sausage.skill, sausage.cost, sausage.product_id, sausage.level), ("cooking", 200, Some(5_000), Some(17_222), None));
        let rank = e.trainer_lines.iter().find(|l| l.name == "Journeyman Cook").unwrap();
        assert_eq!((rank.skill, rank.cost, rank.product_id, rank.level), (50, Some(500), None, Some(10)));
        assert!(sausage.seen_at > 0);
        assert_eq!(e.merchant_offers.len(), 4);
        let vial = e.merchant_offers.iter().find(|o| o.item_id == 3371).unwrap();
        assert_eq!((vial.npc_id, vial.price, vial.available, vial.faction.as_deref()), (256_389, Some(20), None, Some("alliance")));
        assert_eq!(e.merchant_offers.iter().find(|o| o.item_id == 271_621).unwrap().favor, Some(1_000));
        assert!(e.merchant_offers.iter().all(|o| o.build.as_deref() == Some("1.60.1.71309") && o.character.as_deref() == Some(c.id.as_str())), "the client build and who saw it");
        assert_eq!(e.cooldown_lengths.get(&3170), Some(&72_000), "a cooldown's length as the game gave it");
        assert_eq!(e.recipes.len(), 2);
        // Two identical sales in the same hour stay two, with distinct ids.
        assert_eq!(e.ledger.iter().map(|l| l.amount).sum::<i64>(), 2 * 42_750 - 6_000);
        let ids: std::collections::HashSet<_> = e.ledger.iter().map(|l| l.id.as_str()).collect();
        assert_eq!(ids.len(), e.ledger.len());
        // One marked by hand, one herb node the addon recorded by itself.
        assert_eq!(e.points.len(), 2);
        assert!(e.points.iter().any(|p| p.name == "Peacebloom" && p.kind == "herb"), "{:?}", e.points);
        // The game's calendar: the public events of three months, in UTC.
        let cal = e.calendar.as_ref().expect("the game's calendar");
        assert_eq!((cal.region.as_deref(), cal.locale.as_deref(), cal.offset), (Some("eu"), Some("itIT"), Some(3_600)));
        assert_eq!((cal.from, cal.to), (1_764_543_600, 1_772_319_600));
        assert_eq!(cal.events.iter().map(|e| (e.game_id, e.kind.as_str())).collect::<Vec<_>>(), vec![(374, "faire"), (141, "holiday"), (9001, "raid"), (9002, "other")]);
        let faire = &cal.events[0];
        assert_eq!((faire.title.as_str(), faire.starts_at, faire.ends_at), ("Fiera di Lunacupa", 1_765_062_060, Some(1_765_666_740)));
        assert!(faire.detail.contains("Mulgore"));
        assert_eq!(cal.events[2].ends_at, None, "a raid opening is one moment");
        assert!(e.warnings.is_empty(), "{:?}", e.warnings);
    }

    /// The farming sessions the addon's tests write
    /// (`fixtures/farm_sessions.lua`, from addon/tests/test_sessions.lua):
    /// the scripted session and its totals, as the addon saves them.
    #[test]
    fn farming_sessions_are_read_as_the_addon_saves_them() {
        let e = decode_file(include_str!("../../../fixtures/farm_sessions.lua")).unwrap();
        assert_eq!(e.farm_sessions.len(), 7);
        let s = &e.farm_sessions[0];
        assert_eq!((s.character_id.as_str(), s.map_id, s.started_at, s.ended_at, s.active_secs), ("Player-1403-0A1B2C3D", 1429, 1_765_000_000, 1_765_001_800, 1_392));
        assert_eq!((s.kills, s.coins, s.xp, s.repairs), (23, 80, 1_200, Some(500)));
        assert_eq!((s.level, s.group), (Some(38), Some(false)), "the level when it began, alone");
        let keys: Vec<(&str, u64)> = s.sources.iter().map(|x| (x.key.as_str(), x.count)).collect();
        assert_eq!(keys, vec![("c990701", 23), ("f1429", 1), ("h2447", 1)]);
        assert_eq!(s.sources[0].items, vec![(990_502, 24)]);
        assert_eq!((s.sources[0].coins, s.count_of("gathering"), s.count_of("fishing")), (80, 1, 1));
        let area = &e.farm_sessions[4];
        assert_eq!(area.kills, 3, "two wolves of one window and a creature not told");
        assert_eq!(area.sources.iter().find(|x| x.key == "c990701").unwrap().items, vec![(990_502, 1), (990_505, 1)]);
        let party = &e.farm_sessions[5];
        assert_eq!((party.level, party.group, party.kills), (Some(38), Some(true), 15), "one in a group");
        let wolf = e.farm_totals.iter().find(|t| t.key == "c990701").unwrap();
        assert_eq!((wolf.count, wolf.active_secs, wolf.sessions, wolf.coins, wolf.seen_at), (62, 3_762, 7, 1_410, 1_765_026_236));
        assert_eq!(e.farm_totals.len(), 7);
        // Out of bounds: left out, the rest kept.
        let bad = decode_file(
            r#"AzerothCapitalDB = { schema = 2, characters = { ["Player-1-0000000A"] = { guid = "Player-1-0000000A", name = "Liraen", farm = {
                s = { { m = 1429, at = 100, e = 50, s = 60, src = { c1 = "1;0;" } }, { m = 0, at = 100, s = 60 }, { m = 1429, at = 100, e = 4000, s = 999999 },
                      { m = 1429, at = 100, e = 700, s = 300, l = 24, g = 1, src = { c1 = "3;-5;5:2,x:1,6:0", q9 = "1;0;", o0 = "2;0;" } } },
                t = { c1 = "3;300;1;0;700;5:2", bad = "1;1;1;0;0;", c2 = "x;1;1" } } } } }"#,
        )
        .unwrap();
        assert_eq!(bad.farm_sessions.len(), 2, "{:?}", bad.farm_sessions);
        let kept = &bad.farm_sessions[1];
        assert_eq!((kept.kills, kept.sources.len(), kept.sources[0].coins, kept.sources[0].items.clone()), (3, 1, 0, vec![(5, 2)]));
        assert_eq!(bad.farm_sessions[0].ended_at, 100, "an end before the start is the start");
        assert_eq!((kept.level, kept.group), (Some(24), Some(true)));
        assert_eq!((bad.farm_sessions[0].level, bad.farm_sessions[0].group), (None, None), "a session of before: not known");
        assert_eq!(bad.farm_totals.len(), 1);
    }

    /// Raid nights as the addon saves them (synthetic text written for this
    /// test): the units each night used, its raids; nights that used
    /// nothing and odd entries left out, the last eight kept.
    #[test]
    fn raid_nights_are_read_as_the_addon_saves_them() {
        let e = decode_file(
            r#"AzerothCapitalDB = { schema = 2, characters = { ["Player-1-0000000A"] = { guid = "Player-1-0000000A", name = "Liraen", raid = {
                { at = 1765000000, e = 1765012000, r = { [409] = "Molten Core", [249] = "Onyxia's Lair" }, u = { [13512] = 2, [13444] = 5 } },
                { at = 1765090000, e = 1765090100, r = { [409] = "Molten Core" }, u = {} },
                { at = 1765200000, e = 1765100000, u = { [13444] = 3, [0] = 4, [13931] = -1, [14530] = 5000, [13452] = 1.5 } },
                { e = 1765300000, u = { [13444] = 1 } },
            } } } }"#,
        )
        .unwrap();
        assert_eq!(e.raid_nights.len(), 2, "{:?}", e.raid_nights);
        let n = &e.raid_nights[0];
        assert_eq!((n.character_id.as_str(), n.started_at, n.ended_at), ("Player-1-0000000A", 1_765_000_000, 1_765_012_000));
        assert_eq!(n.raids, vec![(249, "Onyxia's Lair".to_string()), (409, "Molten Core".to_string())]);
        assert_eq!(n.used, vec![(13_444, 5), (13_512, 2)]);
        let odd = &e.raid_nights[1];
        assert_eq!((odd.ended_at, odd.used.clone(), odd.raids.len()), (1_765_200_000, vec![(13_444, 3)], 0), "an end before the start is the start; odd units left out");
        let many: String = (0..12).map(|k| format!("{{ at = {}, e = {}, u = {{ [13444] = {} }} }},", 1_765_000_000 + k * 86_400, 1_765_003_600 + k * 86_400, k + 1)).collect();
        let e = decode_file(&format!(r#"AzerothCapitalDB = {{ schema = 2, characters = {{ ["Player-1-0000000A"] = {{ guid = "Player-1-0000000A", name = "Liraen", raid = {{ {many} }} }} }} }}"#)).unwrap();
        assert_eq!(e.raid_nights.len(), RAID_NIGHTS);
        assert_eq!(e.raid_nights[0].used, vec![(13_444, 5)], "the oldest go first");
    }

    /// Enchanting services and the listening for requests, as the addon
    /// saves them (synthetic text written for this test).
    #[test]
    fn enchanting_services_and_demand_are_read_as_the_addon_saves_them() {
        let e = decode_file(
            r#"AzerothCapitalDB = { schema = 2, characters = { ["Player-1-0000000A"] = { guid = "Player-1-0000000A", name = "Liraen",
                services = {
                  { at = 1765000000, s = 13935, e = "Agility +7", m = 50000, r = { [11176] = 2, [11082] = 1 }, mats = "client", t = 50000 },
                  { at = 1765003600, s = 20034, m = 120000, mats = "own", v = 98000, c = 81000, t = 22000 },
                  { at = 1765007200, e = "Something", m = 3000, mats = "mixed", v = 5000, t = -2000 },
                  { s = 7418, m = 100 },
                  { at = 1765010800, s = -4, e = 7, m = -5, r = "x", mats = "theirs", v = -1, c = "cheap", t = "a lot" },
                  "not a service" },
                demand = { v = 1,
                  h = { [1765000800] = { l = 1800, g = 3, u = 2, k = { [13935] = 2, [0] = 4, [20034] = -1 }, x = { ["spell:20034"] = 1, ["boots:agi:7"] = 2, ["other:0:0"] = 1, ["helm:luck:3"] = 5 },
                                         p = 4, s = 3, o = 2, c = 1 },
                        [1765004400] = { l = 9999, g = "two", p = -1, s = "x" },
                        [1765004401] = { l = 60, g = 1 },
                        [-3600] = { l = 60 },
                        ["x"] = { l = 60 } },
                  w = { [1764806400] = { l = 7200, g = 5, u = 4, k = { [13935] = 6 }, x = { ["2h:int:0"] = 3 } },
                        [1765000800] = { l = 60 } } } } } }"#,
        )
        .unwrap();
        // The services: by their time; odd fields left out, the entry kept;
        // one without its time gone.
        let mut s = e.services.clone();
        s.sort_by_key(|x| x.at);
        assert_eq!(s.len(), 4, "{s:?}");
        assert_eq!((s[0].spell_id, s[0].enchant.as_deref(), s[0].money, s[0].mats.as_str(), s[0].tip, s[0].own_value), (Some(13_935), Some("Agility +7"), 50_000, "client", Some(50_000), None));
        assert_eq!(s[0].received, vec![(11_082, 1), (11_176, 2)]);
        assert_eq!((s[1].mats.as_str(), s[1].own_value, s[1].own_cost, s[1].tip), ("own", Some(98_000), Some(81_000), Some(22_000)));
        assert_eq!(s[0].own_cost, None, "no historical cost said: none");
        assert_eq!((s[2].spell_id, s[2].tip), (None, Some(-2_000)), "a service below its materials' worth");
        let odd = &s[3];
        assert_eq!((odd.spell_id, odd.enchant.as_deref(), odd.money, odd.mats.as_str(), odd.own_value, odd.own_cost, odd.tip), (None, Some("7"), 0, "", None, None, None));
        assert!(odd.received.is_empty() && odd.character_id == "Player-1-0000000A");
        // The hours: a start of its span, odd counts and keys left out.
        let hours: Vec<_> = e.demand.iter().filter(|b| !b.weekly).collect();
        assert_eq!(hours.len(), 2, "{hours:?}");
        let h = hours.iter().find(|b| b.start == 1_765_000_800).unwrap();
        assert_eq!((h.listen_secs, h.generic, h.unread), (1_800, 3, 2));
        assert_eq!((h.prepared, h.sent, h.opened, h.completed), (4, 3, 2, 1));
        assert_eq!(h.known, vec![(13_935, 2)]);
        assert_eq!(h.unknown, vec![("boots:agi:7".to_string(), 2), ("other:0:0".to_string(), 1), ("spell:20034".to_string(), 1)]);
        let long = hours.iter().find(|b| b.start == 1_765_004_400).unwrap();
        assert_eq!((long.listen_secs, long.generic), (3_600, 0), "an hour holds an hour at most");
        assert_eq!((long.prepared, long.sent, long.opened, long.completed), (0, 0, 0, 0), "missing or odd: none");
        // The weeks.
        let weeks: Vec<_> = e.demand.iter().filter(|b| b.weekly).collect();
        assert_eq!(weeks.len(), 1, "a start that is not a week's left out");
        assert_eq!((weeks[0].start, weeks[0].listen_secs, weeks[0].known.clone(), weeks[0].unknown.clone()), (1_764_806_400, 7_200, vec![(13_935, 6)], vec![("2h:int:0".to_string(), 3)]));
        // Missing or odd tables: nothing, never a failure.
        let none = decode_file(
            r#"AzerothCapitalDB = { schema = 2, characters = { ["Player-1-0000000A"] = { guid = "Player-1-0000000A", name = "Liraen", services = 5, demand = { v = 2, h = 7, w = { [1764806400] = 3 } } } } }"#,
        )
        .unwrap();
        assert!(none.services.is_empty() && none.demand.is_empty());
        assert_eq!(none.characters.len(), 1);
    }

    /// A service's id, the items given as a tip and their value, the time
    /// of its last update and the player's correction; the services taken
    /// off the log; ids for the entries saved before them, in the log's
    /// order (synthetic text written for this test).
    #[test]
    fn services_keep_their_ids_the_items_tip_and_the_removals() {
        let e = decode_file(
            r#"AzerothCapitalDB = { schema = 2, characters = { ["Player-1-0000000A"] = { guid = "Player-1-0000000A", name = "Liraen",
                services = {
                  { at = 1765000000, s = 13935, m = 100, mats = "own", v = 900, t = -800 },
                  { id = "1765000000-13935-2", at = 1765000000, s = 13935, m = 5000, mats = "client", t = 43000,
                    ti = { [12811] = 1, [990911] = 2, [-3] = 1 }, tv = 38000, u = 1765000300, fix = true },
                  { at = 1765000000, s = 13935, m = 200, mats = "client", t = 200 },
                  { at = 1765003600, m = 1, mats = "own", u = 5, fix = "yes", tv = -4, ti = 7 },
                  { id = "an id far too long for a service of the addon, really", at = 1765007200, s = 7, m = 1, mats = "own" } },
                servicesRemoved = { ["1765000000-13935-3"] = 1765000400, ["bad id"] = 1765000400, ["1765000500-0"] = -1, [7] = 1765000400 } } } }"#,
        )
        .unwrap();
        let mut s = e.services.clone();
        assert_eq!(s.len(), 5, "{s:?}");
        assert_eq!(s[0].id, "1765007200-7", "the newest first; an id that is not the addon's: derived");
        s.reverse();
        // Saved before ids: theirs in the log's order, skipping one taken in
        // the log and one taken off it.
        assert_eq!(s[0].id, "1765000000-13935");
        assert_eq!(s[1].id, "1765000000-13935-2");
        assert_eq!(s[2].id, "1765000000-13935-4", "-2 in the log, -3 taken off it");
        assert_eq!(s[3].id, "1765003600-0", "no spell: 0");
        let tipped = &s[1];
        assert_eq!((tipped.money, tipped.tip, tipped.items_value, tipped.updated, tipped.fixed, tipped.mats.as_str()), (5_000, Some(43_000), Some(38_000), Some(1_765_000_300), true, "client"));
        assert_eq!(tipped.tip_items, vec![(12_811, 1), (990_911, 2)], "an odd item left out");
        let odd = &s[3];
        assert_eq!((odd.items_value, odd.updated, odd.fixed, odd.tip_items.len()), (None, None, false, 0), "odd fields: none");
        assert_eq!((s[0].items_value, s[0].updated, s[0].fixed), (None, None, false), "an entry of the earlier build: none of them");
        assert_eq!(e.services_removed, vec![capital_core::services::ServiceRemoval { character_id: "Player-1-0000000A".into(), id: "1765000000-13935-3".into(), at: 1_765_000_400 }]);
    }

    /// A service the addon only presumes (`presumed = true`) waits for the
    /// player's confirmation in game: left out, its id still taken in the
    /// log's order; once confirmed (the flag gone, `u` the time), read as
    /// any other. A flag that is not `true` changes nothing (synthetic text
    /// written for this test).
    #[test]
    fn a_presumed_service_waits_for_its_confirmation() {
        let save = |flag: &str| {
            format!(
                r#"AzerothCapitalDB = {{ schema = 2, characters = {{ ["Player-1-0000000A"] = {{ guid = "Player-1-0000000A", name = "Liraen",
                services = {{
                  {{ id = "1765000000-13935", at = 1765000000, s = 13935, m = 5000, mats = "client", t = 5000 }},
                  {{ at = 1765000000, s = 13935, m = 0, mats = "own", v = 900, t = -900{flag} }},
                  {{ at = 1765000000, s = 13935, m = 200, mats = "client", t = 200 }},
                  {{ id = "1765003600-0", at = 1765003600, m = 0, mats = "client", t = 0, presumed = "yes" }} }} }} }} }}"#
            )
        };
        let e = decode_file(&save(", presumed = true")).unwrap();
        let mut ids: Vec<&str> = e.services.iter().map(|s| s.id.as_str()).collect();
        ids.sort_unstable();
        assert_eq!(ids, vec!["1765000000-13935", "1765000000-13935-3", "1765003600-0"], "the presumed one left out, its id -2 still taken");
        assert!(e.services.iter().all(|s| s.tip != Some(-900)));
        let confirmed = decode_file(&save(", u = 1765000400")).unwrap();
        let s = confirmed.services.iter().find(|s| s.id == "1765000000-13935-2").expect("confirmed: read");
        assert_eq!((s.money, s.tip, s.updated, s.mats.as_str()), (0, Some(-900), Some(1_765_000_400), "own"));
        assert_eq!(confirmed.services.len(), 4);
        // A save of the earlier build: no flag, every service read.
        assert_eq!(decode_file(&save("")).unwrap().services.len(), 4);
    }

    #[test]
    fn merchant_offers_keep_their_build_and_each_characters_own_price() {
        let e = decode_file(
            r#"AzerothCapitalDB = { schema = 2, merchants = { [4242] = { name = "Supplier (demo)", at = 300, faction = "Alliance", b = "1.60.1.71309", c = "Player-1-0000000B",
                items = { { i = 10, n = 5, p = 1000, a = 3 }, { i = 11, n = 1, f = 15 } },
                own = { ["Player-1-0000000A"] = { at = 250, b = "1.60.1.71309", f = "Alliance", p = { [10] = 900 } }, ["Player-1-0000000B"] = { at = 300, p = { [10] = 1 } }, ["bad guid!"] = { at = 1, p = { [10] = 1 } } } },
              [4343] = { name = "Old", at = 100, items = { { i = 12, n = 1, p = 50 } } } },
              cdlen = { [18560] = 342000, [3] = 5, [7] = 99999999 } }"#,
        )
        .unwrap();
        let of = |npc: u32, who: Option<&str>| e.merchant_offers.iter().filter(|o| o.npc_id == npc && o.character.as_deref() == who).collect::<Vec<_>>();
        let latest = of(4242, Some("Player-1-0000000B"));
        assert_eq!(latest.len(), 2, "the latest visit, by its visitor");
        assert!(latest.iter().all(|o| o.build.as_deref() == Some("1.60.1.71309") && o.seen_at == 300));
        let a = of(4242, Some("Player-1-0000000A"));
        assert_eq!(a.len(), 1, "another character's own gold price, never the latest visitor's twice nor a bad id");
        assert_eq!((a[0].price, a[0].stack, a[0].available, a[0].seen_at, a[0].faction.as_deref()), (Some(900), 5, Some(3), 250, Some("alliance")));
        let old = of(4343, None);
        assert_eq!((old.len(), old[0].build.as_deref()), (1, None), "seen before builds were kept");
        assert_eq!(e.cooldown_lengths.iter().map(|(k, v)| (*k, *v)).collect::<Vec<_>>(), vec![(18_560, 342_000)], "lengths out of bounds dropped");
    }

    #[test]
    fn the_clients_words_on_where_a_recipe_comes_from() {
        let e = decode_file(r#"AzerothCapitalDB = { schema = 2, sources = { [3171] = " Vendor: Mallory; Zone: Elwynn ", [0] = "x", [5] = "", [6] = 7 } }"#).unwrap();
        assert_eq!(e.recipe_sources, vec![(3171, "Vendor: Mallory; Zone: Elwynn".to_string())]);
    }

    #[test]
    fn the_game_calendar_is_read_within_bounds() {
        let text = |events: &str| format!("AzerothCapitalDB = {{ schema = 2, calendar = {{ at = 1765000000, region = \"EU\", locale = \"enUS\", tz = 3600, from = 1764543600, to = 1772319600, ev = {{ {events} }} }} }}");
        let ok = r#"{ id = 1, k = "holiday", t = "Feast", s = 1765000000, e = 1765100000 }"#;
        let e = decode_file(&text(&format!(
            "{ok}, {ok}, {{ id = 2, k = \"tournament\", t = \"X\", s = 1765000000 }}, {{ id = 0, k = \"raid\", t = \"X\", s = 1765000000 }}, {{ id = 3, k = \"raid\", s = 1765000000 }}, {{ id = 4, k = \"raid\", t = \"Late\", s = 1765000000, e = 1 }}, {{ id = 5, k = \"faire\", t = \"{}\", s = 1764000000 }}",
            "x".repeat(400)
        )))
        .unwrap();
        let cal = e.calendar.unwrap();
        assert_eq!(cal.region.as_deref(), Some("eu"));
        assert_eq!(cal.events.iter().map(|e| e.game_id).collect::<Vec<_>>(), vec![5, 1, 4], "a repeat, an unknown kind, no id and no title are left out; soonest first");
        assert_eq!(cal.events[0].title.chars().count(), 120);
        assert_eq!(cal.events[2].ends_at, None, "an end before the start is no end");
        // No reading time: no calendar.
        assert!(decode_file("AzerothCapitalDB = { schema = 2, calendar = { ev = {} } }").unwrap().calendar.is_none());
        assert!(decode_file("AzerothCapitalDB = { schema = 2 }").unwrap().calendar.is_none());
    }

    /// Lists the addon keeps short, written by hand to be long: read up to a
    /// bound, and in a time that grows with their length alone.
    #[test]
    fn lists_longer_than_the_addon_keeps_are_cut() {
        let guid = "Player-1-000000AA";
        let points = "{ zone = \"Durotar\", x = 1, y = 2 },".repeat(6_000);
        let schematics: String = (1..=6_000).map(|i| format!("[{i}] = {{ out = 1, r = {{ {{ 2, 1 }} }} }},")).collect();
        let e = decode_file(&format!("AzerothCapitalDB = {{ schema = 2, points = {{ {points} }}, schematics = {{ {schematics} }} }}")).unwrap();
        assert_eq!((e.points.len(), e.recipes.len()), (MAX_LIST, MAX_LIST));
        let odd = "{ x = 900, y = 2 },".repeat(6_000);
        let e = decode_file(&format!("AzerothCapitalDB = {{ schema = 2, points = {{ {odd} }} }}")).unwrap();
        assert!(e.points.is_empty() && e.warnings.len() <= MAX_LIST, "{} warnings", e.warnings.len());
        // Services without an id at the same second: each id is the next
        // free one, found without going through those taken again.
        let services = "{ at = 9 },".repeat(60_000);
        let started = std::time::Instant::now();
        let e = decode_file(&format!("AzerothCapitalDB = {{ schema = 2, characters = {{ [\"{guid}\"] = {{ guid = \"{guid}\", name = \"Liraen\", services = {{ {services} }} }} }} }}")).unwrap();
        assert!(started.elapsed().as_secs() < 20, "{:?}", started.elapsed());
        assert_eq!(e.services.len(), capital_core::services::KEEP_SERVICES * 2);
        assert_eq!(e.services[0].id, "9-0-60000");
    }

    #[test]
    fn text_from_other_addons_is_bounded_and_plain() {
        // Any addon can write into the table this file is saved from.
        let long = "x".repeat(100_000);
        let mut invoices = String::new();
        for i in 0..6_000 {
            invoices.push_str(&format!("{{ kind = \"sale\", at = {}, item = \"Peacebloom\", amount = 10 }},", 1_765_000_000 + i));
        }
        let text = format!(
            r#"AzerothCapitalDB = {{ schema = 2, characters = {{
                ["Player-1-0A"] = {{ guid = "Player-1-0A", name = "Liraen\27]52;c;Y2FsYw==\7", surname = "{long}", region = "eu", ruleset = "normal", faction = "Alliance", invoices = {{ {invoices} }} }},
                ["bad"] = {{ guid = "{long}", name = "Huge", region = "eu", ruleset = "normal" }},
                ["evil"] = {{ guid = "Player-1-0B; DROP", name = "Odd", region = "eu", ruleset = "normal" }},
            }} }}"#
        );
        let e = decode_file(&text).unwrap();
        assert_eq!(e.characters.len(), 1, "ids that are not the game's are refused");
        let c = &e.characters[0];
        assert!(!c.name.chars().any(char::is_control), "no terminal escapes: {:?}", c.name);
        assert!(c.name.chars().count() <= 2 * MAX_TEXT + 1, "names are bounded");
        assert!(e.ledger.len() <= MAX_LIST, "lists are bounded: {}", e.ledger.len());
    }

    #[test]
    fn crafts_made_in_game_are_read_batch_by_batch() {
        let text = r#"AzerothCapitalDB = { schema = 2, characters = {},
            produced = {
                { t = 1765000000, at = 1765000090, c = "Player-1-0A", s = 3170, n = 4 },
                { at = 1765000200, c = "Player-1-0A", s = 3171, n = 1 },
                { t = 1765000000, at = 1765000090, c = "bad guid; DROP", s = 3170, n = 4 },
                { t = 1765000000, at = 1765000090, c = "Player-1-0A", s = 3170, n = 0 },
                { t = 1765000000, c = "Player-1-0A", s = 3170, n = 2 },
            },
        }"#;
        let e = decode_file(text).unwrap();
        assert_eq!(e.produced.len(), 2, "odd characters, empty batches and undated ones are left out");
        assert_eq!((e.produced[0].started_at, e.produced[0].at, e.produced[0].spell_id, e.produced[0].crafts), (1_765_000_000, 1_765_000_090, 3170, 4));
        assert_eq!(e.produced[1].started_at, 1_765_000_200, "a batch without a start began at its craft");
    }

    #[test]
    fn zone_facts_and_places_are_read_within_bounds() {
        let long = "x".repeat(500);
        let text = format!(
            r#"AzerothCapitalDB = {{ schema = 2, characters = {{}},
                mapArt = {{
                    [1429] = {{ n = "Foresta di Elwynn", w = 1002, h = 668, tw = 256, th = 256, f = {{ 1, 2 }}, p = 1415, ty = 3, lv = {{ 1, 10 }},
                        fp = {{ {{ "Volo", 41.2, 65.4, 2 }}, {{ "Off the map", 150, 10 }}, {{ "{long}", 10, 10 }} }},
                        de = {{ {{ "Deeps", 10, 20 }} }} }},
                    [947] = {{ n = "Azeroth", w = 1002, h = 668, tw = 256, th = 256, f = {{ 3 }}, ty = 1, lv = {{ 10, 1 }} }},
                }},
                places = {{
                    ["npc:90001"] = {{ k = "bank", n = "Banker[2J", id = 90001, map = 1429, x = 60.1, y = 70.4, z = "Elwynn", f = "Alliance", at = 1765000000 }},
                    ["mail:1429:62:71"] = {{ k = "mail", map = 1429, x = 62.3, y = 71.1, at = 1765000000 }},
                    ["npc:90002"] = {{ k = "rocket", map = 1429, x = 1, y = 1 }},
                    ["npc:90003"] = {{ k = "bank", map = 1429, x = 500, y = 1 }},
                    ["bad key; DROP"] = {{ k = "bank", map = 1429, x = 1, y = 1 }},
                }},
            }}"#
        );
        let e = decode_file(&text).unwrap();
        let z = e.map_art.iter().find(|a| a.map_id == 1429).unwrap();
        assert_eq!((z.parent, z.kind, z.levels), (Some(1415), Some(3), Some((1, 10))));
        assert_eq!(z.flights.len(), 2, "a flight point off the map is left out");
        assert_eq!((z.flights[0].name.as_str(), z.flights[0].x, z.flights[0].faction), ("Volo", 41.2, Some(2)));
        assert!(z.flights[1].name.chars().count() <= 60, "names are bounded");
        assert_eq!(z.entrances[0].name, "Deeps");
        let w = e.map_art.iter().find(|a| a.map_id == 947).unwrap();
        assert_eq!((w.kind, w.levels), (Some(1), None), "levels the wrong way round are no levels");
        assert_eq!(e.places.len(), 2, "unknown kinds, positions off the map and odd keys are refused");
        let bank = e.places.iter().find(|p| p.kind == "bank").unwrap();
        assert!(!bank.name.chars().any(char::is_control), "{:?}", bank.name);
        assert_eq!((bank.npc_id, bank.map_id, bank.faction.as_deref()), (Some(90001), 1429, Some("alliance")));
    }

    #[test]
    fn rejects_other_files() {
        assert!(matches!(decode_file("Foo = {}"), Err(ExportError::Missing)));
        assert!(matches!(decode_file("AzerothCapitalDB = 3"), Err(ExportError::NotATable)));
        assert!(matches!(decode_file("AzerothCapitalDB = { schema = 99 }"), Err(ExportError::UnsupportedSchema(99))));
        assert!(matches!(decode_file("AzerothCapitalDB = { schema = 1 }"), Err(ExportError::UnsupportedSchema(1))));
    }
}

#[cfg(test)]
mod nameless_twin_tests {
    use super::*;

    fn entry(id: &str, name: &str, at: i64) -> LedgerEntry {
        LedgerEntry { id: id.into(), at, character_id: "c".into(), kind: EntryKind::Purchase, item_id: None, item_name: name.into(), quantity: 57, amount: -83_700, fee: 0, counterparty: None, note: None }
    }

    #[test]
    fn an_invoice_read_before_its_name_is_not_kept_twice() {
        let mut l = vec![entry("a", "", 1_000), entry("b", "Firebloom", 1_200), entry("c", "", 9_000)];
        drop_nameless_twins(&mut l);
        let ids: Vec<&str> = l.iter().map(|e| e.id.as_str()).collect();
        assert_eq!(ids, ["b", "c"], "the nameless twin goes; a nameless invoice with no named twin stays");
    }
}

#[cfg(test)]
mod own_observation_tests {
    use super::*;

    /// What the addon records and the app now reads: the player's own
    /// disenchants (Disenchant.lua `D.Record`), the recipes that make no
    /// item (Capture.lua `keepEffect`) and its own price history of each
    /// house (History.lua `H.Record`), in the formats the addon writes.
    #[test]
    fn disenchants_effects_and_the_addons_history_are_read() {
        let e = decode_file(
            r#"AzerothCapitalDB = { schema = 2,
              disenchants = {
                bands = { ["2:armor:35"] = { n = 21, r = { [11083] = 74, [11134] = 4, [11138] = 1 } }, ["3:any:top"] = { n = 2, r = { [14344] = 2 } },
                          ["9:armor:35"] = { n = 3, r = {} }, ["2:robe:35"] = { n = 3, r = {} }, ["2:armor:35:x"] = { n = 1, r = {} }, ["2:weapon:20"] = { n = 0, r = {} } },
                log = { { at = 1765000000, i = 990101, q = 2, l = 33, b = "2:armor:35", r = { [11083] = 3 } },
                        { at = 1765000100, i = 990102, q = 7, l = 33, b = "2:weapon:35", r = { [11134] = 2 } },
                        { at = 1765000200, i = 990103, b = "bad", r = { [11083] = 1 } }, { at = 1765000300, i = 990104, b = "2:armor:35", r = {} } },
              },
              effects = { [7418] = { name = "Incantare bracciali - Salute inferiore", prof = "Incantamento", r = { { 10940, 1 } } },
                          [7420] = { name = "Enchant Chest - Minor Health", prof = "Enchanting", r = { { 10940, 1 }, { 0, 2 } } }, [7421] = { name = "Runed Copper Rod", r = {} } },
              history = { ["eu/normal/alliance"] = { day = 20428, hours = { [20428] = 5 }, items = { [2447] = "20426:150:140:30:0;20427:155:150:28:4;20428:0:0:0:6", [2449] = "bad" } },
                          ["no-market"] = { items = { [2447] = "20428:1:1:1:0" } } },
            }"#,
        )
        .unwrap();
        // Bands: well formed keys only, with at least one disenchant.
        assert_eq!(e.disenchant_bands.iter().map(|(k, b)| (k.as_str(), b.n)).collect::<Vec<_>>(), vec![("2:armor:35", 21), ("3:any:top", 2)]);
        assert_eq!(e.disenchant_bands[0].1.results, vec![(11083, 74), (11134, 4), (11138, 1)]);
        // The log: each with its band and something that came out.
        assert_eq!(e.disenchant_log.len(), 2);
        assert_eq!((e.disenchant_log[0].item_id, e.disenchant_log[0].quality, e.disenchant_log[0].item_level), (990_101, Some(2), Some(33)));
        assert_eq!(e.disenchant_log[1].quality, None, "a quality out of range is unknown");
        // Effects: a name and materials each.
        assert_eq!(e.effects.iter().map(|x| x.spell_id).collect::<Vec<_>>(), vec![7418, 7420]);
        assert_eq!(e.effects[1].reagents, vec![Reagent { item_id: 10940, quantity: 1 }]);
        assert_eq!(e.effects[0].profession.as_deref(), Some("Incantamento"));
        // History: a point a day; a day that saw only sales, a bad string, a market that is none: skipped.
        let days: Vec<(i64, i64, i64, u64)> = e.history.iter().map(|h| (h.day, h.market_value, h.min_buyout, h.quantity)).collect();
        assert_eq!(days, vec![(20_426, 150, 140, 30), (20_427, 155, 150, 28)]);
        assert!(e.history.iter().all(|h| h.market == "eu/normal/alliance" && h.item_id == 2447));
        assert!(e.warnings.is_empty(), "{:?}", e.warnings);
    }

    /// What the game client said of items, as the addon keeps it (Merchant.lua
    /// `ns.NoteItem`, Disenchant.lua `D.Learn`), each with its build.
    #[test]
    fn the_games_facts_are_read_with_their_build() {
        let e = decode_file(
            r#"AzerothCapitalDB = { schema = 2,
              items = { [990201] = { s = 500, v = 71309, b = 1, st = 1, t = 1765000000 },
                        [990202] = { s = 20, b = 0, st = 20 },
                        [990203] = { s = 7 } },
              noDisenchant = { [990301] = "1.60.1.71309", [990302] = true, [990303] = false, [990304] = 7, ["x"] = "1.60.1.71309", [-2] = true },
            }"#,
        )
        .unwrap();
        let mut facts = e.game_facts.clone();
        facts.sort_by_key(|f| f.item_id);
        let said = |item_id, build, binding, max_stack, disenchantable| GameFacts { item_id, build, binding, max_stack, disenchantable };
        assert_eq!(
            facts,
            vec![
                said(990_201, Some(71_309), Some(Binding::OnPickup), Some(1), None),
                said(990_202, None, Some(Binding::None), Some(20), None),
                said(990_301, Some(71_309), None, None, Some(false)),
                said(990_302, None, None, None, Some(false)),
                said(990_303, None, None, None, Some(true)),
            ],
            "an item the client said nothing of, a value or a key that is none: skipped"
        );
        assert_eq!(e.items.len(), 3, "the items' other facts are read as before");
    }
}

#[cfg(test)]
mod learn_tests {
    use super::*;
    use capital_core::learn::{End, OwnCase, Strategy, KEEP_PER_CHARACTER};

    fn save(lines: &[String]) -> String {
        let list: Vec<String> = lines.iter().map(|l| format!("{l:?}")).collect();
        format!(
            r#"AzerothCapitalDB = {{ schema = 2, characters = {{ ["Player-1-0000000A"] = {{ guid = "Player-1-0000000A", name = "Liraen (demo)",
                learn = {{ o = {{ {} }}, p = {{ ["1797400000:2447"] = "sell:150:600" }}, a = {{ {{ at = 1797400000, k = "deal", key = "deal:2447" }} }} }} }} }} }}"#,
            list.join(", ")
        )
    }

    /// The cases as Learn.lua writes them (synthetic lines written for this
    /// test): read with each field, an odd line left out, and written back
    /// the same.
    #[test]
    fn the_cases_are_read_and_written_back_the_same() {
        let lines: Vec<String> = [
            "craft:12360:1797465600:s:30000:27000:300:720:42",
            "sell:2447:1797465700:e:5000::1440:600:",
            "farm:c1234:1797465800:d::45000:30::",
            "vendor:4306:1797465900:d:1200:1100:::",
            "service:13890:1797466000:d:5000:-200:::",
            "disenchant:990101:1797466100:d:2400:2650:::",
            "deal:8846:1797466200:c:9000::60:300:7",
            "gather:h2447:1797466300:d::12000:20::",
            "resale:4470:1797466400:s:800:760:30::",
            // Odd: a kind, an end, a key, a number, a field too many.
            "bank:1:1797466500:s:::::",
            "sell:1:1797466500:z:::::",
            "sell:a-b:1797466500:s:::::",
            "sell:1:1797466500:s:x::::",
            "sell:1:1797466500:s:1:1:1:1:1:1",
        ]
        .iter()
        .map(|s| s.to_string())
        .collect();
        let e = decode_file(&save(&lines)).unwrap();
        assert_eq!(e.outcomes.len(), 9, "{:?}", e.outcomes);
        let c = &e.outcomes[0];
        assert_eq!((c.character_id.as_str(), c.strategy, c.key.as_str(), c.at, c.end), ("Player-1-0000000A", Strategy::Craft, "12360", 1_797_465_600, End::Sold));
        assert_eq!((c.expected, c.realised, c.minutes, c.expected_minutes, c.advice), (Some(30_000), Some(27_000), Some(300), Some(720), Some(42)));
        let farm = &e.outcomes[2];
        assert_eq!((farm.strategy, farm.key.as_str(), farm.expected, farm.realised, farm.minutes), (Strategy::Farm, "c1234", None, Some(45_000), Some(30)));
        assert_eq!(e.outcomes[4].realised, Some(-200), "a tip that did not cover the materials");
        // Written back as the addon writes them, and read again the same.
        let back: Vec<String> = e.outcomes.iter().map(OwnCase::encode).collect();
        assert_eq!(back, lines[..9].to_vec());
        let again = decode_file(&save(&back)).unwrap();
        assert_eq!(again.outcomes, e.outcomes);
    }

    /// The addon's own output (addon/tests/test_vendor.lua's save): the
    /// vendor flip it sold to a merchant is a case the app reads.
    #[test]
    fn the_addons_own_lines_are_read() {
        let e = decode_file(include_str!("../../../fixtures/vendor_harness_output.lua")).unwrap();
        let flips: Vec<&OwnCase> = e.outcomes.iter().filter(|c| c.strategy == Strategy::Vendor).collect();
        assert_eq!(flips.len(), 1, "{:?}", e.outcomes);
        assert_eq!((flips[0].key.as_str(), flips[0].end, flips[0].expected, flips[0].realised), ("2447", End::Done, Some(10), Some(10)));
        assert_eq!(flips[0].character_id, "Player-1403-0A1B2C3D");
    }

    #[test]
    fn a_character_keeps_its_newest_cases() {
        let lines: Vec<String> = (0..KEEP_PER_CHARACTER + 20).map(|i| format!("sell:2447:{}:s:100:100:60:60:", 1_797_000_000 + i as i64 * 60)).collect();
        let e = decode_file(&save(&lines)).unwrap();
        assert_eq!(e.outcomes.len(), KEEP_PER_CHARACTER);
        assert_eq!(e.outcomes[0].at, 1_797_000_000 + 20 * 60, "the oldest left");
        assert!(decode_file(&save(&[])).unwrap().outcomes.is_empty());
    }
}
