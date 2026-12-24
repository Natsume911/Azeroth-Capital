//! Enchanting services (the addon's `Services.lua`): the player's own
//! record of the services sold, and the requests for enchants the addon
//! heard in chat while it was listening, counted without any name.
//!
//! * [`ServiceRecord`]: one service, as the addon gathered it from the
//!   trades with one player (when, the enchant, the money received, whose
//!   materials, the items given as a tip, the tip), kept by its id and
//!   updated in place when a later save says more of it;
//! * [`ServiceRemoval`]: a service the player took off the addon's log;
//! * [`DemandBucket`]: an hour (or a week) of listening: the seconds the
//!   addon listened, the generic asks, the lines it could not read, and the
//!   asks for each enchant ([`DemandKey`]);
//! * the honest figures one player can draw from them: the median tip
//!   ([`median_tip`]), the requests a listening hour ([`rate`]) and the
//!   verdict on a formula ([`verdict`]), each only past its threshold.
//!
//! The thresholds are standard counting statistics, not measured values
//! (the research notes on the services market, "Sample sizes"): a count of
//! N events is uncertain by about ±2/√N at 95 % (N = 10: ±60 %, N = 30:
//! ±37 %); a median of N values means something from about 10 of them
//! (its 95 % interval then runs from the 2nd to the 9th value) and is
//! usable from about 20; seeing nothing in H hours bounds the rate only
//! under about 3/H an hour. Requests seen are a floor on the demand at the
//! hours the player plays, never the realm's demand, and are never
//! multiplied by a tip into a promised income.

use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};

use crate::ledger::{EntryKind, LedgerEntry};
use crate::money::Copper;
use crate::{ItemId, Timestamp, DAY};

/// Services the addon keeps per character (the oldest leave first).
pub const KEEP_SERVICES: usize = 200;
/// An hour bucket's span, and a week's (the addon's
/// `floor(epoch / 604800) * 604800`: weeks start on a Thursday, 00:00 UTC).
pub const HOUR: i64 = 3_600;
pub const WEEK: i64 = 7 * DAY;
/// The window of the recent figures: listening hours, requests by enchant,
/// the formula's verdict (the hour buckets, kept 30 days like market data).
pub const RECENT_SECS: i64 = 30 * DAY;
/// The window of the player's own record and of the weekly totals.
pub const RECORD_SECS: i64 = 400 * DAY;

// The thresholds, in one place. Each comes from the sample-size notes
// quoted in the module's documentation.

/// Services with a tip before their median is said: with 10 values the
/// median's 95 % interval runs from the 2nd to the 9th value; with fewer it
/// says nothing (the app's "from 10 services").
pub const MIN_TIP_SERVICES: usize = 10;
/// Requests of an enchant before its rate a listening hour is said, with
/// its interval: at 30 events the count is uncertain by about ±37 %
/// (below, a rate spans a factor of two, so only the count is said).
pub const MIN_RATE_REQUESTS: u64 = 30;
/// Requests in the window for "asked for and you can't make it": at 10 the
/// count is uncertain by about ±60 %, enough to say it is asked for (the
/// notes' "seen at least about 10 times in the window").
pub const ASKED_MIN_REQUESTS: u64 = 10;
/// At most this many requests in the window for "rarely asked for" (the
/// notes' "seen under about 3").
pub const RARELY_MAX_REQUESTS: u64 = 2;
/// Listening hours in the window before "rarely asked for" may be said:
/// with 2 requests seen in 20 hours, the 95 % upper bound of the rate
/// (Poisson, 6.3 events) is about 0.3 an hour, under one request every
/// three hours of listening; with 5 hours, "never asked" would still allow
/// more than one request every two hours.
pub const RARELY_MIN_LISTEN_HOURS: f64 = 20.0;

/// Requests in the window before the shares of the funnel (replies sent,
/// trades, services over the requests) are said: at 10 a count is
/// uncertain by about ±60 %, the least the notes allow a figure on.
pub const MIN_FUNNEL_REQUESTS: u64 = 10;

