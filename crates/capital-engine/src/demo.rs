//! Demonstration data: a self-contained, clearly fictional market so the
//! app can be explored without a game account or network. Item ids start at
//! 900 001 and names are invented, so demo data can never be mistaken for
//! real prices.

use std::collections::BTreeMap;

use capital_core::auctions::{aggregate, Listing, MarketSnapshot, SourceKind};
use capital_core::character::{Character, CurrencyAmount, GearPiece, Holding, Location, ProfessionSkill, TalentTree};
use capital_core::duration::FACTION_RATES;
use capital_core::item::{ItemInfo, Quality};
use capital_core::ledger::{EntryKind, LedgerEntry};
use capital_core::market::{House, MarketKey};
use capital_core::recipe::{Reagent, Recipe};
use capital_core::record::{AdviceForecast, AdviceRecord, Outcome, OwnAuctionRecord};
use capital_core::{Timestamp, DAY};
use capital_savedvars::MapPoint;

use crate::{Engine, Result};

struct Rng(u64);
impl Rng {
    fn f(&mut self) -> f64 {
        self.0 = self.0.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        ((self.0 >> 11) as f64) / ((1u64 << 53) as f64)
    }
    fn normal(&mut self) -> f64 {
        let (u1, u2) = (self.f().max(1e-12), self.f());
        (-2.0 * u1.ln()).sqrt() * (2.0 * std::f64::consts::PI * u2).cos()
    }
}

/// (id, name, quality, base price, daily volume, vendor sell)
const ITEMS: &[(u32, &str, Quality, f64, f64, i64)] = &[
    (900_001, "Moonpetal (demo)", Quality::Common, 180.0, 400.0, 10),
    (900_002, "Sunthistle (demo)", Quality::Common, 95.0, 650.0, 5),
    (900_003, "Glass Vial (demo)", Quality::Common, 22.0, 900.0, 1),
    (900_004, "Elixir of Fortitude (demo)", Quality::Common, 1_150.0, 220.0, 100),
    (900_005, "Draught of Clarity (demo)", Quality::Uncommon, 2_600.0, 60.0, 250),
    (900_006, "Ironstone Ore (demo)", Quality::Common, 320.0, 500.0, 25),
    (900_007, "Ironstone Bar (demo)", Quality::Common, 700.0, 380.0, 60),
    (900_008, "Starsilk Cloth (demo)", Quality::Common, 410.0, 300.0, 30),
    (900_009, "Bolt of Starsilk (demo)", Quality::Common, 1_900.0, 140.0, 150),
    (900_010, "Ember Essence (demo)", Quality::Uncommon, 9_800.0, 25.0, 800),
    (900_011, "Transmuted Emberstone (demo)", Quality::Rare, 41_000.0, 8.0, 2_000),
];

/// A stat's name and its points, of a piece of gear.
type GearStats = &'static [(&'static str, f64)];

/// What the demo character wears, as the addon would have read it: slot,
/// id, name, item level, quality, enchanted, how it is worn, its type, its
/// stats. None of it is on sale (worn gear is soulbound).
const WORN: &[(u8, u32, &str, u32, Quality, bool, &str, &str, GearStats)] = &[
    (1, 900_071, "Starsilk Cowl (demo)", 34, Quality::Uncommon, false, "INVTYPE_HEAD", "Cloth", &[("INTELLECT", 5.0), ("STAMINA", 4.0), ("ARMOR", 38.0)]),
    (5, 900_072, "Moonweave Robe (demo)", 38, Quality::Rare, true, "INVTYPE_ROBE", "Cloth", &[("INTELLECT", 9.0), ("SPIRIT", 8.0), ("STAMINA", 5.0), ("ARMOR", 60.0)]),
    (7, 900_073, "Starsilk Leggings (demo)", 36, Quality::Uncommon, false, "INVTYPE_LEGS", "Cloth", &[("INTELLECT", 6.0), ("SPIRIT", 6.0), ("ARMOR", 48.0)]),
    (8, 900_074, "Vale Walker Slippers (demo)", 33, Quality::Uncommon, false, "INVTYPE_FEET", "Cloth", &[("STAMINA", 4.0), ("SPIRIT", 4.0), ("ARMOR", 34.0)]),
    (11, 900_075, "Band of the Quiet Vale (demo)", 35, Quality::Uncommon, false, "INVTYPE_FINGER", "Miscellaneous", &[("INTELLECT", 4.0), ("SPIRIT", 3.0)]),
    (15, 900_076, "Dusk Mantle (demo)", 32, Quality::Common, false, "INVTYPE_CLOAK", "Cloth", &[("STAMINA", 3.0), ("ARMOR", 20.0)]),
    (16, 900_077, "Whisperwind Staff (demo)", 37, Quality::Uncommon, true, "INVTYPE_2HWEAPON", "Staff", &[("INTELLECT", 10.0), ("SPIRIT", 7.0), ("STAMINA", 6.0), ("DAMAGE_PER_SECOND", 28.4)]),
];

/// Gear on sale in the demo's houses, better than what the demo character
/// wears for a healer: id, name, item level, level required, how it is
/// worn, its type, base price, sold a day, its stats as the game shows them.
const GEAR_ON_SALE: &[(u32, &str, u32, u32, &str, &str, f64, f64, GearStats)] = &[
    (900_081, "Emberthread Circlet (demo)", 40, 38, "INVTYPE_HEAD", "Cloth", 38_000.0, 3.0, &[("INTELLECT", 10.0), ("SPIRIT", 7.0), ("STAMINA", 4.0), ("ARMOR", 44.0)]),
    (900_082, "Signet of Still Waters (demo)", 41, 38, "INVTYPE_FINGER", "Miscellaneous", 52_000.0, 2.0, &[("INTELLECT", 6.0), ("SPIRIT", 6.0), ("STAMINA", 3.0)]),
    (900_083, "Moonpetal Treads (demo)", 39, 36, "INVTYPE_FEET", "Cloth", 29_000.0, 4.0, &[("INTELLECT", 5.0), ("SPIRIT", 6.0), ("STAMINA", 4.0), ("ARMOR", 38.0)]),
];

fn gear_stats(stats: GearStats) -> BTreeMap<String, f64> {
    stats.iter().map(|(k, v)| (k.to_string(), *v)).collect()
}

/// The catalogue's line of a demo piece of gear.
fn gear_item(id: u32, name: &str, quality: Quality, item_level: u32, required_level: Option<u32>, equip: &str, kind: &str) -> ItemInfo {
    let mut i = ItemInfo::named(id, name);
    i.quality = Some(quality);
    i.item_level = Some(item_level);
    i.required_level = required_level;
    i.class_name = Some(if kind == "Staff" { "Weapon" } else { "Armor" }.into());
    i.subclass_name = Some(kind.into());
    i.equip_slot = Some(equip.into());
    i
}

