//! What the weekly card of shared results is made of
//! ([`capital_core::share`]), read from the addon's save: the farming
//! sessions, how the auctions ended, what the advice brought, the goals
//! that ended, the disenchants and the crates handed in, and the install's
//! random number and secret, which the addon makes once.
//!
//! No name is read here. The addon's Share.lua reads the same fields by the
//! same rules, checked on `fixtures/share_save.lua`: a rule changed here is
//! changed there.

use capital_core::item::build_number;
use capital_core::learn::OwnCase;
use capital_core::record::Outcome;
use capital_core::share::{valid_band, valid_source, valid_token, version_of, Case, CrateHandIn, Disenchant, Goal, Input, Lot, Session, Who, ID_LEN, KEY_LEN};

use crate::export::{fields, int, list, string, strings};
use crate::lua::{LuaKey, LuaTable, LuaValue};

/// The install's random number and the secret that lets it alone replace or
/// delete its cards.
#[derive(Clone, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct Identity {
    pub id: String,
    pub key: String,
}

/// What a save has to share.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Shared {
    /// `None` in the save of an addon that did not make one yet.
    pub identity: Option<Identity>,
    /// The characters' ids: they tell on this computer that two saves are
    /// the same account's, and are never part of a card.
    pub characters: Vec<String>,
    pub input: Input,
}

fn u32_in(t: &LuaTable, key: &str, least: i64, most: i64) -> Option<u32> {
    int(t, key).filter(|v| (least..=most).contains(v)).and_then(|v| u32::try_from(v).ok())
}

fn table<'a>(t: &'a LuaTable, key: &str) -> Option<&'a LuaTable> {
    t.get(key).and_then(LuaValue::as_table)
}

pub(crate) fn read(db: &LuaTable) -> Shared {
    let mut out = Shared::default();
    let client = table(db, "client");
    out.input.version = string(db, "addon").unwrap_or_default();
    out.input.build = client.and_then(|c| string(c, "build")).and_then(|b| build_number(&b)).filter(|b| *b < 100_000_000).unwrap_or(0);
    if let Some(s) = table(db, "share") {
        if let (Some(id), Some(key)) = (string(s, "id"), string(s, "key")) {
            if valid_token(&id, ID_LEN) && valid_token(&key, KEY_LEN) {
                out.identity = Some(Identity { id, key });
            }
        }
        for (week, noted) in table(s, "w").into_iter().flat_map(|w| w.entries.iter()).take(20) {
            let (LuaKey::Str(week), Some(noted)) = (week, noted.as_table()) else { continue };
            let Some(version) = string(noted, "v").filter(|v| version_of(v).is_some()) else { continue };
            if week.len() == 8 {
                out.input.weeks.insert(week.clone(), (version, u32_in(noted, "b", 1, 99_999_999).unwrap_or(0)));
            }
        }
    }
    let region = client.and_then(|c| string(c, "region"));
    let ruleset = table(db, "settings").and_then(|s| string(s, "ruleset"));
    for (id, c) in table(db, "characters").into_iter().flat_map(|c| c.entries.iter()).take(200) {
        let (LuaKey::Str(id), Some(c)) = (id, c.as_table()) else { continue };
        let who = out.input.who.len();
        out.characters.push(id.clone());
        out.input.who.push(Who {
            region: string(c, "region").or_else(|| region.clone()).unwrap_or_default().to_ascii_lowercase(),
            house: string(c, "ruleset").or_else(|| ruleset.clone()).unwrap_or_default().to_ascii_lowercase(),
            level: u32_in(c, "level", 1, 100).unwrap_or(0),
        });
        character(who, c, &mut out.input);
    }
    for e in table(db, "disenchants").into_iter().flat_map(|d| list(d, "log")).take(400) {
        let (Some(at), Some(band)) = (int(e, "at").filter(|a| *a > 0), string(e, "b").filter(|b| valid_band(b))) else { continue };
        let units = table(e, "r")
            .into_iter()
            .flat_map(|r| r.entries.iter())
            .filter_map(|(k, v)| match k {
                LuaKey::Int(item) => Some((u32::try_from(*item).ok().filter(|i| (1..10_000_000).contains(i))?, u64::try_from(v.as_i64()?).ok()?)),
                _ => None,
            })
            .collect();
        out.input.disenchants.push(Disenchant { at, band, units });
    }
    for e in list(db, "crateFavor").take(400) {
        let (Some(at), Some(item), Some(favor)) = (int(e, "at").filter(|a| *a > 0), u32_in(e, "c", 1, 9_999_999), int(e, "n")) else { continue };
        out.input.crates.push(CrateHandIn { at, item, favor });
    }
    out
}

fn character(who: usize, c: &LuaTable, input: &mut Input) {
    for s in table(c, "farm").into_iter().flat_map(|f| list(f, "s")).take(400) {
        input.sessions.extend(session(who, s));
    }
    input.lots.extend(lots(who, c));
    for text in table(c, "learn").into_iter().flat_map(|l| strings(l, "o", 2_000)) {
        input.cases.extend(OwnCase::decode("", text).and_then(|x| Case::of(who, &x)));
    }
    // `set:ended:how:target:gold:days:chance in hundredths:…` (Want.lua).
    for text in strings(c, "goals", 400) {
        let f = fields(text);
        let get = |i: usize| f.get(i).copied().flatten();
        let reached = match text.split(':').nth(2) {
            Some("r") => true,
            Some("m") => false,
            _ => continue,
        };
        let (Some(at), Some(chance)) = (get(1).filter(|v| *v > 0), get(6).filter(|v| (0..=100).contains(v))) else { continue };
        input.goals.push(Goal { who, at, chance: chance as u32, reached });
    }
}

