//! Recipes as investments: every item on sale here that teaches a recipe
//! one of your characters could learn, with what it costs, what one craft
//! earns at today's prices, and in how many crafts and days it pays for
//! itself selling your share of the product's sales. The same rule as the
//! addon's tooltip on a recipe item (`RecipeItems.lua`).
//!
//! Each item's sources: the auction house, the merchants the addon saw
//! selling it (for gold, a few at a time included, with who and how many
//! were left; or for Merchant's Favor, whose cost is said in Favor and
//! never as gold), a trainer whose window, read in game, lists the recipe,
//! and what the game client says of where the recipe comes from (its own
//! text, shown as it is). The cheapest gold source is the price the
//! verdict counts. The merchants' offers are those that still hold: seen
//! under the newest client build (the store's rule, `merchant.rs`).

use std::collections::HashMap;

use capital_core::market::{House, MarketKey};
use serde::{Deserialize, Serialize};

use crate::analysis::book_for;
use crate::leveling::profession_slug;
use crate::settings::Settings;
use crate::{Engine, Result};
use crate::i18n::trf;

/// The part of a product's sales one seller can count on, when not set: the
/// addon's tooltip on a recipe item uses it (`RecipeItems.lua`); the app's
/// page uses the market share of the settings, as the plan does.
pub const SHARE: f64 = 0.10;
/// Sold a day below which a product hardly sells.
pub const THIN: f64 = 0.2;

/// A recipe bought at `price`: in how many crafts and days (selling a tenth
/// of the product's sales) it pays for itself, and the verdict (`good`,
/// `slow`, `bad`, `unknown`). The addon's tooltip on a recipe item uses the
/// same rule (`R.Payback`, checked against `fixtures/parity.lua`).
pub fn payback(price: Option<i64>, profit: Option<i64>, sold: Option<f64>, cooldown: bool) -> (Option<u32>, Option<f64>, &'static str) {
    payback_at(SHARE, price, profit, sold, cooldown)
}

/// [`payback`] selling `share` of the product's sales (the user's market
/// share, as the plan counts it) instead of a fixed tenth.
pub fn payback_at(share: f64, price: Option<i64>, profit: Option<i64>, sold: Option<f64>, cooldown: bool) -> (Option<u32>, Option<f64>, &'static str) {
    let share = if share.is_finite() && share > 0.0 { share.min(1.0) } else { SHARE };
    let crafts = crafts_to_pay_back(price, profit);
    let per_day = if cooldown { 0.0 } else { sold.unwrap_or(0.0) * share };
    let days = crafts.filter(|_| per_day > 0.0).map(|c| c as f64 / per_day);
    let level = match profit {
        None => "unknown",
        Some(p) if p <= 0 => "bad",
        _ if sold.map_or(true, |s| s < THIN) => "slow",
        _ if price.is_none() => "good",
        _ if cooldown => "slow",
        _ => match days {
            Some(d) if d <= 7.0 => "good",
            Some(d) if d <= 30.0 => "slow",
            _ => "bad",
        },
    };
    (crafts, days, level)
}

/// What a recipe asks to pay for itself, by where it is bought: "From
/// Kiene (Feralas) at 1g: pays for itself in 12 crafts" (`source`:
/// `merchant`, `trainer`, or anywhere else, not said).
fn pays_back(settings: &Settings, source: &str, who: &str, price: &str, crafts: u32) -> String {
    let payback = match crafts {
        1 => tr(settings, "si ripaga in una creazione", "pays for itself in one craft"),
        n => trf(settings, "si ripaga in {n} creazioni", "pays for itself in {n} crafts", &[("n", &n)]),
    };
    match (source, crafts) {
        ("merchant", _) => trf(settings, "Da {who} a {price}: {payback}", "From {who} at {price}: {payback}", &[("who", &who), ("price", &price), ("payback", &payback)]),
        ("trainer", _) => trf(settings, "Dall'istruttore a {price}: {payback}", "From the trainer at {price}: {payback}", &[("price", &price), ("payback", &payback)]),
        (_, 1) => tr(settings, "Si ripaga in una creazione", "It pays for itself in one craft"),
        (_, n) => trf(settings, "Si ripaga in {n} creazioni", "It pays for itself in {n} crafts", &[("n", &n)]),
    }
}