/// Whose materials one cast of a service used, as the addon saved it.
pub const MATS: [&str; 3] = ["client", "own", "mixed"];

/// One service, as the addon logged it (`services` of a character): never
/// the other player's name. The addon gathers the trades with the same
/// player (the materials before, the payment or an item after) and updates
/// the record in place, so the app keys it by (character, [`Self::id`]).
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct ServiceRecord {
    pub character_id: String,
    /// The addon's id (`<at>-<spell or 0>`, with `-2`, `-3` when taken):
    /// the key a later save updates the service by; [`derived_id`] for an
    /// entry saved before ids.
    #[serde(default)]
    pub id: String,
    pub at: Timestamp,
    /// The enchant's spell, when the addon could tell it.
    pub spell_id: Option<u32>,
    /// The enchant as the trade window said it.
    pub enchant: Option<String>,
    /// Money received.
    pub money: Copper,
    /// Materials received from the client: (item, units).
    pub received: Vec<(ItemId, u64)>,
    /// `client`, `own`, `mixed`; empty when not said.
    pub mats: String,
    /// What the player's own materials were worth at the time (their market
    /// value then).
    pub own_value: Option<Copper>,
    /// What the player paid for those materials, from the addon's purchase
    /// records, when known (their historical cost).
    #[serde(default)]
    pub own_cost: Option<Copper>,
    /// The money and the items' value less the player's own materials
    /// (negative when the service cost more than it brought); `None` when
    /// not known.
    pub tip: Option<Copper>,
    /// Items received as a tip (not the enchant's reagents, or beyond one
    /// cast): (item, units).
    #[serde(default)]
    pub tip_items: Vec<(ItemId, u64)>,
    /// What those items are worth, by the addon's valuation; `None` when
    /// none has a value.
    #[serde(default)]
    pub items_value: Option<Copper>,
    /// When a later trade, or the player's correction, last changed it.
    #[serde(default)]
    pub updated: Option<Timestamp>,
    /// The player said the materials were the client's.
    #[serde(default)]
    pub fixed: bool,
}

/// The id of a service saved before ids: `<at>-<spell or 0>`, as the addon
/// gives it at login (a suffix `-2`, `-3` when the same one is taken: the
/// decoder adds it in the log's order).
pub fn derived_id(at: Timestamp, spell_id: Option<u32>) -> String {
    format!("{at}-{}", spell_id.unwrap_or(0))
}

/// A service the player took off the addon's log (`servicesRemoved =
/// { [id] = time }` of a character, kept 30 days): the app removes it too.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct ServiceRemoval {
    pub character_id: String,
    pub id: String,
    pub at: Timestamp,
}

impl ServiceRecord {
    /// The ledger's id of the service: one per character and service id,
    /// so that the same service read again, with more money or not, is
    /// the same line.
    pub fn ledger_id(&self) -> String {
        service_ledger_id(&self.character_id, &self.id)
    }

    /// The service in the ledger: income of its own kind
    /// ([`EntryKind::Service`]), the money received under the enchant's
    /// name, no item and no other player. Read again, the same id (and
    /// the amount a later save says).
    pub fn ledger_entry(&self, name: &str) -> LedgerEntry {
        LedgerEntry {
            id: self.ledger_id(),
            at: self.at,
            character_id: self.character_id.clone(),
            kind: EntryKind::Service,
            item_id: None,
            item_name: name.to_string(),
            quantity: 1,
            amount: self.money.max(0),
            fee: 0,
            counterparty: None,
            note: None,
        }
    }
}

/// The ledger's id of a character's service `id`.
pub fn service_ledger_id(character_id: &str, id: &str) -> String {
    let raw = format!("{character_id}|{id}");
    format!("svc-{:016x}", crate::ledger::fnv1a(raw.as_bytes()))
}

