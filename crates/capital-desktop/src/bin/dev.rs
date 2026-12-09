//! The window in a browser, for development and tests: serves the built
//! front-end (`desktop/dist`) and answers its calls on `POST /api`, with a
//! data folder of its own and nothing stored in the system.
//!
//!     cargo run -p capital-desktop --features dev-server --bin capital-desktop-dev -- \
//!         --dist desktop/dist --data /tmp/ac-dev --port 4173 [--demo]
//!
//! Listens on 127.0.0.1 only.

use std::io::Read;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

use capital_desktop::engine::BattleNetCredentials;
use capital_desktop::{Desktop, Host};

struct DevHost {
    data: PathBuf,
    addon: Option<PathBuf>,
    credentials: Mutex<Option<BattleNetCredentials>>,
    channels: Mutex<Vec<String>>,
}

impl Host for DevHost {
    fn data_dir(&self) -> PathBuf {
        self.data.clone()
    }
    fn bundled_addon(&self) -> Option<PathBuf> {
        self.addon.clone()
    }
    fn credentials(&self) -> Option<BattleNetCredentials> {
        self.credentials.lock().unwrap().clone()
    }
    fn save_credentials(&self, c: &BattleNetCredentials) -> Result<(), String> {
        *self.credentials.lock().unwrap() = Some(c.clone());
        Ok(())
    }
    fn delete_credentials(&self) {
        *self.credentials.lock().unwrap() = None;
    }
    fn channels(&self) -> Vec<String> {
        self.channels.lock().unwrap().clone()
    }
    fn save_channels(&self, urls: &[String]) -> Result<(), String> {
        *self.channels.lock().unwrap() = urls.to_vec();
        Ok(())
    }
    fn notify(&self, title: &str, body: &str) {
        eprintln!("[notification] {title}: {body}");
    }
    fn open_url(&self, url: &str) -> Result<(), String> {
        eprintln!("[open] {url}");
        Ok(())
    }
    /// The folder in `AC_DEV_FOLDER`, standing in for the picker.
    fn pick_folder(&self, _title: &str, _start: Option<&Path>) -> Option<PathBuf> {
        std::env::var_os("AC_DEV_FOLDER").map(PathBuf::from)
    }
    /// Saves into the data folder, standing in for the dialog.
    fn pick_save_file(&self, suggested: &str) -> Option<PathBuf> {
        Some(self.data.join(suggested))
    }
}

fn content_type(path: &Path) -> &'static str {
    match path.extension().and_then(|e| e.to_str()).unwrap_or("") {
        "html" => "text/html; charset=utf-8",
        "js" => "text/javascript; charset=utf-8",
        "css" => "text/css; charset=utf-8",
        "svg" => "image/svg+xml",
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "woff2" => "font/woff2",
        "ttf" => "font/ttf",
        "json" => "application/json",
        _ => "application/octet-stream",
    }
}

fn main() {
    let mut args = std::env::args().skip(1);
    let (mut dist, mut data, mut port, mut demo, mut addon) = (PathBuf::from("desktop/dist"), std::env::temp_dir().join("azeroth-capital-dev"), 4173u16, false, None);
    while let Some(a) = args.next() {
        match a.as_str() {
            "--dist" => dist = PathBuf::from(args.next().expect("--dist PATH")),
            "--data" => data = PathBuf::from(args.next().expect("--data PATH")),
            "--port" => port = args.next().and_then(|p| p.parse().ok()).expect("--port N"),
            "--addon" => addon = Some(PathBuf::from(args.next().expect("--addon PATH"))),
            "--demo" => demo = true,
            other => panic!("unknown argument {other}"),
        }
    }
    let host = Arc::new(DevHost { data, addon, credentials: Mutex::new(None), channels: Mutex::new(Vec::new()) });
    let desktop = Desktop::open(host).expect("open");
    desktop.start(demo);
    let server = tiny_http::Server::http(("127.0.0.1", port)).expect("listen");
    eprintln!("http://127.0.0.1:{port}/");
    for mut req in server.incoming_requests() {
        let desktop = Arc::clone(&desktop);
        let dist = dist.clone();
        std::thread::spawn(move || {
            let url = req.url().split('?').next().unwrap_or("/").to_string();
            if req.method() == &tiny_http::Method::Post && url == "/api" {
                let mut body = String::new();
                let _ = req.as_reader().take(16 << 20).read_to_string(&mut body);
                let v: serde_json::Value = serde_json::from_str(&body).unwrap_or_default();
                let method = v.get("method").and_then(|m| m.as_str()).unwrap_or("");
                let args = v.get("args").cloned().unwrap_or(serde_json::Value::Null);
                let out = match desktop.call(method, &args) {
                    Ok(value) => serde_json::json!({ "ok": value }),
                    Err(e) => serde_json::json!({ "error": e }),
                };
                let resp = tiny_http::Response::from_string(out.to_string()).with_header("Content-Type: application/json".parse::<tiny_http::Header>().unwrap());
                let _ = req.respond(resp);
                return;
            }
            let rel = url.trim_start_matches('/');
            let mut path = dist.join(if rel.is_empty() { "index.html" } else { rel });
            if rel.contains("..") || !path.is_file() {
                path = dist.join("index.html");
            }
            match std::fs::read(&path) {
                Ok(bytes) => {
                    let resp = tiny_http::Response::from_data(bytes).with_header(format!("Content-Type: {}", content_type(&path)).parse::<tiny_http::Header>().unwrap());
                    let _ = req.respond(resp);
                }
                Err(_) => {
                    let _ = req.respond(tiny_http::Response::from_string("not found").with_status_code(404));
                }
            }
        });
    }
}
