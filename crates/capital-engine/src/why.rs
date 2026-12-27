//! Why a price stands where it stands ([`capital_core::moves`]), in words:
//! on the item's page, behind the "Why?" of a line of today's plan and,
//! through the units it sends (`moves` in the addon's data), in game.

use std::collections::{BTreeMap, HashMap};

use serde::{Deserialize, Serialize};

use capital_core::item::ItemInfo;
use capital_core::market::MarketKey;
use capital_core::moves::{self, Company, Moved, Offer};
use capital_core::pricing::PriceBook;
use capital_core::{ItemId, Timestamp, DAY};
use capital_store::{HistoryRow, Store};

use crate::i18n::{tr, trf};
use crate::settings::Settings;
use crate::Result;

/// An item's price against its usual one, as the pages say it.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct MoveView {
    pub moved: Moved,
    /// "The market price is 24% below the usual: 91s, usually 1g 20s."
    pub headline: String,
    /// The units on sale against the usual, the rest of its kind.
    pub facts: Vec<String>,
    /// How often such a price is half way back two days later, as measured
    /// on the whole market; and what follows for who has some or needs some.
    pub outlook: Option<String>,
    pub so: Option<String>,
}

/// The kinds of goods whose prices move together: the beginning of their
/// class and subclass in the item feeds. Gear moves piece by piece.
const KINDS: &[(&str, &str)] = &[
    ("trade", "herb"),
    ("trade", "metal"),
    ("trade", "cloth"),
    ("trade", "leather"),
    ("trade", "enchanting"),
    ("trade", "elemental"),
    ("trade", "cooking"),
    ("trade", "meat"),
    ("trade", "parts"),
    ("consumable", "potion"),
    ("consumable", "elixir"),
    ("consumable", "flask"),
    ("consumable", "scroll"),
    ("consumable", "food"),
    ("consumable", "explosive"),
    ("consumable", "bandage"),
];

/// A kind of [`KINDS`] in words.
fn kind_name(settings: &Settings, kind: usize) -> String {
    match KINDS[kind].1 {
        "herb" => tr(settings, "erbe", "herbs"),
        "metal" => tr(settings, "metalli e pietre", "metal and stone"),
        "cloth" => tr(settings, "stoffe", "cloth"),
        "leather" => tr(settings, "pelli", "leather"),
        "enchanting" => tr(settings, "materiali da incantamento", "enchanting materials"),
        "elemental" => tr(settings, "elementali", "elemental goods"),
        "cooking" | "meat" => tr(settings, "ingredienti di cucina", "cooking ingredients"),
        "parts" => tr(settings, "componenti", "parts"),
        "potion" => tr(settings, "pozioni", "potions"),
        "elixir" => tr(settings, "elisir", "elixirs"),
        "flask" => tr(settings, "tonici", "flasks"),
        "scroll" => tr(settings, "pergamene", "scrolls"),
        "food" => tr(settings, "cibi e bevande", "food and drink"),
        "explosive" => tr(settings, "esplosivi", "explosives"),
        _ => tr(settings, "bende", "bandages"),
    }
}

/// The place of an item's kind in [`KINDS`].
fn kind_of(item: &ItemInfo) -> Option<usize> {
    let class = item.class_name.as_deref()?.to_ascii_lowercase();
    let sub = item.subclass_name.as_deref()?.to_ascii_lowercase();
    KINDS.iter().position(|(c, s)| class.starts_with(c) && sub.starts_with(s))
}

/// How far each kind is from its usual prices at a house: the median of
/// its items that sell ([`moves::MIN_SOLD`] a day), by place in [`KINDS`].
pub(crate) fn kinds(book: &PriceBook) -> HashMap<usize, f64> {
    let mut by: HashMap<usize, Vec<f64>> = HashMap::new();
    for q in book.quotes().filter(|q| q.is_base() && q.market_value > 0 && q.sold_per_day.is_some_and(|s| s >= moves::MIN_SOLD)) {
        let (Some(kind), Some(usual)) = (book.item(q.item_id).and_then(kind_of), book.usual(q.item_id).filter(|u| *u > 0)) else { continue };
        by.entry(kind).or_default().push(q.market_value as f64 / usual as f64);
    }
    by.into_iter().filter_map(|(k, v)| Some((k, moves::kind_change(v)?))).collect()
}