/// The demo recipes as the leveling path sees them: thresholds, and a
/// philter the trainer teaches later.
fn skill_recipes() -> Vec<capital_core::leveling::SkillRecipe> {
    let thresholds = [(990_001, 215, 245), (990_002, 245, 290), (990_003, 100, 150), (990_004, 150, 190), (990_005, 275, 285)];
    let mut out: Vec<capital_core::leveling::SkillRecipe> = recipes()
        .into_iter()
        .filter_map(|r| {
            let (_, yellow, grey) = thresholds.iter().find(|t| t.0 == r.spell_id)?;
            Some(capital_core::leveling::SkillRecipe {
                spell_id: r.spell_id,
                recipe_id: None,
                name: r.name,
                profession: r.profession,
                product_id: r.product_id,
                yield_min: r.yield_min,
                yield_max: r.yield_max,
                reagents: r.reagents,
                taught_by: Vec::new(),
                learn: None,
                yellow: *yellow,
                grey: *grey,
                cooldown_secs: r.cooldown_secs,
            })
        })
        .collect();
    out.push(capital_core::leveling::SkillRecipe {
        spell_id: 990_006,
        recipe_id: None,
        name: "Philter of Dawn (demo)".into(),
        profession: "alchemy".into(),
        // An elixir worth a few times its herbs: an ordinary margin for a
        // recipe a trainer teaches.
        product_id: 900_004,
        yield_min: 1,
        yield_max: 1,
        reagents: vec![Reagent { item_id: 900_002, quantity: 3 }, Reagent { item_id: 900_003, quantity: 1 }],
        taught_by: Vec::new(),
        learn: None,
        yellow: 285,
        grey: 320,
        cooldown_secs: None,
    });
    out
}

/// One of the demo character's own auctions at the Alliance house.
struct DemoAuction {
    /// Hours ago it was posted.
    posted: i64,
    item: u32,
    units: u64,
    price: i64,
    /// 8 or 24.
    hours: u32,
    /// How it ended, the units sold and the hours it ran (none: still on
    /// sale).
    end: Option<(Outcome, u64, i64)>,
    /// The sale advice it answered: how soon the app said it would sell.
    advice: Option<&'static str>,
}

const fn auction(posted: i64, item: u32, units: u64, price: i64, hours: u32, end: Option<(Outcome, u64, i64)>, advice: Option<&'static str>) -> DemoAuction {
    DemoAuction { posted, item, units, price, hours, end, advice }
}

const SOLD: Outcome = Outcome::Sold;
const EXPIRED: Outcome = Outcome::Expired;
const CANCELLED: Outcome = Outcome::Cancelled;
const WITHIN_DAY: Option<&str> = Some("within_day");
const TWO_OR_THREE: Option<&str> = Some("two_or_three");

/// Three weeks of the demo character's auctions at 8 and 24 hours: most
/// sold, some in part, a few expired or cancelled, two still on sale (the
/// elixirs on sale are the ones in its holdings); ten of them posted from
/// the app's sale advice.
const OWN_AUCTIONS: &[DemoAuction] = &[
    auction(480, 900_004, 10, 1_150, 24, Some((SOLD, 10, 9)), WITHIN_DAY),
    auction(470, 900_004, 8, 1_150, 8, Some((SOLD, 8, 4)), None),
    auction(456, 900_005, 4, 2_650, 24, Some((SOLD, 4, 20)), None),
    auction(445, 900_005, 3, 2_580, 8, Some((EXPIRED, 0, 8)), None),
    auction(430, 900_009, 5, 1_950, 24, Some((EXPIRED, 0, 24)), None),
    auction(410, 900_004, 12, 1_140, 24, Some((SOLD, 12, 6)), WITHIN_DAY),
    auction(400, 900_004, 6, 1_140, 8, Some((SOLD, 6, 3)), None),
    auction(385, 900_005, 5, 2_600, 24, Some((SOLD, 3, 24)), None),
    auction(372, 900_009, 4, 1_910, 8, Some((EXPIRED, 0, 8)), None),
    auction(360, 900_004, 10, 1_160, 24, Some((SOLD, 10, 11)), None),
    auction(348, 900_004, 8, 1_160, 8, Some((SOLD, 8, 5)), None),
    auction(336, 900_009, 5, 1_880, 24, Some((SOLD, 5, 17)), TWO_OR_THREE),
    auction(310, 900_005, 4, 2_700, 24, Some((EXPIRED, 0, 24)), None),
    auction(300, 900_005, 2, 2_600, 8, Some((SOLD, 2, 6)), None),
    auction(288, 900_004, 15, 1_130, 24, Some((SOLD, 15, 7)), WITHIN_DAY),
    auction(276, 900_004, 6, 1_150, 8, Some((SOLD, 4, 8)), None),
    auction(262, 900_009, 6, 1_900, 24, Some((CANCELLED, 0, 5)), None),
    auction(240, 900_004, 10, 1_150, 24, Some((SOLD, 10, 12)), None),
    auction(230, 900_009, 3, 1_890, 8, Some((EXPIRED, 0, 8)), None),
    auction(214, 900_005, 3, 2_550, 24, Some((SOLD, 3, 15)), TWO_OR_THREE),
    auction(204, 900_004, 8, 1_135, 8, Some((SOLD, 8, 2)), None),
    auction(190, 900_004, 12, 1_145, 24, Some((SOLD, 12, 8)), None),
    auction(178, 900_005, 3, 2_640, 8, Some((CANCELLED, 0, 3)), None),
    auction(166, 900_009, 5, 1_920, 24, Some((SOLD, 2, 24)), None),
    auction(140, 900_004, 10, 1_170, 24, Some((SOLD, 10, 5)), WITHIN_DAY),
    auction(128, 900_004, 6, 1_150, 8, Some((SOLD, 6, 4)), None),
    auction(118, 900_005, 4, 2_620, 24, Some((EXPIRED, 0, 24)), WITHIN_DAY),
    auction(104, 900_009, 4, 1_900, 8, Some((EXPIRED, 0, 8)), None),
    auction(94, 900_004, 12, 1_155, 24, Some((SOLD, 12, 10)), WITHIN_DAY),
    auction(70, 900_009, 4, 1_890, 24, Some((SOLD, 4, 14)), None),
    auction(58, 900_004, 8, 1_145, 8, Some((SOLD, 8, 6)), WITHIN_DAY),
    auction(46, 900_004, 10, 1_150, 24, Some((EXPIRED, 0, 24)), None),
    auction(5, 900_004, 15, 1_190, 24, None, WITHIN_DAY),
    auction(2, 900_005, 2, 2_600, 8, None, None),
];

/// The demo recipes its character crafts in batches from the app's plan:
/// spell, product, crafts in a batch.
const BATCH_RECIPES: [(u32, u32, u32); 3] = [(990_001, 900_004, 20), (990_002, 900_005, 8), (990_005, 900_011, 1)];

/// One of the demo character's batches of crafts, closed: days ago it was
/// made, the recipe (of [`BATCH_RECIPES`]), and where its profit fell in
/// the range it was given, in half-widths of the range on its side
/// (inside within ±1).
const fn batch(days: i64, recipe: usize, at: f64) -> (i64, usize, f64) {
    (days, recipe, at)
}