/// The equipment slots of an ask by slot and stat, as the addon keys them
/// (`necklace`: WoW: Forever's own enchant slot).
pub const SLOTS: [&str; 9] = ["boots", "bracer", "chest", "cloak", "gloves", "weapon", "2h", "shield", "necklace"];
/// The stats of an ask by slot and stat, as the addon keys them (`sp`
/// spell power, `heal` healing, `deflect` deflection).
pub const STATS: [&str; 14] = ["agi", "str", "stam", "int", "spi", "stats", "health", "mana", "def", "crusader", "fiery", "sp", "heal", "deflect"];

/// What an ask was for, by the key the addon writes: `spell:<id>`,
/// `<slot>:<stat>:<number>` (0: no number) or `other:0:0`.
#[derive(Clone, Debug, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub enum DemandKey {
    Spell(u32),
    Slot { slot: String, stat: String, number: u32 },
    Other,
}

impl DemandKey {
    pub fn parse(key: &str) -> Option<DemandKey> {
        if key.len() > 40 {
            return None;
        }
        let parts: Vec<&str> = key.split(':').collect();
        match parts.as_slice() {
            ["spell", id] => id.parse::<u32>().ok().filter(|i| *i > 0).map(DemandKey::Spell),
            ["other", "0", "0"] => Some(DemandKey::Other),
            [slot, stat, number] if SLOTS.contains(slot) && STATS.contains(stat) => {
                let number = number.parse::<u32>().ok().filter(|n| *n <= 1_000)?;
                Some(DemandKey::Slot { slot: slot.to_string(), stat: stat.to_string(), number })
            }
            _ => None,
        }
    }

    /// The key as the addon writes it.
    pub fn as_key(&self) -> String {
        match self {
            DemandKey::Spell(id) => format!("spell:{id}"),
            DemandKey::Slot { slot, stat, number } => format!("{slot}:{stat}:{number}"),
            DemandKey::Other => "other:0:0".to_string(),
        }
    }
}

/// An hour (or a week) of listening of a character (`demand.h`, `demand.w`).
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct DemandBucket {
    pub character_id: String,
    /// A week's bucket (else an hour's).
    pub weekly: bool,
    /// Its start: a multiple of [`HOUR`] (or [`WEEK`]).
    pub start: Timestamp,
    /// Seconds the addon listened.
    pub listen_secs: i64,
    /// Asks for an enchanter that named no enchant.
    pub generic: u64,
    /// Lines that looked like an ask the addon could not read.
    pub unread: u64,
    /// Asks for an enchant the character knows: (spell, asks).
    pub known: Vec<(u32, u64)>,
    /// Asks for an enchant it does not know: (key, asks), the key as
    /// [`DemandKey::as_key`] writes it.
    pub unknown: Vec<(String, u64)>,
    /// What came of the asks: replies prepared (the reply written in the
    /// chat box, not necessarily sent), replies the game saw sent to a
    /// requester, trades opened with one, services completed for one.
    #[serde(default)]
    pub prepared: u64,
    #[serde(default)]
    pub sent: u64,
    #[serde(default)]
    pub opened: u64,
    #[serde(default)]
    pub completed: u64,
}

impl DemandBucket {
    pub fn span(&self) -> i64 {
        if self.weekly {
            WEEK
        } else {
            HOUR
        }
    }
}

/// The asks of each enchant in `buckets`: the known spells as
/// [`DemandKey::Spell`], the rest by their key.
pub fn asks_by_key(buckets: &[&DemandBucket]) -> BTreeMap<DemandKey, u64> {
    let mut out = BTreeMap::new();
    for b in buckets {
        for (spell, n) in &b.known {
            *out.entry(DemandKey::Spell(*spell)).or_insert(0) += n;
        }
        for (key, n) in &b.unknown {
            if let Some(k) = DemandKey::parse(key) {
                *out.entry(k).or_insert(0) += n;
            }
        }
    }
    out
}

