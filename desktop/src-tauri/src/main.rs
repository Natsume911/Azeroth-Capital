//! Azeroth Capital for Windows: the window (WebView2), the icon in the
//! notification area, start with Windows, credentials in Windows'
//! Credential Manager, notifications, and the app layer of
//! `capital-desktop` doing the work in the background.
//!
//! Arguments: `--minimized` (started with Windows: no window, only the
//! icon), `--demo` (the fictional demo market), `--page NAME` (open on a
//! page, `trading`, or a section's first tab, `wealth`), `--window WxH`
//! (window size; screenshots).

#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

use capital_desktop::engine::{BattleNetCredentials, LaunchCheckInfo};
use capital_desktop::shell::{Notice, TrayWords};
use capital_desktop::{start_installer, ApiError, Desktop, Host};
use tauri::menu::{Menu, MenuItem, PredefinedMenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{AppHandle, Manager, WebviewUrl, WebviewWindowBuilder, WindowEvent};
use tauri_plugin_autostart::{MacosLauncher, ManagerExt as _};
use tauri_plugin_dialog::{DialogExt, MessageDialogButtons, MessageDialogKind};
use tauri_plugin_notification::NotificationExt;
use tauri_plugin_opener::OpenerExt;

/// Where credentials live in Windows' Credential Manager.
const SERVICE: &str = "Azeroth Capital";
/// The release file the app updates from (and goes back with).
const INSTALLER: &str = "AzerothCapital-Windows-Setup.exe";

struct TauriHost {
    app: AppHandle,
    data: PathBuf,
    addon: Option<PathBuf>,
}

fn secret(user: &str) -> Option<String> {
    keyring::Entry::new(SERVICE, user).ok()?.get_password().ok()
}

fn set_secret(user: &str, value: &str) -> Result<(), String> {
    keyring::Entry::new(SERVICE, user).and_then(|e| e.set_password(value)).map_err(|e| e.to_string())
}

fn delete_secret(user: &str) {
    if let Ok(e) = keyring::Entry::new(SERVICE, user) {
        let _ = e.delete_credential();
    }
}

impl Host for TauriHost {
    fn data_dir(&self) -> PathBuf {
        self.data.clone()
    }

    fn bundled_addon(&self) -> Option<PathBuf> {
        self.addon.clone()
    }

    fn credentials(&self) -> Option<BattleNetCredentials> {
        let v: serde_json::Value = serde_json::from_str(&secret("battlenet")?).ok()?;
        Some(BattleNetCredentials { client_id: v.get("id")?.as_str()?.to_string(), client_secret: v.get("secret")?.as_str()?.to_string() })
    }

    fn save_credentials(&self, c: &BattleNetCredentials) -> Result<(), String> {
        set_secret("battlenet", &serde_json::json!({ "id": c.client_id, "secret": c.client_secret }).to_string())
    }

    fn delete_credentials(&self) {
        delete_secret("battlenet");
    }

    fn channels(&self) -> Vec<String> {
        secret("channels").and_then(|t| serde_json::from_str(&t).ok()).unwrap_or_default()
    }

    fn save_channels(&self, urls: &[String]) -> Result<(), String> {
        if urls.is_empty() {
            delete_secret("channels");
            return Ok(());
        }
        set_secret("channels", &serde_json::to_string(urls).unwrap_or_default())
    }

    fn notify(&self, title: &str, body: &str) {
        let _ = self.app.notification().builder().title(title).body(body).show();
    }

    fn open_url(&self, url: &str) -> Result<(), String> {
        self.app.opener().open_url(url, None::<&str>).map_err(|e| e.to_string())
    }

    fn open_path(&self, path: &Path) -> Result<(), String> {
        self.app.opener().open_path(path.to_string_lossy(), None::<&str>).map_err(|e| e.to_string())
    }

    fn autostart(&self) -> Option<bool> {
        self.app.autolaunch().is_enabled().ok()
    }

    fn set_autostart(&self, on: bool) -> Result<(), String> {
        let a = self.app.autolaunch();
        if on { a.enable() } else { a.disable() }.map_err(|e| e.to_string())
    }

    fn pick_folder(&self, title: &str, start: Option<&Path>) -> Option<PathBuf> {
        let mut d = self.app.dialog().file().set_title(title);
        if let Some(s) = start {
            d = d.set_directory(s);
        }
        d.blocking_pick_folder()?.into_path().ok()
    }

    fn pick_save_file(&self, suggested: &str) -> Option<PathBuf> {
        let ext = Path::new(suggested).extension().and_then(|e| e.to_str()).unwrap_or("csv").to_string();
        self.app.dialog().file().set_file_name(suggested).add_filter(ext.to_uppercase(), &[ext.as_str()]).blocking_save_file()?.into_path().ok()
    }

    fn installer_name(&self) -> Option<&'static str> {
        cfg!(windows).then_some(INSTALLER)
    }

    fn run_installer(&self, path: &Path) -> Result<(), String> {
        start_installer(path)?;
        self.app.exit(0);
        Ok(())
    }

    fn changed(&self) {
        // (Queued, not waited for: whoever changed the state goes on.)
        let app = self.app.clone();
        let _ = self.app.run_on_main_thread(move || {
            if let (Some(desktop), Some(tray)) = (app.try_state::<Arc<Desktop>>(), app.try_state::<Tray>()) {
                tray.show(&app, desktop.tray_words());
            }
        });
    }

    fn platform(&self) -> &'static str {
        std::env::consts::OS
    }
}