/// The days that takes at the player's share of the sales, in a sentence.
fn in_days(settings: &Settings, days: f64, slow: bool) -> String {
    match (days.ceil().max(1.0) as i64, slow) {
        (1, _) => tr(settings, "Circa un giorno vendendo la tua parte.", "About a day selling your share."),
        (d, false) => trf(settings, "Circa {days} giorni vendendo la tua parte.", "About {days} days selling your share.", &[("days", &d)]),
        (d, true) => trf(settings, "Circa {days} giorni vendendo la tua parte: lenta.", "About {days} days selling your share: slow.", &[("days", &d)]),
    }
}

/// The crafts a recipe bought at `price` takes to pay for itself at
/// `profit` a craft, in whole crafts; `None` without a price or when a
/// craft earns nothing. The rule of [`payback`] and of the recipe ranking's
/// payback (`crate::recipe_rank`).
pub fn crafts_to_pay_back(price: Option<i64>, profit: Option<i64>) -> Option<u32> {
    match (price, profit) {
        (Some(price), Some(p)) if p > 0 => Some(((price as f64) / p as f64).ceil() as u32),
        _ => None,
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct RecipeOffer {
    /// The item that teaches (recipe, pattern, plans, formula…).
    pub item_id: u32,
    pub item_name: String,
    pub icon: Option<String>,
    pub quality: Option<u8>,
    /// What it teaches.
    pub recipe: String,
    pub profession: String,
    pub skill: Option<u32>,
    pub product_id: u32,
    pub product_name: String,
    /// The cheapest gold price of the recipe: the cheapest auction, a
    /// merchant's price or the trainer's (`source` says which); 0 when
    /// only Merchant's Favor buys it.
    pub price: i64,
    /// Auctions of the recipe item on sale now.
    pub auctions: u32,
    /// One craft's profit after the cut and expected deposits; `None`
    /// when a price is missing.
    pub profit: Option<i64>,
    pub sold_per_day: Option<f64>,
    pub cooldown: bool,
    /// Characters who could learn it now (the profession, at the skill).
    pub learners: Vec<String>,
    /// Characters of the profession not at the skill yet.
    pub later: Vec<String>,
    /// Characters who already know it.
    pub known_by: Vec<String>,
    pub crafts_to_pay_back: Option<u32>,
    pub days_to_pay_back: Option<f64>,
    /// `good` (within a week), `slow` (within a month, a cooldown, or a
    /// product that hardly sells), `bad` (loses money or over a month),
    /// `unknown` (a price missing), `known`.
    pub verdict: String,
    pub reason: String,
    /// With the house's persistence of the margins (profits fade): the
    /// chance, in tenths, that it pays for itself within 30 days ("7 times
    /// in 10"), and the median day among the paths that do ("usually in 9
    /// days"). `None`: not enough history ("first estimate").
    #[serde(default)]
    pub payback_tenths: Option<u8>,
    #[serde(default)]
    pub payback_days_p50: Option<f64>,
    /// Where the price comes from: `auction`, `merchant`, `trainer`, or
    /// `favor` when only Merchant's Favor buys it.
    #[serde(default)]
    pub source: String,
    /// The cheapest auction (`None`: none on sale).
    #[serde(default)]
    pub auction_price: Option<i64>,
    /// The cheapest merchant the addon saw selling it for gold: the price
    /// of one, who (and where, when the addon noted it), and how many it
    /// had left when seen (`None`: no limit).
    #[serde(default)]
    pub merchant_price: Option<i64>,
    #[serde(default)]
    pub merchant: String,
    #[serde(default)]
    pub merchant_left: Option<u32>,
    /// What a merchant the addon saw asks in Merchant's Favor, and who:
    /// never valued in gold.
    #[serde(default)]
    pub favor: Option<u32>,
    #[serde(default)]
    pub favor_merchant: String,
    /// A trainer's window read in game lists the recipe: from which skill,
    /// and its price when the window said it.
    #[serde(default)]
    pub trainer_skill: Option<u32>,
    #[serde(default)]
    pub trainer_cost: Option<i64>,
    /// What the game client says of where the recipe comes from, as it
    /// says it (captured by the addon; no analysis).
    #[serde(default)]
    pub source_text: Option<String>,
    /// Every source in words, the one the price comes from first.
    #[serde(default)]
    pub sources: Vec<String>,
}

/// Where the client's texts of where recipes come from are kept, by the
/// recipe's spell.
const SOURCES_KEY: &str = "recipe_sources";
/// The longest client text kept, and how many.
const SOURCE_MAX_CHARS: usize = 300;
const SOURCES_MAX: usize = 3_000;

/// A merchant the addon saw selling a recipe item: for gold, the price of
/// one; for Favor, its cost.
#[derive(Clone, Debug, Default, PartialEq)]
pub(crate) struct Seen {
    pub price: Option<i64>,
    pub favor: Option<u32>,
    pub left: Option<u32>,
    pub who: String,
}

/// The merchants the addon saw selling an item, for gold and for Favor,
/// that the characters of `market`'s house can buy from: the cheapest of
/// each kind by item, with where the addon noted them.
pub(crate) fn seen_merchants(db: &capital_store::Store, market: &MarketKey) -> Result<(HashMap<u32, Seen>, HashMap<u32, Seen>)> {
    let faction = match market.house {
        House::Alliance => Some("alliance"),
        House::Horde => Some("horde"),
        House::Neutral => None,
    };
    let places = db.places(None)?;
    let mut gold: HashMap<u32, Seen> = HashMap::new();
    let mut favor: HashMap<u32, Seen> = HashMap::new();
    for o in db.merchant_offers()? {
        if o.available == Some(0) || faction.is_some_and(|f| o.faction.as_deref().is_some_and(|x| !x.is_empty() && !x.eq_ignore_ascii_case(f))) {
            continue;
        }
        let who = match places.iter().find(|p| p.npc_id == Some(o.npc_id)).map(|p| p.zone.as_str()).filter(|z| !z.is_empty()) {
            Some(zone) => format!("{} ({zone})", o.merchant),
            None => o.merchant.clone(),
        };
        let left = o.available;
        if let Some(cost) = o.favor.filter(|f| *f > 0) {
            if favor.get(&o.item_id).and_then(|s| s.favor).map_or(true, |f| cost < f) {
                favor.insert(o.item_id, Seen { favor: Some(cost), left, who, ..Default::default() });
            }
        } else if let Some(price) = o.price.filter(|p| *p > 0) {
            let unit = price / i64::from(o.stack.max(1));
            if gold.get(&o.item_id).and_then(|s| s.price).map_or(true, |p| unit < p) {
                gold.insert(o.item_id, Seen { price: Some(unit), left, who, ..Default::default() });
            }
        }
    }
    Ok((gold, favor))
}

/// What trainers' windows read in game said of the recipes of each
/// profession of `recipes`: the skill and the price, by spell.
pub(crate) fn trained_facts(db: &capital_store::Store, recipes: &[capital_core::recipe::Recipe]) -> Result<HashMap<String, HashMap<u32, capital_core::leveling::TrainerFact>>> {
    let mut trained: HashMap<String, HashMap<u32, capital_core::leveling::TrainerFact>> = HashMap::new();
    for prof in recipes.iter().map(|r| r.profession.clone()).collect::<std::collections::BTreeSet<_>>() {
        let lines = db.trainer_lines(&prof)?;
        if lines.is_empty() {
            continue;
        }
        let skill = db.skill_recipes(Some(&prof))?;
        trained.insert(prof.clone(), capital_core::leveling::trainer_facts(&skill, &lines, &prof));
    }
    Ok(trained)
}

/// The source a price comes from, in order of preference on a tie: a
/// trainer (nothing to buy), a merchant (the same price tomorrow), the
/// auction house.
pub(crate) fn cheapest(auction: Option<i64>, merchant: Option<i64>, trainer: Option<i64>) -> Option<(&'static str, i64)> {
    [("trainer", trainer), ("merchant", merchant), ("auction", auction)].into_iter().filter_map(|(k, p)| p.filter(|p| *p > 0).map(|p| (k, p))).min_by_key(|(_, p)| *p)
}

/// The days a recipe's payback is looked at.
pub const PAYBACK_HORIZON: u32 = 30;

fn tr(settings: &Settings, it: &str, en: &str) -> String {
    crate::i18n::tr(settings, it, en)
}

impl Engine {
    /// Keeps what the game client says of where recipes come from, by the
    /// recipe's spell (the addon reads it in the profession window): the
    /// newest text of each, cut to a sensible length, the others kept.
    pub fn keep_recipe_sources(&self, sources: &[(u32, String)]) -> Result<usize> {
        if sources.is_empty() {
            return Ok(0);
        }
        let mut all = self.recipe_sources()?;
        let mut n = 0;
        for (spell, text) in sources {
            let text: String = text.split_whitespace().collect::<Vec<_>>().join(" ").chars().take(SOURCE_MAX_CHARS).collect();
            if *spell == 0 || text.is_empty() {
                continue;
            }
            if all.len() >= SOURCES_MAX && !all.contains_key(spell) {
                continue;
            }
            all.insert(*spell, text);
            n += 1;
        }
        let json = serde_json::to_string(&all).map_err(|e| crate::EngineError::Invalid(e.to_string()))?;
        self.db().set_setting(SOURCES_KEY, &json)?;
        Ok(n)
    }

    /// What the game client said of where each recipe comes from.
    pub fn recipe_sources(&self) -> Result<HashMap<u32, String>> {
        Ok(self.db().setting(SOURCES_KEY)?.and_then(|j| serde_json::from_str(&j).ok()).unwrap_or_default())
    }

    /// The recipe items on sale on `market` (at the auction house, or at a
    /// merchant the addon saw) that a character of the account could use,
    /// the best investments first.
    pub fn recipe_offers(&self, market: &MarketKey) -> Result<Vec<RecipeOffer>> {
        let settings = self.settings()?;
        let db = self.db();
        let Some((_, book)) = book_for(&db, &settings, market)? else { return Ok(Vec::new()) };
        let characters: Vec<_> = db.characters()?.into_iter().filter(|c| c.trades_in(market)).collect();
        let recipes = crate::analysis::offered_recipes(&db, &settings)?;
        // The merchants the addon saw selling a recipe item, for gold or for
        // Favor, that this house's characters can buy from: the cheapest of
        // each kind, with where the addon noted them.
        let (gold, favor) = seen_merchants(&db, market)?;
        // What trainers' windows read in game said of each profession's
        // recipes: the skill and the price, by spell.
        let trained = trained_facts(&db, &recipes)?;
        drop(db);
        let texts = self.recipe_sources()?;
        let makers = crate::analysis::makers_in(&recipes, &settings, &characters, None, market);
        let bands = self.bands(market)?;
        let persistence = bands.persistence_ok().cloned();
        let money = |c: i64| crate::i18n::money(&settings.language, c);
        let mut out = Vec::new();
        for r in &recipes {
            let mut teachers: Vec<u32> = r.recipe_item_id.into_iter().chain(r.taught_by.iter().copied()).collect();
            teachers.sort_unstable();
            teachers.dedup();
            for item_id in teachers {
                let q = book.quote(item_id).filter(|q| q.quantity > 0 && q.min_buyout > 0);
                let at_merchant = gold.get(&item_id);
                let for_favor = favor.get(&item_id);
                if q.is_none() && at_merchant.is_none() && for_favor.is_none() {
                    continue; // on sale nowhere this house's characters can buy
                }
                let knows = |c: &capital_core::character::Character| {
                    let k = c.known_recipe_set();
                    k.contains(&r.spell_id) || r.aliases.iter().any(|a| k.contains(a))
                };
                let skill_of = |c: &capital_core::character::Character| c.professions.iter().find(|p| profession_slug(&p.name) == Some(r.profession.as_str())).map(|p| p.rank);
                let known_by: Vec<String> = characters.iter().filter(|c| knows(c)).map(|c| c.name.clone()).collect();
                let learners: Vec<String> = characters.iter().filter(|c| !knows(c) && skill_of(c).is_some_and(|s| s >= r.skill_required.unwrap_or(0))).map(|c| c.name.clone()).collect();
                let later: Vec<String> = characters.iter().filter(|c| !knows(c) && skill_of(c).is_some_and(|s| s < r.skill_required.unwrap_or(0))).map(|c| c.name.clone()).collect();
                if learners.is_empty() && later.is_empty() && known_by.is_empty() {
                    continue; // nobody of the account has the profession
                }
                let eval = capital_core::crafting::evaluate_with(&book, r, false, &settings.crafting, Some(&makers), None);
                let profit = eval.as_ref().filter(|e| e.complete).map(|e| e.profit);
                let sold = eval.as_ref().and_then(|e| e.sold_per_day).or_else(|| book.quote(r.product_id).and_then(|q| q.sold_per_day));
                let cooldown = r.cooldown_secs.is_some();
                let trainer = trained.get(&r.profession).and_then(|t| std::iter::once(&r.spell_id).chain(r.aliases.iter()).find_map(|id| t.get(id))).copied();
                let auction_price = q.map(|q| q.min_buyout);
                let best = cheapest(auction_price, at_merchant.and_then(|m| m.price), trainer.and_then(|t| t.cost));
                let (source, price) = match best {
                    Some((k, p)) => (k, Some(p)),
                    None => ("favor", None),
                };
                if price.is_none() && for_favor.is_none() {
                    continue;
                }
                let (crafts, days, level) = payback_at(settings.market_share, price, profit, sold, cooldown);
                let money_of = |p: Option<i64>| p.map(|c| crate::analysis::coins(&settings.language, c)).unwrap_or_default();
                let head = pays_back(&settings, source, at_merchant.map(|m| m.who.as_str()).unwrap_or_default(), &money_of(price), crafts.unwrap_or(0));
                let (verdict, reason) = if learners.is_empty() && !known_by.is_empty() && later.is_empty() {
                    ("known", tr(&settings, "La conoscete già.", "You already know it."))
                } else {
                    let reason = match (level, profit) {
                        ("bad", Some(p)) if p <= 0 => format!("{} {}", tr(&settings, "Non rende: ogni creazione perde", "It does not pay: every craft loses"), money(-p)),
                        ("unknown", _) => tr(&settings, "Non so dire se rende: il prodotto o un reagente non ha un prezzo qui.", "Cannot tell whether it pays: the product or a reagent has no price here."),
                        ("slow", _) if sold.map_or(true, |s| s < THIN) => tr(&settings, "Rende sulla carta, ma il prodotto si vende poco o non si sa quanto.", "It pays on paper, but the product hardly sells, or it is not known how much."),
                        ("slow", _) if cooldown => format!("{head}. {}", tr(&settings, "Una per cooldown.", "One per cooldown.")),
                        ("good", _) if price.is_none() => tr(&settings, "Ogni creazione rende e il prodotto si vende.", "Every craft pays and the product sells."),
                        ("good" | "slow", _) => format!("{head}. {}", in_days(&settings, days.unwrap_or(1.0), level == "slow")),
                        _ => format!("{head}. {}", tr(&settings, "Più di un mese al ritmo di oggi.", "Over a month at today's pace.")),
                    };
                    (level, reason)
                };
                // When it pays for itself, profits fading as they did here.
                let demand = sold.unwrap_or(0.0) * settings.market_share.clamp(0.0, 1.0);
                let per_day = if cooldown { r.cooldown_secs.map_or(0.0, |cd| 86_400.0 / f64::from(cd.max(1))).min(1.0).min(demand) } else { demand };
                let odds = match (&persistence, profit, price) {
                    (Some(m), Some(p), Some(price)) => capital_core::calibration::payback_odds(price, p, per_day, PAYBACK_HORIZON, m, 400),
                    _ => None,
                };
                let reason = match (odds, verdict) {
                    (Some((share, days)), "good" | "slow" | "bad") if profit.is_some_and(|p| p > 0) => {
                        let n = capital_core::outcome::tenths(share);
                        let usual = match days.map(|d| d.ceil() as i64) {
                            Some(d) if d <= 1 => tr(&settings, " (di solito in un giorno)", " (usually in a day)"),
                            Some(d) => trf(&settings, " (di solito in {days} giorni)", " (usually in {days} days)", &[("days", &d)]),
                            None => String::new(),
                        };
                        format!("{reason} {}{usual}.", {
                            let odds = crate::today::times_in_ten(&settings, n);
                            trf(&settings, "Si ripaga entro 30 giorni {odds}", "Pays for itself within 30 days {odds}", &[("odds", &odds)])
                        })
                    }
                    _ => reason,
                };
                // Bought only with Favor: its cost in Favor, no gold value.
                let reason = match (price, for_favor) {
                    (None, Some(f)) => format!(
                        "{} {} ({}). {reason}",
                        tr(&settings, "Solo a Favor:", "For Favor only:"),
                        f.favor.unwrap_or(0),
                        f.who
                    ),
                    _ => reason,
                };
                // Every source in words, the one the price comes from first.
                let mut sources: Vec<(u8, String)> = Vec::new();
                if let Some(a) = auction_price {
                    sources.push((u8::from(source != "auction"), format!("{} {} ({} {})", tr(&settings, "All'asta:", "At auction:"), crate::analysis::coins(&settings.language, a), q.map_or(0, |q| q.auctions), tr(&settings, "in vendita", "on sale"))));
                }
                if let Some(m) = at_merchant {
                    let left = m.left.map(|n| format!(", {}", trf(&settings, "ne aveva {n}", "{n} left when seen", &[("n", &n)]))).unwrap_or_default();
                    sources.push((u8::from(source != "merchant"), format!("{} {} {}{left}", tr(&settings, "Dal mercante:", "From a merchant:"), m.who, money_of(m.price))));
                }
                if let Some(f) = for_favor {
                    sources.push((2, format!("{} {} ({})", tr(&settings, "A Favor:", "For Favor:"), f.favor.unwrap_or(0), f.who)));
                }
                if let Some(tf) = trainer {
                    let cost = tf.cost.map(|c| format!(", {}", crate::analysis::coins(&settings.language, c))).unwrap_or_default();
                    sources.push((
                        u8::from(source != "trainer"),
                        format!("{} {}{cost} {}", tr(&settings, "Dall'istruttore: da abilità", "From the trainer: from skill"), tf.skill, tr(&settings, "(letto nella sua finestra)", "(read in the trainer's window)")),
                    ));
                }
                let text = std::iter::once(&r.spell_id).chain(r.aliases.iter()).find_map(|id| texts.get(id)).cloned();
                if let Some(t) = &text {
                    sources.push((3, format!("{} {t}", tr(&settings, "Il gioco dice:", "The game says:"))));
                }
                sources.sort_by_key(|s| s.0);
                let item = book.item(item_id);
                out.push(RecipeOffer {
                    item_id,
                    item_name: book.name(item_id),
                    icon: item.and_then(|i| i.icon.clone()),
                    quality: item.and_then(|i| i.quality).map(|q| q.index()),
                    recipe: r.name.clone(),
                    profession: r.profession.clone(),
                    skill: r.skill_required,
                    product_id: r.product_id,
                    product_name: book.name(r.product_id),
                    price: price.unwrap_or(0),
                    auctions: q.map_or(0, |q| q.auctions),
                    profit,
                    sold_per_day: sold,
                    cooldown,
                    learners,
                    later,
                    known_by,
                    crafts_to_pay_back: crafts,
                    days_to_pay_back: days,
                    verdict: verdict.to_string(),
                    reason,
                    payback_tenths: odds.map(|o| capital_core::outcome::tenths(o.0)),
                    payback_days_p50: odds.and_then(|o| o.1),
                    source: source.to_string(),
                    auction_price,
                    merchant_price: at_merchant.and_then(|m| m.price),
                    merchant: at_merchant.map(|m| m.who.clone()).unwrap_or_default(),
                    merchant_left: at_merchant.and_then(|m| m.left),
                    favor: for_favor.and_then(|f| f.favor),
                    favor_merchant: for_favor.map(|f| f.who.clone()).unwrap_or_default(),
                    trainer_skill: trainer.map(|t| t.skill),
                    trainer_cost: trainer.and_then(|t| t.cost),
                    source_text: text,
                    sources: sources.into_iter().map(|s| s.1).collect(),
                });
            }
        }
        let rank = |v: &str| match v {
            "good" => 0,
            "slow" => 1,
            "unknown" => 2,
            "bad" => 3,
            _ => 4,
        };
        out.sort_by(|a, b| {
            rank(&a.verdict)
                .cmp(&rank(&b.verdict))
                .then(a.days_to_pay_back.unwrap_or(f64::INFINITY).total_cmp(&b.days_to_pay_back.unwrap_or(f64::INFINITY)))
                .then(b.profit.unwrap_or(i64::MIN).cmp(&a.profit.unwrap_or(i64::MIN)))
                .then(a.item_id.cmp(&b.item_id))
        });
        Ok(out)
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use capital_core::leveling::{SkillRecipe, TrainerLine};
    use capital_core::merchant::MerchantOffer;
    use capital_core::recipe::{Reagent, Recipe};
    use capital_core::routes::NotedPlace;
    use capital_sources::http::MockClient;

    use super::*;

    /// Whole sentences, one and many said each their way, in every
    /// language of the app (a noun keeps its capital in German).
    #[test]
    fn the_payback_is_said_in_whole_sentences() {
        let say = |lang: &str, n: u32, slow: bool| {
            let s = Settings { language: lang.into(), ..Default::default() };
            format!("{}. {}", pays_back(&s, "merchant", "Kiene", "1g", n), in_days(&s, f64::from(n), slow))
        };
        assert_eq!(say("en", 1, false), "From Kiene at 1g: pays for itself in one craft. About a day selling your share.");
        assert_eq!(say("en", 12, true), "From Kiene at 1g: pays for itself in 12 crafts. About 12 days selling your share: slow.");
        assert_eq!(say("it", 1, false), "Da Kiene a 1g: si ripaga in una creazione. Circa un giorno vendendo la tua parte.");
        for lang in ["de", "fr", "es"] {
            let (one, two) = (say(lang, 1, false), say(lang, 2, false));
            assert!(one.contains("Kiene") && !one.contains(" 1 ") && two.contains(" 2 ") && !one.contains("pays") && !two.contains("pays"), "{one} / {two}");
        }
    }


    const NOW: i64 = 1_796_400_000;

    fn offer(npc_id: u32, item_id: u32, price: Option<i64>, favor: Option<u32>, available: Option<u32>, faction: &str) -> MerchantOffer {
        MerchantOffer { npc_id, merchant: format!("Supplier {npc_id} (demo)"), faction: Some(faction.into()), item_id, price, stack: 1, available, favor, seen_at: NOW }
    }

    /// A recipe the demo's alchemist could learn, taught by `item` (each
    /// with its own materials: one craft each).
    fn recipe(spell_id: u32, item: u32, cloth: u32) -> Recipe {
        Recipe {
            spell_id,
            name: format!("Alchemical Starsilk {spell_id} (test)"),
            profession: "alchemy".into(),
            product_id: 900_009,
            yield_min: 1,
            yield_max: 1,
            reagents: vec![Reagent { item_id: 900_008, quantity: cloth }],
            recipe_item_id: Some(item),
            taught_by: vec![],
            skill_required: Some(200),
            cooldown_secs: None,
            aliases: vec![],
        }
    }

    #[test]
    fn a_recipe_item_says_every_source_and_the_cheapest_gold_wins() {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        e.seed_demo(NOW).unwrap();
        let m = e.active_market().unwrap();
        // 900_010 is on sale at the house; 900_013 and 900_014 are not.
        e.db().upsert_recipes("addon", &[recipe(555_010, 900_010, 4), recipe(555_013, 900_013, 3), recipe(555_014, 900_014, 2)], NOW).unwrap();
        let at_house = e.recipe_offers(&m).unwrap().into_iter().find(|o| o.item_id == 900_010).unwrap();
        assert_eq!((at_house.source.as_str(), Some(at_house.price)), ("auction", at_house.auction_price));
        assert!(e.recipe_offers(&m).unwrap().iter().all(|o| o.item_id != 900_013), "on sale nowhere");
        // A merchant sells 900_013 (two left) and, for less than the house,
        // 900_010; another asks Favor for 900_014; a Horde merchant is no
        // help to this house's characters.
        let cheap = at_house.price / 2;
        e.db()
            .upsert_merchant_offers(&[
                offer(4242, 900_013, Some(10_000), None, Some(2), "Alliance"),
                offer(4242, 900_010, Some(cheap), None, None, "Alliance"),
                offer(4343, 900_014, None, Some(120), None, "Alliance"),
                offer(4444, 900_014, Some(1), None, None, "Horde"),
            ])
            .unwrap();
        let place = NotedPlace { key: "npc:4242".into(), kind: "merchant".into(), name: "Supplier 4242 (demo)".into(), npc_id: Some(4242), map_id: 1444, x: 30.0, y: 40.0, zone: "Feralas".into(), at: NOW, ..Default::default() };
        e.db().upsert_places(&[place]).unwrap();
        let offers = e.recipe_offers(&m).unwrap();
        let merchant = offers.iter().find(|o| o.item_id == 900_013).expect("sold by a merchant the addon saw");
        assert_eq!((merchant.source.as_str(), merchant.price, merchant.merchant.as_str(), merchant.merchant_left), ("merchant", 10_000, "Supplier 4242 (demo) (Feralas)", Some(2)));
        assert_eq!(merchant.auction_price, None);
        assert!(merchant.sources[0].starts_with("From a merchant: Supplier 4242 (demo) (Feralas) 1g, 2 left when seen"), "{:?}", merchant.sources);
        assert!(merchant.reason.starts_with("From Supplier 4242 (demo) (Feralas) at 1g: pays for itself in ") || merchant.verdict == "unknown" || merchant.verdict == "bad", "{}", merchant.reason);
        let both = offers.iter().find(|o| o.item_id == 900_010).unwrap();
        assert_eq!((both.source.as_str(), both.price, both.auction_price), ("merchant", cheap, Some(at_house.price)), "the cheaper gold source wins");
        assert!(both.sources.len() == 2 && both.sources[0].starts_with("From a merchant") && both.sources[1].starts_with("At auction"), "{:?}", both.sources);
        let favor = offers.iter().find(|o| o.item_id == 900_014).expect("for Favor");
        assert_eq!((favor.source.as_str(), favor.price, favor.favor, favor.merchant_price), ("favor", 0, Some(120), None), "no gold value for Favor");
        assert!(favor.reason.starts_with("For Favor only: 120 (Supplier 4343 (demo))."), "{}", favor.reason);
        assert!(favor.crafts_to_pay_back.is_none() && favor.payback_tenths.is_none());
        // A trainer's window lists 555_010 for less: nothing to buy.
        let mut skill = e.db().skill_recipes(None).unwrap();
        skill.push(SkillRecipe {
            spell_id: 555_010,
            recipe_id: None,
            name: "Alchemical Starsilk 555010 (test)".into(),
            profession: "alchemy".into(),
            product_id: 0,
            yield_min: 1,
            yield_max: 1,
            reagents: vec![Reagent { item_id: 900_008, quantity: 4 }],
            taught_by: vec![900_010],
            learn: Some(200),
            yellow: 210,
            grey: 230,
            cooldown_secs: None,
        });
        e.db().replace_skill_recipes(&skill, NOW).unwrap();
        let line = TrainerLine { profession: "alchemy".into(), name: "Alchemical Starsilk 555010 (test)".into(), skill: 200, cost: Some(1), product_id: None, level: None, seen_at: NOW };
        e.db().upsert_trainer_lines(&[line]).unwrap();
        let trained = e.recipe_offers(&m).unwrap().into_iter().find(|o| o.item_id == 900_010).unwrap();
        assert_eq!((trained.source.as_str(), trained.price, trained.trainer_skill, trained.trainer_cost), ("trainer", 1, Some(200), Some(1)));
        assert!(trained.sources[0].starts_with("From the trainer: from skill 200, 1c"), "{:?}", trained.sources);
        // What the game client says, as it says it.
        assert_eq!(e.keep_recipe_sources(&[(555_013, "Vendor:  Supplier 4242\n Zone: Feralas".into()), (0, "x".into())]).unwrap(), 1);
        let said = e.recipe_offers(&m).unwrap().into_iter().find(|o| o.item_id == 900_013).unwrap();
        assert_eq!(said.source_text.as_deref(), Some("Vendor: Supplier 4242 Zone: Feralas"));
        assert_eq!(said.sources.last().map(String::as_str), Some("The game says: Vendor: Supplier 4242 Zone: Feralas"));
    }
}