/// From the requests heard to the services sold: the requests (for an
/// enchant, or generic), the replies prepared and those sent (never the
/// same thing: a prepared reply may not leave the chat box), the trades
/// opened and the services completed for a requester.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Funnel {
    pub requests: u64,
    pub prepared: u64,
    pub sent: u64,
    pub opened: u64,
    pub completed: u64,
}

impl Funnel {
    /// `n` as a share of the requests, only from [`MIN_FUNNEL_REQUESTS`].
    pub fn share(&self, n: u64) -> Option<f64> {
        (self.requests >= MIN_FUNNEL_REQUESTS).then_some(n as f64 / self.requests as f64)
    }
}

/// The funnel of `buckets`: their asks (for an enchant and generic) and
/// what came of them.
pub fn funnel(buckets: &[&DemandBucket]) -> Funnel {
    let mut f = Funnel::default();
    for b in buckets {
        f.requests += b.generic + b.known.iter().map(|x| x.1).sum::<u64>() + b.unknown.iter().map(|x| x.1).sum::<u64>();
        f.prepared += b.prepared;
        f.sent += b.sent;
        f.opened += b.opened;
        f.completed += b.completed;
    }
    f
}

/// The median of the tips (`floor` of the mean of the two middle ones when
/// their number is even, as the addon's `S.TipMedian`), only from
/// [`MIN_TIP_SERVICES`] of them.
pub fn median_tip(tips: &[Copper]) -> Option<Copper> {
    if tips.len() < MIN_TIP_SERVICES {
        return None;
    }
    let mut v = tips.to_vec();
    v.sort_unstable();
    let mid = v.len() / 2;
    Some(if v.len() % 2 == 1 { v[mid] } else { (v[mid - 1] + v[mid]).div_euclid(2) })
}

/// Requests a listening hour: a floor on the demand (only what the addon
/// heard), with a 95 % interval.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Rate {
    pub per_hour: f64,
    pub low: f64,
    pub high: f64,
}

/// `requests` heard in `listen_hours`, as a rate a listening hour, only
/// from [`MIN_RATE_REQUESTS`] requests and with listening measured. The
/// interval is Poisson's normal approximation, n ± 2√n events over the
/// hours (the notes' ±2/√N): at 30 requests about ±37 %.
pub fn rate(requests: u64, listen_hours: f64) -> Option<Rate> {
    if requests < MIN_RATE_REQUESTS || !(listen_hours.is_finite() && listen_hours > 0.0) {
        return None;
    }
    let n = requests as f64;
    let half = 2.0 * n.sqrt();
    Some(Rate { per_hour: n / listen_hours, low: (n - half).max(0.0) / listen_hours, high: (n + half) / listen_hours })
}

/// The verdict on a formula the player's characters do not know: three
/// states only, never a number of days to pay it back.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Verdict {
    /// Asked for at least [`ASKED_MIN_REQUESTS`] times in the window, and
    /// none of the player's characters can make it.
    AskedUnknown,
    /// At most [`RARELY_MAX_REQUESTS`] requests in at least
    /// [`RARELY_MIN_LISTEN_HOURS`] of listening.
    Rarely,
    /// Neither yet: more listening is needed to tell.
    NotEnoughListening,
}

impl Verdict {
    pub fn as_str(self) -> &'static str {
        match self {
            Verdict::AskedUnknown => "asked_unknown",
            Verdict::Rarely => "rarely",
            Verdict::NotEnoughListening => "not_enough",
        }
    }
}

