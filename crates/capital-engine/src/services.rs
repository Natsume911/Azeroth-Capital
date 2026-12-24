//! The Services page: the player's own enchanting services and the
//! requests for enchants the addon heard in chat while listening
//! ([`capital_core::services`]), with the formula of each enchant asked for:
//! what it costs and where it is found (the recipe catalogue, the auction
//! house, the merchants the addon saw or the world catalogue knows, the
//! trainers), and the verdict on buying it in three states.
//!
//! Every figure waits for its threshold ([`capital_core::services`]): the
//! median tip from 10 services, a rate a listening hour from 30 requests,
//! the verdict from the requests and the hours listened. Requests seen are
//! a floor on the demand at the hours the player plays; they are never
//! multiplied by a tip into a promised income, and no payback in days is
//! said (a later step of the plan).

use std::collections::{BTreeMap, HashMap, HashSet};

use capital_core::leveling::SkillRecipe;
use capital_core::market::{House, MarketKey};
use capital_core::services::{self as core, DemandBucket, DemandKey, ServiceRecord, ServiceRemoval};
use capital_core::Timestamp;
use serde::{Deserialize, Serialize};

use crate::analysis::{book_for, coins, tr};
use crate::i18n::trf;
use crate::settings::Settings;
use crate::{Engine, Result};

/// The services listed one by one, the newest first.
pub const RECENT_SHOWN: usize = 20;

/// A character with services or listening of its own.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct ServiceCharacter {
    pub id: String,
    pub name: String,
}

/// One service sold, as «I tuoi servizi» lists it.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct ServiceLine {
    /// The addon's id of the service (with the character, its key).
    pub id: String,
    pub at: Timestamp,
    pub character: String,
    pub spell_id: Option<u32>,
    /// The enchant: its name when the addon told the spell, else what the
    /// trade window said, else «non letto».
    pub enchant: String,
    /// Money received.
    pub money: i64,
    /// What the items given as a tip are worth (the addon's valuation),
    /// when any was given and has a value.
    pub items_value: Option<i64>,
    /// The money and the items' value less the own materials' value.
    pub tip: Option<i64>,
    /// The player's own materials used: what they were worth then (their
    /// market value) and what the player paid for them (their historical
    /// cost), each when known (none used, with the client's materials: 0).
    pub own_value: Option<i64>,
    pub own_cost: Option<i64>,
    /// The money and the items' value less the one and the other, when
    /// known.
    pub profit_at_value: Option<i64>,
    pub profit_at_cost: Option<i64>,
    /// `client`, `own`, `mixed`, or empty when not said.
    pub mats: String,
    /// The player corrected it in game (the materials were the client's).
    pub fixed: bool,
}

/// From the requests heard to the services sold, in the last 30 days: the
/// requests (for an enchant, or generic), the replies prepared (written in
/// the chat box, not necessarily sent), the replies sent, the trades opened
/// and the services completed for a requester; the last three as a share of
/// the requests, only from [`core::MIN_FUNNEL_REQUESTS`] requests.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct ServiceFunnel {
    pub requests: u64,
    pub prepared: u64,
    pub sent: u64,
    pub opened: u64,
    pub completed: u64,
    pub sent_share: Option<f64>,
    pub opened_share: Option<f64>,
    pub completed_share: Option<f64>,
}

/// Where an enchant's formula is found, and its price.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct FormulaSource {
    /// The item that teaches it; none when a trainer teaches it.
    pub item_id: Option<u32>,
    pub item_name: Option<String>,
    /// The cheapest gold price known (the auction, a merchant, the
    /// trainer); none when no price is known.
    pub price: Option<i64>,
    /// `auction`, `merchant`, `trainer`, `favor`, `game` (only the game's
    /// own words of where it comes from) or `none`.
    pub source: String,
    /// Where, in words: «all'asta», the merchant and the place, the
    /// trainer, the game's text.
    pub place: String,
    /// Every source known, in words, the one the price comes from first.
    pub sources: Vec<String>,
}

/// An enchant asked for, as «Richieste viste» lists it.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct DemandLine {
    /// The addon's key (`spell:<id>`, `<slot>:<stat>:<number>`,
    /// `other:0:0`).
    pub key: String,
    pub spell_id: Option<u32>,
    pub name: String,
    /// The enchant is known by its spell (a slot and a stat matched one
    /// enchant of the catalogue, or the ask named it).
    pub resolved: bool,
    /// Requests in the last 30 days (the hours), and in the weekly totals
    /// of the last 400.
    pub requests: u64,
    pub requests_weeks: u64,
    /// Requests a listening hour, a floor, with its 95 % interval: only
    /// from 30 requests.
    pub per_hour: Option<f64>,
    pub rate_low: Option<f64>,
    pub rate_high: Option<f64>,
    /// The player's characters who can make it.
    pub known_by: Vec<String>,
    pub formula: Option<FormulaSource>,
    /// `asked_unknown`, `rarely`, `not_enough`; none when a character can
    /// make it, or the ask named no enchant.
    pub verdict: Option<String>,
}

/// The Services page.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct ServicesView {
    /// The character shown (none: every character of the account).
    pub character_id: Option<String>,
    /// The characters with services or listening of their own.
    pub characters: Vec<ServiceCharacter>,
    /// The own record of the last 400 days: services, money received, the
    /// services with a tip and their median (from 10), those made with the
    /// client's materials and their share.
    pub services: u32,
    pub received: i64,
    /// The items given as a tip: their value (the addon's), and the
    /// services with one. The tips and the profits count it.
    pub items_value: i64,
    pub items_services: u32,
    pub tips_counted: u32,
    pub median_tip: Option<i64>,
    pub client_services: u32,
    pub client_share: Option<f64>,
    /// The player's own materials in those services: their value then and
    /// what was paid for them, each over the services where it is known
    /// (and how many), and the money and the items' value less each over
    /// the same services.
    pub own_value: i64,
    pub own_value_services: u32,
    pub own_cost: i64,
    pub own_cost_services: u32,
    pub profit_at_value: Option<i64>,
    pub profit_at_cost: Option<i64>,
    /// The last services, newest first.
    pub recent: Vec<ServiceLine>,
    /// Hours listened in the last 30 days, and in the weekly totals.
    pub listen_hours: f64,
    pub listen_hours_weeks: f64,
    /// The enchants asked for, the most asked first.
    pub requests: Vec<DemandLine>,
    /// Asks naming no enchant, and lines not read: in the last 30 days and
    /// in the weekly totals.
    pub generic: u64,
    pub unread: u64,
    pub generic_weeks: u64,
    pub unread_weeks: u64,
    /// The last 30 days from the requests to the services.
    pub funnel: ServiceFunnel,
    /// Anything at all: a service or an hour of listening.
    pub has_data: bool,
    /// The thresholds, as the page explains them.
    pub min_tip_services: u32,
    pub min_rate_requests: u32,
    pub asked_min: u32,
    pub rarely_max: u32,
    pub rarely_hours: u32,
    pub min_funnel_requests: u32,
}

/// The value or the cost of the own materials of a service: as the addon
/// said it, else none at all with the client's materials.
fn own_part(said: Option<i64>, mats: &str) -> Option<i64> {
    said.or((mats == "client").then_some(0))
}

/// The words of a slot's name: in the catalogue's English names and the
/// client's Italian ones. A weapon is not a two-hander.
fn slot_words(slot: &str) -> &'static [&'static str] {
    match slot {
        "boots" => &["boots", "stivali"],
        "bracer" => &["bracer", "bracciali", "polsi"],
        "chest" => &["chest", "torso", "petto"],
        "cloak" => &["cloak", "mantello"],
        "gloves" => &["gloves", "guanti"],
        "weapon" => &["weapon", "arma"],
        "2h" => &["2h weapon", "two-hand", "two hand", "due mani"],
        "shield" => &["shield", "scudo"],
        "necklace" => &["necklace", "collana"],
        _ => &[],
    }
}

/// Defense, by its name or by the Deflection that gives it: `def` on a
/// necklace is *Enchant Necklace - Deflection* (as the addon matches it).
const DEFENSE_WORDS: &[&str] = &["defense", "difesa", "deflect", "deviazione"];

fn stat_words(stat: &str) -> &'static [&'static str] {
    match stat {
        "agi" => &["agility", "agilità"],
        "str" => &["strength", "forza"],
        "stam" => &["stamina", "tempra", "vigore"],
        "int" => &["intellect", "intelletto"],
        "spi" => &["spirit", "spirito"],
        "stats" => &["stats", "statistiche"],
        "health" => &["health", "salute", "vita"],
        "mana" => &["mana"],
        "def" | "deflect" => DEFENSE_WORDS,
        "crusader" => &["crusader", "crociato"],
        "fiery" => &["fiery", "infuocat"],
        "sp" => &["spell power", "potere magico"],
        "heal" => &["healing", "guarigione", "curativ"],
        _ => &[],
    }
}