/// Four weeks of closed batches: 25 of 32 inside the range they were
/// given (four below it, three above), as often as honest ranges do.
const BATCHES: &[(i64, usize, f64)] = &[
    batch(29, 0, 0.3),
    batch(28, 1, -0.5),
    batch(28, 0, 0.8),
    batch(27, 0, -1.4),
    batch(26, 2, 0.1),
    batch(26, 0, 0.6),
    batch(25, 0, -0.2),
    batch(24, 1, 1.3),
    batch(24, 0, -0.7),
    batch(23, 0, 0.4),
    batch(22, 0, -0.9),
    batch(21, 2, 0.2),
    batch(21, 0, -1.2),
    batch(20, 0, 0.7),
    batch(19, 1, -0.3),
    batch(18, 0, 0.9),
    batch(17, 0, 0.0),
    batch(16, 2, -0.6),
    batch(16, 0, 1.5),
    batch(15, 0, 0.5),
    batch(14, 1, -0.4),
    batch(13, 0, -1.6),
    batch(12, 0, 0.3),
    batch(11, 2, 0.8),
    batch(11, 0, -0.1),
    batch(10, 0, -0.8),
    batch(9, 1, 1.2),
    batch(8, 0, 0.6),
    batch(7, 0, -1.1),
    batch(6, 2, 0.2),
    batch(5, 0, -0.5),
    batch(4, 1, 0.4),
];

/// Batches crafted in the last two days whose units are still on sale:
/// days ago, the recipe, units sold so far.
const OPEN_BATCHES: [(i64, usize, u64); 2] = [(2, 1, 3), (1, 0, 12)];

/// The demo's gold goal: 160g, three weeks from the day the demo starts,
/// at 20:00 UTC (the evening in Europe, the afternoon in the Americas: the
/// same date on every clock there).
const GOAL_GOLD: i64 = 1_600_000;
const GOAL_DAYS: i64 = 21;

fn recipes() -> Vec<Recipe> {
    let r = |spell: u32, name: &str, prof: &str, product: u32, reagents: &[(u32, u32)], cd: Option<u32>| Recipe {
        spell_id: spell,
        name: name.into(),
        profession: prof.into(),
        product_id: product,
        yield_min: 1,
        yield_max: 1,
        reagents: reagents.iter().map(|(i, q)| Reagent { item_id: *i, quantity: *q }).collect(),
        recipe_item_id: None,
        taught_by: vec![],
        skill_required: None,
        cooldown_secs: cd,
        aliases: Vec::new(),
    };
    vec![
        r(990_001, "Elixir of Fortitude (demo)", "alchemy", 900_004, &[(900_001, 2), (900_002, 1), (900_003, 1)], None),
        r(990_002, "Draught of Clarity (demo)", "alchemy", 900_005, &[(900_001, 3), (900_002, 4), (900_003, 1)], None),
        r(990_003, "Smelt Ironstone (demo)", "mining", 900_007, &[(900_006, 2)], None),
        r(990_004, "Bolt of Starsilk (demo)", "tailoring", 900_009, &[(900_008, 4)], None),
        r(990_005, "Transmute: Emberstone (demo)", "alchemy", 900_011, &[(900_010, 3), (900_007, 2)], Some(82_800)),
    ]
}

/// How long before the demo starts its ranges were "measured": a real
/// measurement made in the demo (Settings › Data, Measure now) is newer and
/// replaces them with what the demo's own short history gives.
const RANGES_AGE: i64 = 3_600;

/// Invented tables for the ranges of one demo house, in the form a
/// measurement keeps them ([`crate::calibrate`]): price errors drawn around
/// zero with a fixed spread (wider a week ahead, wider still two weeks
/// ahead), plan picks with a fixed spread around the
/// price they counted, margins that fade over two weeks. Nothing here is
/// measured on any real house: it only lets the demo show its ranges. The
/// tables are put through the same tests a measurement puts them through,
/// and ship only when they pass.
fn demo_ranges(market: &MarketKey, seed: u64) -> Vec<(String, f64, i64)> {
    use capital_core::calibration::{MarginPersistence, PersistPair, Pick, PickBands, PriceBands, PriceError, BAND_HORIZONS, PERSIST_DAYS, TWO_WEEK_HORIZON, WEEK_HORIZON};
    use capital_core::outcome::Quantiles3;
    let mut rng = Rng(seed);
    // Price errors: four weeks of decision days, every tier and class.
    let spread = Quantiles3::new(-0.22, 0.0, 0.26);
    let mut errors: Vec<PriceError> = (0..9_000usize)
        .map(|i| {
            let h = BAND_HORIZONS[i % BAND_HORIZONS.len()];
            PriceError { t: i % 28, h, tier: (i % 5) as u8, rel: ((i / 5) % 8) as u8, offer: capital_core::calibration::ANY, dear: false, r: spread.at_z(rng.normal()) }
        })
        .collect();
    // A week ahead, wider, on the decision days with a week after them
    // (its own draws: the tables of one and three days stay as they were).
    let mut week_rng = Rng(seed ^ 0x7DA7_5EED);
    let week_spread = Quantiles3::new(-0.34, 0.0, 0.40);
    errors.extend((0..4_200usize).map(|i| PriceError { t: i % 21, h: WEEK_HORIZON, tier: (i % 5) as u8, rel: ((i / 5) % 8) as u8, offer: capital_core::calibration::ANY, dear: false, r: week_spread.at_z(week_rng.normal()) }));
    // Two weeks ahead, wider again, on the decision days of a longer
    // history as a measurement takes them (nine weeks of decision days with
    // two weeks after each; its own draws).
    let mut two_rng = Rng(seed ^ 0x14DA_75EE);
    let two_spread = Quantiles3::new(-0.42, 0.0, 0.50);
    errors.extend((0..6_300usize).map(|i| PriceError { t: i % 63, h: TWO_WEEK_HORIZON, tier: (i % 5) as u8, rel: ((i / 5) % 8) as u8, offer: capital_core::calibration::ANY, dear: false, r: two_spread.at_z(two_rng.normal()) }));
    let price = PriceBands::test_split(&errors);
    // Plan picks: four weeks, two budgets a day, the demo's products.
    let products: [(u32, i64); 5] = [(900_004, 1_150), (900_005, 2_600), (900_007, 700), (900_009, 1_900), (900_011, 41_000)];
    let mut picks = Vec::new();
    for day in 0..28usize {
        let common = 0.05 * rng.normal();
        for budget in [300 * 10_000, 5_000 * 10_000] {
            for k in 0..20usize {
                let (product, counted) = products[(day + k) % products.len()];
                let units = 5.0 + (k % 6) as f64 * 5.0;
                let revenue = counted as f64 * units;
                let next = counted as f64 * (-0.03 + common + 0.11 * rng.normal()).exp();
                picks.push(Pick {
                    day,
                    budget,
                    product,
                    counted,
                    units,
                    cost: (revenue * 0.72) as i64,
                    deposits: 0,
                    expected: (revenue * 0.23) as i64,
                    next: Some(next.round() as i64),
                    cut_bps: 500,
                });
            }
        }
    }
    let picks = PickBands::measure(&picks, false);
    // Margins: what a recipe that pays today still pays days later.
    let pairs: Vec<PersistPair> = PERSIST_DAYS.iter().flat_map(|h| (0..320).map(move |i| PersistPair { h: *h, ratio: 0.92 - 0.025 * f64::from(*h) + (f64::from(i) / 320.0 - 0.5) * 0.7 })).collect();
    let persistence = MarginPersistence::fit(&pairs);
    let mut rows = price.to_rows(&crate::calibrate::prefix(market, "price"));
    rows.extend(picks.to_rows(&crate::calibrate::prefix(market, "pick")));
    rows.extend(persistence.to_rows(&crate::calibrate::prefix(market, "persist")));
    rows.into_iter().map(|r| (r.key, r.value, r.cases)).collect()
}

