//! User settings, stored as one JSON document in the `settings` table.
//! Unknown or missing fields fall back to defaults, so older and newer
//! versions of the app can share a database.

use serde::{Deserialize, Serialize};

use capital_core::crafting::CraftingParams;
use capital_core::fees::FeeSchedule;
use capital_core::market::{ruleset, House, MarketKey, Region};
use capital_core::pricing::SellStrategy;
use capital_sources::houses::HouseMap;

use crate::{Engine, EngineError, Result};

const KEY: &str = "settings.v1";

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum SourcePreference {
    /// Umbral Market (volumes and history at once); Blizzard only by choice.
    #[default]
    Auto,
    Blizzard,
    Umbral,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Settings {
    pub region: Region,
    pub ruleset: String,
    pub house: House,
    pub source: SourcePreference,
    pub sell_strategy: SellStrategy,
    pub crafting: CraftingParams,
    /// Fraction of gold always kept in reserve by the planner.
    pub planner_reserve: f64,
    /// Share of daily volume the planner and flips target.
    pub market_share: f64,
    pub planner_max_crafts: u32,
    pub flip_min_discount: f64,
    pub flip_min_sold_per_day: f64,
    /// What the score of a trade between houses is made of (proportions:
    /// they are brought to add up to 1 where they are used).
    pub cross_weights: capital_core::cross::Weights,
    pub fees_faction: FeeSchedule,
    pub fees_neutral: FeeSchedule,
    pub house_map: HouseMap,
    /// `_forever_` folder of the game installation.
    pub wow_path: Option<String>,
    /// Minimum minutes between two downloads of the same house.
    pub refresh_interval_minutes: u32,
    /// Days of market history kept. Defaults to 30 for every source: data
    /// from the community feeds is derived from the Blizzard API, whose
    /// terms cap retention at 30 days.
    pub history_days: u32,
    pub notifications: bool,
    /// The language spoken: `it`, `en` or a language with a catalogue
    /// (`crate::i18n::languages`). With `language_auto`, the system's,
    /// worked out again on every read (`Engine::settings`).
    pub language: String,
    /// The language follows the system's (the pickers' `auto`). Settings
    /// saved before it read as false: their language stays as chosen.
    #[serde(default)]
    pub language_auto: bool,
    /// Whether the user acknowledged the data-source terms (shown once).
    pub terms_acknowledged: bool,
    /// How many times a day the player comes back to the auction house (1,
    /// 2 or 3 and more), the length of an auction is worked out with: a
    /// simple choice, used until the addon has measured enough days of
    /// play (`Engine::sessions_per_day`). 0: not chosen (once a day).
    pub sessions_per_day: u32,
    /// How much the plan weighs its worst cases: `auto` (decided by the
    /// app: the mean, while the profiles have not passed their test),
    /// `prudent`, `balanced` or `bold`. A choice, never a number.
    pub risk_profile: String,
    /// How much time today's plan may take, once the addon has measured
    /// the player's sessions: `short`, `usual` or `long` (the quarter,
    /// middle and three quarters of the sessions measured).
    pub time_choice: String,
    /// The player's gold goal (copper) and its deadline (Unix time, the end
    /// of the chosen day): the player's own target, typed in the app.
    /// `None`: no goal.
    pub goal_gold: Option<i64>,
    pub goal_deadline: Option<i64>,
    /// Sales measured per house by auctionhouse.tk.gg (and its hourly
    /// prices in the history's gaps): on by default; off forgets what it
    /// brought.
    pub tk_sales: bool,
    /// Items the player asked never to be offered ("Never this item" on
    /// the next move): out of Today's plan and of the addon's lists, until
    /// allowed again.
    pub excluded_items: Vec<u32>,
    /// Next moves skipped for the day ("Skip for today"): `<line key>@<UTC
    /// day number>`, only today's kept.
    pub skipped_moves: Vec<String>,
    /// How much the pages show ([`DETAIL_MODES`]): `simple`, the default for
    /// everyone (Today as plain cards: what to do, what it costs, what it
    /// should bring, when it sells, how far to trust it), or `advanced`
    /// (every figure: the range, the return, the sales a day, the units on
    /// sale, the chance of selling within a day, the evidence). One engine,
    /// two levels of detail; settings saved before it read as `simple`.
    pub detail_mode: String,
}

/// The values of [`Settings::risk_profile`].
pub const RISK_PROFILES: [&str; 4] = ["auto", "prudent", "balanced", "bold"];
/// The values of [`Settings::time_choice`].
pub const TIME_CHOICES: [&str; 3] = ["short", "usual", "long"];
/// The values of [`Settings::detail_mode`], the default first.
pub const DETAIL_MODES: [&str; 2] = ["simple", "advanced"];

impl Default for Settings {
    fn default() -> Self {
        Settings {
            region: Region::Eu,
            ruleset: ruleset::NORMAL.to_string(),
            house: House::Alliance,
            source: SourcePreference::Auto,
            sell_strategy: SellStrategy::Conservative,
            crafting: CraftingParams::default(),
            planner_reserve: 0.25,
            market_share: 0.10,
            planner_max_crafts: 50,
            flip_min_discount: 0.20,
            flip_min_sold_per_day: 5.0,
            cross_weights: capital_core::cross::Weights::default(),
            fees_faction: FeeSchedule::FACTION,
            fees_neutral: FeeSchedule::NEUTRAL,
            house_map: HouseMap::default(),
            wow_path: None,
            refresh_interval_minutes: 60,
            history_days: 30,
            notifications: true,
            // A first launch takes the system's language (`Engine::settings`);
            // the welcome screen sets the one chosen.
            language: "en".into(),
            language_auto: false,
            terms_acknowledged: false,
            sessions_per_day: 0,
            risk_profile: "auto".into(),
            time_choice: "usual".into(),
            goal_gold: None,
            goal_deadline: None,
            tk_sales: true,
            excluded_items: Vec::new(),
            skipped_moves: Vec::new(),
            detail_mode: DETAIL_MODES[0].into(),
        }
    }
}

/// The language of a locale name as the systems write it (`it_IT.UTF-8`,
/// `it-IT`, `it`, `en_US`, `C`): the language when the engine speaks it
/// (Italian, English, a catalogue's), else `en`.
pub fn language_of_locale(name: &str) -> &'static str {
    crate::i18n::language_of_locale(name)
}