/// Whether an enchant's name is of `slot` and `stat`: the slot before the
/// dash (`Enchant Boots - …`), the stat after it.
fn name_matches(name: &str, slot: &str, stat: &str) -> bool {
    let lower = name.to_lowercase();
    let (head, tail) = lower.split_once(" - ").unwrap_or((lower.as_str(), lower.as_str()));
    let two_hand = slot_words("2h").iter().any(|w| head.contains(w));
    let slot_ok = slot_words(slot).iter().any(|w| head.contains(w)) && (slot == "2h" || !two_hand);
    slot_ok && stat_words(stat).iter().any(|w| tail.contains(w))
}

/// A slot and a stat in words: «Stivali · Agilità +7».
fn slot_text(settings: &Settings, slot: &str, stat: &str, number: u32) -> String {
    let slot = match slot {
        "boots" => tr(settings, "Stivali", "Boots"),
        "bracer" => tr(settings, "Bracciali", "Bracer"),
        "chest" => tr(settings, "Torso", "Chest"),
        "cloak" => tr(settings, "Mantello", "Cloak"),
        "gloves" => tr(settings, "Guanti", "Gloves"),
        "weapon" => tr(settings, "Arma", "Weapon"),
        "2h" => tr(settings, "Arma a due mani", "Two-hand weapon"),
        "necklace" => tr(settings, "Collana", "Necklace"),
        _ => tr(settings, "Scudo", "Shield"),
    };
    let stat = match stat {
        "agi" => tr(settings, "Agilità", "Agility"),
        "str" => tr(settings, "Forza", "Strength"),
        "stam" => tr(settings, "Tempra", "Stamina"),
        "int" => tr(settings, "Intelletto", "Intellect"),
        "spi" => tr(settings, "Spirito", "Spirit"),
        "stats" => tr(settings, "Statistiche", "Stats"),
        "health" => tr(settings, "Vita", "Health"),
        "mana" => "Mana".to_string(),
        "def" => tr(settings, "Difesa", "Defense"),
        "crusader" => tr(settings, "Crociato", "Crusader"),
        "sp" => tr(settings, "Potere magico", "Spell Power"),
        "heal" => tr(settings, "Potere curativo", "Healing Power"),
        "deflect" => tr(settings, "Deviazione", "Deflection"),
        _ => tr(settings, "Infuocato", "Fiery"),
    };
    if number > 0 {
        format!("{slot} · {stat} +{number}")
    } else {
        format!("{slot} · {stat}")
    }
}

/// The enchants the app knows: the recipe catalogue's (which make no item)
/// and the profession window's of each character (`effects`), by spell.
struct Enchants {
    catalogue: HashMap<u32, SkillRecipe>,
    /// The name of each spell: the client's (the character's language)
    /// first, else the catalogue's.
    names: HashMap<u32, String>,
    /// The spells each character knows, by its id.
    known: HashMap<String, HashSet<u32>>,
}

impl Enchants {
    /// The one enchant of a slot and a stat, when exactly one matches.
    fn by_slot(&self, slot: &str, stat: &str) -> Option<u32> {
        let mut found: Vec<u32> = self.names.iter().filter(|(_, n)| name_matches(n, slot, stat)).map(|(id, _)| *id).collect();
        found.extend(self.catalogue.values().filter(|r| name_matches(&r.name, slot, stat)).map(|r| r.spell_id));
        found.sort_unstable();
        found.dedup();
        match found.as_slice() {
            [one] => Some(*one),
            _ => None,
        }
    }
}

impl Engine {
    fn enchants(&self) -> Result<Enchants> {
        let db = self.db();
        let catalogue: HashMap<u32, SkillRecipe> = db.skill_recipes(Some("enchanting"))?.into_iter().filter(|r| r.product_id == 0).map(|r| (r.spell_id, r)).collect();
        let mut names: HashMap<u32, String> = catalogue.values().map(|r| (r.spell_id, r.name.clone())).collect();
        let mut known: HashMap<String, HashSet<u32>> = HashMap::new();
        for (character, e) in db.known_effects(None)? {
            names.insert(e.spell_id, e.name.clone());
            known.entry(character).or_default().insert(e.spell_id);
        }
        for c in db.characters()? {
            let spells: HashSet<u32> = c.known_recipes.iter().copied().collect();
            let recipes: HashSet<u32> = c.profile_recipes.iter().copied().collect();
            let mine = known.entry(c.id.clone()).or_default();
            for r in catalogue.values().filter(|r| r.is_known_by(&spells, &recipes)) {
                mine.insert(r.spell_id);
            }
        }
        Ok(Enchants { catalogue, names, known })
    }

    /// The name of a service in the ledger and on the page: the enchant's
    /// when its spell is known, else what the trade window said.
    pub(crate) fn service_name(settings: &Settings, names: &HashMap<u32, String>, s: &ServiceRecord) -> String {
        s.spell_id
            .and_then(|id| names.get(&id).cloned())
            .or_else(|| s.enchant.clone().filter(|e| !e.trim().is_empty()))
            .unwrap_or_else(|| tr(settings, "Servizio di incantamento", "Enchanting service"))
    }

    /// The services an import brought, by (character, the addon's id): a
    /// new one added, one kept updated in place when the save says more of
    /// it (the payment after, an item given as a tip, the player's
    /// correction), never twice; each in the ledger as income of its own
    /// kind, one line a service whose amount follows the money. The ones
    /// the player took off the addon's log go, with their ledger lines.
    /// Returns the services new to the app and the ledger entries new to
    /// it.
    pub(crate) fn keep_services(&self, services: &[ServiceRecord], removed: &[ServiceRemoval], effects: &[capital_savedvars::export::KnownEffect]) -> Result<(u32, u32)> {
        if services.is_empty() && removed.is_empty() {
            return Ok((0, 0));
        }
        let settings = self.settings()?;
        let mut names = self.enchants()?.names;
        for e in effects {
            names.entry(e.spell_id).or_insert_with(|| e.name.clone());
        }
        let mut db = self.db();
        let written = db.upsert_services(services, |s| Self::service_name(&settings, &names, s))?;
        db.remove_services(removed)?;
        Ok((written.new as u32, written.ledger_new as u32))
    }

