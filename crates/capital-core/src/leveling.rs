//! Leveling a profession: the cheapest way from a skill to a target at
//! today's prices.
//!
//! What the path rests on, and how sure each part is:
//!
//! * **Thresholds** (game data). Every recipe has the skill at which it
//!   turns yellow and the skill at which it turns grey. Below yellow it is
//!   orange and every craft gives a point; from grey on it gives none.
//! * **The chance in between** (a rule of the original game, not measured
//!   on Forever). Between yellow and grey the chance of a point falls in a
//!   straight line, `(grey − skill) / (grey − yellow)`: players worked it
//!   out on the original game and Blizzard never published it. The addon
//!   counts the player's own crafts, so the figure can be checked.
//! * **When a recipe can be learned.** An item that teaches a recipe states
//!   the skill it needs (game data). The game's files do not say at which
//!   skill a trainer teaches one: that comes from a trainer's window once
//!   the player has opened it ([`TrainerFact`]), and until then the path
//!   counts on it from the skill at which it turns yellow, the latest it
//!   can be learned ([`learn_at`]), marked as an estimate: never earlier
//!   than possible, so no stretch starts where the player cannot.
//! * **Ranks.** A profession is capped by its rank; the next rank needs a
//!   character level. The path stops where the level does not allow more.
//!
//! The path is found in two passes. The first is a dynamic programme over
//! skill points with constant prices per craft: `best[s]` is the least net
//! cost to reach `s`, and a stretch on one recipe costs its recipe (when it
//! has to be bought) plus its net cost per craft times the crafts the
//! stretch is expected to take. A recipe that has to be bought is therefore
//! used only where it saves more than it costs. The second pass walks the
//! chosen stretches in order with real quantities: it takes what the
//! character already has, then what earlier steps made, buys the rest up
//! the order book, and sells what is left where it nets more (the auction
//! house for as many as it will take, a merchant for the others).

use std::collections::{BTreeMap, HashMap, HashSet};

use serde::{Deserialize, Serialize};

use crate::money::Copper;
use crate::pricing::{PriceBook, PriceSource};
use crate::recipe::Reagent;
use crate::ItemId;

/// The highest skill of a profession.
pub const MAX_SKILL: u32 = 300;

/// A recipe as the leveling path sees it. Unlike [`crate::recipe::Recipe`]
/// it may make no item (an enchantment) and carries the skill thresholds.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct SkillRecipe {
    /// The spell the client casts (the id a character's known recipes carry).
    pub spell_id: u32,
    /// The Web API's recipe id, when it differs.
    #[serde(default)]
    pub recipe_id: Option<u32>,
    pub name: String,
    /// Lowercase profession slug.
    pub profession: String,
    /// 0 when the craft makes no item.
    #[serde(default)]
    pub product_id: ItemId,
    pub yield_min: u32,
    pub yield_max: u32,
    pub reagents: Vec<Reagent>,
    /// The items that teach it; empty when a trainer does.
    #[serde(default)]
    pub taught_by: Vec<ItemId>,
    /// The skill its recipe item needs. `None` for a trainer's recipe.
    #[serde(default)]
    pub learn: Option<u32>,
    pub yellow: u32,
    pub grey: u32,
    #[serde(default)]
    pub cooldown_secs: Option<u32>,
}

impl SkillRecipe {
    pub fn expected_yield(&self) -> f64 {
        let lo = self.yield_min.max(1) as f64;
        let hi = self.yield_max.max(self.yield_min).max(1) as f64;
        (lo + hi) / 2.0
    }

    /// Whether a character knows it: `spells` are the ids the client
    /// reports, `recipes` the Web API's (a Battle.net profile). The two
    /// number the same crafts differently and overlap, so each is matched
    /// against its own.
    pub fn is_known_by(&self, spells: &HashSet<u32>, recipes: &HashSet<u32>) -> bool {
        spells.contains(&self.spell_id) || recipes.contains(&self.recipe_id.unwrap_or(self.spell_id))
    }
}

/// The colour the game gives a recipe at a skill.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Colour {
    Orange,
    Yellow,
    Green,
    Grey,
}

/// The colour of a recipe with these thresholds at `skill`. Green starts
/// halfway between yellow and grey.
pub fn colour(yellow: u32, grey: u32, skill: u32) -> Colour {
    if skill >= grey {
        Colour::Grey
    } else if skill < yellow {
        Colour::Orange
    } else if skill < yellow + (grey - yellow) / 2 {
        Colour::Yellow
    } else {
        Colour::Green
    }
}

/// The chance that a craft at `skill` gives a skill point. `bonus` is added
/// as a share of the chance (0.2 = one fifth more), for perks that raise
/// it; an orange recipe stays at 1.
pub fn chance(yellow: u32, grey: u32, skill: u32, bonus: f64) -> f64 {
    if skill >= grey {
        0.0
    } else if skill < yellow {
        1.0
    } else {
        (((grey - skill) as f64 / (grey - yellow) as f64) * (1.0 + bonus.max(0.0))).min(1.0)
    }
}

/// The crafts expected to go from `from` to `to` on one recipe (infinite
/// when the recipe turns grey on the way).
pub fn expected_crafts(yellow: u32, grey: u32, from: u32, to: u32, bonus: f64) -> f64 {
    (from..to).map(|s| 1.0 / chance(yellow, grey, s, bonus)).sum()
}

/// The chance that `crafts` crafts on one recipe are enough to go from
/// `from` to `to`: each craft at a skill gives a point with that skill's
/// chance, independently of the others.
pub fn chance_of_reaching(yellow: u32, grey: u32, from: u32, to: u32, bonus: f64, crafts: u64) -> f64 {
    reach(yellow, grey, from, to, bonus, |n, _| n >= crafts).1
}

/// The fewest crafts that reach `to` from `from` at least `sure` of the
/// times (0.95: nineteen times in twenty). `None` when the recipe turns
/// grey on the way, or `sure` is not a chance below 1.
pub fn crafts_for(yellow: u32, grey: u32, from: u32, to: u32, bonus: f64, sure: f64) -> Option<u64> {
    if !(0.0..1.0).contains(&sure) || (from..to).any(|s| chance(yellow, grey, s, bonus) <= 0.0) {
        return None;
    }
    let (n, p) = reach(yellow, grey, from, to, bonus, |_, done| done >= sure);
    (p >= sure).then_some(n)
}

/// Crafts one after the other, keeping the chance of standing at each skill:
/// stops when `stop(crafts made, chance of being at `to`)` says so. Returns
/// the crafts made and that chance.
fn reach(yellow: u32, grey: u32, from: u32, to: u32, bonus: f64, stop: impl Fn(u64, f64) -> bool) -> (u64, f64) {
    let points = to.saturating_sub(from) as usize;
    if points == 0 {
        return (0, 1.0);
    }
    let p: Vec<f64> = (from..to).map(|s| chance(yellow, grey, s, bonus)).collect();
    let mut at = vec![0.0; points + 1];
    at[0] = 1.0;
    let mut n = 0u64;
    // Far more crafts than any stretch takes: a guard, not a limit met.
    while !stop(n, at[points]) && n < 200_000 {
        for j in (0..points).rev() {
            let moved = at[j] * p[j];
            at[j + 1] += moved;
            at[j] -= moved;
        }
        n += 1;
    }
    (n, at[points])
}

/// A rank of a profession: it caps the skill at `cap`, can be learned from
/// `from_skill` and needs the character at `level`.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Rank {
    /// `apprentice`, `journeyman`, `expert`, `artisan`.
    pub key: String,
    pub cap: u32,
    pub from_skill: u32,
    pub level: u32,
}

/// What a trainer's window said about a recipe.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct TrainerFact {
    /// The skill the trainer asks for.
    pub skill: u32,
    #[serde(default)]
    pub cost: Option<Copper>,
}

/// The skill from which a recipe the character does not know can be used,
/// and whether that is an estimate: what a trainer's window said, else the
/// skill its item asks; without either, the skill at which it turns yellow,
/// the latest it can be learned (a recipe is learnable at the latest where
/// it stops being orange), marked as an estimate. Never earlier than
/// possible: a recipe whose orange range is nothing (learnable 250, yellow
/// 250) is not counted on at 240. The addon's own planner follows the same
/// rule (Planner.lua `P.LearnAt`; the shared cases are in
/// fixtures/parity.lua).
pub fn learn_at(yellow: u32, item_skill: Option<u32>, trainer_skill: Option<u32>) -> (u32, bool) {
    if let Some(s) = trainer_skill {
        return (s.max(1), false);
    }
    if let Some(s) = item_skill.filter(|s| *s > 0) {
        return (s, false);
    }
    (yellow.max(1), true)
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct LevelingParams {
    pub target: u32,
    /// How many points before yellow the profession's recipe items can be
    /// learned, at their low quartile: said to the player as a hint (ask
    /// the trainer from there), never counted on. The path counts a
    /// trainer's recipe no window has listed from yellow ([`learn_at`]).
    pub trainer_lead: u32,
    /// Share of a product's daily sales counted as the player's.
    pub share: f64,
    /// Days over which the products are sold.
    pub sale_days: f64,
    /// A product selling less than this a day goes to the merchant.
    pub min_sold_per_day: f64,
    /// What a craft's time is counted as, in copper: without it the path
    /// would take a hundred green crafts to save a few coppers.
    pub craft_effort: f64,
    /// What a change of recipe is counted as, in copper (new materials to
    /// buy, other products to sell): without it the path would hop between
    /// recipes for two crafts each.
    pub step_effort: f64,
    /// Recipes with a longer cooldown are left out.
    pub max_cooldown_secs: u32,
    /// Added share of the skill-up chance (the Working Overtime perk).
    pub chance_bonus: f64,
}

impl Default for LevelingParams {
    fn default() -> Self {
        LevelingParams { target: MAX_SKILL, trainer_lead: 5, share: 0.10, sale_days: 7.0, min_sold_per_day: 2.0, craft_effort: 50.0, step_effort: 1_000.0, max_cooldown_secs: 600, chance_bonus: 0.0 }
    }
}

pub struct LevelingInput<'a> {
    pub profession: &'a str,
    /// Current skill (0 when the profession is not learned yet).
    pub skill: u32,
    /// The cap of the rank the character has (0 when not learned).
    pub cap: u32,
    pub level: u32,
    pub recipes: &'a [SkillRecipe],
    /// Known recipes by the client's spell id.
    pub known: &'a HashSet<u32>,
    /// Known recipes by the Web API's recipe id (a Battle.net profile).
    pub known_recipes: &'a HashSet<u32>,
    /// Ranks in any order.
    pub ranks: &'a [Rank],
    /// What trainers were seen to teach, by spell id: in the player's own
    /// windows, then in the world catalogue.
    pub trainer: &'a HashMap<u32, TrainerFact>,
    /// How far the trainers' windows this character opened go: the
    /// highest skill asked by a line that names the item it makes (`None`
    /// when it opened none). A recipe guessed to be a trainer's and
    /// learnable at or below it, whose item those windows did not list, is
    /// no trainer's to teach. Lines without an item (enchantments) prove
    /// nothing: they are matched by name, which a client in another
    /// language spells differently.
    pub trainer_reach: Option<u32>,
    /// Recipes neither an item nor a trainer teaches ([`untaught`]).
    pub untaught: &'a HashSet<u32>,
    /// Units the character already has, by item.
    pub stock: &'a HashMap<ItemId, u64>,
    /// Units the character has to sell already, by item: those held
    /// anywhere and those on sale. They take their place among the units
    /// the house takes of a product, so that a path worked out again with
    /// the bags full of it counts on no more than before.
    pub own_supply: &'a HashMap<ItemId, u64>,
    /// What one unit costs at a merchant the addon saw selling it for gold,
    /// limited supply included (a recipe a merchant sells a few of): with
    /// the house's price, the cheaper is counted for an item that teaches
    /// a recipe.
    pub merchants: &'a HashMap<ItemId, Copper>,
}

/// A line of a profession trainer's window as the game listed it: what it
/// teaches, the skill it asks and its price. A recipe that makes an item
/// carries the item; a rank (Journeyman …) or an enchantment does not.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct TrainerLine {
    /// The profession's key (`cooking`, `first-aid` …).
    pub profession: String,
    /// The line's name in the client's language.
    pub name: String,
    pub skill: u32,
    #[serde(default)]
    pub cost: Option<Copper>,
    #[serde(default)]
    pub product_id: Option<ItemId>,
    /// Character level asked, when the line asks one.
    #[serde(default)]
    pub level: Option<u32>,
    #[serde(default)]
    pub seen_at: i64,
}

/// What trainers' windows said about the recipes of a profession, by
/// spell: a line is matched to the recipe that makes its item (when one
/// recipe alone of the profession makes it), else to the recipe of the
/// same name. Lines that match nothing (ranks, another language's names
/// of enchantments) are left out.
pub fn trainer_facts(recipes: &[SkillRecipe], lines: &[TrainerLine], profession: &str) -> HashMap<u32, TrainerFact> {
    let mine: Vec<&SkillRecipe> = recipes.iter().filter(|r| r.profession == profession).collect();
    let mut out = HashMap::new();
    for line in lines.iter().filter(|l| l.profession == profession) {
        let by_item = line.product_id.filter(|p| *p > 0).and_then(|p| {
            let mut making = mine.iter().filter(|r| r.product_id == p);
            match (making.next(), making.next()) {
                (Some(r), None) => Some(*r),
                _ => None,
            }
        });
        // (Two recipes can share a name: a line that names its item is not
        // the one's that makes another.)
        let other = |r: &SkillRecipe| line.product_id.is_some_and(|p| p > 0 && r.product_id > 0 && r.product_id != p);
        let found = by_item.or_else(|| mine.iter().find(|r| r.name.eq_ignore_ascii_case(line.name.trim()) && !other(r)).copied());
        if let Some(r) = found {
            out.insert(r.spell_id, TrainerFact { skill: line.skill.max(1), cost: line.cost.filter(|c| *c >= 0) });
        }
    }
    out
}

/// The recipes of a profession the catalogue's trainers must teach before
/// its silence about another one says something.
const LESSONS_LEAST: usize = 8;

/// The recipes neither an item nor a trainer teaches, by spell id: a quest
/// gives them, a specialisation, or nobody (the game's files keep recipes of
/// another version of the game). Without this, a recipe no item teaches is
/// taken for a trainer's. Two signs:
///
/// * none of the world catalogue's trainers teaches it (`lessons`, by
///   spell), though they teach recipes of its profession that turn yellow
///   no earlier; past those the catalogue's silence says nothing;
/// * another recipe of its profession has its name and turns yellow before
///   it: what teaches the first teaches the name, and this one is a copy.
pub fn untaught(recipes: &[SkillRecipe], lessons: &HashMap<u32, TrainerFact>) -> HashSet<u32> {
    let mut first: HashMap<(&str, String), (u32, u32)> = HashMap::new();
    let mut reach: HashMap<&str, (usize, u32)> = HashMap::new();
    for r in recipes {
        let e = first.entry((&r.profession, r.name.to_lowercase())).or_insert((r.yellow, r.spell_id));
        *e = (*e).min((r.yellow, r.spell_id));
        if lessons.contains_key(&r.spell_id) {
            let e = reach.entry(&r.profession).or_default();
            *e = (e.0 + 1, e.1.max(r.yellow));
        }
    }
    let silent = |r: &SkillRecipe| reach.get(r.profession.as_str()).is_some_and(|(n, to)| *n >= LESSONS_LEAST && r.yellow <= *to);
    let copy = |r: &SkillRecipe| first.get(&(r.profession.as_str(), r.name.to_lowercase())).is_some_and(|f| f.1 != r.spell_id);
    recipes.iter().filter(|r| r.taught_by.is_empty() && !lessons.contains_key(&r.spell_id) && (silent(r) || copy(r))).map(|r| r.spell_id).collect()
}

