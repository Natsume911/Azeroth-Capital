//! The leveling path of a profession for a character, in words: the steps
//! of [`capital_core::leveling`] with names, sums and places.
//!
//! How ranks are learned comes from `data/professions.json`, which says for
//! each fact whether it is the game's own data, the original game's rule
//! (not confirmed on Forever) or confirmed on Forever. The texts say which.

use std::collections::{BTreeMap, HashMap, HashSet};

use serde::{Deserialize, Serialize};

use capital_core::character::{Character, Location};
use capital_core::leveling::{self as core, colour, Colour, LevelingInput, LevelingParams, Rank, ReagentSource, RecipeSource, SkillRecipe, Step, Stop, TrainerFact, TrainerLine, Unusable};
use capital_core::market::MarketKey;
use capital_core::pricing::PriceBook;

use crate::analysis::{book_for, coins, tr};
use crate::i18n::{is_one, trf};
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

/// The same professions as German, French and Spanish game clients name
/// them (the addon's `CLIENT_NAMES`, Leveling.lua): a character read from
/// such a client's saved data is the same as on an English one.
const CLIENT_NAMES: [(&str, [&str; 3]); 9] = [
    ("alchemy", ["Alchemie", "Alchimie", "Alquimia"]),
    ("blacksmithing", ["Schmiedekunst", "Forge", "Herrería"]),
    ("cooking", ["Kochkunst", "Cuisine", "Cocina"]),
    ("enchanting", ["Verzauberkunst", "Enchantement", "Encantamiento"]),
    ("engineering", ["Ingenieurskunst", "Ingénierie", "Ingeniería"]),
    ("first-aid", ["Erste Hilfe", "Secourisme", "Primeros auxilios"]),
    ("leatherworking", ["Lederverarbeitung", "Travail du cuir", "Peletería"]),
    ("mining", ["Bergbau", "Minage", "Minería"]),
    ("tailoring", ["Schneiderei", "Couture", "Sastrería"]),
];

/// The slug of a profession from its name in Italian, English, German,
/// French or Spanish, or the slug.
pub fn profession_slug(name: &str) -> Option<&'static str> {
    let n = name.trim().to_lowercase();
    PROFESSIONS
        .iter()
        .find(|(slug, it, en)| n == *slug || n == it.to_lowercase() || n == en.to_lowercase() || n == slug.replace('-', " "))
        .map(|p| p.0)
        .or_else(|| CLIENT_NAMES.iter().find(|(_, names)| names.iter().any(|x| x.to_lowercase() == n)).map(|p| p.0))
}

/// The gathering professions with no recipes, as game clients name them:
/// Italian, English, German, French, Spanish (mining is in [`PROFESSIONS`]).
const GATHERING_NAMES: [(&str, [&str; 5]); 3] = [
    ("herbalism", ["Erbalismo", "Herbalism", "Kräuterkunde", "Herboristerie", "Herboristería"]),
    ("skinning", ["Scuoiatura", "Skinning", "Kürschnerei", "Dépeçage", "Desuello"]),
    ("fishing", ["Pesca", "Fishing", "Angeln", "Pêche", "Pesca"]),
];

/// The slug of a gathering profession from its name in any of the five
/// languages.
pub(crate) fn gathering_slug(name: &str) -> Option<&'static str> {
    let n = name.trim().to_lowercase();
    // (Italian has two names for it.)
    if n == "estrazione mineraria" {
        return Some("mining");
    }
    let other = GATHERING_NAMES.iter().find(|(_, names)| names.iter().any(|x| x.to_lowercase() == n)).map(|p| p.0);
    other.or_else(|| profession_slug(&n).filter(|s| *s == "mining"))
}

/// A character's profession, however it was read, in the settings'
/// language; one unknown as it is.
pub(crate) fn profession_in_words(settings: &Settings, name: &str) -> String {
    match profession_slug(name).or_else(|| gathering_slug(name)) {
        Some("herbalism") => tr(settings, "Erbalismo", "Herbalism"),
        Some("skinning") => tr(settings, "Scuoiatura", "Skinning"),
        Some("fishing") => tr(settings, "Pesca", "Fishing"),
        Some(slug) => profession_name(settings, slug),
        None => name.to_string(),
    }
}

/// A profession's name in the settings' language ([`PROFESSIONS`]).
pub(crate) fn profession_name(settings: &Settings, slug: &str) -> String {
    match slug {
        "alchemy" => tr(settings, "Alchimia", "Alchemy"),
        "blacksmithing" => tr(settings, "Forgiatura", "Blacksmithing"),
        "cooking" => tr(settings, "Cucina", "Cooking"),
        "enchanting" => tr(settings, "Incantamento", "Enchanting"),
        "engineering" => tr(settings, "Ingegneria", "Engineering"),
        "first-aid" => tr(settings, "Primo soccorso", "First Aid"),
        "leatherworking" => tr(settings, "Conciatura", "Leatherworking"),
        "mining" => tr(settings, "Estrazione", "Mining"),
        "tailoring" => tr(settings, "Sartoria", "Tailoring"),
        _ => PROFESSIONS.iter().find(|p| p.0 == slug).map(|p| tr(settings, p.1, p.2)).unwrap_or_else(|| slug.to_string()),
    }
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
    /// The character level it asks, where it is not the crafting
    /// professions' (First Aid's and Cooking's trainers ask none).
    #[serde(default)]
    level: Option<u32>,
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
    /// Given by the other essence of the tier held, converted: not bought.
    pub converted: u64,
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
    /// What the trainer asks for the rank, as a trainer's window read in
    /// game said (`fee_known`); 0 and not known otherwise, or for a rank
    /// learned from a book or a quest (`fee_known` true: nothing to pay).
    pub fee: i64,
    pub fee_known: bool,
    /// Who sells the recipe's item and where, when a merchant the addon
    /// saw sells it ("Merchant (Zone)"); empty otherwise.
    pub learn_where: String,
    /// What the crafts over the average that make the stretch enough 19
    /// times in 20 cost in materials.
    pub spare_cost: i64,
    /// The best other recipes the path weighed for the stretch, and the
    /// recipes that give points there and it could not use, with why.
    pub alternatives: Vec<LevelingAlternative>,
    pub excluded: Vec<LevelingExcluded>,
    /// Both in one sentence (also the last of `lines`, for the addon).
    pub alt_line: String,
    /// The step in sentences, the sum included (the tooltip's lines).
    pub lines: Vec<String>,
}

/// A recipe that could take a stretch instead of the path's own.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct LevelingAlternative {
    pub spell_id: u32,
    pub name: String,
    /// What the stretch would cost more in gold on it (below zero: less,
    /// for more crafts or a change the path counts for its time).
    pub extra: i64,
    pub crafts: u64,
    /// Crafts more (below zero: fewer) than the path's recipe takes.
    pub extra_crafts: i64,
    /// Its price, counted in `extra` (0 when known or learned anyway).
    pub recipe_cost: i64,
}

/// A recipe that gives points in a stretch and the path could not use.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct LevelingExcluded {
    pub spell_id: u32,
    pub name: String,
    /// `no_source`, `no_price`, `not_taught`, `doubtful`, `cooldown`.
    pub why: String,
    /// The reason in words ("no price for Salt").
    pub text: String,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct LevelingBuy {
    pub item_id: u32,
    pub name: String,
    pub quantity: u64,
    pub short: u64,
    pub total: i64,
    pub vendor: bool,
    /// An essence bought by way of the other essence of its tier, in words
    /// ([`crate::analysis::essence_words`]).
    pub convert_text: Option<String>,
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
    /// What trainers ask for the ranks on the way, as their windows read in
    /// game said, and how many ranks' fees are not known yet (not counted).
    pub rank_fees: i64,
    pub fees_unknown: u32,
    /// Crafts over the average that make every stretch sure 19 times in 20,
    /// and what their materials cost.
    pub spare_crafts: u64,
    pub spare_cost: i64,
    /// The net cost of the path with everything it asks: materials,
    /// recipes, the ranks' books, quests and known fees, less what is sold
    /// back (`net` leaves the ranks out). A negative figure is a gain.
    pub total: i64,
    /// The gold to keep aside to be safe 19 times in 20: the materials of
    /// the crafts that make every stretch enough that often, the recipes
    /// and the ranks, before anything is sold back.
    pub keep_aside: i64,
    /// Why the path ends before the target, in words (empty when it does not).
    pub stop: String,
    /// When it ends for the character's level: the rank that asks it
    /// (`artisan` …), the level asked, and what that rests on (`guides`:
    /// as Forever guides report it, not verified in game; `original`;
    /// `game`). Empty and 0 otherwise.
    pub stop_rank: String,
    pub stop_level: u32,
    pub stop_basis: String,
    pub notes: Vec<String>,
    /// The essences held to convert, in words: what they give is not on the
    /// shopping list nor in the cost. (The addon says it from the bags as
    /// they are, so its file does not carry them.)
    pub held: Vec<String>,
    /// Of what the character holds (bags and bank), the units the path takes
    /// and would buy again if they were sold: the materials, the essences to
    /// convert, a recipe's own item.
    pub uses: Vec<(u32, u64)>,
    pub market: String,
    pub priced_at: i64,
    /// What the path costs net, as a range: the crafts each stretch may
    /// need (19 times in 20 is planned), and what the products sold at
    /// auction may fetch ("about 85g (70 to 110)"); a point and "first
    /// estimate" without the house's price bands.
    pub cost_outcome: Option<capital_core::outcome::Outcome>,
}