    /// The Services page for `character_id` (every character's with
    /// `None`), with the formulas' prices of `market`.
    pub fn services_view(&self, market: &MarketKey, character_id: Option<&str>, now: Timestamp) -> Result<ServicesView> {
        let settings = self.settings()?;
        let enchants = self.enchants()?;
        let db = self.db();
        let characters = db.characters()?;
        let name_of = |id: &str| characters.iter().find(|c| c.id == id).map(|c| c.name.clone()).unwrap_or_else(|| id.to_string());
        let services = db.services(character_id, now - core::RECORD_SECS)?;
        let hours = db.demand(character_id, false, now - core::RECENT_SECS)?;
        let weeks = db.demand(character_id, true, now - core::RECORD_SECS)?;
        // Who has a record of its own, for the page's choice of character.
        let mut with_data: Vec<String> = db.services(None, now - core::RECORD_SECS)?.into_iter().map(|s| s.character_id).collect();
        with_data.extend(db.demand(None, true, now - core::RECORD_SECS)?.into_iter().map(|b| b.character_id));
        with_data.extend(db.demand(None, false, now - core::RECENT_SECS)?.into_iter().map(|b| b.character_id));
        with_data.sort();
        with_data.dedup();
        drop(db);

        let mut out = ServicesView {
            character_id: character_id.map(str::to_string),
            characters: with_data.iter().map(|id| ServiceCharacter { id: id.clone(), name: name_of(id) }).collect(),
            has_data: !services.is_empty() || !hours.is_empty() || !weeks.is_empty(),
            min_tip_services: core::MIN_TIP_SERVICES as u32,
            min_rate_requests: core::MIN_RATE_REQUESTS as u32,
            asked_min: core::ASKED_MIN_REQUESTS as u32,
            rarely_max: core::RARELY_MAX_REQUESTS as u32,
            rarely_hours: core::RARELY_MIN_LISTEN_HOURS as u32,
            min_funnel_requests: core::MIN_FUNNEL_REQUESTS as u32,
            ..Default::default()
        };
        out.characters.sort_by(|a, b| a.name.cmp(&b.name));

        // The own record.
        out.services = services.len() as u32;
        out.received = services.iter().map(|s| s.money).sum();
        out.items_value = services.iter().filter_map(|s| s.items_value).sum();
        out.items_services = services.iter().filter(|s| s.items_value.is_some()).count() as u32;
        let tips: Vec<i64> = services.iter().filter_map(|s| s.tip).collect();
        out.tips_counted = tips.len() as u32;
        out.median_tip = core::median_tip(&tips);
        out.client_services = services.iter().filter(|s| s.mats == "client").count() as u32;
        out.client_share = (!services.is_empty()).then(|| f64::from(out.client_services) / services.len() as f64);
        // What came in: the money and the items given as a tip.
        let came = |s: &ServiceRecord| s.money + s.items_value.unwrap_or(0);
        let valued: Vec<(i64, i64)> = services.iter().filter_map(|s| Some((came(s), own_part(s.own_value, &s.mats)?))).collect();
        let costed: Vec<(i64, i64)> = services.iter().filter_map(|s| Some((came(s), own_part(s.own_cost, &s.mats)?))).collect();
        out.own_value = valued.iter().map(|x| x.1).sum();
        out.own_value_services = valued.len() as u32;
        out.own_cost = costed.iter().map(|x| x.1).sum();
        out.own_cost_services = costed.len() as u32;
        out.profit_at_value = (!valued.is_empty()).then(|| valued.iter().map(|(m, v)| m - v).sum());
        out.profit_at_cost = (!costed.is_empty()).then(|| costed.iter().map(|(m, c)| m - c).sum());
        out.recent = services
            .iter()
            .rev()
            .take(RECENT_SHOWN)
            .map(|s| ServiceLine {
                id: s.id.clone(),
                at: s.at,
                character: name_of(&s.character_id),
                spell_id: s.spell_id,
                enchant: match (s.spell_id.and_then(|id| enchants.names.get(&id)), &s.enchant) {
                    (Some(n), _) => n.clone(),
                    (None, Some(e)) if !e.trim().is_empty() => e.clone(),
                    _ => tr(&settings, "non letto", "not read"),
                },
                money: s.money,
                items_value: s.items_value,
                tip: s.tip,
                own_value: own_part(s.own_value, &s.mats),
                own_cost: own_part(s.own_cost, &s.mats),
                profit_at_value: own_part(s.own_value, &s.mats).map(|v| came(s) - v),
                profit_at_cost: own_part(s.own_cost, &s.mats).map(|c| came(s) - c),
                mats: s.mats.clone(),
                fixed: s.fixed,
            })
            .collect();

        // The listening.
        let listened = |b: &[DemandBucket]| b.iter().map(|x| x.listen_secs).sum::<i64>() as f64 / 3_600.0;
        out.listen_hours = listened(&hours);
        out.listen_hours_weeks = listened(&weeks);
        out.generic = hours.iter().map(|b| b.generic).sum();
        out.unread = hours.iter().map(|b| b.unread).sum();
        out.generic_weeks = weeks.iter().map(|b| b.generic).sum();
        out.unread_weeks = weeks.iter().map(|b| b.unread).sum();
        // From the requests to the services: prepared replies are never
        // counted as sent.
        let f = core::funnel(&hours.iter().collect::<Vec<_>>());
        out.funnel = ServiceFunnel {
            requests: f.requests,
            prepared: f.prepared,
            sent: f.sent,
            opened: f.opened,
            completed: f.completed,
            sent_share: f.share(f.sent),
            opened_share: f.share(f.opened),
            completed_share: f.share(f.completed),
        };

        // Each enchant asked for: a slot and a stat that match one enchant
        // of the catalogue count as that enchant.
        let resolve = |k: &DemandKey| -> DemandKey {
            match k {
                DemandKey::Slot { slot, stat, .. } => enchants.by_slot(slot, stat).map(DemandKey::Spell).unwrap_or_else(|| k.clone()),
                _ => k.clone(),
            }
        };
        let mut recent: BTreeMap<DemandKey, u64> = BTreeMap::new();
        for (k, n) in core::asks_by_key(&hours.iter().collect::<Vec<_>>()) {
            *recent.entry(resolve(&k)).or_insert(0) += n;
        }
        let mut long: BTreeMap<DemandKey, u64> = BTreeMap::new();
        for (k, n) in core::asks_by_key(&weeks.iter().collect::<Vec<_>>()) {
            *long.entry(resolve(&k)).or_insert(0) += n;
        }
        // The characters that heard an ask for an enchant they know.
        let mut heard_known: HashMap<u32, HashSet<String>> = HashMap::new();
        for b in hours.iter().chain(weeks.iter()) {
            for (spell, _) in &b.known {
                heard_known.entry(*spell).or_default().insert(b.character_id.clone());
            }
        }
        let formulas = FormulaBook::new(self, market, &settings)?;
        let mut keys: Vec<DemandKey> = recent.keys().chain(long.keys()).cloned().collect();
        keys.sort();
        keys.dedup();
        for key in keys {
            let requests = recent.get(&key).copied().unwrap_or(0);
            let spell = match &key {
                DemandKey::Spell(id) => Some(*id),
                _ => None,
            };
            let mut known_by: Vec<String> = match spell {
                Some(id) => {
                    let mut who: HashSet<String> = enchants.known.iter().filter(|(_, k)| k.contains(&id)).map(|(c, _)| c.clone()).collect();
                    who.extend(heard_known.get(&id).cloned().unwrap_or_default());
                    who.iter().filter(|c| characters.iter().any(|x| &x.id == *c)).map(|c| name_of(c)).collect()
                }
                None => Vec::new(),
            };
            known_by.sort();
            let name = match &key {
                DemandKey::Spell(id) => enchants.names.get(id).cloned().unwrap_or_else(|| trf(&settings, "Incantamento {id}", "Enchant {id}", &[("id", id)])),
                DemandKey::Slot { slot, stat, number } => slot_text(&settings, slot, stat, *number),
                DemandKey::Other => tr(&settings, "Altro incantamento", "Another enchant"),
            };
            let rate = core::rate(requests, out.listen_hours);
            let verdict = match key {
                DemandKey::Other => None,
                _ => core::verdict(requests, out.listen_hours, !known_by.is_empty()),
            };
            out.requests.push(DemandLine {
                key: key.as_key(),
                spell_id: spell,
                name,
                resolved: spell.is_some(),
                requests,
                requests_weeks: long.get(&key).copied().unwrap_or(0),
                per_hour: rate.map(|r| r.per_hour),
                rate_low: rate.map(|r| r.low),
                rate_high: rate.map(|r| r.high),
                formula: spell.filter(|_| known_by.is_empty()).and_then(|id| formulas.source(self, &settings, id, &enchants)),
                known_by,
                verdict: verdict.map(|v| v.as_str().to_string()),
            });
        }
        out.requests.sort_by(|a, b| b.requests.cmp(&a.requests).then(b.requests_weeks.cmp(&a.requests_weeks)).then(a.name.cmp(&b.name)));
        Ok(out)
    }
}

/// What the formulas' prices rest on: the house's prices, the merchants
/// the addon saw (and where it noted them), the world catalogue's
/// merchants and trainers, the trainers' windows read in game and the
/// client's own words of where a recipe comes from.
struct FormulaBook {
    book: Option<std::sync::Arc<capital_core::pricing::PriceBook>>,
    faction: Option<&'static str>,
    seen: Vec<capital_core::merchant::MerchantOffer>,
    world: HashMap<u32, capital_core::world::CatalogueMerchant>,
    places: Vec<capital_core::routes::NotedPlace>,
    zones: HashMap<u32, String>,
    trained: HashMap<u32, capital_core::leveling::TrainerFact>,
    texts: HashMap<u32, String>,
}

impl FormulaBook {
    fn new(e: &Engine, market: &MarketKey, settings: &Settings) -> Result<FormulaBook> {
        let zones = e.zone_names()?;
        let texts = e.recipe_sources()?;
        let db = e.db();
        let book = book_for(&db, settings, market)?.map(|(_, b)| b);
        let lines = db.trainer_lines("enchanting")?;
        let trained = if lines.is_empty() { HashMap::new() } else { capital_core::leveling::trainer_facts(&db.skill_recipes(Some("enchanting"))?, &lines, "enchanting") };
        let faction = match market.house {
            House::Alliance => Some("alliance"),
            House::Horde => Some("horde"),
            House::Neutral => None,
        };
        Ok(FormulaBook { book, faction, seen: db.merchant_offers()?, world: db.world_merchants()?, places: db.places(None)?, zones, trained, texts })
    }

    /// A side this house's characters can buy from (none said: any).
    fn side_ok(&self, side: Option<&str>) -> bool {
        match (self.faction, side.filter(|s| !s.is_empty())) {
            (Some(f), Some(s)) => s.eq_ignore_ascii_case(f),
            _ => true,
        }
    }