/// The id of the demo's own study of a previous raid opening.
pub(crate) const DEMO_PREVIOUS_STUDY: &str = "demo-previous-raids";

/// The study of a raid opening sixteen weeks before the demo starts, in the
/// form the app keeps one ([`crate::event_study`]): invented, said to be the
/// demo's in its titles. The items expected to rise climb to +38 % on the
/// day the raids open and keep +14 % two weeks later; consumables +22 % and
/// +9 %; trade goods +7 % and +2 %; the items expected to fall go down.
fn previous_raid_study(market: &MarketKey, now: Timestamp) -> crate::event_study::EventStudy {
    use crate::event_study::{EventStudy, StudyGroup, EXPECTED_DOWN, EXPECTED_UP, FROM_DAY, TO_DAY};
    let at = (now.div_euclid(DAY) - 16 * 7) * DAY + 23 * 3_600;
    // From the base to `peak` percent on the day of the event, then to
    // `end` two weeks after, a straight line each way.
    let bump = |peak: f64, end: f64| -> Vec<Option<f64>> {
        (FROM_DAY..=TO_DAY).map(|d| Some(if d <= 0 { peak * (d - FROM_DAY) as f64 / -FROM_DAY as f64 } else { peak + (end - peak) * d as f64 / TO_DAY as f64 })).collect()
    };
    let group = |key: &str, items: u32, peak: f64, end: f64| StudyGroup { key: key.into(), items, change: bump(peak, end) };
    EventStudy {
        event_id: DEMO_PREVIOUS_STUDY.into(),
        kind: "raid".into(),
        title_it: "Apertura dei raid precedente (demo)".into(),
        title_en: "Previous raid opening (demo)".into(),
        market: market.id(),
        event_at: at,
        computed_at: at + (TO_DAY + 1) * DAY,
        from_day: FROM_DAY,
        last_day: TO_DAY,
        index: bump(2.0, 0.5),
        groups: vec![group(EXPECTED_UP, 6, 38.0, 14.0), group(EXPECTED_DOWN, 3, -6.0, -11.0), group("consumable", 24, 22.0, 9.0), group("tradeskill", 40, 7.0, 2.0)],
    }
}

impl Engine {
    /// Fills the (empty) database with the demo ([`Engine::seed_demo_data`])
    /// and invented tables for its ranges ([`demo_ranges`]), so that every
    /// page shows its ranges in the demo, as on a house measured for two
    /// weeks. No comparison on paper: invented prices say nothing about
    /// the app's plan against a naive one.
    pub fn seed_demo(&self, now: Timestamp) -> Result<()> {
        self.seed_demo_data(now)?;
        let settings = self.settings()?;
        let alliance = MarketKey::new(settings.region, &settings.ruleset, House::Alliance);
        let mut db = self.db();
        for (i, house) in House::ALL.into_iter().enumerate() {
            let rows = demo_ranges(&alliance.with_house(house), 0x5A_2DE0 + i as u64);
            db.put_calibrations(&rows, now - RANGES_AGE, Some("demo: invented tables, not measured"))?;
        }
        drop(db);
        Ok(())
    }