/// What trainers' windows asked for each rank of a profession, by the
/// rank's key: a line that makes no item and is no recipe of the
/// profession, asking the rank's skill or its character level (the
/// window's own names of ranks differ by language and client). A line
/// that fits two ranks, or none, says nothing.
pub fn rank_fees(recipes: &[SkillRecipe], lines: &[TrainerLine], profession: &str, ranks: &[Rank]) -> HashMap<String, Copper> {
    let mut out: HashMap<String, (Copper, i64)> = HashMap::new();
    for line in lines.iter().filter(|l| l.profession == profession && l.product_id.unwrap_or(0) == 0) {
        let Some(cost) = line.cost.filter(|c| *c >= 0) else { continue };
        let name = line.name.trim();
        if recipes.iter().any(|r| r.profession == profession && r.name.eq_ignore_ascii_case(name)) {
            continue;
        }
        let by_skill: Vec<&Rank> = ranks.iter().filter(|r| r.from_skill == line.skill).collect();
        let by_level: Vec<&Rank> = ranks.iter().filter(|r| line.level == Some(r.level) && r.level > 1).collect();
        let both: Vec<&&Rank> = by_skill.iter().filter(|r| by_level.iter().any(|l| l.key == r.key)).collect();
        let rank = match (both.as_slice(), by_skill.as_slice(), by_level.as_slice()) {
            ([one], _, _) => Some(**one),
            ([], [one], []) | ([], [], [one]) => Some(*one),
            _ => None,
        };
        if let Some(rank) = rank {
            // The window read last wins.
            let e = out.entry(rank.key.clone()).or_insert((cost, line.seen_at));
            if line.seen_at >= e.1 {
                *e = (cost, line.seen_at);
            }
        }
    }
    out.into_iter().map(|(k, (c, _))| (k, c)).collect()
}

/// How a recipe of the path is obtained.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum RecipeSource {
    Known,
    /// From a trainer at `skill`; `estimated` when no trainer's window told.
    Trainer { skill: u32, estimated: bool, cost: Option<Copper> },
    /// From an item, bought from a merchant or at the auction house.
    Item { item_id: ItemId, price: Copper, vendor: bool },
}