    /// Where the formula of `spell` is found and its cheapest gold price.
    fn source(&self, e: &Engine, settings: &Settings, spell: u32, enchants: &Enchants) -> Option<FormulaSource> {
        let recipe = enchants.catalogue.get(&spell);
        let items: Vec<u32> = recipe.map(|r| r.taught_by.clone()).unwrap_or_default();
        let db = e.db();
        let item_name = |id: u32| db.item(id).ok().flatten().map(|i| i.name).filter(|n| !n.is_empty()).unwrap_or_else(|| format!("#{id}"));
        // Gold sources: (kind, price, place).
        let mut gold: Vec<(&'static str, i64, String)> = Vec::new();
        let mut favor: Option<(u32, String)> = None;
        let mut taught_by: Option<u32> = None;
        for &item in &items {
            if let Some(q) = self.book.as_ref().and_then(|b| b.quote(item)).filter(|q| q.quantity > 0 && q.min_buyout > 0) {
                gold.push(("auction", q.min_buyout, tr(settings, "all'asta", "at auction")));
                taught_by.get_or_insert(item);
            }
            for o in self.seen.iter().filter(|o| o.item_id == item && o.available != Some(0) && self.side_ok(o.faction.as_deref())) {
                let who = match self.places.iter().find(|p| p.npc_id == Some(o.npc_id)).map(|p| p.zone.as_str()).filter(|z| !z.is_empty()) {
                    Some(zone) => format!("{} ({zone})", o.merchant),
                    None => o.merchant.clone(),
                };
                if let Some(cost) = o.favor.filter(|f| *f > 0) {
                    if favor.as_ref().map_or(true, |(f, _)| cost < *f) {
                        favor = Some((cost, who));
                    }
                } else if let Some(price) = o.price.filter(|p| *p > 0) {
                    gold.push(("merchant", price / i64::from(o.stack.max(1)), who));
                }
                taught_by.get_or_insert(item);
            }
            for o in db.world_offers(Some(item)).unwrap_or_default() {
                let Some(m) = self.world.get(&o.npc_id).filter(|m| self.side_ok(m.side.as_deref())) else { continue };
                let Some((_, price)) = o.price_at(None) else { continue };
                let place = crate::world::merchant_place(&self.zones, m);
                let who = if place.is_empty() { m.name.clone() } else { format!("{} ({place})", m.name) };
                gold.push(("merchant", (price + i64::from(o.stack.max(1)) - 1) / i64::from(o.stack.max(1)), who));
                taught_by.get_or_insert(item);
            }
        }
        // A trainer: the world catalogue's, or a trainer's window read in game.
        for (t, s) in db.world_trainers_teaching(&[spell]).unwrap_or_default() {
            if !self.side_ok(t.side.as_deref()) {
                continue;
            }
            let place = match (t.map_id, t.x, t.y) {
                (Some(map), Some(x), Some(y)) => format!("{} ({} {x:.1}, {y:.1})", t.name, crate::world::zone_name(&self.zones, map)),
                _ => t.name.clone(),
            };
            match s.cost.filter(|c| *c > 0) {
                Some(cost) => gold.push(("trainer", cost, place)),
                None => gold.push(("trainer", 0, place)),
            }
        }
        if let Some(fact) = self.trained.get(&spell) {
            let place = trf(settings, "istruttore, da abilità {skill}", "trainer, from skill {skill}", &[("skill", &fact.skill)]);
            gold.push(("trainer", fact.cost.unwrap_or(0), place));
        }
        let item = taught_by.or_else(|| items.first().copied());
        let item_label = item.map(item_name);
        drop(db);
        let text = self.texts.get(&spell).cloned();
        if gold.is_empty() && favor.is_none() && text.is_none() && items.is_empty() {
            return recipe.map(|_| FormulaSource { source: "none".into(), place: tr(settings, "fonte non nota", "source not known"), ..Default::default() });
        }
        // The cheapest gold price; on a tie a trainer (nothing to buy),
        // then a merchant (the same price tomorrow), then the auction.
        let rank = |k: &str| match k {
            "trainer" => 0,
            "merchant" => 1,
            _ => 2,
        };
        gold.sort_by(|a, b| {
            let price = |p: i64| if p > 0 { p } else { i64::MAX };
            price(a.1).cmp(&price(b.1)).then(rank(a.0).cmp(&rank(b.0)))
        });
        let word = |k: &str, price: i64, place: &str| -> String {
            let at = if price > 0 { coins(&settings.language, price) } else { tr(settings, "prezzo non noto", "price not known") };
            match k {
                "auction" => format!("{at} {place}"),
                "trainer" => format!("{} {place}: {at}", tr(settings, "Istruttore:", "Trainer:")),
                _ => format!("{} {place}: {at}", tr(settings, "Mercante:", "Merchant:")),
            }
        };
        let mut sources: Vec<String> = Vec::new();
        for line in gold.iter().map(|(k, p, w)| word(k, *p, w)) {
            if !sources.contains(&line) {
                sources.push(line);
            }
        }
        if let Some((cost, who)) = &favor {
            sources.push(format!("{} {cost} ({who})", tr(settings, "A Favore:", "For Favor:")));
        }
        if let Some(t) = &text {
            sources.push(format!("{} {t}", tr(settings, "Il gioco dice:", "The game says:")));
        }
        let (source, price, place) = match (gold.first(), &favor, &text) {
            (Some((k, p, w)), _, _) => (k.to_string(), Some(*p).filter(|p| *p > 0), w.clone()),
            (None, Some((cost, who)), _) => ("favor".to_string(), None, format!("{} {cost} · {who}", tr(settings, "Favore", "Favor"))),
            (None, None, Some(t)) => ("game".to_string(), None, t.clone()),
            _ => ("none".to_string(), None, tr(settings, "fonte non nota", "source not known")),
        };
        Some(FormulaSource { item_id: item, item_name: item_label, price, source, place, sources })
    }
}

// ------------------------------------------------------------------ demo

/// The demo's enchants (invented): spell, name, the formula item that
/// teaches it (none: a trainer), whether the demo character knows it.
const DEMO_ENCHANTS: [(u32, &str, Option<u32>, bool); 5] = [
    (990_901, "Enchant Bracer - Moonlit Stamina (demo)", None, true),
    (990_902, "Enchant Cloak - Ember Ward (demo)", None, true),
    (990_903, "Enchant Boots - Lesser Agility (demo)", None, false),
    (990_904, "Enchant Weapon - Starfire (demo)", Some(900_031), false),
    (990_905, "Enchant Chest - Greater Stats (demo)", Some(900_032), false),
];

/// What the demo character heard asked in its last four weeks of
/// listening: the enchants it knows by spell, the others by the addon's
/// key (a slot and a stat that match one demo enchant, one that matches
/// none, an ask the addon could not place).
const DEMO_ASKS: [(&str, u64); 7] = [("k:990901", 34), ("k:990902", 9), ("spell:990904", 15), ("boots:agi:7", 12), ("shield:stam:0", 5), ("other:0:0", 3), ("spell:990905", 2)];

/// The demo character's services: days ago, spell, money, whose
/// materials, what its own were worth then and what it paid for them (one
/// not known), the value of an item given as a tip (one), the tip.
const DEMO_SERVICES: [(i64, u32, i64, &str, Option<i64>, Option<i64>, Option<i64>, i64); 14] = [
    (2, 990_901, 5_000, "client", None, None, None, 5_000),
    (3, 990_902, 15_000, "own", Some(9_500), Some(7_800), None, 5_500),
    (5, 990_901, 3_000, "client", None, None, None, 3_000),
    (6, 990_901, 8_000, "client", None, None, None, 8_000),
    (9, 990_902, 12_000, "mixed", Some(4_200), Some(3_600), None, 7_800),
    (11, 990_901, 5_000, "client", None, None, None, 5_000),
    (13, 990_902, 20_000, "own", Some(9_800), None, None, 10_200),
    (16, 990_901, 2_000, "client", None, None, Some(1_500), 3_500),
    (19, 990_901, 6_000, "client", None, None, None, 6_000),
    (23, 990_902, 10_000, "own", Some(9_900), Some(8_100), None, 100),
    (27, 990_901, 5_000, "client", None, None, None, 5_000),
    (33, 990_901, 4_000, "client", None, None, None, 4_000),
    (40, 990_902, 15_000, "own", Some(9_000), Some(7_400), None, 6_000),
    (52, 990_901, 0, "client", None, None, None, 0),
];

/// What came of the asks in those four weeks: replies prepared, sent,
/// trades opened, services completed for a requester.
const DEMO_FUNNEL: [u64; 4] = [40, 28, 14, 9];

impl Engine {
    /// The demo character as an enchanter (invented): its enchants, two
    /// formulas, its services (in the ledger too) and four weeks of
    /// listening with the asks heard, eight older weeks in the weekly
    /// totals. Called after the demo's world catalogue, which has the
    /// trainer of one enchant and a merchant of one formula.
    pub(crate) fn seed_demo_services(&self, character_id: &str, now: Timestamp) -> Result<()> {
        use capital_core::item::{ItemInfo, Quality};
        use capital_core::recipe::Reagent;
        use capital_core::services::{HOUR, WEEK};
        use capital_core::DAY;
        let essence = |n: u32| vec![Reagent { item_id: 900_010, quantity: n }];
        {
            let mut db = self.db();
            let mut skills = db.skill_recipes(None)?;
            for (i, (spell, name, formula, _)) in DEMO_ENCHANTS.iter().enumerate() {
                skills.push(SkillRecipe {
                    spell_id: *spell,
                    recipe_id: None,
                    name: name.to_string(),
                    profession: "enchanting".into(),
                    product_id: 0,
                    yield_min: 1,
                    yield_max: 1,
                    reagents: essence(1 + i as u32 % 3),
                    taught_by: formula.iter().copied().collect(),
                    learn: formula.map(|_| 200),
                    yellow: 160 + 20 * i as u32,
                    grey: 200 + 20 * i as u32,
                    cooldown_secs: None,
                });
            }
            db.replace_skill_recipes(&skills, now)?;
            let formula = |id: u32, name: &str| {
                let mut i = ItemInfo::named(id, name);
                i.quality = Some(Quality::Uncommon);
                i.class_name = Some("Recipe".into());
                i
            };
            db.upsert_items(&[formula(900_031, "Formula: Enchant Weapon - Starfire (demo)"), formula(900_032, "Formula: Enchant Chest - Greater Stats (demo)")], now)?;
            let known: Vec<capital_savedvars::export::KnownEffect> = DEMO_ENCHANTS
                .iter()
                .enumerate()
                .filter(|(_, e)| e.3)
                .map(|(i, (spell, name, _, _))| capital_savedvars::export::KnownEffect { spell_id: *spell, name: name.to_string(), profession: Some("Enchanting".into()), reagents: essence(1 + i as u32 % 3) })
                .collect();
            db.put_known_effects(character_id, &known, now)?;
        }
        let services: Vec<ServiceRecord> = DEMO_SERVICES
            .iter()
            .map(|(days, spell, money, mats, own, cost, items, tip)| {
                let at = (now.div_euclid(DAY) - days) * DAY + 20 * HOUR + 600;
                ServiceRecord {
                    character_id: character_id.to_string(),
                    id: core::derived_id(at, Some(*spell)),
                    at,
                    spell_id: Some(*spell),
                    enchant: None,
                    money: *money,
                    received: if *mats == "own" { Vec::new() } else { vec![(900_010, 1)] },
                    mats: mats.to_string(),
                    own_value: *own,
                    own_cost: *cost,
                    tip: Some(*tip),
                    tip_items: items.map(|_| vec![(900_011, 1)]).unwrap_or_default(),
                    items_value: *items,
                    updated: items.map(|_| at + 300),
                    fixed: false,
                }
            })
            .collect();
        self.keep_services(&services, &[], &[])?;
        // Two evenings' hours a day for four weeks, one day in five away:
        // every ask spread over them.
        let mut hours: Vec<DemandBucket> = (1..=28i64)
            .filter(|d| d % 5 != 0)
            .flat_map(|d| {
                let day = (now.div_euclid(DAY) - d) * DAY;
                [(day + 19 * HOUR, 3_600), (day + 20 * HOUR, 1_800 + (d % 3) * 600)]
            })
            .enumerate()
            .map(|(i, (start, listen))| DemandBucket {
                character_id: character_id.to_string(),
                weekly: false,
                start,
                listen_secs: listen,
                generic: 1 + u64::from(i % 3 == 0),
                unread: u64::from(i % 2 == 0),
                ..Default::default()
            })
            .collect();
        let n = hours.len();
        for (k, (key, asks)) in DEMO_ASKS.iter().enumerate() {
            for j in 0..*asks as usize {
                let b = &mut hours[(j * 37 + k * 11) % n];
                match key.strip_prefix("k:").and_then(|s| s.parse::<u32>().ok()) {
                    Some(spell) => match b.known.iter_mut().find(|x| x.0 == spell) {
                        Some(x) => x.1 += 1,
                        None => b.known.push((spell, 1)),
                    },
                    None => match b.unknown.iter_mut().find(|x| x.0 == *key) {
                        Some(x) => x.1 += 1,
                        None => b.unknown.push((key.to_string(), 1)),
                    },
                }
            }
        }
        for (k, total) in DEMO_FUNNEL.iter().enumerate() {
            for j in 0..*total as usize {
                let b = &mut hours[(j * 29 + k * 7) % n];
                match k {
                    0 => b.prepared += 1,
                    1 => b.sent += 1,
                    2 => b.opened += 1,
                    _ => b.completed += 1,
                }
            }
        }
        // The weeks: those hours added up, and eight older weeks.
        let mut weeks: BTreeMap<i64, DemandBucket> = BTreeMap::new();
        for h in &hours {
            let w = weeks.entry(h.start.div_euclid(WEEK) * WEEK).or_insert_with(|| DemandBucket { character_id: character_id.to_string(), weekly: true, start: h.start.div_euclid(WEEK) * WEEK, ..Default::default() });
            w.listen_secs += h.listen_secs;
            w.generic += h.generic;
            w.unread += h.unread;
            w.prepared += h.prepared;
            w.sent += h.sent;
            w.opened += h.opened;
            w.completed += h.completed;
            for (spell, n) in &h.known {
                match w.known.iter_mut().find(|x| x.0 == *spell) {
                    Some(x) => x.1 += n,
                    None => w.known.push((*spell, *n)),
                }
            }
            for (key, n) in &h.unknown {
                match w.unknown.iter_mut().find(|x| &x.0 == key) {
                    Some(x) => x.1 += n,
                    None => w.unknown.push((key.clone(), *n)),
                }
            }
        }
        let this_week = now.div_euclid(WEEK) * WEEK;
        for back in 5..=12 {
            let start = this_week - back * WEEK;
            weeks.entry(start).or_insert_with(|| DemandBucket {
                character_id: character_id.to_string(),
                weekly: true,
                start,
                listen_secs: 5 * HOUR,
                generic: 4,
                unread: 2,
                known: vec![(990_901, 6), (990_902, 2)],
                unknown: vec![("boots:agi:7".into(), 2), ("spell:990904".into(), 3)],
                prepared: 3,
                sent: 2,
                opened: 1,
                completed: 1,
            });
        }
        let mut all: Vec<DemandBucket> = hours;
        all.extend(weeks.into_values());
        self.db().put_demand(&all)?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use capital_core::ledger::EntryKind;
    use capital_core::DAY;
    use capital_sources::http::MockClient;

    use super::*;

    const NOW: i64 = 1_796_400_000;

    fn english(e: &Engine) {
        let mut s = e.settings().unwrap();
        s.language = "en".into();
        e.save_settings(&s).unwrap();
    }

    fn line<'a>(v: &'a ServicesView, key: &str) -> &'a DemandLine {
        v.requests.iter().find(|l| l.key == key).unwrap_or_else(|| panic!("{key}: {:?}", v.requests.iter().map(|l| &l.key).collect::<Vec<_>>()))
    }