/// `{ m, at, e, s, c, l, g, src = { [key] = "n;coins;item:units,…" } }`
/// (Sessions.lua). `l`, the level, is what a session of today's addon has
/// and an old one lacks: without it, whether there was a group is not known
/// either.
fn session(who: usize, s: &LuaTable) -> Option<Session> {
    let zone = u32_in(s, "m", 1, 999_999)?;
    let began = int(s, "at").filter(|a| *a > 0)?;
    let at = int(s, "e").filter(|e| *e >= began).unwrap_or(began);
    let secs = int(s, "s").filter(|v| (1..=2 * 86_400).contains(v) && *v <= at - began + 600)?;
    let level = u32_in(s, "l", 1, 100);
    let group = level.map(|_| s.get("g").is_some_and(|g| g.as_bool().unwrap_or_else(|| g.as_i64().is_some_and(|n| n != 0))));
    let mut sources: Vec<(String, u64)> = Vec::new();
    let mut loot: Vec<(u32, u64)> = Vec::new();
    for (key, text) in table(s, "src").into_iter().flat_map(|x| x.entries.iter()).take(200) {
        let (LuaKey::Str(key), Some(text)) = (key, text.as_str()) else { continue };
        let mut parts = text.split(';');
        let Some(n) = parts.next().and_then(|n| n.parse::<u64>().ok()).filter(|n| *n <= 100_000) else { continue };
        if !valid_source(key) {
            continue;
        }
        sources.push((key.clone(), n));
        for pair in parts.nth(1).unwrap_or("").split(',') {
            let Some((item, units)) = pair.split_once(':') else { continue };
            if let (Ok(item @ 1..=9_999_999), Ok(units @ 1..=1_000_000)) = (item.parse::<u32>(), units.parse::<u64>()) {
                loot.push((item, units));
            }
        }
    }
    let coins = int(s, "c").filter(|c| (0..1_000_000_000).contains(c)).unwrap_or(0);
    Some(Session { who, at, zone, secs, coins, level, group, sources, loot })
}

/// The auctions that ended, by the game's number of each: sold when any
/// news of it says so, else cancelled, else expired; the units listed
/// cheaper and the length from its post.
fn lots(who: usize, c: &LuaTable) -> Vec<Lot> {
    let mut ends: std::collections::BTreeMap<i64, (Outcome, i64)> = std::collections::BTreeMap::new();
    let rank = |o: Outcome| match o {
        Outcome::Sold => 2,
        Outcome::Cancelled => 1,
        Outcome::Expired => 0,
    };
    for text in strings(c, "ends", 2_000) {
        // `id:item:qty:outcome:at:source` (Auctions.lua).
        let f = fields(text);
        let get = |i: usize| f.get(i).copied().flatten();
        let (Some(id), Some(outcome), Some(at)) = (get(0).filter(|v| *v > 0), text.split(':').nth(3).filter(|o| o.len() == 1).and_then(Outcome::parse), get(4).filter(|v| *v > 0)) else { continue };
        let known = ends.entry(id).or_insert((outcome, at));
        if rank(outcome) > rank(known.0) || (outcome == known.0 && at < known.1) {
            *known = (outcome, at);
        }
    }
    strings(c, "posts", 2_000)
        .filter_map(|text| {
            // `id:item:qty:price:at:hours:deposit:ahead:lowest:advice:house`.
            let f = fields(text);
            let get = |i: usize| f.get(i).copied().flatten();
            let (end, at) = ends.remove(&get(0).filter(|v| *v > 0)?)?;
            Some(Lot { who, at, ahead: get(7).and_then(|v| u64::try_from(v).ok())?, hours: get(5).and_then(|v| u32::try_from(v).ok())?, end })
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use capital_core::share::{body, cards};

    /// The time both sides read the shared save at.
    const NOW: i64 = 1_798_027_200;

    fn fixture(name: &str) -> String {
        std::fs::read_to_string(std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../fixtures").join(name)).unwrap()
    }

    /// The addon writes the same text from the same save
    /// (addon/tests/test_share.lua).
    #[test]
    fn the_shared_save_makes_the_shared_text() {
        let shared = crate::decode_file(&fixture("share_save.lua")).unwrap().share;
        let id = shared.identity.expect("the save's own");
        let text = body(&id.id, &cards(&shared.input, NOW));
        assert_eq!(text, fixture("share_body.json"), "\n{text}");
        for private in ["Liraen", "Ashwood", "Realm", "Player-", "1234567", "17979", "DemoSecret", "91901"] {
            assert!(!text.contains(private), "{private} is in the card");
        }
        // What the engine keeps for the days to come makes the same cards.
        let mut kept = shared.input.clone();
        kept.keep_open(NOW);
        assert_eq!(body(&id.id, &cards(&kept, NOW)), text);
    }

    #[test]
    fn a_save_with_nothing_to_say_makes_no_card() {
        let shared = crate::decode_file(r#"AzerothCapitalDB = { ["schema"] = 2, ["share"] = { ["id"] = "short", ["key"] = "x" }, ["characters"] = {} }"#).unwrap().share;
        assert_eq!(shared, Shared::default());
        assert!(cards(&shared.input, NOW).is_empty());
    }
}