/// The units of a material the house does not list, with its usual price
/// where it is known; those listed only over three times it
/// ([`PriceBook::most_to_pay`]) are said as such. The addon's `P.ShortText`.
fn short_text(settings: &Settings, book: &PriceBook, item: u32, n: u64) -> String {
    let Some((usual, most)) = book.usual(item).zip(book.most_to_pay(item)) else {
        return trf(settings, "{n} non in vendita ora", "{n} not on sale now", &[("n", &n)]);
    };
    let dear = book.quote(item).is_some_and(|q| q.depth.last().map_or(q.min_buyout.max(q.market_value), |l| l.price) > most);
    let values: [(&str, &dyn std::fmt::Display); 2] = [("n", &n), ("usual", &crate::i18n::money(&settings.language, usual))];
    if dear {
        trf(settings, "{n} solo a più di tre volte il prezzo solito di {usual}", "{n} only at over three times the usual price of {usual}", &values)
    } else {
        trf(settings, "{n} non in vendita ora, di solito a {usual} l'uno", "{n} not on sale now, usually {usual} each", &values)
    }
}

/// The net cost of a path as a range ([`LevelingView::cost_outcome`]):
/// each stretch's crafts drawn around the expected number (the 19 in 20
/// planned is its 95th percentile), its materials and products in
/// proportion; the products sold at auction drawn from their class's band
/// three days on. A positive figure is a cost.
pub fn path_outcome(v: &LevelingView, book: &capital_core::pricing::PriceBook, bands: Option<&capital_core::calibration::PriceBands>, draws: &capital_core::outcome::Draws) -> capital_core::outcome::Outcome {
    use capital_core::outcome::{item_class, key, Evidence, Outcome, Sample};
    let point = Outcome::point(v.total, Evidence::FirstEstimate);
    let Some(bands) = bands else { return point };
    let fixed = (v.cost_recipes + v.rank_costs + v.rank_fees) as f64;
    let mut s = Sample::constant(draws.scenarios, fixed);
    let mut cases = u32::MAX;
    for (i, st) in v.steps.iter().enumerate().filter(|(_, st)| st.kind == "craft" && st.crafts > 0) {
        let sold = st.to_auction + st.to_vendor;
        let auction_share = if sold > 0 { st.to_auction as f64 / sold as f64 } else { 0.0 };
        let at_auction = st.recovered as f64 * auction_share;
        let at_vendor = st.recovered as f64 - at_auction;
        let band = if at_auction > 0.0 {
            match bands.band(3.0, item_class(book, st.product_id)) {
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
            let resale = at_vendor + band.map_or(at_auction, |q| at_auction * q.drawn(draws.z(k, key(st.product_id, 6))).exp());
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
    /// What it has to sell already: held anywhere or on sale.
    own_supply: HashMap<u32, u64>,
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

/// A merchant the addon saw selling an item for gold: the price of one
/// unit, who and where (the zone and the levels it is for, when the
/// addon noted them).
#[derive(Clone, Debug, Default, PartialEq)]
struct Seller {
    price: i64,
    name: String,
    zone: Option<String>,
    levels: Option<(u32, u32)>,
}

impl Seller {
    fn place(&self) -> String {
        match &self.zone {
            Some(z) if !z.is_empty() => format!("{} ({})", self.name, z),
            _ => self.name.clone(),
        }
    }
}

/// Why a recipe could not be used, in words.
fn unusable_text(settings: &Settings, book: &PriceBook, why: &Unusable) -> (String, String) {
    let t = |it: &str, en: &str| tr(settings, it, en);
    match why {
        Unusable::NoSource => ("no_source".into(), t("nessun oggetto che la insegna è in vendita", "no item that teaches it is on sale")),
        Unusable::NoPrice { item_id } => ("no_price".into(), format!("{} {}", t("manca il prezzo di", "no price for"), book.name(*item_id))),
        Unusable::NotTaught => ("not_taught".into(), t("l'istruttore non la insegna", "the trainer does not teach it")),
        Unusable::Doubtful => ("doubtful".into(), t("dubbia: il prodotto vale troppo per una ricetta dell'istruttore", "doubtful: its product is worth too much for a trainer's recipe")),
        Unusable::Cooldown => ("cooldown".into(), t("tempo di ricarica lungo", "long cooldown")),
    }
}

/// An amount with its sign: `+5s`, `-20c`.
fn signed(lang: &str, copper: i64) -> String {
    if copper < 0 {
        format!("-{}", coins(lang, -copper))
    } else {
        format!("+{}", coins(lang, copper))
    }
}

/// The alternatives a stretch weighed and the recipes it could not use,
/// in one sentence: "Alternative considerate: B +5s; C +10s, 3 creazioni
/// in più. Non usabili qui: S (manca il prezzo di Sale)."
fn alt_line(settings: &Settings, alts: &[LevelingAlternative], excluded: &[LevelingExcluded]) -> String {
    let t = |it: &str, en: &str| tr(settings, it, en);
    let mut out = if alts.is_empty() {
        t("Alternative considerate: nessun'altra ricetta nota fa tutto questo tratto.", "Alternatives considered: no other known recipe takes all of this stretch.")
    } else {
        let parts: Vec<String> = alts
            .iter()
            .map(|a| {
                let mut p = format!("{} {}", a.name, if a.extra == 0 { t("stesso costo", "same cost") } else { signed(&settings.language, a.extra) });
                if a.extra_crafts > 0 {
                    p.push_str(&format!(", {} {}", a.extra_crafts, if a.extra_crafts == 1 { t("creazione in più", "more craft") } else { t("creazioni in più", "more crafts") }));
                } else if a.extra_crafts < 0 {
                    p.push_str(&format!(", {} {}", -a.extra_crafts, if a.extra_crafts == -1 { t("creazione in meno", "fewer craft") } else { t("creazioni in meno", "fewer crafts") }));
                }
                if a.recipe_cost > 0 {
                    p.push_str(&format!(" ({} {} {})", t("ricetta", "recipe"), coins(&settings.language, a.recipe_cost), t("compresa", "included")));
                }
                p
            })
            .collect();
        format!("{} {}.", t("Alternative considerate:", "Alternatives considered:"), parts.join("; "))
    };
    if !excluded.is_empty() {
        let parts: Vec<String> = excluded.iter().map(|e| format!("{} ({})", e.name, e.text)).collect();
        out.push_str(&format!(" {} {}.", t("Non usabili qui:", "Not usable here:"), parts.join(", ")));
    }
    out
}

/// The ranks of a profession, with what each asks there.
fn ranks_of(profession: &str) -> Vec<Rank> {
    let g = guide();
    let own = |r: &Rank| g.professions.get(profession).and_then(|p| p.ranks.get(&r.key));
    g.ranks
        .iter()
        .map(|r| Rank { from_skill: own(r).and_then(|o| o.from_skill).unwrap_or(r.from_skill), level: own(r).and_then(|o| o.level).unwrap_or(r.level), ..r.clone() })
        .collect()
}

#[allow(clippy::too_many_arguments)]
fn build(settings: &Settings, book: &PriceBook, market: &MarketKey, recipes: &[SkillRecipe], lines: &[TrainerLine], lessons: &HashMap<u32, TrainerFact>, trainer_reach: Option<u32>, profession: &str, who: &Subject, sellers: &HashMap<u32, Seller>) -> LevelingView {
    let g = guide();
    let overrides = g.professions.get(profession).cloned().unwrap_or_default();
    let ranks = ranks_of(profession);
    // What trainers' windows listed in game: the real skill and price of
    // recipes, and what the ranks cost.
    let mut trainer = core::trainer_facts(recipes, lines, profession);
    for r in recipes {
        // (What the player's own windows said comes first.)
        if let Some(l) = lessons.get(&r.spell_id) {
            trainer.entry(r.spell_id).or_insert(*l);
        }
    }
    let untaught = core::untaught(recipes, lessons);
    let fees = core::rank_fees(recipes, lines, profession, &ranks);
    let lead = core::trainer_lead(recipes, profession).unwrap_or(5);
    let params = LevelingParams { trainer_lead: lead, ..Default::default() };
    // The recipes that come with the profession are known as soon as it is
    // learned, whatever the character's list says.
    let mut known = who.known.clone();
    known.extend(overrides.starter.iter().copied());
    let merchants: HashMap<u32, i64> = sellers.iter().map(|(item, s)| (*item, s.price)).collect();
    // What the player never wants offered ("Never this item") is neither
    // made nor bought: no recipe that makes it or asks for it, as on the
    // addon's own path (Planner.lua `P.For`).
    let never = |r: &SkillRecipe| !settings.may_offer(r.product_id, &r.reagents);
    let allowed: Vec<SkillRecipe> = recipes.iter().filter(|r| !never(r)).cloned().collect();
    let left_out = recipes.iter().filter(|r| r.profession == profession && never(r)).count();
    let input = LevelingInput {
        profession,
        skill: who.skill,
        cap: who.cap,
        level: who.level,
        recipes: &allowed,
        known: &known,
        known_recipes: &who.known_recipes,
        ranks: &ranks,
        trainer: &trainer,
        trainer_reach,
        untaught: &untaught,
        stock: &who.stock,
        own_supply: &who.own_supply,
        merchants: &merchants,
    };
    let plan = core::plan(book, &input, &params);
    let names: HashMap<u32, &str> = recipes.iter().map(|r| (r.spell_id, r.name.as_str())).collect();
    let t = |it: &str, en: &str| tr(settings, it, en);
    let usual = core::trainer_usual_lead(recipes, profession).unwrap_or(lead).max(lead);
    // An item of the house by its name (a rank's book, a quest's items).
    let by_name = |name: &str| book.quotes().find(|q| book.name(q.item_id).eq_ignore_ascii_case(name)).map(|q| q.item_id);
    let (mut rank_costs, mut spare_crafts) = (0i64, 0u64);
    let (mut rank_fees, mut fees_unknown) = (0i64, 0u32);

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
                                coins(&settings.language, a.total),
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
                                            format!("{q} × {n} ({})", coins(&settings.language, a.total))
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
                                    coins(&settings.language, extra_cost),
                                    if priced { ".".to_string() } else { t(", più ciò che l'asta non ha in vendita.", ", plus what the house does not list.") }
                                ));
                            }
                        }
                    }
                    Some(_) if !listed.is_empty() => lines.push(format!("{}: {}.", t("Dall'istruttore", "From the trainer"), listed)),
                    _ => lines.push(t("Da un istruttore della professione.", "From a trainer of the profession.")),
                }
                // What the trainer asks: read in a trainer's window, else
                // not known and left out of the total (said so).
                let at_trainer = how.map_or(true, |h| h.how == "trainer");
                let (fee, fee_known) = match fees.get(&r.rank.key) {
                    _ if !at_trainer => (0, true),
                    Some(c) => (*c, true),
                    None => (0, false),
                };
                if at_trainer {
                    lines.push(if fee_known {
                        format!("{} {} {}", t("All'istruttore costa", "At the trainer it costs"), coins(&settings.language, fee), t("(letto nella sua finestra): è nel totale.", "(read in the trainer's window): it is in the total."))
                    } else {
                        t(
                            "Il prezzo dell'istruttore non è ancora noto e non è nel totale: apri l'istruttore con l'addon e lo leggo.",
                            "The trainer's price is not known yet and is not in the total: open the trainer with the addon and it is read.",
                        )
                    });
                }
                rank_fees += fee;
                if !fee_known {
                    fees_unknown += 1;
                }
                if let Some(note) = g.rank_notes.get(&r.rank.key).and_then(|n| n.get("en").map(|en| tr(settings, n.get("it").unwrap_or(en), en))) {
                    lines.push(note);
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
                    fee,
                    fee_known,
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
                    if is_one(&settings.language, c.crafts as i64) { trf(settings, "{n} creazione", "{n} craft", &[("n", &c.crafts)]) } else { trf(settings, "{n} creazioni", "{n} crafts", &[("n", &c.crafts)]) },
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
                let mut learn_where = String::new();
                let (learn, learn_skill, learn_item) = match &c.source {
                    RecipeSource::Known => ("known".to_string(), 0, 0),
                    RecipeSource::Trainer { skill, estimated: true, .. } => {
                        // The game's files do not say at which skill a
                        // trainer teaches: the path counts on it from where
                        // it turns yellow, the latest it can be learned, and
                        // says the usual skill to ask from.
                        let early = c.yellow.saturating_sub(usual).max(1);
                        let mut line = format!(
                            "{} {}{}",
                            t("La ricetta: dall'istruttore, al più tardi da abilità", "The recipe: from the trainer, at the latest from skill"),
                            skill,
                            t(
                                ", dove diventa gialla: da confermare dall'istruttore (i file del gioco non dicono a che abilità la insegna; aprilo con l'addon e diventa un dato).",
                                ", where it turns yellow: to be confirmed at the trainer (the game's files do not say at which skill it is taught; open it with the addon and it becomes a fact)."
                            )
                        );
                        if early < *skill {
                            line.push_str(&format!(
                                " {} {} {} {}.",
                                t("Di solito le ricette di questa professione si imparano", "This profession's recipes are usually learned"),
                                usual,
                                t("punti prima: chiedila da", "points earlier: ask for it from"),
                                early
                            ));
                        }
                        lines.push(line);
                        ("trainer_estimated".to_string(), *skill, 0)
                    }
                    RecipeSource::Trainer { skill, cost, .. } => {
                        lines.push(match cost {
                            Some(cost) => format!("{} {} ({}).", t("La ricetta: dall'istruttore da abilità", "The recipe: from the trainer from skill"), skill, coins(&settings.language, *cost)),
                            None => format!("{} {}.", t("La ricetta: dall'istruttore da abilità", "The recipe: from the trainer from skill"), skill),
                        });
                        ("trainer".to_string(), *skill, 0)
                    }
                    RecipeSource::Item { item_id, price, vendor } => {
                        // A merchant the addon saw: who, where, and what the
                        // house asks instead.
                        let seller = sellers.get(item_id).filter(|s| *vendor && s.price == *price);
                        let mut line = format!(
                            "{} «{}», {} {}",
                            t("La ricetta: dall'oggetto", "The recipe: from the item"),
                            book.name(*item_id),
                            coins(&settings.language, *price),
                            match seller {
                                Some(s) => format!("{} {}", t("da", "from"), s.place()),
                                None if *vendor => t("da un mercante", "from a merchant"),
                                None => t("all'asta", "at the auction house"),
                            }
                        );
                        if let Some(s) = seller {
                            learn_where = s.place();
                            if let Some(h) = book.acquire(*item_id, 1).filter(|a| a.source != capital_core::pricing::PriceSource::Vendor && a.total > *price) {
                                line.push_str(&format!("; {} {}", t("all'asta costa", "the auction house asks"), coins(&settings.language, h.total)));
                            }
                            if let Some((lo, hi)) = s.levels.filter(|(lo, _)| *lo > who.level) {
                                line.push_str(&format!(" ({} {lo}–{hi}, {} {})", t("in una zona per i livelli", "in a zone for levels"), t("sei al", "you are"), who.level));
                            }
                        }
                        line.push('.');
                        lines.push(line);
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
                    if r.converted > 0 {
                        let from = plan.held.iter().find(|h| h.item_id == r.item_id).map(|h| book.name(h.from)).unwrap_or_default();
                        detail.push(trf(settings, "{n} dalle {name} che hai", "{n} from the {name} you hold", &[("n", &r.converted), ("name", &from)]));
                    }
                    match r.source {
                        ReagentSource::Craft => detail.push(format!("{} {} «{}»", r.quantity - r.have, t("li fai con", "made with"), made_with)),
                        _ if r.buy > 0 => detail.push(format!("{} {} {}", r.buy, if r.source == ReagentSource::Vendor { t("dal mercante,", "from a merchant,") } else { t("all'asta,", "at auction,") }, coins(&settings.language, r.cost))),
                        _ => {}
                    }
                    if r.short > 0 {
                        detail.push(short_text(settings, book, r.item_id, r.short));
                    }
                    if !detail.is_empty() {
                        part.push_str(&format!(" ({})", detail.join("; ")));
                    }
                    parts.push(part);
                    reagents.push(LevelingReagent { item_id: r.item_id, name, quantity: r.quantity, have: r.have, converted: r.converted, buy: r.buy, short: r.short, cost: r.cost, source: source.into(), made_with, via: r.via.unwrap_or(0) });
                }
                lines.push(format!("{}: {}. {} {}.", t("Materiali", "Materials"), parts.join(", "), t("Da comprare:", "To buy:"), coins(&settings.language, c.cost)));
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
                    lines.push(format!("{} {} × {}: {}. {} {}.", t("Ne escono", "It makes"), c.made, book.name(c.product_id), fate.join(", "), t("Ne ricavi", "You get back"), coins(&settings.language, c.recovered)));
                }
                let net = c.net();
                lines.push(if net > 0 {
                    format!("{} {}: {} {}.", t("Costo netto", "Net cost"), coins(&settings.language, net), coins(&settings.language, net / points.max(1) as i64), t("a punto", "a point"))
                } else {
                    format!("{} {}.", t("Si ripaga: ne esci con", "It pays for itself: you come out with"), coins(&settings.language, -net))
                });
                // What else the path weighed for the stretch: last, so the
                // addon (which keeps eight lines) gets it too.
                let alternatives: Vec<LevelingAlternative> = c
                    .alternatives
                    .iter()
                    .map(|a| LevelingAlternative { spell_id: a.spell_id, name: a.name.clone(), extra: a.extra, crafts: a.crafts, extra_crafts: a.extra_crafts, recipe_cost: a.recipe_cost })
                    .collect();
                let excluded: Vec<LevelingExcluded> = c
                    .excluded
                    .iter()
                    .map(|e| {
                        let (why, text) = unusable_text(settings, book, &e.why);
                        LevelingExcluded { spell_id: e.spell_id, name: e.name.clone(), why, text }
                    })
                    .collect();
                let alt = alt_line(settings, &alternatives, &excluded);
                lines.truncate(7);
                lines.push(alt.clone());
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
                    learn_where,
                    spare_cost: c.spare_cost,
                    alternatives,
                    excluded,
                    alt_line: alt,
                    lines,
                    ..Default::default()
                });
            }
        }
    }

    // The rank a level stops the path at, and what its requirement rests on.
    let (stop_rank, stop_level, stop_basis) = match &plan.stop {
        Some(Stop::Level { rank, needs, .. }) => {
            let basis = overrides.ranks.get(rank).map(|h| h.basis.clone()).filter(|b| !b.is_empty()).unwrap_or_else(|| g.requirements_basis.clone());
            (rank.clone(), *needs, basis)
        }
        _ => (String::new(), 0, String::new()),
    };
    let stop = match &plan.stop {
        None => String::new(),
        Some(Stop::Level { rank, needs, have, cap }) => format!(
            "{} {}: {} {} {} {} ({} {}{}).",
            t("Il percorso si ferma a", "The path stops at"),
            cap,
            t("il rango", "the rank"),
            rank_name(settings, rank),
            t("chiede il livello", "needs level"),
            needs,
            t("sei al", "you are"),
            have,
            requirement_basis(settings, &stop_basis).map(|b| format!("; {b}")).unwrap_or_default()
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
            "Il percorso conta 50c per il tempo di ogni creazione e 10s per ogni cambio di ricetta: così non salta da una ricetta all'altra per risparmiare pochi rami. Un prodotto conta al prezzo d'asta solo se se ne vendono almeno due al giorno, e per quanti la tua asta ne assorbe in una settimana; gli altri vanno al mercante. Nella scelta delle ricette quel prezzo conta per tre quarti: i materiali si pagano subito, la vendita arriva dopo.",
            "The path counts 50c for the time of each craft and 10s for each change of recipe, so it does not hop between recipes to save a few coppers. A product counts at the auction price only when at least two sell a day, and for as many as your house takes in a week; the others go to a merchant. When the recipes are chosen that price counts for three quarters: the materials are paid now, the sale comes later.",
        ));
    }
    if left_out > 0 {
        notes.push(trf(settings, "Ricette lasciate fuori perché usano un oggetto che non vuoi più vedere: {n}.", "Recipes left out because they use an item you never want offered: {n}.", &[("n", &left_out)]));
    }
    // What the total holds, and what it cannot hold yet.
    if !plan.steps.is_empty() {
        let mut held = vec![t("i materiali", "the materials")];
        if plan.cost_recipes > 0 {
            held.push(format!("{} ({})", t("le ricette", "the recipes"), coins(&settings.language, plan.cost_recipes)));
        }
        if rank_costs + rank_fees > 0 {
            held.push(format!("{} ({})", t("i ranghi", "the ranks"), coins(&settings.language, rank_costs + rank_fees)));
        }
        let last = held.pop().unwrap_or_default();
        let list = if held.is_empty() { last } else { format!("{} {} {}", held.join(", "), t("e", "and"), last) };
        notes.push(format!("{} {}{}", t("Il costo netto comprende", "The net cost holds"), list, t(", meno ciò che rivendi.", ", less what you sell back.")));
    }
    if fees_unknown > 0 {
        notes.push(format!(
            "{} {}",
            if is_one(&settings.language, fees_unknown as i64) {
                trf(settings, "{n} rango sul percorso:", "{n} rank on the way:", &[("n", &fees_unknown)])
            } else {
                trf(settings, "{n} ranghi sul percorso:", "{n} ranks on the way:", &[("n", &fees_unknown)])
            },
            t(
                "il prezzo dell'istruttore non è ancora noto e non è compreso. Apri l'istruttore con l'addon e lo leggo.",
                "the trainer's price is not known yet and is not included. Open the trainer with the addon and it is read."
            )
        ));
    }
    if spare_crafts > 0 {
        notes.push(format!(
            "{} {} ({}){}",
            t("Le creazioni sono medie: con i soli materiali della lista un tratto non tutto arancione riesce poco più di una volta su due. Per riuscire 19 volte su 20 in ogni tratto servono in tutto", "The crafts are averages: with the list's materials alone a stretch that is not orange all the way succeeds little more than one time in two. To succeed 19 times in 20 on every stretch it takes"),
            if is_one(&settings.language, spare_crafts as i64) {
                trf(settings, "{n} creazione in più", "{n} more craft", &[("n", &spare_crafts)])
            } else {
                trf(settings, "{n} creazioni in più", "{n} more crafts", &[("n", &spare_crafts)])
            },
            coins(&settings.language, plan.cost_spare),
            t(
                ": sono nella cifra da tenere da parte; quello che avanza si rivende.",
                " in all: they are in the gold to keep aside; what is left over can be sold again."
            )
        ));
    }
    if plan.estimated > 0 {
        notes.push(format!(
            "{} {} {}",
            plan.estimated,
            if plan.estimated == 1 {
                t("ricetta del percorso viene dall'istruttore a un'abilità stimata:", "recipe of the path comes from the trainer at an estimated skill:")
            } else {
                t("ricette del percorso vengono dall'istruttore a un'abilità stimata:", "recipes of the path come from the trainer at an estimated skill:")
            },
            t(
                "il percorso la conta da dove diventa gialla, il più tardi possibile, così nessun tratto parte prima di quando si può. Da confermare dall'istruttore: aprilo con l'addon e diventa un dato.",
                "the path counts on it from where it turns yellow, the latest it can be, so no stretch starts before it can. To be confirmed at the trainer: open it with the addon and it becomes a fact."
            )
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
    let held = plan
        .held
        .iter()
        .map(|h| {
            let (from, name) = (book.name(h.from), book.name(h.item_id));
            let values: [(&str, &dyn std::fmt::Display); 4] = [("n", &h.units), ("from", &from), ("covers", &h.covers), ("name", &name)];
            if h.made > h.units {
                trf(settings, "Dividi {n} {from} che hai (clic destro): {covers} {name} da non comprare.", "Split {n} {from} you hold (right-click): {covers} {name} you need not buy.", &values)
            } else {
                trf(settings, "Unisci {n} {from} che hai (clic destro): {covers} {name} da non comprare.", "Combine {n} {from} you hold (right-click): {covers} {name} you need not buy.", &values)
            }
        })
        .collect();
    let mut uses: BTreeMap<u32, u64> = BTreeMap::new();
    for step in &plan.steps {
        let Step::Craft(c) = step else { continue };
        for r in &c.reagents {
            *uses.entry(r.item_id).or_insert(0) += r.have;
        }
        if let RecipeSource::Item { item_id, .. } = &c.source {
            uses.insert(*item_id, 1);
        }
    }
    for h in &plan.held {
        *uses.entry(h.from).or_insert(0) += h.units;
    }
    // (What an earlier step makes is had as well: only what is held counts.)
    let uses = uses.into_iter().map(|(item, n)| (item, n.min(who.stock.get(&item).copied().unwrap_or(0)))).filter(|(_, n)| *n > 0).collect();
    let short: Vec<String> = plan.shopping.iter().filter(|s| s.short > 0).map(|s| format!("{} ({})", book.name(s.item_id), short_text(settings, book, s.item_id, s.short))).collect();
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
        shopping: plan
            .shopping
            .iter()
            .map(|s| LevelingBuy {
                item_id: s.item_id,
                name: book.name(s.item_id),
                quantity: s.quantity,
                short: s.short,
                total: s.total,
                vendor: s.vendor,
                convert_text: s.convert.as_ref().map(|c| crate::analysis::essence_words(settings, &book.name(c.item_id), &book.name(s.item_id), c)),
            })
            .collect(),
        cost_materials: plan.cost_materials,
        cost_recipes: plan.cost_recipes,
        recovered: plan.recovered,
        net: plan.net(),
        crafts: plan.crafts,
        rank_costs,
        rank_fees,
        fees_unknown,
        spare_crafts,
        spare_cost: plan.cost_spare,
        total: plan.net() + rank_costs + rank_fees,
        keep_aside: plan.cost_materials + plan.cost_spare + plan.cost_recipes + rank_costs + rank_fees,
        stop,
        stop_rank,
        stop_level,
        stop_basis,
        notes,
        held,
        uses,
        market: market.id(),
        priced_at: book.taken_at,
        cost_outcome: None,
    }
}

/// What a rank's requirement rests on, in a few words for a sentence:
/// "da guide, non verificato" for what Forever guides report and no one
/// checked in game; the original game's rule; nothing for the game's own
/// data.
pub(crate) fn requirement_basis(settings: &Settings, basis: &str) -> Option<String> {
    match basis {
        "guides" => Some(tr(settings, "da guide, non verificato", "from guides, not verified")),
        "original" => Some(tr(settings, "come nel gioco originale, non confermato su Forever", "as in the original game, not confirmed on Forever")),
        _ => None,
    }
}

/// A stretch of the path: the steps up to the next rank (that rank
/// included when it comes first), what it asks of the gold and what it
/// leaves.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct Stretch {
    /// The skill it starts and ends at.
    pub from: u32,
    pub to: u32,
    /// Indices of its steps in [`LevelingView::steps`].
    pub steps: Vec<usize>,
    /// The gold to have for it: the materials of the crafts that make it
    /// enough 19 times in 20, the recipes, the rank's book, quest and
    /// known fee, before anything is sold back (the path's `keep_aside`,
    /// for this stretch).
    pub gold: i64,
    /// Its net cost (less what its products fetch).
    pub net: i64,
    /// What its materials and recipes cost alone, and the crafts it takes.
    pub buy: i64,
    pub crafts: u64,
    /// A rank in it whose trainer's fee is not known yet.
    pub fee_unknown: bool,
}