/// The units on sale at the close of each day before the one of `at`, a
/// week back at most, from `since` on.
pub(crate) fn offers_before(rows: &[HistoryRow], at: Timestamp, since: Timestamp) -> Vec<u64> {
    let today = at.div_euclid(DAY);
    let mut days: BTreeMap<i64, u64> = BTreeMap::new();
    for r in rows.iter().filter(|r| r.at >= since) {
        let day = r.at.div_euclid(DAY);
        if day < today && day >= today - moves::DAYS {
            days.insert(day, r.quantity);
        }
    }
    days.into_values().collect()
}

/// An item's move at a house, on its latest prices, and how far its kind
/// moved. `None` without a price or a usual one.
pub(crate) fn move_of(db: &Store, market: &MarketKey, book: &PriceBook, at: Timestamp, item: ItemId) -> Result<Option<Moved>> {
    let (Some(q), Some(usual)) = (book.quote(item).filter(|q| q.is_base()), book.usual(item)) else { return Ok(None) };
    let since = book.fresh_since(item).unwrap_or(0).max(at - (moves::DAYS + 1) * DAY);
    let before = offers_before(&db.history(market, item, since)?, at, since);
    Ok(moves::moved(q.market_value, Some(usual), q.quantity, &before, book.sold_per_day(item)))
}

/// A share in whole per cent, with its sign: "-12%".
fn signed_percent(v: f64) -> String {
    let p = (v * 100.0).round() as i64;
    if p > 0 { format!("+{p}%") } else { format!("{p}%") }
}

/// A move in words.
pub(crate) fn words(settings: &Settings, m: &Moved, kind: Option<(usize, f64)>) -> MoveView {
    let coins = |c: i64| crate::analysis::coins(&settings.language, c);
    let (now, usual) = (coins(m.now), coins(m.usual));
    let percent = (m.change.abs() * 100.0).round() as i64;
    let args: &[(&str, &dyn std::fmt::Display)] = &[("p", &percent), ("now", &now), ("usual", &usual)];
    let headline = if !m.away() {
        trf(settings, "Il prezzo di mercato è quello solito: {usual}.", "The market price is the usual one: {usual}.", &[("usual", &usual)])
    } else if m.change >= 2.0 {
        let times = (m.change + 1.0).round() as i64;
        trf(settings, "Il prezzo di mercato è {n} volte il solito: {now}, di solito {usual}.", "The market price is {n} times the usual: {now}, usually {usual}.", &[("n", &times), ("now", &now), ("usual", &usual)])
    } else if m.change > 0.0 {
        trf(settings, "Il prezzo di mercato è il {p}% sopra il solito: {now}, di solito {usual}.", "The market price is {p}% above the usual: {now}, usually {usual}.", args)
    } else {
        trf(settings, "Il prezzo di mercato è il {p}% sotto il solito: {now}, di solito {usual}.", "The market price is {p}% below the usual: {now}, usually {usual}.", args)
    };
    let mut facts = Vec::new();
    if let (Some(offer), Some(before)) = (m.offer, m.usually_on_sale) {
        let before = before.round() as u64;
        let args: &[(&str, &dyn std::fmt::Display)] = &[("n", &m.on_sale), ("u", &before)];
        match offer {
            Offer::More => facts.push(trf(settings, "In vendita ce n'è più del solito: {n}, di solito {u}.", "More on sale than usual: {n}, usually {u}.", args)),
            Offer::Fewer => facts.push(trf(settings, "In vendita ce n'è meno del solito: {n}, di solito {u}.", "Fewer on sale than usual: {n}, usually {u}.", args)),
            Offer::Same if m.away() => facts.push(trf(settings, "In vendita ce n'è come al solito: {n}.", "As many on sale as usual: {n}.", &[("n", &m.on_sale)])),
            Offer::Same => {}
        }
    }
    if let (true, Some((k, change))) = (m.away(), kind) {
        let name = kind_name(settings, k);
        let c = signed_percent(change);
        let args: &[(&str, &dyn std::fmt::Display)] = &[("kind", &name), ("c", &c)];
        facts.push(match moves::company(m.change, change) {
            Company::Together => trf(settings, "Si muove tutta la categoria: {kind} {c}.", "Its whole kind moved: {kind} {c}.", args),
            Company::Alone => trf(settings, "Si muove da solo: il resto ({kind}) è fermo.", "It moved on its own: the rest ({kind}) stands still.", &[("kind", &name)]),
            Company::Against => trf(settings, "Il resto va dall'altra parte: {kind} {c}.", "The rest goes the other way: {kind} {c}.", args),
        });
    }
    let (mut outlook, mut so) = (None, None);
    if let Some(n) = m.back {
        let n = &n;
        if m.change > 0.0 {
            outlook = Some(trf(settings, "Rialzi così: {n} volte su 10, due giorni dopo, il prezzo è tornato almeno a metà strada verso il solito.", "Rises like this: {n} times in 10, two days later, the price was at least half way back to the usual one.", &[("n", n)]));
            so = Some(if *n >= 6 { tr(settings, "Se ne hai da vendere, meglio adesso; se ti serve, meglio aspettare.", "If you have some to sell, better now; if you need some, better wait.") } else { tr(settings, "Può rientrare o restare: chi ne ha da vendere prende oggi un prezzo sopra il solito.", "It may come back or stay: selling today brings more than usual.") });
        } else {
            outlook = Some(trf(settings, "Cali così: {n} volte su 10, due giorni dopo, il prezzo era risalito almeno a metà strada verso il solito.", "Falls like this: {n} times in 10, two days later, the price had come at least half way back to the usual one.", &[("n", n)]));
            so = Some(if *n <= 4 { tr(settings, "Se ti serve, non c'è fretta di comprare; il prezzo di prima difficilmente torna subito.", "If you need some, there is no hurry to buy; the old price is unlikely to be back soon.") } else { tr(settings, "Se ne hai, spesso conviene aspettare un paio di giorni; se ti serve, è un buon momento.", "If you have some, waiting a couple of days often pays; if you need some, it is a good moment.") });
        }
    }
    MoveView { moved: *m, headline, facts, outlook, so }
}