    /// Fills the (empty) database with three weeks of fictional hourly
    /// market history for the Alliance, Horde and Blackwater houses of the
    /// active ruleset, a demo character as the addon would have read it
    /// (gold, bags, professions, gear, talents, stats), a few pieces of
    /// gear on sale that improve it, ledger and farming points, the
    /// character's own auctions with the advice they answered, its batches
    /// of crafts, its enchanting services and the requests it heard, the
    /// last scan's auctions under a merchant's price, a gold goal and the
    /// study of a previous raid opening. No tables for the ranges: every
    /// page says "first estimate".
    pub(crate) fn seed_demo_data(&self, now: Timestamp) -> Result<()> {
        let settings = self.settings()?;
        let alliance = MarketKey::new(settings.region, &settings.ruleset, House::Alliance);
        let horde = alliance.with_house(House::Horde);
        let mut rng = Rng(0x00A2_E207);
        let items: Vec<ItemInfo> = ITEMS
            .iter()
            .map(|(id, name, q, _, _, vs)| {
                let mut i = ItemInfo::named(*id, *name);
                i.quality = Some(*q);
                i.vendor_sell = Some(*vs);
                i.sold_by_vendor = *id == 900_003;
                i.vendor_buy = (*id == 900_003).then_some(15);
                // Leveled consumables, for the demand forecast.
                i.required_level = match id {
                    900_004 => Some(24),
                    900_005 => Some(36),
                    _ => None,
                };
                i.class_name = Some(if matches!(id, 900_004 | 900_005) { "Consumable" } else { "Tradeskill" }.into());
                i
            })
            .collect();
        // The demo character's gear and the pieces on sale that improve it
        // (the Character page): in the catalogue, the ones on sale with the
        // stats the addon would have read.
        let gear: Vec<ItemInfo> = WORN
            .iter()
            .map(|(_, id, name, ilvl, q, _, equip, kind, _)| gear_item(*id, name, *q, *ilvl, None, equip, kind))
            .chain(GEAR_ON_SALE.iter().map(|(id, name, ilvl, req, equip, kind, _, _, _)| gear_item(*id, name, Quality::Uncommon, *ilvl, Some(*req), equip, kind)))
            .collect();
        let mut db = self.db();
        db.upsert_items(&items, now)?;
        db.upsert_items(&gear, now)?;
        let mut read = crate::import::item_stats(&db)?;
        read.extend(GEAR_ON_SALE.iter().map(|g| (g.0.to_string(), gear_stats(g.8))));
        db.set_setting(crate::import::ITEM_STATS_KEY, &serde_json::to_string(&read).unwrap_or_default())?;
        db.replace_recipes("demo", &recipes(), now)?;
        db.replace_skill_recipes(&skill_recipes(), now)?;

        let hours = 21 * 24;
        let start = (now - hours * 3_600).div_euclid(3_600) * 3_600;
        // Blackwater: fewer goods, a fifth cheaper (its own random sequence,
        // so the two faction houses stay as they were).
        let neutral = alliance.with_house(House::Neutral);
        let mut rng_neutral = Rng(0x00B1_AC4A);
        // The gear on sale has its own random sequence, so the goods' prices
        // stay as they were before it was added.
        let mut rng_gear = Rng(0x006E_A251);
        for (market, level, supply) in [(&alliance, 1.0, 1.0), (&horde, 1.18, 1.0), (&neutral, 0.80, 0.3)] {
            let rng: &mut Rng = if market.house == House::Neutral { &mut rng_neutral } else { &mut rng };
            let mut drift: BTreeMap<u32, f64> = BTreeMap::new();
            for h in 0..=hours {
                let at = start + h * 3_600;
                let hour_of_day = (at.div_euclid(3_600) % 24) as f64;
                let weekday = at.div_euclid(DAY) % 7;
                let mut listings = Vec::new();
                for (id, _, _, base, volume, _) in ITEMS {
                    let d = drift.entry(*id).or_insert(0.0);
                    *d = 0.97 * *d + 0.02 * rng.normal();
                    // Evening peak and a mid-week raid-night bump.
                    let season = 0.06 * (2.0 * std::f64::consts::PI * (hour_of_day - 20.0) / 24.0).cos() + if weekday == 2 { 0.05 } else { 0.0 };
                    let trend = if *id == 900_010 { 0.0004 * h as f64 } else { 0.0 };
                    let price = base * level * (*d + season + trend).exp();
                    let depth = (volume * 0.8 * supply).max(4.0);
                    for k in 0..12 {
                        let p = (price * (1.0 + 0.025 * k as f64 + 0.01 * rng.f())).round() as i64;
                        let q = ((depth / 12.0) * (0.5 + rng.f())).round().max(1.0) as u64;
                        listings.push(Listing { item_id: *id, variant: String::new(), quantity: q, unit_buyout: p.max(1) });
                    }
                    // An occasional bargain listing.
                    if rng.f() < 0.03 {
                        listings.push(Listing { item_id: *id, variant: String::new(), quantity: 3, unit_buyout: (price * 0.55) as i64 });
                    }
                    // Two bargains on sale now at the Alliance house, so the
                    // demo always has some to resell.
                    if h == hours && market.house == House::Alliance && matches!(id, 900_007 | 900_008) {
                        listings.push(Listing { item_id: *id, variant: String::new(), quantity: 6, unit_buyout: (price * 0.6) as i64 });
                    }
                }
                // A few pieces of gear, a handful of auctions each, at steady
                // prices, the same in every house (nothing to carry from
                // one to another: the day's plan stays the goods').
                for (id, _, _, _, _, _, base, _, _) in GEAR_ON_SALE {
                    let price = base * (1.0 + 0.02 * (rng_gear.f() - 0.5));
                    for k in 0..4 {
                        listings.push(Listing { item_id: *id, variant: String::new(), quantity: 1, unit_buyout: (price * (1.0 + 0.06 * k as f64)).round() as i64 });
                    }
                }
                let mut quotes = aggregate(&listings);
                for q in &mut quotes {
                    if let Some((_, _, _, _, v, _)) = ITEMS.iter().find(|x| x.0 == q.item_id) {
                        q.sold_per_day = Some(v * (0.9 + 0.2 * rng.f()));
                    } else if let Some(g) = GEAR_ON_SALE.iter().find(|x| x.0 == q.item_id) {
                        q.sold_per_day = Some(g.7);
                    }
                }
                db.insert_snapshot(&MarketSnapshot { market: market.clone(), source: SourceKind::Demo, taken_at: at, quotes }, at)?;
            }
        }

        let character = Character {
            id: "demo-liraen".into(),
            name: "Liraen (demo)".into(),
            region: alliance.region,
            ruleset: alliance.ruleset.clone(),
            faction: "alliance".into(),
            race: Some("Human".into()),
            class: Some("PRIEST".into()),
            level: 42,
            money: 1_250_000,
            holdings: vec![
                Holding { item_id: 900_001, variant: String::new(), quantity: 64, location: Location::Bags, bound: false, listed_unit_price: None, expires_at: None, listed_house: None, auction_id: None },
                Holding { item_id: 900_002, variant: String::new(), quantity: 40, location: Location::Bags, bound: false, listed_unit_price: None, expires_at: None, listed_house: None, auction_id: None },
                Holding { item_id: 900_003, variant: String::new(), quantity: 20, location: Location::Bank, bound: false, listed_unit_price: None, expires_at: None, listed_house: None, auction_id: None },
                Holding { item_id: 900_010, variant: String::new(), quantity: 6, location: Location::Bank, bound: false, listed_unit_price: None, expires_at: None, listed_house: None, auction_id: None },
                Holding { item_id: 900_004, variant: String::new(), quantity: 15, location: Location::Auctions, bound: false, listed_unit_price: Some(1_190), expires_at: None, listed_house: None, auction_id: None },
            ],
            professions: vec![
                ProfessionSkill { name: "Alchemy".into(), rank: 210, max_rank: 225, not_levelled: false },
                ProfessionSkill { name: "Herbalism".into(), rank: 225, max_rank: 225, not_levelled: false },
            ],
            known_recipes: vec![990_001, 990_002, 990_005],
            profile_recipes: Vec::new(),
            battlenet_id: None,
            cooldowns: Default::default(),
            trainer_reach: Default::default(),
            // Three weeks of gold, every six hours: a fictional climb from
            // 60g to 125g with the ups and downs of trading.
            money_log: (0..=84i64)
                .map(|k| {
                    let t = now - (84 - k) * 6 * 3_600;
                    let trend = 600_000.0 + 650_000.0 * (k as f64 / 84.0);
                    let wave = 45_000.0 * ((k as f64) * 0.7).sin() + 20_000.0 * ((k as f64) * 2.3).cos();
                    (t, (trend + wave).round().min(1_250_000.0) as i64)
                })
                .collect(),
            currencies: vec![CurrencyAmount { id: 3402, name: "Merchant's Favor".into(), quantity: 120 }],
            reputations: vec![],
            observed: [("bags", now - 3_600), ("bank", now - 2 * DAY), ("gear", now - 3_600), ("talents", now - 3_600)].into_iter().map(|(k, at)| (k.to_string(), at)).collect(),
            // What the addon reads at a login: the pieces worn with their
            // stats, the talent trees with their points, the sheet's stats.
            gear: WORN
                .iter()
                .map(|(slot, id, name, ilvl, q, enchanted, _, _, stats)| GearPiece {
                    slot: *slot,
                    item_id: *id,
                    name: Some(name.to_string()),
                    item_level: Some(*ilvl),
                    enchant: enchanted.then_some(990_950),
                    gems: Vec::new(),
                    quality: Some(q.index()),
                    stats: gear_stats(stats),
                })
                .collect(),
            talents: [("Discipline", 12), ("Holy", 21), ("Shadow", 0)].into_iter().map(|(name, points)| TalentTree { name: name.into(), points, talents: Vec::new() }).collect(),
            unspent_talents: Some(0),
            spec: None,
            stats: [("str", 34.0), ("agi", 41.0), ("sta", 112.0), ("int", 148.0), ("spi", 131.0), ("armor", 720.0), ("health", 2_140.0), ("mana", 3_320.0), ("healing", 86.0), ("spellCrit", 6.2)]
                .into_iter()
                .map(|(k, v)| (k.to_string(), v))
                .collect(),
            purchases: Vec::new(),
            sold_waiting: Vec::new(),
            updated_at: now - 3_600,
        };
        db.upsert_character(&character)?;

        let mut ledger = Vec::new();
        for d in 0..20 {
            let at = now - d * DAY - 7_200;
            ledger.push(LedgerEntry {
                id: format!("demo-buy-{d}"),
                at: at - 3_600,
                character_id: character.id.clone(),
                kind: EntryKind::Purchase,
                item_id: Some(900_001),
                item_name: "Moonpetal (demo)".into(),
                quantity: 40,
                amount: -(40 * (170 + (d % 4) * 6)),
                fee: 0,
                counterparty: None,
                note: None,
            });
            let gross = 18 * (1_120 + (d % 5) * 15);
            ledger.push(LedgerEntry {
                id: format!("demo-sale-{d}"),
                at,
                character_id: character.id.clone(),
                kind: EntryKind::Sale,
                item_id: Some(900_004),
                item_name: "Elixir of Fortitude (demo)".into(),
                quantity: 18,
                amount: gross - gross / 20,
                fee: gross / 20,
                counterparty: None,
                note: None,
            });
        }
        db.insert_ledger(&ledger)?;

        // Three weeks of demand profiles: a fictional population whose
        // median level climbs from 22 to 31.
        for market in [&alliance, &horde] {
            for d in 0..=20i64 {
                let at = now - (20 - d) * DAY;
                let mean = 22.0 + 0.45 * d as f64;
                let mut p = BTreeMap::new();
                let mut total = 0.0;
                for (i, (lo, hi)) in capital_core::demand::BRACKETS.iter().enumerate() {
                    let cdf = |x: f64| capital_core::liquidity::normal_cdf((x - mean) / 8.0);
                    let units = 5_000.0 * (cdf(*hi as f64 + 0.5) - cdf(*lo as f64 - 0.5));
                    p.insert(format!("lvl:{i}"), units);
                    total += units;
                }
                p.insert("total".into(), total);
                p.insert("median_level".into(), mean);
                for (kind, share) in [("cloth", 0.31), ("leather", 0.27 + 0.002 * d as f64), ("mail", 0.2), ("plate", 0.22)] {
                    p.insert(format!("armor:{kind}"), total * share);
                }
                db.insert_demand_profile(market, at, &p)?;
            }
        }

        let points: Vec<MapPoint> = [(22.5, 31.0), (35.2, 18.7), (48.9, 27.4), (61.3, 40.2), (55.0, 58.8), (38.4, 63.1), (24.6, 52.9)]
            .iter()
            .enumerate()
            .map(|(i, (x, y))| MapPoint {
                id: format!("demo-{i}"),
                zone: "Whisperwind Vale (demo)".into(),
                map_id: None,
                x: *x,
                y: *y,
                name: "Moonpetal (demo)".into(),
                kind: "herb".into(),
                at: now,
                character_id: Some(character.id.clone()),
            })
            .collect();
        db.upsert_points(&points, "demo")?;
        drop(db);
        self.seed_demo_record(&alliance, &character.id, now)?;
        // The study of a raid opening before this one, the demo's own (no
        // real one exists yet): what an item's chart draws "like last
        // time".
        self.keep_study(&alliance, &previous_raid_study(&alliance, now))?;
        // A small invented world catalogue: where the demo's goods are.
        self.seed_demo_world()?;
        // The demo character's enchanting services and the requests it
        // heard (after the catalogue: a trainer and a formula are there).
        self.seed_demo_services(&character.id, now)?;
        // What the addon's last full scan found under a merchant's price,
        // and the short record before it (the Vendor flipping page): on
        // the Alliance house, the one the demo shows (its settings below).
        self.seed_demo_flips(&alliance, &character.id, now)?;
        // Where bargains come back: some of the demo's goods.
        self.keep_spots(&[&alliance, &horde], &[(900_001, 7), (900_004, 6), (900_002, 5), (900_006, 4), (900_003, 3), (900_005, 2), (900_010, 1)], now)?;
        // Five raid nights of the demo character, the consumables its bags
        // used up in two invented raids.
        let nights: Vec<capital_savedvars::export::RaidNight> = [(18, 3, 1), (15, 2, 1), (11, 3, 0), (8, 4, 2), (4, 3, 1)]
            .iter()
            .map(|(days, elixirs, draughts)| {
                let at = (now - days * DAY).div_euclid(DAY) * DAY + 19 * 3_600;
                let mut used = vec![(900_004, *elixirs)];
                if *draughts > 0 {
                    used.push((900_005, *draughts));
                }
                let mut raids = vec![(990_901, "Emberdeep Halls (demo)".to_string())];
                if *days % 2 == 0 {
                    raids.push((990_902, "Wyrmrest Hollow (demo)".to_string()));
                }
                capital_savedvars::export::RaidNight { character_id: character.id.clone(), started_at: at, ended_at: at + 3 * 3_600, raids, used }
            })
            .collect();
        self.keep_raid_nights(&nights)?;

        let mut s = settings;
        s.house = House::Alliance;
        self.save_settings(&s)?;
        self.watch(&alliance, 900_010, Some(9_000), None, now)?;
        // A fictional goal, kept in the demo's own settings.
        self.set_goal(Some(GOAL_GOLD), Some((now.div_euclid(DAY) + GOAL_DAYS) * DAY + 20 * 3_600))?;
        Ok(())
    }

