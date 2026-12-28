//! Answers several pages (or parts of one) ask for at once: the day's plan is
//! asked by Today, by the raid week's stock and by the goal, each time worked
//! out from the start. An answer is worked out once and shared while the
//! database stays as it is ([`capital_store::Store::version`]) and for the
//! minute it was asked in; who asks while it is being worked out waits for it
//! instead of starting another.

use std::any::Any;
use std::collections::HashMap;
use std::sync::{Arc, Mutex, MutexGuard};

use capital_core::Timestamp;

use crate::{Engine, Result};

type Slot = Arc<Mutex<Option<Arc<dyn Any + Send + Sync>>>>;

/// Answers kept at most; past it, those nobody is waiting for go.
const MOST: usize = 32;

#[derive(Default)]
pub(crate) struct Answers {
    /// The database's version the answers belong to.
    version: Option<(u64, i64)>,
    slots: HashMap<String, Slot>,
}

fn hold<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    // (A panic while working leaves the slot empty: safe to reuse.)
    m.lock().unwrap_or_else(|p| p.into_inner())
}

impl Engine {
    /// Frees what is kept for the pages when none has asked in `idle`: the
    /// app goes back to a few megabytes while the player plays. Never waits
    /// for work under way.
    pub fn rest(&self, idle: std::time::Duration) {
        let Ok(db) = self.store.try_lock() else { return };
        if db.kept_idle(idle) {
            db.forget_kept();
            drop(db);
            *hold(&self.answers) = Answers::default();
        }
    }

    /// `work()`'s answer, shared as the [module](self) says. The key names all
    /// it rests on beside the database and the time: the kind of answer, the
    /// market, the character, the settings when they are not the stored ones.
    /// Never called with the database held, and never from within the work of
    /// the same key.
    pub(crate) fn shared<T: Any + Send + Sync>(&self, key: &str, now: Timestamp, work: impl FnOnce() -> Result<T>) -> Result<Arc<T>> {
        let version = self.db().version()?;
        let slot = {
            let mut answers = hold(&self.answers);
            if answers.version != Some(version) {
                answers.slots.clear();
                answers.version = Some(version);
            }
            if answers.slots.len() >= MOST {
                answers.slots.retain(|_, s| Arc::strong_count(s) > 1);
            }
            answers.slots.entry(format!("{}|{}|{key}", now.div_euclid(60), crate::i18n::spoken().unwrap_or_default())).or_default().clone()
        };
        let mut held = hold(&slot);
        if let Some(answer) = held.clone().and_then(|a| a.downcast::<T>().ok()) {
            return Ok(answer);
        }
        let answer = Arc::new(work()?);
        // Written meanwhile: right for who asked, not for who asks next.
        if self.db().version()? == version {
            *held = Some(answer.clone());
        }
        Ok(answer)
    }
}

#[cfg(test)]
mod tests {
    use std::sync::atomic::{AtomicU32, Ordering};
    use std::time::Duration;

    use super::*;

    const NOW: Timestamp = 1_796_400_000;

    fn demo() -> Engine {
        let e = Engine::in_memory(Arc::new(capital_sources::http::MockClient::new())).unwrap();
        e.seed_demo(NOW).unwrap();
        e
    }

    /// What the pages show, as they would write it.
    fn shown(e: &Engine, now: Timestamp) -> Vec<(&'static str, serde_json::Value)> {
        let m = e.active_market().unwrap();
        let who = e.planning_character(&m, None).unwrap().map(|c| c.id);
        let id = who.as_deref();
        let v = |x: serde_json::Result<serde_json::Value>| x.unwrap();
        let mut plan = e.today(&m, id, now).unwrap();
        // (Whether the plan is the one of before depends on having asked.)
        plan.kept_previous = false;
        vec![
            ("today", v(serde_json::to_value(plan))),
            ("reset", v(serde_json::to_value(e.reset_stock(&m, now).unwrap()))),
            ("events", v(serde_json::to_value(e.upcoming_events(&m, now).unwrap()))),
            ("houses", v(serde_json::to_value(e.cross_market(&m, id, now).unwrap()))),
            ("trading", v(serde_json::to_value(e.trading(&m, None, now).unwrap()))),
            ("dashboard", v(serde_json::to_value(e.dashboard(&m, now).unwrap()))),
            ("trend", v(serde_json::to_value(e.market_trend(&m, now).unwrap()))),
            ("stock", v(serde_json::to_value(e.stock_advice(&m, now).unwrap()))),
            ("auctions", v(serde_json::to_value(e.own_auctions(now).unwrap()))),
        ]
    }

    fn forget(e: &Engine) {
        *hold(&e.answers) = Answers::default();
        e.db().forget_kept();
    }

    fn same(e: &Engine, now: Timestamp, after: &str) -> Vec<(&'static str, serde_json::Value)> {
        let kept = shown(e, now);
        forget(e);
        for ((page, kept), (_, fresh)) in kept.iter().zip(shown(e, now)) {
            assert_eq!(*kept, fresh, "{page} after {after}");
        }
        kept
    }