/// What is said of a bargain with much more on sale than usual
/// ([`moves::crowded`]); the addon's `W.CrowdText`.
pub(crate) fn crowd_words(settings: &Settings) -> String {
    let [with, others] = moves::CROWDED_FAIL;
    trf(settings, "In vendita ce n'è molto più del solito: di 100 affari così {a} non hanno reso, contro {b} degli altri.", "Much more on sale than usual: of 100 bargains like this {a} did not pay, against {b} of the others.", &[("a", &with), ("b", &others)])
}

/// What is said of a bargain that counts on the days ahead
/// ([`capital_core::trading::FlipOpportunity::ahead`]): on a price that fell
/// here alone coming back (`comeback`), or on a rise staying up; the addon's
/// `W.AheadText`.
pub(crate) fn ahead_words(settings: &Settings, comeback: bool) -> String {
    let [back, up] = capital_core::trading::AHEAD_PAID;
    if comeback {
        trf(settings, "Il prezzo è sceso soprattutto qui, non nelle altre case d'aste. Cali così di solito si recuperano in tre giorni, e l'affare conta su questo: di 10 così, {n} hanno reso.", "The price fell mostly here, not at the other auction houses. Falls like this usually recover within three days, and the bargain counts on it: of 10 like this, {n} paid.", &[("n", &back)])
    } else {
        trf(settings, "Il prezzo è salito in questi giorni, e una parte di un aumento di solito resta: il prezzo di rivendita ci conta. Di 10 affari così, {n} hanno reso.", "The price rose these days, and part of a rise usually stays: the resale price counts on it. Of 10 bargains like this, {n} paid.", &[("n", &up)])
    }
}

/// What a buyer of a bargain should know, if anything ([`ahead_words`],
/// [`crowd_words`]).
pub(crate) fn risk_words(settings: &Settings, f: &capital_core::trading::FlipOpportunity) -> Option<String> {
    let said: Vec<String> = f.ahead.then(|| ahead_words(settings, f.comeback)).into_iter().chain(f.crowded.map(|_| crowd_words(settings))).collect();
    (!said.is_empty()).then(|| said.join(" "))
}

/// The move with its kind's, in words ([`words`]).
pub(crate) fn view(settings: &Settings, book: &PriceBook, m: &Moved, item: ItemId, kinds: &HashMap<usize, f64>) -> MoveView {
    let kind = book.item(item).and_then(kind_of).and_then(|k| Some((k, *kinds.get(&k)?)));
    words(settings, m, kind)
}

/// A price of a house away from its usual one, for the addon (`moves` in
/// its data): the units on sale and the usual ones, and how far the rest
/// of its kind moved, in per cent.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct MoveExport {
    pub item_id: ItemId,
    pub on_sale: u64,
    pub usually: u64,
    pub kind: Option<i64>,
}