    #[test]
    fn the_demo_shows_a_record_the_requests_and_the_three_verdicts() {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        e.seed_demo(NOW).unwrap();
        english(&e);
        let m = e.active_market().unwrap();
        let v = e.services_view(&m, None, NOW).unwrap();
        assert!(v.has_data);
        assert_eq!(v.characters, vec![ServiceCharacter { id: "demo-liraen".into(), name: "Liraen (demo)".into() }]);
        // The own record: 14 services, their money, the median of 14 tips,
        // 9 made with the client's materials, the newest first.
        assert_eq!((v.services, v.received, v.tips_counted, v.median_tip), (14, DEMO_SERVICES.iter().map(|s| s.2).sum::<i64>(), 14, Some(5_000)));
        assert_eq!(v.client_services, 9);
        assert!((v.client_share.unwrap() - 9.0 / 14.0).abs() < 1e-9);
        // One paid with an item too: its value apart from the money.
        assert_eq!((v.items_value, v.items_services), (1_500, 1));
        let tipped = v.recent.iter().find(|s| s.items_value.is_some()).unwrap();
        assert_eq!((tipped.money, tipped.items_value, tipped.tip, tipped.profit_at_value), (2_000, Some(1_500), Some(3_500), Some(3_500)), "the tip and the profit with the item");
        // The own materials: their value then on every service (none used
        // with the client's), what was paid for them on 13 of 14 (one not
        // known), and the money and the items less each over the same
        // services.
        let value: i64 = DEMO_SERVICES.iter().filter_map(|s| s.4).sum();
        let cost: i64 = DEMO_SERVICES.iter().filter_map(|s| s.5).sum();
        assert_eq!((v.own_value, v.own_value_services, v.own_cost, v.own_cost_services), (value, 14, cost, 13));
        assert_eq!(v.profit_at_value, Some(v.received + 1_500 - value));
        assert_eq!(v.profit_at_cost, Some(v.received + 1_500 - 20_000 - cost), "the service whose cost is not known left out");
        let own = v.recent.iter().find(|s| s.mats == "own").unwrap();
        assert_eq!((own.own_value, own.own_cost, own.profit_at_value, own.profit_at_cost), (Some(9_500), Some(7_800), Some(5_500), Some(7_200)));
        let unknown = v.recent.iter().find(|s| s.money == 20_000).unwrap();
        assert_eq!((unknown.own_cost, unknown.profit_at_cost), (None, None));
        let client = &v.recent[0];
        assert_eq!((client.own_value, client.own_cost, client.profit_at_cost), (Some(0), Some(0), Some(client.money)));
        // From the requests to the services, prepared replies apart.
        let asks: u64 = DEMO_ASKS.iter().map(|a| a.1).sum();
        let f = &v.funnel;
        assert_eq!((f.requests, f.prepared, f.sent, f.opened, f.completed), (asks + v.generic, 40, 28, 14, 9));
        assert_eq!(f.sent_share, Some(28.0 / f.requests as f64));
        assert!(f.opened_share.is_some() && f.completed_share.is_some());
        assert_eq!(v.recent.len(), 14);
        assert!(v.recent.windows(2).all(|w| w[0].at >= w[1].at), "newest first");
        assert_eq!((v.recent[0].enchant.as_str(), v.recent[0].mats.as_str(), v.recent[0].character.as_str()), ("Enchant Bracer - Moonlit Stamina (demo)", "client", "Liraen (demo)"));
        // The listening: enough hours for "rarely asked for".
        assert!(v.listen_hours >= f64::from(v.rarely_hours) && v.listen_hours < 60.0, "{}", v.listen_hours);
        assert!(v.listen_hours_weeks > v.listen_hours);
        assert!(v.generic > 0 && v.unread > 0 && v.generic_weeks >= v.generic && v.unread_weeks >= v.unread);
        // Known and asked often: a rate with its interval, no verdict, no formula.
        let bracer = line(&v, "spell:990901");
        assert_eq!((bracer.requests, bracer.known_by.clone(), bracer.verdict.clone(), bracer.formula.clone()), (34, vec!["Liraen (demo)".to_string()], None, None));
        let (low, rate, high) = (bracer.rate_low.unwrap(), bracer.per_hour.unwrap(), bracer.rate_high.unwrap());
        assert!(low < rate && rate < high && (rate - 34.0 / v.listen_hours).abs() < 1e-9);
        assert!(bracer.requests_weeks > bracer.requests, "the weekly totals reach further back");
        // Known, under 30 requests: the count only.
        let cloak = line(&v, "spell:990902");
        assert_eq!((cloak.requests, cloak.per_hour, cloak.verdict.clone()), (9, None, None));
        // Asked for and not known, its formula at a merchant of the catalogue.
        let weapon = line(&v, "spell:990904");
        assert_eq!((weapon.requests, weapon.verdict.as_deref(), weapon.known_by.len()), (15, Some("asked_unknown"), 0));
        let f = weapon.formula.as_ref().unwrap();
        assert_eq!((f.source.as_str(), f.price, f.item_id, f.item_name.as_deref()), ("merchant", Some(45_000), Some(900_031), Some("Formula: Enchant Weapon - Starfire (demo)")));
        assert!(f.place.starts_with("Quartermaster Brin (demo) ("), "{}", f.place);
        // A slot and a stat that match one enchant count as it; a trainer teaches it.
        let boots = line(&v, "spell:990903");
        assert_eq!((boots.name.as_str(), boots.requests, boots.resolved, boots.verdict.as_deref()), ("Enchant Boots - Lesser Agility (demo)", 12, true, Some("asked_unknown")));
        let f = boots.formula.as_ref().unwrap();
        assert_eq!((f.source.as_str(), f.price, f.item_id), ("trainer", Some(12_000), None));
        assert!(f.place.starts_with("Enchanter Maeve (demo) ("), "{}", f.place);
        // Rarely asked for in enough listening; its formula's source not known.
        let chest = line(&v, "spell:990905");
        assert_eq!((chest.requests, chest.verdict.as_deref()), (2, Some("rarely")));
        let f = chest.formula.as_ref().unwrap();
        assert_eq!((f.source.as_str(), f.price, f.place.as_str(), f.item_name.as_deref()), ("none", None, "source not known", Some("Formula: Enchant Chest - Greater Stats (demo)")));
        // A slot and a stat that match nothing: said in words.
        let shield = line(&v, "shield:stam:0");
        assert_eq!((shield.name.as_str(), shield.resolved, shield.requests, shield.verdict.as_deref(), shield.formula.is_none()), ("Shield · Stamina", false, 5, Some("not_enough"), true));
        let other = line(&v, "other:0:0");
        assert_eq!((other.name.as_str(), other.verdict.clone()), ("Another enchant", None));
        // The most asked first.
        assert!(v.requests.windows(2).all(|w| w[0].requests >= w[1].requests));
        // In the ledger, once each, as services.
        let services: Vec<_> = e.ledger_entries(0, NOW).unwrap().into_iter().filter(|l| l.kind == EntryKind::Service).collect();
        assert_eq!(services.len(), 14);
        assert!(services.iter().all(|l| l.item_id.is_none() && l.counterparty.is_none() && l.amount >= 0));
        // One character asked for: the same.
        assert_eq!(e.services_view(&m, Some("demo-liraen"), NOW).unwrap().services, 14);
        let nobody = e.services_view(&m, Some("nobody"), NOW).unwrap();
        assert!(!nobody.has_data && nobody.requests.is_empty() && nobody.median_tip.is_none());
    }