/// The verdict on an enchant's formula from the requests in the window
/// and the hours listened; `None` when a character of the player already
/// knows it (there is no formula to buy).
pub fn verdict(requests: u64, listen_hours: f64, known: bool) -> Option<Verdict> {
    if known {
        return None;
    }
    Some(if requests >= ASKED_MIN_REQUESTS {
        Verdict::AskedUnknown
    } else if requests <= RARELY_MAX_REQUESTS && listen_hours >= RARELY_MIN_LISTEN_HOURS {
        Verdict::Rarely
    } else {
        Verdict::NotEnoughListening
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keys_are_read_as_the_addon_writes_them() {
        assert_eq!(DemandKey::parse("spell:20034"), Some(DemandKey::Spell(20_034)));
        assert_eq!(DemandKey::parse("boots:agi:7"), Some(DemandKey::Slot { slot: "boots".into(), stat: "agi".into(), number: 7 }));
        assert_eq!(DemandKey::parse("2h:int:0").map(|k| k.as_key()).as_deref(), Some("2h:int:0"));
        assert_eq!(DemandKey::parse("other:0:0"), Some(DemandKey::Other));
        for odd in ["spell:0", "spell:x", "helm:agi:7", "boots:luck:7", "boots:agi", "boots:agi:-1", "boots:agi:99999", "other:1:0", "", "spell:1:2"] {
            assert_eq!(DemandKey::parse(odd), None, "{odd}");
        }
    }

    #[test]
    fn forevers_necklace_and_its_stats_are_keys_too() {
        for key in ["necklace:agi:5", "necklace:str:5", "necklace:sp:0", "necklace:heal:0", "necklace:heal:11", "necklace:deflect:5", "necklace:def:0", "weapon:sp:30", "bracer:heal:0"] {
            assert_eq!(DemandKey::parse(key).map(|k| k.as_key()).as_deref(), Some(key), "{key}");
        }
        assert_eq!(DemandKey::parse("necklace:sp:6"), Some(DemandKey::Slot { slot: "necklace".into(), stat: "sp".into(), number: 6 }));
        for odd in ["neck:agi:5", "amulet:agi:5", "necklace:spellpower:0", "necklace:healing:0", "necklace:deflection:5", "necklace:luck:0", "necklace:sp", "necklace:sp:1001"] {
            assert_eq!(DemandKey::parse(odd), None, "{odd}");
        }
    }

    #[test]
    fn the_median_tip_waits_for_ten_services() {
        let nine: Vec<Copper> = (1..=9).map(|i| i * 1_000).collect();
        assert_eq!(median_tip(&nine), None, "nine services: no figure");
        let ten: Vec<Copper> = (1..=10).map(|i| i * 1_000).collect();
        assert_eq!(median_tip(&ten), Some(5_500));
        let mut odd = ten.clone();
        odd.push(-20_000);
        assert_eq!(median_tip(&odd), Some(5_000), "a loss counts as a tip below zero");
        assert_eq!(median_tip(&[1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]), Some(6), "floor of the two middle ones");
    }

    #[test]
    fn a_rate_is_said_from_thirty_requests_with_its_interval() {
        assert_eq!(rate(29, 10.0), None, "under 30: only the count");
        assert_eq!(rate(30, 0.0), None, "no listening measured: no rate");
        let r = rate(36, 12.0).unwrap();
        assert!((r.per_hour - 3.0).abs() < 1e-9);
        // 36 ± 12 over 12 hours.
        assert!((r.low - 2.0).abs() < 1e-9 && (r.high - 4.0).abs() < 1e-9, "{r:?}");
    }

    #[test]
    fn the_verdict_has_three_states_and_its_thresholds() {
        assert_eq!(verdict(40, 50.0, true), None, "known: no formula to buy");
        assert_eq!(verdict(ASKED_MIN_REQUESTS, 1.0, false), Some(Verdict::AskedUnknown));
        assert_eq!(verdict(ASKED_MIN_REQUESTS - 1, 100.0, false), Some(Verdict::NotEnoughListening), "between the two: listen more");
        assert_eq!(verdict(RARELY_MAX_REQUESTS, RARELY_MIN_LISTEN_HOURS, false), Some(Verdict::Rarely));
        assert_eq!(verdict(0, RARELY_MIN_LISTEN_HOURS - 0.5, false), Some(Verdict::NotEnoughListening), "too little listening to say rarely");
        assert_eq!(verdict(RARELY_MAX_REQUESTS + 1, 200.0, false), Some(Verdict::NotEnoughListening));
        assert_eq!(Verdict::AskedUnknown.as_str(), "asked_unknown");
    }

    #[test]
    fn asks_add_up_by_key_and_a_service_keeps_its_id() {
        let b = |known: Vec<(u32, u64)>, unknown: Vec<(&str, u64)>| DemandBucket { known, unknown: unknown.into_iter().map(|(k, n)| (k.to_string(), n)).collect(), ..Default::default() };
        let (one, two) = (b(vec![(13_935, 2)], vec![("spell:20034", 1), ("boots:agi:7", 3)]), b(vec![(13_935, 1)], vec![("spell:20034", 4), ("bad key", 9)]));
        let all = asks_by_key(&[&one, &two]);
        assert_eq!(all[&DemandKey::Spell(13_935)], 3);
        assert_eq!(all[&DemandKey::Spell(20_034)], 5);
        assert_eq!(all.len(), 3, "an odd key is left out");
        let s = ServiceRecord { character_id: "Player-1-0000000A".into(), id: derived_id(1_765_000_000, Some(13_935)), at: 1_765_000_000, spell_id: Some(13_935), money: 5_000, ..Default::default() };
        assert_eq!(s.id, "1765000000-13935");
        assert_eq!(derived_id(5, None), "5-0");
        assert_eq!(s.ledger_id(), ServiceRecord { tip: Some(5_000), ..s.clone() }.ledger_id(), "the same service whatever else it says");
        assert_eq!(s.ledger_id(), ServiceRecord { money: 5_001, items_value: Some(9), ..s.clone() }.ledger_id(), "more money later: the same line");
        assert_ne!(s.ledger_id(), ServiceRecord { id: "1765000000-13935-2".into(), ..s.clone() }.ledger_id(), "another id: another line");
        assert_ne!(s.ledger_id(), ServiceRecord { character_id: "Player-1-0000000B".into(), ..s.clone() }.ledger_id(), "another character's");
        assert!(s.ledger_id().starts_with("svc-"));
    }

    #[test]
    fn the_funnel_counts_every_ask_and_keeps_prepared_apart_from_sent() {
        let b = |generic: u64, known: u64, unknown: u64, (prepared, sent, opened, completed): (u64, u64, u64, u64)| DemandBucket {
            generic,
            known: vec![(13_935, known)],
            unknown: vec![("other:0:0".into(), unknown)],
            prepared,
            sent,
            opened,
            completed,
            ..Default::default()
        };
        let (one, two) = (b(2, 3, 1, (4, 2, 1, 1)), b(1, 1, 0, (1, 1, 1, 0)));
        let f = funnel(&[&one]);
        assert_eq!((f.requests, f.prepared, f.sent), (6, 4, 2));
        assert_eq!(f.share(f.sent), None, "under 10 requests: no share");
        let f = funnel(&[&one, &two, &one]);
        assert_eq!((f.requests, f.prepared, f.sent, f.opened, f.completed), (14, 9, 5, 3, 2));
        assert_eq!(f.share(f.sent), Some(5.0 / 14.0));
    }

    #[test]
    fn a_service_is_income_of_its_own_kind_and_no_item() {
        let s = ServiceRecord { character_id: "c".into(), at: 1_000, spell_id: Some(13_935), money: 12_000, tip: Some(9_000), mats: "mixed".into(), ..Default::default() };
        let e = s.ledger_entry("Enchant Boots - Agility");
        assert_eq!((e.kind, e.amount, e.quantity, e.item_id, e.counterparty.clone()), (EntryKind::Service, 12_000, 1, None, None));
        assert_eq!(EntryKind::parse(EntryKind::Service.as_str()), Some(EntryKind::Service));
        let r = crate::ledger::pnl(&[e], 0, 2_000);
        assert_eq!((r.income, r.expenses, r.realized_profit), (12_000, 0, 0), "income once; nothing bought or sold");
        assert!(r.items.is_empty(), "no item row");
    }
}