/// The system's language, for the settings of a first launch and for
/// `auto`: the language when the engine speaks it, else `en`. The app's
/// word first (`crate::i18n::set_system_language`: the Mac app reads the
/// system's preferred languages); on Windows the user's interface language;
/// on the other systems the first of `LC_ALL`, `LC_MESSAGES`, `LANG` and
/// `LANGUAGE` that is set (a Mac app without them speaks English until the
/// welcome screen, where the Mac app shows the system's own). Always `en`
/// in this crate's tests, whose texts are English.
pub fn system_language() -> &'static str {
    if cfg!(test) {
        return "en";
    }
    if let Some(l) = crate::i18n::system_language_set() {
        return l;
    }
    #[cfg(windows)]
    {
        #[link(name = "kernel32")]
        extern "system" {
            fn GetUserDefaultUILanguage() -> u16;
        }
        // SAFETY: the call takes no argument and only returns the user's
        // interface language (a LANGID).
        let id = unsafe { GetUserDefaultUILanguage() };
        // The primary language is the low ten bits, the region the high six.
        let code = match (id & 0x3ff, id >> 10) {
            (0x10, _) => "it",
            (0x07, _) => "de",
            (0x0c, _) => "fr",
            (0x0a, _) => "es",
            (0x16, _) => "pt",
            (0x19, _) => "ru",
            (0x12, _) => "ko",
            // Chinese: Taiwan, Hong Kong and Macao write it traditional.
            (0x04, 0x01 | 0x03 | 0x05) => "zh-TW",
            (0x04, _) => "zh-CN",
            _ => "en",
        };
        let code = language_of_locale(code);
        if code != "en" {
            return code;
        }
    }
    for var in ["LC_ALL", "LC_MESSAGES", "LANG", "LANGUAGE"] {
        if let Ok(v) = std::env::var(var) {
            if !v.trim().is_empty() {
                return language_of_locale(&v);
            }
        }
    }
    "en"
}

impl Settings {
    /// Whether a recipe may be offered: it neither makes nor asks for an
    /// item the player never wants offered (`excluded_items`).
    pub(crate) fn may_offer(&self, product: u32, reagents: &[capital_core::recipe::Reagent]) -> bool {
        !self.excluded_items.iter().any(|i| product == *i || reagents.iter().any(|g| g.item_id == *i))
    }

    /// The settings of a first launch: the defaults in the system's
    /// language (an Italian player does not land in English).
    pub fn first_launch() -> Settings {
        Settings { language: system_language().into(), ..Settings::default() }
    }