/// The path cut at its ranks: each stretch ends where the next rank is to
/// be learned (a rank due first opens the stretch after it). Their gold
/// adds up to the path's `keep_aside`.
pub fn stretches(v: &LevelingView) -> Vec<Stretch> {
    let mut out: Vec<Stretch> = Vec::new();
    let mut cur: Option<Stretch> = None;
    for (i, st) in v.steps.iter().enumerate() {
        if st.kind == "rank" {
            // A rank ends the stretch of crafts before it and opens the next.
            if let Some(c) = cur.take().filter(|c| c.crafts > 0 || !c.steps.is_empty()) {
                out.push(c);
            }
            let fee = st.fee + st.extra_cost;
            cur = Some(Stretch { from: st.from, to: st.from, steps: vec![i], gold: fee, net: fee, buy: fee, crafts: 0, fee_unknown: !st.fee_known });
            continue;
        }
        let c = cur.get_or_insert_with(|| Stretch { from: st.from, to: st.from, ..Default::default() });
        c.steps.push(i);
        c.to = c.to.max(st.to);
        c.gold += st.cost + st.spare_cost + st.recipe_cost;
        c.buy += st.cost + st.recipe_cost;
        c.net += st.net;
        c.crafts += st.crafts;
    }
    if let Some(c) = cur {
        out.push(c);
    }
    out
}