    /// Vendor flipping in the demo: three of the demo's goods on sale for
    /// less than a merchant pays, as a scan of the house the demo shows
    /// found them as the demo opened (no "scan again" caution, no other
    /// house's note), and a few lines of record (found, bought, sold to a
    /// merchant, one gone before it was bought). The record's sale is not
    /// in the ledger: the demo's accounts stay the ones of its crafts.
    fn seed_demo_flips(&self, market: &MarketKey, character_id: &str, now: Timestamp) -> Result<()> {
        use capital_core::vendor_flip::{EventKind, FlipEvent, Listing as Flip};
        use capital_savedvars::export::{FlipDiag, FlipSnapshot};
        // (item, what a merchant pays for one, the stack, the auctions: units and unit price)
        let found: [(u32, i64, u64, &[(u64, i64)]); 3] = [(900_011, 2_000, 5, &[(2, 1_480)]), (900_010, 800, 10, &[(5, 560), (3, 640)]), (900_009, 150, 20, &[(12, 96)])];
        let at = now;
        let mut snap = FlipSnapshot {
            at,
            market: market.id(),
            build: None,
            gold: 1_250_000,
            reserve: 250_000,
            reserve_pct: 20,
            slots: Some(24),
            diag: FlipDiag { listings: (ITEMS.len() * 12 + GEAR_ON_SALE.len() * 4 + 4) as i64, items: (ITEMS.len() + GEAR_ON_SALE.len()) as i64, priced: ITEMS.len() as i64, unsellable: 0, missing: GEAR_ON_SALE.len() as i64, pending: 0, errors: 0, changed: 0, found: found.len() as i64, withdrawn: 0, seconds: 4 },
            ..FlipSnapshot::default()
        };
        let event = |at: Timestamp, kind: EventKind, item_id: u32, units: u64, cost: i64, profit: i64, revenue: Option<i64>, found_at: Option<Timestamp>, why: Option<&str>| FlipEvent {
            at,
            character_id: Some(character_id.to_string()),
            kind,
            item_id,
            variant: String::new(),
            units,
            cost,
            profit,
            revenue,
            found_at,
            market: Some(market.id()),
            why: why.map(str::to_string),
        };
        // Two days ago: bars bought under the merchant's price and sold to
        // one; yesterday: elixirs found, gone before they were bought.
        let (bars, elixirs) = (now - 2 * DAY - 5_400, now - DAY - 9_000);
        let mut events = vec![
            event(bars, EventKind::Found, 900_007, 20, 760, 440, None, None, None),
            event(bars + 40, EventKind::Bought, 900_007, 20, 760, 440, None, Some(bars), None),
            event(bars + 600, EventKind::Sold, 900_007, 20, 760, 440, Some(1_200), None, None),
            event(elixirs, EventKind::Found, 900_004, 8, 560, 240, None, None, None),
            event(elixirs + 1_800, EventKind::Withdrawn, 900_004, 8, 560, 240, None, Some(elixirs), Some("gone")),
        ];
        for (item, vendor, stack, auctions) in found {
            let (units, cost) = auctions.iter().fold((0, 0), |(n, c), (u, p)| (n + u, c + *u as i64 * p));
            for (u, p) in auctions {
                snap.listings.push(Flip { item_id: item, variant: String::new(), units: *u, buyout: *u as i64 * p });
            }
            snap.prices.insert(format!("{item}|"), vendor);
            snap.states.insert(format!("{item}|"), "live".to_string());
            snap.stacks.insert(item, stack);
            snap.commodities.insert(item, true);
            events.push(event(at, EventKind::Found, item, units, cost, units as i64 * vendor - cost, None, None, None));
        }
        let mut db = self.db();
        db.set_setting(crate::vendor_flip::SNAPSHOT_KEY, &serde_json::to_string(&snap).unwrap_or_default())?;
        db.upsert_flip_events(&events)?;
        Ok(())
    }