    /// The language as the pickers show it: `auto` or the language chosen.
    pub fn language_choice(&self) -> &str {
        if self.language_auto {
            "auto"
        } else {
            &self.language
        }
    }

    /// Chooses the language: `auto` follows the system's.
    pub fn set_language(&mut self, choice: &str) {
        self.language_auto = choice == "auto";
        self.language = if self.language_auto { system_language().to_string() } else { choice.to_string() };
    }

    pub fn market(&self) -> MarketKey {
        MarketKey::new(self.region, &self.ruleset, self.house)
    }

    pub fn fees_for(&self, house: House) -> FeeSchedule {
        match house {
            House::Neutral => self.fees_neutral.clone(),
            _ => self.fees_faction.clone(),
        }
    }

    /// Rejects values that would make the analytics meaningless.
    pub fn validate(&self) -> Result<()> {
        let frac = |v: f64, name: &str| {
            if v.is_finite() && (0.0..=1.0).contains(&v) {
                Ok(())
            } else {
                Err(EngineError::Invalid(format!("{name} must be between 0 and 1")))
            }
        };
        frac(self.planner_reserve, "planner reserve")?;
        frac(self.market_share, "market share")?;
        frac(self.flip_min_discount, "flip discount")?;
        frac(self.crafting.market_share, "crafting market share")?;
        let w = &self.cross_weights;
        if [w.margin, w.daily_return, w.liquidity, w.confidence, w.time, w.stability, w.room].iter().any(|x| !x.is_finite() || *x < 0.0) {
            return Err(EngineError::Invalid("the weights of the opportunity score must be zero or more".into()));
        }
        for f in [&self.fees_faction, &self.fees_neutral] {
            if f.cut_bps > 5_000 || f.deposit_bps.iter().any(|d| *d > 100_000) || f.duration_hours.iter().any(|h| *h == 0 || *h > 72) {
                return Err(EngineError::Invalid("auction house fees out of range".into()));
            }
        }
        if ruleset::normalize(&self.ruleset).is_empty() {
            return Err(EngineError::Invalid("ruleset is empty".into()));
        }
        if !(15..=24 * 60).contains(&self.refresh_interval_minutes) {
            return Err(EngineError::Invalid("refresh interval must be between 15 minutes and 24 hours".into()));
        }
        if !(7..=400).contains(&self.history_days) {
            return Err(EngineError::Invalid("history must be kept between 7 and 400 days".into()));
        }
        if self.sessions_per_day > 3 {
            return Err(EngineError::Invalid("sessions a day must be 1, 2 or 3 (or 0: not chosen)".into()));
        }
        if !crate::i18n::is_language(&self.language) {
            return Err(EngineError::Invalid(format!("language must be one of {} (or auto)", crate::i18n::languages().join(", "))));
        }
        if !RISK_PROFILES.contains(&self.risk_profile.as_str()) {
            return Err(EngineError::Invalid("the risk profile must be auto, prudent, balanced or bold".into()));
        }
        if !TIME_CHOICES.contains(&self.time_choice.as_str()) {
            return Err(EngineError::Invalid("the time choice must be short, usual or long".into()));
        }
        if self.goal_gold.is_some_and(|g| g <= 0) || self.goal_deadline.is_some_and(|d| d <= 0) {
            return Err(EngineError::Invalid("the gold goal and its deadline must be positive".into()));
        }
        if !DETAIL_MODES.contains(&self.detail_mode.as_str()) {
            return Err(EngineError::Invalid("the level of detail must be simple or advanced".into()));
        }
        Ok(())
    }

    /// Whether the pages show every figure (`advanced`) or the plain
    /// cards (`simple`, also for any value not known).
    pub fn advanced(&self) -> bool {
        self.detail_mode == "advanced"
    }

    /// The risk profile the plan uses, and whether it was chosen (`false`:
    /// `auto`, decided by the app). `auto` is the mean: the prudent profile
    /// has not passed its test, so the goal's odds do not choose a profile
    /// yet, and the app never takes more risk than the mean to catch up.
    pub fn risk(&self) -> (capital_core::allocate::Risk, bool) {
        match capital_core::allocate::Risk::parse(&self.risk_profile) {
            Some(r) => (r, true),
            None => (capital_core::allocate::Risk::Bold, false),
        }
    }
}