/// The merchants the addon saw selling, for gold, an item that teaches one
/// of `recipes` (a few at a time included): the cheapest for each item,
/// with where the addon noted them standing and the levels the zone is
/// for. A merchant of the other faction is left out.
fn sellers(db: &capital_store::Store, recipes: &[SkillRecipe], faction: &str) -> Result<HashMap<u32, Seller>> {
    let teaching: HashSet<u32> = recipes.iter().flat_map(|r| r.taught_by.iter().copied()).collect();
    let mut out: HashMap<u32, (Seller, u32)> = HashMap::new();
    for o in db.merchant_offers()? {
        let Some(price) = o.price.filter(|p| *p > 0 && o.favor.is_none() && teaching.contains(&o.item_id)) else { continue };
        if !faction.is_empty() && o.faction.as_deref().is_some_and(|f| !f.is_empty() && !f.eq_ignore_ascii_case(faction)) {
            continue;
        }
        let unit = price / i64::from(o.stack.max(1));
        if out.get(&o.item_id).is_some_and(|(s, _)| s.price <= unit) {
            continue;
        }
        out.insert(o.item_id, (Seller { price: unit, name: o.merchant.clone(), zone: None, levels: None }, o.npc_id));
    }
    if out.is_empty() {
        return Ok(HashMap::new());
    }
    let places = db.places(None)?;
    let mut levels: HashMap<u32, Option<(u32, u32)>> = HashMap::new();
    for (seller, npc) in out.values_mut() {
        let Some(p) = places.iter().find(|p| p.npc_id == Some(*npc)) else { continue };
        seller.zone = Some(p.zone.clone()).filter(|z| !z.is_empty());
        if let std::collections::hash_map::Entry::Vacant(e) = levels.entry(p.map_id) {
            e.insert(db.map_art(p.map_id)?.and_then(|m| m.levels));
        }
        seller.levels = levels[&p.map_id];
    }
    Ok(out.into_iter().map(|(item, (s, _))| (item, s)).collect())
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
        own_supply: c.stock(&[Location::Bags, Location::Bank, Location::Mail, Location::Auctions]).into_iter().collect(),
    }
}