/// Where a reagent of a step comes from.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ReagentSource {
    Auction,
    Vendor,
    /// Made with another recipe of the profession (`StepReagent::made_with`).
    Craft,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct StepReagent {
    pub item_id: ItemId,
    /// Units one craft takes (0 for the materials of a reagent made on the
    /// way, listed after it with `via`).
    pub per_craft: u32,
    pub quantity: u64,
    /// Taken from what the character has or from an earlier step.
    pub have: u64,
    /// Given by the other essence of the tier the character holds,
    /// converted ([`LevelingPlan::held`]): not bought.
    #[serde(default)]
    pub converted: u64,
    pub buy: u64,
    /// Units the house does not list right now, of those to buy.
    pub short: u64,
    pub cost: Copper,
    pub source: ReagentSource,
    /// The recipe the reagent is made with, when it is made on the way.
    #[serde(default)]
    pub made_with: Option<u32>,
    /// The reagent this material is for, when it is not the step's own.
    #[serde(default)]
    pub via: Option<ItemId>,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct CraftStep {
    pub spell_id: u32,
    pub name: String,
    pub from: u32,
    pub to: u32,
    pub yellow: u32,
    pub grey: u32,
    pub expected_crafts: f64,
    /// `expected_crafts` rounded up: what the shopping list counts.
    pub crafts: u64,
    /// The chance that those crafts are enough (an average is short about
    /// half the times), and the crafts that are enough 19 times in 20 and
    /// 99 in 100.
    #[serde(default)]
    pub enough: f64,
    #[serde(default)]
    pub crafts_95: u64,
    #[serde(default)]
    pub crafts_99: u64,
    pub source: RecipeSource,
    /// What learning the recipe costs when it is known (0 otherwise).
    pub recipe_cost: Copper,
    pub reagents: Vec<StepReagent>,
    /// What the materials cost (what is bought, at the house's prices).
    pub cost: Copper,
    pub product_id: ItemId,
    pub made: u64,
    /// Units a later step uses.
    pub kept: u64,
    pub to_auction: u64,
    pub to_vendor: u64,
    pub recovered: Copper,
    /// What the materials of the crafts over the average that make the
    /// stretch enough 19 times in 20 (`crafts_95 − crafts`) cost, bought
    /// after everything the path buys.
    #[serde(default)]
    pub spare_cost: Copper,
    /// The best other recipes that could take the same stretch, by what
    /// they would cost more (the cheapest first, at most three).
    #[serde(default)]
    pub alternatives: Vec<Alternative>,
    /// Recipes that give points in the stretch and the path could not use,
    /// with the reason (at most five).
    #[serde(default)]
    pub excluded: Vec<Excluded>,
}

/// A recipe that could take a stretch of the path instead of the path's
/// own, priced the same way (the same prices, the same products sold).
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Alternative {
    pub spell_id: u32,
    pub name: String,
    /// What the stretch would cost more in gold on it (below zero: less,
    /// but its crafts or a change of recipe count for more time than that
    /// saves: the path counts 50c a craft and 10s a change).
    pub extra: Copper,
    /// Crafts it would take for the stretch, and how many more than the
    /// path's recipe takes (below zero: fewer).
    pub crafts: u64,
    pub extra_crafts: i64,
    /// What learning it would cost (0 when known, or learned anyway for
    /// another stretch of the path).
    pub recipe_cost: Copper,
}

/// Why a recipe that gives points in a stretch is not on the path.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "why", rename_all = "snake_case")]
pub enum Unusable {
    /// It is learned from an item, and no item that teaches it is on sale
    /// at the house or at a merchant the addon saw.
    NoSource,
    /// A material has no price (none on sale, no merchant sells it).
    NoPrice { item_id: ItemId },
    /// The trainers' windows read in game list what is taught at its skill,
    /// and not it.
    NotTaught,
    /// Taken for a trainer's, but its product sells for far more than a
    /// trainer's recipe would leave ([`DOUBTFUL_MARGIN`]).
    Doubtful,
    /// Its cooldown is too long to level with.
    Cooldown,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Excluded {
    pub spell_id: u32,
    pub name: String,
    pub why: Unusable,
}

impl CraftStep {
    pub fn net(&self) -> Copper {
        self.cost + self.recipe_cost - self.recovered
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct RankStep {
    pub rank: Rank,
    /// The skill at which the path needs it (the cap of the rank before).
    pub at: u32,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(tag = "step", rename_all = "snake_case")]
pub enum Step {
    Craft(CraftStep),
    Rank(RankStep),
}

/// Why the path ends before the target.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(tag = "why", rename_all = "snake_case")]
pub enum Stop {
    /// The next rank needs a higher character level.
    Level { rank: String, needs: u32, have: u32, cap: u32 },
    /// No recipe that can be learned and priced gives points at `skill`.
    NoRecipe { skill: u32 },
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ShoppingItem {
    pub item_id: ItemId,
    pub quantity: u64,
    /// Units the house does not list right now.
    pub short: u64,
    pub total: Copper,
    pub vendor: bool,
    /// An essence bought by way of the other essence of its tier (split or
    /// combined in the bags), when that costs less: `total` is its gold.
    #[serde(default)]
    pub convert: Option<crate::disenchant::EssenceBuy>,
}

/// Essences the character holds that give, converted, the other one of
/// their tier the path would buy.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct HeldEssence {
    /// The essence needed, and the one held.
    pub item_id: ItemId,
    pub from: ItemId,
    /// Units of the held one to convert, what they give and how many of
    /// those are needed.
    pub units: u64,
    pub made: u64,
    pub covers: u64,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct LevelingPlan {
    pub profession: String,
    pub from: u32,
    /// Where the path arrives (the target, or where it stops).
    pub to: u32,
    pub target: u32,
    pub steps: Vec<Step>,
    /// Everything to buy for the whole path, materials only.
    pub shopping: Vec<ShoppingItem>,
    /// Essences held to convert: what they give is not in `shopping` nor
    /// in the cost.
    #[serde(default)]
    pub held: Vec<HeldEssence>,
    pub cost_materials: Copper,
    pub cost_recipes: Copper,
    pub recovered: Copper,
    /// What the materials of the crafts over the average cost, for every
    /// stretch to be enough 19 times in 20 ([`CraftStep::spare_cost`]).
    #[serde(default)]
    pub cost_spare: Copper,
    pub crafts: u64,
    pub stop: Option<Stop>,
    /// Steps whose recipe comes from a trainer at an estimated skill.
    pub estimated: u32,
    pub trainer_lead: u32,
    /// Recipes left out because the market contradicts the guess that a
    /// trainer teaches them (see [`DOUBTFUL_MARGIN`]).
    #[serde(default)]
    pub doubtful: Vec<u32>,
    /// Recipes left out because the trainers' windows read in game list
    /// what is taught at their level and not them (see
    /// [`LevelingInput::trainer_reach`]).
    #[serde(default)]
    pub unlisted: Vec<u32>,
}

impl LevelingPlan {
    pub fn net(&self) -> Copper {
        self.cost_materials + self.cost_recipes - self.recovered
    }
}

/// A recipe no item teaches is taken to come from a trainer: a guess, for
/// the game's files do not say. When its product sells for more than this
/// many times its materials the market says otherwise (a recipe anyone
/// learns from a trainer leaves no such margin for long): its source is
/// not known, and the path does not count on it. The margin has to be worth
/// someone's while too (a shirt listed at 1s for 10c of linen is no sign
/// of a rare recipe): at least [`DOUBTFUL_PROFIT`] a craft.
pub const DOUBTFUL_MARGIN: f64 = 5.0;
pub const DOUBTFUL_PROFIT: f64 = 2_000.0;

/// What a product's price at the auction house counts for when the recipes
/// are chosen. The materials are paid today and the product sells later, at a
/// price that may have moved: at its whole price, a stretch that bought 79g
/// of materials to sell them back for 5g more was preferred to one that cost
/// almost nothing. (What the path says a product brings is its price.)
pub const RESALE_SURE: f64 = 0.75;

/// Numbers of crafts at which a recipe's materials are priced for the first
/// pass (the cost in between is read off the line through them): buying
/// more walks up the order book.
const GRID: [u64; 10] = [1, 2, 5, 10, 20, 40, 80, 160, 320, 640];

/// A recipe ready for the first pass.
struct Candidate<'a> {
    recipe: &'a SkillRecipe,
    /// First skill at which it can be used.
    avail: u32,
    source: RecipeSource,
    fixed: f64,
    /// What the materials of `GRID[i]` crafts cost.
    curve: Vec<f64>,
    /// What a unit of the product brings at a merchant and at the auction
    /// house, how many the house takes, and the units a craft makes.
    vendor: f64,
    auction: f64,
    cap: f64,
    per: f64,
    effort: f64,
}

impl Candidate<'_> {
    /// What the first `n` crafts of the recipe cost net of what their
    /// products bring: the house takes `cap` units at its price, a merchant
    /// the others. Selling to a merchant never counts for more than the
    /// materials cost (a price that says otherwise is a wrong price, not a
    /// way to make gold). Each craft also counts for its time.
    ///
    /// A stretch of the path is priced as the difference of this between
    /// its two ends, counting crafts from the first skill the recipe can be
    /// used at: so the house's appetite and the cheap end of the order book
    /// are there once, for the first crafts, and leaving a recipe to come
    /// back to it later wins nothing.
    fn net(&self, n: f64) -> f64 {
        let materials = match GRID.iter().position(|g| *g as f64 >= n) {
            Some(0) => self.curve[0] * n,
            Some(i) => {
                let (lo, hi) = (GRID[i - 1] as f64, GRID[i] as f64);
                self.curve[i - 1] + (self.curve[i] - self.curve[i - 1]) * (n - lo) / (hi - lo)
            }
            None => self.curve[GRID.len() - 1] * n / GRID[GRID.len() - 1] as f64,
        };
        let units = self.per * n;
        (materials - units * self.vendor).max(0.0) - (self.auction * RESALE_SURE - self.vendor).max(0.0) * self.cap.min(units) + self.effort * n
    }

    /// The crafts from `lo` to `hi` (infinite when it turns grey on the way).
    fn crafts(&self, lo: u32, hi: u32, bonus: f64) -> f64 {
        expected_crafts(self.recipe.yellow, self.recipe.grey, lo, hi, bonus)
    }

    /// What the stretch from `a` to `b` costs on this recipe, as the first
    /// pass prices it (crafts counted from the first skill it can be used
    /// at), and the crafts it takes: with the time of the crafts counted,
    /// and in gold alone. `None` when it cannot take the whole stretch
    /// (learned later, or grey before its end).
    fn stretch(&self, a: u32, b: u32, bonus: f64) -> Option<(f64, f64, f64)> {
        if self.avail > a || self.recipe.grey < b {
            return None;
        }
        let before = self.crafts(self.avail, a, bonus);
        let crafts = self.crafts(a, b, bonus);
        if !before.is_finite() || !crafts.is_finite() {
            return None;
        }
        let with_time = self.net(before + crafts) - self.net(before);
        Some((with_time, with_time - self.effort * crafts, crafts))
    }
}

struct Pricer<'a> {
    book: &'a PriceBook,
    params: &'a LevelingParams,
    /// Recipes of the profession by the item they make.
    makers: HashMap<ItemId, Vec<&'a SkillRecipe>>,
    /// First skill at which each recipe can be used (missing: never).
    avail: HashMap<u32, u32>,
    /// [`LevelingInput::own_supply`].
    own_supply: &'a HashMap<ItemId, u64>,
}

impl<'a> Pricer<'a> {
    fn usable(&self, r: &SkillRecipe) -> bool {
        r.cooldown_secs.unwrap_or(0) <= self.params.max_cooldown_secs && !r.reagents.is_empty()
    }

    /// What `n` units cost, whether a merchant sells them, and how many of
    /// them the house does not list right now (those are counted at the
    /// dearest price listed: they will not cost less). `None` when the item
    /// has no price at all. An essence costs the gold of the other one of
    /// its tier when buying that and converting it costs less
    /// ([`Pricer::convert`]).
    fn buy_total(&self, item: ItemId, n: u64) -> Option<(Copper, bool, u64)> {
        let direct = self.direct_total(item, n);
        match self.convert(item, n, direct) {
            Some(c) => Some((c.cost, false, 0)),
            None => direct,
        }
    }

    /// Buying `n` units of an essence by way of the other one of its tier
    /// ([`crate::disenchant::essence_buy_here`]: only units on sale), when
    /// that counts for less than buying them as they are (`direct`, its
    /// [`Pricer::direct_total`]; the house not listing them all, whenever
    /// the other one is there). A lesser left over by a split counts at its
    /// value in the choice; the path pays its gold.
    fn convert(&self, item: ItemId, n: u64, direct: Option<(Copper, bool, u64)>) -> Option<crate::disenchant::EssenceBuy> {
        if n == 0 {
            return None;
        }
        let own = direct.filter(|d| d.2 == 0).map(|d| d.0);
        crate::disenchant::essence_buy_here(self.book, item, n, own)
    }

    /// [`Pricer::buy_total`] of the item as it is.
    fn direct_total(&self, item: ItemId, n: u64) -> Option<(Copper, bool, u64)> {
        if n == 0 {
            return Some((0, false, 0));
        }
        if let Some(a) = self.book.acquire(item, n) {
            return Some((a.total, a.source == PriceSource::Vendor, 0));
        }
        // The units missing: at the dearest price seen, or at the usual
        // price when that is more (they will not cost less), never over the
        // most to pay ([`PriceBook::most_to_pay`]).
        let q = self.book.quote(item)?;
        let (payable, dearest) = self.book.payable(q);
        let (most, usual) = (self.book.most_to_pay(item).unwrap_or(Copper::MAX), self.book.usual(item).unwrap_or(0));
        let value = Some(q.min_buyout.max(q.market_value)).filter(|p| *p <= most).unwrap_or(0);
        let last = dearest.max(value).max(usual);
        if last <= 0 {
            return None;
        }
        let listed = payable.min(n);
        let known = if listed == 0 { 0 } else { self.book.acquire(item, listed).map(|a| a.total).unwrap_or(last * listed as Copper) };
        Some((known + last * (n - listed) as Copper, false, n - listed))
    }

    /// Price of one unit when buying `batch`.
    fn buy_unit(&self, item: ItemId, batch: u64) -> Option<f64> {
        let batch = batch.max(1);
        self.buy_total(item, batch).map(|(total, _, _)| total as f64 / batch as f64)
    }

    /// The recipe to make `item` with at skill `at`, when making it costs
    /// less than buying it (or it cannot be bought), and the cost per unit.
    fn make_unit(&self, item: ItemId, at: u32, batch: u64, depth: u8, user: u32) -> Option<(f64, &'a SkillRecipe)> {
        if depth == 0 {
            return None;
        }
        let mut best: Option<(f64, &'a SkillRecipe)> = None;
        for q in self.makers.get(&item).into_iter().flatten().copied() {
            if q.spell_id == user || !self.usable(q) || self.avail.get(&q.spell_id).map_or(true, |a| *a > at) {
                continue;
            }
            let per = q.expected_yield();
            let crafts = (batch as f64 / per).ceil().max(1.0);
            let mut total = 0.0;
            let mut ok = true;
            for g in &q.reagents {
                match self.unit(g.item_id, at, (crafts as u64).saturating_mul(g.quantity as u64), depth - 1, q.spell_id) {
                    Some((u, _)) => total += u * g.quantity as f64,
                    None => {
                        ok = false;
                        break;
                    }
                }
            }
            if ok {
                let unit = total / per;
                if best.as_ref().map_or(true, |b| unit < b.0) {
                    best = Some((unit, q));
                }
            }
        }
        best
    }

    /// The cheapest way to have one unit of `item` at skill `at`: its cost,
    /// and the recipe when that way is making it.
    fn unit(&self, item: ItemId, at: u32, batch: u64, depth: u8, user: u32) -> Option<(f64, Option<&'a SkillRecipe>)> {
        let buy = self.buy_unit(item, batch);
        let make = self.make_unit(item, at, batch, depth, user);
        match (buy, make) {
            (Some(b), Some((m, q))) if m < b => Some((m, Some(q))),
            (Some(b), _) => Some((b, None)),
            (None, Some((m, q))) => Some((m, Some(q))),
            (None, None) => None,
        }
    }

    /// What one unit of a product brings at a merchant and at the auction
    /// house (net of the cut and of the deposits expected to be lost on
    /// listings that expire), and how many units the house takes, less
    /// those the character has to sell already.
    fn outlets(&self, item: ItemId) -> (Copper, Copper, u64) {
        if item == 0 {
            return (0, 0, 0);
        }
        let info = self.book.item(item);
        let vendor = info.and_then(|i| i.vendor_sell).unwrap_or(0).max(0);
        let tradeable = info.and_then(|i| i.binding).map_or(true, |b| b.tradeable());
        let sold = self.book.sold_per_day(item).unwrap_or(0.0);
        // A craft's product: the craft rule's price, net of the cut and
        // of the deposits expected to be lost.
        let net = self.book.net_craft_value(item, 1).unwrap_or(0);
        if !tradeable || sold < self.params.min_sold_per_day || net <= vendor {
            return (vendor, 0, 0);
        }
        let cap = (sold * self.params.share * self.params.sale_days).floor().max(1.0) as u64;
        let cap = cap.saturating_sub(self.own_supply.get(&item).copied().unwrap_or(0));
        if cap == 0 {
            return (vendor, 0, 0);
        }
        (vendor, net, cap)
    }
}

/// Depth of reagents made on the way (a bolt from cloth; not a bolt from
/// cloth from something else again).
const MAKE_DEPTH: u8 = 2;

/// The cheapest path for `input` at the prices of `book`.
pub fn plan(book: &PriceBook, input: &LevelingInput, params: &LevelingParams) -> LevelingPlan {
    let target = params.target.min(MAX_SKILL);
    let from = input.skill.max(1).min(target);
    let mut out = LevelingPlan {
        profession: input.profession.to_string(),
        from,
        to: from,
        target,
        steps: Vec::new(),
        shopping: Vec::new(),
        held: Vec::new(),
        cost_materials: 0,
        cost_recipes: 0,
        recovered: 0,
        cost_spare: 0,
        crafts: 0,
        stop: None,
        estimated: 0,
        trainer_lead: params.trainer_lead,
        doubtful: Vec::new(),
        unlisted: Vec::new(),
    };

    // ------------------------------------------------------------- ranks
    let mut ranks: Vec<&Rank> = input.ranks.iter().collect();
    ranks.sort_by_key(|r| r.cap);
    let mut reach = if ranks.is_empty() { target } else { input.cap };
    let mut to_learn: Vec<(&Rank, u32)> = Vec::new(); // the rank and the cap before it
    for rank in ranks.iter().filter(|r| r.cap > input.cap) {
        if reach >= target {
            break;
        }
        if input.level < rank.level {
            out.stop = Some(Stop::Level { rank: rank.key.clone(), needs: rank.level, have: input.level, cap: reach });
            break;
        }
        to_learn.push((rank, reach));
        reach = rank.cap;
    }
    let goal = target.min(reach.max(from));

    // ----------------------------------------------------------- recipes
    let recipes: Vec<&SkillRecipe> = input.recipes.iter().filter(|r| r.profession == input.profession && r.grey > 0).collect();
    let mut sources: HashMap<u32, (u32, RecipeSource, f64)> = HashMap::new();
    // How many recipes make each item: a trainer's line is matched to a
    // recipe by its item only when one recipe alone makes it.
    let mut makes: HashMap<ItemId, u32> = HashMap::new();
    for r in recipes.iter().filter(|r| r.product_id > 0) {
        *makes.entry(r.product_id).or_default() += 1;
    }
    // Recipes that would give points and the path cannot use: why, and
    // the first skill they would be used at.
    let mut unusable: Vec<(&SkillRecipe, Unusable, u32)> = Vec::new();
    for r in &recipes {
        let entry = if r.is_known_by(input.known, input.known_recipes) {
            Some((0, RecipeSource::Known, 0.0))
        } else if let Some(fact) = input.trainer.get(&r.spell_id) {
            Some((fact.skill, RecipeSource::Trainer { skill: fact.skill, estimated: false, cost: fact.cost }, fact.cost.unwrap_or(0) as f64))
        } else if r.taught_by.is_empty() {
            let (skill, _) = learn_at(r.yellow, None, None);
            if input.untaught.contains(&r.spell_id) {
                // Nothing anyone can learn, and nothing to say of it.
                None
            } else if makes.get(&r.product_id) == Some(&1) && input.trainer_reach.is_some_and(|reach| skill <= reach) {
                // The trainers' windows read in game list what is taught at
                // this skill, each line with its item, and this recipe's
                // item is not there: no trainer teaches it, whatever the
                // guess.
                if r.grey > from {
                    out.unlisted.push(r.spell_id);
                    unusable.push((r, Unusable::NotTaught, skill));
                }
                None
            } else {
                Some((skill, RecipeSource::Trainer { skill, estimated: true, cost: None }, 0.0))
            }
        } else {
            // The cheapest of the items that teach it and can be bought: at
            // the house, from a merchant of the game's data, or from one the
            // addon saw selling it (a few at a time, often for less).
            let found = r
                .taught_by
                .iter()
                .filter_map(|item| {
                    let house = book.acquire(*item, 1).map(|a| (a.total, a.source == PriceSource::Vendor));
                    let merchant = input.merchants.get(item).copied().filter(|p| *p > 0).map(|p| (p, true));
                    match (house, merchant) {
                        (Some(h), Some(m)) => Some(if m.0 <= h.0 { m } else { h }),
                        (h, m) => h.or(m),
                    }
                    .map(|(price, vendor)| (*item, price, vendor))
                })
                .min_by_key(|(_, price, _)| *price)
                .map(|(item_id, price, vendor)| (learn_at(r.yellow, r.learn, None).0, RecipeSource::Item { item_id, price, vendor }, price as f64));
            if found.is_none() && r.grey > from {
                unusable.push((r, Unusable::NoSource, learn_at(r.yellow, r.learn, None).0));
            }
            found
        };
        if let Some(e) = entry {
            sources.insert(r.spell_id, e);
        }
    }
    let mut makers: HashMap<ItemId, Vec<&SkillRecipe>> = HashMap::new();
    for r in recipes.iter().filter(|r| r.product_id > 0) {
        makers.entry(r.product_id).or_default().push(r);
    }
    let pricer = Pricer { book, params, makers, avail: sources.iter().map(|(id, s)| (*id, s.0)).collect(), own_supply: input.own_supply };

    let span = (goal - from) as usize;
    let mut options: Vec<Candidate> = Vec::new();
    for r in &recipes {
        let Some((avail, source, fixed)) = sources.get(&r.spell_id).cloned() else { continue };
        if avail >= goal || r.grey <= from.max(avail) {
            continue;
        }
        let at = avail.max(from);
        if !pricer.usable(r) {
            if !r.reagents.is_empty() {
                unusable.push((r, Unusable::Cooldown, at));
            }
            continue;
        }
        let mut curve = Vec::with_capacity(GRID.len());
        let mut unpriced = None;
        for n in GRID {
            let mut cost = Some(0.0);
            for g in &r.reagents {
                let units = n * g.quantity as u64;
                let unit = pricer.unit(g.item_id, at, units, MAKE_DEPTH, r.spell_id);
                if unit.is_none() && unpriced.is_none() {
                    unpriced = Some(g.item_id);
                }
                cost = cost.zip(unit).map(|(c, (unit, _))| c + unit * units as f64);
            }
            match cost {
                Some(c) => curve.push(c),
                None => break,
            }
        }
        if curve.len() < GRID.len() {
            // A material has no price.
            unusable.push((r, Unusable::NoPrice { item_id: unpriced.unwrap_or(0) }, at));
            continue;
        }
        let (vendor, auction, cap) = pricer.outlets(r.product_id);
        let brings = auction as f64 * r.expected_yield();
        if matches!(source, RecipeSource::Trainer { estimated: true, .. }) && curve[0] > 0.0 && brings > DOUBTFUL_MARGIN * curve[0] && brings - curve[0] >= DOUBTFUL_PROFIT {
            out.doubtful.push(r.spell_id);
            unusable.push((r, Unusable::Doubtful, at));
            continue;
        }
        options.push(Candidate { recipe: r, avail: at, source, fixed, curve, vendor: vendor as f64, auction: auction as f64, cap: cap as f64, per: r.expected_yield(), effort: params.craft_effort.max(0.01) });
    }

    // -------------------------------------------- first pass: the stretches
    // best[i]: least cost to stand at the i-th skill of the path. A stretch
    // on a recipe from a to b costs the recipe (when it has to be bought)
    // plus net(crafts up to b) − net(crafts up to a), crafts counted from
    // the first skill the recipe can be used at: so the best start for each
    // recipe is a running minimum, and the whole pass is one sweep.
    let mut best = vec![f64::INFINITY; span + 1];
    let mut via: Vec<Option<(usize, usize)>> = vec![None; span + 1]; // (candidate, index it starts at)
    best[0] = 0.0;
    struct Run {
        /// Least of `best[start] − net(crafts up to start)` so far.
        start: f64,
        start_at: usize,
        /// Crafts expected from the recipe's first usable skill to here.
        crafts: f64,
    }
    let mut runs: Vec<Run> = options.iter().map(|_| Run { start: f64::INFINITY, start_at: 0, crafts: 0.0 }).collect();
    for i in 0..span {
        let s = from + i as u32;
        for (k, o) in options.iter().enumerate() {
            if o.avail > s || o.recipe.grey <= s {
                continue;
            }
            let run = &mut runs[k];
            let so_far = o.net(run.crafts);
            if best[i].is_finite() && best[i] - so_far < run.start {
                run.start = best[i] - so_far;
                run.start_at = i;
            }
            run.crafts += 1.0 / chance(o.recipe.yellow, o.recipe.grey, s, params.chance_bonus);
            let total = run.start + o.net(run.crafts) + o.fixed + params.step_effort;
            if total < best[i + 1] {
                best[i + 1] = total;
                via[i + 1] = Some((k, run.start_at));
            }
        }
    }
    let mut end = span;
    while end > 0 && !best[end].is_finite() {
        end -= 1;
    }
    if end < span {
        // Stuck before the rank's cap: that comes first.
        out.stop = Some(Stop::NoRecipe { skill: from + end as u32 });
    }
    let mut stretches: Vec<(usize, u32, u32)> = Vec::new(); // (candidate, from, to)
    let mut i = end;
    while i > 0 {
        let Some((k, start)) = via[i] else { break };
        // Two stretches in a row on one recipe are one.
        match stretches.last_mut() {
            Some(last) if last.0 == k && last.1 == from + i as u32 => last.1 = from + start as u32,
            _ => stretches.push((k, from + start as u32, from + i as u32)),
        }
        i = start;
    }
    stretches.reverse();
    out.to = from + end as u32;

    // ------------------------------------- second pass: real quantities
    let mut have: HashMap<ItemId, u64> = input.stock.clone();
    let mut bought: BTreeMap<ItemId, (u64, u64, Copper, bool)> = BTreeMap::new(); // quantity, short, total, vendor
    let mut made_by: HashMap<ItemId, Vec<usize>> = HashMap::new(); // product → the craft steps that made it
    let mut learned: HashSet<u32> = HashSet::new();
    let on_path: HashSet<u32> = stretches.iter().map(|(k, _, _)| options[*k].recipe.spell_id).collect();
    for (k, a, b) in stretches {
        let o = &options[k];
        // A stretch that crosses the cap of a rank is cut there.
        let mut cuts = vec![a];
        cuts.extend(to_learn.iter().map(|(_, before)| *before).filter(|before| *before > a && *before < b));
        cuts.push(b);
        for w in cuts.windows(2) {
            let (a, b) = (w[0], w[1]);
            if a >= b {
                continue;
            }
            let expected = expected_crafts(o.recipe.yellow, o.recipe.grey, a, b, params.chance_bonus);
            let crafts = (expected - 1e-9).ceil().max(1.0) as u64;
            let mut step = CraftStep {
                spell_id: o.recipe.spell_id,
                name: o.recipe.name.clone(),
                from: a,
                to: b,
                yellow: o.recipe.yellow,
                grey: o.recipe.grey,
                expected_crafts: expected,
                crafts,
                enough: chance_of_reaching(o.recipe.yellow, o.recipe.grey, a, b, params.chance_bonus, crafts),
                crafts_95: crafts_for(o.recipe.yellow, o.recipe.grey, a, b, params.chance_bonus, 0.95).unwrap_or(crafts),
                crafts_99: crafts_for(o.recipe.yellow, o.recipe.grey, a, b, params.chance_bonus, 0.99).unwrap_or(crafts),
                source: o.source.clone(),
                recipe_cost: 0,
                reagents: Vec::new(),
                cost: 0,
                product_id: o.recipe.product_id,
                made: 0,
                kept: 0,
                to_auction: 0,
                to_vendor: 0,
                recovered: 0,
                spare_cost: 0,
                alternatives: Vec::new(),
                excluded: Vec::new(),
            };
            let first = learned.insert(o.recipe.spell_id);
            if first {
                step.recipe_cost = o.fixed.round() as Copper;
                if matches!(o.source, RecipeSource::Trainer { estimated: true, .. }) {
                    out.estimated += 1;
                }
            } else if !matches!(o.source, RecipeSource::Known) {
                step.source = RecipeSource::Known;
            }
            step.alternatives = alternatives(&options, k, (a, b), &on_path, first, params.chance_bonus, crafts);
            step.excluded = excluded_in(&unusable, a, b);
            for g in &o.recipe.reagents {
                obtain(&pricer, &mut have, &mut bought, &mut made_by, &mut out.steps, &mut step, g.item_id, crafts * g.quantity as u64, g.quantity, None, a, MAKE_DEPTH, o.recipe.spell_id);
            }
            step.cost = step.reagents.iter().map(|r| r.cost).sum();
            if o.recipe.product_id > 0 {
                step.made = (crafts as f64 * o.recipe.expected_yield()).floor() as u64;
                *have.entry(o.recipe.product_id).or_default() += step.made;
                made_by.entry(o.recipe.product_id).or_default().push(out.steps.len());
            }
            out.steps.push(Step::Craft(step));
        }
    }
    // The ranks the path goes through, each before the first craft that
    // needs it.
    let ranks_needed: Vec<RankStep> = to_learn.iter().filter(|(_, before)| out.to > *before).map(|(rank, before)| RankStep { rank: (*rank).clone(), at: (*before).max(from) }).collect();
    order_ranks(&mut out.steps, ranks_needed);

    // What the steps made and no later step used is sold.
    let mut left: HashMap<ItemId, u64> = HashMap::new();
    for s in &out.steps {
        if let Step::Craft(c) = s {
            if c.product_id > 0 {
                *left.entry(c.product_id).or_default() += c.made - c.kept;
            }
        }
    }
    let mut taken: HashMap<ItemId, u64> = HashMap::new();
    for s in out.steps.iter_mut() {
        let Step::Craft(c) = s else { continue };
        if c.product_id == 0 {
            continue;
        }
        let free = c.made - c.kept;
        let (vendor, auction, cap) = pricer.outlets(c.product_id);
        let used = taken.entry(c.product_id).or_default();
        c.to_auction = free.min(cap.saturating_sub(*used));
        *used += c.to_auction;
        c.to_vendor = if vendor > 0 { free - c.to_auction } else { 0 };
        c.recovered = c.to_auction as Copper * auction + c.to_vendor as Copper * vendor;
    }

    // The essences held that give the other one of their tier: before what
    // the path buys, then before the crafts over the average.
    let over = |c: &CraftStep| {
        let extra = c.crafts_95.saturating_sub(c.crafts);
        recipes.iter().find(|r| r.spell_id == c.spell_id).filter(|_| extra > 0).map(|r| (extra, *r))
    };
    let mut wanted: HashMap<ItemId, u64> = HashMap::new();
    for s in &out.steps {
        let Step::Craft(c) = s else { continue };
        let Some((extra, r)) = over(c) else { continue };
        for g in r.reagents.iter().filter(|g| crate::disenchant::essence_pair(g.item_id).is_some()) {
            *wanted.entry(g.item_id).or_default() += extra * g.quantity as u64;
        }
    }
    out.held = from_held(&pricer, input.stock, &wanted, &mut out.steps, &mut bought);
    let mut given: HashMap<ItemId, u64> = HashMap::new();
    for h in &out.held {
        let path: u64 = crafts_of(&out.steps).flat_map(|c| &c.reagents).filter(|r| r.item_id == h.item_id).map(|r| r.converted).sum();
        given.insert(h.item_id, h.covers - path);
    }

    // The crafts over the average that make each stretch enough 19 times
    // in 20: their materials, bought after everything the path buys.
    let mut spare: HashMap<ItemId, u64> = HashMap::new();
    for s in out.steps.iter_mut() {
        let Step::Craft(c) = s else { continue };
        let Some((extra, r)) = over(c) else { continue };
        let mut cost = 0.0;
        for g in &r.reagents {
            let held = given.entry(g.item_id).or_default();
            let here = (extra * g.quantity as u64).min(*held);
            *held -= here;
            let units = extra * g.quantity as u64 - here;
            if units == 0 {
                continue;
            }
            match pricer.unit(g.item_id, c.from, units, MAKE_DEPTH, r.spell_id) {
                Some((unit, Some(_))) => cost += unit * units as f64,
                Some((unit, None)) => {
                    let base = bought.get(&g.item_id).map_or(0, |e| e.0) + spare.get(&g.item_id).copied().unwrap_or(0);
                    // (More units never cost less: where the total for more
                    // is the lower one, the two were bought different ways,
                    // an essence converted for the first and estimated past
                    // the listings for the second, and the unit price says it.)
                    cost += match (pricer.buy_total(g.item_id, base), pricer.buy_total(g.item_id, base + units)) {
                        (Some(lo), Some(hi)) if hi.0 >= lo.0 => (hi.0 - lo.0) as f64,
                        _ => unit * units as f64,
                    };
                    *spare.entry(g.item_id).or_default() += units;
                }
                None => {}
            }
        }
        c.spare_cost = cost.round() as Copper;
    }

    for s in &out.steps {
        if let Step::Craft(c) = s {
            out.cost_materials += c.cost;
            out.cost_recipes += c.recipe_cost;
            out.recovered += c.recovered;
            out.cost_spare += c.spare_cost;
            out.crafts += c.crafts;
        }
    }
    out.shopping = bought
        .into_iter()
        .filter(|(_, v)| v.0 > 0)
        .map(|(item_id, (quantity, short, total, vendor))| match pricer.convert(item_id, quantity, pricer.direct_total(item_id, quantity)) {
            Some(c) => ShoppingItem { item_id, quantity, short: 0, total: c.cost, vendor: false, convert: Some(c) },
            None => ShoppingItem { item_id, quantity, short, total, vendor, convert: None },
        })
        .collect();
    out
}

/// The best other recipes for the stretch `(a, b)` that `options[k]`
/// takes: those that can take all of it, by what they would cost more as
/// the first pass counts it (the time of the crafts included), at most
/// three. The recipe's price counts unless it is known or learned anyway
/// for another stretch of the path.
fn alternatives(options: &[Candidate], k: usize, (a, b): (u32, u32), on_path: &HashSet<u32>, first: bool, bonus: f64, crafts: u64) -> Vec<Alternative> {
    let chosen = &options[k];
    let Some((own_time, own_gold, _)) = chosen.stretch(a, b, bonus) else { return Vec::new() };
    let own_fixed = if first { chosen.fixed } else { 0.0 };
    let mut found: Vec<(f64, Alternative)> = options
        .iter()
        .filter(|o| o.recipe.spell_id != chosen.recipe.spell_id)
        .filter_map(|o| {
            let (time, gold, n) = o.stretch(a, b, bonus)?;
            let fixed = if on_path.contains(&o.recipe.spell_id) { 0.0 } else { o.fixed };
            let n = (n - 1e-9).ceil().max(1.0) as u64;
            let alt = Alternative {
                spell_id: o.recipe.spell_id,
                name: o.recipe.name.clone(),
                extra: ((gold + fixed) - (own_gold + own_fixed)).round() as Copper,
                crafts: n,
                extra_crafts: n as i64 - crafts as i64,
                recipe_cost: fixed.round() as Copper,
            };
            Some(((time + fixed) - (own_time + own_fixed), alt))
        })
        .collect();
    found.sort_by(|x, y| x.0.total_cmp(&y.0).then_with(|| x.1.name.cmp(&y.1.name)));
    found.into_iter().take(3).map(|(_, alt)| alt).collect()
}

/// The recipes the path could not use that give points between `a` and
/// `b`, those that would cover most of it first, at most five.
fn excluded_in(unusable: &[(&SkillRecipe, Unusable, u32)], a: u32, b: u32) -> Vec<Excluded> {
    let mut found: Vec<(u32, Excluded)> = unusable
        .iter()
        .filter(|(r, _, start)| *start < b && r.grey > a)
        .map(|(r, why, start)| (r.grey.min(b) - (*start).max(a).min(r.grey.min(b)), Excluded { spell_id: r.spell_id, name: r.name.clone(), why: why.clone() }))
        .collect();
    found.sort_by(|x, y| y.0.cmp(&x.0).then_with(|| x.1.name.cmp(&y.1.name)));
    let mut seen = HashSet::new();
    found.into_iter().map(|(_, e)| e).filter(|e| seen.insert(e.spell_id)).take(5).collect()
}

/// Puts each rank right before the first craft step that starts at or
/// after the skill it is needed at (at the end when none does).
fn order_ranks(steps: &mut Vec<Step>, mut ranks: Vec<RankStep>) {
    ranks.sort_by_key(|r| r.at);
    let mut ranks = ranks.into_iter().peekable();
    for c in std::mem::take(steps) {
        if let Step::Craft(ref step) = c {
            while let Some(r) = ranks.next_if(|r| r.at <= step.from) {
                steps.push(Step::Rank(r));
            }
        }
        steps.push(c);
    }
    steps.extend(ranks.map(Step::Rank));
}

/// Gets `quantity` of `item` for `step`: from what is there, then by making
/// it when that is the cheaper way, then by buying it up the order book.
#[allow(clippy::too_many_arguments)]
fn obtain(
    pricer: &Pricer,
    have: &mut HashMap<ItemId, u64>,
    bought: &mut BTreeMap<ItemId, (u64, u64, Copper, bool)>,
    made_by: &mut HashMap<ItemId, Vec<usize>>,
    steps: &mut [Step],
    step: &mut CraftStep,
    item: ItemId,
    quantity: u64,
    per_craft: u32,
    via: Option<ItemId>,
    at: u32,
    depth: u8,
    user: u32,
) {
    let mut line = StepReagent { item_id: item, per_craft, quantity, have: 0, converted: 0, buy: 0, short: 0, cost: 0, source: ReagentSource::Auction, made_with: None, via };
    // What is there: the character's stock, or what an earlier step made.
    let there = have.get(&item).copied().unwrap_or(0).min(quantity);
    if there > 0 {
        *have.get_mut(&item).expect("counted") -= there;
        line.have = there;
        let mut owed = there;
        for index in made_by.get(&item).into_iter().flatten() {
            if let Step::Craft(c) = &mut steps[*index] {
                let free = (c.made - c.kept).min(owed);
                c.kept += free;
                owed -= free;
            }
        }
    }
    let need = quantity - there;
    if need == 0 {
        step.reagents.push(line);
        return;
    }
    let buy = pricer.buy_unit(item, need);
    let make = pricer.make_unit(item, at, need, depth, user);
    if let Some((_, q)) = make.filter(|(m, _)| buy.map_or(true, |b| *m < b)) {
        // Made on the way: the line carries no cost of its own, its
        // materials, listed after it, do.
        line.source = ReagentSource::Craft;
        line.made_with = Some(q.spell_id);
        step.reagents.push(line);
        let crafts = (need as f64 / q.expected_yield()).ceil().max(1.0) as u64;
        for g in &q.reagents {
            obtain(pricer, have, bought, made_by, steps, step, g.item_id, crafts * g.quantity as u64, 0, Some(item), at, depth - 1, q.spell_id);
        }
        let made = (crafts as f64 * q.expected_yield()).floor() as u64;
        if made > need {
            *have.entry(item).or_default() += made - need;
        }
        return;
    }
    buy_line(pricer, bought.entry(item).or_insert((0, 0, 0, false)), &mut line, need);
    step.reagents.push(line);
}

/// `need` units of a line bought: the units after those the path already
/// took of the item (`entry`: quantity, short, total, vendor).
fn buy_line(pricer: &Pricer, entry: &mut (u64, u64, Copper, bool), line: &mut StepReagent, need: u64) {
    let item = line.item_id;
    if need == 0 {
        (line.buy, line.short, line.cost) = (0, 0, 0);
        return;
    }
    let before = pricer.buy_total(item, entry.0).unwrap_or((0, false, 0));
    let after = pricer.buy_total(item, entry.0 + need).unwrap_or((before.0, false, before.2 + need));
    // (An essence's gold moves by whole units of the other one of its
    // tier: never less for more units. Bought the other way before and
    // as it is now, the units the house does not list are counted on the
    // whole quantity: never more of them than this line buys.)
    let (cost, short, vendor) = ((after.0 - before.0).max(0), after.2.saturating_sub(before.2).min(need), after.1);
    entry.0 += need;
    entry.1 += short;
    entry.2 += cost;
    entry.3 = vendor;
    line.buy = need;
    line.short = short;
    line.cost = cost;
    line.source = if vendor { ReagentSource::Vendor } else { ReagentSource::Auction };
}

fn crafts_of(steps: &[Step]) -> impl Iterator<Item = &CraftStep> {
    steps.iter().filter_map(|s| match s {
        Step::Craft(c) => Some(c),
        _ => None,
    })
}

/// The essences the path buys that the other one of their tier, held,
/// gives converted ([`crate::disenchant::essence_held_here`]): the units
/// the path uses as they are stay whole. They come off the first lines
/// that buy, and what is left is bought from the cheapest again. `over`:
/// the units the crafts over the average take, which count in the need.
/// The addon's Planner.lua `fromHeld`.
fn from_held(pricer: &Pricer, stock: &HashMap<ItemId, u64>, over: &HashMap<ItemId, u64>, steps: &mut [Step], bought: &mut BTreeMap<ItemId, (u64, u64, Copper, bool)>) -> Vec<HeldEssence> {
    let mut used: HashMap<ItemId, u64> = HashMap::new();
    for r in crafts_of(steps).flat_map(|c| &c.reagents) {
        *used.entry(r.item_id).or_default() += r.quantity;
    }
    let mut out = Vec::new();
    for (&item, entry) in bought.iter_mut().filter(|(_, e)| e.0 > 0 && !e.3) {
        let need = entry.0 + over.get(&item).copied().unwrap_or(0);
        let spare = |id: ItemId| stock.get(&id).copied().unwrap_or(0).saturating_sub(used.get(&id).copied().unwrap_or(0));
        let buys = || pricer.convert(item, need, pricer.direct_total(item, need)).is_some();
        let Some((h, from)) = crate::disenchant::essence_held_here(pricer.book, item, need, spare, buys) else { continue };
        out.push(HeldEssence { item_id: item, from, units: h.units, made: h.made, covers: h.covers });
        let mut left = h.covers.min(entry.0);
        *entry = (0, 0, 0, false);
        for s in steps.iter_mut() {
            let Step::Craft(c) = s else { continue };
            for r in c.reagents.iter_mut().filter(|r| r.item_id == item && r.buy > 0) {
                r.converted = r.buy.min(left);
                left -= r.converted;
                buy_line(pricer, entry, r, r.buy - r.converted);
            }
            c.cost = c.reagents.iter().map(|r| r.cost).sum();
        }
    }
    out
}

/// The lead a profession's recipe items have: how many points before
/// turning yellow they can be learned, at the low quartile (a quarter of
/// them have less). Used for trainers' recipes, whose skill the game's
/// files do not give. `None` with fewer than eight recipes to judge from.
pub fn trainer_lead(recipes: &[SkillRecipe], profession: &str) -> Option<u32> {
    let mut leads: Vec<u32> = recipes
        .iter()
        .filter(|r| r.profession == profession && !r.taught_by.is_empty())
        .filter_map(|r| r.learn.filter(|l| *l < MAX_SKILL).map(|l| r.yellow.saturating_sub(l)))
        .collect();
    if leads.len() < 8 {
        return None;
    }
    leads.sort_unstable();
    Some(leads[(leads.len() - 1) / 4])
}

/// The same lead at the middle of them: what is usual for the profession
/// (half of its recipe items have more). Said beside the cautious one, so
/// the player asks the trainer from the earlier skill.
pub fn trainer_usual_lead(recipes: &[SkillRecipe], profession: &str) -> Option<u32> {
    let mut leads: Vec<u32> = recipes
        .iter()
        .filter(|r| r.profession == profession && !r.taught_by.is_empty())
        .filter_map(|r| r.learn.filter(|l| *l < MAX_SKILL).map(|l| r.yellow.saturating_sub(l)))
        .collect();
    if leads.len() < 8 {
        return None;
    }
    leads.sort_unstable();
    Some(leads[(leads.len() - 1) / 2])
}

// --------------------------------------------------------- the capital rule

/// The share of the gold kept back when none is given: the planner's
/// default reserve (Sets.lua `S.RESERVE`).
pub const RESERVE: f64 = 0.25;

/// The reserve kept on `base`, the gold the plan was made with: `share` of
/// it, rounded half up. A share outside `0 ≤ share < 1` is the default
/// ([`RESERVE`]). Sets.lua `S.Reserve` follows the same rule.
pub fn reserve_of(base: Copper, share: f64) -> Copper {
    let share = if share.is_finite() && (0.0..1.0).contains(&share) { share } else { RESERVE };
    ((base.max(0) as f64) * share + 0.5).floor() as Copper
}

/// What a purchase on the path asks of the gold, as the capital rule sees
/// it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct CapitalInput {
    /// What the purchase costs (one craft's missing materials, a tool, a
    /// stretch of the path).
    pub need: Copper,
    /// The gold of the character now.
    pub money: Copper,
    /// The gold the plan was made with (`None`: the gold of now). The
    /// reserve is a share of it and stays put as purchases spend the gold.
    pub base: Option<Copper>,
    /// What the plan's own purchases take first.
    pub spent: Copper,
    /// Something the character holds can be sold first.
    pub sell: bool,
    /// A tool, had once: the player may decide to go under the reserve.
    pub tool: bool,
}

/// What the gold says.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum CapitalVerdict {
    /// The gold less the reserve pays it.
    Ok,
    /// A tool the gold pays only by going under the reserve.
    BelowReserve,
    /// Short: sell something first.
    SellFirst,
    /// Short, and nothing to sell.
    Short,
}

impl CapitalVerdict {
    pub fn as_str(self) -> &'static str {
        match self {
            CapitalVerdict::Ok => "ok",
            CapitalVerdict::BelowReserve => "below_reserve",
            CapitalVerdict::SellFirst => "sell_first",
            CapitalVerdict::Short => "short",
        }
    }
}