/// The icon in the notification area: its menu's lines, and the words they
/// show now.
struct Tray {
    open: MenuItem<tauri::Wry>,
    refresh: MenuItem<tauri::Wry>,
    quit: MenuItem<tauri::Wry>,
    shown: Mutex<TrayWords>,
}

impl Tray {
    /// Sets the words that changed: another language, older prices, new
    /// data for the addon. (On the main thread.)
    fn show(&self, app: &AppHandle, words: TrayWords) {
        let mut shown = self.shown.lock().unwrap();
        if *shown == words {
            return;
        }
        let _ = self.open.set_text(&words.open);
        let _ = self.refresh.set_text(&words.refresh);
        let _ = self.quit.set_text(&words.quit);
        if let Some(icon) = app.tray_by_id("main") {
            let _ = icon.set_tooltip(Some(&words.tooltip));
        }
        *shown = words;
    }
}

fn show_notice(app: &AppHandle, n: Notice) {
    let _ = app.notification().builder().title(n.title).body(n.body).show();
}

/// A call from the window, made off the main thread (calls may download,
/// or wait for a dialog).
#[tauri::command]
async fn api(state: tauri::State<'_, Arc<Desktop>>, method: String, args: serde_json::Value) -> Result<serde_json::Value, ApiError> {
    let desktop = Arc::clone(state.inner());
    tauri::async_runtime::spawn_blocking(move || desktop.call(&method, &args)).await.map_err(|e| ApiError::invalid(e.to_string()))?
}

/// The companion (`capital.exe sync`, from the zip) does the same work in
/// the background: once the app is installed, its start-up shortcut goes and
/// a running copy stops, so the two never sync the same game at once. Its
/// data is the app's own (`%APPDATA%\AzerothCapital`). True when it was there.
#[cfg(windows)]
fn retire_companion() -> bool {
    use std::os::windows::process::CommandExt;
    let Some(appdata) = std::env::var_os("APPDATA") else { return false };
    let link = PathBuf::from(appdata).join(r"Microsoft\Windows\Start Menu\Programs\Startup\Azeroth Capital sync.lnk");
    if !link.exists() {
        return false;
    }
    let _ = std::fs::remove_file(&link);
    if let Some(local) = std::env::var_os("LOCALAPPDATA") {
        // Only the companion's own capital.exe, never another program of
        // that name.
        let exe = PathBuf::from(local).join(r"AzerothCapital\capital.exe").display().to_string().replace('\'', "''");
        let script = format!("Get-Process -Name 'capital' -ErrorAction SilentlyContinue | Where-Object {{ $_.Path -eq '{exe}' }} | Stop-Process -Force -ErrorAction SilentlyContinue");
        let _ = std::process::Command::new("powershell").args(["-NoProfile", "-NonInteractive", "-Command", &script]).creation_flags(0x0800_0000).status();
    }
    true
}