    /// The demo character's own record: its auctions and the sale advice
    /// some of them answered, matched as an import of the addon's save
    /// matches them (the Accounting page's record); then its batches of
    /// crafts, closed with what they realised against the range they were
    /// given, and two still on sale.
    fn seed_demo_record(&self, market: &MarketKey, character_id: &str, now: Timestamp) -> Result<()> {
        let h = 3_600;
        let mut rows = Vec::new();
        for (n, a) in OWN_AUCTIONS.iter().enumerate() {
            let posted_at = now - a.posted * h;
            let advice_id = match a.advice {
                Some(speed) => {
                    let within_day = speed == "within_day";
                    let advice = AdviceRecord {
                        id: 0,
                        made_at: posted_at - h,
                        market: market.id(),
                        character_id: character_id.into(),
                        kind: "sell".into(),
                        item_id: a.item,
                        spell_id: 0,
                        quantity: a.units as f64,
                        price: Some(a.price),
                        duration: Some(a.hours),
                        gold: None,
                        forecast: AdviceForecast { p_first: Some(if within_day { 0.8 } else { 0.5 }), hours_p50: Some(if within_day { 8.0 } else { 30.0 }), speed: Some(speed.into()), ..Default::default() },
                        state: "open".into(),
                    };
                    Some(self.log_advice(advice, None)?)
                }
                None => None,
            };
            // The deposit: the faction house's rate for the length, of the
            // merchant's price of every unit.
            let vendor = ITEMS.iter().find(|i| i.0 == a.item).map_or(0, |i| i.5);
            let rate = if a.hours == 8 { FACTION_RATES[1] } else { FACTION_RATES[2] };
            let auction_id = 7_000_000 + n as i64;
            rows.push(OwnAuctionRecord {
                id: format!("{character_id}:{auction_id}"),
                character_id: character_id.into(),
                market: market.id(),
                auction_id: Some(auction_id),
                item_id: a.item,
                quantity: a.units,
                unit_price: a.price,
                duration: a.hours,
                deposit: (rate * vendor as f64 * a.units as f64).round() as i64,
                ahead: None,
                lowest: None,
                posted_at,
                outcome: a.end.map(|e| e.0),
                ended_at: a.end.map(|e| posted_at + e.2 * h),
                sold: a.end.map_or(0, |e| e.1),
                source: a.end.map(|e| if e.0 == CANCELLED { "cancel" } else { "mail" }.into()),
                advice_id,
                previous: None,
            });
        }
        self.db().upsert_own_auctions(&rows)?;
        self.match_outcomes(&capital_savedvars::export::AddonExport::default(), now)?;
        self.seed_demo_batches(market, character_id, now)?;
        // The tuning on these results, worked out as after an import.
        self.recalibrate(now)?;
        Ok(())
    }