impl Engine {
    pub fn settings(&self) -> Result<Settings> {
        let mut s = match self.db().setting(KEY)? {
            Some(json) => serde_json::from_str(&json).unwrap_or_else(|_| Settings::first_launch()),
            None => Settings::first_launch(),
        };
        // `auto`: the system's language now (it may have changed).
        if s.language_auto {
            s.language = system_language().to_string();
        }
        // (While the addon's data is worked out: the game's choice.)
        if let Some(l) = crate::i18n::spoken() {
            s.language = l;
        }
        Ok(s)
    }

    pub fn save_settings(&self, settings: &Settings) -> Result<()> {
        settings.validate()?;
        let mut s = settings.clone();
        s.ruleset = ruleset::normalize(&s.ruleset);
        let json = serde_json::to_string(&s).map_err(|e| EngineError::Invalid(e.to_string()))?;
        let was_on = self.settings()?.tk_sales;
        let mut db = self.db();
        db.set_setting(KEY, &json)?;
        // The measured sales turned off: what they brought goes.
        if was_on && !s.tk_sales {
            db.forget_tk()?;
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_first_launch_speaks_the_systems_language() {
        // German is English until the engine has a German catalogue.
        let de = if crate::i18n::is_language("de") { "de" } else { "en" };
        for (name, lang) in [("it_IT.UTF-8", "it"), ("it-IT", "it"), ("it", "it"), ("IT_ch", "it"), ("en_US.UTF-8", "en"), ("de_DE", de), ("C", "en"), ("C.UTF-8", "en"), ("", "en")] {
            assert_eq!(language_of_locale(name), lang, "{name}");
        }
        // Tests read English texts whatever the machine's locale.
        assert_eq!(system_language(), "en");
        let first = Settings::first_launch();
        assert_eq!(first, Settings { language: first.language.clone(), ..Settings::default() });
        assert!(!first.terms_acknowledged, "the welcome screen still shows");
        assert_eq!(first.detail_mode, "simple", "a new install starts simple");
    }

    #[test]
    fn settings_saved_before_the_level_of_detail_read_as_simple() {
        // A settings document written by 0.14.0: every field but the level
        // of detail, which came after it.
        let mut old = serde_json::to_value(Settings { language: "it".into(), risk_profile: "prudent".into(), ..Settings::default() }).unwrap();
        old.as_object_mut().unwrap().remove("detail_mode");
        let read: Settings = serde_json::from_value(old).unwrap();
        assert_eq!(read.detail_mode, "simple");
        assert!(!read.advanced());
        assert_eq!((read.language.as_str(), read.risk_profile.as_str()), ("it", "prudent"), "the rest is kept");
        // Through the engine, as an existing install reads it.
        let e = Engine::in_memory(std::sync::Arc::new(capital_sources::http::MockClient::new())).unwrap();
        let mut stored = serde_json::to_value(Settings { terms_acknowledged: true, ..Settings::default() }).unwrap();
        stored.as_object_mut().unwrap().remove("detail_mode");
        e.db().set_setting(KEY, &stored.to_string()).unwrap();
        let s = e.settings().unwrap();
        assert!(s.terms_acknowledged && s.detail_mode == "simple");
        // Advanced is kept; anything else is refused.
        e.save_settings(&Settings { detail_mode: "advanced".into(), ..s.clone() }).unwrap();
        assert!(e.settings().unwrap().advanced());
        assert!(e.save_settings(&Settings { detail_mode: "expert".into(), ..s }).is_err());
    }

    #[test]
    fn languages_old_and_new() {
        // Settings saved before `auto` existed read as they were.
        let mut old = serde_json::to_value(Settings { language: "it".into(), ..Settings::default() }).unwrap();
        old.as_object_mut().unwrap().remove("language_auto");
        let s: Settings = serde_json::from_value(old).unwrap();
        assert_eq!((s.language.as_str(), s.language_auto, s.language_choice()), ("it", false, "it"));
        assert!(s.validate().is_ok());
        assert!(Settings { language: "en".into(), ..Settings::default() }.validate().is_ok());
        // `auto`: the system's language, kept as a choice.
        let mut a = s.clone();
        a.set_language("auto");
        assert_eq!((a.language.as_str(), a.language_auto, a.language_choice()), ("en", true, "auto"));
        assert!(a.validate().is_ok());
        a.set_language("it");
        assert_eq!((a.language.as_str(), a.language_auto, a.language_choice()), ("it", false, "it"));
        // A language the engine does not speak (no catalogue), the
        // pseudo-locale and `auto` stored as a language are refused.
        for bad in ["tlh", "xx", "auto", ""] {
            assert!(Settings { language: bad.into(), ..Settings::default() }.validate().is_err(), "{bad}");
        }
    }
}