#[cfg(not(windows))]
fn retire_companion() -> bool {
    false
}

/// How the app was started (its arguments).
#[derive(Clone)]
struct Launch {
    minimized: bool,
    demo: bool,
    page: Option<String>,
    size: Option<(f64, f64)>,
}

/// Opens the data, starts the work and shows the window and the icon in
/// the notification area: everything after the launch check.
fn open_app(handle: &AppHandle, data: PathBuf, check: Option<LaunchCheckInfo>, launch: Launch) -> tauri::Result<()> {
    let demo = launch.demo;
    // Data a newer version left (the way back did not set it back): the
    // copy this version reads is offered before anything opens.
    if !demo {
        if let Some(offer) = capital_desktop::newer_data_offer(&data) {
            ask_about_newer_data(handle, offer, data, check, launch);
            return Ok(());
        }
    }
    let addon = handle.path().resource_dir().ok().map(|d| d.join("Addon").join("AzerothCapital")).filter(|p| p.join("AzerothCapital.toc").is_file());
    let host = Arc::new(TauriHost { app: handle.clone(), data, addon });
    let retired = !demo && retire_companion();
    // Data that cannot be opened (an update of it that failed is put
    // back first, and the message says so): said in a window of its
    // own, then the app ends, rather than starting on broken data.
    let desktop = match Desktop::open(Arc::clone(&host) as Arc<dyn capital_desktop::Host>) {
        Ok(d) => d,
        Err(e) => {
            if let Some(offer) = (!demo).then(|| capital_desktop::damaged_data_offer(&host.data, &e)).flatten() {
                ask_about_damaged_data(handle, offer, host.data.clone(), check, launch);
                return Ok(());
            }
            let exit = handle.clone();
            handle.dialog().message(e.message).title("Azeroth Capital").kind(MessageDialogKind::Error).show(move |_| exit.exit(1));
            return Ok(());
        }
    };
    desktop.start(demo);
    if let Some(check) = &check {
        desktop.launched(check);
    }
    if retired {
        show_notice(handle, desktop.companion_retired());
    }
    handle.manage(Arc::clone(&desktop));

    let url = match &launch.page {
        Some(p) => format!("index.html?page={p}"),
        None => "index.html".to_string(),
    };
    let (w, h) = launch.size.unwrap_or((1400.0, 880.0));
    let mut window = WebviewWindowBuilder::new(handle, "main", WebviewUrl::App(url.into()))
        .title("Azeroth Capital")
        .inner_size(w, h)
        // (A 1080p screen at 200 % leaves about 470 lines to a window.)
        .min_inner_size(900.0, 440.0)
        .center()
        .visible(!launch.minimized);
    // Never larger than the screen less the taskbar: on a 1366 × 768 laptop,
    // or a 1080p one at 125 %, the title bar with its buttons opened above
    // the screen's top edge. (A size asked for, for pictures, stays as it is.)
    if launch.size.is_none() {
        window = window.prevent_overflow();
    }
    window.build()?;

    // The icon in the notification area: open, refresh, quit.
    let words = desktop.tray_words();
    let open = MenuItem::with_id(handle, "open", &words.open, true, None::<&str>)?;
    let refresh = MenuItem::with_id(handle, "refresh", &words.refresh, true, None::<&str>)?;
    let quit = MenuItem::with_id(handle, "quit", &words.quit, true, None::<&str>)?;
    let menu = Menu::with_items(handle, &[&open, &refresh, &PredefinedMenuItem::separator(handle)?, &quit])?;
    let icon = tauri::image::Image::from_bytes(include_bytes!("../icons/tray.png"))?;
    let tray_desktop = Arc::clone(&desktop);
    TrayIconBuilder::with_id("main")
        .icon(icon)
        .tooltip(&words.tooltip)
        .menu(&menu)
        .show_menu_on_left_click(false)
        .on_menu_event(move |app, event| match event.id.as_ref() {
            "open" => show_main(app),
            "refresh" => {
                let d = Arc::clone(&tray_desktop);
                std::thread::spawn(move || d.refresh(true));
            }
            "quit" => {
                tray_desktop.stop();
                app.exit(0);
            }
            _ => {}
        })
        .on_tray_icon_event(|tray, event| {
            if let TrayIconEvent::Click { button: MouseButton::Left, button_state: MouseButtonState::Up, .. } = event {
                show_main(tray.app_handle());
            }
        })
        .build(handle)?;
    handle.manage(Tray { open, refresh, quit, shown: Mutex::new(words) });
    Ok(())
}