    /// A save written for this test: two services (one from the future),
    /// an hour and a week of listening.
    fn save(now: i64, generic: u32) -> String {
        let hour = (now - 2 * 3_600).div_euclid(3_600) * 3_600;
        let week = now.div_euclid(capital_core::services::WEEK) * capital_core::services::WEEK;
        format!(
            r#"AzerothCapitalDB = {{ schema = 2, characters = {{ ["Player-1-0000000A"] = {{ guid = "Player-1-0000000A", name = "Mira", faction = "Alliance", region = "eu", ruleset = "normal",
                level = 40, money = 1000, updated = {now}, recipes = {{ [13935] = true }},
                services = {{ {{ at = {a}, s = 13935, e = "Agility +7", m = 50000, mats = "client", t = 50000 }},
                              {{ at = {b}, e = "Fiery Weapon", m = 120000, mats = "own", v = 90000, c = 70000, t = 30000 }},
                              {{ at = {future}, s = 13935, m = 1 }} }},
                demand = {{ v = 1, h = {{ [{hour}] = {{ l = 1800, g = {generic}, u = 1, k = {{ [13935] = 2 }}, x = {{ ["spell:20034"] = 3, ["boots:agi:7"] = 1 }}, p = 3, s = 2, o = 1, c = 1 }},
                                         [{old}] = {{ l = 3600, g = 9 }} }},
                                  w = {{ [{week}] = {{ l = 1800, g = {generic}, k = {{ [13935] = 2 }}, x = {{ ["spell:20034"] = 3 }} }} }} }} }} }},
              effects = {{ [13935] = {{ name = "Enchant Boots - Agility", prof = "Enchanting", r = {{ {{ 11083, 4 }} }} }} }} }}"#,
            a = now - 3 * DAY,
            b = now - DAY,
            future = now + 30 * DAY,
            old = (now - 40 * DAY).div_euclid(3_600) * 3_600,
        )
    }

    #[test]
    fn an_import_keeps_each_service_once_in_the_ledger_and_the_listening_by_hour() {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        english(&e);
        let r = e.import_saved_variables(&save(NOW, 2), NOW).unwrap();
        assert_eq!((r.services, r.ledger_new), (2, 2), "the service from the future left out");
        let again = e.import_saved_variables(&save(NOW, 2), NOW).unwrap();
        assert_eq!((again.services, again.ledger_new), (0, 0), "read again: nothing twice");
        // In the ledger: income of its own kind, under the enchant's name.
        let ledger = e.ledger_entries(0, NOW).unwrap();
        let mut names: Vec<(&str, i64)> = ledger.iter().filter(|l| l.kind == EntryKind::Service).map(|l| (l.item_name.as_str(), l.amount)).collect();
        names.sort();
        assert_eq!(names, vec![("Enchant Boots - Agility", 50_000), ("Fiery Weapon", 120_000)]);
        let pnl = e.profit_and_loss(0, NOW).unwrap();
        assert_eq!(pnl.income, 170_000, "the money counted once");
        // The hour grew in a later save: replaced, not added.
        e.import_saved_variables(&save(NOW, 5), NOW).unwrap();
        let m = e.active_market().unwrap();
        let v = e.services_view(&m, None, NOW).unwrap();
        assert_eq!((v.generic, v.unread, v.generic_weeks), (5, 1, 5), "an hour older than 30 days not kept");
        assert!((v.listen_hours - 0.5).abs() < 1e-9);
        assert_eq!((v.services, v.median_tip, v.tips_counted), (2, None, 2), "no median under 10 services");
        assert_eq!((v.funnel.requests, v.funnel.prepared, v.funnel.sent, v.funnel.opened, v.funnel.completed), (11, 3, 2, 1, 1));
        assert_eq!(v.funnel.sent_share, Some(2.0 / 11.0));
        assert_eq!((v.recent[0].own_value, v.recent[0].own_cost, v.recent[0].profit_at_cost), (Some(90_000), Some(70_000), Some(50_000)));
        assert_eq!((v.own_cost_services, v.profit_at_cost), (2, Some(100_000)), "the client's materials: nothing of your own");
        assert_eq!(v.recent[0].enchant, "Fiery Weapon", "what the trade window said, when the spell is not told");
        assert_eq!(v.recent[1].enchant, "Enchant Boots - Agility");
        // The character knows 13935: asked for, no verdict; 20034 is not
        // known: three asks in half an hour, not enough listening.
        let boots = line(&v, "spell:13935");
        assert_eq!((boots.requests, boots.known_by.clone(), boots.verdict.clone()), (3, vec!["Mira".to_string()], None), "the slot and stat match the enchant it knows");
        let crusader = line(&v, "spell:20034");
        assert_eq!((crusader.requests, crusader.requests_weeks, crusader.verdict.as_deref(), crusader.name.as_str()), (3, 3, Some("not_enough"), "Enchant 20034"));
        // Retention: past 30 days the hour goes, the services stay.
        e.maintenance(NOW + 31 * DAY).unwrap();
        let later = e.services_view(&m, None, NOW + 31 * DAY).unwrap();
        assert_eq!((later.listen_hours, later.services), (0.0, 2));
    }

    /// A save of one character with `services` and `removed` written as
    /// the addon writes them (synthetic text written for this test).
    fn services_save(now: i64, services: &str, removed: &str) -> String {
        format!(
            r#"AzerothCapitalDB = {{ schema = 2, characters = {{ ["Player-1-0000000A"] = {{ guid = "Player-1-0000000A", name = "Mira", faction = "Alliance", region = "eu", ruleset = "normal",
                level = 40, money = 1000, updated = {now}, services = {{ {services} }}, servicesRemoved = {{ {removed} }} }} }} }}"#
        )
    }

    fn service_lines(e: &Engine) -> Vec<capital_core::ledger::LedgerEntry> {
        e.ledger_entries(0, NOW).unwrap().into_iter().filter(|l| l.kind == EntryKind::Service).collect()
    }

    #[test]
    fn a_service_said_again_is_updated_in_place_and_one_taken_off_goes() {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        english(&e);
        let m = e.active_market().unwrap();
        let (a, b) = (NOW - 3 * DAY, NOW - DAY);
        // The earlier test build: no id, the client's materials read as the
        // player's, nothing received.
        let legacy = format!(r#"{{ at = {a}, s = 13935, e = "Agility +7", m = 0, mats = "own", v = 5000, t = -5000 }}"#);
        let r = e.import_saved_variables(&services_save(NOW, &legacy, ""), NOW).unwrap();
        assert_eq!((r.services, r.ledger_new), (1, 1));
        let v = e.services_view(&m, None, NOW).unwrap();
        assert_eq!((v.services, v.received, v.recent[0].id.as_str(), v.recent[0].tip), (1, 0, format!("{a}-13935").as_str(), Some(-5_000)), "an id for the entry saved before ids");
        let id = service_lines(&e)[0].id.clone();
        assert_eq!(id, capital_core::services::service_ledger_id("Player-1-0000000A", &format!("{a}-13935")), "the ledger line keyed by the id, not the money");
        // The addon now: the same service with its id, paid after (money
        // and an item), corrected by the player; and a new one.
        let now = format!(
            r#"{{ id = "{a}-13935", at = {a}, s = 13935, e = "Agility +7", m = 5000, r = {{ [11176] = 2 }}, mats = "client", t = 6200, ti = {{ [12811] = 1 }}, tv = 1200, u = {u}, fix = true }},
               {{ id = "{b}-0", at = {b}, e = "Fiery Weapon", m = 100, mats = "client", t = 100 }}"#,
            u = a + 300
        );
        let r = e.import_saved_variables(&services_save(NOW, &now, ""), NOW).unwrap();
        assert_eq!((r.services, r.ledger_new), (1, 1), "one new service, the other updated: no duplicate");
        let v = e.services_view(&m, None, NOW).unwrap();
        assert_eq!((v.services, v.received, v.items_value, v.items_services, v.client_services), (2, 5_100, 1_200, 1, 2));
        let fixed = v.recent.iter().find(|s| s.id == format!("{a}-13935")).unwrap();
        assert_eq!((fixed.money, fixed.items_value, fixed.tip, fixed.mats.as_str(), fixed.own_value, fixed.fixed), (5_000, Some(1_200), Some(6_200), "client", Some(0), true));
        assert_eq!((fixed.profit_at_value, fixed.profit_at_cost), (Some(6_200), Some(6_200)), "the money and the item, no own materials");
        assert_eq!((v.profit_at_value, v.tips_counted), (Some(6_300), 2), "the totals with the items' value");
        let lines = service_lines(&e);
        assert_eq!(lines.len(), 2, "one line a service: {lines:?}");
        let line = lines.iter().find(|l| l.id == id).unwrap();
        assert_eq!((line.amount, line.item_name.as_str()), (5_000, "Agility +7"), "the line's amount updated");
        assert_eq!(e.profit_and_loss(0, NOW).unwrap().income, 5_100, "the money counted once");
        // Read again: nothing new, nothing twice. An older save (the test
        // build's) never takes the update back.
        let again = e.import_saved_variables(&services_save(NOW, &now, ""), NOW).unwrap();
        assert_eq!((again.services, again.ledger_new), (0, 0));
        e.import_saved_variables(&services_save(NOW, &legacy, ""), NOW).unwrap();
        let v = e.services_view(&m, None, NOW).unwrap();
        assert_eq!((v.services, v.received, v.recent.iter().find(|s| s.id == format!("{a}-13935")).unwrap().mats.as_str()), (2, 5_100, "client"), "an older save: kept as it was");
        assert_eq!(service_lines(&e).iter().find(|l| l.id == id).unwrap().amount, 5_000);
        // Taken off the log in game: gone here too, with its ledger line.
        let later = format!(r#"{{ id = "{b}-0", at = {b}, e = "Fiery Weapon", m = 100, mats = "client", t = 100 }}"#);
        e.import_saved_variables(&services_save(NOW, &later, &format!(r#"["{a}-13935"] = {t}"#, t = NOW - 60)), NOW).unwrap();
        let v = e.services_view(&m, None, NOW).unwrap();
        assert_eq!((v.services, v.received, v.items_value, v.recent[0].id.clone()), (1, 100, 0, format!("{b}-0")));
        let lines = service_lines(&e);
        assert_eq!((lines.len(), lines[0].amount), (1, 100), "its ledger line gone");
        assert_eq!(e.profit_and_loss(0, NOW).unwrap().income, 100);
    }

    #[test]
    fn a_formula_says_its_cheapest_gold_source_and_every_other() {
        use capital_core::merchant::MerchantOffer;
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        e.seed_demo(NOW).unwrap();
        english(&e);
        let offer = |npc_id: u32, item_id: u32, price: Option<i64>, favor: Option<u32>, faction: &str| MerchantOffer {
            npc_id,
            merchant: format!("Supplier {npc_id} (demo)"),
            faction: Some(faction.into()),
            item_id,
            price,
            stack: 1,
            available: None,
            favor,
            seen_at: NOW,
        };
        // Merchants the addon saw: the weapon's formula for less than the
        // catalogue's, the chest's for gold and for Favor; a Horde one is no
        // help to this house.
        e.db()
            .upsert_merchant_offers(&[
                offer(4242, 900_031, Some(30_000), None, "Alliance"),
                offer(4343, 900_032, Some(20_000), None, "Alliance"),
                offer(4444, 900_032, None, Some(120), "Alliance"),
                offer(4545, 900_032, Some(1), None, "Horde"),
            ])
            .unwrap();
        let v = e.services_view(&e.active_market().unwrap(), None, NOW).unwrap();
        let weapon = line(&v, "spell:990904").formula.clone().unwrap();
        assert_eq!((weapon.source.as_str(), weapon.price, weapon.place.as_str()), ("merchant", Some(30_000), "Supplier 4242 (demo)"));
        assert_eq!(weapon.sources.len(), 2, "{:?}", weapon.sources);
        assert!(weapon.sources[1].starts_with("Merchant: Quartermaster Brin (demo) ("), "{:?}", weapon.sources);
        let chest = line(&v, "spell:990905").formula.clone().unwrap();
        assert_eq!((chest.source.as_str(), chest.price), ("merchant", Some(20_000)));
        assert_eq!(chest.sources, vec!["Merchant: Supplier 4343 (demo): 2g".to_string(), "For Favor: 120 (Supplier 4444 (demo))".to_string()]);
        // The game's own words of where it comes from join the sources, as
        // they are.
        e.keep_recipe_sources(&[(990_905, "Drop: Thistle Stalker (demo)".into())]).unwrap();
        let v = e.services_view(&e.active_market().unwrap(), None, NOW).unwrap();
        let chest = line(&v, "spell:990905").formula.clone().unwrap();
        assert!(chest.sources.last().is_some_and(|s| s == "The game says: Drop: Thistle Stalker (demo)"), "{:?}", chest.sources);
    }

    #[test]
    fn another_character_who_knows_it_takes_the_verdict_away() {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        e.seed_demo(NOW).unwrap();
        let mut alt = e.db().characters().unwrap().into_iter().find(|c| c.id == "demo-liraen").unwrap();
        alt.id = "demo-alt".into();
        alt.name = "Orin (demo)".into();
        alt.known_recipes = vec![990_904];
        e.db().upsert_character(&alt).unwrap();
        let v = e.services_view(&e.active_market().unwrap(), None, NOW).unwrap();
        let weapon = line(&v, "spell:990904");
        assert_eq!((weapon.known_by.clone(), weapon.verdict.clone(), weapon.formula.is_none()), (vec!["Orin (demo)".to_string()], None, true));
    }

    #[test]
    fn a_slot_and_a_stat_find_their_enchant_by_name() {
        assert!(name_matches("Enchant Boots - Greater Agility", "boots", "agi"));
        assert!(!name_matches("Enchant Gloves - Agility", "boots", "agi"));
        assert!(name_matches("Enchant 2H Weapon - Major Intellect", "2h", "int"));
        assert!(!name_matches("Enchant 2H Weapon - Major Intellect", "weapon", "int"), "a weapon is not a two-hander");
        assert!(name_matches("Enchant Weapon - Crusader", "weapon", "crusader"));
        assert!(name_matches("Incantamento Stivali - Agilità superiore", "boots", "agi"));
        assert!(!name_matches("Enchant Boots - Stamina", "boots", "agi"));
        let mut s = Settings { language: "it".into(), ..Default::default() };
        assert_eq!(slot_text(&s, "boots", "agi", 7), "Stivali · Agilità +7");
        s.language = "en".into();
        assert_eq!(slot_text(&s, "shield", "stam", 0), "Shield · Stamina");
    }

    /// WoW: Forever's five necklace enchants (the guides' names, to be
    /// confirmed on the client).
    const NECKLACES: [(u32, &str); 5] = [
        (990_601, "Enchant Necklace - Strength"),
        (990_602, "Enchant Necklace - Agility"),
        (990_603, "Enchant Necklace - Spell Power"),
        (990_604, "Enchant Necklace - Healing Power"),
        (990_605, "Enchant Necklace - Deflection"),
    ];

    fn slot_stat(key: &str) -> (String, String) {
        match DemandKey::parse(key) {
            Some(DemandKey::Slot { slot, stat, .. }) => (slot, stat),
            other => panic!("{key}: {other:?}"),
        }
    }

    #[test]
    fn a_necklace_ask_finds_its_enchant_in_the_effects_or_the_catalogue() {
        assert!(name_matches("Enchant Necklace - Spell Power", "necklace", "sp"));
        assert!(!name_matches("Enchant Necklace - Healing Power", "necklace", "sp"), "healing power is not spell power");
        assert!(name_matches("Enchant Necklace - Healing Power", "necklace", "heal"));
        assert!(!name_matches("Enchant Necklace - Spell Power", "necklace", "heal"));
        assert!(name_matches("Enchant Necklace - Deflection", "necklace", "deflect"));
        assert!(name_matches("Enchant Necklace - Deflection", "necklace", "def"), "def on a necklace: the Deflection that gives it");
        assert!(name_matches("Incantare collana - Agilità", "necklace", "agi"));
        assert!(!name_matches("Enchant Necklace - Agility", "boots", "agi") && !name_matches("Enchant Boots - Agility", "necklace", "agi"));
        // By the names of the effects (a character's Enchanting window).
        let mut names: HashMap<u32, String> = NECKLACES.iter().map(|(id, n)| (*id, n.to_string())).collect();
        names.insert(13_935, "Enchant Boots - Agility".into());
        let effects = Enchants { catalogue: HashMap::new(), names, known: HashMap::new() };
        for (key, spell) in [
            ("necklace:str:5", 990_601),
            ("necklace:agi:5", 990_602),
            ("necklace:sp:0", 990_603),
            ("necklace:heal:11", 990_604),
            ("necklace:deflect:5", 990_605),
            ("necklace:def:0", 990_605),
            ("boots:agi:5", 13_935),
        ] {
            let (slot, stat) = slot_stat(key);
            assert_eq!(effects.by_slot(&slot, &stat), Some(spell), "{key}");
        }
        // By the catalogue's alone.
        let recipe = |spell_id: u32, name: &str| SkillRecipe {
            spell_id,
            recipe_id: None,
            name: name.into(),
            profession: "enchanting".into(),
            product_id: 0,
            yield_min: 1,
            yield_max: 1,
            reagents: Vec::new(),
            taught_by: Vec::new(),
            learn: Some(210),
            yellow: 0,
            grey: 0,
            cooldown_secs: None,
        };
        let catalogue = Enchants { catalogue: HashMap::from([(990_602, recipe(990_602, "Enchant Necklace - Agility"))]), names: HashMap::new(), known: HashMap::new() };
        let (slot, stat) = slot_stat("necklace:agi:5");
        assert_eq!(catalogue.by_slot(&slot, &stat), Some(990_602));
        assert_eq!(catalogue.by_slot("necklace", "sp"), None, "not in the catalogue: said in words");
    }

    #[test]
    fn a_necklace_ask_not_resolved_is_said_in_both_languages() {
        let mut s = Settings { language: "it".into(), ..Default::default() };
        assert_eq!(slot_text(&s, "necklace", "sp", 6), "Collana · Potere magico +6");
        assert_eq!(slot_text(&s, "necklace", "agi", 5), "Collana · Agilità +5");
        assert_eq!(slot_text(&s, "necklace", "heal", 0), "Collana · Potere curativo");
        assert_eq!(slot_text(&s, "necklace", "deflect", 5), "Collana · Deviazione +5");
        s.language = "en".into();
        assert_eq!(slot_text(&s, "necklace", "sp", 6), "Necklace · Spell Power +6");
        assert_eq!(slot_text(&s, "necklace", "str", 5), "Necklace · Strength +5");
        assert_eq!(slot_text(&s, "necklace", "heal", 11), "Necklace · Healing Power +11");
        assert_eq!(slot_text(&s, "necklace", "deflect", 0), "Necklace · Deflection");
    }

    #[test]
    fn the_services_page_counts_a_necklace_ask_as_its_enchant() {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        english(&e);
        let hour = (NOW - 2 * 3_600).div_euclid(3_600) * 3_600;
        let save = format!(
            r#"AzerothCapitalDB = {{ schema = 2, characters = {{ ["Player-1-0000000A"] = {{ guid = "Player-1-0000000A", name = "Mira", faction = "Alliance", region = "eu", ruleset = "normal",
                level = 40, money = 1000, updated = {NOW}, recipes = {{ [990602] = true }},
                demand = {{ v = 1, h = {{ [{hour}] = {{ l = 1800, g = 0, u = 0, k = {{ }}, x = {{ ["necklace:agi:5"] = 2, ["necklace:sp:6"] = 1, ["necklace:deflect:0"] = 1 }} }} }} }} }} }},
              effects = {{ [990602] = {{ name = "Enchant Necklace - Agility", prof = "Enchanting", r = {{ {{ 11137, 2 }} }} }} }} }}"#
        );
        e.import_saved_variables(&save, NOW).unwrap();
        let v = e.services_view(&e.active_market().unwrap(), None, NOW).unwrap();
        let agility = line(&v, "spell:990602");
        assert_eq!((agility.name.as_str(), agility.requests, agility.resolved, agility.known_by.clone()), ("Enchant Necklace - Agility", 2, true, vec!["Mira".to_string()]));
        let sp = line(&v, "necklace:sp:6");
        assert_eq!((sp.name.as_str(), sp.requests, sp.resolved), ("Necklace · Spell Power +6", 1, false));
        assert_eq!(line(&v, "necklace:deflect:0").name, "Necklace · Deflection");
    }
}
