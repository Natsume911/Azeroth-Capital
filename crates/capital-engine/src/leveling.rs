//! The leveling path of a profession for a character, in words: the steps
//! of [`capital_core::leveling`] with names, sums and places.
//!
//! How ranks are learned comes from `data/professions.json`, which says for
//! each fact whether it is the game's own data, the original game's rule
//! (not confirmed on Forever) or confirmed on Forever. The texts say which.

use std::collections::{HashMap, HashSet};

use serde::{Deserialize, Serialize};

use capital_core::character::{Character, Location};
use capital_core::leveling::{self as core, colour, Colour, LevelingInput, LevelingParams, Rank, ReagentSource, RecipeSource, SkillRecipe, Step, Stop, TrainerFact};
use capital_core::market::MarketKey;
use capital_core::pricing::PriceBook;

use crate::analysis::{book_for, coins, tr};
use crate::{Engine, Result, Settings};

const GUIDE: &str = include_str!("../data/professions.json");

/// The professions a path can be worked out for (those with recipes), with
/// their names in Italian and English.
pub const PROFESSIONS: [(&str, &str, &str); 9] = [
    ("alchemy", "Alchimia", "Alchemy"),
    ("blacksmithing", "Forgiatura", "Blacksmithing"),
    ("cooking", "Cucina", "Cooking"),
    ("enchanting", "Incantamento", "Enchanting"),
    ("engineering", "Ingegneria", "Engineering"),
    ("first-aid", "Primo soccorso", "First Aid"),
    ("leatherworking", "Conciatura", "Leatherworking"),
    ("mining", "Estrazione", "Mining"),
    ("tailoring", "Sartoria", "Tailoring"),
];

/// The slug of a profession from its name in either language or the slug.
pub fn profession_slug(name: &str) -> Option<&'static str> {
    let n = name.trim().to_lowercase();
    PROFESSIONS.iter().find(|(slug, it, en)| n == *slug || n == it.to_lowercase() || n == en.to_lowercase() || n == slug.replace('-', " ")).map(|p| p.0)
}

fn profession_name(settings: &Settings, slug: &str) -> String {
    PROFESSIONS.iter().find(|p| p.0 == slug).map(|p| tr(settings, p.1, p.2)).unwrap_or_else(|| slug.to_string())
}

#[derive(Clone, Debug, Deserialize)]
struct Guide {
    ranks: Vec<Rank>,
    #[serde(default)]
    requirements_basis: String,
    /// A sentence about a rank that holds for every profession (`it`, `en`).
    #[serde(default)]
    rank_notes: HashMap<String, HashMap<String, String>>,
    #[serde(default)]
    professions: HashMap<String, GuideProfession>,
}

#[derive(Clone, Debug, Default, Deserialize)]
struct GuideProfession {
    #[serde(default)]
    ranks: HashMap<String, GuideRank>,
    /// Recipes that come with the profession itself (spell ids).
    #[serde(default)]
    starter: Vec<u32>,
}

#[derive(Clone, Debug, Deserialize)]
struct GuideRank {
    /// `trainer`, `book` or `quest`.
    how: String,
    #[serde(default)]
    basis: String,
    /// The book's or the quest's name.
    #[serde(default)]
    what: Option<String>,
    #[serde(default)]
    from_skill: Option<u32>,
    #[serde(default)]
    needs: Vec<(String, u32)>,
    #[serde(default)]
    places: Vec<Place>,
}

/// Every place of the guide with a position: (profession, rank, place).
pub(crate) fn rank_places() -> Vec<(String, String, Place)> {
    let g = guide();
    let mut out = Vec::new();
    for (slug, p) in &g.professions {
        for (rank, r) in &p.ranks {
            for place in r.places.iter().filter(|p| p.map.is_some() && p.x.is_some() && p.y.is_some()) {
                out.push((slug.clone(), rank.clone(), place.clone()));
            }
        }
    }
    out.sort_by(|a, b| a.2.npc.cmp(&b.2.npc).then(a.0.cmp(&b.0)));
    out
}

/// Where a rank is learned.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Place {
    /// `alliance`, `horde` or `both`.
    pub faction: String,
    pub npc: String,
    pub zone: String,
    #[serde(default)]
    pub area: Option<String>,
    /// Where the NPC stands, when public NPC pages give it: the zone's
    /// uiMapID and x, y in percent.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub map: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub x: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub y: Option<f64>,
}