/// The data is from a newer version: put back the newest copy this
/// version reads (the data as it is stays in a copy) and open, or quit.
fn ask_about_newer_data(handle: &AppHandle, offer: capital_desktop::NewerDataOffer, data: PathBuf, check: Option<LaunchCheckInfo>, launch: Launch) {
    let h = handle.clone();
    let dialog = handle.dialog().message(offer.message).title(offer.title).kind(MessageDialogKind::Warning);
    let Some(copy) = offer.copy else {
        dialog.buttons(MessageDialogButtons::OkCustom(offer.quit)).show(move |_| h.exit(1));
        return;
    };
    dialog.buttons(MessageDialogButtons::OkCancelCustom(offer.put_back, offer.quit)).show(move |put_back| {
        if !put_back {
            h.exit(1);
            return;
        }
        match capital_desktop::put_back_readable_copy(&data, &copy) {
            Ok(()) => {
                let _ = open_app(&h, data, check, launch);
            }
            Err(message) => {
                let exit = h.clone();
                h.dialog().message(message).title("Azeroth Capital").kind(MessageDialogKind::Error).show(move |_| exit.exit(1));
            }
        }
    });
}

/// The data's file is damaged and does not open: the newest whole copy goes
/// in its place (or empty data, without one) if the player says so, then the
/// app opens; else it ends. Settings, where copies are put back, cannot open
/// without the data.
fn ask_about_damaged_data(handle: &AppHandle, offer: capital_desktop::NewerDataOffer, data: PathBuf, check: Option<LaunchCheckInfo>, launch: Launch) {
    let h = handle.clone();
    let buttons = MessageDialogButtons::OkCancelCustom(offer.put_back, offer.quit);
    handle.dialog().message(offer.message).title(offer.title).kind(MessageDialogKind::Warning).buttons(buttons).show(move |yes| {
        if !yes {
            h.exit(1);
            return;
        }
        match capital_desktop::replace_damaged_data(&data, offer.copy.as_deref()) {
            Ok(()) => {
                let _ = open_app(&h, data, check, launch);
            }
            Err(message) => {
                let exit = h.clone();
                h.dialog().message(message).title("Azeroth Capital").kind(MessageDialogKind::Error).show(move |_| exit.exit(1));
            }
        }
    });
}

