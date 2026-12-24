//! What was worked out from the database, kept while the database stays as it
//! is: a page of the app asks for the same price book, the same items and
//! the same trades a dozen times, and each was read from the disk again
//! (tens of thousands of rows). Nothing here goes by time: one row written,
//! by this connection or by another program, and everything kept is dropped.

use std::any::Any;
use std::collections::HashMap;
use std::sync::Arc;
use std::time::{Duration, Instant};

use crate::{Store, StoreError};

/// Results kept at most; past it, the one asked longest ago goes.
const MOST: usize = 48;

#[derive(Default)]
pub(crate) struct Kept {
    /// The database's version the values belong to ([`Store::version`]).
    version: Option<(u64, i64)>,
    values: HashMap<String, (u64, Arc<dyn Any + Send + Sync>)>,
    /// Counts the reads: which value was asked last.
    turn: u64,
    /// When something was last asked.
    asked: Option<Instant>,
}

impl Store {
    /// Moves with every row written: the rows this connection changed since
    /// it was opened, and SQLite's own count of the commits of others.
    pub fn version(&self) -> Result<(u64, i64), StoreError> {
        let others: i64 = self.conn.prepare_cached("PRAGMA data_version")?.query_row([], |r| r.get(0))?;
        Ok((self.conn.total_changes().wrapping_sub(self.aside.get()), others))
    }

    /// [`Store::set_setting`] for what an answer notes about itself (the
    /// plan just shown): what is kept stays. Only for a value nothing kept
    /// has to be worked out again for.
    pub fn set_setting_aside(&self, key: &str, value: &str) -> Result<(), StoreError> {
        let before = self.conn.total_changes();
        self.set_setting(key, value)?;
        self.aside.set(self.aside.get().wrapping_add(self.conn.total_changes() - before));
        Ok(())
    }

    /// `work()`'s result, kept under `key` until the database changes. The
    /// key names everything the result rests on that is not in the database
    /// (a market, a setting passed by, a time). Shared: read only. An error is
    /// not kept, nor what is worked out inside a transaction (undone, it
    /// would leave no trace in the version).
    pub fn kept<T, E>(&self, key: &str, work: impl FnOnce() -> Result<T, E>) -> Result<Arc<T>, E>
    where
        T: Any + Send + Sync,
        E: From<StoreError>,
    {
        if !self.conn.is_autocommit() {
            return work().map(Arc::new);
        }
        let version = self.version()?;
        {
            let mut kept = self.kept.borrow_mut();
            if kept.version != Some(version) {
                kept.values.clear();
                kept.version = Some(version);
            }
            kept.asked = Some(Instant::now());
            kept.turn += 1;
            let turn = kept.turn;
            if let Some((asked, value)) = kept.values.get_mut(key) {
                if let Ok(value) = value.clone().downcast::<T>() {
                    *asked = turn;
                    return Ok(value);
                }
            }
        }
        // (Not borrowed meanwhile: the work may keep results of its own.)
        let value = Arc::new(work()?);
        if self.version()? == version {
            let mut kept = self.kept.borrow_mut();
            if kept.values.len() >= MOST && !kept.values.contains_key(key) {
                if let Some(oldest) = kept.values.iter().min_by_key(|(_, (asked, _))| *asked).map(|(k, _)| k.clone()) {
                    kept.values.remove(&oldest);
                }
            }
            let turn = kept.turn;
            kept.values.insert(key.to_owned(), (turn, value.clone()));
        }
        Ok(value)
    }

    /// Frees what is kept, SQLite's pages with it.
    pub fn forget_kept(&self) {
        self.kept.replace(Kept::default());
        self.conn.execute_batch("PRAGMA shrink_memory").ok();
    }