fn guide() -> Guide {
    serde_json::from_str(GUIDE).expect("data/professions.json is checked by a test")
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct LevelingReagent {
    pub item_id: u32,
    pub name: String,
    pub quantity: u64,
    /// Taken from the bags, the bank or an earlier step.
    pub have: u64,
    pub buy: u64,
    /// Units the house does not list right now.
    pub short: u64,
    pub cost: i64,
    /// `auction`, `vendor` or `craft` (made with another recipe, named in
    /// `made_with`).
    pub source: String,
    pub made_with: String,
    /// The reagent this material is for (0: the step's own reagent).
    pub via: u32,
}

/// A step of the path: a stretch on one recipe, or a rank to learn.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct LevelingStep {
    /// `craft` or `rank`.
    pub kind: String,
    /// The recipe's name, or the rank in the app's language.
    pub title: String,
    pub from: u32,
    pub to: u32,
    // ---- craft
    pub spell_id: u32,
    pub yellow: u32,
    pub grey: u32,
    pub crafts: u64,
    pub expected: f64,
    pub cost: i64,
    pub recipe_cost: i64,
    pub recovered: i64,
    pub net: i64,
    /// The chance that `crafts` are enough, and the crafts that are enough
    /// 19 times in 20 and 99 in 100.
    pub enough: f64,
    pub crafts_95: u64,
    pub crafts_99: u64,
    /// For a rank: what its book or its quest's items cost at the house.
    pub extra_cost: i64,
    /// `known`, `trainer` (seen in a trainer's window), `trainer_estimated`,
    /// `vendor` or `auction` (an item to buy).
    pub learn: String,
    pub learn_skill: u32,
    pub learn_item: u32,
    pub reagents: Vec<LevelingReagent>,
    pub product_id: u32,
    pub product: String,
    pub made: u64,
    pub kept: u64,
    pub to_auction: u64,
    pub to_vendor: u64,
    // ---- rank
    /// `apprentice` … `artisan`.
    pub rank: String,
    pub level: u32,
    pub from_skill: u32,
    /// `trainer`, `book` or `quest`.
    pub how: String,
    pub places: Vec<Place>,
    /// Where the rank's facts come from: `game`, `original`, `forever`.
    pub basis: String,
    /// The step in sentences, the sum included (the tooltip's lines).
    pub lines: Vec<String>,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct LevelingBuy {
    pub item_id: u32,
    pub name: String,
    pub quantity: u64,
    pub short: u64,
    pub total: i64,
    pub vendor: bool,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct LevelingView {
    pub profession: String,
    pub profession_name: String,
    pub character_id: String,
    pub character: String,
    pub skill: u32,
    pub cap: u32,
    pub level: u32,
    pub to: u32,
    pub target: u32,
    pub steps: Vec<LevelingStep>,
    pub shopping: Vec<LevelingBuy>,
    pub cost_materials: i64,
    pub cost_recipes: i64,
    pub recovered: i64,
    pub net: i64,
    pub crafts: u64,
    /// What the ranks on the way ask for beyond the crafts: a book, the
    /// items of a quest, at the house's prices (0 when none is priced).
    pub rank_costs: i64,
    /// Crafts over the average that make every stretch sure 19 times in 20.
    pub spare_crafts: u64,
    /// Why the path ends before the target, in words (empty when it does not).
    pub stop: String,
    pub notes: Vec<String>,
    pub market: String,
    pub priced_at: i64,
    /// What the path costs net, as a range: the crafts each stretch may
    /// need (19 times in 20 is planned), and what the products sold at
    /// auction may fetch ("about 85g (70 to 110)"); a point and "first
    /// estimate" without the house's price bands.
    pub cost_outcome: Option<capital_core::outcome::Outcome>,
}

/// The net cost of a path as a range ([`LevelingView::cost_outcome`]):
/// each stretch's crafts drawn around the expected number (the 19 in 20
/// planned is its 95th percentile), its materials and products in
/// proportion; the products sold at auction drawn from their class's band
/// three days on. A positive figure is a cost.
pub fn path_outcome(v: &LevelingView, book: &capital_core::pricing::PriceBook, bands: Option<&capital_core::calibration::PriceBands>, draws: &capital_core::outcome::Draws) -> capital_core::outcome::Outcome {
    use capital_core::outcome::{item_class, key, Evidence, Outcome, Sample};
    let point = Outcome::point(v.net, Evidence::FirstEstimate);
    let Some(bands) = bands else { return point };
    let fixed = (v.cost_recipes + v.rank_costs) as f64;
    let mut s = Sample::constant(draws.scenarios, fixed);
    let mut cases = u32::MAX;
    for (i, st) in v.steps.iter().enumerate().filter(|(_, st)| st.kind == "craft" && st.crafts > 0) {
        let sold = st.to_auction + st.to_vendor;
        let auction_share = if sold > 0 { st.to_auction as f64 / sold as f64 } else { 0.0 };
        let at_auction = st.recovered as f64 * auction_share;
        let at_vendor = st.recovered as f64 - at_auction;
        let band = if at_auction > 0.0 {
            let c = item_class(book, st.product_id);
            match bands.band(3.0, c.0, c.1) {
                Ok((q, n)) => {
                    cases = cases.min(n);
                    Some(q)
                }
                Err(e) => return Outcome { evidence: e, ..point },
            }
        } else {
            None
        };
        let sd = (st.crafts_95 as f64 - st.expected).max(0.0) / 1.645;
        for (k, x) in s.0.iter_mut().enumerate() {
            let need = (st.expected + sd * draws.z(k, key(i as u32, 7))).max(0.0);
            let ratio = need / st.crafts as f64;
            let resale = at_vendor + band.map_or(at_auction, |q| at_auction * q.at_z(draws.z(k, key(st.product_id, 6))).exp());
            *x += ratio * (st.cost as f64 - resale);
        }
    }
    // A cost has no chance of a loss to show.
    Outcome { p_loss: None, ..s.outcome(Evidence::Market, if cases == u32::MAX { bands.cases } else { cases }) }
}

/// Who the path is for.
struct Subject {
    character_id: String,
    name: String,
    faction: String,
    skill: u32,
    cap: u32,
    level: u32,
    /// Known recipes by the client's spell id, and by the Web API's id.
    known: HashSet<u32>,
    known_recipes: HashSet<u32>,
    stock: HashMap<u32, u64>,
}

fn rank_name(settings: &Settings, key: &str) -> String {
    match key {
        "apprentice" => tr(settings, "Apprendista", "Apprentice"),
        "journeyman" => tr(settings, "Lavorante", "Journeyman"),
        "expert" => tr(settings, "Esperto", "Expert"),
        "artisan" => tr(settings, "Artigiano", "Artisan"),
        other => other.to_string(),
    }
}

fn colour_name(settings: &Settings, c: Colour) -> String {
    match c {
        Colour::Orange => tr(settings, "arancione", "orange"),
        Colour::Yellow => tr(settings, "gialla", "yellow"),
        Colour::Green => tr(settings, "verde", "green"),
        Colour::Grey => tr(settings, "grigia", "grey"),
    }
}

fn place_text(p: &Place) -> String {
    match &p.area {
        Some(area) => format!("{} ({}, {})", p.npc, p.zone, area),
        None => format!("{} ({})", p.npc, p.zone),
    }
}

/// What the rank's facts rest on, as a closing sentence.
fn basis_text(settings: &Settings, basis: &str) -> Option<String> {
    match basis {
        "original" => Some(tr(settings, "Come nel gioco originale: su Forever non è ancora confermato.", "As in the original game: not confirmed on Forever yet.")),
        "guides" => Some(tr(settings, "Così lo riportano le guide su Forever; non verificato in gioco.", "As Forever guides report it; not checked in game.")),
        _ => None,
    }
}

#[allow(clippy::too_many_arguments)]
fn build(settings: &Settings, book: &PriceBook, market: &MarketKey, recipes: &[SkillRecipe], trainer: &HashMap<u32, TrainerFact>, trainer_reach: Option<u32>, profession: &str, who: &Subject) -> LevelingView {
    let g = guide();
    let overrides = g.professions.get(profession).cloned().unwrap_or_default();
    let ranks: Vec<Rank> = g
        .ranks
        .iter()
        .map(|r| Rank { from_skill: overrides.ranks.get(&r.key).and_then(|o| o.from_skill).unwrap_or(r.from_skill), ..r.clone() })
        .collect();
    let lead = core::trainer_lead(recipes, profession).unwrap_or(5);
    let params = LevelingParams { trainer_lead: lead, ..Default::default() };
    // The recipes that come with the profession are known as soon as it is
    // learned, whatever the character's list says.
    let mut known = who.known.clone();
    known.extend(overrides.starter.iter().copied());
    let input = LevelingInput { profession, skill: who.skill, cap: who.cap, level: who.level, recipes, known: &known, known_recipes: &who.known_recipes, ranks: &ranks, trainer, trainer_reach, stock: &who.stock };
    let plan = core::plan(book, &input, &params);
    let names: HashMap<u32, &str> = recipes.iter().map(|r| (r.spell_id, r.name.as_str())).collect();
    let t = |it: &str, en: &str| tr(settings, it, en);
    let usual = core::trainer_usual_lead(recipes, profession).unwrap_or(lead).max(lead);
    // An item of the house by its name (a rank's book, a quest's items).
    let by_name = |name: &str| book.quotes().find(|q| book.name(q.item_id).eq_ignore_ascii_case(name)).map(|q| q.item_id);
    let (mut rank_costs, mut spare_crafts) = (0i64, 0u64);

    let mut steps = Vec::new();
    for s in &plan.steps {
        match s {
            Step::Rank(r) => {
                let how = overrides.ranks.get(&r.rank.key);
                let places: Vec<Place> = how.map(|h| h.places.iter().filter(|p| p.faction == "both" || p.faction == who.faction || who.faction.is_empty()).cloned().collect()).unwrap_or_default();
                let name = rank_name(settings, &r.rank.key);
                let mut extra_cost = 0i64;
                let mut lines = vec![if r.rank.level > 1 {
                    format!("{} ({} {}): {} {}, {} {}.", name, t("fino a", "up to"), r.rank.cap, t("dal livello", "from level"), r.rank.level, t("da abilità", "from skill"), r.rank.from_skill)
                } else {
                    format!("{} ({} {}).", name, t("fino a", "up to"), r.rank.cap)
                }];
                let listed = places.iter().map(place_text).collect::<Vec<_>>().join("; ");
                match how {
                    Some(h) if h.how == "book" => {
                        let what = h.what.clone().unwrap_or_default();
                        lines.push(format!("{} «{}»: {}.", t("Si impara da un libro venduto da un mercante,", "Learned from a book sold by a merchant,"), what, listed));
                        // The merchant's price is not in the data; the house's is.
                        if let Some(a) = by_name(&what).and_then(|id| book.acquire(id, 1)) {
                            extra_cost += a.total;
                            lines.push(format!(
                                "{} {} {}",
                                t("Il libro oggi costa", "The book costs"),
                                coins(a.total),
                                if a.source == capital_core::pricing::PriceSource::Vendor {
                                    t("dal mercante.", "at the merchant.")
                                } else {
                                    t("all'asta (il prezzo del mercante non è nei dati: di solito è più basso).", "at the auction house today (the merchant's price is not in the data: it is usually lower).")
                                }
                            ));
                        }
                    }
                    Some(h) if h.how == "quest" => {
                        lines.push(format!("{} «{}»: {}.", t("Si impara con la missione", "Learned with the quest"), h.what.clone().unwrap_or_default(), listed));
                        if !h.needs.is_empty() {
                            let mut priced = true;
                            let needs = h
                                .needs
                                .iter()
                                .map(|(n, q)| {
                                    let have = by_name(n).map(|id| who.stock.get(&id).copied().unwrap_or(0)).unwrap_or(0).min(*q as u64);
                                    let buy = *q as u64 - have;
                                    match by_name(n).and_then(|id| book.acquire(id, buy)) {
                                        Some(a) if buy > 0 => {
                                            extra_cost += a.total;
                                            format!("{q} × {n} ({})", coins(a.total))
                                        }
                                        Some(_) => format!("{q} × {n} ({})", t("li hai", "you have them")),
                                        None => {
                                            priced = false;
                                            format!("{q} × {n}")
                                        }
                                    }
                                })
                                .collect::<Vec<_>>()
                                .join(", ");
                            lines.push(format!("{}: {}.", t("La missione chiede", "The quest asks for"), needs));
                            if extra_cost > 0 {
                                lines.push(format!(
                                    "{} {}{}",
                                    t("In tutto, ai prezzi di oggi:", "In all, at today's prices:"),
                                    coins(extra_cost),
                                    if priced { ".".to_string() } else { t(", più ciò che l'asta non ha in vendita.", ", plus what the house does not list.") }
                                ));
                            }
                        }
                    }
                    Some(_) if !listed.is_empty() => lines.push(format!("{}: {}.", t("Dall'istruttore", "From the trainer"), listed)),
                    _ => lines.push(t("Da un istruttore della professione.", "From a trainer of the profession.")),
                }
                if let Some(note) = g.rank_notes.get(&r.rank.key).and_then(|n| n.get(if settings.language == "en" { "en" } else { "it" })) {
                    lines.push(note.clone());
                }
                let basis = how.map(|h| h.basis.clone()).filter(|b| !b.is_empty()).unwrap_or_else(|| g.requirements_basis.clone());
                lines.extend(basis_text(settings, &basis));
                steps.push(LevelingStep {
                    kind: "rank".into(),
                    title: name,
                    from: r.at,
                    to: r.rank.cap,
                    rank: r.rank.key.clone(),
                    level: r.rank.level,
                    from_skill: r.rank.from_skill,
                    how: how.map(|h| h.how.clone()).unwrap_or_else(|| "trainer".into()),
                    places,
                    basis,
                    lines,
                    extra_cost,
                    ..Default::default()
                });
                rank_costs += extra_cost;
            }
            Step::Craft(c) => {
                let mut lines = Vec::new();
                let points = c.to - c.from;
                lines.push(format!(
                    "{} {} {} {}: {} {} ({} {}).",
                    t("Da", "From"),
                    c.from,
                    t("a", "to"),
                    c.to,
                    t("circa", "about"),
                    plural(settings, c.crafts, "creazione", "creazioni", "craft", "crafts"),
                    points,
                    if points == 1 { t("punto", "point") } else { t("punti", "points") }
                ));
                // Colours along the stretch.
                let (first, last) = (colour(c.yellow, c.grey, c.from), colour(c.yellow, c.grey, c.to - 1));
                let end_chance = (core::chance(c.yellow, c.grey, c.to - 1, 0.0) * 100.0).round() as u32;
                lines.push(if last == Colour::Orange {
                    t("Arancione per tutto il tratto: ogni creazione dà un punto.", "Orange all the way: every craft gives a point.")
                } else if first == Colour::Orange {
                    format!(
                        "{} {}, {} {}: {} {}% {} {}.",
                        t("Arancione fino a", "Orange up to"),
                        c.yellow,
                        t("poi", "then"),
                        colour_name(settings, last),
                        t("la probabilità di un punto scende fino al", "the chance of a point falls to"),
                        end_chance,
                        t("a", "at"),
                        c.to - 1
                    )
                } else {
                    let start_chance = (core::chance(c.yellow, c.grey, c.from, 0.0) * 100.0).round() as u32;
                    format!(
                        "{} {}: {} {}% {} {}%.",
                        t("Non più arancione, colore", "No longer orange, colour"),
                        if first == last { colour_name(settings, first) } else { format!("{} → {}", colour_name(settings, first), colour_name(settings, last)) },
                        t("la probabilità di un punto va dal", "the chance of a point goes from"),
                        start_chance,
                        t("al", "to"),
                        end_chance
                    )
                });
                // An average is short about half the times: say how often
                // these crafts are enough, and how many make it sure.
                if c.crafts_95 > c.crafts {
                    spare_crafts += c.crafts_95 - c.crafts;
                    lines.push(format!(
                        "{} {} {}% {}; {} {} ({} {}). {}",
                        c.crafts,
                        t("è la media: bastano circa nel", "is the average: enough about"),
                        (c.enough * 100.0).round() as u32,
                        t("dei casi", "of the times"),
                        t("per starci 19 volte su 20 contane", "to be sure 19 times in 20 count"),
                        c.crafts_95,
                        t("99 su 100:", "99 in 100:"),
                        c.crafts_99,
                        t("I materiali che avanzano si rivendono.", "The materials left over can be sold again.")
                    ));
                }
                let (learn, learn_skill, learn_item) = match &c.source {
                    RecipeSource::Known => ("known".to_string(), 0, 0),
                    RecipeSource::Trainer { skill, estimated: true, .. } => {
                        // The game's files do not say at which skill a
                        // trainer teaches: the path counts on the cautious
                        // guess, and says the usual one to ask from.
                        let early = c.yellow.saturating_sub(usual).max(1);
                        lines.push(if early < *skill {
                            format!(
                                "{} {} {} {} {} {} ({}).",
                                t("La ricetta: dall'istruttore. Chiedila da abilità", "The recipe: from the trainer. Ask for it from skill"),
                                early,
                                t("(le ricette di questa professione si imparano di solito", "(recipes of this profession are usually learned"),
                                usual,
                                t("punti prima di diventare gialle); il percorso conta di averla al più tardi a", "points before they turn yellow); the path counts on having it by"),
                                skill,
                                t("stime: i file del gioco non dicono a che abilità la insegna; apri un istruttore con l'addon e diventa un dato", "estimates: the game's files do not say at which skill it is taught; open a trainer with the addon and it becomes a fact")
                            )
                        } else {
                            format!(
                                "{} {} ({}).",
                                t("La ricetta: dall'istruttore, intorno ad abilità", "The recipe: from the trainer, around skill"),
                                skill,
                                t("stima: i file del gioco non dicono a che abilità la insegna; apri un istruttore con l'addon e diventa un dato", "an estimate: the game's files do not say at which skill it is taught; open a trainer with the addon and it becomes a fact")
                            )
                        });
                        ("trainer_estimated".to_string(), *skill, 0)
                    }
                    RecipeSource::Trainer { skill, cost, .. } => {
                        lines.push(match cost {
                            Some(cost) => format!("{} {} ({}).", t("La ricetta: dall'istruttore da abilità", "The recipe: from the trainer from skill"), skill, coins(*cost)),
                            None => format!("{} {}.", t("La ricetta: dall'istruttore da abilità", "The recipe: from the trainer from skill"), skill),
                        });
                        ("trainer".to_string(), *skill, 0)
                    }
                    RecipeSource::Item { item_id, price, vendor } => {
                        lines.push(format!(
                            "{} «{}», {} {}.",
                            t("La ricetta: dall'oggetto", "The recipe: from the item"),
                            book.name(*item_id),
                            coins(*price),
                            if *vendor { t("da un mercante", "from a merchant") } else { t("all'asta", "at the auction house") }
                        ));
                        (if *vendor { "vendor" } else { "auction" }.to_string(), 0, *item_id)
                    }
                };
                let mut reagents = Vec::new();
                let mut parts = Vec::new();
                for r in &c.reagents {
                    let name = book.name(r.item_id);
                    let made_with = r.made_with.and_then(|id| names.get(&id).copied()).unwrap_or_default().to_string();
                    let source = match r.source {
                        ReagentSource::Auction => "auction",
                        ReagentSource::Vendor => "vendor",
                        ReagentSource::Craft => "craft",
                    };
                    let mut part = format!("{} × {}", r.quantity, name);
                    let mut detail = Vec::new();
                    if r.have > 0 {
                        detail.push(format!("{} {}", r.have, t("li hai", "you have")));
                    }
                    match r.source {
                        ReagentSource::Craft => detail.push(format!("{} {} «{}»", r.quantity - r.have, t("li fai con", "made with"), made_with)),
                        _ if r.buy > 0 => detail.push(format!("{} {} {}", r.buy, if r.source == ReagentSource::Vendor { t("dal mercante,", "from a merchant,") } else { t("all'asta,", "at auction,") }, coins(r.cost))),
                        _ => {}
                    }
                    if r.short > 0 {
                        detail.push(format!("{} {}", r.short, t("non in vendita ora", "not on sale now")));
                    }
                    if !detail.is_empty() {
                        part.push_str(&format!(" ({})", detail.join("; ")));
                    }
                    parts.push(part);
                    reagents.push(LevelingReagent { item_id: r.item_id, name, quantity: r.quantity, have: r.have, buy: r.buy, short: r.short, cost: r.cost, source: source.into(), made_with, via: r.via.unwrap_or(0) });
                }
                lines.push(format!("{}: {}. {} {}.", t("Materiali", "Materials"), parts.join(", "), t("Da comprare:", "To buy:"), coins(c.cost)));
                if c.product_id > 0 && c.made > 0 {
                    let mut fate = Vec::new();
                    if c.kept > 0 {
                        fate.push(format!("{} {}", c.kept, t("servono a un passo successivo", "go into a later step")));
                    }
                    if c.to_auction > 0 {
                        fate.push(format!("{} {}", c.to_auction, t("all'asta", "to the auction house")));
                    }
                    if c.to_vendor > 0 {
                        fate.push(format!("{} {}", c.to_vendor, t("al mercante", "to a merchant")));
                    }
                    let unsold = c.made - c.kept - c.to_auction - c.to_vendor;
                    if unsold > 0 {
                        fate.push(format!("{} {}", unsold, t("senza valore noto", "of no known value")));
                    }
                    lines.push(format!("{} {} × {}: {}. {} {}.", t("Ne escono", "It makes"), c.made, book.name(c.product_id), fate.join(", "), t("Ne ricavi", "You get back"), coins(c.recovered)));
                }
                let net = c.net();
                lines.push(if net > 0 {
                    format!("{} {}: {} {}.", t("Costo netto", "Net cost"), coins(net), coins(net / points.max(1) as i64), t("a punto", "a point"))
                } else {
                    format!("{} {}.", t("Si ripaga: ne esci con", "It pays for itself: you come out with"), coins(-net))
                });
                steps.push(LevelingStep {
                    kind: "craft".into(),
                    title: c.name.clone(),
                    from: c.from,
                    to: c.to,
                    spell_id: c.spell_id,
                    yellow: c.yellow,
                    grey: c.grey,
                    crafts: c.crafts,
                    expected: c.expected_crafts,
                    cost: c.cost,
                    recipe_cost: c.recipe_cost,
                    recovered: c.recovered,
                    net,
                    enough: c.enough,
                    crafts_95: c.crafts_95,
                    crafts_99: c.crafts_99,
                    learn,
                    learn_skill,
                    learn_item,
                    reagents,
                    product_id: c.product_id,
                    product: if c.product_id > 0 { book.name(c.product_id) } else { String::new() },
                    made: c.made,
                    kept: c.kept,
                    to_auction: c.to_auction,
                    to_vendor: c.to_vendor,
                    lines,
                    ..Default::default()
                });
            }
        }
    }

    let stop = match &plan.stop {
        None => String::new(),
        Some(Stop::Level { rank, needs, have, cap }) => format!(
            "{} {}: {} {} {} {} ({} {}).",
            t("Il percorso si ferma a", "The path stops at"),
            cap,
            t("il rango", "the rank"),
            rank_name(settings, rank),
            t("chiede il livello", "needs level"),
            needs,
            t("sei al", "you are"),
            have
        ),
        // Smelting only goes so far: the rest of Mining is mined.
        Some(Stop::NoRecipe { skill }) if profession == "mining" => format!(
            "{} {}: {}",
            t("La fusione porta Estrazione fino a", "Smelting takes Mining to"),
            skill,
            t("da lì si sale estraendo dai filoni, non fondendo.", "from there it rises by mining veins, not by smelting.")
        ),
        Some(Stop::NoRecipe { skill }) => format!(
            "{} {}: {}",
            t("Il percorso si ferma a", "The path stops at"),
            skill,
            t(
                "nessuna ricetta che si può imparare e prezzare dà punti da lì (manca il prezzo di un materiale, o la ricetta non è in vendita).",
                "no recipe that can be learned and priced gives points from there (a material has no price, or the recipe is not on sale)."
            )
        ),
    };
    let mut notes = Vec::new();
    if !plan.steps.is_empty() {
        notes.push(t(
            "Le creazioni sono attese, non certe: tra giallo e grigio la probabilità di un punto scende in linea retta. È la regola del gioco originale, mai pubblicata da Blizzard e non misurata su Forever.",
            "The crafts are expected, not sure: between yellow and grey the chance of a point falls in a straight line. That is the original game's rule, never published by Blizzard and not measured on Forever.",
        ));
        notes.push(t(
            "Il percorso conta 50c per il tempo di ogni creazione e 10s per ogni cambio di ricetta: così non salta da una ricetta all'altra per risparmiare pochi rami. Un prodotto conta al prezzo d'asta solo se se ne vendono almeno due al giorno, e per quanti la tua asta ne assorbe in una settimana; gli altri vanno al mercante.",
            "The path counts 50c for the time of each craft and 10s for each change of recipe, so it does not hop between recipes to save a few coppers. A product counts at the auction price only when at least two sell a day, and for as many as your house takes in a week; the others go to a merchant.",
        ));
    }
    if rank_costs > 0 {
        notes.push(format!(
            "{} {} {}",
            t("Oltre alle creazioni, i ranghi sul percorso chiedono un libro o gli oggetti di una missione:", "Beyond the crafts, the ranks on the way ask for a book or the items of a quest:"),
            coins(rank_costs),
            t("ai prezzi di oggi, non contati nel netto qui sopra (sono nel passo di ogni rango).", "at today's prices, not counted in the net above (they are in each rank's step).")
        ));
    }
    if spare_crafts > 0 {
        notes.push(format!(
            "{} {} {}",
            t("Le creazioni sono medie: con i soli materiali della lista un tratto non tutto arancione riesce poco più di una volta su due. Per riuscire 19 volte su 20 in ogni tratto servono in tutto", "The crafts are averages: with the list's materials alone a stretch that is not orange all the way succeeds little more than one time in two. To succeed 19 times in 20 on every stretch it takes"),
            plural(settings, spare_crafts, "creazione in più", "creazioni in più", "more craft", "more crafts"),
            t("(nel dettaglio di ogni passo); quello che avanza si rivende.", "in all (in each step's detail); what is left over can be sold again.")
        ));
    }
    if plan.estimated > 0 {
        notes.push(format!(
            "{} {} {} {} {}",
            plan.estimated,
            if plan.estimated == 1 {
                t("ricetta del percorso viene dall'istruttore a un'abilità stimata:", "recipe of the path comes from the trainer at an estimated skill:")
            } else {
                t("ricette del percorso vengono dall'istruttore a un'abilità stimata:", "recipes of the path come from the trainer at an estimated skill:")
            },
            lead,
            t("punti prima di diventare gialle, come il quarto più prudente delle ricette di questa professione che si imparano da un oggetto.", "points before they turn yellow, like the most cautious quarter of this profession's recipes that are learned from an item."),
            t("Se l'istruttore non la offre ancora, continua con la ricetta di prima.", "If the trainer does not offer it yet, go on with the recipe before it.")
        ));
    }
    if !plan.unlisted.is_empty() {
        let mut left: Vec<&str> = plan.unlisted.iter().filter_map(|id| names.get(id).copied()).collect();
        left.sort();
        let more = left.len().saturating_sub(6);
        left.truncate(6);
        notes.push(format!(
            "{} {}{}: {}",
            t("Lasciate fuori dal percorso:", "Left out of the path:"),
            left.join(", "),
            if more > 0 { format!(" {} {more}", t("e altre", "and another")) } else { String::new() },
            t(
                "nessun oggetto le insegna e l'istruttore che hai aperto in gioco, che elenca ciò che si insegna a quell'abilità, non le ha: non sono sue. Da dove vengano non è nei dati; il percorso le usa se le conosci già.",
                "no item teaches them and the trainer you opened in game, who lists what is taught at that skill, does not have them: they are not a trainer's. Where they come from is not in the data; the path uses them if you already know them."
            )
        ));
    }
    if !plan.doubtful.is_empty() {
        let mut left: Vec<&str> = plan.doubtful.iter().filter_map(|id| names.get(id).copied()).collect();
        left.sort();
        left.truncate(6);
        notes.push(format!(
            "{} {}: {}",
            t("Lasciate fuori dal percorso:", "Left out of the path:"),
            left.join(", "),
            t(
                "nessun oggetto le insegna, quindi sembrerebbero dell'istruttore, ma il prodotto si vende a più di cinque volte i materiali: una ricetta che chiunque impara dall'istruttore non lascia quel margine. Da dove vengano non è nei dati, e il percorso non ci conta; le usa se le conosci già, o dopo che la finestra di un istruttore le ha elencate.",
                "no item teaches them, so they would seem a trainer's, but the product sells for more than five times its materials: a recipe anyone learns from a trainer leaves no such margin. Where they come from is not in the data, and the path does not count on them; it uses them if you already know them, or once a trainer's window has listed them."
            )
        ));
    }
    let short: Vec<String> = plan.shopping.iter().filter(|s| s.short > 0).map(|s| format!("{} ({})", book.name(s.item_id), s.short)).collect();
    if !short.is_empty() {
        notes.push(format!("{}: {}.", t("L'asta ora non ha tutte le unità che servono di", "The house does not list all the units needed of"), short.join(", ")));
    }
    LevelingView {
        profession: profession.to_string(),
        profession_name: profession_name(settings, profession),
        character_id: who.character_id.clone(),
        character: who.name.clone(),
        skill: who.skill,
        cap: who.cap,
        level: who.level,
        to: plan.to,
        target: plan.target,
        steps,
        shopping: plan.shopping.iter().map(|s| LevelingBuy { item_id: s.item_id, name: book.name(s.item_id), quantity: s.quantity, short: s.short, total: s.total, vendor: s.vendor }).collect(),
        cost_materials: plan.cost_materials,
        cost_recipes: plan.cost_recipes,
        recovered: plan.recovered,
        net: plan.net(),
        crafts: plan.crafts,
        rank_costs,
        spare_crafts,
        stop,
        notes,
        market: market.id(),
        priced_at: book.taken_at,
        cost_outcome: None,
    }
}

fn plural(settings: &Settings, n: u64, it_one: &str, it_many: &str, en_one: &str, en_many: &str) -> String {
    format!("{n} {}", if n == 1 { tr(settings, it_one, en_one) } else { tr(settings, it_many, en_many) })
}

fn subject(c: &Character, profession: &str) -> Subject {
    let skill = c.professions.iter().find(|p| profession_slug(&p.name) == Some(profession));
    Subject {
        character_id: c.id.clone(),
        name: c.name.clone(),
        faction: c.faction.to_lowercase(),
        skill: skill.map(|p| p.rank).unwrap_or(0),
        cap: skill.map(|p| p.max_rank).unwrap_or(0),
        level: c.level,
        known: c.known_recipes.iter().copied().collect(),
        known_recipes: c.profile_recipes.iter().copied().collect(),
        stock: c.stock(&[Location::Bags, Location::Bank]).into_iter().collect(),
    }
}

impl Engine {
    /// The path of `profession` for a character (the one asked for, or the
    /// market's crafter). `start` replaces the character with a new one at
    /// that skill and level 60, knowing no recipe: the path anyone would
    /// take. `None` when the market has no prices or the catalogue no
    /// recipes of the profession yet.
    pub fn leveling(&self, market: &MarketKey, character_id: Option<&str>, profession: &str, start: Option<u32>) -> Result<Option<LevelingView>> {
        let Some(slug) = profession_slug(profession) else { return Ok(None) };
        let settings = self.settings()?;
        let character = self.planning_character(market, character_id)?;
        let db = self.db();
        let Some((_, book)) = book_for(&db, &settings, market)? else { return Ok(None) };
        let recipes = db.skill_recipes(Some(slug))?;
        if recipes.is_empty() {
            return Ok(None);
        }
        // What trainers' windows listed in game: the real skill and price.
        let trainer = core::trainer_facts(&recipes, &db.trainer_lines(slug)?, slug);
        let who = match (start, &character) {
            (Some(skill), _) => {
                let cap = guide().ranks.iter().map(|r| r.cap).filter(|cap| *cap >= skill.max(1)).min().unwrap_or(core::MAX_SKILL);
                Subject {
                    character_id: String::new(),
                    name: String::new(),
                    faction: character.as_ref().map(|c| c.faction.to_lowercase()).unwrap_or_default(),
                    skill,
                    cap: if skill == 0 { 0 } else { cap },
                    level: 60,
                    known: HashSet::new(),
                    known_recipes: HashSet::new(),
                    stock: HashMap::new(),
                }
            }
            (None, Some(c)) => subject(c, slug),
            (None, None) => Subject { character_id: String::new(), name: String::new(), faction: String::new(), skill: 0, cap: 0, level: 60, known: HashSet::new(), known_recipes: HashSet::new(), stock: HashMap::new() },
        };
        // How far the trainers' windows this very character opened go: a
        // window lists what a character does not know yet, so another
        // character's, or a start asked "as if from skill N", says nothing.
        let reach = match (start, &character) {
            (None, Some(c)) => c.trainer_reach.get(slug).copied(),
            _ => None,
        };
        drop(db);
        let mut view = build(&settings, &book, market, &recipes, &trainer, reach, slug, &who);
        let bands = self.bands(market)?;
        let price = bands.price_ok();
        let draws = capital_core::outcome::Draws::new(capital_core::outcome::SCENARIOS, capital_core::outcome::SEED, price.map_or(0.0, |p| p.rho));
        view.cost_outcome = Some(path_outcome(&view, &book, price, &draws));
        Ok(Some(view))
    }

    /// The paths of every profession with recipes the character has and has
    /// not finished.
    pub fn leveling_paths(&self, market: &MarketKey, character_id: Option<&str>) -> Result<Vec<LevelingView>> {
        let Some(character) = self.planning_character(market, character_id)? else { return Ok(Vec::new()) };
        let mut out = Vec::new();
        for p in &character.professions {
            let Some(slug) = profession_slug(&p.name) else { continue };
            if p.rank >= core::MAX_SKILL {
                continue;
            }
            if let Some(view) = self.leveling(market, Some(&character.id), slug, None)? {
                if !view.steps.is_empty() || !view.stop.is_empty() {
                    out.push(view);
                }
            }
        }
        Ok(out)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_guide_parses_and_holds_together() {
        let g = guide();
        assert_eq!(g.ranks.iter().map(|r| (r.key.as_str(), r.cap)).collect::<Vec<_>>(), vec![("apprentice", 75), ("journeyman", 150), ("expert", 225), ("artisan", 300)]);
        assert!(g.ranks.windows(2).all(|w| w[0].cap < w[1].cap && w[0].level <= w[1].level && w[1].from_skill < w[0].cap));
        assert!(g.rank_notes.iter().all(|(rank, note)| g.ranks.iter().any(|r| &r.key == rank) && note.contains_key("it") && note.contains_key("en")));
        for (slug, p) in &g.professions {
            assert!(PROFESSIONS.iter().any(|x| x.0 == slug), "{slug}");
            for (rank, how) in &p.ranks {
                assert!(g.ranks.iter().any(|r| &r.key == rank), "{slug} {rank}");
                assert!(matches!(how.how.as_str(), "trainer" | "book" | "quest"), "{slug} {rank}");
                assert!(matches!(how.basis.as_str(), "game" | "original" | "guides"), "{slug} {rank}");
                assert!(how.how == "trainer" || how.what.is_some(), "{slug} {rank}: a book or a quest has a name");
                // Each faction has somewhere to go.
                for faction in ["alliance", "horde"] {
                    assert!(how.places.iter().any(|x| x.faction == faction || x.faction == "both"), "{slug} {rank} {faction}");
                }
                assert!(how.places.iter().all(|x| !x.npc.is_empty() && !x.zone.is_empty()));
            }
        }
    }

    #[test]
    fn profession_names_in_both_languages() {
        assert_eq!(profession_slug("Alchimia"), Some("alchemy"));
        assert_eq!(profession_slug("first aid"), Some("first-aid"));
        assert_eq!(profession_slug("Primo Soccorso"), Some("first-aid"));
        assert_eq!(profession_slug("tailoring"), Some("tailoring"));
        assert_eq!(profession_slug("Herbalism"), None, "no recipes to level it with");
    }
}