/// Two launches in a row of this version did not finish starting (see
/// `capital_engine::rollback`): before anything opens, the question. Going
/// back gets the previous version's installer (kept, or downloaded and
/// checked against its release's list), sets the data back when that
/// version cannot read it, starts the installer and ends; starting anyway
/// opens the app as usual. A way back that fails is said, then the app
/// opens.
fn ask_to_go_back(handle: &AppHandle, offer: capital_desktop::LaunchOffer, data: PathBuf, check: Option<LaunchCheckInfo>, launch: Launch) {
    let h = handle.clone();
    handle
        .dialog()
        .message(offer.message)
        .title(offer.title)
        .kind(MessageDialogKind::Warning)
        .buttons(MessageDialogButtons::OkCancelCustom(offer.go_back, offer.start_anyway))
        .show(move |go_back| {
            if !go_back {
                let _ = open_app(&h, data, check, launch);
                return;
            }
            // A download may take a while: off the dialog's thread.
            std::thread::spawn(move || match capital_desktop::go_back_at_launch(&data, INSTALLER) {
                Ok(installer) => match start_installer(&installer) {
                    Ok(()) => h.exit(0),
                    Err(e) => {
                        let again = h.clone();
                        h.dialog().message(e).title("Azeroth Capital").kind(MessageDialogKind::Error).show(move |_| {
                            let _ = open_app(&again, data, check, launch);
                        });
                    }
                },
                Err(message) => {
                    let again = h.clone();
                    h.dialog().message(message).title("Azeroth Capital").kind(MessageDialogKind::Error).show(move |_| {
                        let _ = open_app(&again, data, check, launch);
                    });
                }
            });
        });
}

fn show_main(app: &AppHandle) {
    if let Some(w) = app.get_webview_window("main") {
        let _ = w.show();
        let _ = w.unminimize();
        let _ = w.set_focus();
    }
}

fn arg_value(args: &[String], name: &str) -> Option<String> {
    args.iter().position(|a| a == name).and_then(|i| args.get(i + 1)).cloned()
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let minimized = args.iter().any(|a| a == "--minimized");
    let demo = args.iter().any(|a| a == "--demo");
    let page = arg_value(&args, "--page").filter(|p| p.len() <= 20 && p.chars().all(|c| c.is_ascii_lowercase()));
    let size = arg_value(&args, "--window").and_then(|s| {
        let (w, h) = s.split_once('x')?;
        Some((w.parse::<f64>().ok()?.clamp(800.0, 4000.0), h.parse::<f64>().ok()?.clamp(560.0, 3000.0)))
    });

    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| show_main(app)))
        .plugin(tauri_plugin_autostart::init(MacosLauncher::LaunchAgent, Some(vec!["--minimized"])))
        .plugin(tauri_plugin_notification::init())
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_opener::init())
        .invoke_handler(tauri::generate_handler![api])
        .setup(move |app| {
            let handle = app.handle().clone();
            // The same folder as the companion's, so its data carries over:
            // %APPDATA%\AzerothCapital.
            let data = app.path().data_dir()?.join("AzerothCapital");
            let launch = Launch { minimized, demo, page: page.clone(), size };
            // This launch is noted before anything opens: an update that
            // fails to start twice in a row is offered the way back here.
            let check = if demo { None } else { capital_desktop::launch_check(&data) };
            let offer = if cfg!(windows) { check.as_ref().and_then(capital_desktop::launch_offer) } else { None };
            match offer {
                Some(offer) => ask_to_go_back(&handle, offer, data, check, launch),
                None => open_app(&handle, data, check, launch)?,
            }
            Ok(())
        })
        .on_window_event(|window, event| {
            // Closing the window keeps the app in the notification area,
            // where it keeps prices and the addon up to date; Quit ends it.
            if let WindowEvent::CloseRequested { api, .. } = event {
                api.prevent_close();
                let _ = window.hide();
                let app = window.app_handle();
                if let Ok(dir) = app.path().data_dir() {
                    let flag = dir.join("AzerothCapital").join("tray-hint");
                    if !flag.exists() {
                        let _ = std::fs::write(&flag, "1");
                        show_notice(app, app.state::<Arc<Desktop>>().keeps_running());
                    }
                }
            }
        })
        .run(tauri::generate_context!())
        .expect("Azeroth Capital failed to start");
}