    /// Whether something is kept that nobody asked for in `idle`.
    pub fn kept_idle(&self, idle: Duration) -> bool {
        self.kept.borrow().asked.is_some_and(|t| t.elapsed() >= idle)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::Cell;

    fn asked(store: &Store, key: &str, times: &Cell<u32>) -> i64 {
        let work = || -> Result<i64, StoreError> {
            times.set(times.get() + 1);
            Ok(store.setting("n")?.and_then(|v| v.parse().ok()).unwrap_or(0))
        };
        *store.kept(key, work).unwrap()
    }

    #[test]
    fn a_result_is_kept_until_a_row_is_written() {
        let store = Store::open_in_memory().unwrap();
        let times = Cell::new(0);
        store.set_setting("n", "1").unwrap();
        assert_eq!((asked(&store, "a", &times), asked(&store, "a", &times), times.get()), (1, 1, 1));
        // Another key is another result; a write anywhere drops both.
        assert_eq!((asked(&store, "b", &times), times.get()), (1, 2));
        store.set_setting("n", "2").unwrap();
        assert_eq!((asked(&store, "a", &times), asked(&store, "b", &times), times.get()), (2, 2, 4));
        store.set_setting("other", "x").unwrap();
        assert_eq!((asked(&store, "a", &times), times.get()), (2, 5));
        // The same value again is no change, nor is a note set aside.
        store.set_setting("other", "x").unwrap();
        store.set_setting_aside("note", "y").unwrap();
        assert_eq!(store.setting("note").unwrap().as_deref(), Some("y"));
        assert_eq!((asked(&store, "a", &times), times.get()), (2, 5));
        store.set_setting("other", "z").unwrap();
        assert_eq!((asked(&store, "a", &times), times.get()), (2, 6));
        assert!(store.kept_idle(Duration::ZERO) && !store.kept_idle(Duration::from_secs(600)));
        store.forget_kept();
        assert!(!store.kept_idle(Duration::ZERO), "nothing kept, nothing to free");
        assert_eq!((asked(&store, "a", &times), times.get()), (2, 7));
    }

    #[test]
    fn what_another_program_writes_is_seen() {
        let dir = std::env::temp_dir().join(format!("ac-kept-{}", std::process::id()));
        let path = dir.join("capital.sqlite");
        let store = Store::open(&path).unwrap();
        let times = Cell::new(0);
        assert_eq!((asked(&store, "a", &times), asked(&store, "a", &times), times.get()), (0, 0, 1));
        Store::open(&path).unwrap().set_setting("n", "7").unwrap();
        assert_eq!((asked(&store, "a", &times), times.get()), (7, 2));
        drop(store);
        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn an_error_and_a_transaction_keep_nothing() {
        let store = Store::open_in_memory().unwrap();
        let times = Cell::new(0);
        let fails = || -> Result<i64, StoreError> { Err(StoreError::Invalid("no".into())) };
        assert!(store.kept("a", fails).is_err());
        assert_eq!((asked(&store, "a", &times), times.get()), (0, 1));
        // Written, read and undone: what was read is not what stands.
        store.forget_kept();
        store.conn.execute_batch("BEGIN").unwrap();
        store.set_setting("n", "9").unwrap();
        assert_eq!(asked(&store, "a", &times), 9);
        store.conn.execute_batch("ROLLBACK").unwrap();
        assert_eq!(asked(&store, "a", &times), 0);
    }

    #[test]
    fn no_more_than_a_few_are_kept_the_last_asked_ones() {
        let store = Store::open_in_memory().unwrap();
        let times = Cell::new(0);
        for k in 0..MOST {
            asked(&store, &k.to_string(), &times);
        }
        asked(&store, "0", &times);
        assert_eq!(times.get() as usize, MOST);
        asked(&store, "one more", &times);
        assert_eq!(store.kept.borrow().values.len(), MOST);
        let before = times.get();
        asked(&store, "0", &times);
        assert_eq!(times.get(), before, "asked a moment ago: still kept");
        asked(&store, "1", &times);
        assert_eq!(times.get(), before + 1, "the one asked longest ago went");
    }
}
