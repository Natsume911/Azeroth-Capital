//! The price downloads of the Windows app when the network does not answer:
//! every request goes to a proxy of this test's own, which counts it, keeps
//! it waiting while the gate is closed, then refuses it.

use std::io::{BufRead, BufReader, Write};
use std::net::TcpListener;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use capital_desktop::engine::BattleNetCredentials;
use capital_desktop::{Desktop, Host};
use serde_json::json;

struct Offline(PathBuf);

impl Host for Offline {
    fn data_dir(&self) -> PathBuf {
        self.0.clone()
    }
    fn bundled_addon(&self) -> Option<PathBuf> {
        None
    }
    fn credentials(&self) -> Option<BattleNetCredentials> {
        None
    }
    fn save_credentials(&self, _c: &BattleNetCredentials) -> Result<(), String> {
        Ok(())
    }
    fn delete_credentials(&self) {}
    fn channels(&self) -> Vec<String> {
        Vec::new()
    }
    fn save_channels(&self, _urls: &[String]) -> Result<(), String> {
        Ok(())
    }
    fn notify(&self, _title: &str, _body: &str) {}
    fn open_url(&self, _url: &str) -> Result<(), String> {
        Ok(())
    }
}

/// How many requests came, and whether they are answered.
#[derive(Default)]
struct Gate {
    seen: Mutex<(u32, bool)>,
    changed: Condvar,
}

impl Gate {
    fn open(&self, open: bool) {
        self.seen.lock().unwrap().1 = open;
        self.changed.notify_all();
    }

    /// Waits until `n` requests came in all.
    fn wait_for(&self, n: u32) {
        let (seen, _) = self.changed.wait_timeout_while(self.seen.lock().unwrap(), Duration::from_secs(60), |s| s.0 < n).unwrap();
        assert!(seen.0 >= n, "{} requests, {n} awaited", seen.0);
    }

    fn count(&self) -> u32 {
        self.seen.lock().unwrap().0
    }
}

fn refusing_proxy() -> Arc<Gate> {
    let gate = Arc::new(Gate::default());
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    for name in ["NO_PROXY", "no_proxy", "all_proxy", "HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy"] {
        std::env::remove_var(name);
    }
    std::env::set_var("ALL_PROXY", format!("http://{}", listener.local_addr().unwrap()));
    let g = Arc::clone(&gate);
    std::thread::spawn(move || {
        for stream in listener.incoming() {
            let mut stream = stream.unwrap();
            let mut lines = BufReader::new(stream.try_clone().unwrap()).lines();
            let asked = lines.next().and_then(|l| l.ok()).unwrap_or_default();
            while lines.next().is_some_and(|l| l.is_ok_and(|l| !l.is_empty())) {}
            // (What the prices did in the whole world comes from the
            // website, once an hour, before the prices: refused at once and
            // not counted.)
            if !asked.contains("azerothcapital.com") {
                let mut seen = g.seen.lock().unwrap();
                seen.0 += 1;
                g.changed.notify_all();
                drop(g.changed.wait_while(seen, |s| !s.1).unwrap());
            }
            let _ = stream.write_all(b"HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
        }
    });
    gate
}

fn now() -> i64 {
    SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_secs() as i64
}

fn open(dir: &Path) -> Arc<Desktop> {
    Desktop::open(Arc::new(Offline(dir.to_path_buf()))).unwrap()
}

/// (One test: the proxy is the whole process's.)
#[test]
fn a_failed_download_is_tried_again_soon_and_one_asked_meanwhile_runs() {
    let gate = refusing_proxy();
    gate.open(true);

    // The download fails: the next one is five minutes away, not an hour,
    // also when a setting is saved meanwhile.
    let tmp = tempfile::tempdir().unwrap();
    let d = open(tmp.path());
    d.refresh(false);
    // What one failed download asks for (the client may try twice).
    let one = gate.count();
    assert!(one > 0);
    let near = |at: Option<i64>| at.map(|t| (t - now() + 30) / 60);
    assert_eq!(near(d.state().next_refresh_at), Some(5), "after a failure");
    d.save_settings(d.state().settings.unwrap()).unwrap();
    assert_eq!(near(d.state().next_refresh_at), Some(5), "a setting saved does not put it off");
    drop(d);

    // Region, then realm type, changed while the first download runs: the
    // market chosen last is downloaded when that one ends.
    let tmp = tempfile::tempdir().unwrap();
    let d = open(tmp.path());
    let before = gate.count();
    gate.open(false);
    let first = {
        let d = Arc::clone(&d);
        std::thread::spawn(move || d.refresh(false))
    };
    gate.wait_for(before + 1);
    assert!(d.state().busy);
    for (region, ruleset) in [("us", "normal"), ("us", "pvp")] {
        let mut s = d.state().settings.unwrap();
        (s.region, s.ruleset) = (region.into(), ruleset.into());
        d.call("app.save_settings", &json!({ "settings": s })).unwrap();
        d.call("app.refresh", &json!({ "force": false })).unwrap();
    }
    assert_eq!(gate.count(), before + 1, "one at a time");
    gate.open(true);
    first.join().unwrap();
    assert_eq!(gate.count(), before + 2 * one, "one more, for the market chosen last");
    assert!(!d.state().busy);

    // Asked again for the prices being downloaded, without insisting: once
    // is enough.
    let tmp = tempfile::tempdir().unwrap();
    let d = open(tmp.path());
    let before = gate.count();
    gate.open(false);
    let first = {
        let d = Arc::clone(&d);
        std::thread::spawn(move || d.refresh(false))
    };
    gate.wait_for(before + 1);
    let started = Instant::now();
    d.refresh(false);
    assert!(started.elapsed() < Duration::from_secs(5), "it does not wait for the one running");
    gate.open(true);
    first.join().unwrap();
    assert_eq!((gate.count(), d.state().busy), (before + one, false));
}