    /// The batches of crafts of [`BATCHES`] and [`OPEN_BATCHES`], as the
    /// record keeps them once followed to their auctions: each the advice
    /// with the range it was given (the demo's prices: the product less
    /// the house's cut and the reagents), and what came of it. Written
    /// after the auctions are matched: their auctions are not in the demo.
    fn seed_demo_batches(&self, market: &MarketKey, character_id: &str, now: Timestamp) -> Result<()> {
        use capital_core::record::AdviceOutcome;
        let base = |id: u32| ITEMS.iter().find(|i| i.0 == id).map_or(0.0, |i| i.3);
        let all = recipes();
        // A batch of `crafts` of a recipe: its materials, the profit
        // expected, and the range given (P10, P50, P90).
        let figures = |recipe: usize| {
            let (spell, product, crafts) = BATCH_RECIPES[recipe];
            let r = all.iter().find(|r| r.spell_id == spell).expect("a demo recipe");
            let cost = r.reagents.iter().map(|g| base(g.item_id) * f64::from(g.quantity)).sum::<f64>() * f64::from(crafts);
            let profit = base(product) * 0.95 * f64::from(crafts) - cost;
            (spell, product, crafts, cost.round() as i64, profit, (0.35 * profit, profit, 1.55 * profit))
        };
        let advice = |made_at: Timestamp, recipe: usize| {
            let (spell, product, crafts, cost, profit, (p10, p50, p90)) = figures(recipe);
            AdviceRecord {
                id: 0,
                made_at,
                market: market.id(),
                character_id: character_id.into(),
                kind: "craft".into(),
                item_id: product,
                spell_id: spell,
                quantity: f64::from(crafts),
                price: None,
                duration: None,
                gold: Some(cost),
                forecast: AdviceForecast {
                    profit: Some(profit.round() as i64),
                    p10: Some(p10.round() as i64),
                    p50: Some(p50.round() as i64),
                    p90: Some(p90.round() as i64),
                    cost: Some(cost),
                    units: Some(f64::from(crafts)),
                    ..Default::default()
                },
                state: "open".into(),
            }
        };
        // Made in the evening, closed a day and a half later.
        let evening = |days: i64| (now.div_euclid(DAY) - days) * DAY + 19 * 3_600;
        for (days, recipe, at) in BATCHES {
            let made_at = evening(*days);
            let k = self.log_advice(advice(made_at, *recipe), None)?;
            let (_, _, crafts, _, _, (p10, p50, p90)) = figures(*recipe);
            let half = if *at >= 0.0 { p90 - p50 } else { p50 - p10 };
            let realised = (p50 + at * half).round() as i64;
            let units = u64::from(crafts);
            // Inside or above the range every unit sold; below it a few
            // went back to the merchant.
            let sold = if *at < -1.0 { units - units.div_ceil(4) } else { units };
            let o = AdviceOutcome { advice_id: k, done: f64::from(crafts), posted: units, sold, expired: units - sold, closed_at: Some(made_at + 36 * 3_600), realised: Some(realised), left_units: units - sold, ..Default::default() };
            self.db().set_advice_outcome(&o, "closed", made_at + 36 * 3_600)?;
        }
        for (days, recipe, sold) in OPEN_BATCHES {
            let made_at = evening(days);
            let k = self.log_advice(advice(made_at, recipe), None)?;
            let units = u64::from(BATCH_RECIPES[recipe].2);
            let o = AdviceOutcome { advice_id: k, done: units as f64, posted: units, sold, ..Default::default() };
            self.db().set_advice_outcome(&o, "followed", now - 3_600)?;
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use capital_sources::http::MockClient;

    use crate::Engine;

    const NOW: i64 = 1_796_400_000;

    #[test]
    fn the_demo_has_a_goal_with_odds_and_a_record_with_sentences() {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        e.seed_demo(NOW).unwrap();
        // The goal, with its odds in tenths, its words and when it comes.
        let g = e.goal(NOW).unwrap().expect("the demo's goal");
        assert_eq!(g.odds, "odds", "{g:?}");
        assert!(g.reach_tenths.is_some() && g.reach_word.is_some(), "{g:?}");
        assert!(g.headline.contains(" in 10 · "), "{}", g.headline);
        assert!(g.sentence.starts_with("You reach 160g by "), "{}", g.sentence);
        assert!(g.eta_p50.is_some() && !g.need_text.is_empty());
        assert_eq!(e.goal_log(NOW).unwrap().len(), 1, "the odds of the day kept");
        // The record: the sentences of 30 batches and more, beside what is
        // normal, no alarm; the profit against what was expected; two
        // batches still on sale; no comparison on paper in the demo.
        let t = e.track_record(NOW).unwrap();
        assert_eq!((t.batches, t.batches_inside, t.batches_level.as_str(), t.batches_open), (32, 25, "sentences", 2), "{t:?}");
        assert!(!t.narrow_alarm);
        assert!(t.sentences[0].starts_with("Of your last 32 closed batches, 25 ended inside the range we gave ("), "{:?}", t.sentences);
        assert!(t.sentences.iter().any(|s| s.starts_with("Profit: ")), "{:?}", t.sentences);
        assert_eq!(t.open_text.as_deref(), Some("2 batches are still on sale: not counted."));
        assert_eq!(t.today_line, "So far 25 of 32 batches inside the range. Open the record.");
        assert!(t.paper.is_none());
        // The ranges of the crafts say they were checked on those batches.
        let m = e.active_market().unwrap();
        let plan = e.production_plan(&m, None, None, true).unwrap();
        let own = &plan.outcome.as_ref().expect("the plan's range").own;
        assert_eq!(own.words(false), "checked: 25 of 32 inside the range");
    }

    /// The demo has no empty page: the character was read (gear, talents,
    /// stats, pieces on sale that improve it within its gold) and the last
    /// scan found auctions under a merchant's price.
    #[test]
    fn the_demo_has_a_character_read_and_vendor_flips() {
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        e.seed_demo(NOW).unwrap();
        let m = e.active_market().unwrap();
        let sheet = e.character_sheet(&m, None, None, None, NOW).unwrap().expect("the demo character's sheet");
        assert_eq!((sheet.name.as_str(), sheet.gear_seen_at.is_some(), sheet.worn_stats_known), ("Liraen (demo)", true, true));
        assert_eq!((sheet.role.as_deref(), sheet.spec.as_deref()), (Some("healer"), Some("Holy")), "{:?}", sheet.role_source);
        assert_eq!(sheet.slots.len(), 7);
        assert!(sheet.slots.iter().all(|s| s.name.as_deref().is_some_and(|n| n.ends_with("(demo)")) && s.score.is_some()), "{:?}", sheet.slots);
        let ids: Vec<u32> = sheet.upgrades.iter().map(|u| u.item_id).collect();
        assert_eq!(ids.len(), 3, "{:?}", sheet.upgrades);
        assert!([900_081, 900_082, 900_083].iter().all(|id| ids.contains(id)), "{ids:?}");
        assert!(sheet.upgrades.iter().all(|u| u.within_budget && u.stats_source == "game" && u.score_gain.is_some_and(|g| g > 2.0)), "{:?}", sheet.upgrades);
        assert_eq!(sheet.picks.len(), 3);
        assert!(sheet.wanted.is_empty(), "nothing left to read: {:?}", sheet.wanted);

        let v = e.vendor_flip_view(NOW).unwrap();
        assert!(v.has_data && !v.stale && v.market.as_deref() == Some(m.id().as_str()), "{v:?}");
        assert_eq!(v.opportunities.len(), 3);
        assert!(v.opportunities.iter().all(|o| o.name.ends_with("(demo)") && o.profit > 0 && o.planned_units == o.units), "{:?}", v.opportunities);
        assert!(v.plan_all && v.plan_profit == v.potential_profit && v.plan_profit > 0);
        assert_eq!((v.stats.found, v.stats.bought, v.stats.withdrawn), (5, 1, 1), "{:?}", v.stats);
        assert!(v.held.is_empty(), "what was bought was sold: {:?}", v.held);
        assert!(!v.history.is_empty());
    }

    /// Entered from a player on another house (the apps copy the player's
    /// settings in first), the demo's scan is on the house the demo shows
    /// and made as the demo opens: no other house's note, no "scan again"
    /// caution for the first half hour, then the caution as for any scan.
    #[test]
    fn the_demo_scan_is_of_the_house_shown_and_made_on_entering() {
        use capital_core::market::House;
        let e = Engine::in_memory(Arc::new(MockClient::new())).unwrap();
        let mut s = e.settings().unwrap();
        s.house = House::Horde;
        e.save_settings(&s).unwrap();
        let entered = NOW + 3 * capital_core::DAY + 1_234;
        e.seed_demo(entered).unwrap();
        let shown = e.active_market().unwrap();
        let v = e.vendor_flip_view(entered).unwrap();
        assert_eq!(v.market.as_deref(), Some(shown.id().as_str()), "{v:?}");
        assert_eq!((v.scanned_at, v.stale), (Some(entered), false));
        let fresh = crate::vendor_flip::FRESH_SECS;
        assert!(!e.vendor_flip_view(entered + fresh).unwrap().stale);
        assert!(e.vendor_flip_view(entered + fresh + 1).unwrap().stale);
    }
}