/// A merchant that sells an item teaching a recipe, for
/// [`path_for_anyone`]: the price of one unit, its name and its zone.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct RecipeMerchant {
    pub price: i64,
    pub name: String,
    pub zone: Option<String>,
}

/// The path of `profession` from skill 0 for a new character of `faction`
/// (`alliance`, `horde`, or empty for either) at level 60 that knows no
/// recipe yet, at the prices of `book`: what [`Engine::leveling`] works out
/// with `start` 0, from what is known without the game (the merchants of
/// recipe items from `merchants`, by the item that teaches; what trainers
/// teach from the world catalogue, `lessons` by spell). The website's guides
/// use it. `None` when the catalogue has no recipe of the profession.
#[allow(clippy::too_many_arguments)]
pub fn path_for_anyone(settings: &Settings, book: &PriceBook, market: &MarketKey, recipes: &[SkillRecipe], profession: &str, faction: &str, merchants: &HashMap<u32, RecipeMerchant>, lessons: &HashMap<u32, TrainerFact>) -> Option<LevelingView> {
    let slug = profession_slug(profession)?;
    let recipes: Vec<SkillRecipe> = recipes.iter().filter(|r| r.profession == slug).cloned().collect();
    if recipes.is_empty() {
        return None;
    }
    let who = Subject {
        character_id: String::new(),
        name: String::new(),
        faction: faction.to_lowercase(),
        skill: 0,
        cap: 0,
        level: 60,
        known: HashSet::new(),
        known_recipes: HashSet::new(),
        stock: HashMap::new(),
        own_supply: HashMap::new(),
    };
    let teaching: HashSet<u32> = recipes.iter().flat_map(|r| r.taught_by.iter().copied()).collect();
    let sellers: HashMap<u32, Seller> = merchants
        .iter()
        .filter(|(item, m)| teaching.contains(item) && m.price > 0)
        .map(|(item, m)| (*item, Seller { price: m.price, name: m.name.clone(), zone: m.zone.clone(), levels: None }))
        .collect();
    Some(build(settings, book, market, &recipes, &[], lessons, None, slug, &who, &sellers))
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
        // What trainers' windows listed in game: the real skill and price
        // of recipes and ranks.
        let lines = db.trainer_lines(slug)?;
        // And what the trainers of the world catalogue teach.
        let lessons = db.world_lessons()?;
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
                    own_supply: HashMap::new(),
                }
            }
            (None, Some(c)) => subject(c, slug),
            (None, None) => Subject { character_id: String::new(), name: String::new(), faction: String::new(), skill: 0, cap: 0, level: 60, known: HashSet::new(), known_recipes: HashSet::new(), stock: HashMap::new(), own_supply: HashMap::new() },
        };
        // How far the trainers' windows this very character opened go: a
        // window lists what a character does not know yet, so another
        // character's, or a start asked "as if from skill N", says nothing.
        let reach = match (start, &character) {
            (None, Some(c)) => c.trainer_reach.get(slug).copied(),
            _ => None,
        };
        let sellers = sellers(&db, &recipes, &who.faction)?;
        drop(db);
        let mut view = build(&settings, &book, market, &recipes, &lines, &lessons, reach, slug, &who, &sellers);
        let bands = self.bands(market)?;
        let price = bands.price_ok();
        let draws = capital_core::outcome::Draws::new(capital_core::outcome::SCENARIOS, capital_core::outcome::SEED, price.map_or(0.0, |p| p.rho));
        view.cost_outcome = Some(path_outcome(&view, &book, price, &draws));
        Ok(Some(view))
    }

    /// The paths of every profession with recipes the character has and has
    /// not finished, but those the player does not raise.
    pub fn leveling_paths(&self, market: &MarketKey, character_id: Option<&str>) -> Result<Vec<LevelingView>> {
        let Some(character) = self.planning_character(market, character_id)? else { return Ok(Vec::new()) };
        let mut out = Vec::new();
        for p in &character.professions {
            let Some(slug) = profession_slug(&p.name) else { continue };
            if p.rank >= core::MAX_SKILL || p.not_levelled {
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

    /// First Aid's and Cooking's trainers ask no level for the second rank;
    /// the crafting professions' ask 10.
    #[test]
    fn a_rank_asks_its_own_professions_level() {
        let journeyman = |p: &str| ranks_of(p).into_iter().find(|r| r.key == "journeyman").map(|r| (r.level, r.from_skill, r.cap));
        assert_eq!([journeyman("first-aid"), journeyman("cooking")], [Some((1, 50, 150)); 2]);
        assert_eq!([journeyman("alchemy"), journeyman("tailoring")], [Some((10, 50, 150)); 2]);
        assert_eq!(ranks_of("cooking").iter().find(|r| r.key == "artisan").map(|r| r.from_skill), Some(225));
    }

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
                // Each faction has somewhere to go (none named: any of the
                // profession's trainers).
                if how.how == "trainer" && how.places.is_empty() {
                    continue;
                }
                for faction in ["alliance", "horde"] {
                    assert!(how.places.iter().any(|x| x.faction == faction || x.faction == "both"), "{slug} {rank} {faction}");
                }
                assert!(how.places.iter().all(|x| !x.npc.is_empty() && !x.zone.is_empty()));
            }
        }
    }

    use std::sync::Arc;

    use capital_core::leveling::TrainerLine;
    use capital_core::market::MarketKey;
    use capital_sources::http::MockClient;

    const NOW: i64 = 1_796_400_000;

    fn demo() -> (Engine, MarketKey) {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        e.seed_demo(NOW).unwrap();
        let m = e.active_market().unwrap();
        (e, m)
    }

    fn crafts(v: &LevelingView) -> Vec<&LevelingStep> {
        v.steps.iter().filter(|s| s.kind == "craft").collect()
    }

    #[test]
    fn a_path_for_anyone_starts_at_zero_on_the_prices_given() {
        let (e, m) = demo();
        let settings = Settings::default();
        let (book, recipes) = {
            let db = e.db();
            (book_for(&db, &settings, &m).unwrap().unwrap().1, db.skill_recipes(None).unwrap())
        };
        assert!(path_for_anyone(&settings, &book, &m, &recipes, "nothing", "horde", &HashMap::new(), &HashMap::new()).is_none(), "no such profession");
        assert!(path_for_anyone(&settings, &book, &m, &[], "alchemy", "horde", &HashMap::new(), &HashMap::new()).is_none(), "no recipe");
        let v = path_for_anyone(&settings, &book, &m, &recipes, "Alchemy", "horde", &HashMap::new(), &HashMap::new()).unwrap();
        assert_eq!((v.profession.as_str(), v.skill, v.level, v.character.as_str()), ("alchemy", 0, 60, ""), "a new character, whoever plays");
        assert_eq!(v.steps.first().map(|s| s.kind.as_str()), Some("rank"), "the profession is learned first");
        let alchemy: HashSet<u32> = recipes.iter().filter(|r| r.profession == "alchemy").map(|r| r.spell_id).collect();
        assert!(crafts(&v).iter().all(|s| alchemy.contains(&s.spell_id)), "only the profession's own recipes");
        // The same path as the engine's for anyone from 0, when the game
        // told the app nothing more (no trainer window, no merchant).
        let engine = e.leveling(&m, None, "alchemy", Some(0)).unwrap().unwrap();
        assert_eq!(v.steps.iter().map(|s| (s.kind.as_str(), s.spell_id, s.from, s.to, s.crafts)).collect::<Vec<_>>(), engine.steps.iter().map(|s| (s.kind.as_str(), s.spell_id, s.from, s.to, s.crafts)).collect::<Vec<_>>());
        assert_eq!((v.to, v.stop.as_str()), (engine.to, engine.stop.as_str()));
        // A merchant of a recipe item is said where the recipe is bought.
        if let Some(step) = crafts(&v).into_iter().find(|s| s.learn_item > 0) {
            let merchants: HashMap<u32, RecipeMerchant> = [(step.learn_item, RecipeMerchant { price: 1, name: "Vendor".into(), zone: Some("Desolace".into()) })].into_iter().collect();
            let w = path_for_anyone(&settings, &book, &m, &recipes, "alchemy", "horde", &merchants, &HashMap::new()).unwrap();
            assert!(w.steps.iter().any(|s| s.learn_where == "Vendor (Desolace)"), "{:?}", w.steps.iter().map(|s| &s.learn_where).collect::<Vec<_>>());
        }
    }

    #[test]
    fn an_essence_the_path_buys_as_the_other_one_of_its_tier_is_said() {
        use capital_core::auctions::{MarketSnapshot, PriceLevel, PriceQuote, SourceKind};
        use capital_core::disenchant::{GREATER_ETERNAL, LESSER_ETERNAL};
        use capital_core::item::ItemInfo;
        use capital_core::recipe::Reagent;
        let (_, m) = demo();
        let q = |item: u32, price: i64, units: u64| PriceQuote {
            item_id: item,
            variant: String::new(),
            min_buyout: price,
            market_value: price,
            median: price,
            quantity: units,
            auctions: 1,
            sold_per_day: Some(50.0),
            change_24h: None,
            sale_rate: None,
            avg_sale: None,
            depth: vec![PriceLevel { price, quantity: units }],
        };
        let snapshot = MarketSnapshot { market: m.clone(), source: SourceKind::Demo, taken_at: NOW, quotes: vec![q(LESSER_ETERNAL, 15_000, 100_000), q(GREATER_ETERNAL, 36_000, 50_000)] };
        let book = PriceBook::new(&snapshot, &[ItemInfo::named(LESSER_ETERNAL, "Lesser Eternal Essence"), ItemInfo::named(GREATER_ETERNAL, "Greater Eternal Essence")], capital_core::fees::FeeSchedule::FACTION);
        let rod = SkillRecipe {
            spell_id: 990_700,
            recipe_id: None,
            name: "Demo Rod".into(),
            profession: "enchanting".into(),
            product_id: 0,
            yield_min: 1,
            yield_max: 1,
            reagents: vec![Reagent { item_id: LESSER_ETERNAL, quantity: 1 }],
            taught_by: vec![],
            learn: None,
            yellow: 1,
            grey: 600,
            cooldown_secs: None,
        };
        let v = path_for_anyone(&Settings::default(), &book, &m, std::slice::from_ref(&rod), "enchanting", "horde", &HashMap::new(), &HashMap::new()).unwrap();
        let line = v.shopping.iter().find(|b| b.item_id == LESSER_ETERNAL).expect("the Lesser are bought");
        let text = line.convert_text.as_deref().expect("as Greater split");
        assert!(text.starts_with("Buy ") && text.contains(" Greater Eternal Essence to split (right-click): ") && text.ends_with("Lesser Eternal Essence at 1g 20s each instead of 1g 50s"), "{text}");
        assert_eq!(line.total, (line.quantity.div_ceil(3) * 36_000) as i64, "the Greater's gold");

        // Two Greater held: six Lesser the character need not buy, off the
        // list and the cost, and how in words.
        let who = |stock: &[(u32, u64)]| Subject {
            character_id: "c".into(),
            name: "Liraen (demo)".into(),
            faction: "horde".into(),
            skill: 1,
            cap: 300,
            level: 60,
            known: HashSet::from([990_700]),
            known_recipes: HashSet::new(),
            stock: stock.iter().copied().collect(),
            own_supply: HashMap::new(),
        };
        let path = |stock: &[(u32, u64)]| build(&Settings::default(), &book, &m, std::slice::from_ref(&rod), &[], &HashMap::new(), None, "enchanting", &who(stock), &HashMap::new());
        let (bare, held) = (path(&[]), path(&[(GREATER_ETERNAL, 2)]));
        assert_eq!(held.held, ["Split 2 Greater Eternal Essence you hold (right-click): 6 Lesser Eternal Essence you need not buy."]);
        assert!(bare.held.is_empty() && held.shopping[0].quantity == bare.shopping[0].quantity - 6);
        assert_eq!(bare.cost_materials - held.cost_materials, 72_000, "two Greater less to buy");
        let step = &held.steps[0];
        assert_eq!((step.reagents[0].converted, step.reagents[0].buy), (6, step.reagents[0].quantity - 6));
        assert!(step.lines.iter().any(|l| l.contains("(6 from the Greater Eternal Essence you hold; ")), "{:?}", step.lines);
        // The addon takes them off itself, from the bags as they are then:
        // its file says the units not held as they are, all of them.
        let mut lua = String::new();
        crate::addon_data::render_leveling(&mut lua, std::slice::from_ref(&held));
        let q = step.reagents[0].quantity;
        assert!(lua.contains(&format!("m = {{ {{ {LESSER_ETERNAL}, {q}, 0, {q}, ")), "{lua}");
        assert!(!lua.contains("you need not buy"), "{lua}");
    }

    #[test]
    fn the_total_holds_ranks_and_the_trainers_fee_once_read() {
        let (e, m) = demo();
        // The demo character: Alchemy 210 of 225, level 42; the artisan
        // rank (a trainer's) is on the way, its fee not read yet.
        let v = e.leveling(&m, None, "alchemy", None).unwrap().unwrap();
        let rank = v.steps.iter().find(|s| s.kind == "rank").unwrap();
        assert!(!rank.fee_known && rank.fee == 0 && v.fees_unknown == 1 && v.rank_fees == 0);
        assert!(rank.lines.iter().any(|l| l.contains("non è nel totale") || l.contains("not in the total")), "{:?}", rank.lines);
        assert!(v.notes.iter().any(|n| n.contains("not included") || n.contains("non è compreso")), "{:?}", v.notes);
        // One total with everything; the gold to keep aside on top of it
        // holds the spare crafts' materials and nothing sold back.
        assert_eq!(v.total, v.net + v.rank_costs + v.rank_fees);
        assert!(v.spare_cost > 0 && v.spare_cost == crafts(&v).iter().map(|s| s.spare_cost).sum::<i64>());
        assert_eq!(v.keep_aside, v.cost_materials + v.spare_cost + v.cost_recipes + v.rank_costs + v.rank_fees);
        // The trainer's window lists the rank (by its skill and level, in
        // the client's own words): the fee is in the total and the range.
        let line = TrainerLine { profession: "alchemy".into(), name: "Alchimista Artigiano".into(), skill: 200, cost: Some(50_000), product_id: None, level: Some(35), seen_at: NOW };
        e.db().upsert_trainer_lines(&[line]).unwrap();
        let after = e.leveling(&m, None, "alchemy", None).unwrap().unwrap();
        let rank = after.steps.iter().find(|s| s.kind == "rank").unwrap();
        assert!(rank.fee_known && rank.fee == 50_000 && after.fees_unknown == 0 && after.rank_fees == 50_000);
        assert!(rank.lines.iter().any(|l| l.contains("5g")), "{:?}", rank.lines);
        assert_eq!(after.total, v.total + 50_000);
        assert_eq!(after.keep_aside, v.keep_aside + 50_000);
        let (o, o_before) = (after.cost_outcome.unwrap(), v.cost_outcome.unwrap());
        assert_eq!(o.p50.map(|p| p - 50_000), o_before.p50, "the fee moves the whole range: {o:?} {o_before:?}");
    }

    #[test]
    fn a_trainers_recipe_not_read_yet_waits_for_its_yellow() {
        let (e, m) = demo();
        let v = e.leveling(&m, None, "alchemy", None).unwrap().unwrap();
        // The philter turns yellow at 285 and no trainer's window listed it:
        // counted from 285, never earlier, to be confirmed at the trainer.
        let philter = crafts(&v).into_iter().find(|s| s.title.starts_with("Philter")).unwrap();
        assert_eq!((philter.learn.as_str(), philter.learn_skill), ("trainer_estimated", 285));
        assert!(philter.from >= 285, "{}", philter.from);
        assert!(philter.lines.iter().any(|l| l.contains("da confermare dall'istruttore") || l.contains("to be confirmed at the trainer")), "{:?}", philter.lines);
    }

    #[test]
    fn each_stretch_says_what_else_was_weighed() {
        let (e, m) = demo();
        let v = e.leveling(&m, None, "alchemy", None).unwrap().unwrap();
        for s in crafts(&v) {
            // In one sentence, the last one (the addon keeps eight lines).
            assert!(s.lines.len() <= 8 && s.lines.last() == Some(&s.alt_line), "{:?}", s.lines);
            assert!(s.alt_line.starts_with("Alternative considerate") || s.alt_line.starts_with("Alternatives considered"), "{}", s.alt_line);
            assert!(s.alternatives.len() <= 3 && s.excluded.len() <= 5);
        }
        // The first stretch: the draught, the elixir weighed at a known
        // extra cost, the transmute left out for its cooldown.
        let first = crafts(&v)[0];
        let elixir = first.alternatives.iter().find(|a| a.name.starts_with("Elixir")).expect("weighed");
        assert!(elixir.extra > 0 && first.alt_line.contains(&format!("+{}", coins("en", elixir.extra))), "{}", first.alt_line);
        assert!(first.excluded.iter().any(|x| x.why == "cooldown" && x.name.starts_with("Transmute")), "{:?}", first.excluded);
    }

    #[test]
    fn a_recipe_a_merchant_sells_says_who_and_where() {
        use capital_core::merchant::MerchantOffer;
        use capital_core::routes::{MapArt, NotedPlace};
        let (e, m) = demo();
        // A recipe taught by an item, learnable at 250: cheap to craft. Not
        // on sale at the house; a merchant in a zone for levels 45-55 sells
        // a few of it for 1g.
        let mut recipes = e.db().skill_recipes(None).unwrap();
        recipes.push(SkillRecipe {
            spell_id: 990_050,
            recipe_id: None,
            name: "Tonic of Dusk (demo)".into(),
            profession: "alchemy".into(),
            product_id: 0,
            yield_min: 1,
            yield_max: 1,
            reagents: vec![capital_core::recipe::Reagent { item_id: 900_002, quantity: 1 }],
            taught_by: vec![900_013],
            learn: Some(250),
            yellow: 260,
            grey: 320,
            cooldown_secs: None,
        });
        e.db().replace_skill_recipes(&recipes, NOW).unwrap();
        let off = |v: &LevelingView| crafts(v).into_iter().find(|s| s.title.starts_with("Tonic")).map(|s| s.learn.clone());
        let v = e.leveling(&m, None, "alchemy", None).unwrap().unwrap();
        assert_eq!(off(&v), None, "no item that teaches it is on sale");
        assert!(crafts(&v).iter().any(|s| s.excluded.iter().any(|x| x.name.starts_with("Tonic") && x.why == "no_source")), "said why");
        let offer = MerchantOffer { npc_id: 4242, merchant: "Supplier (demo)".into(), faction: Some("Alliance".into()), item_id: 900_013, price: Some(10_000), stack: 1, available: Some(1), favor: None, seen_at: NOW };
        e.db().upsert_merchant_offers(&[offer]).unwrap();
        let place = NotedPlace { key: "npc:4242".into(), kind: "merchant".into(), name: "Supplier (demo)".into(), npc_id: Some(4242), map_id: 1444, x: 30.0, y: 40.0, zone: "Feralas".into(), at: NOW, ..Default::default() };
        e.db().upsert_places(&[place]).unwrap();
        e.db().upsert_map_art(&[MapArt { map_id: 1444, name: "Feralas".into(), levels: Some((45, 55)), ..Default::default() }], NOW).unwrap();
        let v = e.leveling(&m, None, "alchemy", None).unwrap().unwrap();
        let tonic = crafts(&v).into_iter().find(|s| s.title.starts_with("Tonic")).expect("bought from the merchant and used");
        assert_eq!((tonic.learn.as_str(), tonic.learn_item, tonic.recipe_cost, tonic.learn_where.as_str()), ("vendor", 900_013, 10_000, "Supplier (demo) (Feralas)"));
        assert!(tonic.from >= 250);
        let line = tonic.lines.iter().find(|l| l.contains("Supplier")).expect("the learn line");
        assert!(line.contains("1g") && line.contains("45–55") && line.contains("42"), "{line}");
        // A merchant of the other faction is no help.
        let horde = MerchantOffer { npc_id: 4242, merchant: "Supplier (demo)".into(), faction: Some("Horde".into()), item_id: 900_013, price: Some(10_000), stack: 1, available: Some(1), favor: None, seen_at: NOW + 1 };
        e.db().upsert_merchant_offers(&[horde]).unwrap();
        assert_eq!(off(&e.leveling(&m, None, "alchemy", None).unwrap().unwrap()), None);
    }

    /// The addon's planner counts an estimated recipe from the same skill
    /// (the cases of fixtures/parity.lua; the addon's side:
    /// addon/tests/test_planner.lua).
    #[test]
    fn the_learn_rule_answers_the_shared_cases_as_the_addon_does() {
        let file = capital_savedvars::lua::parse_file(include_str!("../../../fixtures/parity.lua")).unwrap();
        let parity = file.get("Parity").and_then(|v| v.as_table()).unwrap();
        let cases: Vec<_> = parity.get("learn").and_then(|v| v.as_table()).unwrap().entries.values().filter_map(|v| v.as_table()).cloned().collect();
        assert!(cases.len() >= 5);
        let int = |t: &capital_savedvars::lua::LuaTable, k: &str| t.get(k).and_then(|v| v.as_i64()).map(|v| v as u32);
        for c in &cases {
            let (at, est) = core::learn_at(int(c, "y").unwrap(), int(c, "item"), int(c, "trainer"));
            assert_eq!((at, est), (int(c, "at").unwrap(), c.get("est").and_then(|v| v.as_bool()).unwrap()), "{c:?}");
        }
    }

    /// The path on the cases of fixtures/parity.lua's `path` (the addon's
    /// side: addon/tests/test_planner.lua).
    #[test]
    fn the_path_answers_the_shared_cases_as_the_addon_does() {
        use capital_core::auctions::{MarketSnapshot, PriceLevel, PriceQuote, SourceKind};
        use capital_core::item::ItemInfo;
        use capital_core::recipe::Reagent;
        use capital_savedvars::lua::LuaTable;
        let file = capital_savedvars::lua::parse_file(include_str!("../../../fixtures/parity.lua")).unwrap();
        let int = |t: &LuaTable, k: &str| t.get(k).and_then(|v| v.as_i64());
        let list = |t: &LuaTable, k: &str| -> Vec<LuaTable> {
            let Some(l) = t.get(k).and_then(|v| v.as_table()) else { return Vec::new() };
            (1..=l.len() as i64).filter_map(|i| l.get_index(i)?.as_table().cloned()).collect()
        };
        let words = |t: &LuaTable, k: &str| -> Vec<String> {
            let Some(l) = t.get(k).and_then(|v| v.as_table()) else { return Vec::new() };
            (1..=l.len() as i64).filter_map(|i| Some(l.get_index(i)?.as_str()?.to_string())).collect()
        };
        let pair = |t: &LuaTable| (t.get_index(1).and_then(|v| v.as_i64()).unwrap(), t.get_index(2).and_then(|v| v.as_i64()).unwrap());
        let market = demo().1;
        let most = file.get("Parity").and_then(|v| v.as_table()?.get("dearest")).and_then(|v| v.as_table()).unwrap();
        assert_eq!(int(most, "ratio").map(|r| r as f64), Some(capital_core::anomaly::RESET_RATIO));
        for c in (1..=most.len() as i64).filter_map(|i| most.get_index(i)?.as_table()) {
            assert_eq!(Some(capital_core::pricing::dearest(int(c, "usual").unwrap())), int(c, "most"), "{c:?}");
        }
        let cases = list(file.get("Parity").and_then(|v| v.as_table()).unwrap(), "path");
        assert!(cases.len() >= 16);
        for (n, c) in cases.iter().enumerate() {
            let (mut quotes, mut items, mut stock, mut usual) = (Vec::new(), Vec::new(), HashMap::new(), HashMap::new());
            for (k, v) in &c.get("items").and_then(|v| v.as_table()).unwrap().entries {
                let (capital_savedvars::lua::LuaKey::Int(id), Some(t)) = (k, v.as_table()) else { panic!("{k:?}") };
                let id = *id as u32;
                let mut info = ItemInfo::named(id, format!("Item {id}"));
                info.vendor_sell = int(t, "sells");
                info.vendor_buy = int(t, "vendor");
                info.sold_by_vendor = info.vendor_buy.is_some();
                items.push(info);
                if let Some(have) = int(t, "have") {
                    stock.insert(id, have as u64);
                }
                if let Some(u) = int(t, "usual") {
                    usual.insert(id, u);
                }
                if let Some(price) = int(t, "price") {
                    let depth: Vec<PriceLevel> = list(t, "levels").iter().map(pair).map(|(price, q)| PriceLevel { price, quantity: q as u64 }).collect();
                    quotes.push(PriceQuote {
                        item_id: id,
                        variant: String::new(),
                        min_buyout: depth.first().map_or(price, |l| l.price),
                        market_value: price,
                        median: price,
                        quantity: int(t, "listed").unwrap_or(0) as u64,
                        auctions: depth.len() as u32,
                        sold_per_day: int(t, "sold").map(|n| n as f64),
                        change_24h: None,
                        sale_rate: None,
                        avg_sale: None,
                        depth,
                    });
                }
            }
            let recipes: Vec<SkillRecipe> = list(c, "recipes")
                .iter()
                .map(|r| SkillRecipe {
                    spell_id: int(r, "id").unwrap() as u32,
                    recipe_id: None,
                    name: format!("Recipe {}", int(r, "id").unwrap()),
                    profession: "testing".into(),
                    product_id: int(r, "out").unwrap_or(0) as u32,
                    yield_min: int(r, "yield").unwrap_or(1) as u32,
                    yield_max: int(r, "yield").unwrap_or(1) as u32,
                    reagents: list(r, "r").iter().map(pair).map(|(i, q)| Reagent { item_id: i as u32, quantity: q as u32 }).collect(),
                    taught_by: Vec::new(),
                    learn: None,
                    yellow: int(r, "y").unwrap() as u32,
                    grey: int(r, "g").unwrap() as u32,
                    cooldown_secs: None,
                })
                .collect();
            let known: HashSet<u32> = recipes.iter().map(|r| r.spell_id).collect();
            let snapshot = MarketSnapshot { market: market.clone(), source: SourceKind::Demo, taken_at: NOW, quotes };
            let book = PriceBook::new(&snapshot, &items, capital_core::fees::FeeSchedule::FACTION).with_usual(usual);
            let input = LevelingInput {
                profession: "testing",
                skill: int(c, "skill").unwrap() as u32,
                cap: 300,
                level: 60,
                recipes: &recipes,
                known: &known,
                known_recipes: &HashSet::new(),
                ranks: &[],
                trainer: &HashMap::new(),
                trainer_reach: None,
                untaught: &HashSet::new(),
                stock: &stock,
                own_supply: &stock,
                merchants: &HashMap::new(),
            };
            let plan = core::plan(&book, &input, &LevelingParams::default());
            let steps: Vec<String> = plan
                .steps
                .iter()
                .filter_map(|s| match s {
                    Step::Craft(s) => Some(format!("{} {} {} {} {} {}", s.spell_id, s.from, s.to, s.crafts, s.cost, s.recovered)),
                    _ => None,
                })
                .collect();
            let buy: Vec<String> = plan.shopping.iter().map(|b| format!("{} {} {} {}", b.item_id, b.quantity, b.short, b.total)).collect();
            assert_eq!((steps, buy), (words(c, "steps"), words(c, "buy")), "case {}: {c:?}", n + 1);
            assert_eq!((plan.to as i64, plan.cost_materials, plan.recovered), (int(c, "to").unwrap(), int(c, "cost").unwrap(), int(c, "back").unwrap()), "case {}", n + 1);
        }
    }

    /// "Never this item" holds on the path too: no recipe that makes it or
    /// asks for it, and the notes say how many were left out.
    #[test]
    fn the_path_leaves_out_what_is_never_to_be_offered() {
        let (e, m) = demo();
        let path = || e.leveling(&m, None, "alchemy", None).unwrap().unwrap();
        let before = path();
        let herb = crafts(&before)[0].reagents[0].item_id;
        let uses = |v: &LevelingView, i: u32| crafts(v).iter().any(|s| s.product_id == i || s.reagents.iter().any(|r| r.item_id == i));
        assert!(uses(&before, herb) && !before.notes.iter().any(|n| n.contains("never want offered") || n.contains("non vuoi più vedere")));
        e.set_item_excluded(herb, true).unwrap();
        let after = path();
        assert!(!uses(&after, herb), "still asks for it");
        assert!(after.notes.iter().take(6).any(|n| n.contains("never want offered: ") || n.contains("non vuoi più vedere: ")), "{:?}", after.notes);
        e.set_item_excluded(herb, false).unwrap();
        assert_eq!(path().steps.len(), before.steps.len());
    }

    #[test]
    fn profession_names_in_both_languages() {
        assert_eq!(profession_slug("Alchimia"), Some("alchemy"));
        assert_eq!(profession_slug("first aid"), Some("first-aid"));
        assert_eq!(profession_slug("Primo Soccorso"), Some("first-aid"));
        assert_eq!(profession_slug("tailoring"), Some("tailoring"));
        // As German, French and Spanish clients name them.
        assert_eq!(profession_slug("Verzauberkunst"), Some("enchanting"));
        assert_eq!(profession_slug("travail du cuir"), Some("leatherworking"));
        assert_eq!(profession_slug("Ingeniería"), Some("engineering"));
        assert_eq!(profession_slug("Erste Hilfe"), Some("first-aid"));
        assert_eq!(profession_slug("Herbalism"), None, "no recipes to level it with");
    }
}