/// The capital rule while levelling: what can be spent is the gold less
/// the reserve (a share of the gold the plan was made with) less what the
/// plan's purchases take; a purchase it does not pay is short by
/// `missing`, and asks the gold to reach `to_have` for a plan made then to
/// pay it with its reserve kept. Leveling.lua `L.CapitalRule` follows the
/// same rule; the shared cases are fixtures/parity.lua's `capital`.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Capital {
    pub need: Copper,
    pub money: Copper,
    pub reserve: Copper,
    pub spendable: Copper,
    /// The gold less the reserve does not pay it.
    pub short: bool,
    /// It pays it only by going under the reserve.
    pub below: bool,
    /// What the gold that can be spent lacks (0 when it pays).
    pub missing: Copper,
    /// The least gold with which a plan made then pays it, its reserve
    /// kept and its purchases made.
    pub to_have: Copper,
    pub verdict: CapitalVerdict,
}

/// The capital rule ([`Capital`]) for a purchase at `share` of reserve;
/// `None` when nothing is to buy.
pub fn capital(input: &CapitalInput, share: f64) -> Option<Capital> {
    if input.need <= 0 {
        return None;
    }
    let money = input.money.max(0);
    let spent = input.spent.max(0);
    let reserve = reserve_of(input.base.filter(|b| *b > 0).unwrap_or(money), share);
    let spendable = ((money - reserve).max(0) - spent).max(0);
    let short = input.need > spendable;
    let below = short && input.need <= money;
    // The least gold G with G − reserve(G) − spent ≥ need: from the share
    // straight, then a copper at a time for the rounding.
    let kept = if share.is_finite() && (0.0..1.0).contains(&share) { share } else { RESERVE };
    let pays = |g: Copper| g - reserve_of(g, share) - spent >= input.need;
    let mut to_have = (((input.need + spent) as f64) / (1.0 - kept)).ceil() as Copper;
    for _ in 0..4 {
        if pays(to_have) {
            break;
        }
        to_have += 1;
    }
    for _ in 0..4 {
        if to_have > 0 && pays(to_have - 1) {
            to_have -= 1;
        } else {
            break;
        }
    }
    let verdict = if !short {
        CapitalVerdict::Ok
    } else if input.tool && below {
        CapitalVerdict::BelowReserve
    } else if input.sell {
        CapitalVerdict::SellFirst
    } else {
        CapitalVerdict::Short
    };
    Some(Capital { need: input.need, money, reserve, spendable, short, below, missing: (input.need - spendable).max(0), to_have, verdict })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::auctions::{MarketSnapshot, PriceLevel, PriceQuote, SourceKind};
    use crate::crafting::fixtures::quote;
    use crate::fees::FeeSchedule;
    use crate::item::{Binding, ItemInfo};
    use crate::market::{House, MarketKey, Region};

    fn recipe(id: u32, name: &str, product: ItemId, reagents: &[(ItemId, u32)], yellow: u32, grey: u32) -> SkillRecipe {
        SkillRecipe {
            spell_id: id,
            recipe_id: None,
            name: name.into(),
            profession: "tailoring".into(),
            product_id: product,
            yield_min: 1,
            yield_max: 1,
            reagents: reagents.iter().map(|(item_id, quantity)| Reagent { item_id: *item_id, quantity: *quantity }).collect(),
            taught_by: Vec::new(),
            learn: None,
            yellow,
            grey,
            cooldown_secs: None,
        }
    }

    fn book(quotes: Vec<PriceQuote>, items: Vec<ItemInfo>) -> PriceBook {
        let s = MarketSnapshot { market: MarketKey::new(Region::Eu, "normal", House::Alliance), source: SourceKind::Demo, taken_at: 1_000, quotes };
        PriceBook::new(&s, &items, FeeSchedule::FACTION)
    }

    fn ranks() -> Vec<Rank> {
        vec![
            Rank { key: "apprentice".into(), cap: 75, from_skill: 1, level: 5 },
            Rank { key: "journeyman".into(), cap: 150, from_skill: 50, level: 10 },
            Rank { key: "expert".into(), cap: 225, from_skill: 125, level: 20 },
            Rank { key: "artisan".into(), cap: 300, from_skill: 200, level: 35 },
        ]
    }

    struct Case {
        recipes: Vec<SkillRecipe>,
        known: HashSet<u32>,
        effort: f64,
        trainer: HashMap<u32, TrainerFact>,
        trainer_reach: Option<u32>,
        untaught: HashSet<u32>,
        stock: HashMap<ItemId, u64>,
        merchants: HashMap<ItemId, Copper>,
        ranks: Vec<Rank>,
        skill: u32,
        cap: u32,
        level: u32,
    }

    impl Case {
        fn new(recipes: Vec<SkillRecipe>) -> Case {
            let known = recipes.iter().map(|r| r.spell_id).collect();
            Case { recipes, known, effort: 0.0, trainer: HashMap::new(), trainer_reach: None, untaught: HashSet::new(), stock: HashMap::new(), merchants: HashMap::new(), ranks: Vec::new(), skill: 1, cap: 300, level: 60 }
        }
        fn run(&self, book: &PriceBook, target: u32) -> LevelingPlan {
            let none = HashSet::new();
            let input = LevelingInput { profession: "tailoring", skill: self.skill, cap: self.cap, level: self.level, recipes: &self.recipes, known: &self.known, known_recipes: &none, ranks: &self.ranks, trainer: &self.trainer, trainer_reach: self.trainer_reach, untaught: &self.untaught, stock: &self.stock, own_supply: &self.stock, merchants: &self.merchants };
            plan(book, &input, &LevelingParams { target, craft_effort: self.effort, step_effort: 0.0, min_sold_per_day: 0.5, ..Default::default() })
        }
    }

    fn crafts(p: &LevelingPlan) -> Vec<&CraftStep> {
        p.steps.iter().filter_map(|s| if let Step::Craft(c) = s { Some(c) } else { None }).collect()
    }

    #[test]
    fn colours_and_chances() {
        // Yellow at 55, grey at 95: orange to 54, yellow to 74, green to 94.
        assert_eq!(colour(55, 95, 54), Colour::Orange);
        assert_eq!(colour(55, 95, 55), Colour::Yellow);
        assert_eq!(colour(55, 95, 75), Colour::Green);
        assert_eq!(colour(55, 95, 95), Colour::Grey);
        assert_eq!(chance(55, 95, 10, 0.0), 1.0);
        assert_eq!(chance(55, 95, 55, 0.0), 1.0);
        assert_eq!(chance(55, 95, 75, 0.0), 0.5);
        assert_eq!(chance(55, 95, 95, 0.0), 0.0);
        assert!((chance(55, 95, 75, 0.2) - 0.6).abs() < 1e-9, "the perk adds a fifth");
        assert_eq!(chance(55, 95, 56, 0.2), 1.0, "and never passes certainty");
        // Ten orange points are ten crafts; the last yellow point before
        // green costs two.
        assert_eq!(expected_crafts(55, 95, 40, 50, 0.0), 10.0);
        assert!((expected_crafts(55, 95, 74, 75, 0.0) - 40.0 / 21.0).abs() < 1e-9);
        assert!(expected_crafts(55, 95, 90, 96, 0.0).is_infinite());
        // A recipe that turns grey where it turns yellow is orange, then grey.
        assert_eq!(colour(175, 175, 174), Colour::Orange);
        assert_eq!(chance(175, 175, 174, 0.0), 1.0);
        assert_eq!(chance(175, 175, 175, 0.0), 0.0);
    }

    #[test]
    fn the_cheaper_point_wins_and_the_recipe_changes_where_it_turns() {
        // Cloth 10c. A: 1 cloth, yellow 30, grey 50. B: 3 cloth, yellow 60,
        // grey 80. A is a third of B's price while orange; in its yellow and
        // green it takes more and more crafts, until B's sure point is
        // cheaper: at the skill where A's chance falls under a third.
        let b = book(vec![quote(1, 10, 10, 100_000, Some(1_000.0))], vec![ItemInfo::named(1, "Cloth")]);
        let case = Case::new(vec![recipe(11, "A", 0, &[(1, 1)], 30, 50), recipe(12, "B", 0, &[(1, 3)], 60, 80)]);
        let p = case.run(&b, 60);
        let c = crafts(&p);
        assert_eq!(c.len(), 2, "{p:#?}");
        assert_eq!((c[0].name.as_str(), c[0].from, c[1].name.as_str(), c[1].to), ("A", 1, "B", 60));
        // chance(A, s) = (50 − s) / 20 < 1/3 from s = 44.
        assert_eq!(c[0].to, 44, "{:?}", (c[0].to, c[1].from));
        assert_eq!(c[1].from, 44);
        assert_eq!(c[1].crafts, 16);
        assert_eq!(p.to, 60);
        assert!(p.stop.is_none());
        assert_eq!(p.cost_materials, c[0].cost + c[1].cost);
        assert_eq!(c[1].cost, 16 * 3 * 10);
        // 29 orange crafts, then 14 points on the slope.
        let expected = 29.0 + expected_crafts(30, 50, 30, 44, 0.0);
        assert!((c[0].expected_crafts - expected).abs() < 1e-9);
        assert_eq!(c[0].crafts, expected.ceil() as u64);
        assert_eq!(p.shopping, vec![ShoppingItem { item_id: 1, quantity: c[0].crafts + 48, short: 0, total: (c[0].crafts as i64 + 48) * 10, vendor: false, convert: None }]);
    }

    #[test]
    fn a_recipe_of_another_profession_is_never_a_step() {
        // An alchemy recipe in the list, cheaper over the same points, is
        // not the tailoring path's (a path names only its own skill line's
        // recipes; on Forever the healing potions are First Aid's).
        let b = book(vec![quote(1, 10, 10, 100_000, Some(1_000.0))], vec![ItemInfo::named(1, "Cloth")]);
        let mut potion = recipe(21, "Healing Potion", 0, &[(1, 1)], 1, 80);
        potion.profession = "alchemy".into();
        let p = Case::new(vec![recipe(11, "A", 0, &[(1, 3)], 1, 80), potion]).run(&b, 60);
        assert!(!crafts(&p).is_empty() && crafts(&p).iter().all(|c| c.name == "A"), "{p:#?}");
    }

    #[test]
    fn a_recipe_to_buy_is_used_only_where_it_saves_more_than_it_costs() {
        let items = vec![ItemInfo::named(1, "Cloth"), ItemInfo::named(50, "Pattern")];
        let mut cheap = recipe(12, "Cheap", 0, &[(1, 1)], 100, 120);
        cheap.taught_by = vec![50];
        cheap.learn = Some(1);
        let dear = recipe(11, "Dear", 0, &[(1, 2)], 100, 120);
        let mut case = Case::new(vec![dear, cheap]);
        case.known = [11].into_iter().collect();
        // Forty points save 40 × 10c = 4s: a pattern at 3s is worth it…
        let b = book(vec![quote(1, 10, 10, 100_000, None), quote(50, 300, 300, 3, None)], items.clone());
        let p = case.run(&b, 41);
        let c = crafts(&p);
        assert_eq!(c.len(), 1);
        assert_eq!(c[0].name, "Cheap");
        assert_eq!(c[0].source, RecipeSource::Item { item_id: 50, price: 300, vendor: false });
        assert_eq!((c[0].recipe_cost, p.cost_recipes, p.cost_materials), (300, 300, 400));
        // …one at 5s is not.
        let b = book(vec![quote(1, 10, 10, 100_000, None), quote(50, 500, 500, 3, None)], items.clone());
        assert_eq!(crafts(&case.run(&b, 41))[0].name, "Dear");
        // Not on sale at all: it is not counted on.
        let b = book(vec![quote(1, 10, 10, 100_000, None)], items);
        assert_eq!(crafts(&case.run(&b, 41))[0].name, "Dear");
    }

    #[test]
    fn a_trainer_recipe_waits_for_the_skill_the_trainer_asks() {
        let b = book(vec![quote(1, 10, 10, 100_000, None)], vec![ItemInfo::named(1, "Cloth")]);
        let mut case = Case::new(vec![recipe(11, "Old", 0, &[(1, 4)], 20, 200), recipe(12, "New", 0, &[(1, 1)], 60, 100)]);
        case.known = [11].into_iter().collect();
        // Nothing seen at a trainer: taken as learnable where it turns
        // yellow, the latest it can be, and said to be an estimate.
        let p = case.run(&b, 80);
        let c = crafts(&p);
        assert_eq!((c[0].name.as_str(), c[0].to, c[1].name.as_str()), ("Old", 60, "New"), "{c:#?}");
        assert_eq!(c[1].source, RecipeSource::Trainer { skill: 60, estimated: true, cost: None });
        assert_eq!(p.estimated, 1);
        // The trainer's window said 40, for 2s: used from 40, and paid.
        case.trainer.insert(12, TrainerFact { skill: 40, cost: Some(200) });
        let p = case.run(&b, 80);
        let c = crafts(&p);
        assert_eq!((c[0].to, c[1].from), (40, 40));
        assert_eq!(c[1].source, RecipeSource::Trainer { skill: 40, estimated: false, cost: Some(200) });
        assert_eq!((p.estimated, p.cost_recipes), (0, 200));
    }

    #[test]
    fn a_trainers_window_is_matched_to_the_recipes() {
        let mut shirt = recipe(11, "Linen Shirt", 100, &[(1, 1)], 40, 80);
        shirt.profession = "tailoring".into();
        let twin_a = recipe(12, "Red Hat", 200, &[(1, 1)], 60, 100);
        let twin_b = recipe(13, "Blue Hat", 200, &[(1, 2)], 70, 110);
        let enchant = recipe(14, "Enchant Bracer", 0, &[(1, 1)], 90, 130);
        let recipes = vec![shirt, twin_a, twin_b, enchant];
        let line = |name: &str, skill: u32, cost: Option<Copper>, item: Option<ItemId>| TrainerLine { profession: "tailoring".into(), name: name.into(), skill, cost, product_id: item, level: None, seen_at: 5 };
        let lines = vec![
            // By the item it makes, whatever the client calls it.
            line("Camicia di lino", 25, Some(50), Some(100)),
            // Two recipes make item 200: only the name tells them apart.
            line("blue hat", 55, Some(300), Some(200)),
            // Makes no item: by name.
            line("Enchant Bracer", 0, None, None),
            // A rank, and a line of another profession.
            line("Journeyman Tailor", 50, Some(500), None),
            TrainerLine { profession: "cooking".into(), name: "Red Hat".into(), skill: 1, cost: None, product_id: Some(200), level: None, seen_at: 5 },
        ];
        let facts = trainer_facts(&recipes, &lines, "tailoring");
        assert_eq!(facts.len(), 3, "{facts:?}");
        assert_eq!(facts[&11], TrainerFact { skill: 25, cost: Some(50) });
        assert_eq!(facts[&13], TrainerFact { skill: 55, cost: Some(300) });
        assert_eq!(facts[&14], TrainerFact { skill: 1, cost: None }, "a line that asks no skill is learnable from the start");
        assert!(trainer_facts(&recipes, &lines, "alchemy").is_empty());
    }

    #[test]
    fn an_average_number_of_crafts_is_short_half_the_times() {
        // Orange all the way: every craft gives a point, the average is sure.
        assert_eq!(crafts_for(100, 200, 50, 90, 0.0, 0.95), Some(40));
        assert_eq!(chance_of_reaching(100, 200, 50, 90, 0.0, 40), 1.0);
        assert_eq!(chance_of_reaching(100, 200, 50, 90, 0.0, 39), 0.0);
        // One point at one chance in two: 1 craft is enough half the times,
        // 5 crafts 31 times in 32.
        assert!((chance_of_reaching(100, 200, 150, 151, 0.0, 1) - 0.5).abs() < 1e-12);
        assert!((chance_of_reaching(100, 200, 150, 151, 0.0, 5) - 31.0 / 32.0).abs() < 1e-12);
        assert_eq!(crafts_for(100, 200, 150, 151, 0.0, 0.95), Some(5), "1 − 0.5⁵ = 96.9 %; four crafts give 93.75 %");
        assert_eq!(crafts_for(100, 200, 150, 151, 0.0, 0.99), Some(7));
        // A long green stretch (yellow 265, grey 305, from 263 to 300): the
        // average of 82 crafts is enough little more than half the times.
        let expected = expected_crafts(265, 305, 263, 300, 0.0);
        assert!((expected - 81.8).abs() < 0.1, "{expected}");
        let enough = chance_of_reaching(265, 305, 263, 300, 0.0, 82);
        assert!((0.52..0.60).contains(&enough), "{enough}");
        let (safe, sure) = (crafts_for(265, 305, 263, 300, 0.0, 0.95).unwrap(), crafts_for(265, 305, 263, 300, 0.0, 0.99).unwrap());
        assert!((100..=110).contains(&safe) && (113..=124).contains(&sure) && safe < sure, "{safe} {sure}");
        assert!(chance_of_reaching(265, 305, 263, 300, 0.0, safe) >= 0.95 && chance_of_reaching(265, 305, 263, 300, 0.0, safe - 1) < 0.95);
        // Grey on the way: no number of crafts gets there.
        assert_eq!(crafts_for(100, 200, 150, 201, 0.0, 0.95), None);
        assert_eq!(crafts_for(100, 200, 150, 160, 0.0, 1.0), None, "never sure");
        assert_eq!(crafts_for(100, 200, 150, 150, 0.0, 0.95), Some(0));
    }

    #[test]
    fn a_recipe_the_trainer_read_in_game_does_not_list_is_no_trainers() {
        // Cloth at 10c. "Old" is known; "New" (a hat) and "Charm" (no item)
        // have no item that teaches them, so both are guessed a trainer's,
        // learnable at the latest where they turn yellow: at 60.
        let b = book(vec![quote(1, 10, 10, 100_000, None)], vec![ItemInfo::named(1, "Cloth"), ItemInfo::named(2, "Hat")]);
        let mut case = Case::new(vec![recipe(11, "Old", 0, &[(1, 4)], 20, 200), recipe(12, "New", 2, &[(1, 1)], 60, 100), recipe(13, "Charm", 0, &[(1, 2)], 60, 100)]);
        case.known = [11].into_iter().collect();
        let p = case.run(&b, 80);
        assert!(p.unlisted.is_empty() && crafts(&p).iter().any(|c| c.name == "New"), "no trainer read: the guess stands");
        // A window read up to skill 40 says nothing of what is taught at 60.
        case.trainer_reach = Some(40);
        let p = case.run(&b, 80);
        assert!(p.unlisted.is_empty() && crafts(&p).iter().any(|c| c.name == "New"));
        // One read up to 90 that did not list the hat: no trainer teaches
        // it. The charm makes no item: its lines are matched by name, in
        // the client's language, so its absence proves nothing.
        case.trainer_reach = Some(90);
        let p = case.run(&b, 80);
        assert_eq!(p.unlisted, vec![12]);
        assert!(crafts(&p).iter().all(|c| c.name != "New"), "the path does not count on it");
        assert!(crafts(&p).iter().any(|c| c.name == "Charm"));
        // The window listed it: a fact, and it is used.
        case.trainer.insert(12, TrainerFact { skill: 50, cost: Some(100) });
        let p = case.run(&b, 80);
        assert!(p.unlisted.is_empty() && crafts(&p).iter().any(|c| c.name == "New"));
        // Two recipes making the same item cannot be told apart by it.
        case.trainer.clear();
        case.recipes.push(recipe(14, "New again", 2, &[(1, 3)], 60, 100));
        assert!(case.run(&b, 80).unlisted.is_empty());
    }

    #[test]
    fn what_the_catalogues_trainers_do_not_teach_is_no_trainers() {
        // Cloth at 10c. Ten recipes the trainers of the catalogue teach, the
        // last yellow at 105; three that no item teaches and no trainer of
        // it does: a quest's hat (yellow 60), a charm that makes no item
        // (yellow 80) and a robe yellow past where the catalogue goes.
        let b = book(vec![quote(1, 10, 10, 100_000, None)], vec![ItemInfo::named(1, "Cloth"), ItemInfo::named(2, "Hat"), ItemInfo::named(3, "Robe")]);
        let mut recipes: Vec<SkillRecipe> = (0..10).map(|i| recipe(20 + i, &format!("Taught {i}"), 100 + i, &[(1, 90)], 15 + 10 * i, 60 + 10 * i)).collect();
        recipes.extend([recipe(12, "Quest Hat", 2, &[(1, 1)], 60, 200), recipe(13, "Charm", 0, &[(1, 1)], 80, 200), recipe(14, "Robe", 3, &[(1, 1)], 110, 200)]);
        let lessons: HashMap<u32, TrainerFact> = (0..10).map(|i| (20 + i, TrainerFact { skill: 5 + 10 * i, cost: Some(50) })).collect();
        let mut case = Case::new(recipes.clone());
        case.known.clear();
        case.trainer = lessons.clone();
        case.skill = 50;
        let on = |case: &Case, name: &str| crafts(&case.run(&b, 150)).iter().any(|c| c.name == name);
        assert!(on(&case, "Quest Hat"), "without the catalogue's word the guess stands");
        case.untaught = untaught(&recipes, &lessons);
        assert_eq!(case.untaught, [12, 13].into_iter().collect());
        assert!(!on(&case, "Quest Hat") && !on(&case, "Charm") && on(&case, "Robe"));
        assert!(case.run(&b, 150).unlisted.is_empty(), "nothing to say of it");
        // Known already, it is used.
        case.known = [13].into_iter().collect();
        assert!(on(&case, "Charm"));
        // A handful of lessons says nothing of the rest, nor do those of
        // another profession, nor of a recipe an item teaches.
        let few: HashMap<u32, TrainerFact> = lessons.iter().filter(|(id, _)| **id < 27).map(|(id, l)| (*id, *l)).collect();
        assert!(untaught(&recipes, &few).is_empty());
        recipes[10].profession = "alchemy".into();
        recipes[11].taught_by = vec![900];
        assert!(untaught(&recipes, &lessons).is_empty());
    }

    #[test]
    fn of_two_recipes_of_one_name_the_trainer_teaches_the_first() {
        // The game's files keep a copy of the vest that turns yellow later
        // and makes another item: learning the vest never teaches it.
        let b = book(vec![quote(1, 10, 10, 100_000, None)], vec![ItemInfo::named(1, "Cloth"), ItemInfo::named(2, "Vest"), ItemInfo::named(3, "Vest")]);
        let mut case = Case::new(vec![recipe(11, "Old", 0, &[(1, 40)], 20, 300), recipe(439_086, "Vest", 3, &[(1, 1)], 85, 115), recipe(12_048, "Vest", 2, &[(1, 1)], 50, 80)]);
        case.known = [11].into_iter().collect();
        assert!(crafts(&case.run(&b, 110)).iter().any(|c| c.spell_id == 439_086), "taken for a trainer's");
        case.untaught = untaught(&case.recipes, &HashMap::new());
        assert_eq!(case.untaught, [439_086].into_iter().collect());
        let spells = |case: &Case| crafts(&case.run(&b, 110)).iter().map(|c| c.spell_id).collect::<Vec<_>>();
        assert!(spells(&case).contains(&12_048) && !spells(&case).contains(&439_086), "{:?}", spells(&case));
        // Nor is it there to learn once the vest is known.
        case.known.insert(12_048);
        assert!(!spells(&case).contains(&439_086));
        // A trainer's line names its item, and no other vest is it.
        let recipes = [recipe(439_086, "Vest", 3, &[(1, 1)], 85, 115), recipe(12_048, "Vest", 2, &[(1, 1)], 50, 80)];
        let line = |product_id: Option<ItemId>| TrainerLine { profession: "tailoring".into(), name: "Vest".into(), skill: 40, cost: Some(90), product_id, level: None, seen_at: 1 };
        assert_eq!(trainer_facts(&recipes, &[line(Some(2))], "tailoring").into_keys().collect::<Vec<_>>(), vec![12_048]);
        assert!(trainer_facts(&recipes, &[line(Some(9))], "tailoring").is_empty(), "a third vest's line");
        // (A trainer that does teach the copy is believed.)
        case.trainer = trainer_facts(&case.recipes, &[line(Some(3))], "tailoring");
        assert!(spells(&case).contains(&439_086));
    }

    #[test]
    fn a_guessed_trainer_recipe_the_market_contradicts_is_left_out() {
        // Cloth at 10c. "Old" is known. "Rare" has no item that teaches it,
        // so it is guessed to be a trainer's; its hat sells for 30s, three
        // hundred times its cloth: nobody leaves that to a trainer's recipe.
        let hat = quote(2, 3_000, 3_000, 40, Some(20.0));
        let b = book(vec![quote(1, 10, 10, 100_000, None), hat], vec![ItemInfo::named(1, "Cloth"), ItemInfo::named(2, "Hat")]);
        let mut case = Case::new(vec![recipe(11, "Old", 0, &[(1, 4)], 20, 200), recipe(12, "Rare", 2, &[(1, 1)], 60, 100)]);
        case.known = [11].into_iter().collect();
        let p = case.run(&b, 80);
        assert_eq!(p.doubtful, vec![12]);
        assert!(crafts(&p).iter().all(|c| c.name == "Old"), "the path does not count on it");
        assert_eq!(p.to, 80);
        // A trainer's window that lists it settles it: it is used.
        case.trainer.insert(12, TrainerFact { skill: 40, cost: Some(200) });
        let p = case.run(&b, 80);
        assert!(p.doubtful.is_empty() && crafts(&p).iter().any(|c| c.name == "Rare"));
        // So does knowing it.
        case.trainer.clear();
        case.known.insert(12);
        let p = case.run(&b, 80);
        assert!(p.doubtful.is_empty() && crafts(&p).iter().any(|c| c.name == "Rare"));
        // An ordinary margin (the hat at 40c for 10c of cloth) is no doubt,
        // nor a large one worth a few coppers (the hat at 2s).
        case.known.remove(&12);
        for hat in [40, 200] {
            let b = book(vec![quote(1, 10, 10, 100_000, None), quote(2, hat, hat, 40, Some(20.0))], vec![ItemInfo::named(1, "Cloth"), ItemInfo::named(2, "Hat")]);
            assert!(case.run(&b, 80).doubtful.is_empty(), "{hat}");
        }
    }

    #[test]
    fn ranks_cut_the_path_and_a_low_level_stops_it() {
        let b = book(vec![quote(1, 10, 10, 1_000_000, None)], vec![ItemInfo::named(1, "Cloth")]);
        let mut case = Case::new(vec![recipe(11, "Bolt", 0, &[(1, 1)], 400, 500)]);
        case.ranks = ranks();
        case.skill = 60;
        case.cap = 75;
        case.level = 22;
        let p = case.run(&b, 300);
        // 60 → 75, journeyman, 75 → 150, expert, 150 → 225, and no artisan
        // at level 22.
        let kinds: Vec<String> = p
            .steps
            .iter()
            .map(|s| match s {
                Step::Craft(c) => format!("{}-{}", c.from, c.to),
                Step::Rank(r) => format!("{}@{}", r.rank.key, r.at),
            })
            .collect();
        assert_eq!(kinds, vec!["60-75", "journeyman@75", "75-150", "expert@150", "150-225"]);
        assert_eq!(p.to, 225);
        assert_eq!(p.stop, Some(Stop::Level { rank: "artisan".into(), needs: 35, have: 22, cap: 225 }));
        // The recipe is paid for (or learned) once, however the path is cut.
        assert!(crafts(&p).iter().skip(1).all(|c| c.source == RecipeSource::Known));
        // A profession not learned yet starts with its first rank.
        case.skill = 0;
        case.cap = 0;
        case.level = 60;
        let p = case.run(&b, 100);
        assert!(matches!(&p.steps[0], Step::Rank(r) if r.rank.key == "apprentice" && r.at <= 1), "{:#?}", p.steps[0]);
        assert_eq!((p.from, p.to), (1, 100));
        // Too young for the first rank: nothing to do.
        case.level = 3;
        let p = case.run(&b, 100);
        assert!(p.steps.is_empty());
        assert!(matches!(p.stop, Some(Stop::Level { needs: 5, .. })));
    }

    #[test]
    fn what_a_step_makes_feeds_the_next_and_the_rest_is_sold() {
        // Bolt = 2 cloth (sure points to 30). Shirt = 2 bolts + 1 thread,
        // from the trainer at 30. Bolts are not on sale: the shirts take the
        // ones the first step made, and the missing ones are made on the way.
        let mut bolt_info = ItemInfo::named(2, "Bolt");
        bolt_info.vendor_sell = Some(5);
        let mut shirt_info = ItemInfo::named(3, "Shirt");
        shirt_info.vendor_sell = Some(30);
        let mut thread = ItemInfo::named(4, "Thread");
        thread.vendor_buy = Some(8);
        thread.sold_by_vendor = true;
        let b = book(vec![quote(1, 10, 10, 100_000, None), quote(3, 200, 200, 50, Some(20.0))], vec![ItemInfo::named(1, "Cloth"), bolt_info, shirt_info, thread]);
        let mut case = Case::new(vec![recipe(11, "Bolt", 2, &[(1, 2)], 30, 40), recipe(12, "Shirt", 3, &[(2, 2), (4, 1)], 60, 80)]);
        case.known = [11].into_iter().collect();
        case.trainer.insert(12, TrainerFact { skill: 30, cost: None });
        let p = case.run(&b, 50);
        let c = crafts(&p);
        assert_eq!(c.iter().map(|c| (c.name.as_str(), c.from, c.to)).collect::<Vec<_>>(), vec![("Bolt", 1, 30), ("Shirt", 30, 50)], "{:?}", p.stop);
        assert_eq!((c[0].crafts, c[0].made, c[1].crafts), (29, 29, 20));
        assert_eq!(c[0].kept, 29, "the bolts made go into the shirts");
        assert_eq!((c[0].to_auction, c[0].to_vendor, c[0].recovered), (0, 0, 0));
        // 40 bolts: 29 are there, 11 are made on the way from 22 cloth,
        // listed under the bolts.
        let bolts = &c[1].reagents[0];
        assert_eq!((bolts.item_id, bolts.per_craft, bolts.quantity, bolts.have, bolts.buy, bolts.cost), (2, 2, 40, 29, 0, 0));
        assert_eq!((bolts.source, bolts.made_with), (ReagentSource::Craft, Some(11)));
        let cloth = &c[1].reagents[1];
        assert_eq!((cloth.item_id, cloth.via, cloth.quantity, cloth.buy, cloth.cost), (1, Some(2), 22, 22, 220));
        let thread_line = &c[1].reagents[2];
        assert_eq!((thread_line.item_id, thread_line.source, thread_line.cost), (4, ReagentSource::Vendor, 160));
        assert_eq!(c[1].cost, 380);
        // Shirts sell 20 a day: a tenth of a week's sales go to the house
        // (net of its cut), the others to the merchant.
        let net = b.net_craft_value(3, 1).unwrap();
        assert!(net < b.fees.net_of_cut(b.craft_sale_price(3).unwrap()), "the deposits of listings that expire are counted");
        assert_eq!((c[1].to_auction, c[1].to_vendor), (14, 6));
        assert_eq!(c[1].recovered, 14 * net + 6 * 30);
        assert_eq!(p.net(), p.cost_materials + p.cost_recipes - p.recovered);
        assert_eq!(p.crafts, 49);
        // Only cloth and thread are bought.
        assert_eq!(
            p.shopping,
            vec![ShoppingItem { item_id: 1, quantity: 58 + 22, short: 0, total: 800, vendor: false, convert: None }, ShoppingItem { item_id: 4, quantity: 20, short: 0, total: 160, vendor: true, convert: None }]
        );
    }

    #[test]
    fn gold_tied_up_in_goods_to_sell_is_not_gold_back() {
        // Boots cost 100c and the house pays about as much for them; socks
        // cost 12c and nobody buys them. At the boots' whole price they would
        // cost nothing: ten times the gold, out now and back if they sell.
        let b = book(vec![quote(1, 10, 10, 1_000_000, None), quote(2, 110, 110, 3_000, Some(1_000.0)), quote(3, 12, 12, 1_000_000, None)], vec![ItemInfo::named(1, "Cloth"), ItemInfo::named(2, "Boots"), ItemInfo::named(3, "Dye")]);
        let back = b.net_craft_value(2, 1).unwrap();
        assert!((95..=110).contains(&back), "{back}");
        let case = Case::new(vec![recipe(11, "Boots", 2, &[(1, 10)], 400, 500), recipe(12, "Socks", 0, &[(3, 1)], 400, 500)]);
        let p = case.run(&b, 41);
        assert_eq!(crafts(&p).iter().map(|s| (s.name.as_str(), s.from, s.to)).collect::<Vec<_>>(), vec![("Socks", 1, 41)]);
        // Goods that bring well more than they cost are still made, and count
        // in the sums at their price.
        let b = book(vec![quote(1, 10, 10, 1_000_000, None), quote(2, 200, 200, 3_000, Some(1_000.0)), quote(3, 12, 12, 1_000_000, None)], vec![ItemInfo::named(1, "Cloth"), ItemInfo::named(2, "Boots"), ItemInfo::named(3, "Dye")]);
        let p = case.run(&b, 41);
        let c = crafts(&p);
        assert_eq!((c.len(), c[0].name.as_str()), (1, "Boots"));
        assert_eq!(p.recovered, c[0].to_auction as i64 * b.net_craft_value(2, 1).unwrap());
    }

    #[test]
    fn the_house_takes_only_so_many_and_no_recipe_comes_back_for_more() {
        // Hats cost 100c to make and sell for 200 at the house, which takes
        // 7 of them (a tenth of a week at 10 a day); a merchant pays 20.
        // Socks cost 60c and nobody buys them. Hats are yellow from the
        // start and green soon: a few are worth making, not a hundred.
        let mut hat = ItemInfo::named(2, "Hat");
        hat.vendor_sell = Some(20);
        let b = book(vec![quote(1, 10, 10, 1_000_000, None), quote(2, 200, 200, 30, Some(10.0))], vec![ItemInfo::named(1, "Cloth"), hat]);
        let case = Case::new(vec![recipe(11, "Hat", 2, &[(1, 10)], 1, 41), recipe(12, "Socks", 0, &[(1, 6)], 400, 500)]);
        let p = case.run(&b, 41);
        let c = crafts(&p);
        let hats: Vec<&&CraftStep> = c.iter().filter(|s| s.name == "Hat").collect();
        assert_eq!(hats.len(), 1, "one stretch of hats, not one before and one after the socks: {:?}", c.iter().map(|s| (s.name.as_str(), s.from, s.to, s.crafts)).collect::<Vec<_>>());
        assert_eq!(hats[0].from, 1);
        assert!(hats[0].to_auction <= 7, "{}", hats[0].to_auction);
        // The hats beyond the house's seven lose 80c each: socks, at 60c a
        // sure point, take over within a few points of the seventh hat.
        assert!(hats[0].crafts <= 12, "{} hats", hats[0].crafts);
        assert!(c.iter().any(|s| s.name == "Socks" && s.to == 41));
        // What the path says it gets back is what the house can take.
        assert_eq!(p.recovered, hats[0].to_auction as i64 * b.net_craft_value(2, 1).unwrap() + hats[0].to_vendor as i64 * 20);
    }

    #[test]
    fn stock_comes_first_and_a_thin_market_is_said() {
        let mut q = quote(1, 10, 12, 30, None);
        q.depth = vec![PriceLevel { price: 10, quantity: 10 }, PriceLevel { price: 20, quantity: 20 }];
        let b = book(vec![q], vec![ItemInfo::named(1, "Cloth")]);
        let mut case = Case::new(vec![recipe(11, "Bolt", 0, &[(1, 1)], 400, 500)]);
        case.stock.insert(1, 15);
        let p = case.run(&b, 61);
        let c = crafts(&p);
        let line = &c[0].reagents[0];
        // 60 crafts: 15 from the bags, 45 to buy, of which the house has 30
        // (10 at 10c, 20 at 20c) and 15 are missing, counted at the last price.
        assert_eq!((line.quantity, line.have, line.buy, line.short), (60, 15, 45, 15));
        assert_eq!(line.cost, 10 * 10 + 20 * 20 + 15 * 20);
        assert_eq!(p.shopping, vec![ShoppingItem { item_id: 1, quantity: 45, short: 15, total: 800, vendor: false, convert: None }]);
    }

    #[test]
    fn an_essence_is_bought_as_the_other_one_of_its_tier_when_that_costs_less() {
        use crate::disenchant::{Conversion, GREATER_ETERNAL, LESSER_ETERNAL};
        let essences = |greater: Copper| {
            let mut l = quote(LESSER_ETERNAL, 15_000, 15_000, 40, None);
            l.depth = vec![PriceLevel { price: 15_000, quantity: 40 }];
            let mut g = quote(GREATER_ETERNAL, greater, greater, 10, None);
            g.depth = vec![PriceLevel { price: greater, quantity: 10 }];
            book(vec![l, g], vec![ItemInfo::named(LESSER_ETERNAL, "Lesser Eternal Essence"), ItemInfo::named(GREATER_ETERNAL, "Greater Eternal Essence")])
        };
        // Six crafts of one Lesser: two Greater (7g 20s) split, not six
        // Lesser (9g).
        let case = Case::new(vec![recipe(11, "Rod", 0, &[(LESSER_ETERNAL, 1)], 400, 500)]);
        let p = case.run(&essences(36_000), 7);
        let c = crafts(&p);
        assert_eq!((c[0].crafts, c[0].reagents[0].buy, c[0].reagents[0].cost), (6, 6, 72_000));
        assert_eq!(p.shopping.len(), 1);
        let s = &p.shopping[0];
        assert_eq!((s.item_id, s.quantity, s.total, s.vendor, s.short), (LESSER_ETERNAL, 6, 72_000, false, 0));
        let b = s.convert.expect("split two Greater");
        assert_eq!((b.way, b.item_id, b.units, b.direct), (Conversion::Split, GREATER_ETERNAL, 2, Some(90_000)));
        // The Greater at 5g: the Lesser as they are.
        let p = case.run(&essences(50_000), 7);
        assert_eq!((p.shopping[0].total, p.shopping[0].convert), (90_000, None));
    }

    #[test]
    fn essences_held_converted_are_not_bought() {
        use crate::disenchant::{GREATER_ETERNAL, LESSER_ETERNAL};
        let q = |id: ItemId, price: Copper| {
            let mut q = quote(id, price, price, 40, None);
            q.depth = vec![PriceLevel { price, quantity: 40 }];
            q
        };
        let essences = |lesser: Copper, greater: Copper| book(vec![q(LESSER_ETERNAL, lesser), q(GREATER_ETERNAL, greater)], vec![ItemInfo::named(LESSER_ETERNAL, "Lesser Eternal Essence"), ItemInfo::named(GREATER_ETERNAL, "Greater Eternal Essence")]);
        // Six crafts of one Lesser each.
        let mut case = Case::new(vec![recipe(11, "Rod", 0, &[(LESSER_ETERNAL, 1)], 400, 500)]);
        let held = |case: &mut Case, stock: &[(ItemId, u64)], b: &PriceBook| {
            case.stock = stock.iter().copied().collect();
            let p = case.run(b, 7);
            let line = crafts(&p)[0].reagents[0].clone();
            assert_eq!(p.cost_materials, p.shopping.iter().map(|s| s.total).sum::<Copper>(), "the list and the cost agree");
            assert_eq!(line.have + line.converted + line.buy, line.quantity, "every unit from somewhere: {line:?}");
            (line.converted, line.buy, p.cost_materials, p.held.clone())
        };
        let b = essences(15_000, 42_000);
        let of = |units, made, covers| vec![HeldEssence { item_id: LESSER_ETERNAL, from: GREATER_ETERNAL, units, made, covers }];
        assert_eq!(held(&mut case, &[], &b), (0, 6, 84_000, vec![]), "none held: bought as two Greater");
        assert_eq!(held(&mut case, &[(GREATER_ETERNAL, 5)], &b), (6, 0, 0, of(2, 6, 6)), "two of the five split: nothing to buy");
        assert_eq!(held(&mut case, &[(GREATER_ETERNAL, 1)], &b), (3, 3, 42_000, of(1, 3, 3)), "one: the other three bought");
        assert_eq!(held(&mut case, &[(GREATER_ETERNAL, 5), (LESSER_ETERNAL, 4)], &b), (2, 0, 0, of(1, 3, 2)), "the Lesser held first");
        // A Greater at 10g for Lesser at 1g 50s: sold, not split.
        assert_eq!(held(&mut case, &[(GREATER_ETERNAL, 5)], &essences(15_000, 100_000)), (0, 6, 90_000, vec![]));
        // Those the path uses as they are stay whole.
        let mut case = Case::new(vec![recipe(11, "Rod", 0, &[(LESSER_ETERNAL, 1), (GREATER_ETERNAL, 1)], 400, 500)]);
        case.stock = [(GREATER_ETERNAL, 7)].into_iter().collect();
        let p = case.run(&b, 7);
        assert_eq!(p.held, of(1, 3, 3), "six of the seven are for the rods");
        // Three Lesser make a Greater, and what is over a stretch's average
        // is given too, before anything is bought for it.
        let mut case = Case::new(vec![recipe(11, "Rod", 0, &[(GREATER_ETERNAL, 1)], 1, 60)]);
        let p = case.run(&b, 10);
        let (c, over) = (crafts(&p)[0].crafts, crafts(&p)[0].crafts_95 - crafts(&p)[0].crafts);
        assert!(over > 0 && p.cost_spare > 0);
        case.stock = [(LESSER_ETERNAL, 3 * (c + over) + 2)].into_iter().collect();
        let p = case.run(&essences(12_000, 42_000), 10);
        assert_eq!((p.cost_materials, p.cost_spare, p.shopping.len()), (0, 0, 0));
        assert_eq!(p.held, vec![HeldEssence { item_id: GREATER_ETERNAL, from: LESSER_ETERNAL, units: 3 * (c + over), made: c + over, covers: c + over }]);
    }

    #[test]
    fn a_soulbound_product_and_one_nobody_buys_go_to_the_merchant() {
        let mut bound = ItemInfo::named(2, "Bound");
        bound.vendor_sell = Some(7);
        bound.binding = Some(Binding::OnPickup);
        let mut slow = ItemInfo::named(3, "Slow");
        slow.vendor_sell = Some(9);
        let b = book(vec![quote(1, 10, 10, 100_000, None), quote(2, 500, 500, 10, Some(50.0)), quote(3, 500, 500, 10, Some(0.1))], vec![ItemInfo::named(1, "Cloth"), bound, slow]);
        for (product, vendor) in [(2, 7), (3, 9)] {
            let case = Case::new(vec![recipe(11, "Thing", product, &[(1, 1)], 400, 500)]);
            let p = case.run(&b, 11);
            let c = crafts(&p);
            assert_eq!((c[0].to_auction, c[0].to_vendor, c[0].recovered), (0, 10, 10 * vendor));
        }
    }

    #[test]
    fn it_says_where_nothing_gives_points() {
        let b = book(vec![quote(1, 10, 10, 100_000, None)], vec![ItemInfo::named(1, "Cloth")]);
        // Grey at 40, and the next recipe has a reagent with no price.
        let case = Case::new(vec![recipe(11, "A", 0, &[(1, 1)], 30, 40), recipe(12, "B", 0, &[(9, 1)], 60, 80)]);
        let p = case.run(&b, 60);
        assert_eq!(p.to, 40);
        assert_eq!(p.stop, Some(Stop::NoRecipe { skill: 40 }));
        // A recipe on a long cooldown is no way to level.
        let mut slow = recipe(12, "Transmute", 0, &[(1, 1)], 60, 80);
        slow.cooldown_secs = Some(82_800);
        let case = Case::new(vec![recipe(11, "A", 0, &[(1, 1)], 30, 40), slow]);
        assert_eq!(case.run(&b, 60).to, 40);
        // Already at the target.
        let mut case = Case::new(vec![recipe(11, "A", 0, &[(1, 1)], 30, 40)]);
        case.skill = 300;
        let p = case.run(&b, 300);
        assert!(p.steps.is_empty() && p.stop.is_none());
        assert_eq!((p.from, p.to), (300, 300));
    }

    #[test]
    fn an_estimated_recipe_is_never_counted_on_before_it_can_be_learned() {
        // The shared rule: a window's skill, else the item's, else yellow.
        assert_eq!(learn_at(250, None, None), (250, true));
        assert_eq!(learn_at(250, None, Some(240)), (240, false));
        assert_eq!(learn_at(250, Some(235), None), (235, false));
        assert_eq!(learn_at(250, Some(235), Some(245)), (245, false), "the window wins");
        assert_eq!(learn_at(0, None, None), (1, true));
        // An enchanted bar learnable at 250 and yellow at 250 (no orange
        // range): taught by a trainer whose window was not read. However
        // cheap, the path does not start it at 240, the old lead's guess.
        let b = book(vec![quote(1, 10, 10, 100_000, None)], vec![ItemInfo::named(1, "Cloth")]);
        let mut case = Case::new(vec![recipe(11, "Old", 0, &[(1, 5)], 200, 300), recipe(12, "Bar", 0, &[(1, 1)], 250, 270)]);
        // Many recipe items with a ten-point lead: the old guess said 240.
        for i in 0..8 {
            let mut r = recipe(100 + i, "Item", 0, &[(9, 1)], 150, 170);
            r.taught_by = vec![50];
            r.learn = Some(140);
            case.recipes.push(r);
        }
        assert_eq!(trainer_lead(&case.recipes, "tailoring"), Some(10));
        case.known = [11].into_iter().collect();
        case.skill = 240;
        let p = case.run(&b, 260);
        let c = crafts(&p);
        assert_eq!(c.iter().map(|c| (c.name.as_str(), c.from, c.to)).collect::<Vec<_>>(), vec![("Old", 240, 250), ("Bar", 250, 260)], "{c:#?}");
        assert_eq!(c[1].source, RecipeSource::Trainer { skill: 250, estimated: true, cost: None });
        assert_eq!(p.estimated, 1);
        // An item that does not say the skill it asks: from yellow too.
        let mut item = recipe(13, "Pattern", 0, &[(1, 1)], 250, 270);
        item.taught_by = vec![60];
        let b = book(vec![quote(1, 10, 10, 100_000, None), quote(60, 100, 100, 3, None)], vec![ItemInfo::named(1, "Cloth"), ItemInfo::named(60, "Pattern: Bar")]);
        let mut case = Case::new(vec![recipe(11, "Old", 0, &[(1, 5)], 200, 300), item]);
        case.known = [11].into_iter().collect();
        case.skill = 240;
        let c = case.run(&b, 260);
        assert!(crafts(&c).iter().all(|s| s.name != "Pattern" || s.from >= 250), "{:#?}", crafts(&c));
    }

    #[test]
    fn a_recipe_a_merchant_sells_for_less_is_bought_there() {
        // The pattern is listed at 3g 78s; a merchant the addon saw sells it
        // (a few at a time) for 1g.
        let items = vec![ItemInfo::named(1, "Cloth"), ItemInfo::named(50, "Pattern")];
        let mut cheap = recipe(12, "Cheap", 0, &[(1, 1)], 300, 320);
        cheap.taught_by = vec![50];
        cheap.learn = Some(1);
        let mut case = Case::new(vec![recipe(11, "Dear", 0, &[(1, 40)], 300, 320), cheap]);
        case.known = [11].into_iter().collect();
        let b = book(vec![quote(1, 10, 10, 1_000_000, None), quote(50, 37_800, 37_800, 3, None)], items);
        let p = case.run(&b, 101);
        assert_eq!(crafts(&p)[0].source, RecipeSource::Item { item_id: 50, price: 37_800, vendor: false });
        case.merchants.insert(50, 10_000);
        let p = case.run(&b, 101);
        assert_eq!(crafts(&p)[0].source, RecipeSource::Item { item_id: 50, price: 10_000, vendor: true });
        assert_eq!(p.cost_recipes, 10_000);
        // A merchant asking more than the house: the house.
        case.merchants.insert(50, 50_000);
        assert_eq!(crafts(&case.run(&b, 101))[0].source, RecipeSource::Item { item_id: 50, price: 37_800, vendor: false });
    }

    #[test]
    fn each_stretch_says_what_else_it_weighed_and_what_it_could_not_use() {
        // Cloth 10c, salt has no price. "Best" takes 1 cloth, "Second" 2,
        // "Third" 3 (all orange past 100). "Salted" would be cheapest but
        // its salt has no price; "Pattern" is taught by an item nobody
        // sells; "Slow" has a day's cooldown; "Early" turns grey at 30.
        let b = book(vec![quote(1, 10, 10, 1_000_000, None)], vec![ItemInfo::named(1, "Cloth"), ItemInfo::named(9, "Salt")]);
        let mut pattern = recipe(15, "Pattern", 0, &[(1, 1)], 300, 320);
        pattern.taught_by = vec![70];
        pattern.learn = Some(1);
        let mut slow = recipe(16, "Slow", 0, &[(1, 1)], 300, 320);
        slow.cooldown_secs = Some(86_400);
        let case = Case::new(vec![
            recipe(11, "Best", 0, &[(1, 1)], 300, 320),
            recipe(12, "Second", 0, &[(1, 2)], 300, 320),
            recipe(13, "Third", 0, &[(1, 3)], 300, 320),
            recipe(14, "Salted", 0, &[(9, 1)], 300, 320),
            pattern,
            slow,
            recipe(17, "Early", 0, &[(1, 1)], 20, 30),
        ]);
        let mut case = case;
        case.known = [11, 12, 13, 14, 16, 17].into_iter().collect();
        case.skill = 50;
        let p = case.run(&b, 100);
        let c = crafts(&p);
        assert_eq!(c.len(), 1, "{c:#?}");
        assert_eq!((c[0].name.as_str(), c[0].crafts), ("Best", 50));
        // The others, by what they cost more: 50 crafts × 10c, × 20c.
        let alts: Vec<(&str, Copper, i64)> = c[0].alternatives.iter().map(|a| (a.name.as_str(), a.extra, a.extra_crafts)).collect();
        assert_eq!(alts, vec![("Second", 500, 0), ("Third", 1_000, 0)]);
        // And why the rest were not used ("Early" gives no points there).
        let why: Vec<(&str, &Unusable)> = c[0].excluded.iter().map(|e| (e.name.as_str(), &e.why)).collect();
        assert_eq!(why, vec![("Pattern", &Unusable::NoSource), ("Salted", &Unusable::NoPrice { item_id: 9 }), ("Slow", &Unusable::Cooldown)]);
        // A recipe to learn counts its price against the stretch.
        let mut dear = recipe(18, "Taught", 0, &[(1, 1)], 300, 320);
        dear.taught_by = vec![71];
        dear.learn = Some(1);
        case.recipes.push(dear);
        case.recipes[0].reagents[0].quantity = 2; // "Best" now 20c a craft
        let b = book(vec![quote(1, 10, 10, 1_000_000, None), quote(71, 2_000, 2_000, 2, None)], vec![ItemInfo::named(1, "Cloth"), ItemInfo::named(71, "Pattern: Taught")]);
        let p = case.run(&b, 100);
        let c = crafts(&p);
        let taught = c[0].alternatives.iter().find(|a| a.name == "Taught").expect("weighed");
        // 50 crafts save 500c, the pattern costs 2000c: 1500c more.
        assert_eq!((taught.extra, taught.recipe_cost), (1_500, 2_000), "{:#?}", c[0].alternatives);
    }

    #[test]
    fn the_spare_crafts_are_priced_after_what_the_path_buys() {
        // A green stretch: the average is short about half the times. The
        // crafts over it take their full materials, bought after the
        // path's own, up the order book.
        let mut q = quote(1, 10, 10, 1_000_000, None);
        q.depth = vec![PriceLevel { price: 10, quantity: 100 }, PriceLevel { price: 30, quantity: 1_000_000 }];
        let b = book(vec![q], vec![ItemInfo::named(1, "Cloth")]);
        let case = Case::new(vec![recipe(11, "Green", 0, &[(1, 1)], 100, 160)]);
        let mut case = case;
        case.skill = 130;
        let p = case.run(&b, 150);
        let c = crafts(&p);
        assert!(c[0].crafts_95 > c[0].crafts, "{:?}", (c[0].crafts, c[0].crafts_95));
        let extra = c[0].crafts_95 - c[0].crafts;
        let bought = c[0].reagents[0].buy;
        let expected = if bought >= 100 { extra as i64 * 30 } else { (100 - bought).min(extra) as i64 * 10 + extra.saturating_sub(100 - bought) as i64 * 30 };
        assert_eq!(c[0].spare_cost, expected, "{bought} bought, {extra} more");
        assert_eq!(p.cost_spare, c[0].spare_cost);
        // Orange all the way: nothing spare.
        let case = Case::new(vec![recipe(11, "Orange", 0, &[(1, 1)], 300, 320)]);
        assert_eq!(case.run(&b, 50).cost_spare, 0);
    }

    #[test]
    fn a_trainers_window_tells_what_a_rank_costs() {
        let recipes = vec![recipe(11, "Linen Shirt", 100, &[(1, 1)], 40, 80)];
        let line = |name: &str, skill: u32, cost: Option<Copper>, level: Option<u32>, at: i64| TrainerLine { profession: "tailoring".into(), name: name.into(), skill, cost, product_id: None, level, seen_at: at };
        let lines = vec![
            // By its skill and its level, whatever the client calls it.
            line("Sarto Lavorante", 50, Some(500), Some(10), 5),
            // By its skill alone.
            line("Expert Tailor", 125, Some(10_000), None, 5),
            // A recipe line is no rank, nor is one that fits no rank.
            line("Linen Shirt", 50, Some(10), Some(10), 5),
            line("Something", 77, Some(1), None, 5),
            // Seen twice: the later read wins.
            line("Artisan Tailor", 200, Some(50_000), Some(35), 5),
            line("Artigiano", 200, Some(45_000), Some(35), 9),
        ];
        let fees = rank_fees(&recipes, &lines, "tailoring", &ranks());
        assert_eq!(fees.len(), 3, "{fees:?}");
        assert_eq!((fees["journeyman"], fees["expert"], fees["artisan"]), (500, 10_000, 45_000));
        assert!(rank_fees(&recipes, &lines, "cooking", &ranks()).is_empty());
    }

    #[test]
    fn the_lead_of_a_professions_recipe_items() {
        let mut rs = Vec::new();
        for (i, lead) in [0u32, 5, 5, 10, 20, 20, 25, 40].into_iter().enumerate() {
            let mut r = recipe(100 + i as u32, "R", 0, &[(1, 1)], 100, 120);
            r.taught_by = vec![1];
            r.learn = Some(100 - lead);
            rs.push(r);
        }
        assert_eq!(trainer_lead(&rs, "tailoring"), Some(5));
        assert_eq!(trainer_lead(&rs[..7], "tailoring"), None, "too few to judge");
        assert_eq!(trainer_lead(&rs, "alchemy"), None);
    }

    #[test]
    fn the_capital_rule_keeps_the_reserve() {
        let input = |need: Copper, money: Copper| CapitalInput { need, money, base: None, spent: 0, sell: false, tool: false };
        // 3g, a quarter kept: 2g 25s to spend; a stretch of 12g is short by
        // 9g 75s and asks 16g for a plan made then to pay it.
        let c = capital(&input(120_000, 30_000), 0.25).unwrap();
        assert_eq!((c.reserve, c.spendable, c.missing, c.to_have), (7_500, 22_500, 97_500, 160_000));
        assert!(c.short && !c.below && c.verdict == CapitalVerdict::Short);
        assert!(capital(&input(0, 30_000), 0.25).is_none(), "nothing to buy");
        // Paid within the gold that can be spent.
        assert_eq!(capital(&input(22_500, 30_000), 0.25).unwrap().verdict, CapitalVerdict::Ok);
        // The reserve on the gold the plan was made with, what its
        // purchases took first; a tool under the reserve is the player's
        // call; something to sell comes first.
        let c = capital(&CapitalInput { need: 5_000, money: 20_000, base: Some(40_000), spent: 6_000, sell: true, tool: true }, 0.25).unwrap();
        assert_eq!((c.reserve, c.spendable, c.missing, c.verdict), (10_000, 4_000, 1_000, CapitalVerdict::BelowReserve));
        let c = capital(&CapitalInput { need: 5_000, money: 20_000, base: Some(40_000), spent: 6_000, sell: true, tool: false }, 0.25).unwrap();
        assert_eq!(c.verdict, CapitalVerdict::SellFirst);
        // A share out of range is the default; the least gold that pays,
        // to the copper.
        assert_eq!(reserve_of(10_001, 7.0), 2_500);
        for need in [1, 7, 333, 99_999] {
            let c = capital(&input(need, 0), 0.3).unwrap();
            assert!(c.to_have - reserve_of(c.to_have, 0.3) >= need && (c.to_have - 1) - reserve_of(c.to_have - 1, 0.3) < need, "{need} {c:?}");
        }
    }
}