    #[test]
    fn what_is_shared_is_what_would_be_worked_out_again() {
        let e = demo();
        let m = e.active_market().unwrap();
        let first = same(&e, NOW, "the start");
        // Asked again, all of it kept, and in the next minutes.
        assert_eq!(first.len(), same(&e, NOW, "asking again").len());
        same(&e, NOW + 60, "a minute");
        same(&e, NOW + 7_200, "two hours");

        // Every kind of write is seen at once.
        let item = e.today(&m, None, NOW).unwrap().lines[0].item_id;
        e.set_item_excluded(item, true).unwrap();
        let after = same(&e, NOW, "an item excluded");
        assert_ne!(first[0].1, after[0].1, "the item left the plan");
        assert!(!e.today(&m, None, NOW).unwrap().lines.iter().any(|l| l.item_id == item));
        e.set_item_excluded(item, false).unwrap();
        same(&e, NOW + 1, "the item back");

        let mut s = e.settings().unwrap();
        s.language = if s.language == "en" { "it".into() } else { "en".into() };
        s.language_auto = false;
        e.save_settings(&s).unwrap();
        same(&e, NOW, "another language");
        s.sell_strategy = capital_core::pricing::SellStrategy::MarketValue;
        s.market_share = 0.9;
        s.planner_reserve = 0.0;
        e.save_settings(&s).unwrap();
        same(&e, NOW, "other rules");

        let mut c = e.characters().unwrap().remove(0);
        c.money += 5_000_000;
        c.holdings.clear();
        e.db().upsert_character(&c).unwrap();
        same(&e, NOW, "a character's gold and bags");

        let mut snap = e.db().latest_snapshot(&m).unwrap().unwrap();
        snap.taken_at += 60;
        for q in snap.quotes.iter_mut() {
            (q.min_buyout, q.market_value) = (q.min_buyout * 3, q.market_value * 3);
        }
        let dear = e.trading(&m, None, NOW + 120).unwrap();
        e.db().insert_snapshot(&snap, NOW + 90).unwrap();
        same(&e, NOW + 120, "new prices");
        assert_ne!(dear, e.trading(&m, None, NOW + 120).unwrap());
    }

    #[test]
    fn at_rest_nothing_is_kept() {
        let e = demo();
        let m = e.active_market().unwrap();
        let first = e.today(&m, None, NOW).unwrap();
        e.rest(Duration::from_secs(600));
        assert!(!hold(&e.answers).slots.is_empty(), "asked a moment ago");
        e.rest(Duration::ZERO);
        assert!(hold(&e.answers).slots.is_empty() && !e.db().kept_idle(Duration::ZERO));
        assert_eq!(e.today(&m, None, NOW).unwrap(), first);
    }

    #[test]
    fn today_opened_again_still_says_why() {
        let e = demo();
        let m = e.active_market().unwrap();
        let why = |p: &crate::today::TodayPlan| {
            (p.lines.iter().map(|l| (l.key.clone(), l.why.clone())).collect::<Vec<_>>(), p.left_out.iter().map(|l| (l.name.clone(), l.why.clone())).collect::<Vec<_>>())
        };
        // Little gold: not everything fits.
        for mut c in e.characters().unwrap() {
            c.money = 40_000;
            e.db().upsert_character(&c).unwrap();
        }
        let first = e.today(&m, None, NOW).unwrap();
        assert!(!first.left_out.is_empty() && !first.lines.is_empty(), "{:?}", first.lines.len());
        for later in [0, 60, 600] {
            let again = e.today(&m, None, NOW + later).unwrap();
            assert_eq!(why(&again), why(&first), "{later} s later");
            assert!(!again.kept_previous, "the same plan is not an old one kept");
        }
    }

    #[test]
    fn who_asks_while_it_is_worked_out_waits_for_it() {
        let e = demo();
        let times = AtomicU32::new(0);
        std::thread::scope(|s| {
            for _ in 0..4 {
                s.spawn(|| {
                    let work = || {
                        times.fetch_add(1, Ordering::SeqCst);
                        std::thread::sleep(Duration::from_millis(80));
                        Ok(7_u32)
                    };
                    assert_eq!(*e.shared("slow", NOW, work).unwrap(), 7);
                });
            }
        });
        assert_eq!(times.load(Ordering::SeqCst), 1);
        // The next minute asks again; a write in the middle keeps nothing.
        e.shared("slow", NOW + 60, || Ok(times.fetch_add(1, Ordering::SeqCst))).unwrap();
        assert_eq!(times.load(Ordering::SeqCst), 2);
        let writes = || {
            e.db().set_setting("x", &times.fetch_add(1, Ordering::SeqCst).to_string())?;
            Ok(())
        };
        e.shared("writes", NOW, writes).unwrap();
        e.shared("writes", NOW, writes).unwrap();
        assert_eq!(times.load(Ordering::SeqCst), 4);
        // A failure, or a panic, is not an answer.
        assert!(e.shared::<u32>("fails", NOW, || Err(crate::EngineError::Invalid("no".into()))).is_err());
        assert!(std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| e.shared::<u32>("fails", NOW, || panic!("no")))).is_err());
        assert_eq!(*e.shared("fails", NOW, || Ok(1_u32)).unwrap(), 1);
    }
}