/// Every price of a house that what was measured speaks of
/// ([`Moved::back`]), by item.
pub(crate) fn for_addon(db: &Store, market: &MarketKey, book: &PriceBook, at: Timestamp) -> Result<Vec<MoveExport>> {
    let kinds = kinds(book);
    let mut out = Vec::new();
    for q in book.quotes().filter(|q| q.is_base()) {
        // (The history is read only for the prices that moved.)
        let away = moves::moved(q.market_value, book.usual(q.item_id), q.quantity, &[], None).is_some_and(|m| m.away());
        if !away || book.sold_per_day(q.item_id).map_or(true, |s| s < moves::MIN_SOLD) {
            continue;
        }
        let Some(m) = move_of(db, market, book, at, q.item_id)?.filter(|m| m.back.is_some()) else { continue };
        let kind = book.item(q.item_id).and_then(kind_of).and_then(|k| kinds.get(&k)).map(|c| (c * 100.0).round() as i64);
        out.push(MoveExport { item_id: q.item_id, on_sale: m.on_sale, usually: m.usually_on_sale.unwrap_or(0.0).round() as u64, kind });
    }
    out.sort_unstable_by_key(|m| m.item_id);
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn say(language: &str, m: &Moved, kind: Option<(usize, f64)>) -> Vec<String> {
        let v = words(&Settings { language: language.into(), ..Default::default() }, m, kind);
        std::iter::once(v.headline).chain(v.facts).chain(v.outlook).chain(v.so).collect()
    }

    #[test]
    fn a_move_is_said_as_facts_and_what_usually_follows() {
        let week = [250, 240, 260];
        let up = moves::moved(13_000, Some(10_000), 480, &week, Some(12.0)).unwrap();
        assert_eq!(say("en", &up, Some((0, 0.01))), [
            "The market price is 30% above the usual: 1g 30s, usually 1g.",
            "More on sale than usual: 480, usually 250.",
            "It moved on its own: the rest (herbs) stands still.",
            "Rises like this: 8 times in 10, two days later, the price was at least half way back to the usual one.",
            "If you have some to sell, better now; if you need some, better wait.",
        ]);
        let down = moves::moved(7_600, Some(10_000), 260, &week, Some(12.0)).unwrap();
        assert_eq!(say("it", &down, Some((0, -0.12))), [
            "Il prezzo di mercato è il 24% sotto il solito: 76s, di solito 1g.",
            "In vendita ce n'è come al solito: 260.",
            "Si muove tutta la categoria: erbe -12%.",
            "Cali così: 4 volte su 10, due giorni dopo, il prezzo era risalito almeno a metà strada verso il solito.",
            "Se ti serve, non c'è fretta di comprare; il prezzo di prima difficilmente torna subito.",
        ]);
        let far = moves::moved(31_000, Some(10_000), 100, &week, Some(1.0)).unwrap();
        assert_eq!(say("en", &far, None), ["The market price is 3 times the usual: 3g 10s, usually 1g.", "Fewer on sale than usual: 100, usually 250."], "it hardly sells: the facts alone");
        let still = moves::moved(10_200, Some(10_000), 250, &week, Some(12.0)).unwrap();
        assert_eq!(say("en", &still, Some((0, -0.2))), ["The market price is the usual one: 1g."]);
    }

    #[test]
    fn a_kind_is_known_by_its_name_in_the_feeds() {
        let item = |class: &str, sub: &str| ItemInfo { class_name: Some(class.into()), subclass_name: Some(sub.into()), ..ItemInfo::named(1, "x") };
        let name = |class: &str, sub: &str| kind_of(&item(class, sub)).map(|k| kind_name(&Settings { language: "en".into(), ..Default::default() }, k));
        assert_eq!(name("Tradeskill", "Herb"), Some("herbs".to_string()));
        assert_eq!(name("Trade Goods", "Metal & Stone"), Some("metal and stone".to_string()));
        assert_eq!(name("Consumable", "Potion"), Some("potions".to_string()));
        assert_eq!(name("Armor", "Cloth"), None);
        assert_eq!(name("Recipe", "Cooking"), None);
    }

    #[test]
    fn the_units_of_the_days_before() {
        let row = |day: i64, hour: i64, quantity: u64| HistoryRow { at: day * DAY + hour * 3_600, min_buyout: 1, market_value: 1, quantity };
        let rows = [row(90, 1, 9), row(94, 1, 5), row(94, 23, 6), row(96, 2, 7), row(99, 4, 8), row(100, 1, 1), row(100, 5, 2)];
        assert_eq!(offers_before(&rows, 100 * DAY + 6 * 3_600, 0), [6, 7, 8], "each day's last, today's and those over a week back left out");
        assert_eq!(offers_before(&rows, 100 * DAY + 6 * 3_600, 96 * DAY), [7, 8]);
    }
}
